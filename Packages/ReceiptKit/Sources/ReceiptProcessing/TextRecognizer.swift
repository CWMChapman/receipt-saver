import CoreGraphics
import Foundation
import Vision

/// Reads text from page images with Vision.
public struct TextRecognizer: Sendable {
    public init() {}

    /// Returns the recognized lines of every page, top to bottom, pages joined by "\n".
    /// A page with no text contributes nothing.
    public func recognize(_ pages: [CGImage]) async throws -> String {
        var pageTexts: [String] = []
        for page in pages {
            var request = RecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            let observations = try await request.perform(on: page)
            // Normalized coordinates have their origin at the bottom left, so the top line has the largest y.
            let lines = observations
                .sorted { $0.boundingBox.cgRect.midY > $1.boundingBox.cgRect.midY }
                .compactMap { $0.topCandidates(1).first?.string }
            if !lines.isEmpty { pageTexts.append(lines.joined(separator: "\n")) }
        }
        return pageTexts.joined(separator: "\n")
    }
}
