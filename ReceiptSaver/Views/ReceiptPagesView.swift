import SwiftUI
import CoreGraphics

/// The receipt's page images, pageable and zoomable (pinch or trackpad magnify, double-tap
/// to reset, drag to pan while zoomed). A paged `TabView` on iPhone and iPad; on the Mac a
/// horizontally paging scroll view with previous/next buttons.
struct ReceiptPagesView: View {
    let pageURLs: [URL]

    @State private var current = 0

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
                ZoomablePage(url: pageURLs[index], number: index + 1, count: pageURLs.count)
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
                        ZoomablePage(url: pageURLs[index], number: index + 1, count: pageURLs.count)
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

/// One page, loaded off the main actor at a size good for zooming.
private struct ZoomablePage: View {
    let url: URL
    let number: Int
    let count: Int

    @State private var image: CGImage?
    @State private var didFail = false
    @State private var zoom: CGFloat = 1
    @State private var gestureZoom: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var dragOffset: CGSize = .zero

    private static let maxZoom: CGFloat = 5

    private var label: Text {
        count > 1 ? Text("Receipt page \(number) of \(count)") : Text("Receipt image")
    }

    private var effectiveZoom: CGFloat {
        min(Self.maxZoom, max(1, zoom * gestureZoom))
    }

    var body: some View {
        Group {
            if let image {
                Image(image, scale: 1, label: label)
                    .resizable()
                    .scaledToFit()
                    .scaleEffect(effectiveZoom)
                    .offset(x: offset.width + dragOffset.width, y: offset.height + dragOffset.height)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
                    .contentShape(.rect)
                    .gesture(magnify)
                    .gesture(pan, isEnabled: zoom > 1)
                    .onTapGesture(count: 2) { reset() }
                    .accessibilityZoomAction { action in
                        switch action.direction {
                        case .zoomIn: zoom = min(Self.maxZoom, zoom * 1.5)
                        case .zoomOut: zoom = max(1, zoom / 1.5)
                        @unknown default: break
                        }
                        if zoom == 1 { offset = .zero }
                    }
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
            image = await ReceiptImageLoading.load(url, maxPixelSize: 3000)
            didFail = image == nil
        }
    }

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

    private func reset() {
        withAnimation {
            zoom = 1
            offset = .zero
        }
    }
}
