import CoreGraphics
import Foundation
import SwiftData
import Testing
import ReceiptCore
@testable import ReceiptArchive

private func makePage(gray: CGFloat = 0.5) -> CGImage {
    let ctx = CGContext(
        data: nil, width: 60, height: 120, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(CGColor(gray: gray, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: 60, height: 120))
    return ctx.makeImage()!
}

private func day(_ y: Int, _ m: Int, _ d: Int) -> Date {
    Calendar.current.date(from: DateComponents(year: y, month: m, day: d, hour: 12))!
}

/// One side of a round trip: an in-memory store with its own temp image folder.
private struct Side {
    let store: ReceiptStore
    let images: ImageStore
    var service: ArchiveService { ArchiveService(store: store, images: images) }
}

/// Two independent sides (local and a fresh one) plus a temp export parent, all removed afterwards.
private func withSides(_ body: (Side, Side, URL) async throws -> Void) async throws {
    let base = FileManager.default.temporaryDirectory
        .appendingPathComponent("ArchiveServiceTests-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: base) }
    func side(_ name: String) throws -> Side {
        let images = ImageStore(root: base.appendingPathComponent(name, isDirectory: true))
        return Side(store: ReceiptStore(modelContainer: try makeModelContainer(inMemory: true), imageStore: images),
                    images: images)
    }
    let exports = base.appendingPathComponent("exports", isDirectory: true)
    try FileManager.default.createDirectory(at: exports, withIntermediateDirectories: true)
    try await body(try side("a"), try side("b"), exports)
}

private func sorted(_ records: [ReceiptRecord]) -> [ReceiptRecord] {
    records.sorted { $0.id.uuidString < $1.id.uuidString }
}

/// Every file in the receipt's image folder, by name.
private func imageFiles(_ images: ImageStore, _ id: UUID) throws -> [String: Data] {
    let folder = images.folder(for: id)
    var out: [String: Data] = [:]
    for name in try FileManager.default.contentsOfDirectory(atPath: folder.path) {
        out[name] = try Data(contentsOf: folder.appendingPathComponent(name))
    }
    return out
}

private let sampleTags = [
    TagPreference(name: "HSA", colorName: "green"),
    TagPreference(name: "Gifts", colorName: "pink"),
]

@Suite struct ArchiveServiceTests {
    @Test func roundTripLossless() async throws {
        try await withSides { a, b, exports in
            let totals = [Decimal(string: "42.18")!, Decimal(string: "0.1")!, Decimal(string: "1234.07")!]
            var ids: [UUID] = []
            for (i, total) in totals.enumerated() {
                let id = try await a.store.createReceipt(
                    pages: [makePage(gray: 0.2), makePage(gray: 0.7)], collection: i == 2 ? .family : .personal)
                _ = try await a.store.applyExtracted(ExtractedFieldValues(
                    merchantName: i == 0 ? "TARGET #1234" : "Store \(i)",
                    merchantAddress: "\(i) Main St, Springfield",
                    purchaseDate: day(2026, 11, 20 + i), total: total, currencyCode: "USD",
                    recognizedText: "LINE 1\nLINE 2 \u{00E9}\u{1F9FE}",
                    barcodes: [
                        DetectedBarcode(symbology: "code128", payload: "1234567890\(i)", pageIndex: 0,
                                        boundingBox: CGRect(x: 0.1, y: 0.2, width: 0.33, height: 0.05)),
                        DetectedBarcode(symbology: "qr", payload: "https://example.com/r?\(i)", pageIndex: 1,
                                        boundingBox: CGRect(x: 0.5, y: 0.5, width: 0.2, height: 0.2)),
                    ],
                    latitude: 40.712776 + Double(i), longitude: -74.005974), to: id)
                try await a.store.setPreferredBarcode(index: 1, on: id)
                try await a.store.setTags(i == 1 ? [] : ["HSA", "Gifts"], on: id)
                ids.append(id)
            }
            // A policy, user-edited fields, notes and a closed status.
            try await a.store.setReturnWindow(days: 30, forMerchantOf: ids[0])
            var edits = FieldEdits()
            edits.merchantName = "Corner Shop"
            edits.total = Decimal(string: "19.99")
            edits.notes = "line one\nline two"
            try await a.store.applyUserEdits(edits, to: ids[1])
            try await a.store.setReturnStatus(.kept, on: ids[2])
            try await a.store.markReviewed(ids[2])

            let folder = try await a.service.export(to: exports, tags: sampleTags)
            let summary = try await b.service.importArchive(at: folder)

            #expect(summary == ImportSummary(added: 3, updated: 0, skipped: 0, tags: sampleTags))
            let original = sorted(try await a.store.allRecords())
            let imported = sorted(try await b.store.allRecords())
            #expect(original.count == 3)
            #expect(imported == original)
            #expect(try await b.store.allPolicies() == a.store.allPolicies())
            #expect(try await b.store.allPolicies().count == 1)
            for id in ids {
                let before = try imageFiles(a.images, id)
                #expect(before.keys.contains("thumbnail.heic"))
                #expect(before.count == 3)
                #expect(try imageFiles(b.images, id) == before)
            }
        }
    }

    @Test func importTwiceNoDuplicates() async throws {
        try await withSides { a, b, exports in
            for _ in 0..<2 {
                let id = try await a.store.createReceipt(pages: [makePage()], collection: .personal)
                _ = try await a.store.applyExtracted(
                    ExtractedFieldValues(merchantName: "Target", purchaseDate: day(2026, 12, 1)), to: id)
            }
            let folder = try await a.service.export(to: exports, tags: [])
            let first = try await b.service.importArchive(at: folder)
            #expect(first.added == 2)
            let second = try await b.service.importArchive(at: folder)
            #expect(second.added == 0)
            #expect(second.updated == 0)
            #expect(second.skipped == 2)
            #expect(try await b.store.allRecords().count == 2)

            // Importing back into the source is also a no-op.
            let back = try await a.service.importArchive(at: folder)
            #expect(back == ImportSummary(added: 0, updated: 0, skipped: 2, tags: []))
            #expect(try await a.store.allRecords().count == 2)
        }
    }

    @Test func newerLocalEditKept() async throws {
        try await withSides { a, _, exports in
            let id = try await a.store.createReceipt(pages: [makePage()], collection: .personal)
            var edits = FieldEdits()
            edits.notes = "exported"
            try await a.store.applyUserEdits(edits, to: id)
            let folder = try await a.service.export(to: exports, tags: [])

            edits.notes = "edited after export"
            try await a.store.applyUserEdits(edits, to: id)
            let local = try #require(try await a.store.snapshot(id))
            let localImages = try imageFiles(a.images, id)

            let summary = try await a.service.importArchive(at: folder)
            #expect(summary.added == 0 && summary.updated == 0 && summary.skipped == 1)
            #expect(try await a.store.snapshot(id) == local)
            #expect(try imageFiles(a.images, id) == localImages)
        }
    }

    @Test func newerArchiveUpdatesLocal() async throws {
        try await withSides { a, b, exports in
            let id = try await a.store.createReceipt(pages: [makePage()], collection: .personal)
            let first = try await a.service.export(to: exports, tags: [])
            _ = try await b.service.importArchive(at: first)

            var edits = FieldEdits()
            edits.merchantName = "Renamed"
            try await a.store.applyUserEdits(edits, to: id)
            let second = try await a.service.export(to: exports, tags: [])
            #expect(second != first)

            let summary = try await b.service.importArchive(at: second)
            #expect(summary.added == 0 && summary.updated == 1 && summary.skipped == 0)
            #expect(try await b.store.snapshot(id) == a.store.snapshot(id))
            #expect(try imageFiles(b.images, id) == imageFiles(a.images, id))
        }
    }

    @Test func csvQuotesCommasAndQuotes() async throws {
        try await withSides { a, b, exports in
            let id = try await a.store.createReceipt(pages: [makePage()], collection: .personal)
            _ = try await a.store.applyExtracted(ExtractedFieldValues(
                merchantName: "Smith, Jones & Co", purchaseDate: day(2026, 12, 3),
                total: Decimal(string: "42.18")), to: id)
            var edits = FieldEdits()
            edits.notes = #"he said "hi", ok"#
            try await a.store.applyUserEdits(edits, to: id)
            try await a.store.setTags(["HSA", "Tax"], on: id)

            let folder = try await a.service.export(to: exports, tags: [])
            let csv = try String(contentsOf: folder.appendingPathComponent("receipts.csv"), encoding: .utf8)
            let lines = csv.components(separatedBy: "\r\n")
            #expect(lines.first == "id,purchaseDate,merchant,total,currency,collection,tags,returnBy,returnStatus,notes")
            #expect(lines.count == 3 && lines.last == "") // header, one row, trailing CRLF
            #expect(lines[1] == #"\#(id.uuidString),2026-12-03,"Smith, Jones & Co",42.18,USD,personal,HSA;Tax,,none,"he said ""hi"", ok""#)

            _ = try await b.service.importArchive(at: folder)
            #expect(try await b.store.snapshot(id)?.notes == #"he said "hi", ok"#)
        }
    }

    @Test func rejectsFutureVersion() async throws {
        try await withSides { _, b, exports in
            let folder = exports.appendingPathComponent("future", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(#"{"formatVersion": 2, "somethingNew": true}"#.utf8)
                .write(to: folder.appendingPathComponent("receipts.json"))
            await #expect(throws: ArchiveError.unsupportedVersion) {
                try await b.service.importArchive(at: folder)
            }
            #expect(try await b.store.allRecords().isEmpty)
        }
    }

    @Test func missingOrCorruptManifestThrows() async throws {
        try await withSides { _, b, exports in
            await #expect(throws: ArchiveError.missingManifest) {
                try await b.service.importArchive(at: exports)
            }
            try Data("not json".utf8).write(to: exports.appendingPathComponent("receipts.json"))
            await #expect(throws: ArchiveError.self) {
                try await b.service.importArchive(at: exports)
            }
        }
    }

    @Test func missingImagesStillImportsRecord() async throws {
        try await withSides { a, b, exports in
            let id = try await a.store.createReceipt(pages: [makePage()], collection: .personal)
            let folder = try await a.service.export(to: exports, tags: [])
            try FileManager.default.removeItem(at: folder.appendingPathComponent("images/\(id.uuidString)"))
            let summary = try await b.service.importArchive(at: folder)
            #expect(summary.added == 1)
            #expect(try await b.store.snapshot(id) == a.store.snapshot(id))
        }
    }

    @Test func exportFolderLayoutAndUniqueName() async throws {
        try await withSides { a, _, exports in
            let id = try await a.store.createReceipt(pages: [makePage()], collection: .personal)
            let first = try await a.service.export(to: exports, tags: [])
            let second = try await a.service.export(to: exports, tags: [])
            #expect(first != second)
            for folder in [first, second] {
                #expect(folder.lastPathComponent.hasPrefix("ReceiptSaver Export "))
                for path in ["receipts.json", "receipts.csv", "images/\(id.uuidString)/page-0.heic",
                             "images/\(id.uuidString)/thumbnail.heic"] {
                    #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent(path).path))
                }
            }
            // No staging folders left behind.
            let names = try FileManager.default.contentsOfDirectory(atPath: exports.path)
            #expect(names.count == 2)
        }
    }

    @Test func datesRoundTripExactly() throws {
        var dates = [Date.now, Date(timeIntervalSinceReferenceDate: 800_000_000),
                     Date(timeIntervalSinceReferenceDate: 800_000_000.000015),
                     Date(timeIntervalSinceReferenceDate: -86_400.25), day(2026, 12, 1)]
        for _ in 0..<1000 {
            dates.append(Date(timeIntervalSinceReferenceDate: .random(in: -1e9...2e9)))
        }
        for date in dates {
            let string = ArchiveDate.string(from: date)
            #expect(ArchiveDate.date(from: string) == date, "\(string)")
            #expect(!string.contains("e"))
        }
        // Plain ISO 8601 from elsewhere still reads.
        #expect(ArchiveDate.date(from: "2026-12-20T10:00:00Z") == Date(timeIntervalSince1970: 1_797_760_800))
        #expect(ArchiveDate.date(from: "2026-12-20T10:00:00.5Z") == Date(timeIntervalSince1970: 1_797_760_800.5))
    }

    @Test func decimalsRoundTripThroughManifest() throws {
        let values = ["42.18", "0.1", "0.3", "19.99", "1234567.89", "0.07", "-3.10"].map { Decimal(string: $0)! }
        let data = try ArchiveService.encoder().encode(values)
        #expect(try ArchiveService.decoder().decode([Decimal].self, from: data) == values)
    }

    @Test func incompleteArchiveImagesKeepLocalFolder() async throws {
        try await withSides { a, b, exports in
            let id = try await a.store.createReceipt(
                pages: [makePage(gray: 0.2), makePage(gray: 0.8)], collection: .personal)
            _ = try await b.service.importArchive(at: try await a.service.export(to: exports, tags: []))
            let localImages = try imageFiles(b.images, id)
            #expect(localImages.count == 3)

            var edits = FieldEdits()
            edits.notes = "newer in archive"
            try await a.store.applyUserEdits(edits, to: id)
            let damaged = try await a.service.export(to: exports, tags: [])
            try FileManager.default.removeItem(
                at: damaged.appendingPathComponent("images/\(id.uuidString)/page-1.heic"))

            let summary = try await b.service.importArchive(at: damaged)
            #expect(summary.updated == 1)
            #expect(try await b.store.snapshot(id) == a.store.snapshot(id))
            #expect(try imageFiles(b.images, id) == localImages)
        }
    }

    @Test func recomputeRunsWhenReceiptImportFails() async throws {
        try await withSides { a, b, exports in
            // The archive: a Target policy and a receipt whose images can't be read.
            let source = try await a.store.createReceipt(pages: [makePage()], collection: .personal)
            _ = try await a.store.applyExtracted(
                ExtractedFieldValues(merchantName: "Target", purchaseDate: day(2026, 12, 1)), to: source)
            try await a.store.setReturnWindow(days: 30, forMerchantOf: source)
            let folder = try await a.service.export(to: exports, tags: [])
            let unreadable = folder.appendingPathComponent("images/\(source.uuidString)/page-0.heic")
            try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: unreadable.path)
            defer {
                try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: unreadable.path)
            }

            // Local: an open Target receipt with no return-by yet.
            let local = try await b.store.createReceipt(pages: [makePage()], collection: .personal)
            _ = try await b.store.applyExtracted(
                ExtractedFieldValues(merchantName: "TARGET #9", purchaseDate: day(2026, 11, 1)), to: local)
            #expect(try await b.store.snapshot(local)?.returnByDate == nil)

            let summary = try await b.service.importArchive(at: folder)
            #expect(summary.failed == 1)
            #expect(try await b.store.snapshot(source) == nil)
            #expect(try await b.store.snapshot(local)?.returnByDate
                    == ReturnWindow.returnBy(purchase: day(2026, 11, 1), windowDays: 30, calendar: .current))
        }
    }

    // MARK: - Final-review fixes

    // F2: one receipt failing doesn't stop the rest.
    @Test func unreadableFileMidArchiveContinues() async throws {
        try await withSides { a, b, exports in
            var ids: [UUID] = []
            for _ in 0..<3 {
                ids.append(try await a.store.createReceipt(pages: [makePage()], collection: .personal))
            }
            let folder = try await a.service.export(to: exports, tags: [])
            // The middle receipt's image folder is a file, so listing it throws.
            let broken = folder.appendingPathComponent("images/\(ids[1].uuidString)")
            try FileManager.default.removeItem(at: broken)
            try Data("x".utf8).write(to: broken)

            let summary = try await b.service.importArchive(at: folder)
            #expect(summary.added == 2)
            #expect(summary.failed == 1)
            #expect(try await b.store.snapshot(ids[0]) != nil)
            #expect(try await b.store.snapshot(ids[1]) == nil)
            #expect(try await b.store.snapshot(ids[2]) != nil)
            #expect(try imageFiles(b.images, ids[2]).count == 2)
        }
    }

    // F2: a receipt imported without images gets them from a later, complete archive.
    @Test func reimportRepairsMissingImages() async throws {
        try await withSides { a, b, exports in
            let id = try await a.store.createReceipt(
                pages: [makePage(gray: 0.2), makePage(gray: 0.8)], collection: .personal)
            let damaged = try await a.service.export(to: exports, tags: [])
            try FileManager.default.removeItem(
                at: damaged.appendingPathComponent("images/\(id.uuidString)/page-1.heic"))
            #expect(try await b.service.importArchive(at: damaged).added == 1)
            #expect(try imageFiles(b.images, id).keys.sorted() == ["page-0.heic", "thumbnail.heic"])

            let complete = try await a.service.export(to: exports, tags: [])
            let summary = try await b.service.importArchive(at: complete)
            #expect(summary.repaired == 1)
            #expect(summary.skipped == 0)
            #expect(try imageFiles(b.images, id) == imageFiles(a.images, id))

            // Nothing left to repair: plain skip.
            let again = try await b.service.importArchive(at: complete)
            #expect(again.skipped == 1)
            #expect(again.repaired == 0)
        }
    }

    // F8: file names from the archive are plain names, never paths.
    @Test func rejectsPathTraversalFileNames() async throws {
        try await withSides { a, b, exports in
            let good = try await a.store.createReceipt(pages: [makePage()], collection: .personal)
            let folder = try await a.service.export(to: exports, tags: [])
            let manifestURL = folder.appendingPathComponent("receipts.json")
            var manifest = try ArchiveService.decoder().decode(ArchiveManifest.self, from: Data(contentsOf: manifestURL))
            let template = try #require(manifest.receipts.first)
            for name in ["../../evil.heic", "a/b.heic", "..", ".hidden.heic", ""] {
                var bad = template
                bad.id = UUID()
                bad.pageFileNames = ["page-0.heic", name]
                manifest.receipts.append(bad)
            }
            try ArchiveService.encoder().encode(manifest).write(to: manifestURL)

            let summary = try await b.service.importArchive(at: folder)
            #expect(summary.added == 1)
            #expect(summary.failed == 5)
            #expect(try await b.store.allRecords().map(\.id) == [good])
            #expect(ArchiveService.isPlainFileName("page-0.heic"))
            #expect(ArchiveService.isPlainFileName("thumbnail.heic"))
        }
    }

    // Free text that a spreadsheet would run as a formula is written as text; amounts are not touched.
    @Test func csvNeutralisesFormulas() async throws {
        #expect(ArchiveService.csvText("=HYPERLINK(\"http://x\")") == "'=HYPERLINK(\"http://x\")")
        #expect(ArchiveService.csvText("+1") == "'+1")
        #expect(ArchiveService.csvText("-1") == "'-1")
        #expect(ArchiveService.csvText("@SUM(A1)") == "'@SUM(A1)")
        #expect(ArchiveService.csvText("\t=1") == "'\t=1")
        #expect(ArchiveService.csvText("Target") == "Target")
        #expect(ArchiveService.csvText("A=B") == "A=B")
        #expect(ArchiveService.csvText("") == "")

        try await withSides { a, _, exports in
            let id = try await a.store.createReceipt(pages: [makePage()], collection: .personal)
            _ = try await a.store.applyExtracted(ExtractedFieldValues(
                merchantName: "=1+1", purchaseDate: day(2026, 12, 3),
                total: Decimal(string: "-5.00")), to: id)
            let folder = try await a.service.export(to: exports, tags: [])
            let csv = try String(contentsOf: folder.appendingPathComponent("receipts.csv"), encoding: .utf8)
            let row = csv.components(separatedBy: "\r\n")[1]
            #expect(row.hasPrefix("\(id.uuidString),2026-12-03,'=1+1,-5,"))
        }
    }

    // Only the pages the record names, and the thumbnail, are taken from an archive's folder.
    @Test func importLeavesUnnamedFilesBehind() async throws {
        try await withSides { a, b, exports in
            let id = try await a.store.createReceipt(pages: [makePage()], collection: .personal)
            let folder = try await a.service.export(to: exports, tags: [])
            let extra = folder.appendingPathComponent("images/\(id.uuidString)/extra.bin")
            try Data([1, 2, 3]).write(to: extra)

            let summary = try await b.service.importArchive(at: folder)
            #expect(summary.added == 1)
            #expect(try imageFiles(b.images, id).keys.sorted() == ["page-0.heic", "thumbnail.heic"])
        }
    }

    // F1: processedAt survives a round trip; an archive without it reads as nil.
    @Test func processedAtRoundTrips() async throws {
        try await withSides { a, b, exports in
            let id = try await a.store.createReceipt(pages: [makePage()], collection: .personal)
            _ = try await a.store.applyExtracted(ExtractedFieldValues(recognizedText: "TARGET"), to: id)
            let processedAt = try #require(try await a.store.snapshot(id)?.processedAt)
            let folder = try await a.service.export(to: exports, tags: [])
            _ = try await b.service.importArchive(at: folder)
            #expect(try await b.store.snapshot(id)?.processedAt == processedAt)

            // An older archive has no processedAt key.
            let manifestURL = folder.appendingPathComponent("receipts.json")
            var json = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL)) as? [String: Any])
            var receipts = try #require(json["receipts"] as? [[String: Any]])
            receipts[0]["processedAt"] = nil
            json["receipts"] = receipts
            let data = try JSONSerialization.data(withJSONObject: json)
            let decoded = try ArchiveService.decoder().decode(ArchiveManifest.self, from: data)
            #expect(decoded.receipts[0].processedAt == nil)
            #expect(decoded.receipts[0].recognizedText == "TARGET")
        }
    }
}
