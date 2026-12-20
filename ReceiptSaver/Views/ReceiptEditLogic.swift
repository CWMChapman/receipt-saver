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
        /// Remove it, so the map doesn't show a place the address no longer names.
        case clear
        case set(latitude: Double, longitude: Double)
    }

    /// What to do with the location. Only a cleared address or a definitive not-found for a
    /// changed address clears it; a failed lookup never does.
    static func locationDecision(
        address: String?, addressChanged: Bool, outcome: GeocodeOutcome?
    ) -> LocationDecision {
        guard address != nil else { return addressChanged ? .clear : .keep }
        switch outcome {
        case .found(let latitude, let longitude): return .set(latitude: latitude, longitude: longitude)
        case .notFound: return addressChanged ? .clear : .keep
        case .failed, nil: return .keep
        }
    }

    enum TotalInput: Equatable {
        case value(Decimal?)
        case invalid
    }

    /// The total typed as text: blank = no total; accepts "$12.34", "12.34", "1,234.50"
    /// (per `locale`). Anything else is invalid.
    static func parseTotal(_ text: String, currencyCode: String, locale: Locale) -> TotalInput {
        guard let value = trimmed(text) else { return .value(nil) }
        if let amount = try? Decimal(value, format: .currency(code: currencyCode).locale(locale)) {
            return .value(amount)
        }
        if let amount = try? Decimal(value, format: .number.locale(locale)) {
            return .value(amount)
        }
        return .invalid
    }

    /// The text the total field starts with, e.g. "12.34" (no currency symbol, which the
    /// field shows separately).
    static func totalText(_ total: Decimal?, locale: Locale) -> String {
        guard let total else { return "" }
        return total.formatted(.number.precision(.fractionLength(2...10)).grouping(.never).locale(locale))
    }
}
