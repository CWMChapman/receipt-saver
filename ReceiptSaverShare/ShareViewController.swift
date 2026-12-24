import ReceiptGlance
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Copies the shared images and PDFs into the inbox, says so, and closes. The app imports them
/// when it next opens. Nothing is decoded here: extensions get little memory.
final class ShareViewController: UIViewController {
    private let model = ShareModel()

    override func viewDidLoad() {
        super.viewDidLoad()
        let host = UIHostingController(rootView: ShareView(model: model) { [weak self] in self?.close() })
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)

        let providers = (extensionContext?.inputItems ?? [])
            .compactMap { $0 as? NSExtensionItem }
            .flatMap { $0.attachments ?? [] }
        Task {
            await model.save(providers)
            // A problem stays on screen until Done is tapped.
            guard case .finished(_, failed: 0) = model.state else { return }
            try? await Task.sleep(for: .seconds(1.5))
            close()
        }
    }

    private func close() {
        extensionContext?.completeRequest(returningItems: nil)
    }
}

@Observable
final class ShareModel {
    enum State {
        case saving
        case finished(saved: Int, failed: Int)
    }

    private(set) var state = State.saving

    func save(_ providers: [NSItemProvider]) async {
        var saved = 0
        for provider in providers where await Self.save(provider) { saved += 1 }
        state = .finished(saved: saved, failed: max(providers.count - saved, saved == 0 ? 1 : 0))
    }

    private static func save(_ provider: NSItemProvider) async -> Bool {
        let types = provider.registeredContentTypes
        guard let inbox = GlanceStorage.inbox,
              let type = types.first(where: { $0.conforms(to: .pdf) }) ?? types.first(where: { $0.conforms(to: .image) })
        else { return false }
        return await withCheckedContinuation { continuation in
            // The file exists only until this closure returns.
            _ = provider.loadFileRepresentation(for: type) { url, _, _ in
                let copied: Void? = url.flatMap {
                    try? inbox.add(copying: $0, fallbackExtension: type.preferredFilenameExtension ?? "jpeg")
                }
                continuation.resume(returning: copied != nil)
            }
        }
    }
}

struct ShareView: View {
    let model: ShareModel
    let done: () -> Void

    var body: some View {
        NavigationStack {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .navigationTitle("Receipt Saver")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    if case .finished = model.state {
                        ToolbarItem(placement: .confirmationAction) { Button("Done", action: done) }
                    }
                }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch model.state {
        case .saving:
            ProgressView("Saving…")
        case .finished(saved: 0, _):
            ContentUnavailableView(
                "Couldn't Save", systemImage: "exclamationmark.triangle",
                description: Text("Receipt Saver can save images and PDFs."))
        case .finished(let saved, let failed):
            ContentUnavailableView {
                Label("Saved", systemImage: "checkmark.circle")
            } description: {
                if failed > 0 {
                    Text("^[\(failed) item](inflect: true) couldn't be saved.")
                } else {
                    Text("^[\(saved) receipt](inflect: true) will be added when you open Receipt Saver.")
                }
            }
        }
    }
}
