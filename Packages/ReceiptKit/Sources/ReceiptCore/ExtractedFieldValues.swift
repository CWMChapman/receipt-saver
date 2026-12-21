import Foundation

/// Values read from a scan by the processing pipeline. Every field is optional:
/// nil means "nothing found", never "clear the field".
/// `ReceiptStore.applyExtracted` skips fields the user has edited.
public struct ExtractedFieldValues: Sendable, Equatable {
    public var merchantName: String?
    public var merchantAddress: String?
    public var purchaseDate: Date?
    public var total: Decimal?
    public var currencyCode: String?
    public var recognizedText: String?
    public var barcodes: [DetectedBarcode]?
    public var latitude: Double?
    public var longitude: Double?

    public init(
        merchantName: String? = nil,
        merchantAddress: String? = nil,
        purchaseDate: Date? = nil,
        total: Decimal? = nil,
        currencyCode: String? = nil,
        recognizedText: String? = nil,
        barcodes: [DetectedBarcode]? = nil,
        latitude: Double? = nil,
        longitude: Double? = nil
    ) {
        self.merchantName = merchantName
        self.merchantAddress = merchantAddress
        self.purchaseDate = purchaseDate
        self.total = total
        self.currencyCode = currencyCode
        self.recognizedText = recognizedText
        self.barcodes = barcodes
        self.latitude = latitude
        self.longitude = longitude
    }
}
