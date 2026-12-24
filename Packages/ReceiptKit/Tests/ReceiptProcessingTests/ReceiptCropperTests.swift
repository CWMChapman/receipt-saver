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

    /// Enough lines within the outline that one elsewhere is a small share.
    private var inside: [ReceiptCropper.Outline] { lines(9, at: 350...500) }

    private func lines(_ count: Int, at x: ClosedRange<Double>) -> [ReceiptCropper.Outline] {
        (0..<count).map { i in
            let y = 300 + 50 * Double(i)
            return box(x, y...(y + 20))
        }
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
        #expect(isClose(box(300...600, 200...800).expanded(toInclude: [box(50...200, 400...420)] + inside, in: size),
                        box(290...610, 190...810)))
    }

    // The outline can stop at something lying across the receipt, or below a printed header.
    @Test func takesInLinesAboveAndBelow() {
        #expect(isClose(
            box(300...600, 200...800).expanded(toInclude: inside + [box(350...500, 820...840), box(350...500, 860...880)], in: size),
            box(290...610, 190...890)))
        // Too far to be sure of what is in between.
        #expect(box(300...600, 200...800).expanded(toInclude: inside + [box(350...500, 960...980)], in: size) == nil)
    }

    @Test func givesUpWhenMuchTextIsElsewhere() {
        #expect(box(300...600, 200...800).expanded(toInclude: inside + lines(5, at: 700...900), in: size) == nil)
    }

    /// The price column: few pieces, but on the same lines as the names.
    @Test func givesUpWhenTextLevelWithTheReceiptIsOutside() {
        let names = (0..<20).map { i in box(350...500, (220 + 28 * Double(i))...(235 + 28 * Double(i))) }
        let prices = names.prefix(3).map { box(700...760, $0.bottomLeft.y...$0.topLeft.y) }
        #expect(box(300...600, 200...800).expanded(toInclude: names + prices, in: size) == nil)
        #expect(box(300...600, 200...800).expanded(toInclude: names + prices.prefix(2), in: size) != nil)
    }

    @Test func givesUpWhenABarcodeIsElsewhere() {
        #expect(box(300...600, 200...800).expanded(toInclude: inside, barcodes: [box(700...900, 300...400)], in: size) == nil)
        #expect(isClose(box(300...600, 200...800).expanded(toInclude: inside, barcodes: [box(350...500, 300...400)], in: size),
                        box(290...610, 190...810)))
    }

    @Test func onlyARectangleSeenAtAnAngleIsPlausible() {
        #expect(box(300...600, 200...800).isPlausible)
        var shape = box(300...600, 200...800)
        shape.topLeft.x = 440
        shape.topRight.x = 520
        #expect(!shape.isPlausible)
        shape = box(300...600, 200...800)
        shape.topRight.y = 1300
        #expect(!shape.isPlausible)
        // Found around a page and a smaller receipt below it.
        shape = .init(topLeft: .init(x: 162, y: 2325), topRight: .init(x: 1650, y: 2325),
                      bottomRight: .init(x: 1650, y: 1228), bottomLeft: .init(x: 350, y: 150))
        #expect(!shape.isPlausible)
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

    /// The receipt upright, with something else in the photo.
    private func photo(receiptAt frame: CGRect, sideways: Bool = false, with extra: (CGContext) -> Void) throws -> CGImage {
        var receipt = CIImage(cgImage: try receipt())
        if sideways { receipt = receipt.oriented(.left) }
        let image = try #require(CIContext().createCGImage(receipt, from: receipt.extent))
        return try bitmap(1800, 2400, 0.25) { context in
            context.draw(image, in: frame)
            extra(context)
        }
    }

    private func text(of image: CGImage) async throws -> String { try await TextRecognizer().recognize([image]) }

    // A phone or a card lying across the receipt splits it in two.
    @Test(arguments: [1300.0, 1700, 1850]) func objectAcrossTheReceiptLosesNothing(y: Double) async throws {
        let photo = try photo(receiptAt: CGRect(x: 500, y: 400, width: 800, height: 1714)) { context in
            context.setFillColor(CGColor(red: 0.1, green: 0.1, blue: 0.1, alpha: 1))
            context.fill(CGRect(x: 300, y: y, width: 1200, height: 120))
        }
        let result = try await text(of: await ReceiptCropper().crop(photo))
        #expect(result.contains("KIOSKEN") && result.contains("TOTAL"), "\(result)")
    }

    // Another printed page above a receipt lying sideways.
    @Test func anotherDocumentDoesNotReplaceTheReceipt() async throws {
        let photo = try photo(receiptAt: CGRect(x: 200, y: 200, width: 1400, height: 653), sideways: true) { context in
            context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            context.fill(CGRect(x: 300, y: 1000, width: 1200, height: 1300))
            for i in 0..<18 {
                let attributes = [kCTFontAttributeName: CTFontCreateWithName("Menlo" as CFString, 36, nil)]
                let string = CFAttributedStringCreate(nil, "Another page, line \(i)" as CFString, attributes as CFDictionary)!
                context.textPosition = CGPoint(x: 380, y: 2200 - 65 * Double(i))
                CTLineDraw(CTLineCreateWithAttributedString(string), context)
            }
        }
        let cropped = await ReceiptCropper().crop(photo)
        // Either the receipt alone, upright, or everything.
        let result = try await text(of: cropped)
        #expect(result.contains("KIOSKEN") || cropped.width == photo.width, "\(cropped.width)x\(cropped.height) \(result)")
    }

    @Test func nothingToCropKeepsTheImage() async throws {
        for image in [try bitmap(900, 1200, 0.5), try receipt()] {
            let result = await ReceiptCropper().crop(image)
            #expect(result.width == image.width && result.height == image.height)
        }
    }
}
