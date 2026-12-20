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
            total: total,
            currencyCode: total == nil ? nil : "USD"
        )
    }

    // MARK: Total

    private static let amount = #"\$?\s*(\d{1,3}(?:,\d{3})*\.\d{2}|\d+\.\d{2})"#
    /// A TOTAL-style label, then only the amount. "SUBTOTAL", "TOTAL SAVINGS", "TOTAL TAX" and
    /// "TOTAL ITEMS 2" don't match because a word or a bare count follows the label.
    private static let totalLine = try! NSRegularExpression(
        pattern: #"^[^A-Za-z]*(?:GRAND TOTAL|TOTAL DUE|TOTAL|BALANCE DUE|AMOUNT DUE)[\s.:]*"# + amount + #"\s*$"#,
        options: [.caseInsensitive])

    private static func total(in lines: [String]) -> Decimal? {
        for line in lines.reversed() {
            let range = NSRange(line.startIndex..., in: line)
            guard let match = totalLine.firstMatch(in: line, range: range),
                  let r = Range(match.range(at: 1), in: line) else { continue }
            let digits = line[r].replacingOccurrences(of: ",", with: "")
            return Decimal(string: digits, locale: Locale(identifier: "en_US_POSIX"))
        }
        return nil
    }

    // MARK: Date and address

    private static func firstMatch(in text: String, type: NSTextCheckingResult.CheckingType) -> NSTextCheckingResult? {
        guard let detector = try? NSDataDetector(types: type.rawValue) else { return nil }
        return detector.firstMatch(in: text, range: NSRange(text.startIndex..., in: text))
    }

    private static func date(in text: String) -> Date? {
        firstMatch(in: text, type: .date)?.date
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
