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
        Matcher(filter: filter, now: now).matches(receipt)
    }

    /// A filter prepared for checking many receipts: the search text is split and the start
    /// of today worked out once, not per receipt.
    public struct Matcher: Sendable {
        private let filter: ReceiptFilter
        private let tokens: [String]
        private let startOfToday: Date

        public init(filter: ReceiptFilter, now: Date) {
            self.filter = filter
            tokens = filter.text.split(whereSeparator: \.isWhitespace).map(String.init)
            startOfToday = Calendar.current.startOfDay(for: now)
        }

        public func matches(_ receipt: Receipt) -> Bool {
            if let collection = filter.collection, receipt.collection != collection { return false }
            if let tag = filter.tag,
               !receipt.tagNames.contains(where: { $0.caseInsensitiveCompare(tag) == .orderedSame }) {
                return false
            }
            if filter.returnableOnly && !isReturnSoon(receipt) { return false }
            return tokens.allSatisfy { ReceiptSearch.matches(token: $0, receipt: receipt) }
        }

        /// `ReturnWindow.isReturnSoon` as of this matcher's `now`.
        public func isReturnSoon(_ receipt: Receipt) -> Bool {
            ReturnWindow.isReturnSoon(receipt, startOfToday: startOfToday)
        }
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
        // The whole token must be a number: digits with at most one ".".
        guard cleaned.allSatisfy({ $0.isASCIIDigit || $0 == "." }),
              cleaned.filter({ $0 == "." }).count <= 1,
              cleaned.contains(where: \.isASCIIDigit) else { return false }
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
