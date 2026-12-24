import Foundation

/// A receipt described in plain text, for Spotlight, Siri and Shortcuts. Holds no
/// user-facing words of its own: the app owns the localized ones ("Receipt", "Return by").
public enum ReceiptSummary {
    /// Purchase date and total, each left out when missing: "Dec 3, 2026 · $42.10".
    public static func subtitle(for record: ReceiptRecord, locale: Locale, timeZone: TimeZone) -> String {
        var parts: [String] = []
        if let date = record.purchaseDate {
            var style = Date.FormatStyle(date: .abbreviated, time: .omitted, locale: locale)
            style.timeZone = timeZone
            parts.append(date.formatted(style))
        }
        if let total = record.total {
            parts.append(total.formatted(.currency(code: record.currencyCode).locale(locale)))
        }
        return parts.joined(separator: " · ")
    }

    /// Whether the return-by date still matters: the return is open and the day hasn't passed.
    public static func showsReturnBy(_ record: ReceiptRecord, now: Date, calendar: Calendar) -> Bool {
        guard record.returnStatus == .open, let by = record.returnByDate else { return false }
        return by >= calendar.startOfDay(for: now)
    }

    /// Everything printed on the receipt, then the user's notes.
    public static func searchableText(for record: ReceiptRecord) -> String {
        [record.recognizedText, record.notes ?? ""].filter { !$0.isEmpty }.joined(separator: "\n")
    }

    /// The tags, plus "receipt" so that a system search for "Target receipt" matches.
    public static func keywords(for record: ReceiptRecord) -> [String] {
        record.tagNames + ["receipt"]
    }
}
