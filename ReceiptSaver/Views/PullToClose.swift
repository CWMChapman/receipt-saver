import SwiftUI

/// Pulling a full-screen view down to close it, as in Photos: the view follows the finger
/// while its background fades. Pulled far enough or flicked it closes; let go early, or on
/// the way back up, and it springs back.
@Observable
final class PullToClose {
    private(set) var pull: CGSize = .zero
    fileprivate var height: CGFloat = 1

    /// 0 at rest, 1 once pulled a third of the screen down.
    var progress: CGFloat { min(1, max(0, pull.height / (height / 3))) }

    func handle(_ change: PagePull, dismiss: DismissAction) {
        switch change {
        case .moved(let distance):
            // Back above the start it stays put.
            pull = CGSize(width: distance.width, height: max(0, distance.height))
        case .ended(let velocity):
            // Far enough or a flick, but not if it was on its way back up.
            guard velocity > -100, pull.height > height / 6 || velocity > 800 else {
                withAnimation(.spring(duration: 0.3)) { pull = .zero }
                return
            }
            withAnimation(.easeOut(duration: 0.2)) {
                pull.height = height * 1.2
            } completion: {
                // It is out of sight already.
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) { dismiss() }
            }
        }
    }
}

extension View {
    /// Moves this full-screen view with the pull, over a background that fades meanwhile.
    func follows(_ closing: PullToClose, over background: Color) -> some View {
        scaleEffect(1 - 0.15 * closing.progress)
            .offset(closing.pull)
            .background(background.opacity(1 - closing.progress).ignoresSafeArea())
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { closing.height = max(1, $0) }
            #if os(iOS)
            .presentationBackground(.clear)
            #endif
    }
}

#if os(iOS)
import UIKit

/// A one-finger drag that starts downward; sideways drags are left to a pager inside.
struct PullDownGesture: UIGestureRecognizerRepresentable {
    let onPull: (PagePull) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            guard let velocity = (gesture as? UIPanGestureRecognizer)?.velocity(in: nil) else { return true }
            return velocity.y > abs(velocity.x)
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        return pan
    }

    /// Measured in the window, since the view itself follows the finger.
    func handleUIGestureRecognizerAction(_ gesture: UIPanGestureRecognizer, context: Context) {
        let translation = gesture.translation(in: nil)
        switch gesture.state {
        case .began, .changed: onPull(.moved(CGSize(width: translation.x, height: translation.y)))
        case .ended: onPull(.ended(velocity: gesture.velocity(in: nil).y))
        case .cancelled, .failed: onPull(.ended(velocity: 0))
        default: break
        }
    }
}
#endif
