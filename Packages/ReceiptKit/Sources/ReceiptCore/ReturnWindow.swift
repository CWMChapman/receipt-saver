import Foundation

/// Reduces store-name variants ("TARGET #1234", "Target Store T-1234") to one key.
public enum MerchantNameNormalizer {
    public static func normalize(_ name: String) -> String {
        let dropWords: Set<String> = ["store", "inc"]
        let kept = name.lowercased()
            .split(whereSeparator: \.isWhitespace)
            .map(String.init)
            .filter { token in
                let bare = token.trimmingCharacters(in: .punctuationCharacters)
                if isStoreNumber(token) || isStoreNumber(bare) { return false }
                return !dropWords.contains(bare)
            }
            .map { $0.unicodeScalars.filter { !CharacterSet.punctuationCharacters.contains($0) && !CharacterSet.symbols.contains($0) } }
            .map { String(String.UnicodeScalarView($0)) }
            .filter { !$0.isEmpty }
        return kept.joined(separator: " ")
    }

    /// `#\d+`, `t-\d+`, or a standalone run of three or more digits.
    private static func isStoreNumber(_ token: String) -> Bool {
        token.wholeMatch(of: /#\d+|t-\d+|\d{3,}/) != nil
    }
}

public enum ReturnWindow {
    /// The last second (23:59:59) of the day `windowDays` after `purchase`, in `calendar`'s time zone.
    public static func returnBy(purchase: Date, windowDays: Int, calendar: Calendar) -> Date {
        let start = calendar.startOfDay(for: purchase)
        let day = calendar.date(byAdding: .day, value: windowDays, to: start) ?? start
        let nextDay = calendar.date(byAdding: .day, value: 1, to: day) ?? day
        return nextDay.addingTimeInterval(-1)
    }

    /// Policies store an already-normalized name. Collections are ignored; newest `modifiedAt` wins.
    public static func bestPolicy(for merchant: String, in policies: [MerchantPolicy]) -> MerchantPolicy? {
        let key = MerchantNameNormalizer.normalize(merchant)
        guard !key.isEmpty else { return nil }
        return policies
            .filter { $0.normalizedMerchantName == key }
            .max { $0.modifiedAt < $1.modifiedAt }
    }

    /// Open, and the return-by date is on or after the start of today.
    public static func isReturnSoon(_ r: Receipt, now: Date) -> Bool {
        isReturnSoon(r, startOfToday: Calendar.current.startOfDay(for: now))
    }

    /// The same, for callers checking many receipts that work out the start of today once.
    public static func isReturnSoon(_ r: Receipt, startOfToday: Date) -> Bool {
        guard r.returnStatus == .open, let by = r.returnByDate else { return false }
        return by >= startOfToday
    }
}
