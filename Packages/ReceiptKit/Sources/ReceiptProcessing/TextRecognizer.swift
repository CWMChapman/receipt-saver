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
        let sections = PageSection.sections(width: page.width, height: page.height)
        guard !sections.isEmpty else { return positionedRows(try await visionPieces(page)).map(\.text) }
        // Vision now and then takes a section for upside down; cut a little differently, it doesn't.
        let otherCuts = PageSection.sections(width: page.width, height: page.height, overlap: 0.1)
        var lines: [String] = []
        for (first, second) in zip(sections, otherCuts) {
            var section = first
            guard let image = page.cropping(to: section.rect) else { continue }
            var pieces = try await visionPieces(image)
            if isUpsideDown(pieces), let image = page.cropping(to: second.rect) {
                section = second
                pieces = try await visionPieces(image)
            }
            lines += positionedRows(pieces)
                .filter { section.owned.contains(section.rect.minY + (1 - $0.y) * section.rect.height) }
                .map(\.text)
        }
        return lines
    }

    private static func isUpsideDown(_ pieces: [Piece]) -> Bool {
        pieces.count { $0.height < 0 } * 2 > pieces.count
    }

    private static func visionPieces(_ page: CGImage) async throws -> [Piece] {
        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        let observations = try await request.perform(on: page)
        return observations.compactMap { observation in
            best(of: observation.topCandidates(5).map { ($0.string, $0.confidence) })
                .map { Piece(text: $0, observation: observation) }
        }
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
        positionedRows(pieces).map(\.text)
    }

    /// The rows, with the height at which each crosses the middle of the page.
    private static func positionedRows(_ pieces: [Piece]) -> [(y: Double, text: String)] {
        guard !pieces.isEmpty else { return [] }
        let lineHeight = pieces.map(\.height).sorted()[pieces.count / 2]
        var slopes: [Int: Double] = [:]
        /// The slope near `y`, worked out once per half line.
        func slope(at y: Double) -> Double {
            let step = max(lineHeight / 2, 0.001)
            let key = Int((y / step).rounded())
            if let known = slopes[key] { return known }
            let slope = localSlope(at: Double(key) * step, in: pieces, lineHeight: lineHeight)
            slopes[key] = slope
            return slope
        }

        var rows: [[Piece]] = []
        for piece in pieces.sorted(by: { $0.left.x < $1.left.x }) {
            /// How far off the row's line this piece is; nil if it isn't on it.
            func distance(from row: [Piece]) -> Double? {
                let last = row[row.count - 1]
                guard piece.isRight(of: last) else { return nil }
                let off = piece.distance(from: last, slope: slope(at: (piece.midY + last.midY) / 2))
                // The row's tallest piece, so that a speck doesn't end the row.
                return off <= 0.6 * min(piece.height, row.map(\.height).max() ?? 0) ? off : nil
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
                return (y: first.midY + slope(at: first.midY) * (0.5 - first.midX),
                        text: row.map(\.text).joined(separator: " "))
            }
            .sorted { $0.y > $1.y }
    }

    /// The slope of the text within some lines of `y`: the one that best lines pieces up with
    /// others to their right. Lining labels up with the amounts one row off can look almost as
    /// good, so the angles Vision reports count a little too. They can't be used alone: on
    /// slightly tilted text many of them are 0.
    private static func localSlope(at y: Double, in pieces: [Piece], lineHeight: Double) -> Double {
        let nearby = pieces.filter { abs($0.midY - y) <= 9 * lineHeight }
        let reported = (medianSlope(of: nearby.isEmpty ? pieces : nearby) + medianSlope(of: pieces)) / 2
        let pairs = nearby.map { piece in (piece, nearby.filter { $0.isRight(of: piece) }) }
        func score(_ slope: Double) -> Double {
            let alignment = pairs.reduce(0.0) { sum, pair in
                sum + (pair.1.map { other in
                    let off = other.distance(from: pair.0, slope: slope) / (0.6 * min(pair.0.height, other.height))
                    return max(0, 1 - off * off)
                }.max() ?? 0)
            }
            return alignment - 10 * abs(slope - reported)
        }
        // Up to about 9° on a page 4:3 high.
        return stride(from: -60, through: 60, by: 1)
            .map { (slope: Double($0) * 0.002, score: score(Double($0) * 0.002)) }
            .max { $0.score < $1.score }?.slope ?? 0
    }

    /// The median of the slopes Vision reports, counting each piece by its width.
    private static func medianSlope(of pieces: [Piece]) -> Double {
        let half = pieces.reduce(0) { $0 + $1.width } / 2
        var width = 0.0
        for piece in pieces.sorted(by: { $0.slope < $1.slope }) {
            width += piece.width
            if width >= half { return piece.slope }
        }
        return 0
    }
}

private extension TextRecognizer.Piece {
    /// Pieces one above the other are not.
    func isRight(of other: Self) -> Bool {
        left.x > other.right.x - 0.1 * min(width, other.width)
    }

    /// How far this is above or below the line through `other` with this slope.
    func distance(from other: Self, slope: Double) -> Double {
        abs(midY - (other.midY + slope * (midX - other.midX)))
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
