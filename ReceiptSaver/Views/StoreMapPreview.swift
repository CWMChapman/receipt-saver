import SwiftUI
import CoreLocation
import MapKit
import OSLog
import ReceiptProcessing

/// A static map of the store, from the address printed on the receipt (never the phone's
/// location). Sized to the available width at a fixed aspect ratio, matched to the color
/// scheme, and cached. Tapping it opens Apple Maps.
struct StoreMapPreview: View {
    let latitude: Double
    let longitude: Double
    let merchantName: String?

    @Environment(AppModel.self) private var app
    @Environment(\.displayScale) private var displayScale
    @Environment(\.colorScheme) private var colorScheme
    @State private var width: CGFloat = 0
    @State private var snapshot: CGImage?
    @State private var didFail = false

    private static let aspectRatio: CGFloat = 16 / 9
    private static let logger = Logger(subsystem: "ReceiptSaver", category: "Map")

    private struct SnapshotKey: Equatable {
        let latitude: Double
        let longitude: Double
        let width: Int
        let scale: CGFloat
        let dark: Bool
    }

    private var name: String? {
        guard let merchantName, !merchantName.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return merchantName
    }

    var body: some View {
        Button(action: openInMaps) {
            Color.clear
                .aspectRatio(Self.aspectRatio, contentMode: .fit)
                .overlay { content }
                .clipShape(.rect(cornerRadius: 12))
                .contentShape(.rect(cornerRadius: 12))
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name.map { Text("Map showing \($0)") } ?? Text("Map showing the store"))
        .accessibilityHint("Opens in Maps")
        .accessibilityAddTraits(.isImage)
        .task(id: key) { await loadSnapshot() }
    }

    private var key: SnapshotKey {
        SnapshotKey(latitude: latitude, longitude: longitude, width: Int(width.rounded()),
                    scale: displayScale, dark: colorScheme == .dark)
    }

    @ViewBuilder
    private var content: some View {
        if let snapshot {
            Image(decorative: snapshot, scale: displayScale)
                .resizable()
                .scaledToFill()
                .overlay {
                    // The snapshot is centered on the store.
                    Image(systemName: "mappin.circle.fill")
                        .font(.title)
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .red)
                        .shadow(radius: 2)
                }
                .accessibilityHidden(true)
        } else {
            ZStack {
                Rectangle().fill(.quaternary)
                if didFail {
                    Image(systemName: "map")
                        .font(.largeTitle)
                        .foregroundStyle(.secondary)
                } else {
                    ProgressView()
                }
            }
            .accessibilityHidden(true)
        }
    }

    private func loadSnapshot() async {
        let key = key
        guard key.width > 0 else { return }
        // Let a window resize settle before rendering a new size.
        do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
        let size = CGSize(width: CGFloat(key.width), height: (CGFloat(key.width) / Self.aspectRatio).rounded())
        let coordinate = CLLocationCoordinate2D(latitude: key.latitude, longitude: key.longitude)
        do {
            let image = try await app.mapSnapshots.snapshot(
                for: coordinate, size: size, scale: key.scale, dark: key.dark)
            guard !Task.isCancelled else { return }
            snapshot = image
            didFail = false
        } catch {
            guard !Task.isCancelled else { return }
            Self.logger.error("Map snapshot failed: \(error, privacy: .private)")
            if snapshot == nil { didFail = true }
        }
    }

    private func openInMaps() {
        let location = CLLocation(latitude: latitude, longitude: longitude)
        let item = MKMapItem(location: location, address: nil)
        item.name = name
        item.openInMaps()
    }
}
