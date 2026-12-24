import Foundation

/// What a save by `ReceiptStore` did to receipts.
public enum ReceiptChange: Sendable, Equatable {
    /// These receipts were added or edited.
    case changed(Set<UUID>)
    /// These receipts are gone.
    case deleted(Set<UUID>)
}
