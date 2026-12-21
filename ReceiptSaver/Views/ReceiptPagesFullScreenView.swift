import SwiftUI

/// The receipt's pages filling the screen on black, for reading small print: zoomable at
/// full resolution, starting on the page that was tapped. Done closes it.
struct ReceiptPagesFullScreenView: View {
    let pageURLs: [URL]
    let startPage: Int

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ReceiptPagesView(pageURLs: pageURLs, startPage: startPage, isFullScreen: true)
            .background(Color.black.ignoresSafeArea())
            .overlay(alignment: .topTrailing) {
                Button("Done") { dismiss() }
                    .font(.headline)
                    .buttonStyle(.borderedProminent)
                    .padding()
                    .accessibilityLabel("Close Receipt")
            }
            .environment(\.colorScheme, .dark)
    }
}
