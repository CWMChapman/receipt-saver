import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import CoreText
import Foundation
import Testing
@testable import ReceiptProcessing

@Suite struct ReceiptOutlineTests {
    private let size = CGSize(width: 1000, height: 1000)

    private func box(_ x: ClosedRange<Double>, _ y: ClosedRange<Double>) -> ReceiptCropper.Outline {
        .init(topLeft: CGPoint(x: x.lowerBound, y: y.upperBound), topRight: CGPoint(x: x.upperBound, y: y.upperBound),
              bottomRight: CGPoint(x: x.upperBound, y: y.lowerBound), bottomLeft: CGPoint(x: x.lowerBound, y: y.lowerBound))
    }

    private func isClose(_ a: ReceiptCropper.Outline?, _ b: ReceiptCropper.Outline) -> Bool {
        guard let a else { return false }
        return zip(a.corners, b.corners).allSatisfy { hypot($0.x - $1.x, $0.y - $1.y) < 0.5 }
    }

    @Test func movesOutByTheMargin() {
        #expect(isClose(box(300...600, 200...800).expanded(toInclude: [box(350...500, 400...420)], in: size),
                        box(290...610, 190...810)))
    }

    // A crumpled receipt: the outline runs through the start of a line.
    @Test func takesInTextThatCrossesAnEdge() {
        #expect(isClose(box(300...600, 200...800).expanded(toInclude: [box(260...500, 400...420)], in: size),
                        box(250...610, 190...810)))
    }

    // The rest of a cut line can be a piece of its own, just outside.
    @Test func takesInTextNextToTextTakenIn() {
        #expect(isClose(
            box(300...600, 200...800).expanded(toInclude: [box(230...255, 400...420), box(260...500, 400...420)], in: size),
            box(220...610, 190...810)))
    }

    @Test func ignoresTextElsewhere() {
        #expect(isClose(box(300...600, 200...800).expanded(toInclude: [box(50...200, 400...420)], in: size),
                        box(290...610, 190...810)))
    }

    @Test func givesUpWhenTooMuchIsOutside() {
        #expect(box(300...600, 200...800).expanded(toInclude: [box(100...500, 400...420)], in: size) == nil)
    }
}

@Suite struct ReceiptCropperTests {
    private func bitmap(_ width: Int, _ height: Int, _ gray: Double, _ draw: (CGContext) -> Void = { _ in }) throws -> CGImage {
        let context = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: gray, green: gray, blue: gray, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        draw(context)
        return try #require(context.makeImage())
    }

    private func receipt() throws -> CGImage {
        try bitmap(700, 1500, 0.96) { context in
            func draw(_ text: String, _ x: Double, _ y: Double, _ size: Double) {
                let attributes = [kCTFontAttributeName: CTFontCreateWithName("Menlo" as CFString, size, nil)]
                let string = CFAttributedStringCreate(nil, text as CFString, attributes as CFDictionary)!
                context.textPosition = CGPoint(x: x, y: y)
                CTLineDraw(CTLineCreateWithAttributedString(string), context)
            }
            draw("KIOSKEN", 200, 1380, 64)
            for i in 1...20 {
                draw("VARE NR \(i)", 50, 1280 - 50 * Double(i), 32)
                draw("\(i * 7),00", 530, 1280 - 50 * Double(i), 32)
            }
            draw("TOTAL", 50, 100, 40)
            draw("420,00", 510, 100, 40)
        }
    }

    /// The receipt lying on a dark table, and the photo stored with this orientation.
    private func photo(_ orientation: CGImagePropertyOrientation) throws -> CGImage {
        let filter = CIFilter.perspectiveTransform()
        filter.inputImage = CIImage(cgImage: try receipt())
        filter.topLeft = CGPoint(x: 420, y: 1950)
        filter.topRight = CGPoint(x: 1090, y: 2160)
        filter.bottomRight = CGPoint(x: 1480, y: 520)
        filter.bottomLeft = CGPoint(x: 800, y: 330)
        let table = CIImage(cgImage: try bitmap(1800, 2400, 0.25))
        let placed = try #require(filter.outputImage).composited(over: table).oriented(orientation)
        return try #require(CIContext().createCGImage(placed, from: placed.extent))
    }

    // Also when the photo is stored sideways, as when the camera pointed straight down.
    @Test(arguments: [CGImagePropertyOrientation.up, .left, .right, .down])
    func receiptComesOutUpright(orientation: CGImagePropertyOrientation) async throws {
        let cropped = await ReceiptCropper().crop(try photo(orientation))
        let shape = Double(cropped.width) / Double(cropped.height)
        #expect((0.3...0.55).contains(shape), "\(cropped.width)x\(cropped.height)")
        let lines = try await TextRecognizer().recognize([cropped]).components(separatedBy: "\n")
        #expect(lines.first == "KIOSKEN", "\(lines)")
        #expect(lines.contains("TOTAL 420,00"), "\(lines)")
    }

    @Test func nothingToCropKeepsTheImage() async throws {
        for image in [try bitmap(900, 1200, 0.5), try receipt()] {
            let result = await ReceiptCropper().crop(image)
            #expect(result.width == image.width && result.height == image.height)
        }
    }
}
