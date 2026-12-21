import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import Testing
import ReceiptCore
@testable import ReceiptProcessing

/// A Code 128 barcode made with Core Image, scaled up and centered on a white page.
private func code128Page(_ payload: String) throws -> CGImage {
    let filter = CIFilter.code128BarcodeGenerator()
    filter.message = Data(payload.utf8)
    filter.quietSpace = 10
    let barcode = try #require(filter.outputImage)
        .samplingNearest()
        .transformed(by: CGAffineTransform(scaleX: 4, y: 4))
    let context = CIContext()
    let bars = try #require(context.createCGImage(barcode, from: barcode.extent.integral))

    let width = bars.width + 200, height = bars.height + 400
    let page = try #require(CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    page.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
    page.fill(CGRect(x: 0, y: 0, width: width, height: height))
    page.interpolationQuality = .none
    page.draw(bars, in: CGRect(x: 100, y: 200, width: bars.width, height: bars.height))
    return try #require(page.makeImage())
}

private func code(_ symbology: String, _ payload: String) -> DetectedBarcode {
    DetectedBarcode(symbology: symbology, payload: payload, pageIndex: 0, boundingBox: .zero)
}

@Suite struct BarcodeTests {
    @Test func detectsGeneratedCode128() async throws {
        let codes = try await Barcodes.detect(in: [code128Page("123456789012")])
        let found = try #require(codes.first)
        #expect(found.payload == "123456789012")
        #expect(found.symbology == "code128")
        #expect(found.pageIndex == 0)
        #expect(found.boundingBox.minX >= 0 && found.boundingBox.maxX <= 1)
        #expect(found.boundingBox.minY >= 0 && found.boundingBox.maxY <= 1)
        #expect(found.boundingBox.width > 0 && found.boundingBox.height > 0)
    }

    @Test func rankingPrefersLinearLongNumeric() {
        let codes = [
            code("qr", "https://example.com/receipt/123"),
            code("code128", "1234"),
            code("itf14", "98765432101234"),
        ]
        #expect(Barcodes.preferredIndex(codes) == 2)
    }

    @Test func rankingEdgeCases() {
        #expect(Barcodes.preferredIndex([]) == nil)
        // A 2D code alone is still preferred over nothing.
        #expect(Barcodes.preferredIndex([code("qr", "hello")]) == 0)
        // Ties go to the earliest.
        #expect(Barcodes.preferredIndex([code("code128", "1111"), code("code39", "2222")]) == 0)
        // A linear code beats a longer numeric 2D code.
        #expect(Barcodes.preferredIndex([code("pdf417", "123456789012345"), code("code39", "12")]) == 1)
    }

    @Test func rendersSupportedSymbologies() {
        for symbology in ["code128", "qr", "pdf417", "aztec"] {
            let image = Barcodes.render(code(symbology, "123456789012"), scale: 3)
            #expect(image != nil, "\(symbology)")
            if let image { #expect(image.width > 0 && image.height > 0) }
        }
        #expect(Barcodes.render(code("ean13", "4006381333931"), scale: 3) == nil)
    }

    @Test func renderScalesWithoutBlur() throws {
        let small = try #require(Barcodes.render(code("code128", "1234"), scale: 1))
        let large = try #require(Barcodes.render(code("code128", "1234"), scale: 4))
        #expect(large.width == small.width * 4)
    }
}
