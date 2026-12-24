import Foundation

/// A plain, Sendable copy of a `Receipt` (archive now, sync later).
public struct ReceiptRecord: Codable, Equatable, Sendable {
    public var id: UUID
    public var collection: CollectionID
    public var createdAt: Date
    public var modifiedAt: Date
    public var purchaseDate: Date?
    public var merchantName: String?
    public var merchantAddress: String?
    public var latitude: Double?
    public var longitude: Double?
    public var total: Decimal?
    public var currencyCode: String
    public var recognizedText: String
    public var pageFileNames: [String]
    public var barcodes: [DetectedBarcode]
    public var preferredBarcodeIndex: Int?
    public var returnByDate: Date?
    public var returnStatus: ReturnStatus
    public var notes: String?
    public var needsReview: Bool
    public var userEditedFields: [String]
    public var tagNames: [String]
    /// Optional in the archive: older archives have no such key and decode as nil.
    public var processedAt: Date?
    /// Optional in the archive for the same reason.
    public var warrantyUntil: Date?

    public init(_ receipt: Receipt) {
        id = receipt.id
        collection = receipt.collection
        createdAt = receipt.createdAt
        modifiedAt = receipt.modifiedAt
        purchaseDate = receipt.purchaseDate
        merchantName = receipt.merchantName
        merchantAddress = receipt.merchantAddress
        latitude = receipt.latitude
        longitude = receipt.longitude
        total = receipt.total
        currencyCode = receipt.currencyCode
        recognizedText = receipt.recognizedText
        pageFileNames = receipt.pageFileNames
        barcodes = receipt.barcodes
        preferredBarcodeIndex = receipt.preferredBarcodeIndex
        returnByDate = receipt.returnByDate
        returnStatus = receipt.returnStatus
        notes = receipt.notes
        needsReview = receipt.needsReview
        userEditedFields = receipt.userEditedFields
        tagNames = receipt.tagNames
        processedAt = receipt.processedAt
        warrantyUntil = receipt.warrantyUntil
    }

    /// Copies every field, `id` and timestamps included, onto the model.
    func write(to receipt: Receipt) {
        receipt.id = id
        receipt.collection = collection
        receipt.createdAt = createdAt
        receipt.modifiedAt = modifiedAt
        receipt.purchaseDate = purchaseDate
        receipt.merchantName = merchantName
        receipt.merchantAddress = merchantAddress
        receipt.latitude = latitude
        receipt.longitude = longitude
        receipt.total = total
        receipt.currencyCode = currencyCode
        receipt.recognizedText = recognizedText
        receipt.pageFileNames = pageFileNames
        receipt.barcodes = barcodes
        receipt.preferredBarcodeIndex = preferredBarcodeIndex
        receipt.returnByDate = returnByDate
        receipt.returnStatus = returnStatus
        receipt.notes = notes
        receipt.needsReview = needsReview
        receipt.userEditedFields = userEditedFields
        receipt.tagNames = tagNames
        receipt.processedAt = processedAt
        receipt.warrantyUntil = warrantyUntil
    }
}

/// A plain, Sendable copy of a `MerchantPolicy`.
public struct MerchantPolicyRecord: Codable, Equatable, Sendable {
    public var id: UUID
    public var collection: CollectionID
    public var createdAt: Date
    public var modifiedAt: Date
    public var normalizedMerchantName: String
    public var returnWindowDays: Int

    public init(_ policy: MerchantPolicy) {
        id = policy.id
        collection = policy.collection
        createdAt = policy.createdAt
        modifiedAt = policy.modifiedAt
        normalizedMerchantName = policy.normalizedMerchantName
        returnWindowDays = policy.returnWindowDays
    }

    /// Copies every field, `id` and timestamps included, onto the model.
    func write(to policy: MerchantPolicy) {
        policy.id = id
        policy.collection = collection
        policy.createdAt = createdAt
        policy.modifiedAt = modifiedAt
        policy.normalizedMerchantName = normalizedMerchantName
        policy.returnWindowDays = returnWindowDays
    }
}
