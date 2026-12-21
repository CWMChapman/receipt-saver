import Foundation
import SwiftData
import Testing
@testable import ReceiptCore

@Suite struct ModelTests {
    @Test func newReceiptDefaults() {
        let receipt = Receipt()
        #expect(receipt.collection == .personal)
        #expect(receipt.returnStatus == .none)
        #expect(receipt.needsReview == true)
        #expect(receipt.tagNames == [])
        #expect(receipt.currencyCode == "USD")
        #expect(receipt.createdAt == receipt.modifiedAt)
    }

    @Test func roundTripsThroughContainer() throws {
        let container = try makeModelContainer(inMemory: true)
        let context = ModelContext(container)
        let receipt = Receipt()
        let barcodes = [
            DetectedBarcode(symbology: "QR", payload: "abc", pageIndex: 0,
                            boundingBox: CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.4)),
            DetectedBarcode(symbology: "Code128", payload: "12345", pageIndex: 1,
                            boundingBox: CGRect(x: 0.5, y: 0.5, width: 0.2, height: 0.1)),
        ]
        receipt.barcodes = barcodes
        receipt.total = Decimal(string: "42.18")
        receipt.tagNames = ["HSA"]
        receipt.returnStatus = .open
        context.insert(receipt)
        try context.save()

        let fetched = try ModelContext(container).fetch(FetchDescriptor<Receipt>())
        #expect(fetched.count == 1)
        let got = try #require(fetched.first)
        #expect(got.id == receipt.id)
        #expect(got.barcodes == barcodes)
        #expect(got.total == Decimal(string: "42.18"))
        #expect(got.tagNames == ["HSA"])
        #expect(got.returnStatus == .open)
        #expect(got.collection == .personal)
    }
}
