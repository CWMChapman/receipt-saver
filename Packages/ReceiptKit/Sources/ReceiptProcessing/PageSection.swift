import CoreGraphics

/// Part of a very tall page, such as a screenshot of a whole web page. Vision shrinks what it
/// is given, so it finds little or nothing on such a page as a whole. The parts overlap, so
/// that nothing is cut; what is found counts for the part that owns its position.
struct PageSection: Equatable {
    /// In pixels, with the origin at the top left.
    var rect: CGRect
    var owned: Range<Double>

    /// Empty if the page can be read as a whole.
    /// `overlap` is a share of the width.
    static func sections(width: Int, height: Int, overlap: Double = 0.2) -> [PageSection] {
        guard width > 0, height > 4 * width else { return [] }
        let count = (Double(height) / (2.5 * Double(width))).rounded(.up)
        let step = Double(height) / count
        let overlap = overlap * Double(width)
        return (0..<Int(count)).map { i in
            let isLast = i == Int(count) - 1
            let owned = Double(i) * step..<(isLast ? Double(height) : Double(i + 1) * step)
            let top = max(0, (owned.lowerBound - overlap).rounded(.down))
            let bottom = min(Double(height), (owned.upperBound + overlap).rounded(.up))
            return PageSection(rect: CGRect(x: 0, y: top, width: Double(width), height: bottom - top), owned: owned)
        }
    }
}
