import CoreGraphics
import CoreText
import Foundation
import Testing
@testable import ReceiptProcessing

private func renderImage(_ text: String?, width: Int = 800, height: Int = 200) throws -> CGImage {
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
        let string = CFAttributedStringCreate(nil, text as CFString, attributes as CFDictionary)!
        let line = CTLineCreateWithAttributedString(string)
        context.textPosition = CGPoint(x: 40, y: 80)
        CTLineDraw(line, context)
    }
    return try #require(context.makeImage())
}

/// A made-up receipt, turned by `tilt` degrees.
private func renderReceipt(_ lines: [(label: String, amount: String)], tilt: Double) throws -> CGImage {
    let context = try #require(CGContext(
        data: nil, width: 900, height: 1200, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: 900, height: 1200))
    context.translateBy(x: 450, y: 600)
    context.rotate(by: tilt * .pi / 180)
    context.translateBy(x: -450, y: -600)
    func draw(_ text: String, x: Double, y: Double, size: Double = 28) {
        let attributes = [kCTFontAttributeName: CTFontCreateWithName("Menlo" as CFString, size, nil)]
        let string = CFAttributedStringCreate(nil, text as CFString, attributes as CFDictionary)!
        context.textPosition = CGPoint(x: x, y: y)
        CTLineDraw(CTLineCreateWithAttributedString(string), context)
    }
    draw("KIOSKEN", x: 330, y: 1100, size: 50)
    draw("Eksempelvej 10", x: 300, y: 1040)
    draw("1000 København", x: 300, y: 1000)
    for (i, line) in lines.enumerated() {
        draw(line.label, x: 80, y: 900 - 42 * Double(i))
        draw(line.amount, x: 740, y: 900 - 42 * Double(i))
    }
    return try #require(context.makeImage())
}

@Suite struct TextRecognizerTests {
    @Test func recognizesRenderedText() async throws {
        let text = try await TextRecognizer().recognize([renderImage("TOTAL 42.18")])
        #expect(text.contains("42.18"))
    }

    @Test func blankPageDoesNotCrash() async throws {
        let text = try await TextRecognizer().recognize([renderImage(nil)])
        #expect(text.isEmpty)
    }

    @Test func noPagesIsEmpty() async throws {
        #expect(try await TextRecognizer().recognize([]) == "")
    }

    // F1: one failed page must not drop the other pages' text.
    @Test func failedPageKeepsOtherPagesText() async throws {
        struct Failure: Error {}
        let recognizer = TextRecognizer { page in
            if page.width == 10 { throw Failure() }
            return ["PAGE \(page.width)"]
        }
        let text = try await recognizer.recognize([renderImage(nil, width: 20), renderImage(nil, width: 10),
                                                   renderImage(nil, width: 30)])
        #expect(text == "PAGE 20\nPAGE 30")
    }

    /// A piece of text whose baseline rises by `slope` (page heights per page width).
    private func piece(
        _ text: String, x: ClosedRange<Double>, y: Double, height: Double, slope: Double = 0
    ) -> TextRecognizer.Piece {
        let rise = slope * (x.upperBound - x.lowerBound) / 2
        return TextRecognizer.Piece(
            text: text, left: CGPoint(x: x.lowerBound, y: y - rise), right: CGPoint(x: x.upperBound, y: y + rise),
            height: height)
    }

    // Geometry from a crumpled receipt: a label and its amount are separate pieces whose
    // heights only partly overlap, and must come out as one line.
    @Test func labelsAndAmountsShareARow() {
        #expect(TextRecognizer.rows([
            piece("920,00DKK", x: 0.572...0.976, y: 0.4513, height: 0.0226),
            piece("TOTAL", x: 0.084...0.320, y: 0.4499, height: 0.0198),
            piece("DKK 736,00", x: 0.747...0.976, y: 0.4069, height: 0.0090),
            piece("Netto", x: 0.127...0.247, y: 0.40265, height: 0.0087),
            piece("PJYSK", x: 0.301...0.777, y: 0.9040, height: 0.0465),
        ]) == ["PJYSK", "TOTAL 920,00DKK", "Netto DKK 736,00"])
    }

    // Geometry from a receipt whose rows fall to the right: at one x the street is level with
    // the postcode at another. The short postcode's own angle is far off, as it often is.
    @Test func rowsFollowFallingText() {
        #expect(TextRecognizer.rows([
            piece("BUTIK", x: 0.32...0.75, y: 0.8609, height: 0.0556),
            piece("EKSEMPELVEJ 10", x: 0.45...0.66, y: 0.7286, height: 0.0179, slope: -0.015),
            piece("1000", x: 0.34...0.44, y: 0.7154, height: 0.0185, slope: -0.107),
            piece("KØBENHAVN", x: 0.51...0.77, y: 0.7063, height: 0.0188, slope: -0.028),
            piece("Tlf : 12 34 56 78", x: 0.38...0.74, y: 0.6874, height: 0.0199, slope: -0.031),
            piece("CVR. NR.12345678", x: 0.39...0.72, y: 0.6665, height: 0.0202, slope: -0.034),
            piece("SMØR SALTET", x: 0.16...0.58, y: 0.6307, height: 0.0217, slope: -0.029),
            piece("RABAT", x: 0.15...0.29, y: 0.6121, height: 0.0204),
            piece("24,95", x: 0.84...0.96, y: 0.6097, height: 0.0245),
            piece("9,95-", x: 0.87...0.98, y: 0.5884, height: 0.0213),
        ]) == [
            "BUTIK", "EKSEMPELVEJ 10", "1000 KØBENHAVN", "Tlf : 12 34 56 78", "CVR. NR.12345678",
            "SMØR SALTET 24,95", "RABAT 9,95-",
        ])
    }

    @Test func rowsFollowRisingText() {
        #expect(TextRecognizer.rows([
            piece("1000", x: 0.30...0.39, y: 0.7296, height: 0.0173, slope: 0.038),
            piece("KØBENHAVN", x: 0.46...0.72, y: 0.7378, height: 0.0180, slope: 0.034),
            piece("EKSEMPELVEJ 10", x: 0.40...0.61, y: 0.7547, height: 0.0165, slope: 0.032),
            piece("39,95", x: 0.80...0.92, y: 0.6558, height: 0.0221, slope: 0.028),
            piece("JULEØL 50 CL", x: 0.13...0.77, y: 0.6448, height: 0.0187, slope: 0.032),
            piece("9,99-", x: 0.83...0.95, y: 0.6339, height: 0.0226),
            piece("RABAT", x: 0.13...0.25, y: 0.6148, height: 0.0177, slope: 0.020),
        ]) == ["EKSEMPELVEJ 10", "1000 KØBENHAVN", "JULEØL 50 CL 39,95", "RABAT 9,99-"])
    }

    // Vision reports an angle of 0 for much of the text on a slightly tilted page.
    @Test(arguments: [-4.0, -3, -2, 0, 2, 3, 4]) func tiltedAmountsStayWithTheirLabels(tilt: Double) async throws {
        let lines = [("KAFFE", "25,00"), ("BOLLE MED OST", "35,00"), ("MOMS", "12,00"), ("RABAT", "5,00-"),
                     ("TOTAL", "60,00"), ("KONTANT", "100,00"), ("RETUR", "40,00")]
        let rows = try await TextRecognizer().recognize([renderReceipt(lines, tilt: tilt)]).components(separatedBy: "\n")
        for (label, amount) in lines {
            #expect(rows.contains("\(label) \(amount)"), "\(rows)")
        }
    }

    /// A screenshot of a whole web page: read in one go, nothing on it is found.
    @Test func everyRowOfATallPageIsReadOnce() async throws {
        let width = 1170, height = 12_000, count = 92
        let context = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let font = [kCTFontAttributeName: CTFontCreateWithName("Helvetica" as CFString, 45, nil)] as CFDictionary
        func draw(_ text: String, x: Double, y: Double) {
            context.textPosition = CGPoint(x: x, y: y)
            CTLineDraw(CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, text as CFString, font)!), context)
        }
        for i in 0..<count {
            draw("PRODUCT \(100 + i)", x: 60, y: Double(height - 200 - 125 * i))
            draw("\(200 + i).00", x: 900, y: Double(height - 200 - 125 * i))
        }
        let image = try #require(context.makeImage())
        let rows = try await TextRecognizer().recognize([image]).components(separatedBy: "\n")
        #expect(rows == (0..<count).map { "PRODUCT \(100 + $0) \(200 + $0).00" })
    }

    @Test func sectionsCoverATallPage() {
        #expect(PageSection.sections(width: 1000, height: 4000).isEmpty)
        let sections = PageSection.sections(width: 1000, height: 12_300)
        #expect(sections.first?.owned.lowerBound == 0 && sections.last?.owned.upperBound == 12_300)
        #expect(zip(sections, sections.dropFirst()).allSatisfy { $0.owned.upperBound == $1.owned.lowerBound })
        #expect(sections.allSatisfy { $0.rect.minY >= 0 && $0.rect.maxY <= 12_300 && $0.rect.height <= 3000 })
    }

    // A speck between a label and its amount doesn't come between them.
    @Test func speckDoesNotSplitARow() {
        #expect(TextRecognizer.rows([
            piece("TOTAL", x: 0.1...0.3, y: 0.5, height: 0.02),
            piece(".", x: 0.4...0.41, y: 0.501, height: 0.004),
            piece("45,00", x: 0.75...0.9, y: 0.506, height: 0.02),
        ]) == ["TOTAL . 45,00"])
    }

    // Two pieces printed one above the other never join, however tight the lines.
    @Test func stackedPiecesStayApart() {
        #expect(TextRecognizer.rows([
            piece("Super", x: 0.25...0.57, y: 0.870, height: 0.05),
            piece("Butik", x: 0.25...0.70, y: 0.845, height: 0.05),
        ]) == ["Super", "Butik"])
    }

    @Test func allPagesFailedThrows() async throws {
        struct Failure: Error {}
        let recognizer = TextRecognizer { _ in throw Failure() }
        await #expect(throws: Failure.self) {
            try await recognizer.recognize([renderImage(nil), renderImage(nil)])
        }
    }
}
