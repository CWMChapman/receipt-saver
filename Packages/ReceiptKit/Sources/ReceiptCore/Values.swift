import CoreGraphics
import Foundation

public enum CollectionID: String, Codable, Sendable {
    case personal, family
}

public enum ReturnStatus: String, Codable, Sendable {
    case none, open, returned, kept
}

public enum ReceiptField: String, Codable, Sendable, CaseIterable {
    case merchantName, merchantAddress, purchaseDate, total, currencyCode, returnByDate, location
}

public struct DetectedBarcode: Codable, Hashable, Sendable {
    public var symbology: String
    public var payload: String
    public var pageIndex: Int
    /// Normalized 0-1 coordinates.
    public var boundingBox: CGRect

    public init(symbology: String, payload: String, pageIndex: Int, boundingBox: CGRect) {
        self.symbology = symbology
        self.payload = payload
        self.pageIndex = pageIndex
        self.boundingBox = boundingBox
    }
}
