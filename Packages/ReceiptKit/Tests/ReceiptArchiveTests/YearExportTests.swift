import CoreGraphics
import Foundation
import Testing
import ReceiptCore
@testable import ReceiptArchive

@Suite struct YearExportTests {
    private let utc: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .gmt
        return c
    }()

    private func record(
        _ store: String?, _ date: String?, _ total: Decimal?, _ currency: String = "DKK",
        tags: [String] = [], notes: String? = nil, pages: [String] = ["page-0.heic"]
    ) -> ReceiptRecord {
        let receipt = Receipt()
        receipt.merchantName = store
        receipt.purchaseDate = date.map { try! Date("\($0)T12:00:00Z", strategy: .iso8601) }
        receipt.total = total
        receipt.currencyCode = currency
        receipt.tagNames = tags
        receipt.notes = notes
        receipt.pageFileNames = pages
        return ReceiptRecord(receipt)
    }

    private func plan(_ records: [ReceiptRecord], _ year: Int = 2026, tag: String? = nil) -> YearExportPlan {
        YearExportPlan(records: records, year: year, tag: tag, calendar: utc)
    }

    @Test func takesOnlyTheYearAndTagOldestFirst() {
        let records = [
            record("Late", "2026-12-31", 3, tags: ["HSA"]), record("Early", "2026-01-01", 1, tags: ["hsa"]),
            record("Other tag", "2026-05-05", 2), record("Last year", "2025-12-31", 9, tags: ["HSA"]),
        ]
        #expect(plan(records, tag: "HSA").entries.map(\.record.merchantName) == ["Early", "Late"])
        #expect(plan(records).entries.count == 3)
    }

    @Test func theYearFollowsTheTimeZone() {
        var tokyo = utc
        tokyo.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        let receipt = Receipt()
        receipt.purchaseDate = try! Date("2025-12-31T20:00:00Z", strategy: .iso8601)
        let records = [ReceiptRecord(receipt)]
        #expect(YearExportPlan(records: records, year: 2026, tag: nil, calendar: tokyo).entries.count == 1)
        #expect(plan(records).entries.isEmpty)
    }

    @Test func countsWhatHasNoDateOrNoTotal() {
        let result = plan([
            record("A", nil, 5, tags: ["HSA"]), record("B", nil, 5), record("C", "2026-02-02", nil, tags: ["HSA"]),
        ], tag: "HSA")
        #expect(result.undated == 1)
        #expect(result.withoutTotal == 1)
    }

    @Test func keepsCurrenciesApart() {
        let result = plan([
            record("A", "2026-01-01", Decimal(string: "0.1")!), record("B", "2026-01-02", Decimal(string: "0.2")!),
            record("C", "2026-01-03", 10, "EUR"),
        ])
        #expect(result.totals.map(\.currencyCode) == ["DKK", "EUR"])
        #expect(result.totals.map(\.amount) == [Decimal(string: "0.3")!, 10])
    }

    /// Money that came back isn't an expense.
    @Test func returnedPurchasesAreMarkedAndNotInTheTotal() {
        var returned = record("B", "2026-01-02", 100)
        returned.returnStatus = .returned
        let result = plan([record("A", "2026-01-01", 100), returned])
        #expect(result.totals.map(\.amount) == [100])
        #expect(result.returned == 1)
        #expect(result.csv().contains("2026-01-02,B,100,DKK,returned,"))
        #expect(plan([returned]).totals.isEmpty)
    }

    @Test func aRefundIsNotSubtractedTwice() {
        var returned = record("B", "2026-01-02", 500)
        returned.returnStatus = .returned
        let refund = record("B", "2026-01-05", -500), other = record("A", "2026-01-01", 100)
        let both = plan([other, returned, refund])
        #expect(both.totals.map(\.amount) == [100])
        #expect(both.returned == 2)
        #expect(both.csv().contains("2026-01-05,B,-500,DKK,refund,"))
        // Part of it back, or at another store: only the first belongs to the return.
        #expect(plan([other, returned, record("B", "2026-01-05", -450)]).totals.map(\.amount) == [100])
        #expect(plan([other, returned, record("C", "2026-01-05", -30)]).totals.map(\.amount) == [70])
        // The purchase isn't marked as returned.
        #expect(plan([other, record("B", "2026-01-02", 500), refund]).totals.map(\.amount) == [100])
    }

    /// The disk takes these for the same name.
    @Test func namesThatOnlyDifferInCaseFoldingDoNotCollide() {
        let names = plan([record("Groß", "2026-01-01", 1), record("GROSS", "2026-01-01", 1)]).entries.map(\.fileName)
        #expect(names == ["2026-01-01 Groß.pdf", "2026-01-01 GROSS 2.pdf"])
    }

    @Test func fileNamesAreSafeAndUnique() {
        let names = plan([
            record("Jysk", "2026-03-04", 1), record("JYSK", "2026-03-04", 1), record("A/B: \"C\"\n?", "2026-03-05", 1),
            record(nil, "2026-03-06", 1), record("...", "2026-03-07", 1), record(String(repeating: "å", count: 300), "2026-03-08", 1),
        ]).entries.map(\.fileName)
        #expect(Array(names.prefix(5)) == [
            "2026-03-04 Jysk.pdf", "2026-03-04 JYSK 2.pdf", "2026-03-05 A B C.pdf",
            "2026-03-06 Receipt.pdf", "2026-03-07 Receipt.pdf",
        ])
        #expect(names[5].utf8.count < 200)
    }

    @Test func summaryListsReceiptsThenTotals() {
        let csv = plan([
            record("Jysk, Aalborg", "2026-03-04", Decimal(string: "920.50")!, tags: ["HSA", "Home"], notes: "=1+1"),
            record("Apotek", "2026-04-01", nil, pages: []),
        ]).csv()
        #expect(csv == [
            "date,store,total,currency,status,tags,notes,file",
            "2026-03-04,\"Jysk, Aalborg\",920.5,DKK,,HSA;Home,'=1+1,\"2026-03-04 Jysk, Aalborg.pdf\"",
            "2026-04-01,Apotek,,DKK,,,,",
            "",
            "Total,,920.5,DKK,,,,",
            "",
        ].joined(separator: "\r\n"))
    }

    @Test func listsYearsNewestFirst() {
        let records = [record("A", "2024-01-01", 1), record("B", "2026-01-01", 1), record("C", "2026-02-01", 1), record("D", nil, 1)]
        #expect(YearExportPlan.years(in: records, calendar: utc) == [2026, 2024])
    }

    @Test func writesOnePDFPerReceiptAndReportsMissingImages() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("YearExport-\(UUID())", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let images = ImageStore(root: base.appendingPathComponent("images"))
        let store = ReceiptStore(modelContainer: try makeModelContainer(inMemory: true), imageStore: images)
        let context = CGContext(
            data: nil, width: 60, height: 120, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let page = context.makeImage()!
        var whole = record("Whole", "2026-03-04", 1)
        whole.pageFileNames = try await images.savePages([page, page], for: whole.id)
        let broken = record("Broken", "2026-03-05", 1)
        for receipt in [whole, broken] { _ = try await store.importRecord(receipt) }
        let parent = base.appendingPathComponent("out")
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)

        let service = ArchiveService(store: store, images: images)
        let result = try await service.exportYear(2026, tag: nil, named: "Receipts 2026", to: parent, calendar: utc)
        #expect(result.folder.lastPathComponent == "Receipts 2026")
        #expect(result.receipts == 2)
        #expect(result.missingImages == 1)
        let files = try FileManager.default.contentsOfDirectory(atPath: result.folder.path).sorted()
        #expect(files == ["2026-03-04 Whole.pdf", "Summary.csv"])
        let pdf = try #require(CGPDFDocument(result.folder.appendingPathComponent(files[0]) as CFURL))
        #expect(pdf.numberOfPages == 2)
        // The summary names only files that are there.
        let csv = try String(contentsOf: result.folder.appendingPathComponent("Summary.csv"), encoding: .utf8)
        #expect(!csv.contains("Broken.pdf"))

        let again = try await service.exportYear(2026, tag: nil, named: "Receipts 2026", to: parent, calendar: utc)
        #expect(again.folder.lastPathComponent == "Receipts 2026 2")
    }
}
