import CoreGraphics
import Foundation
import ImageIO
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers
import ReceiptGlance
import ReceiptProcessing

// MARK: - Page loading (off the main actor)

enum ImportError: Error {
    /// Neither a PDF nor an image.
    case unsupportedType
    /// The file couldn't be read or decoded, or has no pages.
    case unreadable
}

/// The content types the importer, drops and Continuity Camera accept.
nonisolated let importableContentTypes: [UTType] = [.image, .pdf]

/// Limits on what one imported file can produce.
nonisolated enum ImportLimits {
    /// Pages beyond this are skipped (the user is told).
    static let maxPages = 50
    /// PDF pages render at this multiple of their size, unless `PageScale` allows less.
    static let pdfScale: CGFloat = 2
}

/// Pages loaded from one file, plus how many were skipped because of `ImportLimits.maxPages`.
nonisolated struct ImportedPages: Sendable {
    var pages: [CGImage]
    var skippedPages = 0
}

/// The pages of an imported file: each PDF page rendered at 2× its crop box on white,
/// or the first frame of an image, upright. Handles security-scoped URLs (from the file
/// importer and drops). Can be slow for long PDFs, so call it off the main actor.
nonisolated func pages(fromImportedURL url: URL) throws -> [CGImage] {
    try loadPages(fromImportedURL: url).pages
}

/// The pages of PDF or image data, e.g. from Continuity Camera.
nonisolated func pages(fromData data: Data, contentType: UTType) throws -> [CGImage] {
    try loadPages(fromData: data, contentType: contentType).pages
}

nonisolated func loadPages(fromImportedURL url: URL) throws -> ImportedPages {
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

nonisolated func loadPages(fromData data: Data, contentType: UTType) throws -> ImportedPages {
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

private nonisolated func pages(from document: CGPDFDocument) throws -> ImportedPages {
    let count = document.numberOfPages
    guard count > 0 else { throw ImportError.unreadable }
    let kept = min(count, ImportLimits.maxPages)
    var images: [CGImage] = []
    for number in 1...kept {
        guard let page = document.page(at: number) else { throw ImportError.unreadable }
        images.append(try render(page, pageCount: kept))
    }
    return ImportedPages(pages: images, skippedPages: count - kept)
}

/// Renders one PDF page's crop box (what viewers show; it defaults to the media box),
/// honouring the page's rotation, on white, at 2× or smaller (`PageScale`).
private nonisolated func render(_ page: CGPDFPage, pageCount: Int) throws -> CGImage {
    let box = page.getBoxRect(.cropBox).standardized
    let quarterTurns = ((page.rotationAngle / 90) % 4 + 4) % 4
    let size = quarterTurns % 2 == 0 ? box.size : CGSize(width: box.height, height: box.width)
    guard size.width > 0, size.height > 0 else { throw ImportError.unreadable }
    let scale = PageScale.scale(for: size, preferred: ImportLimits.pdfScale, pageCount: pageCount)
    let width = max(1, Int((size.width * scale).rounded()))
    let height = max(1, Int((size.height * scale).rounded()))
    guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
          let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: colorSpace, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    else { throw ImportError.unreadable }

    context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    context.interpolationQuality = .high
    context.scaleBy(x: scale, y: scale)
    // The target rect is the rotated box's own size, so this transform only rotates and
    // moves the crop box into place; it never scales.
    context.concatenate(page.getDrawingTransform(
        .cropBox, rect: CGRect(origin: .zero, size: size), rotate: 0, preserveAspectRatio: true))
    context.clip(to: box)
    context.drawPDFPage(page)

    guard let image = context.makeImage() else { throw ImportError.unreadable }
    return image
}

/// The first frame of an image, with its EXIF orientation applied, at full size or
/// scaled down if it is very large (`PageScale`).
private nonisolated func pages(from source: CGImageSource) throws -> ImportedPages {
    guard CGImageSourceGetCount(source) > 0,
          let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
          let pixelWidth = properties[kCGImagePropertyPixelWidth] as? Int,
          let pixelHeight = properties[kCGImagePropertyPixelHeight] as? Int,
          pixelWidth > 0, pixelHeight > 0
    else { throw ImportError.unreadable }
    let scale = PageScale.scale(
        for: CGSize(width: pixelWidth, height: pixelHeight), preferred: 1, pageCount: 1)
    let options: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceThumbnailMaxPixelSize: max(1, Int(CGFloat(max(pixelWidth, pixelHeight)) * scale)),
        kCGImageSourceShouldCacheImmediately: true,
    ]
    guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
        throw ImportError.unreadable
    }
    return ImportedPages(pages: [image])
}

// MARK: - Ingesting into a window

extension WindowState {
    /// Imports each file as one receipt and selects the last one in this window.
    /// Files that can't be read are skipped and counted in `lastError`.
    func ingest(fileURLs urls: [URL], in app: AppModel) async {
        var failures = 0
        var truncated = false
        for url in urls {
            let loaded = await Task.detached(priority: .userInitiated) {
                try? loadPages(fromImportedURL: url)
            }.value
            guard let loaded, !loaded.pages.isEmpty else {
                failures += 1
                continue
            }
            truncated = truncated || loaded.skippedPages > 0
            await ingest(pages: loaded.pages, in: app)
        }
        Self.report(failures: failures, truncated: truncated, in: app)
    }

    /// Imports each item (e.g. a Continuity Camera scan or photo) as one receipt and
    /// selects the last one in this window.
    func ingest(itemProviders providers: [NSItemProvider], in app: AppModel) async {
        var failures = 0
        var truncated = false
        for provider in providers {
            guard let type = Self.importableType(of: provider) else {
                failures += 1
                continue
            }
            let loaded: ImportedPages?
            do {
                let data = try await Self.loadData(of: provider, as: type)
                loaded = await Task.detached(priority: .userInitiated) {
                    try? loadPages(fromData: data, contentType: type)
                }.value
            } catch {
                loaded = nil
            }
            guard let loaded, !loaded.pages.isEmpty else {
                failures += 1
                continue
            }
            truncated = truncated || loaded.skippedPages > 0
            await ingest(pages: loaded.pages, in: app)
        }
        Self.report(failures: failures, truncated: truncated, in: app)
    }

    /// Imports each photo as one receipt, cropped to the receipt where its edges are clear,
    /// and selects the last one in this window unless something else was opened meanwhile. Photos that can't be loaded are skipped and
    /// counted in `lastError`.
    func ingest(photos items: [PhotosPickerItem], in app: AppModel) async {
        photoImports += 1
        defer { photoImports -= 1 }
        let previousSelection = selection
        var failures = 0
        var last: UUID?
        for item in items {
            // Unlike a file's, a photo's type is known to be an image.
            guard let data = try? await item.loadTransferable(type: Data.self) else {
                failures += 1
                continue
            }
            let page = await Task.detached(priority: .userInitiated) { () -> CGImage? in
                guard let photo = try? pages(fromData: data, contentType: .image).first else { return nil }
                return await ReceiptCropper().crop(photo)
            }.value
            guard let page else {
                failures += 1
                continue
            }
            if let id = await app.ingest(pages: [page]) { last = id } else { failures += 1 }
        }
        // Only now: on iPhone this leaves the list, where the progress is shown. Not if another
        // receipt was opened meanwhile, or a sheet: it would close, and lose what was typed in it.
        if let last, selection == previousSelection, openSheets == openPhotosPickers, !hasUnsavedEdits {
            selection = last
        }
        if failures > 0 {
            app.lastError = String(inflecting: AttributedString(localized: "^[\(failures) photo](inflect: true) couldn't be imported."))
        }
    }

    /// One message for unreadable files and for files cut at `ImportLimits.maxPages`.
    private static func report(failures: Int, truncated: Bool, in app: AppModel) {
        var messages: [String] = []
        if failures > 0 {
            messages.append(String(inflecting: AttributedString(localized: "^[\(failures) file](inflect: true) couldn't be imported.")))
        }
        if truncated {
            messages.append(String(localized: "Only the first \(ImportLimits.maxPages) pages were imported."))
        }
        guard !messages.isEmpty else { return }
        app.lastError = messages.joined(separator: " ")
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

// MARK: - Shared from other apps

extension AppModel {
    /// Imports what the share extension left, one receipt per file, photos cropped to the
    /// receipt. The receipts just appear in the list. A file that can't be read, or that was
    /// being read when the app last ended, is set aside and offered in Settings. If saving
    /// failed, it stays for the next time.
    func importSharedFiles() async {
        guard let inbox = GlanceStorage.inbox, !isImportingSharedFiles else { return }
        isImportingSharedFiles = true
        defer { isImportingSharedFiles = false }
        inbox.removeAbandonedCopies()
        var setAside = inbox.setAsideInterrupted()
        var truncated = false
        var tried: Set<String> = []
        // Looks again after each file, for what was shared meanwhile.
        while let next = inbox.files().first(where: { !tried.contains($0.lastPathComponent) }) {
            tried.insert(next.lastPathComponent)
            guard let file = try? inbox.begin(next) else { continue }
            let loaded = await Task.detached(priority: .userInitiated) { () -> ImportedPages? in
                guard var loaded = try? loadPages(fromImportedURL: file) else { return nil }
                if importableType(of: file)?.conforms(to: .image) == true, let photo = loaded.pages.first {
                    loaded.pages = [await ReceiptCropper().crop(photo)]
                }
                return loaded
            }.value
            if let loaded, !loaded.pages.isEmpty {
                if await ingest(pages: loaded.pages) != nil {
                    truncated = truncated || loaded.skippedPages > 0
                    try? inbox.remove(file)
                } else {
                    try? inbox.putBack(file)
                }
            } else {
                setAside += 1
                try? inbox.setAside(file)
            }
        }
        var messages: [String] = []
        if setAside > 0 {
            messages.append(String(inflecting: AttributedString(
                localized: "^[\(setAside) shared file](inflect: true) couldn't be added. You can find what was kept in Settings.")))
        }
        if truncated {
            messages.append(String(localized: "Only the first \(ImportLimits.maxPages) pages were imported."))
        }
        if !messages.isEmpty { lastError = messages.joined(separator: " ") }
    }
}

// MARK: - View modifiers

extension View {
    /// Attaches this window's capture UI: the document scanner (iPhone and iPad), the file
    /// importer, the photo picker, and on the Mac, Import from iPhone (Continuity Camera).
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
    @State private var chosenPhotos: [PhotosPickerItem] = []

    func body(content: Content) -> some View {
        content
            .photosPicker(isPresented: $window.isPhotosPickerPresented, selection: $chosenPhotos, matching: .images)
            .onChange(of: chosenPhotos) { _, photos in
                guard !photos.isEmpty else { return }
                // So that choosing the same photos again counts as a change.
                chosenPhotos = []
                Task { await window.ingest(photos: photos, in: app) }
            }
            // The picker isn't our view, so it can't be marked `closesForRequests()`, and nothing
            // tells when it has finished closing. Until then the scanner or importer wouldn't open.
            .onChange(of: window.isPhotosPickerPresented) { _, isPresented in
                if isPresented {
                    window.openPhotosPickers += 1
                    window.openSheets += 1
                } else {
                    Task {
                        try? await Task.sleep(for: .seconds(1))
                        window.openPhotosPickers -= 1
                        window.openSheets -= 1
                    }
                }
            }
            .onChange(of: window.sheetsShouldClose) { _, shouldClose in
                if shouldClose { window.isPhotosPickerPresented = false }
            }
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
                case .failure(let error):
                    // Cancelling the picker isn't an error.
                    if let error = error as? CocoaError, error.code == .userCancelled { return }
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
