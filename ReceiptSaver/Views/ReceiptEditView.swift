import SwiftUI
import CoreLocation
import OSLog
import ReceiptCore
import ReceiptProcessing

/// Edits the extracted fields. Save sends only the fields that changed through
/// `ReceiptStore.applyUserEdits` (so reprocessing never overwrites them), marks the receipt
/// reviewed and reschedules its reminders. Cancel discards.
struct ReceiptEditView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    private let receiptID: UUID
    private let currencyCode: String
    private let original: Fields

    @State private var fields: Fields
    @State private var isSaving = false
    @State private var errorMessage: String?

    private static let logger = Logger(subsystem: "ReceiptSaver", category: "Edit")

    /// The editable values, with optional dates split into a toggle and a date.
    private struct Fields: Equatable {
        var merchant: String
        var address: String
        var hasPurchaseDate: Bool
        var purchaseDate: Date
        var total: Decimal?
        var hasReturnBy: Bool
        var returnBy: Date
    }

    init(receipt: Receipt) {
        receiptID = receipt.id
        currencyCode = receipt.currencyCode
        let fields = Fields(
            merchant: receipt.merchantName ?? "",
            address: receipt.merchantAddress ?? "",
            hasPurchaseDate: receipt.purchaseDate != nil,
            purchaseDate: receipt.purchaseDate ?? receipt.createdAt,
            total: receipt.total,
            hasReturnBy: receipt.returnByDate != nil,
            returnBy: receipt.returnByDate
                ?? Calendar.current.date(byAdding: .day, value: 30, to: receipt.purchaseDate ?? .now)
                ?? .now)
        original = fields
        _fields = State(initialValue: fields)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Store") {
                    TextField("Store Name", text: $fields.merchant)
                        .accessibilityLabel("Store Name")
                    TextField("Address", text: $fields.address, axis: .vertical)
                        .lineLimit(1...4)
                        .accessibilityLabel("Store Address")
                }
                Section("Purchase") {
                    Toggle("Purchase Date", isOn: $fields.hasPurchaseDate.animation())
                    if fields.hasPurchaseDate {
                        DatePicker("Date", selection: $fields.purchaseDate, displayedComponents: .date)
                            .accessibilityLabel("Purchase Date")
                    }
                    TextField("Total", value: $fields.total, format: .currency(code: currencyCode))
                        .accessibilityLabel("Total")
                        #if os(iOS)
                        .keyboardType(.decimalPad)
                        #endif
                }
                Section {
                    Toggle("Return By", isOn: $fields.hasReturnBy.animation())
                    if fields.hasReturnBy {
                        DatePicker("Return-by Date", selection: $fields.returnBy, displayedComponents: .date)
                    }
                } header: {
                    Text("Return")
                } footer: {
                    Text("A date you set here isn't changed by the store's return window. Turn it off to stop tracking a return.")
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Edit Receipt")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { await save() } }
                        .disabled(isSaving)
                }
            }
            .disabled(isSaving)
            .alert(
                "Something Went Wrong",
                isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }),
                presenting: errorMessage
            ) { _ in
                Button("OK", role: .cancel) {}
            } message: { message in
                Text(message)
            }
        }
        .interactiveDismissDisabled(fields != original)
    }

    private func save() async {
        isSaving = true
        defer { isSaving = false }
        let edits = await makeEdits()
        let store = app.store
        do {
            if edits != FieldEdits() {
                try await store.applyUserEdits(edits, to: receiptID)
            }
            // Saving confirms the details, even if nothing changed.
            try await store.markReviewed(receiptID)
        } catch {
            Self.logger.error("Saving edits failed: \(error, privacy: .public)")
            errorMessage = String(localized: "Your changes couldn't be saved.")
            return
        }
        dismiss()
        await app.rescheduleReminders(for: receiptID)
    }

    /// Only the changed fields. Blank text clears a field. A changed address is geocoded so
    /// the map follows the printed address; if it can't be found (or is cleared) the old
    /// location is removed rather than left pointing at the wrong place.
    private func makeEdits() async -> FieldEdits {
        var edits = FieldEdits()
        let merchant = trimmed(fields.merchant)
        if merchant != trimmed(original.merchant) { edits.merchantName = .some(merchant) }

        let address = trimmed(fields.address)
        if address != trimmed(original.address) {
            edits.merchantAddress = .some(address)
            edits.location = .some(await coordinate(for: address))
        }

        let purchaseDate = fields.hasPurchaseDate ? fields.purchaseDate : nil
        if purchaseDate != (original.hasPurchaseDate ? original.purchaseDate : nil) {
            edits.purchaseDate = .some(purchaseDate)
        }

        if fields.total != original.total { edits.total = .some(fields.total) }

        let returnBy = fields.hasReturnBy ? fields.returnBy : nil
        if returnBy != (original.hasReturnBy ? original.returnBy : nil) {
            edits.returnByDate = .some(returnBy)
        }
        return edits
    }

    private func trimmed(_ text: String) -> String? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    private func coordinate(for address: String?) async -> FieldEdits.Coordinate? {
        guard let address else { return nil }
        do {
            guard let found = try await MapKitGeocoder().coordinate(for: address) else { return nil }
            return FieldEdits.Coordinate(latitude: found.latitude, longitude: found.longitude)
        } catch {
            Self.logger.error("Geocoding the edited address failed: \(error, privacy: .public)")
            return nil
        }
    }
}
