import CoreGraphics

/// Pixel math for showing a barcode sharply: whole-number scaling of a rendered code,
/// and cropping a detected code out of its page image.
nonisolated enum BarcodeGeometry {
    /// Pixels per module for a code rendered `naturalWidth` pixels wide at scale 1, so it fills
    /// at most `targetWidth` pixels. Always a whole number (each module stays an exact number
    /// of pixels) and at least 1.
    static func wholeNumberScale(targetWidth: CGFloat, naturalWidth: CGFloat) -> CGFloat {
        guard naturalWidth > 0, targetWidth.isFinite, targetWidth > 0 else { return 1 }
        return max(1, (targetWidth / naturalWidth).rounded(.down))
    }

    /// The pixel rectangle (top-left origin, as `CGImage.cropping(to:)` expects) of a Vision
    /// bounding box (normalized, bottom-left origin) in an image of the given size, grown by
    /// `padding` of the box's size on each side (at least `minimumPadding` pixels) and clamped
    /// to the image. Nil if nothing of it lies inside the image.
    static func cropRect(
        normalized box: CGRect, imageWidth: Int, imageHeight: Int,
        padding: CGFloat = 0.1, minimumPadding: CGFloat = 8
    ) -> CGRect? {
        let width = CGFloat(imageWidth)
        let height = CGFloat(imageHeight)
        guard width > 0, height > 0, !box.isNull, !box.isEmpty else { return nil }
        let pixels = CGRect(
            x: box.minX * width,
            y: (1 - box.maxY) * height,
            width: box.width * width,
            height: box.height * height)
        let padded = pixels.insetBy(
            dx: -max(pixels.width * padding, minimumPadding),
            dy: -max(pixels.height * padding, minimumPadding))
        let clamped = padded.intersection(CGRect(x: 0, y: 0, width: width, height: height)).integral
        guard !clamped.isNull, !clamped.isEmpty else { return nil }
        return clamped
    }
}
