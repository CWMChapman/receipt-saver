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

    @Test func allPagesFailedThrows() async throws {
        struct Failure: Error {}
        let recognizer = TextRecognizer { _ in throw Failure() }
        await #expect(throws: Failure.self) {
            try await recognizer.recognize([renderImage(nil), renderImage(nil)])
        }
    }
}
