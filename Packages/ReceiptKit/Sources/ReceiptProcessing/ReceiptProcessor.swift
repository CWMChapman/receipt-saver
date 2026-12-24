import CoreGraphics
import Foundation
import ImageIO
import ReceiptCore

/// Runs a saved receipt through processing: for each page, load it and read its text and
/// barcodes → extract fields → geocode the address → `ReceiptStore.applyExtracted` (which also
/// applies the store's return policy). A barcode's `pageIndex` is its page's position in
/// `pageFileNames`, also when an earlier page couldn't be loaded. Each stage's errors are swallowed, so the receipt always stays
/// saved, with `needsReview` left as it was. If the receipt is deleted meanwhile,
/// `applyExtracted` finds nothing and the run ends without writing anything.
/// A finished run sets `processedAt` (a blank scan too); a run where text recognition
/// failed on every page leaves it nil, and the recognized text untouched, so it is retried.
/// Callers run one receipt at a time (the app's processing queue); the actor itself is reentrant.
public actor ReceiptProcessor {
    private let store: ReceiptStore
    private let images: ImageStore
    private let recognizer: TextRecognizer
    private let extractor: any FieldExtractor
    private let geocoder: any AddressGeocoding

    public init(
        store: ReceiptStore,
        images: ImageStore,
        recognizer: TextRecognizer,
        extractor: any FieldExtractor,
        geocoder: any AddressGeocoding
    ) {
        self.store = store
        self.images = images
        self.recognizer = recognizer
        self.extractor = extractor
        self.geocoder = geocoder
    }

    /// Never throws. Stops quietly if the receipt is gone or the task is cancelled.
    public func process(_ id: UUID) async {
        guard let record = try? await store.snapshot(id) else { return }

        // One page at a time, so only one decoded page is in memory, and none during the
        // slower steps after. Text and barcodes are read from a page at the same time.
        var pageTexts: [String] = []
        var readablePages = 0
        var failedPages = 0
        // Nil once any page's detection fails: the receipt's barcodes are then left as they were.
        var barcodes: [DetectedBarcode]? = []
        for (index, name) in record.pageFileNames.enumerated() {
            if Task.isCancelled { return }
            guard let page = loadImage(images.url(for: name, receipt: id)) else { continue }
            readablePages += 1
            async let pageText = recognizer.recognize([page])
            async let pageCodes = Barcodes.detect(in: page, pageIndex: index)
            do {
                let text = try await pageText
                if !text.isEmpty { pageTexts.append(text) }
            } catch {
                failedPages += 1
            }
            if let codes = try? await pageCodes {
                barcodes?.append(contentsOf: codes)
            } else {
                barcodes = nil
            }
        }
        if Task.isCancelled { return }

        // As `TextRecognizer.recognize` over all pages: failed only if every page failed.
        let recognitionFailed = readablePages > 0 && failedPages == readablePages
        let text = pageTexts.joined(separator: "\n")

        var values = ExtractedFieldValues()
        if !text.isEmpty, let extracted = try? await extractor.extract(from: text) {
            values = extracted
        }
        values.recognizedText = recognitionFailed ? nil : text
        values.barcodes = barcodes
        if Task.isCancelled { return }

        if let address = values.merchantAddress, !address.isEmpty,
           let place = try? await geocoder.place(for: address) {
            values.latitude = place.coordinate.latitude
            values.longitude = place.coordinate.longitude
            if let found = place.address {
                values.merchantAddress = TownCorrection.apply(to: address, found: found)
            }
        }
        if Task.isCancelled { return }

        // False means the receipt was deleted meanwhile: nothing to do.
        _ = try? await store.applyExtracted(values, to: id, markProcessed: !recognitionFailed)
    }

    private nonisolated func loadImage(_ url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }
}
