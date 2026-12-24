import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import ReceiptCore
import Vision

/// Finds barcodes on receipt pages, picks the one to show the cashier, and redraws it.
public enum Barcodes {
    /// The symbology strings stored in `DetectedBarcode.symbology`.
    public enum Symbology {
        public static let aztec = "aztec"
        public static let codabar = "codabar"
        public static let code39 = "code39"
        public static let code93 = "code93"
        public static let code128 = "code128"
        public static let dataMatrix = "datamatrix"
        public static let ean8 = "ean8"
        public static let ean13 = "ean13"
        public static let gs1DataBar = "gs1databar"
        public static let gs1DataBarExpanded = "gs1databarexpanded"
        public static let gs1DataBarLimited = "gs1databarlimited"
        public static let i2of5 = "i2of5"
        public static let itf14 = "itf14"
        public static let microPDF417 = "micropdf417"
        public static let microQR = "microqr"
        public static let msiPlessey = "msiplessey"
        public static let pdf417 = "pdf417"
        public static let qr = "qr"
        public static let upce = "upce"
        public static let unknown = "unknown"

        /// Linear codes a cashier scans to look a receipt up; preferred over 2D codes.
        static let linear: Set<String> = [code128, itf14, i2of5, code39]
    }

    /// Detects barcodes on every page. Observations without a payload string are skipped.
    /// Bounding boxes are Vision's normalized rects (0-1, origin at the bottom left).
    public static func detect(in pages: [CGImage]) async throws -> [DetectedBarcode] {
        var found: [DetectedBarcode] = []
        for (pageIndex, page) in pages.enumerated() {
            found += try await detect(in: page, pageIndex: pageIndex)
        }
        return found
    }

    /// Detects the barcodes on one page; `pageIndex` is recorded on each.
    public static func detect(in page: CGImage, pageIndex: Int) async throws -> [DetectedBarcode] {
        var found = try await detectWhole(page, pageIndex: pageIndex)
        let height = Double(page.height)
        for section in PageSection.sections(width: page.width, height: page.height) {
            guard let image = page.cropping(to: section.rect) else { continue }
            for var code in try await detectWhole(image, pageIndex: pageIndex)
            where !found.contains(where: { $0.payload == code.payload && $0.symbology == code.symbology }) {
                let box = code.boundingBox
                let bottom = height - section.rect.maxY
                code.boundingBox = CGRect(
                    x: box.minX, y: (bottom + box.minY * section.rect.height) / height,
                    width: box.width, height: box.height * section.rect.height / height)
                found.append(code)
            }
        }
        return found
    }

    private static func detectWhole(_ page: CGImage, pageIndex: Int) async throws -> [DetectedBarcode] {
        try await DetectBarcodesRequest().perform(on: page).compactMap { observation in
            guard let payload = observation.payloadString, !payload.isEmpty else { return nil }
            return DetectedBarcode(
                symbology: name(for: observation.symbology),
                payload: payload,
                pageIndex: pageIndex,
                boundingBox: observation.boundingBox.cgRect)
        }
    }

    /// The code to show by default: linear codes beat 2D codes, then longer all-numeric
    /// payloads win, then the earliest. Nil for no codes.
    public static func preferredIndex(_ codes: [DetectedBarcode]) -> Int? {
        func rank(_ code: DetectedBarcode) -> (Int, Int) {
            let numeric = !code.payload.isEmpty && code.payload.allSatisfy(\.isASCIIDigit)
            return (Symbology.linear.contains(code.symbology) ? 1 : 0, numeric ? code.payload.count : 0)
        }
        var best: Int?
        for index in codes.indices {
            guard let current = best else { best = index; continue }
            if rank(codes[index]) > rank(codes[current]) { best = index }
        }
        return best
    }

    /// Redraws a code with Core Image, `scale` pixels per module, without smoothing.
    /// Supports Code 128, QR, PDF417 and Aztec; nil for anything else (the UI then
    /// crops the code from the page image instead).
    public static func render(_ code: DetectedBarcode, scale: CGFloat) -> CGImage? {
        guard scale > 0 else { return nil }
        let message = Data(code.payload.utf8)
        let output: CIImage?
        switch code.symbology {
        case Symbology.code128:
            // Code 128 carries ASCII only.
            guard let ascii = code.payload.data(using: .ascii) else { return nil }
            let filter = CIFilter.code128BarcodeGenerator()
            filter.message = ascii
            output = filter.outputImage
        case Symbology.qr:
            let filter = CIFilter.qrCodeGenerator()
            filter.message = message
            filter.correctionLevel = "M"
            output = filter.outputImage
        case Symbology.pdf417:
            let filter = CIFilter.pdf417BarcodeGenerator()
            filter.message = message
            output = filter.outputImage
        case Symbology.aztec:
            let filter = CIFilter.aztecCodeGenerator()
            filter.message = message
            output = filter.outputImage
        default:
            return nil
        }
        guard let image = output?
            .samplingNearest()
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        else { return nil }
        let extent = image.extent.integral
        guard !extent.isEmpty, !extent.isInfinite else { return nil }
        return CIContext().createCGImage(image, from: extent)
    }

    // MARK: - Private

    static func name(for symbology: BarcodeSymbology) -> String {
        switch symbology {
        case .aztec: Symbology.aztec
        case .codabar: Symbology.codabar
        case .code39, .code39Checksum, .code39FullASCII, .code39FullASCIIChecksum: Symbology.code39
        case .code93, .code93i: Symbology.code93
        case .code128: Symbology.code128
        case .dataMatrix: Symbology.dataMatrix
        case .ean8: Symbology.ean8
        case .ean13: Symbology.ean13
        case .gs1DataBar: Symbology.gs1DataBar
        case .gs1DataBarExpanded: Symbology.gs1DataBarExpanded
        case .gs1DataBarLimited: Symbology.gs1DataBarLimited
        case .i2of5, .i2of5Checksum: Symbology.i2of5
        case .itf14: Symbology.itf14
        case .microPDF417: Symbology.microPDF417
        case .microQR: Symbology.microQR
        case .msiPlessey: Symbology.msiPlessey
        case .pdf417: Symbology.pdf417
        case .qr: Symbology.qr
        case .upce: Symbology.upce
        @unknown default: Symbology.unknown
        }
    }
}

private extension Character {
    var isASCIIDigit: Bool { ("0"..."9").contains(self) }
}
