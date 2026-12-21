#if os(iOS)
import CoreGraphics
import SwiftUI
import UIKit
import VisionKit

/// The VisionKit document camera. Reports the scanned pages when the user taps Save;
/// cancelling just dismisses, and a failure dismisses and sets `AppModel.lastError`.
struct DocumentScannerView: UIViewControllerRepresentable {
    /// False where there is no document camera (e.g. the Simulator).
    static var isSupported: Bool { VNDocumentCameraViewController.isSupported }

    /// Called with the scanned pages, in order, after the scanner is dismissed. Never called
    /// with no pages: if none could be read, `AppModel.lastError` is set instead.
    let onFinish: ([CGImage]) -> Void

    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let controller = VNDocumentCameraViewController()
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: VNDocumentCameraViewController, context: Context) {
        context.coordinator.parent = self
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        var parent: DocumentScannerView

        init(parent: DocumentScannerView) {
            self.parent = parent
        }

        func documentCameraViewController(
            _ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan
        ) {
            let pages = (0..<scan.pageCount).compactMap { Self.cgImage(from: scan.imageOfPage(at: $0)) }
            parent.dismiss()
            guard !pages.isEmpty else {
                AppModel.shared.lastError = String(localized: "The scan couldn't be saved.")
                return
            }
            parent.onFinish(pages)
        }

        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) {
            parent.dismiss()
        }

        func documentCameraViewController(
            _ controller: VNDocumentCameraViewController, didFailWithError error: any Error
        ) {
            AppModel.shared.lastError = String(localized: "The scanner stopped because of an error. Please try again.")
            parent.dismiss()
        }

        /// The page's pixels, upright. `cgImage` ignores `imageOrientation`, so a page
        /// that isn't already upright is redrawn.
        private static func cgImage(from image: UIImage) -> CGImage? {
            if image.imageOrientation == .up, let cgImage = image.cgImage {
                return cgImage
            }
            let format = UIGraphicsImageRendererFormat()
            format.scale = image.scale
            return UIGraphicsImageRenderer(size: image.size, format: format)
                .image { _ in image.draw(at: .zero) }
                .cgImage
        }
    }
}
#endif
