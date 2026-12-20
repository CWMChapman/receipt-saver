import SwiftUI
import SwiftData
import ReceiptCore

/// Stand-in detail column until Task 15's `ReceiptDetailView` replaces it.
struct ReceiptDetailPlaceholder: View {
    let receiptID: UUID?

    var body: some View {
        if let receiptID {
            SelectedReceiptSummary(receiptID: receiptID)
                .id(receiptID)
        } else {
            ContentUnavailableView(
                "No Receipt Selected",
                systemImage: "doc.text",
                description: Text("Choose a receipt to see its details."))
        }
    }
}

private struct SelectedReceiptSummary: View {
    @Query private var matches: [Receipt]

    init(receiptID: UUID) {
        _matches = Query(filter: #Predicate<Receipt> { $0.id == receiptID })
    }

    var body: some View {
        if let receipt = matches.first {
            VStack(spacing: 8) {
                if let name = receipt.merchantName, !name.isEmpty {
                    Text(verbatim: name).font(.title)
                } else {
                    Text("Receipt").font(.title)
                }
                if let total = receipt.total {
                    Text(total, format: .currency(code: receipt.currencyCode))
                        .font(.title2)
                }
            }
            .padding()
            .accessibilityElement(children: .combine)
        } else {
            ContentUnavailableView(
                "Receipt Not Found",
                systemImage: "doc.text",
                description: Text("It may have been deleted."))
        }
    }
}
