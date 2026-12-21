import CoreGraphics
import CoreTransferable
import Foundation
import ImageIO
import UniformTypeIdentifiers
import ReceiptCore

/// A receipt's pages as one PDF, for `ShareLink` and for dragging a receipt out of the list.
/// The file is written to the temporary directory only when the user actually shares or drops.
nonisolated struct ReceiptPDF: Transferable {
    /// Page image files, in order.
    let pageURLs: [URL]
    /// The shared file's name, without extension.
    let fileName: String

    enum PDFError: Error { case noPages, cannotCreate }

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .pdf) { pdf in
            SentTransferredFile(try pdf.write())
        }
    }

    /// Writes one PDF page per image, each sized to a US Letter width (612 pt) and the
    /// image's aspect ratio. Unreadable pages are skipped.
    func write() throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("SharedReceipts", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(fileName).appendingPathExtension("pdf")

        guard let context = CGContext(url as CFURL, mediaBox: nil, nil) else {
            throw PDFError.cannotCreate
        }
        var pages = 0
        for pageURL in pageURLs {
            guard let source = CGImageSourceCreateWithURL(pageURL as CFURL, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
                  image.width > 0, image.height > 0
            else { continue }
            let width: CGFloat = 612
            let height = width * CGFloat(image.height) / CGFloat(image.width)
            var box = CGRect(x: 0, y: 0, width: width, height: height)
            context.beginPage(mediaBox: &box)
            context.interpolationQuality = .high
            context.draw(image, in: box)
            context.endPage()
            pages += 1
        }
        context.closePDF()
        guard pages > 0 else {
            try? FileManager.default.removeItem(at: folder)
            throw PDFError.noPages
        }
        return url
    }
}

extension ReceiptPDF {
    /// The receipt's pages, named by `fileName(for:)`.
    @MainActor
    init(receipt: Receipt, imageStore: ImageStore) {
        self.init(
            pageURLs: receipt.pageFileNames.map { imageStore.url(for: $0, receipt: receipt.id) },
            fileName: Self.fileName(for: receipt))
    }

    /// e.g. "Target 2026-12-18", or "Receipt" when nothing is known, as a safe file name.
    @MainActor
    static func fileName(for receipt: Receipt) -> String {
        var parts: [String] = []
        if let name = receipt.merchantName, !name.isEmpty { parts.append(name) }
        if let date = receipt.purchaseDate { parts.append(date.formatted(.iso8601.year().month().day())) }
        if parts.isEmpty { parts.append(String(localized: "Receipt")) }
        return safeFileName(parts.joined(separator: " ")) ?? String(localized: "Receipt")
    }

    /// `name` as a single visible path component: slashes, colons, backslashes, line breaks
    /// and control characters become "-", and leading dots and surrounding spaces are
    /// dropped (so never "." or ".."). Nil when nothing is left.
    nonisolated static func safeFileName(_ name: String) -> String? {
        let unsafe = CharacterSet(charactersIn: "/:\\").union(.controlCharacters).union(.newlines)
        let cleaned = name.components(separatedBy: unsafe).joined(separator: "-")
            .trimmingCharacters(in: .whitespaces)
        let visible = String(cleaned.drop(while: { $0 == "." })).trimmingCharacters(in: .whitespaces)
        return visible.isEmpty ? nil : visible
    }
}
