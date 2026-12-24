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
        var tookNameAbove = false
        for line in lines[..<end] {
            guard let (label, amount) = split(line) else {
                // The list would miss something, even if the rest happens to add up.
                if matches(misreadPrice, line) { return nil }
                if !matches(detail, line), !matches(itemCount, line), line.contains(where: \.isLetter) { nameAbove = line }
                continue
            }
            if matches(payment, label) { return nil }
            if matches(subtotal, label) || matches(unitPrice, label) { continue }
            if label.isEmpty || matches(detail, label) {
                guard let name = nameAbove else { return nil }
                items.append(ReceiptItem(name: name, amount: amount))
                tookNameAbove = true
            } else {
                items.append(ReceiptItem(name: label, amount: amount))
            }
            nameAbove = nil
        }
        // A name left over: the prices may be printed above their names, not below.
        if tookNameAbove, nameAbove != nil { return nil }
        guard !items.isEmpty, items.reduce(0, { $0 + $1.amount }) == total else { return nil }
        return items
    }

    private static let currency = #"(?:\$|€|£|kr\.?|DKK|SEK|NOK|EUR|USD|GBP)"#
    /// A label, then an amount at the end of the line. A minus on either side makes it negative,
    /// and one letter after it is a tax mark.
    private static let priced = regex(
        #"^(.*?)(?:^|\s)(-?)\s?(?:\#(currency)\s?)?(-?)(\d{1,3}(?:[.,]\d{3})+[.,]\d{2}|\d+[.,]\d{2})(-?)\s?\#(currency)?(?:\s[A-Z])?$"#)
    /// "2O,00", "25, 00": a price with letters or a space in it.
    private static let misreadPrice = regex(#"(?-i)(?:^|\s)(?=[OISB]*\d|[OISB]+[.,]\s?\d)[\dOISB]{1,5}[.,]\s?[\dOISB]{2}-?$"#)
    /// "Antal varer: 3", "2 items".
    private static let itemCount = regex(#"^(?:antal\b.*|\d+\s*(?:varer|vare|items?|stk\.?)|(?:varer|items?)\b\D*\d+)$"#)
    /// "2 stk a", "3 x", "0,456 kg x": what comes before the price of one.
    private static let count = #"\d+(?:[.,]\d+)?\s*(?:stk\.?|kg|g|l|lb|oz)?\s*(?:a|à|x|@)"#
    private static let unitPrice = regex(#"^\#(count)$"#)
    /// Lines about the item named above them: "A 20,00", "2 stk a 5,00", "Varenr. 4911",
    /// "1.20 lb @ 0.59 /lb". Not "2 x SODA".
    private static let detail = regex(#"^(?:(?:a|à|@)(?:\s+[\d.,]+)?|\#(count)\s*\#(currency)?\s*[\d.,]+\s*(?:/\s*\w+|ea\.?|each|pr\.?\s*\w+\.?|(?:kr\.?|dkk)\s*/\s*\w+)?|(?:varenr|vare nr|item|sku)\b.*|\d+)$"#)
    private static let subtotal = regex(#"^(?:\d+\s?%\s*)?(?:sub\s?-?tot(?:al)?|total(?!\s+tax)|i alt|varer i alt|beløb|heraf|moms)\b|^(?:sum|netto)\W*$"#)
    private static let payment = regex(#"^(?:visa|master\s?card|dankort|bankkort|contactless|kontaktløs|betalingskort|kreditkort|kort|kontant|cash|mobilepay|amex|debit|credit)\b"#)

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
