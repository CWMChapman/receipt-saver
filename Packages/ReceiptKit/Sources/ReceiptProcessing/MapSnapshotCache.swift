import CoreGraphics
import CoreLocation
import Foundation
import ImageIO
import MapKit
import UniformTypeIdentifiers
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// Renders and caches map snapshots of a receipt's printed address.
/// Snapshots are keyed by coordinate (5 decimals), size, scale and appearance.
public actor MapSnapshotCache {
    private let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    public enum SnapshotError: Error { case imageUnavailable, writeFailed }

    /// Stable, filesystem-safe cache file name. Fixed POSIX formatting so
    /// the result never varies with the user's locale.
    static func cacheFileName(
        for coordinate: CLLocationCoordinate2D,
        size: CGSize,
        scale: CGFloat,
        dark: Bool
    ) -> String {
        let lat = String(format: "%.5f", locale: Locale(identifier: "en_US_POSIX"), coordinate.latitude)
        let lon = String(format: "%.5f", locale: Locale(identifier: "en_US_POSIX"), coordinate.longitude)
        let w = Int(size.width.rounded())
        let h = Int(size.height.rounded())
        let s = String(format: "%g", locale: Locale(identifier: "en_US_POSIX"), Double(scale))
        return "map_\(lat)_\(lon)_\(w)x\(h)_\(s)x_\(dark ? "dark" : "light").png"
    }

    #if os(iOS)
    @MainActor
    private static func traits(dark: Bool, scale: CGFloat) -> UITraitCollection {
        UITraitCollection { traits in
            traits.userInterfaceStyle = dark ? .dark : .light
            traits.displayScale = scale
        }
    }
    #endif

    public func snapshot(
        for coordinate: CLLocationCoordinate2D,
        size: CGSize,
        scale: CGFloat,
        dark: Bool
    ) async throws -> CGImage {
        let url = directory.appendingPathComponent(
            Self.cacheFileName(for: coordinate, size: size, scale: scale, dark: dark))

        if let source = CGImageSourceCreateWithURL(url as CFURL, nil),
           let cached = CGImageSourceCreateImageAtIndex(source, 0, nil) {
            return cached
        }

        let options = MKMapSnapshotter.Options()
        options.region = MKCoordinateRegion(
            center: coordinate, latitudinalMeters: 400, longitudinalMeters: 400)
        options.size = size
        #if os(iOS)
        options.traitCollection = await Self.traits(dark: dark, scale: scale)
        #elseif os(macOS)
        options.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        #endif

        let snapshot = try await MKMapSnapshotter(options: options).start()
        #if os(iOS)
        guard let image = snapshot.image.cgImage else { throw SnapshotError.imageUnavailable }
        #elseif os(macOS)
        guard let image = snapshot.image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        else { throw SnapshotError.imageUnavailable }
        #endif

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(
            data, UTType.png.identifier as CFString, 1, nil) else { throw SnapshotError.writeFailed }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { throw SnapshotError.writeFailed }
        try (data as Data).write(to: url, options: .atomic)
        return image
    }
}
