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

    public static let thumbnailName = "thumbnail.heic"

    public func thumbnailURL(for id: UUID) -> URL {
        url(for: Self.thumbnailName, receipt: id)
    }

    /// A single path component naming a visible file: not empty, no "/" or NUL, and not
    /// starting with "." (so never "." or ".."). Names from outside (archives) must pass
    /// before they are joined to a path.
    public static func isPlainFileName(_ name: String) -> Bool {
        !name.isEmpty && !name.hasPrefix(".") && !name.contains("/") && !name.contains("\0")
    }

    /// Writes `page-0.heic` ... and `thumbnail.heic`; returns the page file names.
    /// On failure the partially written folder is removed.
    /// Encoding is slow, so it runs off the caller's actor, a few files at a time:
    /// each takes as much memory again as its page.
    @concurrent
    public func savePages(_ pages: [CGImage], for id: UUID) async throws -> [String] {
        guard let first = pages.first else { throw StoreError.noPages }
        let dir = folder(for: id)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let names = pages.indices.map { "page-\($0).heic" }
        do {
            // Leaves only once every child has finished, so the cleanup below can't race a write.
            try await withThrowingTaskGroup(of: Void.self) { group in
                for (index, (name, page)) in zip(names, pages).enumerated() {
                    if index >= 3 { try await group.next() }
                    group.addTask { try write(page, to: url(for: name, receipt: id)) }
                }
                group.addTask { try write(Self.thumbnail(of: first), to: thumbnailURL(for: id)) }
                try await group.waitForAll()
            }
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

    /// Replaces the receipt's folder with byte-for-byte copies of those of `names` that are
    /// regular files directly inside `source` (no re-encoding). Other files in `source` are
    /// left behind, as are names that aren't plain file names. The copies are staged in a hidden sibling folder and
    /// swapped in at the end, so a failure leaves the old folder (or none) untouched.
    public func importFiles(named names: [String], from source: URL, for id: UUID) throws {
        let wanted = Set(names.filter(Self.isPlainFileName))
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let staging = root.appendingPathComponent(".import-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: false)
        do {
            for file in try Self.regularFiles(in: source) where wanted.contains(file.lastPathComponent) {
                try fm.copyItem(at: file, to: staging.appendingPathComponent(file.lastPathComponent))
            }
            let dest = folder(for: id)
            if fm.fileExists(atPath: dest.path) {
                _ = try fm.replaceItemAt(dest, withItemAt: staging)
            } else {
                try fm.moveItem(at: staging, to: dest)
            }
        } catch {
            try? fm.removeItem(at: staging)
            throw error
        }
    }

    /// Copies, byte for byte, each of `names` that the receipt's folder lacks and that
    /// `source` has as a regular file. Each file is copied under a hidden name and then
    /// renamed, so a failure never leaves a partial file. Names that aren't plain file
    /// names are ignored. Returns how many files were copied.
    public func copyMissingFiles(_ names: [String], from source: URL, for id: UUID) throws -> Int {
        let fm = FileManager.default
        let dest = folder(for: id)
        let available = Set(try Self.regularFiles(in: source).map(\.lastPathComponent))
        var copied = 0
        for name in Set(names).sorted()
        where Self.isPlainFileName(name) && available.contains(name)
            && !fm.fileExists(atPath: dest.appendingPathComponent(name).path) {
            try fm.createDirectory(at: dest, withIntermediateDirectories: true)
            let staging = dest.appendingPathComponent(".import-\(UUID().uuidString)")
            do {
                try fm.copyItem(at: source.appendingPathComponent(name), to: staging)
                try fm.moveItem(at: staging, to: dest.appendingPathComponent(name))
            } catch {
                try? fm.removeItem(at: staging)
                throw error
            }
            copied += 1
        }
        return copied
    }

    /// The regular (non-hidden, non-symlink) files directly inside `folder`, by name.
    public static func regularFiles(in folder: URL) throws -> [URL] {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey]
        return try FileManager.default
            .contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])
            .filter {
                let values = try $0.resourceValues(forKeys: keys)
                return values.isRegularFile == true && values.isSymbolicLink != true
            }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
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
