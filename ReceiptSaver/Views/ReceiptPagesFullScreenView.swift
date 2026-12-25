import SwiftUI

/// The receipt's pages filling the screen on black, for reading small print: zoomable at
/// full resolution, starting on the page that was tapped. Done closes it, and on iPhone and
/// iPad so does pulling the page down, as in Photos.
struct ReceiptPagesFullScreenView: View {
    let pageURLs: [URL]
    let startPage: Int

    @Environment(\.dismiss) private var dismiss
    @State private var closing = PullToClose()

    var body: some View {
        ReceiptPagesView(pageURLs: pageURLs, startPage: startPage, isFullScreen: true,
                         onPull: { closing.handle($0, dismiss: dismiss) })
            .follows(closing, over: .black)
            .overlay(alignment: .topTrailing) {
                Button("Done") { dismiss() }
                    .font(.headline)
                    .buttonStyle(.borderedProminent)
                    .padding()
                    .accessibilityLabel("Close Receipt")
                    .opacity(1 - closing.progress)
            }
            .environment(\.colorScheme, .dark)
            .accessibilityAction(.escape) { dismiss() }
    }
}
