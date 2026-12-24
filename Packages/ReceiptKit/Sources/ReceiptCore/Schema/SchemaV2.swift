import Foundation
import SwiftData

/// Adds `warrantyUntil`.
public enum SchemaV2: VersionedSchema {
    public static let versionIdentifier = Schema.Version(2, 0, 0)
    public static var models: [any PersistentModel.Type] { [Receipt.self, MerchantPolicy.self] }

    @Model
    public final class Receipt {
        public var id: UUID = UUID()
        public var collectionIDRaw: String = CollectionID.personal.rawValue
        public var createdAt: Date = Date.now
        public var modifiedAt: Date = Date.now
        public var purchaseDate: Date?
        public var merchantName: String?
        public var merchantAddress: String?
        public var latitude: Double?
        public var longitude: Double?
        public var total: Decimal?
        public var currencyCode: String = "USD"
        public var recognizedText: String = ""
        public var pageFileNames: [String] = []
        public var barcodes: [DetectedBarcode] = []
        public var preferredBarcodeIndex: Int?
        public var returnByDate: Date?
        public var returnStatusRaw: String = ReturnStatus.none.rawValue
        /// The last second of the warranty's last day.
        public var warrantyUntil: Date?
        public var notes: String?
        public var needsReview: Bool = true
        public var userEditedFields: [String] = []
        public var tagNames: [String] = []
        /// When processing last finished (blank scans included). Nil until then, so
        /// receipts whose processing was interrupted can be found and run again.
        public var processedAt: Date?

        public var collection: CollectionID {
            get { CollectionID(rawValue: collectionIDRaw) ?? .personal }
            set { collectionIDRaw = newValue.rawValue }
        }

        public var returnStatus: ReturnStatus {
            get { ReturnStatus(rawValue: returnStatusRaw) ?? .none }
            set { returnStatusRaw = newValue.rawValue }
        }

        public init() {
            let now = Date.now
            createdAt = now
            modifiedAt = now
        }
    }

    @Model
    public final class MerchantPolicy {
        public var id: UUID = UUID()
        public var collectionIDRaw: String = CollectionID.personal.rawValue
        public var createdAt: Date = Date.now
        public var modifiedAt: Date = Date.now
        public var normalizedMerchantName: String = ""
        public var returnWindowDays: Int = 0

        public var collection: CollectionID {
            get { CollectionID(rawValue: collectionIDRaw) ?? .personal }
            set { collectionIDRaw = newValue.rawValue }
        }

        public init() {
            let now = Date.now
            createdAt = now
            modifiedAt = now
        }
    }
}

public typealias Receipt = SchemaV2.Receipt
public typealias MerchantPolicy = SchemaV2.MerchantPolicy
