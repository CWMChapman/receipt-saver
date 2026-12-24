import SwiftUI
import CoreLocation
import MapKit
import OSLog
import ReceiptCore
import ReceiptProcessing

/// Edits the extracted fields. Save sends only the fields that changed through
/// `ReceiptStore.applyUserEdits` (so reprocessing never overwrites them), reschedules the
/// receipt's reminders, marks it reviewed and closes. Cancel discards.
struct ReceiptEditView: View {
    @Environment(AppModel.self) private var app
    @Environment(WindowState.self) private var window: WindowState?
    @Environment(\.dismiss) private var dismiss

    private let receiptID: UUID
    private let suggestedCurrencies: [String]
    private let otherCurrencies: [String]
    /// Whether the receipt had coordinates when the sheet opened.
    private let hadLocation: Bool

    /// The values when the sheet opened. `@State`, like `fields`, so a parent re-render
    /// (e.g. processing finishing while the sheet is open) can't replace the baseline and
    /// make untouched fields look edited.
    @State private var original: Fields
    @State private var fields: Fields
    @State private var isSaving = false
    @State private var errorMessage: String?

    private static let logger = Logger(subsystem: "ReceiptSaver", category: "Edit")

    /// The editable values, with optional dates split into a toggle and a date. The total is
    /// text, parsed at save time, so whatever is typed is saved without needing a commit.
    private struct Fields: Equatable {
        var merchant: String
        var address: String
        var hasPurchaseDate: Bool
        var purchaseDate: Date
        var totalText: String
        var currencyCode: String
        var hasReturnBy: Bool
        var returnBy: Date
    }

    init(receipt: Receipt) {
        receiptID = receipt.id
        let suggested = ReceiptEditLogic.suggestedCurrencies(
            current: receipt.currencyCode, region: Locale.current.currency?.identifier)
        suggestedCurrencies = suggested
        otherCurrencies = Locale.commonISOCurrencyCodes.filter { !suggested.contains($0) }
            .sorted { Self.currencyName($0).localizedStandardCompare(Self.currencyName($1)) == .orderedAscending }
        hadLocation = receipt.latitude != nil && receipt.longitude != nil
        let fields = Fields(
            merchant: receipt.merchantName ?? "",
            address: receipt.merchantAddress ?? "",
            hasPurchaseDate: receipt.purchaseDate != nil,
            purchaseDate: receipt.purchaseDate ?? receipt.createdAt,
            totalText: ReceiptEditLogic.totalText(receipt.total, locale: .current),
            currencyCode: receipt.currencyCode,
            hasReturnBy: receipt.returnByDate != nil,
            returnBy: receipt.returnByDate
                ?? Calendar.current.date(byAdding: .day, value: 30, to: receipt.purchaseDate ?? .now)
                ?? .now)
        _original = State(initialValue: fields)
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
                    LabeledContent {
                        TextField("Total", text: $fields.totalText, prompt: Text(verbatim: "0.00"))
                            .multilineTextAlignment(.trailing)
                            .monospacedDigit()
                            .accessibilityLabel(Text("Total in \(fields.currencyCode)"))
                            #if os(iOS)
                            .keyboardType(.decimalPad)
                            #endif
                    } label: {
                        Text("Total (\(currencySymbol))")
                    }
                    Picker("Currency", selection: $fields.currencyCode) {
                        Section { currencyOptions(suggestedCurrencies) }
                        Section { currencyOptions(otherCurrencies) }
                    }
                    #if os(iOS)
                    // Too many for a menu on a phone.
                    .pickerStyle(.navigationLink)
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
        // Stays set until the sheet closes, even if the fields are changed back: a waiting
        // request must not close the sheet while the user is typing.
        .onChange(of: fields) { window?.hasUnsavedEdits = true }
        .onDisappear { window?.hasUnsavedEdits = false }
    }

    private var currencySymbol: String {
        var components = Locale.Components(locale: .current)
        components.currency = Locale.Currency(fields.currencyCode)
        return Locale(components: components).currencySymbol ?? fields.currencyCode
    }

    private func currencyOptions(_ codes: [String]) -> some View {
        ForEach(codes, id: \.self) { Text(verbatim: Self.currencyName($0)).tag($0) }
    }

    /// "Danish Krone (DKK)", in the user's language.
    private static func currencyName(_ code: String) -> String {
        Locale.current.localizedString(forCurrencyCode: code).map { "\($0) (\(code))" } ?? code
    }

    /// Order per the plan: apply edits → reschedule reminders → mark reviewed → dismiss.
    private func save() async {
        isSaving = true
        defer { isSaving = false }
        guard let edits = await makeEdits() else {
            errorMessage = String(localized: "Enter the total as an amount, like 12.34.")
            return
        }
        let store = app.store
        do {
            if edits != FieldEdits() {
                try await store.applyUserEdits(edits, to: receiptID)
                await app.rescheduleReminders(for: receiptID)
            }
            // Saving confirms the details, even if nothing changed.
            try await store.markReviewed(receiptID)
        } catch {
            Self.logger.error("Saving edits failed: \(error, privacy: .private)")
            errorMessage = String(localized: "Your changes couldn't be saved.")
            return
        }
        dismiss()
    }

    /// Only the changed fields; nil if the total can't be read. See `ReceiptEditLogic` for
    /// when the address is geocoded and when the location is kept, set or cleared.
    private func makeEdits() async -> FieldEdits? {
        var edits = FieldEdits()

        if fields.totalText != original.totalText {
            switch ReceiptEditLogic.parseTotal(fields.totalText) {
            case .invalid: return nil
            case .value(let total): edits.total = .some(total)
            }
        }

        if fields.currencyCode != original.currencyCode { edits.currencyCode = .some(fields.currencyCode) }

        edits.merchantName = ReceiptEditLogic.textEdit(fields.merchant, original: original.merchant)

        let addressEdit = ReceiptEditLogic.textEdit(fields.address, original: original.address)
        edits.merchantAddress = addressEdit
        let address = ReceiptEditLogic.trimmed(fields.address)
        let addressChanged = addressEdit != nil
        var outcome: ReceiptEditLogic.GeocodeOutcome?
        if let address, ReceiptEditLogic.shouldGeocode(
            address: address, addressChanged: addressChanged, hadLocation: hadLocation) {
            outcome = await geocode(address)
        }
        switch ReceiptEditLogic.locationDecision(address: address, addressChanged: addressChanged, outcome: outcome) {
        case .keep: break
        case .clear: edits.location = .some(nil)
        case .clearForRetry: edits.clearLocationForLookup = true
        case .set(let latitude, let longitude):
            edits.location = .some(FieldEdits.Coordinate(latitude: latitude, longitude: longitude))
        }

        edits.purchaseDate = ReceiptEditLogic.valueEdit(
            fields.hasPurchaseDate ? fields.purchaseDate : nil,
            original: original.hasPurchaseDate ? original.purchaseDate : nil)
        edits.returnByDate = ReceiptEditLogic.valueEdit(
            fields.hasReturnBy ? fields.returnBy : nil,
            original: original.hasReturnBy ? original.returnBy : nil)
        return edits
    }

    private func geocode(_ address: String) async -> ReceiptEditLogic.GeocodeOutcome {
        do {
            guard let found = try await MapKitGeocoder().coordinate(for: address) else { return .notFound }
            return .found(latitude: found.latitude, longitude: found.longitude)
        } catch let error as MKError where error.code == .placemarkNotFound {
            // MapKit answered: no such place. That's definitive, unlike a network failure.
            return .notFound
        } catch {
            Self.logger.error("Geocoding the edited address failed: \(error, privacy: .private)")
            return .failed
        }
    }
}
