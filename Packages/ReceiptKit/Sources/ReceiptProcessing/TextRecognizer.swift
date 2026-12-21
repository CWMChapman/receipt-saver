import CoreGraphics
import Foundation
import Vision

/// Reads text from page images with Vision.
public struct TextRecognizer: Sendable {
    /// Reads one page's lines, top to bottom.
    typealias PageReader = @Sendable (CGImage) async throws -> [String]

    private let readPage: PageReader

    public init() {
        readPage = Self.visionLines
    }

    /// For tests: a stand-in for Vision.
    init(readPage: @escaping PageReader) {
        self.readPage = readPage
    }

    /// Returns the recognized lines of every page, top to bottom, pages joined by "\n".
    /// A page with no text, or whose recognition fails, contributes nothing; the other
    /// pages' text is kept. Throws only if there were pages and every one of them failed.
    public func recognize(_ pages: [CGImage]) async throws -> String {
        var pageTexts: [String] = []
        var lastError: (any Error)?
        var failures = 0
        for page in pages {
            do {
                let lines = try await readPage(page)
                if !lines.isEmpty { pageTexts.append(lines.joined(separator: "\n")) }
            } catch {
                failures += 1
                lastError = error
            }
        }
        if let lastError, failures == pages.count { throw lastError }
        return pageTexts.joined(separator: "\n")
    }

    private static func visionLines(_ page: CGImage) async throws -> [String] {
        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        let observations = try await request.perform(on: page)
        return rows(observations.compactMap { observation in
            observation.topCandidates(1).first.map { (observation.boundingBox.cgRect, $0.string) }
        })
    }

    /// Joins observations that sit on the same printed row, left to right, and returns the rows
    /// top to bottom. Vision reports a label and its amount ("TOTAL" … "920,00") as separate
    /// observations; kept apart, nothing ties the amount to its label.
    /// Boxes are in normalized coordinates with the origin at the bottom left, so the top row
    /// has the largest y. Two boxes share a row when their vertical overlap is at least 40% of
    /// the shorter one's height, which tolerates the tilt of a crumpled or skewed receipt.
    static func rows(_ boxes: [(CGRect, String)]) -> [String] {
        var rows: [(anchor: CGRect, items: [(CGRect, String)])] = []
        for box in boxes.sorted(by: { $0.0.midY > $1.0.midY }) {
            if let i = rows.firstIndex(where: { sameRow($0.anchor, box.0) }) {
                rows[i].items.append(box)
            } else {
                rows.append((box.0, [box]))
            }
        }
        return rows.map { row in
            row.items.sorted { $0.0.minX < $1.0.minX }.map(\.1).joined(separator: " ")
        }
    }

    private static func sameRow(_ a: CGRect, _ b: CGRect) -> Bool {
        let overlap = min(a.maxY, b.maxY) - max(a.minY, b.minY)
        return overlap >= 0.4 * min(a.height, b.height)
    }
}
