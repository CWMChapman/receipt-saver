import CoreGraphics
import CoreLocation
import CoreText
import Foundation
import Testing
import ReceiptCore
@testable import ReceiptProcessing

/// A white page, with one line of black text if `text` is given.
private func page(_ text: String?) throws -> CGImage {
    let width = 900, height = 300
    let context = try #require(CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    if let text {
        let font = CTFontCreateWithName("Helvetica-Bold" as CFString, 48, nil)
        let attributes: [CFString: Any] = [
            kCTFontAttributeName: font,
            kCTForegroundColorAttributeName: CGColor(red: 0, green: 0, blue: 0, alpha: 1),
        ]
        let string = try #require(CFAttributedStringCreate(nil, text as CFString, attributes as CFDictionary))
        context.textPosition = CGPoint(x: 40, y: 120)
        CTLineDraw(CTLineCreateWithAttributedString(string), context)
    }
    return try #require(context.makeImage())
}

private func day(_ y: Int, _ m: Int, _ d: Int) -> Date {
    Calendar.current.date(from: DateComponents(year: y, month: m, day: d, hour: 12))!
}

/// Returns fixed values.
private struct FixedExtractor: FieldExtractor {
    let values: ExtractedFieldValues
    func extract(from text: String) async throws -> ExtractedFieldValues { values }
}

/// Signals `entered` when called, then suspends until `release()`.
private struct GatedExtractor: FieldExtractor {
    let entered: AsyncStream<Void>
    private let enteredContinuation: AsyncStream<Void>.Continuation
    private let released: AsyncStream<Void>
    private let releaseContinuation: AsyncStream<Void>.Continuation
    let values: ExtractedFieldValues

    init(values: ExtractedFieldValues) {
        (entered, enteredContinuation) = AsyncStream.makeStream()
        (released, releaseContinuation) = AsyncStream.makeStream()
        self.values = values
    }

    func release() { releaseContinuation.yield(); releaseContinuation.finish() }

    func extract(from text: String) async throws -> ExtractedFieldValues {
        enteredContinuation.yield()
        enteredContinuation.finish()
        for await _ in released { break }
        return values
    }
}

private struct FakeGeocoder: AddressGeocoding {
    var result: CLLocationCoordinate2D?
    func coordinate(for address: String) async throws -> CLLocationCoordinate2D? { result }
}

private struct FailingGeocoder: AddressGeocoding {
    struct Failure: Error {}
    func coordinate(for address: String) async throws -> CLLocationCoordinate2D? { throw Failure() }
}

/// An in-memory container plus an ImageStore on a unique temp folder, removed afterwards.
private func withStore(_ body: (ReceiptStore, ImageStore) async throws -> Void) async throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("ReceiptProcessorTests-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    let images = ImageStore(root: root)
    let store = ReceiptStore(modelContainer: try makeModelContainer(inMemory: true), imageStore: images)
    try await body(store, images)
}

@Suite struct ReceiptProcessorTests {
    @Test func blankScanStillSaved() async throws {
        try await withStore { store, images in
            let id = try await store.createReceipt(pages: [page(nil)], collection: .personal)
            let processor = ReceiptProcessor(
                store: store, images: images, recognizer: TextRecognizer(),
                extractor: FixedExtractor(values: ExtractedFieldValues(merchantName: "SHOULD NOT APPLY")),
                geocoder: FakeGeocoder(result: nil))
            await processor.process(id)
            let record = try #require(try await store.snapshot(id))
            #expect(record.recognizedText == "")
            #expect(record.needsReview)
            #expect(record.merchantName == nil)
            #expect(record.barcodes.isEmpty)
            #expect(FileManager.default.fileExists(atPath: images.folder(for: id).path))
        }
    }

    @Test func deletedDuringProcessingStaysDeleted() async throws {
        try await withStore { store, images in
            let id = try await store.createReceipt(pages: [page("TARGET 12/01/2026")], collection: .personal)
            let extractor = GatedExtractor(values: ExtractedFieldValues(
                merchantName: "TARGET #1234", purchaseDate: day(2026, 12, 1)))
            let processor = ReceiptProcessor(
                store: store, images: images, recognizer: TextRecognizer(),
                extractor: extractor, geocoder: FakeGeocoder(result: nil))

            let task = Task { await processor.process(id) }
            for await _ in extractor.entered { break }
            try await store.delete(id)
            extractor.release()
            await task.value

            #expect(try await store.snapshot(id) == nil)
            #expect(!FileManager.default.fileExists(atPath: images.folder(for: id).path))
        }
    }

    @Test func pipelineAppliesStorePolicy() async throws {
        try await withStore { store, images in
            // An earlier Target receipt gives Target a 90-day window.
            let earlier = try await store.createReceipt(pages: [page(nil)], collection: .personal)
            #expect(try await store.applyExtracted(
                ExtractedFieldValues(merchantName: "Target", purchaseDate: day(2026, 10, 1)), to: earlier))
            try await store.setReturnWindow(days: 90, forMerchantOf: earlier)

            let id = try await store.createReceipt(pages: [page("TARGET 12/01/2026")], collection: .personal)
            let processor = ReceiptProcessor(
                store: store, images: images, recognizer: TextRecognizer(),
                extractor: FixedExtractor(values: ExtractedFieldValues(
                    merchantName: "TARGET #1234", merchantAddress: "1 Main St, Springfield, IL",
                    purchaseDate: day(2026, 12, 1))),
                geocoder: FakeGeocoder(result: CLLocationCoordinate2D(latitude: 39.8, longitude: -89.6)))
            await processor.process(id)

            let record = try #require(try await store.snapshot(id))
            #expect(record.merchantName == "TARGET #1234")
            #expect(record.returnByDate == ReturnWindow.returnBy(
                purchase: day(2026, 12, 1), windowDays: 90, calendar: .current))
            #expect(record.returnStatus == .open)
            #expect(record.latitude == 39.8)
            #expect(record.longitude == -89.6)
            #expect(record.recognizedText.contains("TARGET"))
            #expect(record.needsReview)
        }
    }

    @Test func failingGeocoderKeepsOtherFields() async throws {
        try await withStore { store, images in
            let id = try await store.createReceipt(pages: [page("TARGET 12/01/2026")], collection: .personal)
            let processor = ReceiptProcessor(
                store: store, images: images, recognizer: TextRecognizer(),
                extractor: FixedExtractor(values: ExtractedFieldValues(
                    merchantName: "Target", merchantAddress: "1 Main St, Springfield, IL")),
                geocoder: FailingGeocoder())
            await processor.process(id)
            let record = try #require(try await store.snapshot(id))
            #expect(record.merchantName == "Target")
            #expect(record.latitude == nil)
        }
    }

    @Test func missingReceiptIsANoOp() async throws {
        try await withStore { store, images in
            let id = UUID()
            let processor = ReceiptProcessor(
                store: store, images: images, recognizer: TextRecognizer(),
                extractor: FixedExtractor(values: ExtractedFieldValues()),
                geocoder: FakeGeocoder(result: nil))
            await processor.process(id)
            let record = try await store.snapshot(id)
            #expect(record == nil)
            #expect(!FileManager.default.fileExists(atPath: images.folder(for: id).path))
        }
    }

    // F1: processedAt marks a finished run, including a blank scan, so the sweep skips it.
    @Test func processedAtSetAfterProcessing() async throws {
        try await withStore { store, images in
            let blank = try await store.createReceipt(pages: [page(nil)], collection: .personal)
            let text = try await store.createReceipt(pages: [page("TARGET 12/01/2026")], collection: .personal)
            #expect(try await store.snapshot(blank)?.processedAt == nil)
            #expect(Set(try await store.unprocessedReceiptIDs()) == [blank, text])
            let processor = ReceiptProcessor(
                store: store, images: images, recognizer: TextRecognizer(),
                extractor: FixedExtractor(values: ExtractedFieldValues(merchantName: "Target")),
                geocoder: FakeGeocoder(result: nil))
            let before = Date.now
            await processor.process(blank)
            await processor.process(text)
            for id in [blank, text] {
                let processedAt = try #require(try await store.snapshot(id)?.processedAt)
                #expect(processedAt >= before)
            }
            #expect(try await store.unprocessedReceiptIDs().isEmpty)
        }
    }

    @Test func failedRecognitionLeavesReceiptUnprocessed() async throws {
        try await withStore { store, images in
            struct Failure: Error {}
            let id = try await store.createReceipt(pages: [page("TARGET")], collection: .personal)
            let processor = ReceiptProcessor(
                store: store, images: images, recognizer: TextRecognizer { _ in throw Failure() },
                extractor: FixedExtractor(values: ExtractedFieldValues(merchantName: "Target")),
                geocoder: FakeGeocoder(result: nil))
            await processor.process(id)
            #expect(try await store.snapshot(id)?.processedAt == nil)
            #expect(try await store.unprocessedReceiptIDs() == [id])
        }
    }

    @Test func pagesAreReadInOrderAndOneFailureKeepsTheRest() async throws {
        try await withStore { store, images in
            struct Failure: Error {}
            // The stand-in tells the pages apart by height.
            let pages = [300, 310, 320].map { height in
                let context = CGContext(
                    data: nil, width: 200, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
                context.fill(CGRect(x: 0, y: 0, width: 200, height: height))
                return context.makeImage()!
            }
            let id = try await store.createReceipt(pages: pages, collection: .personal)
            let recognizer = TextRecognizer { page in
                if page.height == 310 { throw Failure() }
                return ["page \(page.height)"]
            }
            let processor = ReceiptProcessor(
                store: store, images: images, recognizer: recognizer,
                extractor: FixedExtractor(values: ExtractedFieldValues()),
                geocoder: FakeGeocoder(result: nil))
            await processor.process(id)
            let record = try #require(try await store.snapshot(id))
            #expect(record.recognizedText == "page 300\npage 320")
            #expect(record.processedAt != nil)
        }
    }
}
