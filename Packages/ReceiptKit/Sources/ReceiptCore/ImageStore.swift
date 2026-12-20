import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Stores receipt page images as HEIC files on disk:
/// `<root>/<receipt-id>/page-<n>.heic` plus `thumbnail.heic`.
/// The data model stores file names only.
public struct ImageStore: Sendable {
    public enum StoreError: Error, Equatable {
        case noPages
        case encodingFailed(String)
    }

    static let thumbnailLongestSide = 400
    static let compressionQuality = 0.8

    public let root: URL

    public init(root: URL) {
        self.root = root
    }

    /// The default store at `Application Support/Receipts`.
    public static func appDefault() throws -> ImageStore {
        let support = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask,
            appropriateFor: nil, create: true)
        let root = support.appendingPathComponent("Receipts", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return ImageStore(root: root)
    }

    public func folder(for id: UUID) -> URL {
        root.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    public func url(for fileName: String, receipt id: UUID) -> URL {
        folder(for: id).appendingPathComponent(fileName)
    }

    public func thumbnailURL(for id: UUID) -> URL {
        url(for: "thumbnail.heic", receipt: id)
    }

    /// Writes `page-0.heic` ... and `thumbnail.heic`; returns the page file names.
    /// On failure the partially written folder is removed.
    public func savePages(_ pages: [CGImage], for id: UUID) throws -> [String] {
        guard let first = pages.first else { throw StoreError.noPages }
        let dir = folder(for: id)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        do {
            var names: [String] = []
            for (index, page) in pages.enumerated() {
                let name = "page-\(index).heic"
                try write(page, to: url(for: name, receipt: id))
                names.append(name)
            }
            try write(Self.thumbnail(of: first), to: thumbnailURL(for: id))
            return names
        } catch {
            try? FileManager.default.removeItem(at: dir)
            throw error
        }
    }

    /// Removes the receipt's folder. Succeeds if there is none.
    public func deleteAll(for id: UUID) throws {
        let dir = folder(for: id)
        guard FileManager.default.fileExists(atPath: dir.path) else { return }
        try FileManager.default.removeItem(at: dir)
    }

    // MARK: - Private

    private func write(_ image: CGImage, to url: URL) throws {
        guard let dest = CGImageDestinationCreateWithURL(
            url as CFURL, UTType.heic.identifier as CFString, 1, nil)
        else { throw StoreError.encodingFailed(url.lastPathComponent) }
        CGImageDestinationAddImage(dest, image, [
            kCGImageDestinationLossyCompressionQuality: Self.compressionQuality
        ] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            throw StoreError.encodingFailed(url.lastPathComponent)
        }
    }

    private static func thumbnail(of image: CGImage) throws -> CGImage {
        let longest = max(image.width, image.height)
        guard longest > thumbnailLongestSide else { return image }
        let scale = Double(thumbnailLongestSide) / Double(longest)
        let w = max(1, Int((Double(image.width) * scale).rounded()))
        let h = max(1, Int((Double(image.height) * scale).rounded()))
        guard let ctx = CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw StoreError.encodingFailed("thumbnail.heic") }
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let out = ctx.makeImage() else { throw StoreError.encodingFailed("thumbnail.heic") }
        return out
    }
}
