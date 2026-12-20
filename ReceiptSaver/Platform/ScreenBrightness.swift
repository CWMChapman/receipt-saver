import SwiftUI
#if os(iOS)
import UIKit
#endif

/// Raises the screen to full brightness while a barcode is shown, so a cashier's scanner
/// can read it, and puts it back afterwards.
@MainActor
protocol ScreenBrightnessControlling: AnyObject {
    func boostToMax()
    func restore()
}

#if os(iOS)
/// Drives the brightness of the screen showing the view's window scene (not `UIScreen.main`).
/// A boost requested before the scene is known is applied once it is attached.
@MainActor
final class SceneScreenBrightness: ScreenBrightnessControlling {
    private weak var scene: UIWindowScene?
    private var savedBrightness: CGFloat?
    private var wantsBoost = false

    func attach(_ scene: UIWindowScene?) {
        guard scene !== self.scene else { return }
        let boost = wantsBoost
        if self.scene != nil { restore() }
        self.scene = scene
        if boost { boostToMax() }
    }

    func boostToMax() {
        wantsBoost = true
        guard let screen = scene?.screen else { return }
        if savedBrightness == nil { savedBrightness = screen.brightness }
        screen.brightness = 1
    }

    func restore() {
        wantsBoost = false
        guard let saved = savedBrightness else { return }
        savedBrightness = nil
        scene?.screen.brightness = saved
    }
}

typealias PlatformScreenBrightness = SceneScreenBrightness

/// Reports the window scene of the window this view is in.
private struct WindowSceneReader: UIViewRepresentable {
    let onChange: (UIWindowScene?) -> Void

    func makeUIView(context: Context) -> ReaderView {
        let view = ReaderView()
        view.onChange = onChange
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: ReaderView, context: Context) {
        view.onChange = onChange
    }

    final class ReaderView: UIView {
        var onChange: ((UIWindowScene?) -> Void)?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            onChange?(window?.windowScene)
        }
    }
}
#else
/// The Mac has no app-controlled display brightness; the barcode is simply shown large.
@MainActor
final class NoScreenBrightness: ScreenBrightnessControlling {
    func boostToMax() {}
    func restore() {}
}

typealias PlatformScreenBrightness = NoScreenBrightness
#endif

/// Boosts brightness while the view is on screen and the app is active; restores it when
/// the view disappears or the app leaves `.active`, and boosts again on return.
private struct ScreenBrightnessBoost: ViewModifier {
    @Environment(\.scenePhase) private var scenePhase
    @State private var brightness = PlatformScreenBrightness()
    @State private var isShown = false

    func body(content: Content) -> some View {
        content
            #if os(iOS)
            .background {
                WindowSceneReader { [brightness] scene in brightness.attach(scene) }
                    .accessibilityHidden(true)
            }
            #endif
            .onAppear {
                isShown = true
                if scenePhase == .active { brightness.boostToMax() }
            }
            .onDisappear {
                isShown = false
                brightness.restore()
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    if isShown { brightness.boostToMax() }
                } else {
                    brightness.restore()
                }
            }
    }
}

extension View {
    /// Full screen brightness while this view is shown (iPhone and iPad; nothing on the Mac).
    func boostsScreenBrightness() -> some View {
        modifier(ScreenBrightnessBoost())
    }
}
