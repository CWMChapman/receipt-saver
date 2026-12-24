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
