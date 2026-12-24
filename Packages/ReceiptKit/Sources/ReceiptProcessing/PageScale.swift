import CoreGraphics

/// How large an imported page is kept. The limit is on pixels, not on the longest side, so a
/// tall page (a screenshot of a whole web page) isn't squeezed until it can't be read, and all
/// of a file's pages together fit in an iPhone's memory.
public enum PageScale {
    private static let maxPagePixels: CGFloat = 12_500_000
    private static let maxFilePixels: CGFloat = 100_000_000
    /// HEIC allows little more.
    private static let maxSide: CGFloat = 16_000

    /// `preferred`, or less if the page would be too large.
    public static func scale(for size: CGSize, preferred: CGFloat, pageCount: Int) -> CGFloat {
        let pixels = min(maxPagePixels, maxFilePixels / CGFloat(max(1, pageCount)))
        return min(preferred, (pixels / (size.width * size.height)).squareRoot(), maxSide / max(size.width, size.height))
    }
}
