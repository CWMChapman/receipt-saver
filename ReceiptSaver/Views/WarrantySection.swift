import SwiftUI
import ReceiptCore

/// "Warranty until …" and a menu to set it, counted from the purchase date or as any date.
struct WarrantySection: View {
    let receiptID: UUID
    let purchaseDate: Date?
    let until: Date?

    @Environment(AppModel.self) private var app
    @State private var isPickingDate = false
    @State private var pickedDate = Date.now

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let until {
                Label {
                    Text(until < .now
                        ? "Warranty ended \(until.formatted(date: .abbreviated, time: .omitted))"
                        : "Warranty until \(until.formatted(date: .abbreviated, time: .omitted))")
                } icon: {
                    Image(systemName: "checkmark.shield")
                }
                .font(.headline)
            }
            Menu {
                if let purchaseDate {
                    ForEach([1, 2, 3, 5], id: \.self) { years in
                        Button("^[\(years) year](inflect: true) from purchase") {
                            set(Warranty.end(purchase: purchaseDate, years: years, calendar: .current))
                        }
                    }
                }
                Button("Other Date…") {
                    pickedDate = until ?? purchaseDate ?? .now
                    isPickingDate = true
                }
                if until != nil {
                    Divider()
                    Button("Remove Warranty", role: .destructive) { set(nil) }
                }
            } label: {
                Text(until == nil ? "Set Warranty…" : "Change Warranty…")
            }
            .menuStyle(.button)
            .buttonStyle(.borderless)
            .fixedSize()
            .accessibilityHint("You get a reminder a month before the warranty ends")
        }
        .sheet(isPresented: $isPickingDate) {
            dateSheet.closesForRequests()
        }
    }

    private var dateSheet: some View {
        NavigationStack {
            Form {
                DatePicker("Warranty Until", selection: $pickedDate, displayedComponents: .date)
            }
            .formStyle(.grouped)
            .navigationTitle("Warranty")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { isPickingDate = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        set(Warranty.endOfDay(pickedDate, calendar: .current))
                        isPickingDate = false
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func set(_ date: Date?) {
        Task { [app, receiptID] in await app.setWarranty(until: date, on: receiptID) }
    }
}
