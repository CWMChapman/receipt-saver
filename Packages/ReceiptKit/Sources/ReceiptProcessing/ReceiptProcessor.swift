import CoreGraphics
import Foundation
import ImageIO
import ReceiptCore

/// Runs a saved receipt through processing: load pages → recognize text → extract fields →
/// detect barcodes → geocode the address → `ReceiptStore.applyExtracted` (which also applies
/// the store's return policy). Each stage's errors are swallowed, so the receipt always stays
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

        let pages = record.pageFileNames.compactMap { loadImage(images.url(for: $0, receipt: id)) }
        if Task.isCancelled { return }

        let text: String
        var recognitionFailed = false
        do {
            text = try await recognizer.recognize(pages)
        } catch {
            text = ""
            recognitionFailed = true
        }
        if Task.isCancelled { return }

        var values = ExtractedFieldValues()
        if !text.isEmpty, let extracted = try? await extractor.extract(from: text) {
            values = extracted
        }
        values.recognizedText = recognitionFailed ? nil : text
        if Task.isCancelled { return }

        values.barcodes = try? await Barcodes.detect(in: pages)
        if Task.isCancelled { return }

        if let address = values.merchantAddress, !address.isEmpty,
           let coordinate = try? await geocoder.coordinate(for: address) {
            values.latitude = coordinate.latitude
            values.longitude = coordinate.longitude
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
