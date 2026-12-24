import Foundation

/// The edit sheet's decisions, free of SwiftUI and SwiftData so they can be checked in
/// isolation. A `T??` result follows `FieldEdits`: nil = leave the field alone,
/// `.some(nil)` = clear it, `.some(value)` = set it.
nonisolated enum ReceiptEditLogic {
    /// Trimmed text, or nil when blank.
    static func trimmed(_ text: String) -> String? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    /// A text field's edit: nil if unchanged (ignoring surrounding whitespace), else the new
    /// value, with blank meaning clear.
    static func textEdit(_ new: String, original: String) -> String?? {
        let value = trimmed(new)
        return value == trimmed(original) ? nil : .some(value)
    }

    /// An optional value's edit: nil if unchanged, else the new value (nil = clear).
    static func valueEdit<T: Equatable>(_ new: T?, original: T?) -> T?? {
        new == original ? nil : .some(new)
    }

    /// Geocode when there's an address and it changed, or when the receipt has no location
    /// yet (so a lookup that failed earlier, e.g. offline, can be retried by saving again).
    static func shouldGeocode(address: String?, addressChanged: Bool, hadLocation: Bool) -> Bool {
        address != nil && (addressChanged || !hadLocation)
    }

    enum GeocodeOutcome: Equatable {
        case found(latitude: Double, longitude: Double)
        /// The lookup worked and the address doesn't exist on the map.
        case notFound
        /// The lookup itself failed (offline, throttled): says nothing about the address.
        case failed
    }

    enum LocationDecision: Equatable {
        /// Leave the stored location (and its user-edited flag) alone.
        case keep
        /// Remove it, so the map doesn't show a place the address no longer names
        /// (marks the location as edited: there is no place to find).
        case clear
        /// Remove the old pin without marking the location edited, so the next Save looks
        /// the new address up again (`FieldEdits.clearLocationForLookup`).
        case clearForRetry
        case set(latitude: Double, longitude: Double)
    }

    /// What to do with the location. A cleared address or a definitive not-found for a
    /// changed address clears it; a failed lookup (offline) for a changed address removes
    /// the old pin for a retry; a failed lookup for an unchanged address keeps it.
    static func locationDecision(
        address: String?, addressChanged: Bool, outcome: GeocodeOutcome?
    ) -> LocationDecision {
        guard address != nil else { return addressChanged ? .clear : .keep }
        switch outcome {
        case .found(let latitude, let longitude): return .set(latitude: latitude, longitude: longitude)
        case .notFound: return addressChanged ? .clear : .keep
        case .failed: return addressChanged ? .clearForRetry : .keep
        case nil: return .keep
        }
    }

    /// The currencies to offer first: the receipt's own, the region's, then common ones.
    static func suggestedCurrencies(current: String, region: String?) -> [String] {
        var seen = Set<String>()
        return ([current, region].compactMap(\.self) + ["DKK", "EUR", "SEK", "NOK", "GBP", "USD"])
            .filter { seen.insert($0).inserted }
    }

    enum TotalInput: Equatable {
        case value(Decimal?)
        case invalid
    }

    /// The total typed as text, read the same way in every locale: blank = no total. Spaces
    /// and currency symbols are ignored and a leading "-" is allowed. If the last "." or ","
    /// is followed by exactly 1–2 digits it is the decimal separator and every other "." or
    /// "," is a grouping separator; otherwise all of them are grouping separators and the
    /// amount is whole. So "12.34", "12,34", "$12.34" and "12,34 €" are 12.34; "1.234,56"
    /// and "1,234.56" are 1234.56; "1,234" and "1.234" are 1234. Anything else (letters, no
    /// digits) is invalid. Locale-independent on purpose: a lenient locale parse read
    /// "12.34" as 1234 in comma-decimal locales.
    static func parseTotal(_ text: String) -> TotalInput {
        guard let value = trimmed(text) else { return .value(nil) }
        var body = String.UnicodeScalarView()
        for scalar in value.unicodeScalars {
            if scalar.properties.generalCategory == .currencySymbol || scalar.properties.isWhitespace {
                continue
            }
            body.append(scalar)
        }
        var chars = Array(String(body))
        var sign = ""
        if chars.first == "-" || chars.first == "\u{2212}" { // hyphen-minus or minus sign
            sign = "-"
            chars.removeFirst()
        }
        let isSeparator: (Character) -> Bool = { $0 == "." || $0 == "," }
        guard chars.contains(where: isDigit),
              chars.allSatisfy({ isDigit($0) || isSeparator($0) })
        else { return .invalid }

        var whole = chars
        var fraction: [Character] = []
        if let last = chars.lastIndex(where: isSeparator) {
            let after = chars[(last + 1)...]
            if (1...2).contains(after.count) {
                whole = Array(chars[..<last])
                fraction = Array(after)
            }
        }
        let digits = String(whole.filter(isDigit))
        let number = sign + (digits.isEmpty ? "0" : digits) + (fraction.isEmpty ? "" : "." + String(fraction))
        guard let amount = Decimal(string: number, locale: Locale(identifier: "en_US_POSIX")) else {
            return .invalid
        }
        return .value(amount)
    }

    private static func isDigit(_ c: Character) -> Bool { c.isASCII && c.isNumber }

    /// The text the total field starts with, e.g. "12.34" (no currency symbol, which the
    /// field shows separately).
    static func totalText(_ total: Decimal?, locale: Locale) -> String {
        guard let total else { return "" }
        return total.formatted(.number.precision(.fractionLength(2...10)).grouping(.never).locale(locale))
    }
}
