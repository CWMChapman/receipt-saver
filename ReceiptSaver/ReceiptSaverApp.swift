import SwiftUI
import SwiftData

@main
struct ReceiptSaverApp: App {
    static let mainWindowID = "main"

    private let appModel: AppModel
    @Environment(\.scenePhase) private var scenePhase

    init() {
        // First, so a scan request that cold-starts the app isn't lost.
        ScanRequest.handler = { AppModel.shared.scanRequested = true }
        appModel = AppModel.shared
        NotificationRouter.install()
    }

    var body: some Scene {
        WindowGroup(id: Self.mainWindowID) {
            RootSplitView()
                .environment(appModel)
        }
        .modelContainer(appModel.modelContainer)
        // At launch and on every return to the foreground: re-run unfinished processing,
        // and once, a little after launch, reconcile reminders.
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active { appModel.appBecameActive() }
        }
        .commands {
            ReceiptCommands()
            #if os(macOS)
            // File ▸ Import from iPhone or iPad (Continuity Camera), handled by
            // `importsItemProviders` in each window.
            ImportFromDevicesCommands()
            #endif
        }
        #if os(macOS)
        Settings {
            SettingsView()
                .environment(appModel)
                .frame(minWidth: 460)
        }
        #endif
    }
}

/// The Receipt menu on iPad and Mac. Items act on the key window's `WindowState` and are
/// disabled when no window is focused. ⌘F comes from `.searchable`.
struct ReceiptCommands: Commands {
    @FocusedValue(\.windowState) private var window
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        // ⌘N is Scan Receipt, so New Window moves to ⌥⌘N.
        CommandGroup(replacing: .newItem) {
            Button("New Window") {
                openWindow(id: ReceiptSaverApp.mainWindowID)
            }
            .keyboardShortcut("n", modifiers: [.command, .option])
        }
        CommandMenu("Receipt") {
            Button("Scan Receipt") {
                window?.scanReceipt()
            }
            .keyboardShortcut("n", modifiers: .command)
            .disabled(window == nil)

            Button("Import") {
                window?.importReceipts()
            }
            .keyboardShortcut("i", modifiers: .command)
            .disabled(window == nil)

            Divider()

            Button("Delete", role: .destructive) {
                window?.requestDelete()
            }
            .keyboardShortcut(.delete, modifiers: .command)
            .disabled(window?.selection == nil)
        }
    }
}
