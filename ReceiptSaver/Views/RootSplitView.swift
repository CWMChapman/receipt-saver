import SwiftUI
import SwiftData

/// Sidebar / list / detail. On compact widths it collapses to a navigation stack.
struct RootSplitView: View {
    @Environment(AppModel.self) private var app
    @State private var preferredCompactColumn: NavigationSplitViewColumn = .content

    var body: some View {
        @Bindable var app = app
        NavigationSplitView(preferredCompactColumn: $preferredCompactColumn) {
            SidebarView()
        } content: {
            ReceiptListView()
        } detail: {
            ReceiptDetailPlaceholder(receiptID: app.selection)
        }
        .confirmationDialog(
            "Delete this receipt?",
            isPresented: Binding(
                get: { app.pendingDeletion != nil },
                set: { if !$0 { app.pendingDeletion = nil } }),
            titleVisibility: .visible,
            presenting: app.pendingDeletion
        ) { id in
            Button("Delete Receipt", role: .destructive) {
                Task { await app.delete(id) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("The receipt and its images will be removed from this device.")
        }
        .alert(
            "Something Went Wrong",
            isPresented: Binding(
                get: { app.lastError != nil },
                set: { if !$0 { app.lastError = nil } }),
            presenting: app.lastError
        ) { _ in
            Button("OK", role: .cancel) {}
        } message: { message in
            Text(message)
        }
    }
}

#if DEBUG
#Preview("Sample receipts") {
    RootSplitView()
        .environment(SampleData.appModel)
        .modelContainer(SampleData.appModel.modelContainer)
}
#endif
