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
        // Normalized coordinates have their origin at the bottom left, so the top line has the largest y.
        return observations
            .sorted { $0.boundingBox.cgRect.midY > $1.boundingBox.cgRect.midY }
            .compactMap { $0.topCandidates(1).first?.string }
    }
}
