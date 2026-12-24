import Foundation

/// One line of what was bought, as printed. Discounts are negative.
public struct ReceiptItem: Equatable, Sendable {
    public var name: String
    public var amount: Decimal
}

/// Finds the items in a receipt's text, and gives them only if they add up to the total.
public enum ReceiptItems {
    /// Nil unless the amounts printed above the total line add up to exactly `total`.
    public static func parse(_ text: String, total: Decimal) -> [ReceiptItem]? {
        let lines = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard let end = lines.firstIndex(where: { HeuristicExtractor.totalAmount(in: $0) == total }) else { return nil }

        var items: [ReceiptItem] = []
        /// The last line without an amount that could be a name.
        var nameAbove: String?
        for line in lines[..<end] {
            guard let (label, amount) = split(line) else {
                if !matches(detail, line) { nameAbove = line }
                continue
            }
            if matches(payment, label) { return nil }
            if matches(subtotal, label) || matches(unitPrice, label) { continue }
            if label.isEmpty || matches(detail, label) {
                guard let name = nameAbove else { return nil }
                items.append(ReceiptItem(name: name, amount: amount))
            } else {
                items.append(ReceiptItem(name: label, amount: amount))
            }
            nameAbove = nil
        }
        guard !items.isEmpty, items.reduce(0, { $0 + $1.amount }) == total else { return nil }
        return items
    }

    private static let currency = #"(?:\$|€|£|kr\.?|DKK|SEK|NOK|EUR|USD|GBP)"#
    /// A label, then an amount at the end of the line. A minus on either side makes it negative,
    /// and one letter after it is a tax mark.
    private static let priced = regex(
        #"^(.*?)(?:^|\s)(-?)\s?(?:\#(currency)\s?)?(-?)(\d{1,3}(?:[.,]\d{3})+[.,]\d{2}|\d+[.,]\d{2})(-?)\s?\#(currency)?(?:\s[A-Z])?$"#)
    /// "2 stk a", "3 x": what comes before the price of one.
    private static let unitPrice = regex(#"^\d+\s*(?:stk\.?|x|@)?\s*(?:a|à|x|@)$"#)
    /// Lines about the item named above them: "A 20,00", "2 stk a 5,00", "Varenr. 4911".
    private static let detail = regex(#"^(?:(?:a|à|@)(?:\s+[\d.,]+)?|\d+\s*(?:stk\.?|x|@)?\s*(?:a|à|x|@)\s.*|(?:varenr|vare nr|item|sku)\b.*|\d+)$"#)
    private static let subtotal = regex(#"^(?:sub\s?-?total|total(?!\s+tax)|i alt|heraf|moms)\b"#)
    private static let payment = regex(#"^(?:visa|mastercard|dankort|betalingskort|kreditkort|kort|kontant|cash|mobilepay|amex|debit|credit)\b"#)

    private static func regex(_ pattern: String) -> NSRegularExpression {
        try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }

    private static func matches(_ regex: NSRegularExpression, _ line: String) -> Bool {
        regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil
    }

    private static func split(_ line: String) -> (label: String, amount: Decimal)? {
        guard let match = priced.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) else { return nil }
        func group(_ i: Int) -> String { Range(match.range(at: i), in: line).map { String(line[$0]) } ?? "" }
        guard let amount = HeuristicExtractor.decimal(group(4)) else { return nil }
        let isNegative = [2, 3, 5].contains { group($0) == "-" }
        return (group(1).trimmingCharacters(in: .whitespaces), isNegative ? -amount : amount)
    }
}
