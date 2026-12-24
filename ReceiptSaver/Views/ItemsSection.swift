import SwiftUI
import ReceiptProcessing

/// What was bought, closed until tapped.
struct ItemsSection: View {
    let items: [ReceiptItem]
    let currencyCode: String

    @State private var isExpanded = false

    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            VStack(spacing: 8) {
                ForEach(items.indices, id: \.self) { index in
                    row(items[index])
                }
            }
            .padding(.top, 8)
        } label: {
            Text("^[\(items.count) Item](inflect: true)")
                .font(.headline)
                .foregroundStyle(.primary)
        }
    }

    private func row(_ item: ReceiptItem) -> some View {
        AdaptiveStack {
            Text(verbatim: item.name)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(item.amount, format: .currency(code: currencyCode))
                .monospacedDigit()
                .foregroundStyle(item.amount < 0 ? .green : .primary)
        }
        .font(.subheadline)
        .accessibilityElement(children: .combine)
    }
}
