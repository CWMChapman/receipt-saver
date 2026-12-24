import SwiftUI
import SwiftData
import ReceiptGlance

@main
struct ReceiptSaverApp: App {
    static let mainWindowID = "main"

    private let appModel: AppModel
    @Environment(\.scenePhase) private var scenePhase
    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    #endif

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
                // A return tapped in the widget.
                .onOpenURL { url in
                    if let id = ReceiptLink.receiptID(from: url) { appModel.requestedSelection = id }
                }
                // Otherwise the Mac opens another window for every link.
                .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
        }
        .modelContainer(appModel.modelContainer)
        // At launch and on every return to the foreground: re-run unfinished processing,
        // and once, a little after launch, reconcile reminders.
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active { appModel.appBecameActive() }
        }
        #if os(macOS)
        // The Mac app keeps running with every window closed or minimized, and then nothing
        // would take a request from Control Center, Siri or a notification.
        .onChange(of: appModel.hasPendingRequest) { _, pending in
            if pending { showWindowForRequest() }
        }
        #endif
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

    #if os(macOS)
    /// Makes sure there is a main window on screen; it takes the request once it is key.
    private func showWindowForRequest() {
        // SwiftUI names a scene's windows after its id ("main-AppWindow-1").
        let windows = NSApp.windows.filter {
            $0.identifier?.rawValue.hasPrefix(Self.mainWindowID) == true && ($0.isVisible || $0.isMiniaturized)
        }
        if let visible = windows.first(where: { $0.isVisible && !$0.isMiniaturized }) {
            // Another window of ours (Settings) may be the key one.
            if !windows.contains(where: \.isKeyWindow) { visible.makeKeyAndOrderFront(nil) }
        } else if let minimized = windows.first {
            minimized.deminiaturize(nil)
        } else {
            openWindow(id: Self.mainWindowID)
        }
    }
    #endif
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

            Button("Choose from Photos") {
                window?.choosePhotos()
            }
            .keyboardShortcut("i", modifiers: [.command, .shift])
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
