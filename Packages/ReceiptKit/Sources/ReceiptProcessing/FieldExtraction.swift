import ReceiptCore

/// Turns recognized receipt text into field values.
/// Implementations: `HeuristicExtractor` (fallback) and, later, the on-device model.
public protocol FieldExtractor: Sendable {
    func extract(from text: String) async throws -> ExtractedFieldValues
}
