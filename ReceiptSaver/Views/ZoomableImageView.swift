#if os(iOS)
import SwiftUI
import UIKit

/// An image fitted to its space, zoomed and panned by the system's scroll view: as smooth as
/// Photos, with momentum and edges that hold. Double-tap zooms in where tapped, and out again.
/// Zoomed out it leaves drags to whatever surrounds it (the pager, the page's scroll view).
struct ZoomableImageView: UIViewRepresentable {
    let image: CGImage
    let label: String
    /// A single tap; nil means single taps do nothing.
    let onTap: (() -> Void)?
    /// Pulling the zoomed-out image down; nil means that does nothing.
    var onPull: ((PagePull) -> Void)?

    func makeUIView(context: Context) -> ZoomingImageScrollView { ZoomingImageScrollView() }

    func updateUIView(_ view: ZoomingImageScrollView, context: Context) {
        view.show(image)
        view.onTap = onTap
        view.onPull = onPull
        view.accessibilityLabel = label
        view.accessibilityHint = onTap == nil ? nil : String(localized: "Opens the receipt full screen")
        view.accessibilityTraits = onTap == nil ? [.image, .supportsZoom] : [.image, .supportsZoom, .button]
    }
}

final class ZoomingImageScrollView: UIScrollView, UIScrollViewDelegate {
    var onTap: (() -> Void)?
    var onPull: ((PagePull) -> Void)?

    private let pull = UIPanGestureRecognizer()
    private let imageView = UIImageView()
    private var shownImage: CGImage?
    private var fittedSize: CGSize?

    private static let doubleTapZoom: CGFloat = 3

    init() {
        super.init(frame: .zero)
        delegate = self
        // The page around it should answer a tap on the status bar.
        scrollsToTop = false
        maximumZoomScale = 8
        showsVerticalScrollIndicator = false
        showsHorizontalScrollIndicator = false
        contentInsetAdjustmentBehavior = .never
        backgroundColor = .clear
        panGestureRecognizer.isEnabled = false
        isAccessibilityElement = true
        addSubview(imageView)

        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(doubleTapped))
        doubleTap.numberOfTapsRequired = 2
        addGestureRecognizer(doubleTap)
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
        tap.require(toFail: doubleTap)
        addGestureRecognizer(tap)
        pull.addTarget(self, action: #selector(pulled))
        pull.maximumNumberOfTouches = 1
        addGestureRecognizer(pull)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func show(_ image: CGImage) {
        guard shownImage !== image else { return }
        shownImage = image
        imageView.image = UIImage(cgImage: image)
        fittedSize = nil
        setNeedsLayout()
    }

    // Also runs on every step of a scroll, so it only refits when the size changed.
    override func layoutSubviews() {
        super.layoutSubviews()
        guard let shownImage, fittedSize != bounds.size, bounds.width > 0, bounds.height > 0 else { return }
        fittedSize = bounds.size
        zoomScale = 1
        let scale = min(bounds.width / CGFloat(shownImage.width), bounds.height / CGFloat(shownImage.height))
        let size = CGSize(width: CGFloat(shownImage.width) * scale, height: CGFloat(shownImage.height) * scale)
        imageView.frame = CGRect(origin: .zero, size: size)
        contentSize = size
        center()
        contentOffset = CGPoint(x: -contentInset.left, y: -contentInset.top)
    }

    /// Keeps the image in the middle along any side where it is smaller than the view.
    private func center() {
        let x = max(0, (bounds.width - contentSize.width) / 2)
        let y = max(0, (bounds.height - contentSize.height) / 2)
        contentInset = UIEdgeInsets(top: y, left: x, bottom: y, right: x)
    }

    // MARK: - UIScrollViewDelegate

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        center()
        panGestureRecognizer.isEnabled = zoomScale > 1
    }

    // MARK: - Pulling down

    /// Only downward, and only zoomed out: sideways turns the page, and zoomed in a drag pans.
    override func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
        guard gesture === pull else { return super.gestureRecognizerShouldBegin(gesture) }
        let velocity = pull.velocity(in: nil)
        return onPull != nil && zoomScale <= 1 && !isZooming && velocity.y > abs(velocity.x)
    }

    /// Measured in the window, since the view itself follows the finger.
    @objc private func pulled(_ gesture: UIPanGestureRecognizer) {
        let translation = gesture.translation(in: nil)
        switch gesture.state {
        case .began, .changed: onPull?(.moved(CGSize(width: translation.x, height: translation.y)))
        case .ended: onPull?(.ended(velocity: gesture.velocity(in: nil).y))
        case .cancelled, .failed: onPull?(.ended(velocity: 0))
        default: break
        }
    }

    // MARK: - Taps

    @objc private func tapped() { onTap?() }

    @objc private func doubleTapped(_ gesture: UITapGestureRecognizer) {
        zoomScale > 1 ? setZoomScale(1, animated: true) : zoom(to: gesture.location(in: imageView), by: Self.doubleTapZoom)
    }

    /// `point` is in the image view's own coordinates, which zooming doesn't change.
    private func zoom(to point: CGPoint, by scale: CGFloat) {
        let size = CGSize(width: bounds.width / scale, height: bounds.height / scale)
        zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2,
                        width: size.width, height: size.height), animated: true)
    }

    // MARK: - Accessibility

    override func accessibilityActivate() -> Bool {
        guard let onTap else { return false }
        onTap()
        return true
    }

    override func accessibilityZoomIn(at point: CGPoint) -> Bool {
        setZoomScale(min(maximumZoomScale, zoomScale * 1.5), animated: true)
        return true
    }

    override func accessibilityZoomOut(at point: CGPoint) -> Bool {
        setZoomScale(max(1, zoomScale / 1.5), animated: true)
        return true
    }
}
#endif

#if os(macOS)
import AppKit
import SwiftUI

/// An image fitted to its space, zoomed and panned by the system's scroll view, with momentum
/// and edges that hold. Pinch or double-click zooms in where the pointer is; two fingers or a
/// drag pan. Zoomed out it leaves scrolling to whatever surrounds it (the pager, the page).
struct ZoomableImageView: NSViewRepresentable {
    let image: CGImage
    let label: String
    /// A single click; nil means single clicks do nothing.
    let onTap: (() -> Void)?

    func makeNSView(context: Context) -> ZoomingImageScrollView { ZoomingImageScrollView() }

    func updateNSView(_ view: ZoomingImageScrollView, context: Context) {
        view.show(image)
        view.onTap = onTap
        view.setAccessibilityLabel(label)
        view.setAccessibilityRole(onTap == nil ? .image : .button)
        view.setAccessibilityHelp(onTap == nil ? nil : String(localized: "Opens the receipt full screen"))
    }
}

final class ZoomingImageScrollView: NSScrollView {
    var onTap: (() -> Void)?

    private let imageView = NSView()
    private var shownImage: CGImage?
    private var pendingTap: Task<Void, Never>?
    private var didDrag = false

    private static let doubleClickZoom: CGFloat = 3

    private var isZoomedIn: Bool { magnification > 1.001 }

    init() {
        super.init(frame: .zero)
        contentView = CenteringClipView()
        drawsBackground = false
        automaticallyAdjustsContentInsets = false
        allowsMagnification = true
        minMagnification = 1
        maxMagnification = 8
        imageView.wantsLayer = true
        imageView.layer?.contentsGravity = .resize
        imageView.layer?.minificationFilter = .trilinear
        documentView = imageView
        setAccessibilityElement(true)
        setAccessibilityCustomActions([
            NSAccessibilityCustomAction(name: String(localized: "Zoom In")) { [weak self] in self?.zoom(by: 1.5) ?? false },
            NSAccessibilityCustomAction(name: String(localized: "Zoom Out")) { [weak self] in self?.zoom(by: 1 / 1.5) ?? false },
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func show(_ image: CGImage) {
        guard shownImage !== image else { return }
        shownImage = image
        imageView.layer?.contents = image
        magnification = 1
        needsLayout = true
    }

    override func layout() {
        super.layout()
        guard let shownImage, bounds.width > 0, bounds.height > 0 else { return }
        let scale = min(bounds.width / CGFloat(shownImage.width), bounds.height / CGFloat(shownImage.height))
        let size = CGSize(width: CGFloat(shownImage.width) * scale, height: CGFloat(shownImage.height) * scale)
        if imageView.frame.size != size { imageView.setFrameSize(size) }
    }

    // MARK: - Scrolling and zooming

    override func scrollWheel(with event: NSEvent) {
        if isZoomedIn { super.scrollWheel(with: event) } else { nextResponder?.scrollWheel(with: event) }
    }

    override func smartMagnify(with event: NSEvent) { toggleZoom(at: event) }

    /// Zoomed out: zooms in keeping the clicked point where it is. Zoomed in: zooms out.
    private func toggleZoom(at event: NSEvent) {
        let point = contentView.convert(event.locationInWindow, from: nil)
        animator().setMagnification(isZoomedIn ? 1 : Self.doubleClickZoom, centeredAt: point)
    }

    private func zoom(by factor: CGFloat) -> Bool {
        let middle = CGPoint(x: contentView.bounds.midX, y: contentView.bounds.midY)
        animator().setMagnification(min(maxMagnification, max(minMagnification, magnification * factor)), centeredAt: middle)
        return true
    }

    // MARK: - Mouse

    override func mouseDown(with event: NSEvent) {
        pendingTap?.cancel()
        didDrag = false
        if event.clickCount == 2 { toggleZoom(at: event) }
    }

    override func mouseDragged(with event: NSEvent) {
        didDrag = true
        guard isZoomedIn else { return }
        // The clip view's coordinates run upward, the event's deltas downward.
        var origin = contentView.bounds.origin
        origin.x -= event.deltaX / magnification
        origin.y += event.deltaY / magnification
        contentView.setBoundsOrigin(contentView.constrainBoundsRect(CGRect(origin: origin, size: contentView.bounds.size)).origin)
        reflectScrolledClipView(contentView)
    }

    override func mouseUp(with event: NSEvent) {
        guard let onTap, event.clickCount == 1, !didDrag else { return }
        // Waits to rule out a double click.
        pendingTap = Task {
            try? await Task.sleep(for: .seconds(NSEvent.doubleClickInterval))
            if !Task.isCancelled { onTap() }
        }
    }

    // MARK: - Accessibility

    override func accessibilityPerformPress() -> Bool {
        guard let onTap else { return false }
        onTap()
        return true
    }
}

/// Keeps the image in the middle along any side where it is smaller than the view.
private final class CenteringClipView: NSClipView {
    override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
        var rect = super.constrainBoundsRect(proposedBounds)
        guard let size = documentView?.frame.size else { return rect }
        if rect.width > size.width { rect.origin.x = (size.width - rect.width) / 2 }
        if rect.height > size.height { rect.origin.y = (size.height - rect.height) / 2 }
        return rect
    }
}
#endif
