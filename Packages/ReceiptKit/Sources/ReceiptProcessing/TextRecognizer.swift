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
            best(of: observation.topCandidates(5).map { ($0.string, $0.confidence) })
                .map { Piece(text: $0, observation: observation) }
        })
    }

    /// Vision's first reading, unless it is unsure of it and another one is a known store's
    /// name: a logo's artwork is easily read as an extra letter.
    static func best(of candidates: [(text: String, confidence: Float)]) -> String? {
        guard let first = candidates.first else { return nil }
        guard first.confidence < 0.5 else { return first.text }
        return candidates.first { KnownStores.contains($0.text) }?.text ?? first.text
    }

    /// One piece of text Vision found. Coordinates are normalized to the page, with the origin
    /// at the bottom left.
    struct Piece: Sendable {
        var text: String
        /// The middles of its left and right edges.
        var left: CGPoint
        var right: CGPoint
        /// Of the text itself; the bounding box of tilted text is taller.
        var height: Double

        var width: Double { right.x - left.x }
        var midX: Double { (left.x + right.x) / 2 }
        var midY: Double { (left.y + right.y) / 2 }
        var slope: Double { width > 0 ? (right.y - left.y) / width : 0 }
    }

    /// Joins pieces printed on the same row, left to right, and returns the rows top to bottom.
    /// Vision reports a label and its amount ("TOTAL" … "920,00") as separate pieces; kept
    /// apart, nothing ties the amount to its label.
    ///
    /// Receipts curl, so rows tilt, and by different amounts down the page: at the right edge an
    /// amount can be level with the label of the next row. So each piece joins the row whose
    /// last piece, followed along the local slope of the text, comes closest to it.
    static func rows(_ pieces: [Piece]) -> [String] {
        var rows: [[Piece]] = []
        for piece in pieces.sorted(by: { $0.left.x < $1.left.x }) {
            /// How far off the row's line this piece is; nil if it isn't on it.
            func distance(from row: [Piece]) -> Double? {
                let last = row[row.count - 1]
                // Pieces one above the other are on different rows.
                guard piece.left.x > last.right.x - 0.1 * min(piece.width, last.width) else { return nil }
                let slope = localSlope(at: (piece.midY + last.midY) / 2, in: pieces)
                let off = abs(piece.midY - (last.midY + slope * (piece.midX - last.midX)))
                return off <= 0.6 * min(piece.height, last.height) ? off : nil
            }
            let nearest = rows.indices
                .compactMap { i in distance(from: rows[i]).map { (row: i, distance: $0) } }
                .min { $0.distance < $1.distance }
            if let nearest { rows[nearest.row].append(piece) } else { rows.append([piece]) }
        }
        // Top to bottom by where each row crosses the middle of the page.
        return rows
            .map { row in
                let first = row[0]
                let slope = localSlope(at: first.midY, in: pieces)
                return (y: first.midY + slope * (0.5 - first.midX), text: row.map(\.text).joined(separator: " "))
            }
            .sorted { $0.y > $1.y }
            .map(\.text)
    }

    /// The typical slope of the text within a few lines of `y`: the median, counting each piece
    /// by its width, because the angle of a short piece is unreliable and logos and slogans
    /// are sometimes set at an angle.
    private static func localSlope(at y: Double, in pieces: [Piece]) -> Double {
        let lineHeight = pieces.map(\.height).sorted()[pieces.count / 2]
        let nearby = pieces.filter { abs($0.midY - y) <= 6 * lineHeight }.sorted { $0.slope < $1.slope }
        let half = nearby.reduce(0) { $0 + $1.width } / 2
        var width = 0.0
        for piece in nearby {
            width += piece.width
            if width >= half { return piece.slope }
        }
        return 0
    }
}

private extension TextRecognizer.Piece {
    init(text: String, observation: RecognizedTextObservation) {
        func middle(_ a: NormalizedPoint, _ b: NormalizedPoint) -> CGPoint {
            CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
        }
        self.init(
            text: text,
            left: middle(observation.topLeft, observation.bottomLeft),
            right: middle(observation.topRight, observation.bottomRight),
            height: observation.topLeft.y - observation.bottomLeft.y)
    }
}
