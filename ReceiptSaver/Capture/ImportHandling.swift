import CoreGraphics
import Foundation
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Page loading (off the main actor)

enum ImportError: Error {
    /// Neither a PDF nor an image.
    case unsupportedType
    /// The file couldn't be read or decoded, or has no pages.
    case unreadable
}

/// The content types the importer, drops and Continuity Camera accept.
nonisolated let importableContentTypes: [UTType] = [.image, .pdf]

/// The pages of an imported file: each PDF page rendered at 2× its media box on white,
/// or the first frame of an image, upright. Handles security-scoped URLs (from the file
/// importer and drops). Can be slow for long PDFs, so call it off the main actor.
nonisolated func pages(fromImportedURL url: URL) throws -> [CGImage] {
    let accessing = url.startAccessingSecurityScopedResource()
    defer {
        if accessing { url.stopAccessingSecurityScopedResource() }
    }
    guard let type = importableType(of: url) else { throw ImportError.unsupportedType }
    if type.conforms(to: .pdf) {
        guard let document = CGPDFDocument(url as CFURL) else { throw ImportError.unreadable }
        return try pages(from: document)
    }
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { throw ImportError.unreadable }
    return try pages(from: source)
}

/// The pages of PDF or image data, e.g. from Continuity Camera.
nonisolated func pages(fromData data: Data, contentType: UTType) throws -> [CGImage] {
    if contentType.conforms(to: .pdf) {
        guard let provider = CGDataProvider(data: data as CFData),
              let document = CGPDFDocument(provider)
        else { throw ImportError.unreadable }
        return try pages(from: document)
    }
    guard contentType.conforms(to: .image) else { throw ImportError.unsupportedType }
    guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { throw ImportError.unreadable }
    return try pages(from: source)
}

/// The file's type if it's one we import (an image or a PDF), else nil.
nonisolated func importableType(of url: URL) -> UTType? {
    guard url.isFileURL else { return nil }
    let type = (try? url.resourceValues(forKeys: [.contentTypeKey]))?.contentType
        ?? UTType(filenameExtension: url.pathExtension)
    guard let type, importableContentTypes.contains(where: { type.conforms(to: $0) }) else { return nil }
    return type
}

private nonisolated func pages(from document: CGPDFDocument) throws -> [CGImage] {
    guard document.numberOfPages > 0 else { throw ImportError.unreadable }
    var images: [CGImage] = []
    for number in 1...document.numberOfPages {
        guard let page = document.page(at: number) else { throw ImportError.unreadable }
        images.append(try render(page))
    }
    return images
}

/// Renders one PDF page at 2× its media box, honouring the page's rotation, on white.
private nonisolated func render(_ page: CGPDFPage) throws -> CGImage {
    let scale: CGFloat = 2
    let box = page.getBoxRect(.mediaBox).standardized
    let quarterTurns = ((page.rotationAngle / 90) % 4 + 4) % 4
    let size = quarterTurns % 2 == 0 ? box.size : CGSize(width: box.height, height: box.width)
    let width = Int((size.width * scale).rounded())
    let height = Int((size.height * scale).rounded())
    guard width > 0, height > 0,
          let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
          let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: colorSpace, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    else { throw ImportError.unreadable }

    context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    context.interpolationQuality = .high
    context.scaleBy(x: scale, y: scale)
    // The target rect is the rotated box's own size, so this transform only rotates and
    // moves the page into place; it never scales.
    context.concatenate(page.getDrawingTransform(
        .mediaBox, rect: CGRect(origin: .zero, size: size), rotate: 0, preserveAspectRatio: true))
    context.clip(to: box)
    context.drawPDFPage(page)

    guard let image = context.makeImage() else { throw ImportError.unreadable }
    return image
}

/// The first frame of an image, with its EXIF orientation applied, at full size.
private nonisolated func pages(from source: CGImageSource) throws -> [CGImage] {
    guard CGImageSourceGetCount(source) > 0,
          let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
          let pixelWidth = properties[kCGImagePropertyPixelWidth] as? Int,
          let pixelHeight = properties[kCGImagePropertyPixelHeight] as? Int
    else { throw ImportError.unreadable }
    let options: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceThumbnailMaxPixelSize: max(pixelWidth, pixelHeight),
        kCGImageSourceShouldCacheImmediately: true,
    ]
    guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
        throw ImportError.unreadable
    }
    return [image]
}

// MARK: - Ingesting into a window

extension WindowState {
    /// Imports each file as one receipt and selects the last one in this window.
    /// Files that can't be read are skipped and counted in `lastError`.
    func ingest(fileURLs urls: [URL], in app: AppModel) async {
        var failures = 0
        for url in urls {
            let loaded = await Task.detached(priority: .userInitiated) {
                try? pages(fromImportedURL: url)
            }.value
            guard let loaded, !loaded.isEmpty else {
                failures += 1
                continue
            }
            await ingest(pages: loaded, in: app)
        }
        Self.reportFailures(failures, in: app)
    }

    /// Imports each item (e.g. a Continuity Camera scan or photo) as one receipt and
    /// selects the last one in this window.
    func ingest(itemProviders providers: [NSItemProvider], in app: AppModel) async {
        var failures = 0
        for provider in providers {
            guard let type = Self.importableType(of: provider) else {
                failures += 1
                continue
            }
            let loaded: [CGImage]?
            do {
                let data = try await Self.loadData(of: provider, as: type)
                loaded = await Task.detached(priority: .userInitiated) {
                    try? pages(fromData: data, contentType: type)
                }.value
            } catch {
                loaded = nil
            }
            guard let loaded, !loaded.isEmpty else {
                failures += 1
                continue
            }
            await ingest(pages: loaded, in: app)
        }
        Self.reportFailures(failures, in: app)
    }

    private static func reportFailures(_ count: Int, in app: AppModel) {
        guard count > 0 else { return }
        app.lastError = String(localized: "^[\(count) file](inflect: true) couldn't be imported.")
    }

    /// PDF first (Continuity Camera's Scan Documents), else the provider's first image type.
    private static func importableType(of provider: NSItemProvider) -> UTType? {
        let types = provider.registeredContentTypes
        return types.first { $0.conforms(to: .pdf) } ?? types.first { $0.conforms(to: .image) }
    }

    private static func loadData(of provider: NSItemProvider, as type: UTType) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            _ = provider.loadDataRepresentation(for: type) { data, error in
                if let data {
                    continuation.resume(returning: data)
                } else {
                    continuation.resume(throwing: error ?? ImportError.unreadable)
                }
            }
        }
    }
}

// MARK: - View modifiers

extension View {
    /// Attaches this window's capture UI: the document scanner (iPhone and iPad), the file
    /// importer, and on the Mac, Import from iPhone (Continuity Camera).
    func receiptCapture(window: WindowState, app: AppModel) -> some View {
        modifier(ReceiptCaptureModifier(window: window, app: app))
    }

    /// Accepts dropped image and PDF files, one receipt per file.
    func receiptDropDestination(window: WindowState, app: AppModel) -> some View {
        modifier(ReceiptDropModifier(window: window, app: app))
    }
}

private struct ReceiptCaptureModifier: ViewModifier {
    @Bindable var window: WindowState
    let app: AppModel

    func body(content: Content) -> some View {
        content
            #if os(iOS)
            .fullScreenCover(isPresented: $window.isScannerPresented) {
                DocumentScannerView { pages in
                    guard !pages.isEmpty else { return }
                    Task { await window.ingest(pages: pages, in: app) }
                }
                .ignoresSafeArea()
            }
            #endif
            .fileImporter(
                isPresented: $window.isImporterPresented,
                allowedContentTypes: importableContentTypes,
                allowsMultipleSelection: true
            ) { result in
                switch result {
                case .success(let urls):
                    Task { await window.ingest(fileURLs: urls, in: app) }
                case .failure:
                    app.lastError = String(localized: "The files couldn't be opened.")
                }
            }
            #if os(macOS)
            .importsItemProviders(importableContentTypes) { providers in
                guard !providers.isEmpty else { return false }
                Task { await window.ingest(itemProviders: providers, in: app) }
                return true
            }
            #endif
    }
}

private struct ReceiptDropModifier: ViewModifier {
    let window: WindowState
    let app: AppModel

    func body(content: Content) -> some View {
        content.dropDestination(for: URL.self) { urls, _ in
            let files = urls.filter { importableType(of: $0) != nil }
            guard !files.isEmpty else { return false }
            Task { await window.ingest(fileURLs: files, in: app) }
            return true
        }
    }
}
