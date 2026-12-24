import SwiftUI

/// The receipt's pages filling the screen on black, for reading small print: zoomable at
/// full resolution, starting on the page that was tapped. Done closes it, and on iPhone and
/// iPad so does pulling the page down, as in Photos.
struct ReceiptPagesFullScreenView: View {
    let pageURLs: [URL]
    let startPage: Int

    @Environment(\.dismiss) private var dismiss
    @State private var pull: CGSize = .zero
    @State private var height: CGFloat = 1

    /// 0 at rest, 1 once pulled a third of the screen down.
    private var progress: CGFloat { min(1, max(0, pull.height / (height / 3))) }

    var body: some View {
        ReceiptPagesView(pageURLs: pageURLs, startPage: startPage, isFullScreen: true, onPull: pulled)
            .scaleEffect(1 - 0.15 * progress)
            .offset(pull)
            .background(Color.black.opacity(1 - progress).ignoresSafeArea())
            .overlay(alignment: .topTrailing) {
                Button("Done") { dismiss() }
                    .font(.headline)
                    .buttonStyle(.borderedProminent)
                    .padding()
                    .accessibilityLabel("Close Receipt")
                    .opacity(1 - progress)
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = max(1, $0) }
            .environment(\.colorScheme, .dark)
            .accessibilityAction(.escape) { dismiss() }
            #if os(iOS)
            .presentationBackground(.clear)
            #endif
    }

    private func pulled(_ change: PagePull) {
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
