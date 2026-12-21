import SwiftUI
import SwiftData
import ReceiptCore

/// One window: sidebar / list / detail. On compact widths it collapses to a navigation stack.
/// Owns this window's `WindowState` and hands it to the Receipt menu while focused.
struct RootSplitView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase
    #if os(macOS)
    @Environment(\.appearsActive) private var appearsActive
    #endif
    @State private var window = WindowState()
    @State private var preferredCompactColumn: NavigationSplitViewColumn = .content

    /// The window that takes app-wide requests and shows app-wide errors. On the Mac every
    /// visible window is `.active`, so it must also be the key window.
    private var isActiveWindow: Bool {
        #if os(macOS)
        scenePhase == .active && appearsActive
        #else
        scenePhase == .active
        #endif
    }

    var body: some View {
        NavigationSplitView(preferredCompactColumn: $preferredCompactColumn) {
            SidebarView()
        } content: {
            ReceiptListView()
        } detail: {
            ReceiptDetailView(receiptID: window.selection)
        }
        .environment(window)
        .receiptCapture(window: window, app: app)
        .focusedSceneValue(\.windowState, window)
        .onChange(of: isActiveWindow, initial: true) { consumeRequests() }
        .onChange(of: app.requestedSelection) { consumeRequests() }
        .onChange(of: app.requestedSearch) { consumeRequests() }
        .onChange(of: app.scanRequested) { consumeRequests() }
        .onChange(of: app.importRequested) { consumeRequests() }
        .onChange(of: window.hasUnsavedEdits) { consumeRequests() }
        .onChange(of: window.openSheets) { consumeRequests() }
        .onChange(of: app.tags.tags) { old, new in
            window.tagLibraryChanged(from: old, to: new)
        }
        .confirmationDialog(
            "Delete this receipt?",
            isPresented: Binding(
                get: { window.pendingDeletion != nil },
                set: { if !$0 { window.pendingDeletion = nil } }),
            titleVisibility: .visible,
            presenting: window.pendingDeletion
        ) { id in
            Button("Delete Receipt", role: .destructive) {
                Task { await window.confirmDelete(id, in: app) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("The receipt and its images will be removed from this device.")
        }
        .alert(
            "Something Went Wrong",
            isPresented: Binding(
                get: { isActiveWindow && app.lastError != nil },
                set: { if !$0 { app.lastError = nil } }),
            presenting: app.lastError
        ) { _ in
            Button("OK", role: .cancel) {}
        } message: { message in
            Text(message)
        }
    }

    private func consumeRequests() {
        guard isActiveWindow else { return }
        window.consumeRequests(from: app)
    }
}

#if DEBUG
#Preview("Sample receipts") {
    RootSplitView()
        .environment(SampleData.appModel)
        .modelContainer(SampleData.appModel.modelContainer)
}
#endif
