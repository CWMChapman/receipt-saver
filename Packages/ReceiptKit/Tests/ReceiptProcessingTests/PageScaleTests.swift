import CoreGraphics
import Testing
import ReceiptProcessing

@Suite struct PageScaleTests {
    private func size(_ w: CGFloat, _ h: CGFloat, preferred: CGFloat = 1, pages: Int = 1) -> CGSize {
        let s = PageScale.scale(for: CGSize(width: w, height: h), preferred: preferred, pageCount: pages)
        return CGSize(width: w * s, height: h * s)
    }

    @Test func ordinaryPagesKeepTheirSize() {
        #expect(size(595, 842, preferred: 2) == CGSize(width: 1190, height: 1684))
        #expect(size(3000, 4000) == CGSize(width: 3000, height: 4000))
        #expect(size(595, 842, preferred: 2, pages: 50).width > 1180)
    }

    /// A full-page screenshot of a web order: a phone wide, and very tall.
    @Test func tallPagesStayReadable() {
        #expect(size(390, 8000, preferred: 2).width > 750)
        #expect(size(400, 12_000).width == 400)
    }

    @Test func manyHugePagesFitInMemory() {
        for pages in [1, 5, 20, 50] {
            let page = size(3024, 4032, preferred: 2, pages: pages)
            #expect(page.width * page.height * CGFloat(pages) <= 101_000_000)
        }
        let strip = size(100, 100_000)
        #expect(strip.height <= 16_000)
    }
}
