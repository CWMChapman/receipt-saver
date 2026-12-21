import SwiftUI
import SwiftData
import OSLog
import ReceiptCore

/// "Return by …" with Returned / Kept (and undo), plus "Set return window…" for the store.
/// Writes go through `ReceiptStore`; reminders are rescheduled after each change.
/// Reads the receipt by id with `@Query`, so if it is deleted (e.g. in another window) the
/// section shows nothing and the return-window sheet closes, instead of reading a deleted model.
/// Actions capture the id and values when tapped, never the model.
struct ReturnSection: View {
    let receiptID: UUID

    @Environment(AppModel.self) private var app
    @Query private var matches: [Receipt]
    @Query private var policies: [MerchantPolicy]
    @State private var isSettingWindow = false
    @State private var windowDays = 30
    /// The store name when the sheet opened.
    @State private var windowMerchant = ""

    private static let logger = Logger(subsystem: "ReceiptSaver", category: "Return")

    init(receiptID: UUID) {
        self.receiptID = receiptID
        _matches = Query(filter: #Predicate<Receipt> { $0.id == receiptID })
    }

    private func hasMerchant(_ receipt: Receipt) -> Bool {
        !MerchantNameNormalizer.normalize(receipt.merchantName ?? "").isEmpty
    }

    private func policy(_ receipt: Receipt) -> MerchantPolicy? {
        guard let merchant = receipt.merchantName, hasMerchant(receipt) else { return nil }
        return ReturnWindow.bestPolicy(for: merchant, in: policies)
    }

    var body: some View {
        Group {
            if let receipt = matches.first {
                content(receipt)
            }
        }
        .sheet(isPresented: $isSettingWindow) {
            ReturnWindowSheet(
                merchantName: windowMerchant,
                days: $windowDays,
                onSave: saveWindow)
                .closesForRequests()
        }
        .onChange(of: matches.isEmpty) { _, isGone in
            if isGone { isSettingWindow = false }
        }
    }

    private func content(_ receipt: Receipt) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            status(receipt)
            if receipt.returnStatus == .none || receipt.returnStatus == .open, receipt.returnByDate != nil {
                AdaptiveStack(spacing: 12) {
                    Button("Returned") { setStatus(.returned) }
                        .accessibilityLabel("Mark as Returned")
                    Button("Kept") { setStatus(.kept) }
                        .accessibilityLabel("Mark as Kept")
                }
                .buttonStyle(.bordered)
            }
            Button("Set Return Window…") {
                windowDays = policy(receipt)?.returnWindowDays ?? 30
                windowMerchant = receipt.merchantName ?? ""
                isSettingWindow = true
            }
            .buttonStyle(.borderless)
            .disabled(!hasMerchant(receipt))
            .accessibilityLabel("Set Return Window")
            .accessibilityHint("Sets how many days this store allows for returns")
            if !hasMerchant(receipt) {
                Text("Add the store name to set a return window.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else if receipt.purchaseDate == nil {
                Text("Add the purchase date to get a return-by date.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func status(_ receipt: Receipt) -> some View {
        switch receipt.returnStatus {
        case .returned:
            AdaptiveStack {
                Label("Returned", systemImage: "arrow.uturn.backward.circle.fill")
                    .foregroundStyle(.green)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button("Undo") { setStatus(undoStatus(receipt)) }
                    .accessibilityLabel("Mark as Not Returned")
            }
            .font(.headline)
        case .kept:
            AdaptiveStack {
                Label("Kept", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.blue)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button("Undo") { setStatus(undoStatus(receipt)) }
                    .accessibilityLabel("Mark as Not Kept")
            }
            .font(.headline)
        case .none, .open:
            if let returnBy = receipt.returnByDate {
                VStack(alignment: .leading, spacing: 2) {
                    Label {
                        Text("Return by \(returnBy.formatted(date: .abbreviated, time: .omitted))")
                    } icon: {
                        Image(systemName: "hourglass")
                    }
                    .font(.headline)
                    Text(remainingText(until: returnBy, window: policy(receipt)?.returnWindowDays))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            } else {
                Label("No return date", systemImage: "hourglass")
                    .font(.headline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// Back to tracking if there's a return-by date, otherwise untracked.
    private func undoStatus(_ receipt: Receipt) -> ReturnStatus {
        receipt.returnByDate == nil ? .none : .open
    }

    private func remainingText(until returnBy: Date, window: Int?) -> AttributedString {
        let calendar = Calendar.current
        let days = calendar.dateComponents(
            [.day], from: calendar.startOfDay(for: .now), to: calendar.startOfDay(for: returnBy)).day ?? 0
        if days < 0 {
            return AttributedString(localized: "The return window has closed")
        } else if days == 0 {
            return AttributedString(localized: "Last day to return")
        }
        if let window {
            return AttributedString(localized: "^[\(days) day](inflect: true) left · \(window)-day return window")
        }
        return AttributedString(localized: "^[\(days) day](inflect: true) left")
    }

    private func setStatus(_ status: ReturnStatus) {
        let store = app.store
        let id = receiptID
        Task {
            do {
                try await store.setReturnStatus(status, on: id)
            } catch ReceiptStoreError.notFound {
                return // Deleted meanwhile.
            } catch {
                Self.logger.error("setReturnStatus failed: \(error, privacy: .private)")
                app.lastError = String(localized: "The return status couldn't be saved.")
                return
            }
            await app.rescheduleReminders(for: id)
        }
    }

    private func saveWindow(_ days: Int) {
        let store = app.store
        let id = receiptID
        let merchant = windowMerchant
        Task {
            do {
                try await store.setReturnWindow(days: days, forMerchantOf: id)
            } catch ReceiptStoreError.notFound {
                return // Deleted while the sheet was open.
            } catch ReceiptStoreError.noMerchant {
                app.lastError = String(localized: "Add the store name to set a return window.")
                return
            } catch {
                Self.logger.error("setReturnWindow failed: \(error, privacy: .private)")
                app.lastError = String(localized: "The return window couldn't be saved.")
                return
            }
            await app.rescheduleReminders(forMerchant: merchant)
        }
    }
}

/// Asks for the store's return window in days (1–365).
private struct ReturnWindowSheet: View {
    let merchantName: String
    @Binding var days: Int
    let onSave: (Int) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Stepper(value: $days, in: 1...365) {
                        Text("^[\(days) day](inflect: true)")
                            .monospacedDigit()
                    }
                    .accessibilityLabel("Return window")
                    .accessibilityValue(Text("^[\(days) day](inflect: true)"))
                } footer: {
                    Text("Applies to every receipt from \(merchantName) whose return-by date you haven't set yourself.")
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Return Window")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        onSave(days)
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
