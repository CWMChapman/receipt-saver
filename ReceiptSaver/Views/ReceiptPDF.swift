import CoreGraphics
import CoreTransferable
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A receipt's pages as one PDF, for `ShareLink`. The file is written to the temporary
/// directory only when the user actually shares.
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
