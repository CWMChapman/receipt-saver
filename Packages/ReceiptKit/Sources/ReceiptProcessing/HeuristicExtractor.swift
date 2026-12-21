import Foundation
import ReceiptCore

/// A small rule-based fallback for when the on-device model is unavailable:
/// dates and addresses via `NSDataDetector`, the amount next to a TOTAL label, and the first
/// meaningful line as the merchant. It does not set `recognizedText`; the pipeline does.
public struct HeuristicExtractor: FieldExtractor {
    public init() {}

    public func extract(from text: String) async throws -> ExtractedFieldValues {
        let lines = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let total = Self.total(in: lines)
        return ExtractedFieldValues(
            merchantName: Self.merchant(in: lines),
            merchantAddress: Self.address(in: text),
            purchaseDate: Self.date(in: text),
            total: total?.amount,
            currencyCode: total?.currency
        )
    }

    // MARK: Total

    private static let currency = #"(\$|€|£|kr\.?|DKK|SEK|NOK|EUR|USD|GBP)"#
    /// 1,234.56 or 1234.56 (US), 1.234,56 or 1234,56 (European).
    private static let number = #"(\d{1,3}(?:[.,]\d{3})+[.,]\d{2}|\d+[.,]\d{2})"#
    /// A TOTAL-style label, then only the amount, with an optional currency before or after it.
    /// "SUBTOTAL", "TOTAL SAVINGS", "TOTAL TAX", "TOTAL ITEMS 2" and the Danish pre-tax "Netto"
    /// don't match because another word or a bare count follows the label, or there is no label.
    /// The Danish labels ("I ALT", "AT BETALE", "TIL BETALING") are the tax-inclusive total.
    private static let totalLine = try! NSRegularExpression(
        pattern: #"^[^A-Za-z]*(?:GRAND TOTAL|TOTAL DUE|TOTAL|BALANCE DUE|AMOUNT DUE|I ALT|AT BETALE|TIL BETALING)[\s.:]*"#
            + currency + #"?\s*"# + number + #"\s*"# + currency + #"?\s*$"#,
        options: [.caseInsensitive])

    /// The last TOTAL line from the bottom of the receipt. Its currency comes from the symbol or
    /// code printed with it; a bare amount with a decimal point is taken as USD, as before;
    /// "kr" alone (Danish, Swedish or Norwegian) and a bare comma amount give no currency.
    private static func total(in lines: [String]) -> (amount: Decimal, currency: String?)? {
        for line in lines.reversed() {
            let range = NSRange(line.startIndex..., in: line)
            guard let match = totalLine.firstMatch(in: line, range: range),
                  let r = Range(match.range(at: 2), in: line),
                  let amount = decimal(String(line[r])) else { continue }
            let symbol = [1, 3].lazy.compactMap { Range(match.range(at: $0), in: line).map { String(line[$0]) } }.first
            return (amount, currencyCode(symbol: symbol, number: String(line[r])))
        }
        return nil
    }

    /// The last "." or "," followed by exactly two digits is the decimal mark; other separators are grouping.
    static func decimal(_ number: String) -> Decimal? {
        guard number.count >= 3 else { return nil }
        let cut = number.index(number.endIndex, offsetBy: -3)
        guard [".", ","].contains(number[cut]) else { return nil }
        let whole = number[..<cut].filter(\.isNumber)
        let fraction = number[number.index(after: cut)...]
        guard !whole.isEmpty, fraction.allSatisfy(\.isNumber) else { return nil }
        return Decimal(string: "\(whole).\(fraction)", locale: Locale(identifier: "en_US_POSIX"))
    }

    private static func currencyCode(symbol: String?, number: String) -> String? {
        switch symbol?.uppercased() {
        case nil: return number.dropLast(2).last == "." ? "USD" : nil
        case "$": return "USD"
        case "€": return "EUR"
        case "£": return "GBP"
        case "KR", "KR.": return nil
        case let code?: return code
        }
    }

    // MARK: Date and address

    private static func firstMatch(in text: String, type: NSTextCheckingResult.CheckingType) -> NSTextCheckingResult? {
        guard let detector = try? NSDataDetector(types: type.rawValue) else { return nil }
        return detector.firstMatch(in: text, range: NSRange(text.startIndex..., in: text))
    }

    private static let numericDate = try! NSRegularExpression(pattern: #"\b(\d{1,2})/(\d{1,2})/(\d{2}|\d{4})\b"#)
    /// A detector match only counts as a date if its text has a month name or a numeric date shape.
    private static let dateShape = try! NSRegularExpression(
        pattern: #"\d+[/.\-]\d+|jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec"#, options: [.caseInsensitive])

    /// US order first (MM/DD/YYYY, MM/DD/YY), independent of the device locale; the result is noon
    /// in the current time zone on the Gregorian calendar. Invalid dates such as 02/30 fall through
    /// to `NSDataDetector`, whose time-only matches (no day component) are ignored.
    private static func date(in text: String) -> Date? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let whole = NSRange(text.startIndex..., in: text)
        for match in numericDate.matches(in: text, range: whole) {
            let parts = (1...3).compactMap { Range(match.range(at: $0), in: text).flatMap { Int(text[$0]) } }
            guard parts.count == 3 else { continue }
            let year = parts[2] < 100 ? 2000 + parts[2] : parts[2]
            let components = DateComponents(year: year, month: parts[0], day: parts[1], hour: 12)
            // Rejects month/day out of range and days the month doesn't have.
            if (1...12).contains(parts[0]), (1...31).contains(parts[1]),
               let date = calendar.date(from: components),
               calendar.dateComponents([.month, .day], from: date).day == parts[1] {
                return date
            }
        }
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue) else { return nil }
        return detector.matches(in: text, range: whole).first { match in
            guard let r = Range(match.range, in: text) else { return false }
            let matched = String(text[r])
            return dateShape.firstMatch(in: matched, range: NSRange(matched.startIndex..., in: matched)) != nil
        }?.date
    }

    private static func address(in text: String) -> String? {
        guard let match = firstMatch(in: text, type: .address),
              let r = Range(match.range, in: text) else { return nil }
        return text[r].components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: ", ")
    }

    // MARK: Merchant

    private static let phone = try! NSRegularExpression(pattern: #"^\D{0,6}\(?\d{3}\)?[\s.\-]*\d{3}[\s.\-]*\d{4}$"#)
    private static let streetLine = try! NSRegularExpression(pattern: #"^\d+\s+[A-Za-z]"#)

    private static func merchant(in lines: [String]) -> String? {
        lines.first { line in
            guard line.contains(where: \.isLetter) else { return false }
            let range = NSRange(line.startIndex..., in: line)
            if phone.firstMatch(in: line, range: range) != nil { return false }
            if streetLine.firstMatch(in: line, range: range) != nil { return false }
            if let m = firstMatch(in: line, type: .date), m.range.length == range.length { return false }
            if let m = firstMatch(in: line, type: .address), m.range.length == range.length { return false }
            return true
        }
    }
}
