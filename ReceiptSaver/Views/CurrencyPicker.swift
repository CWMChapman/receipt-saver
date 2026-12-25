import SwiftUI

/// Picks a currency by name: likely ones first, then all others.
struct CurrencyPicker: View {
    private let title: LocalizedStringKey
    @Binding private var selection: String
    /// Set once, so the list doesn't reorder when another currency is chosen.
    @State private var suggested: [String]
    @State private var others: [String]

    init(_ title: LocalizedStringKey, selection: Binding<String>) {
        self.title = title
        _selection = selection
        let suggested = ReceiptEditLogic.suggestedCurrencies(
            current: selection.wrappedValue, preferred: AppModel.defaultCurrency())
        _suggested = State(initialValue: suggested)
        _others = State(initialValue: Locale.commonISOCurrencyCodes.filter { !suggested.contains($0) }
            .sorted { Self.name($0).localizedStandardCompare(Self.name($1)) == .orderedAscending })
    }

    var body: some View {
        Picker(title, selection: $selection) {
            Section { options(suggested) }
            Section { options(others) }
        }
        #if os(iOS)
        // Too many for a menu on a phone.
        .pickerStyle(.navigationLink)
        #endif
    }

    private func options(_ codes: [String]) -> some View {
        ForEach(codes, id: \.self) { Text(verbatim: Self.name($0)).tag($0) }
    }

    /// "Danish Krone (DKK)", in the user's language.
    private static func name(_ code: String) -> String {
        Locale.current.localizedString(forCurrencyCode: code).map { "\($0) (\(code))" } ?? code
    }
}
