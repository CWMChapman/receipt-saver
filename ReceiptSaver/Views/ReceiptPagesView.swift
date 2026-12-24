import SwiftUI
import CoreGraphics

/// A page being pulled down to close the full-screen view.
enum PagePull {
    /// How far from where the finger went down.
    case moved(CGSize)
    /// Points per second, downward.
    case ended(velocity: CGFloat)
}

/// The receipt's page images, pageable and zoomable (pinch or trackpad magnify, double-tap
/// to zoom in where tapped and again to zoom out, drag to pan while zoomed). A paged
/// `TabView` on iPhone and iPad, where the system zooms and pans (`ZoomableImageView`); on the Mac a horizontally paging scroll view with
/// previous/next buttons.
/// Embedded, a single tap calls `onOpenPage` with the page shown. Full screen, pages load
/// at full resolution so small print stays sharp when zoomed.
struct ReceiptPagesView: View {
    let pageURLs: [URL]
    var isFullScreen = false
    var onOpenPage: ((Int) -> Void)?
    /// iPhone and iPad only.
    var onPull: ((PagePull) -> Void)?

    @State private var current: Int

    init(pageURLs: [URL], startPage: Int = 0, isFullScreen: Bool = false,
         onOpenPage: ((Int) -> Void)? = nil, onPull: ((PagePull) -> Void)? = nil) {
        self.pageURLs = pageURLs
        self.isFullScreen = isFullScreen
        self.onOpenPage = onOpenPage
        self.onPull = onPull
        _current = State(initialValue: pageURLs.indices.contains(startPage) ? startPage : 0)
    }

    var body: some View {
        if pageURLs.isEmpty {
            ContentUnavailableView("No Pages", systemImage: "doc.text",
                                   description: Text("This receipt has no images."))
        } else {
            pager
        }
    }

    @ViewBuilder
    private var pager: some View {
        #if os(iOS)
        TabView(selection: $current) {
            ForEach(pageURLs.indices, id: \.self) { index in
                page(index)
                    .tag(index)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: pageURLs.count > 1 ? .always : .never))
        .indexViewStyle(.page(backgroundDisplayMode: .always))
        #else
        VStack(spacing: 8) {
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(pageURLs.indices, id: \.self) { index in
                        page(index)
                            .containerRelativeFrame(.horizontal)
                            .id(index)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollIndicators(.never)
            .scrollPosition(id: Binding(get: { current }, set: { current = $0 ?? 0 }))
            if pageURLs.count > 1 {
                HStack(spacing: 16) {
                    Button {
                        withAnimation { current = max(0, current - 1) }
                    } label: {
                        Label("Previous Page", systemImage: "chevron.left").labelStyle(.iconOnly)
                    }
                    .disabled(current <= 0)
                    Text("Page \(current + 1) of \(pageURLs.count)")
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                    Button {
                        withAnimation { current = min(pageURLs.count - 1, current + 1) }
                    } label: {
                        Label("Next Page", systemImage: "chevron.right").labelStyle(.iconOnly)
                    }
                    .disabled(current >= pageURLs.count - 1)
                }
                .buttonStyle(.borderless)
            }
        }
        #endif
    }
}

extension ReceiptPagesView {
    fileprivate func page(_ index: Int) -> ZoomablePage {
        ZoomablePage(
            url: pageURLs[index], number: index + 1, count: pageURLs.count,
            maxPixelSize: isFullScreen ? nil : 3000,
            onTap: onOpenPage.map { open in { open(index) } },
            onPull: onPull)
    }
}

/// One page, loaded off the main actor: downsampled to `maxPixelSize`, or full size when nil.
private struct ZoomablePage: View {
    let url: URL
    let number: Int
    let count: Int
    let maxPixelSize: Int?
    /// A single tap; nil means single taps do nothing.
    let onTap: (() -> Void)?
    let onPull: ((PagePull) -> Void)?

    @State private var image: CGImage?
    @State private var didFail = false
    #if os(macOS)
    @State private var zoom: CGFloat = 1
    @State private var gestureZoom: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var dragOffset: CGSize = .zero
    @State private var size: CGSize = .zero

    private static let maxZoom: CGFloat = 8
    private static let doubleTapZoom: CGFloat = 3
    #endif

    private var label: String {
        count > 1 ? String(localized: "Receipt page \(number) of \(count)") : String(localized: "Receipt image")
    }

    #if os(macOS)
    private var effectiveZoom: CGFloat {
        min(Self.maxZoom, max(1, zoom * gestureZoom))
    }
    #endif

    var body: some View {
        Group {
            if let image {
                #if os(iOS)
                ZoomableImageView(image: image, label: label, onTap: onTap, onPull: onPull)
                #else
                Image(image, scale: 1, label: Text(label))
                    .resizable()
                    .scaledToFit()
                    .scaleEffect(effectiveZoom)
                    .offset(x: offset.width + dragOffset.width, y: offset.height + dragOffset.height)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
                    .contentShape(.rect)
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
                    .gesture(magnify)
                    .gesture(pan, isEnabled: zoom > 1)
                    // The double tap is declared first so a single tap waits to rule it out.
                    .onTapGesture(count: 2) { location in toggleZoom(at: location) }
                    .onTapGesture { onTap?() }
                    .accessibilityAddTraits(onTap == nil ? [] : .isButton)
                    .accessibilityHint(onTap == nil ? Text(verbatim: "") : Text("Opens the receipt full screen"))
                    .accessibilityZoomAction { action in
                        switch action.direction {
                        case .zoomIn: zoom = min(Self.maxZoom, zoom * 1.5)
                        case .zoomOut: zoom = max(1, zoom / 1.5)
                        @unknown default: break
                        }
                        if zoom == 1 { offset = .zero }
                    }
                #endif
            } else if didFail {
                ContentUnavailableView("Image Unavailable", systemImage: "photo",
                                       description: Text("This page's image couldn't be loaded."))
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityLabel("Loading page")
            }
        }
        .task(id: url) {
            image = await ReceiptImageLoading.load(url, maxPixelSize: maxPixelSize)
            didFail = image == nil
        }
    }

    #if os(macOS)
    private var magnify: some Gesture {
        MagnifyGesture()
            .onChanged { gestureZoom = $0.magnification }
            .onEnded { value in
                zoom = min(Self.maxZoom, max(1, zoom * value.magnification))
                gestureZoom = 1
                if zoom == 1 { offset = .zero }
            }
    }

    private var pan: some Gesture {
        DragGesture()
            .onChanged { dragOffset = $0.translation }
            .onEnded { value in
                offset.width += value.translation.width
                offset.height += value.translation.height
                dragOffset = .zero
            }
    }

    /// Zoomed out: zooms in keeping the tapped point under the finger. Zoomed in: zooms out.
    /// `scaleEffect` scales about the center, so a point `p` from the center lands at
    /// `p * zoom`; offsetting by `p * (1 - zoom)` puts it back where it was.
    private func toggleZoom(at location: CGPoint) {
        guard zoom == 1 else { return reset() }
        let fromCenter = CGSize(width: location.x - size.width / 2, height: location.y - size.height / 2)
        withAnimation {
            zoom = Self.doubleTapZoom
            offset = CGSize(width: fromCenter.width * (1 - zoom), height: fromCenter.height * (1 - zoom))
        }
    }

    private func reset() {
        withAnimation {
            zoom = 1
            offset = .zero
        }
    }
    #endif
}
