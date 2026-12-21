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

    // Boxes from the Jysk receipt: a label and its amount are separate observations whose
    // boxes only partly overlap (crumpled paper), and must come out as one line.
    @Test func labelsAndAmountsShareARow() {
        let boxes: [(CGRect, String)] = [
            (CGRect(x: 0.572, y: 0.4400, width: 0.404, height: 0.0226), "920,00DKK"),
            (CGRect(x: 0.084, y: 0.4400, width: 0.236, height: 0.0198), "TOTAL"),
            (CGRect(x: 0.747, y: 0.4024, width: 0.229, height: 0.0090), "DKK 736,00"),
            (CGRect(x: 0.127, y: 0.3983, width: 0.120, height: 0.0087), "Netto"),
            (CGRect(x: 0.301, y: 0.8808, width: 0.476, height: 0.0465), "PJYSK"),
        ]
        #expect(TextRecognizer.rows(boxes) == ["PJYSK", "TOTAL 920,00DKK", "Netto DKK 736,00"])
    }

    @Test func allPagesFailedThrows() async throws {
        struct Failure: Error {}
        let recognizer = TextRecognizer { _ in throw Failure() }
        await #expect(throws: Failure.self) {
            try await recognizer.recognize([renderImage(nil), renderImage(nil)])
        }
    }
}
