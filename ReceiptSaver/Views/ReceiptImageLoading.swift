import CoreGraphics
import Foundation
import ImageIO

/// Reads receipt page images from disk, off the main actor. Read-only: writes go through
/// `ReceiptStore`.
nonisolated enum ReceiptImageLoading {
    /// The image at `url`, downsampled so its longer side is at most `maxPixelSize`
    /// (nil = full size). Nil if the file is missing or unreadable.
    @concurrent
    static func load(_ url: URL, maxPixelSize: Int? = nil) async -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        guard let maxPixelSize else {
            // Decoded here rather than on the main thread when first drawn.
            let options = [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
            return CGImageSourceCreateImageAtIndex(source, 0, options)
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}
