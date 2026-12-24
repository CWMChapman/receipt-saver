import Foundation
import SwiftData
import Testing
@testable import ReceiptCore

@Suite struct WarrantyTests {
    /// A database written by the app's first version opens with everything still in it.
    @Test func upgradesAVersionOneDatabase() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Upgrade-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("default.store")
        let id = UUID()
        let bought = Date(timeIntervalSince1970: 1_795_000_000)
        try {
            let schema = Schema(versionedSchema: SchemaV1.self)
            let container = try ModelContainer(
                for: schema, configurations: [ModelConfiguration(schema: schema, url: file, cloudKitDatabase: .none)])
            let context = ModelContext(container)
            let old = SchemaV1.Receipt()
            old.id = id
            old.merchantName = "Jysk"
            old.total = Decimal(string: "920.50")
            old.purchaseDate = bought
            old.pageFileNames = ["page-0.heic", "page-1.heic"]
            old.tagNames = ["HSA"]
            old.userEditedFields = ["total"]
            old.returnStatusRaw = ReturnStatus.open.rawValue
            old.barcodes = [DetectedBarcode(symbology: "code128", payload: "0035", pageIndex: 1, boundingBox: .zero)]
            context.insert(old)
            let policy = SchemaV1.MerchantPolicy()
            policy.normalizedMerchantName = "jysk"
            policy.returnWindowDays = 100
            context.insert(policy)
            try context.save()
        }()

        let store = ReceiptStore(
            modelContainer: try makeModelContainer(inMemory: false, url: file), imageStore: ImageStore(root: folder))
        let record = try #require(await store.snapshot(id))
        #expect(record.merchantName == "Jysk")
        #expect(record.total == Decimal(string: "920.50"))
        #expect(record.purchaseDate == bought)
        #expect(record.pageFileNames == ["page-0.heic", "page-1.heic"])
        #expect(record.tagNames == ["HSA"])
        #expect(record.userEditedFields == ["total"])
        #expect(record.returnStatus == .open)
        #expect(record.barcodes.map(\.payload) == ["0035"])
        #expect(record.warrantyUntil == nil)
        #expect(try await store.allPolicies().map(\.returnWindowDays) == [100])

        try await store.setWarranty(until: bought, on: id)
        #expect(try await store.snapshot(id)?.warrantyUntil == bought)
        #expect(try await store.warranties() == [Warranty(id: id, merchantName: "Jysk", until: bought)])
    }

    @Test func recordsFromBeforeWarrantiesStillDecode() throws {
        var json = try #require(JSONSerialization.jsonObject(
            with: JSONEncoder().encode(ReceiptRecord(Receipt()))) as? [String: Any])
        json["warrantyUntil"] = nil
        let old = try JSONDecoder().decode(ReceiptRecord.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(old.warrantyUntil == nil)
    }

    @Test func aRecordKeepsItsWarranty() throws {
        let receipt = Receipt()
        receipt.warrantyUntil = Date(timeIntervalSince1970: 1_900_000_000)
        let copy = Receipt()
        ReceiptRecord(receipt).write(to: copy)
        #expect(copy.warrantyUntil == receipt.warrantyUntil)
    }

    @Test func yearsRunToTheEndOfTheDay() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Copenhagen")!
        func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int = 0, _ s: Int = 0) -> Date {
            calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min, second: s))!
        }
        #expect(Warranty.end(purchase: date(2026, 11, 24, 12), years: 2, calendar: calendar) == date(2028, 11, 24, 23, 59, 59))
        #expect(Warranty.end(purchase: date(2028, 2, 29, 12), years: 1, calendar: calendar) == date(2029, 2, 28, 23, 59, 59))
    }
}
