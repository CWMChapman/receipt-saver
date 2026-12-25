import CoreGraphics
import Foundation
import SwiftData
import Testing
@testable import ReceiptCore

private func makePage(gray: CGFloat = 0.5) -> CGImage {
    let ctx = CGContext(
        data: nil, width: 60, height: 120, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(CGColor(gray: gray, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: 60, height: 120))
    return ctx.makeImage()!
}

/// An in-memory container plus an ImageStore on a unique temp folder, removed afterwards.
private func withStore(_ body: (ReceiptStore, ImageStore) async throws -> Void) async throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("ReceiptStoreTests-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    let images = ImageStore(root: root)
    let store = ReceiptStore(modelContainer: try makeModelContainer(inMemory: true), imageStore: images)
    try await body(store, images)
}

private func day(_ y: Int, _ m: Int, _ d: Int) -> Date {
    Calendar.current.date(from: DateComponents(year: y, month: m, day: d, hour: 12))!
}

@Suite struct ReceiptStoreTests {
    @Test func createSavesImagesThenModel() async throws {
        try await withStore { store, images in
            let pages = [makePage(), makePage(gray: 0.2)]
            let id = try await store.createReceipt(pages: pages, collection: .personal)
            let record = try #require(try await store.snapshot(id))
            #expect(record.id == id)
            #expect(record.needsReview)
            #expect(record.collection == .personal)
            #expect(record.pageFileNames.count == pages.count)
            for name in record.pageFileNames {
                #expect(FileManager.default.fileExists(atPath: images.url(for: name, receipt: id).path))
            }
        }
    }

    /// The default currency stands until the receipt says otherwise.
    @Test func theDefaultCurrencyIsForReceiptsWithoutOne() async throws {
        try await withStore { store, _ in
            let id = try await store.createReceipt(pages: [makePage()], collection: .personal, currencyCode: "DKK")
            #expect(try await store.snapshot(id)?.currencyCode == "DKK")
            _ = try await store.applyExtracted(ExtractedFieldValues(total: 12.5), to: id)
            #expect(try await store.snapshot(id)?.currencyCode == "DKK")
            _ = try await store.applyExtracted(ExtractedFieldValues(currencyCode: "EUR"), to: id)
            #expect(try await store.snapshot(id)?.currencyCode == "EUR")
        }
    }

    @Test func userEditBlocksExtraction() async throws {
        try await withStore { store, _ in
            let id = try await store.createReceipt(pages: [makePage()], collection: .personal)
            var edits = FieldEdits()
            edits.merchantName = "Costco"
            try await store.applyUserEdits(edits, to: id)
            let applied = try await store.applyExtracted(
                ExtractedFieldValues(merchantName: "COSTCO WHOLESALE", total: 12.5), to: id)
            #expect(applied)
            let record = try #require(try await store.snapshot(id))
            #expect(record.merchantName == "Costco")
            #expect(record.total == 12.5)
            #expect(record.userEditedFields.contains(ReceiptField.merchantName.rawValue))
        }
    }

    @Test func extractionAppliesToUneditedFields() async throws {
        try await withStore { store, _ in
            let id = try await store.createReceipt(pages: [makePage()], collection: .personal)
            let barcode = DetectedBarcode(symbology: "code128", payload: "123", pageIndex: 0,
                                          boundingBox: CGRect(x: 0, y: 0, width: 0.5, height: 0.1))
            let applied = try await store.applyExtracted(ExtractedFieldValues(
                merchantName: "Trader Joe's", merchantAddress: "1 Main St",
                purchaseDate: day(2026, 12, 1), total: 42, currencyCode: "USD",
                recognizedText: "TRADER JOES", barcodes: [barcode],
                latitude: 40.1, longitude: -73.2), to: id)
            #expect(applied)
            let r = try #require(try await store.snapshot(id))
            #expect(r.merchantName == "Trader Joe's")
            #expect(r.merchantAddress == "1 Main St")
            #expect(r.purchaseDate == day(2026, 12, 1))
            #expect(r.total == 42)
            #expect(r.recognizedText == "TRADER JOES")
            #expect(r.barcodes == [barcode])
            #expect(r.latitude == 40.1 && r.longitude == -73.2)
            #expect(r.userEditedFields.isEmpty)
            #expect(r.needsReview) // only markReviewed clears it
            #expect(r.returnByDate == nil) // no policy for this store
        }
    }

    @Test func settingWindowAppliesToOtherOpenReceipts() async throws {
        try await withStore { store, _ in
            let a = try await store.createReceipt(pages: [makePage()], collection: .personal)
            let b = try await store.createReceipt(pages: [makePage()], collection: .family)
            _ = try await store.applyExtracted(
                ExtractedFieldValues(merchantName: "TARGET #1234", purchaseDate: day(2026, 12, 1)), to: a)
            _ = try await store.applyExtracted(
                ExtractedFieldValues(merchantName: "Target Store T-99", purchaseDate: day(2026, 11, 1)), to: b)

            try await store.setReturnWindow(days: 90, forMerchantOf: a)

            let ra = try #require(try await store.snapshot(a))
            let rb = try #require(try await store.snapshot(b))
            #expect(ra.returnByDate == ReturnWindow.returnBy(purchase: day(2026, 12, 1), windowDays: 90, calendar: .current))
            #expect(rb.returnByDate == ReturnWindow.returnBy(purchase: day(2026, 11, 1), windowDays: 90, calendar: .current))
            #expect(ra.returnStatus == .open && rb.returnStatus == .open)

            // A later extraction for a new Target receipt picks up the stored policy.
            let c = try await store.createReceipt(pages: [makePage()], collection: .personal)
            _ = try await store.applyExtracted(
                ExtractedFieldValues(merchantName: "target", purchaseDate: day(2026, 12, 10)), to: c)
            let rc = try #require(try await store.snapshot(c))
            #expect(rc.returnByDate == ReturnWindow.returnBy(purchase: day(2026, 12, 10), windowDays: 90, calendar: .current))
            #expect(rc.returnStatus == .open)
        }
    }

    @Test func settingWindowSkipsUserEditedAndClosedReceipts() async throws {
        try await withStore { store, _ in
            let a = try await store.createReceipt(pages: [makePage()], collection: .personal)
            let edited = try await store.createReceipt(pages: [makePage()], collection: .personal)
            let returned = try await store.createReceipt(pages: [makePage()], collection: .personal)
            for id in [a, edited, returned] {
                _ = try await store.applyExtracted(
                    ExtractedFieldValues(merchantName: "Target", purchaseDate: day(2026, 12, 1)), to: id)
            }
            var edits = FieldEdits()
            edits.returnByDate = day(2027, 1, 5)
            try await store.applyUserEdits(edits, to: edited)
            try await store.setReturnStatus(.returned, on: returned)

            try await store.setReturnWindow(days: 30, forMerchantOf: a)

            #expect(try await store.snapshot(edited)?.returnByDate == day(2027, 1, 5))
            let r = try #require(try await store.snapshot(returned))
            #expect(r.returnByDate == nil)
            #expect(r.returnStatus == .returned)

            // Updating the window updates the same policy rather than adding another.
            try await store.setReturnWindow(days: 60, forMerchantOf: a)
            #expect(try await store.snapshot(a)?.returnByDate
                    == ReturnWindow.returnBy(purchase: day(2026, 12, 1), windowDays: 60, calendar: .current))
            #expect(try await store.policyCount() == 1)
        }
    }

    @Test func setReturnWindowWithoutMerchantThrows() async throws {
        try await withStore { store, _ in
            let id = try await store.createReceipt(pages: [makePage()], collection: .personal)
            await #expect(throws: ReceiptStoreError.noMerchant) {
                try await store.setReturnWindow(days: 30, forMerchantOf: id)
            }
        }
    }

    @Test func purchaseDateEditRecomputesReturnBy() async throws {
        try await withStore { store, _ in
            let id = try await store.createReceipt(pages: [makePage()], collection: .personal)
            _ = try await store.applyExtracted(
                ExtractedFieldValues(merchantName: "Target", purchaseDate: day(2026, 12, 1)), to: id)
            try await store.setReturnWindow(days: 30, forMerchantOf: id)
            var edits = FieldEdits()
            edits.purchaseDate = day(2026, 12, 5)
            edits.notes = "gift"
            try await store.applyUserEdits(edits, to: id)
            let r = try #require(try await store.snapshot(id))
            #expect(r.returnByDate == ReturnWindow.returnBy(purchase: day(2026, 12, 5), windowDays: 30, calendar: .current))
            #expect(r.notes == "gift")
            #expect(r.userEditedFields == [ReceiptField.purchaseDate.rawValue])

            var clear = FieldEdits()
            clear.notes = .some(nil)
            try await store.applyUserEdits(clear, to: id)
            #expect(try await store.snapshot(id)?.notes == nil)
        }
    }

    @Test func changingMerchantToNoPolicyClearsReturnBy() async throws {
        try await withStore { store, _ in
            let id = try await store.createReceipt(pages: [makePage()], collection: .personal)
            _ = try await store.applyExtracted(
                ExtractedFieldValues(merchantName: "Target", purchaseDate: day(2026, 12, 1)), to: id)
            try await store.setReturnWindow(days: 30, forMerchantOf: id)
            #expect(try await store.snapshot(id)?.returnByDate != nil)

            var edits = FieldEdits()
            edits.merchantName = "Corner Deli"
            try await store.applyUserEdits(edits, to: id)
            var r = try #require(try await store.snapshot(id))
            #expect(r.returnByDate == nil)
            #expect(r.returnStatus == .none)

            // Extraction changing the merchant back re-applies the policy.
            let other = try await store.createReceipt(pages: [makePage()], collection: .personal)
            _ = try await store.applyExtracted(
                ExtractedFieldValues(merchantName: "Target", purchaseDate: day(2026, 12, 1)), to: other)
            #expect(try await store.snapshot(other)?.returnStatus == .open)
            _ = try await store.applyExtracted(ExtractedFieldValues(merchantName: "Corner Deli"), to: other)
            r = try #require(try await store.snapshot(other))
            #expect(r.returnByDate == nil)
            #expect(r.returnStatus == .none)
        }
    }

    @Test func clearingPurchaseDateClearsReturnBy() async throws {
        try await withStore { store, _ in
            let id = try await store.createReceipt(pages: [makePage()], collection: .personal)
            let kept = try await store.createReceipt(pages: [makePage()], collection: .personal)
            let pinned = try await store.createReceipt(pages: [makePage()], collection: .personal)
            for r in [id, kept, pinned] {
                _ = try await store.applyExtracted(
                    ExtractedFieldValues(merchantName: "Target", purchaseDate: day(2026, 12, 1)), to: r)
            }
            try await store.setReturnWindow(days: 30, forMerchantOf: id)
            try await store.setReturnStatus(.kept, on: kept)
            var pin = FieldEdits()
            pin.returnByDate = day(2027, 2, 1)
            try await store.applyUserEdits(pin, to: pinned)

            var clear = FieldEdits()
            clear.purchaseDate = .some(nil)
            for r in [id, kept, pinned] { try await store.applyUserEdits(clear, to: r) }

            let a = try #require(try await store.snapshot(id))
            #expect(a.returnByDate == nil)
            #expect(a.returnStatus == .none)
            let k = try #require(try await store.snapshot(kept))
            #expect(k.returnByDate != nil) // .kept is never touched
            #expect(k.returnStatus == .kept)
            #expect(try await store.snapshot(pinned)?.returnByDate == day(2027, 2, 1))
        }
    }

    @Test func deleteMissingIdRemovesOrphanFolder() async throws {
        try await withStore { store, images in
            let id = UUID()
            _ = try await images.savePages([makePage()], for: id)
            try await store.delete(id)
            #expect(!FileManager.default.fileExists(atPath: images.folder(for: id).path))
            try await store.delete(id) // already gone: still success
        }
    }

    @Test func userSetReturnByOpensStatus() async throws {
        try await withStore { store, _ in
            let id = try await store.createReceipt(pages: [makePage()], collection: .personal)
            let kept = try await store.createReceipt(pages: [makePage()], collection: .personal)
            try await store.setReturnStatus(.kept, on: kept)
            var edits = FieldEdits()
            edits.returnByDate = day(2027, 1, 15)
            try await store.applyUserEdits(edits, to: id)
            try await store.applyUserEdits(edits, to: kept)
            let r = try #require(try await store.snapshot(id))
            #expect(r.returnByDate == day(2027, 1, 15))
            #expect(r.returnStatus == .open)
            #expect(try await store.snapshot(kept)?.returnStatus == .kept)
        }
    }

    @Test func userClearedReturnByResetsStatus() async throws {
        try await withStore { store, _ in
            let id = try await store.createReceipt(pages: [makePage()], collection: .personal)
            let returned = try await store.createReceipt(pages: [makePage()], collection: .personal)
            var set = FieldEdits()
            set.returnByDate = day(2027, 1, 15)
            try await store.applyUserEdits(set, to: id)
            try await store.applyUserEdits(set, to: returned)
            try await store.setReturnStatus(.returned, on: returned)

            var clear = FieldEdits()
            clear.returnByDate = .some(nil)
            try await store.applyUserEdits(clear, to: id)
            try await store.applyUserEdits(clear, to: returned)
            let r = try #require(try await store.snapshot(id))
            #expect(r.returnByDate == nil)
            #expect(r.returnStatus == .none)
            #expect(try await store.snapshot(returned)?.returnStatus == .returned)
        }
    }

    @Test func reextractionClearsOutOfRangePreferredBarcode() async throws {
        try await withStore { store, _ in
            let id = try await store.createReceipt(pages: [makePage()], collection: .personal)
            let codes = (0..<3).map {
                DetectedBarcode(symbology: "qr", payload: "\($0)", pageIndex: 0,
                                boundingBox: CGRect(x: 0, y: 0, width: 0.1, height: 0.1))
            }
            _ = try await store.applyExtracted(ExtractedFieldValues(barcodes: codes), to: id)
            try await store.setPreferredBarcode(index: 1, on: id)

            // Still valid: kept.
            _ = try await store.applyExtracted(ExtractedFieldValues(barcodes: Array(codes.prefix(2))), to: id)
            #expect(try await store.snapshot(id)?.preferredBarcodeIndex == 1)

            // Out of range: cleared.
            _ = try await store.applyExtracted(ExtractedFieldValues(barcodes: [codes[0]]), to: id)
            #expect(try await store.snapshot(id)?.preferredBarcodeIndex == nil)
        }
    }

    @Test func deleteRemovesFilesAndModel() async throws {
        try await withStore { store, images in
            let id = try await store.createReceipt(pages: [makePage()], collection: .personal)
            #expect(FileManager.default.fileExists(atPath: images.folder(for: id).path))
            try await store.delete(id)
            #expect(try await store.snapshot(id) == nil)
            #expect(!FileManager.default.fileExists(atPath: images.folder(for: id).path))
        }
    }

    @Test func applyExtractedOnDeletedReturnsFalse() async throws {
        try await withStore { store, images in
            let id = try await store.createReceipt(pages: [makePage()], collection: .personal)
            try await store.delete(id)
            let applied = try await store.applyExtracted(ExtractedFieldValues(merchantName: "Target"), to: id)
            #expect(!applied)
            #expect(try await store.snapshot(id) == nil)
            #expect(!FileManager.default.fileExists(atPath: images.folder(for: id).path))
        }
    }

    @Test func simpleSettersUpdateRecord() async throws {
        try await withStore { store, _ in
            let id = try await store.createReceipt(pages: [makePage()], collection: .personal)
            let before = try #require(try await store.snapshot(id)).modifiedAt
            try await Task.sleep(for: .milliseconds(20))
            try await store.setTags(["HSA", "Tax"], on: id)
            try await store.setPreferredBarcode(index: 1, on: id)
            try await store.move(id, to: .family)
            try await store.markReviewed(id)
            let r = try #require(try await store.snapshot(id))
            #expect(r.tagNames == ["HSA", "Tax"])
            #expect(r.preferredBarcodeIndex == 1)
            #expect(r.collection == .family)
            #expect(!r.needsReview)
            #expect(r.modifiedAt > before)
        }
    }

    @Test func missingReceiptThrowsNotFound() async throws {
        try await withStore { store, _ in
            await #expect(throws: ReceiptStoreError.notFound) {
                try await store.setTags(["HSA"], on: UUID())
            }
        }
    }

    @Test func recordRoundTripsThroughJSON() async throws {
        try await withStore { store, _ in
            let id = try await store.createReceipt(pages: [makePage()], collection: .personal)
            _ = try await store.applyExtracted(
                ExtractedFieldValues(merchantName: "Target", purchaseDate: day(2026, 12, 1), total: Decimal(string: "9.99")), to: id)
            let record = try #require(try await store.snapshot(id))
            let decoded = try JSONDecoder().decode(ReceiptRecord.self, from: JSONEncoder().encode(record))
            #expect(decoded == record)
        }
    }

    // MARK: - Archive import (Ruling R17)

    /// A receipt with most fields set, read back as a record from its own store.
    private func sampleRecord(in store: ReceiptStore) async throws -> ReceiptRecord {
        let id = try await store.createReceipt(pages: [makePage()], collection: .family)
        _ = try await store.applyExtracted(ExtractedFieldValues(
            merchantName: "Target", merchantAddress: "1 Main St", purchaseDate: day(2026, 12, 1),
            total: Decimal(string: "42.18"), currencyCode: "USD", recognizedText: "TARGET",
            barcodes: [DetectedBarcode(symbology: "qr", payload: "abc", pageIndex: 0,
                                       boundingBox: CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.4))],
            latitude: 1.5, longitude: -2.5), to: id)
        var edits = FieldEdits()
        edits.returnByDate = day(2027, 1, 2)
        edits.notes = "keep box"
        try await store.applyUserEdits(edits, to: id)
        try await store.setTags(["HSA", "Tax"], on: id)
        return try #require(try await store.snapshot(id))
    }

    @Test func importRecordInsertsVerbatimKeepingTimestamps() async throws {
        try await withStore { source, _ in
            var record = try await sampleRecord(in: source)
            record.createdAt = Date(timeIntervalSinceReferenceDate: 800_000_000.123456)
            record.modifiedAt = Date(timeIntervalSinceReferenceDate: 800_000_100.654321)
            try await withStore { store, _ async throws in
                #expect(try await store.importRecord(record) == .added)
                #expect(try await store.snapshot(record.id) == record)
                #expect(try await store.allRecords() == [record])
            }
        }
    }

    @Test func importRecordNewerUpdates() async throws {
        try await withStore { store, _ in
            let record = try await sampleRecord(in: store)
            var newer = record
            newer.notes = "from archive"
            newer.tagNames = ["Warranty"]
            newer.returnStatus = .returned
            newer.modifiedAt = record.modifiedAt.addingTimeInterval(10)
            #expect(try await store.importRecord(newer) == .updated)
            #expect(try await store.snapshot(record.id) == newer)
            #expect(try await store.allRecords().count == 1)
        }
    }

    @Test func importRecordOlderOrEqualSkips() async throws {
        try await withStore { store, _ in
            let record = try await sampleRecord(in: store)
            #expect(try await store.importRecord(record) == .skipped)
            var older = record
            older.notes = "stale"
            older.modifiedAt = record.modifiedAt.addingTimeInterval(-10)
            #expect(try await store.importRecord(older) == .skipped)
            #expect(try await store.snapshot(record.id) == record)
            #expect(try await store.allRecords().count == 1)
        }
    }

    @Test func importPolicyMatchesByIdNewerWins() async throws {
        try await withStore { source, _ in
            let id = try await source.createReceipt(pages: [makePage()], collection: .personal)
            _ = try await source.applyExtracted(
                ExtractedFieldValues(merchantName: "Target", purchaseDate: day(2026, 12, 1)), to: id)
            try await source.setReturnWindow(days: 30, forMerchantOf: id)
            let policy = try #require(try await source.allPolicies().first)

            try await withStore { store, _ async throws in
                #expect(try await store.importPolicy(policy) == .added)
                #expect(try await store.allPolicies() == [policy])
                #expect(try await store.importPolicy(policy) == .skipped)
                var older = policy
                older.returnWindowDays = 5
                older.modifiedAt = policy.modifiedAt.addingTimeInterval(-1)
                #expect(try await store.importPolicy(older) == .skipped)
                var newer = policy
                newer.returnWindowDays = 90
                newer.modifiedAt = policy.modifiedAt.addingTimeInterval(1)
                #expect(try await store.importPolicy(newer) == .updated)
                #expect(try await store.allPolicies() == [newer])
            }
        }
    }

    @Test func importOutcomePreviewMatchesImport() async throws {
        try await withStore { store, _ in
            let record = try await sampleRecord(in: store)
            #expect(try await store.importOutcome(for: record) == .skipped)
            var newer = record
            newer.modifiedAt = record.modifiedAt.addingTimeInterval(1)
            #expect(try await store.importOutcome(for: newer) == .updated)
            var other = record
            other.id = UUID()
            #expect(try await store.importOutcome(for: other) == .added)
            // A preview writes nothing.
            #expect(try await store.allRecords() == [record])
        }
    }

    @Test func recomputeAppliesImportedPolicyToLocalReceipts() async throws {
        try await withStore { source, _ in
            let s = try await source.createReceipt(pages: [makePage()], collection: .personal)
            _ = try await source.applyExtracted(
                ExtractedFieldValues(merchantName: "Target", purchaseDate: day(2026, 12, 1)), to: s)
            try await source.setReturnWindow(days: 30, forMerchantOf: s)
            let policy = try #require(try await source.allPolicies().first)

            try await withStore { store, _ async throws in
                let local = try await store.createReceipt(pages: [makePage()], collection: .personal)
                _ = try await store.applyExtracted(
                    ExtractedFieldValues(merchantName: "TARGET #1234", purchaseDate: day(2026, 11, 1)), to: local)
                let excluded = try await store.createReceipt(pages: [makePage()], collection: .personal)
                _ = try await store.applyExtracted(
                    ExtractedFieldValues(merchantName: "Target", purchaseDate: day(2026, 11, 1)), to: excluded)
                let excludedBefore = try #require(try await store.snapshot(excluded))
                let before = try #require(try await store.snapshot(local))
                #expect(before.returnByDate == nil)

                #expect(try await store.importPolicy(policy) == .added)
                try await store.recomputeReturnByForAll(excluding: [excluded])

                let after = try #require(try await store.snapshot(local))
                #expect(after.returnByDate
                        == ReturnWindow.returnBy(purchase: day(2026, 11, 1), windowDays: 30, calendar: .current))
                #expect(after.returnStatus == .open)
                #expect(after.modifiedAt > before.modifiedAt)
                #expect(try await store.snapshot(excluded) == excludedBefore)

                // Nothing changes on a second pass, so nothing is bumped.
                try await store.recomputeReturnByForAll()
                let again = try #require(try await store.snapshot(local))
                #expect(again == after)
            }
        }
    }

    @Test func renameTagUpdatesReceipts() async throws {
        try await withStore { store, _ in
            let a = try await store.createReceipt(pages: [makePage()], collection: .personal)
            let b = try await store.createReceipt(pages: [makePage()], collection: .family)
            let both = try await store.createReceipt(pages: [makePage()], collection: .personal)
            let other = try await store.createReceipt(pages: [makePage()], collection: .personal)
            try await store.setTags(["HSA", "Tax"], on: a)
            try await store.setTags(["hsa"], on: b)
            try await store.setTags(["Health", "HSA"], on: both)
            try await store.setTags(["Tax"], on: other)
            let otherBefore = try #require(try await store.snapshot(other))
            let aBefore = try #require(try await store.snapshot(a))

            try await store.renameTag("HSA", to: " Health ")

            let ra = try #require(try await store.snapshot(a))
            #expect(ra.tagNames == ["Health", "Tax"])
            #expect(ra.modifiedAt > aBefore.modifiedAt)
            // Matches ignoring case, in every collection.
            #expect(try await store.snapshot(b)?.tagNames == ["Health"])
            // Already had the new name: no duplicate.
            #expect(try await store.snapshot(both)?.tagNames == ["Health"])
            // Untouched receipts keep their modifiedAt.
            #expect(try await store.snapshot(other) == otherBefore)

            // Same name: no-op. Blank new name: throws, nothing changes.
            let snapshot = try await store.allRecords()
            try await store.renameTag("Health", to: "Health")
            #expect(try await store.allRecords() == snapshot)
            await #expect(throws: ReceiptStoreError.invalidTagName) {
                try await store.renameTag("Health", to: "  ")
            }
            #expect(try await store.allRecords() == snapshot)

            // A case-only rename is applied.
            try await store.renameTag("Health", to: "HEALTH")
            #expect(try await store.snapshot(a)?.tagNames == ["HEALTH", "Tax"])
        }
    }

    @Test func removeTagUpdatesReceipts() async throws {
        try await withStore { store, _ in
            let a = try await store.createReceipt(pages: [makePage()], collection: .personal)
            let b = try await store.createReceipt(pages: [makePage()], collection: .family)
            let other = try await store.createReceipt(pages: [makePage()], collection: .personal)
            try await store.setTags(["HSA", "Tax"], on: a)
            try await store.setTags(["hsa"], on: b)
            try await store.setTags(["Tax"], on: other)
            let aBefore = try #require(try await store.snapshot(a))
            let otherBefore = try #require(try await store.snapshot(other))

            try await store.removeTag("HSA")

            let ra = try #require(try await store.snapshot(a))
            #expect(ra.tagNames == ["Tax"])
            #expect(ra.modifiedAt > aBefore.modifiedAt)
            #expect(try await store.snapshot(b)?.tagNames == [])
            #expect(try await store.snapshot(other) == otherBefore)
        }
    }

    // MARK: - Final-review fixes

    // F1: a record with nil processedAt but text or barcodes (e.g. from an older archive)
    // counts as processed; only nil + no text + no barcodes is queued.
    @Test func unprocessedIDsTreatTextAsProcessed() async throws {
        try await withStore { store, _ in
            let fresh = try await store.createReceipt(pages: [makePage()], collection: .personal)
            var withText = try await sampleRecord(in: store)
            withText.id = UUID()
            withText.processedAt = nil
            _ = try await store.importRecord(withText)
            var withBarcodeOnly = withText
            withBarcodeOnly.id = UUID()
            withBarcodeOnly.recognizedText = ""
            _ = try await store.importRecord(withBarcodeOnly)
            var empty = withBarcodeOnly
            empty.id = UUID()
            empty.barcodes = []
            _ = try await store.importRecord(empty)
            #expect(Set(try await store.unprocessedReceiptIDs()) == [fresh, empty.id])
        }
    }

    @Test func applyExtractedCanLeaveUnprocessed() async throws {
        try await withStore { store, _ in
            let id = try await store.createReceipt(pages: [makePage()], collection: .personal)
            #expect(try await store.applyExtracted(ExtractedFieldValues(), to: id, markProcessed: false))
            #expect(try await store.snapshot(id)?.processedAt == nil)
            #expect(try await store.applyExtracted(ExtractedFieldValues(), to: id))
            #expect(try await store.snapshot(id)?.processedAt != nil)
        }
    }

    // F4: a changed address whose lookup failed clears the pin without marking it edited.
    @Test func clearLocationForLookupDoesNotMarkEdited() async throws {
        try await withStore { store, _ in
            let id = try await store.createReceipt(pages: [makePage()], collection: .personal)
            _ = try await store.applyExtracted(
                ExtractedFieldValues(merchantAddress: "1 Main St", latitude: 1, longitude: 2), to: id)
            var edits = FieldEdits()
            edits.merchantAddress = "2 Oak Ave"
            edits.clearLocationForLookup = true
            try await store.applyUserEdits(edits, to: id)
            let record = try #require(try await store.snapshot(id))
            #expect(record.latitude == nil)
            #expect(record.longitude == nil)
            #expect(record.merchantAddress == "2 Oak Ave")
            #expect(record.userEditedFields == [ReceiptField.merchantAddress.rawValue])
        }
    }

    // Re-reading the receipt must not pin the printed address when the user changed it.
    @Test func extractedLocationSkippedWhenUserChangedAddress() async throws {
        try await withStore { store, _ in
            let id = try await store.createReceipt(pages: [makePage()], collection: .personal)
            var edits = FieldEdits()
            edits.merchantAddress = "2 Oak Ave"
            try await store.applyUserEdits(edits, to: id)
            _ = try await store.applyExtracted(
                ExtractedFieldValues(merchantAddress: "1 Main St", latitude: 1, longitude: 2), to: id)
            var record = try #require(try await store.snapshot(id))
            #expect(record.latitude == nil)
            // The same address as the user's still gets its pin.
            _ = try await store.applyExtracted(
                ExtractedFieldValues(merchantAddress: "2 Oak Ave", latitude: 3, longitude: 4), to: id)
            record = try #require(try await store.snapshot(id))
            #expect(record.latitude == 3)
            #expect(record.merchantAddress == "2 Oak Ave")
        }
    }

    // MARK: Remembered store names

    /// A receipt as processing leaves it: the store name and address read from the scan.
    private func scanned(_ store: ReceiptStore, name: String?, address: String?,
                         collection: CollectionID = .personal) async throws -> UUID {
        let id = try await store.createReceipt(pages: [makePage()], collection: collection)
        _ = try await store.applyExtracted(
            ExtractedFieldValues(merchantName: name, merchantAddress: address, purchaseDate: day(2026, 11, 24)), to: id)
        return id
    }

    private func rename(_ id: UUID, to name: String?, in store: ReceiptStore) async throws {
        var edits = FieldEdits()
        edits.merchantName = .some(name)
        try await store.applyUserEdits(edits, to: id)
    }

    // A store name read from a logo ("PJYSK") is often wrong; once renamed, later scans
    // from the same address get the user's name, even with different punctuation or case.
    @Test func renamedStoreIsRememberedForItsAddress() async throws {
        try await withStore { store, _ in
            let first = try await scanned(store, name: "PJYSK", address: "Eksempelvej 1, 1000 København")
            try await rename(first, to: "Jysk", in: store)
            let next = try await scanned(store, name: "Pjsyk", address: "EKSEMPELVEJ 1 1000 KØBENHAVN")
            let record = try #require(try await store.snapshot(next))
            #expect(record.merchantName == "Jysk")
            // Learned, not typed: the next rename of the store can still replace it.
            #expect(!record.userEditedFields.contains(ReceiptField.merchantName.rawValue))
        }
    }

    @Test func rememberedNameNeedsSameAddressAndCollection() async throws {
        try await withStore { store, _ in
            let first = try await scanned(store, name: "PJYSK", address: "Eksempelvej 1, 1000 København")
            try await rename(first, to: "Jysk", in: store)
            let elsewhere = try await scanned(store, name: "PJYSK", address: "Vestergade 2, 8000 Aarhus")
            let family = try await scanned(store, name: "PJYSK", address: "Eksempelvej 1, 1000 København", collection: .family)
            let noAddress = try await scanned(store, name: "PJYSK", address: nil)
            for id in [elsewhere, family, noAddress] {
                #expect(try await store.snapshot(id)?.merchantName == "PJYSK")
            }
        }
    }

    @Test func latestRenameAtAnAddressWins() async throws {
        try await withStore { store, _ in
            let a = try await scanned(store, name: "PJYSK", address: "Eksempelvej 1, 1000 København")
            try await rename(a, to: "Jysk", in: store)
            let b = try await scanned(store, name: "PJYSK", address: "Eksempelvej 1, 1000 København")
            try await rename(b, to: "JYSK København", in: store)
            let next = try await scanned(store, name: "PJYSK", address: "Eksempelvej 1, 1000 København")
            #expect(try await store.snapshot(next)?.merchantName == "JYSK København")
        }
    }

    // Renaming one receipt also fixes the store's other receipts at that address whose name
    // the user hasn't typed, and their return-by follows the new name's policy.
    @Test func renameUpdatesOtherReceiptsAtTheAddress() async throws {
        try await withStore { store, _ in
            let policySource = try await scanned(store, name: "Jysk", address: "Vestergade 2, 8000 Aarhus")
            try await store.setReturnWindow(days: 30, forMerchantOf: policySource)
            let older = try await scanned(store, name: "Pjsyk", address: "Eksempelvej 1, 1000 København")
            let typed = try await scanned(store, name: "PJYSK", address: "Eksempelvej 1, 1000 København")
            try await rename(typed, to: "Jysk outlet", in: store)
            let olderBefore = try #require(try await store.snapshot(older))
            let other = try await scanned(store, name: "PJYSK", address: "Eksempelvej 1, 1000 København", collection: .family)
            let current = try await scanned(store, name: "PJYSK", address: "Eksempelvej 1, 1000 København")
            try await rename(current, to: "Jysk", in: store)

            let updated = try #require(try await store.snapshot(older))
            #expect(updated.merchantName == "Jysk")
            #expect(updated.returnByDate == ReturnWindow.returnBy(purchase: day(2026, 11, 24), windowDays: 30, calendar: .current))
            #expect(updated.modifiedAt > olderBefore.modifiedAt)
            #expect(try await store.snapshot(typed)?.merchantName == "Jysk outlet")
            #expect(try await store.snapshot(other)?.merchantName == "PJYSK")
        }
    }

    @Test func clearingTheNameTeachesNothing() async throws {
        try await withStore { store, _ in
            let a = try await scanned(store, name: "PJYSK", address: "Eksempelvej 1, 1000 København")
            let b = try await scanned(store, name: "PJYSK", address: "Eksempelvej 1, 1000 København")
            try await rename(a, to: nil, in: store)
            #expect(try await store.snapshot(b)?.merchantName == "PJYSK")
            let next = try await scanned(store, name: "PJYSK", address: "Eksempelvej 1, 1000 København")
            #expect(try await store.snapshot(next)?.merchantName == "PJYSK")
        }
    }

    @Test func returnStatesCoverEveryReceipt() async throws {
        try await withStore { store, _ in
            let untracked = try await store.createReceipt(pages: [makePage()], collection: .personal)
            let open = try await store.createReceipt(pages: [makePage()], collection: .family)
            var edits = FieldEdits()
            edits.returnByDate = .some(day(2027, 2, 1))
            try await store.applyUserEdits(edits, to: open)

            let states = try await store.returnStates()
            #expect(states.count == 2)
            #expect(states.contains(ReturnState(id: untracked, returnByDate: nil, returnStatus: .none)))
            #expect(states.contains(ReturnState(id: open, returnByDate: day(2027, 2, 1), returnStatus: .open)))
        }
    }

    @Test func receiptIDsForMerchantKeyMatchNormalizedNames() async throws {
        try await withStore { store, _ in
            let first = try await store.createReceipt(pages: [makePage()], collection: .personal)
            let second = try await store.createReceipt(pages: [makePage()], collection: .family)
            let other = try await store.createReceipt(pages: [makePage()], collection: .personal)
            _ = try await store.createReceipt(pages: [makePage()], collection: .personal) // no name
            #expect(try await store.applyExtracted(ExtractedFieldValues(merchantName: "TARGET #1234"), to: first))
            #expect(try await store.applyExtracted(ExtractedFieldValues(merchantName: "Target Store"), to: second))
            #expect(try await store.applyExtracted(ExtractedFieldValues(merchantName: "Costco"), to: other))

            let key = MerchantNameNormalizer.normalize("Target")
            #expect(try await store.receiptIDs(forMerchantKey: key) == [first, second])
            #expect(try await store.receiptIDs(forMerchantKey: "ikea").isEmpty)
        }
    }

    @Test func receiptCountTaggedIgnoresCase() async throws {
        try await withStore { store, _ in
            let a = try await store.createReceipt(pages: [makePage()], collection: .personal)
            let b = try await store.createReceipt(pages: [makePage()], collection: .family)
            _ = try await store.createReceipt(pages: [makePage()], collection: .personal)
            try await store.setTags(["Tax", "HSA"], on: a)
            try await store.setTags(["tax"], on: b)
            #expect(try await store.receiptCount(taggedWith: "TAX") == 2)
            #expect(try await store.receiptCount(taggedWith: "HSA") == 1)
            #expect(try await store.receiptCount(taggedWith: "Warranty") == 0)
        }
    }
}
