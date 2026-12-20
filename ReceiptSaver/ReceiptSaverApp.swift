import SwiftUI
import SwiftData

@main
struct ReceiptSaverApp: App {
    static let mainWindowID = "main"

    private let appModel: AppModel

    init() {
        appModel = AppModel.shared
    }

    var body: some Scene {
        WindowGroup(id: Self.mainWindowID) {
            RootSplitView()
                .environment(appModel)
        }
        .modelContainer(appModel.modelContainer)
        .commands {
            ReceiptCommands(appModel: appModel)
        }
    }
}

/// The Receipt menu on iPad and Mac. ⌘F comes from `.searchable`.
struct ReceiptCommands: Commands {
    let appModel: AppModel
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
                appModel.scanReceipt()
            }
            .keyboardShortcut("n", modifiers: .command)

            Button("Import") {
                appModel.importReceipts()
            }
            .keyboardShortcut("i", modifiers: .command)

            Divider()

            Button("Delete", role: .destructive) {
                appModel.requestDelete(appModel.selection)
            }
            .keyboardShortcut(.delete, modifiers: .command)
            .disabled(appModel.selection == nil)
        }
    }
}
