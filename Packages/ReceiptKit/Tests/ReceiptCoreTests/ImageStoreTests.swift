import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import ReceiptCore

private func makeImage(width: Int, height: Int, gray: CGFloat = 0.5) -> CGImage {
    let ctx = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(CGColor(gray: gray, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
    return ctx.makeImage()!
}

private func withTempStore(_ body: (ImageStore, URL) throws -> Void) throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("ImageStoreTests-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    try body(ImageStore(root: root), root)
}

@Suite struct ImageStoreTests {
    @Test func savesPagesAndThumbnail() throws {
        try withTempStore { store, _ in
            let id = UUID()
            let pages = (0..<3).map { _ in makeImage(width: 100, height: 300) }
            let names = try store.savePages(pages, for: id)
            #expect(names == ["page-0.heic", "page-1.heic", "page-2.heic"])
            for name in names {
                #expect(FileManager.default.fileExists(atPath: store.url(for: name, receipt: id).path))
            }
            #expect(FileManager.default.fileExists(atPath: store.thumbnailURL(for: id).path))
        }
    }

    @Test func thumbnailLongestSideIs400() throws {
        try withTempStore { store, _ in
            let id = UUID()
            _ = try store.savePages([makeImage(width: 1000, height: 2000)], for: id)
            let src = CGImageSourceCreateWithURL(store.thumbnailURL(for: id) as CFURL, nil)!
            let img = CGImageSourceCreateImageAtIndex(src, 0, nil)!
            #expect(max(img.width, img.height) == 400)
        }
    }

    @Test func deleteRemovesFolder() throws {
        try withTempStore { store, _ in
            let id = UUID()
            _ = try store.savePages([makeImage(width: 100, height: 300)], for: id)
            try store.deleteAll(for: id)
            #expect(!FileManager.default.fileExists(atPath: store.folder(for: id).path))
        }
    }

    @Test func deleteWithoutFolderDoesNotThrow() throws {
        try withTempStore { store, _ in
            try store.deleteAll(for: UUID())
        }
    }

    @Test func manyPages() throws {
        try withTempStore { store, _ in
            let id = UUID()
            let pages = (0..<25).map { _ in makeImage(width: 100, height: 300) }
            let names = try store.savePages(pages, for: id)
            #expect(names.count == 25)
            for name in names {
                #expect(FileManager.default.fileExists(atPath: store.url(for: name, receipt: id).path))
            }
            try store.deleteAll(for: id)
            #expect(!FileManager.default.fileExists(atPath: store.folder(for: id).path))
        }
    }
}
