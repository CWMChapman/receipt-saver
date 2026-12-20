import Foundation

public struct ReceiptFilter: Sendable, Equatable {
    public var text: String
    public var collection: CollectionID?
    public var tag: String?
    public var returnableOnly: Bool

    public init(
        text: String = "",
        collection: CollectionID? = nil,
        tag: String? = nil,
        returnableOnly: Bool = false
    ) {
        self.text = text
        self.collection = collection
        self.tag = tag
        self.returnableOnly = returnableOnly
    }
}

/// In-memory search over `@Query` results. A household's receipts number in the
/// thousands at most, so this is deliberately not a database predicate.
public enum ReceiptSearch {
    public static func matches(_ receipt: Receipt, filter: ReceiptFilter, now: Date) -> Bool {
        if let collection = filter.collection, receipt.collection != collection { return false }
        if let tag = filter.tag,
           !receipt.tagNames.contains(where: { $0.caseInsensitiveCompare(tag) == .orderedSame }) {
            return false
        }
        if filter.returnableOnly && !isReturnable(receipt, now: now) { return false }

        let tokens = filter.text.split(whereSeparator: \.isWhitespace).map(String.init)
        return tokens.allSatisfy { matches(token: $0, receipt: receipt) }
    }

    // TODO(Task 5): replace with ReturnWindow.isReturnSoon (same rule).
    private static func isReturnable(_ receipt: Receipt, now: Date) -> Bool {
        guard receipt.returnStatus == .open, let by = receipt.returnByDate else { return false }
        return by >= Calendar.current.startOfDay(for: now)
    }

    private static func matches(token: String, receipt: Receipt) -> Bool {
        if let merchant = receipt.merchantName, merchant.localizedStandardContains(token) { return true }
        if receipt.recognizedText.localizedStandardContains(token) { return true }
        if let notes = receipt.notes, notes.localizedStandardContains(token) { return true }
        if receipt.tagNames.contains(where: { $0.localizedStandardContains(token) }) { return true }
        return matchesAmount(token: token, total: receipt.total)
    }

    private static func matchesAmount(token: String, total: Decimal?) -> Bool {
        guard let total else { return false }
        let cleaned = token.replacingOccurrences(of: "$", with: "").replacingOccurrences(of: ",", with: "")
        guard !cleaned.isEmpty else { return false }
        if let value = Decimal(string: cleaned, locale: Locale(identifier: "en_US_POSIX")), value == total {
            return true
        }
        if cleaned.allSatisfy(\.isASCIIDigit) {
            var whole = Decimal()
            var source = total
            NSDecimalRound(&whole, &source, 0, .down)
            return Decimal(string: cleaned, locale: Locale(identifier: "en_US_POSIX")) == whole
        }
        return false
    }
}

private extension Character {
    var isASCIIDigit: Bool { isASCII && isNumber }
}
