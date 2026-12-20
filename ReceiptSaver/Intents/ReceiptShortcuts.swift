import AppIntents

/// Makes "Scan Receipt" available in Shortcuts, Spotlight, Siri and the Action button with no setup.
struct ReceiptShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: ScanReceiptIntent(),
            phrases: [
                "Scan a receipt in \(.applicationName)",
                "Save a receipt in \(.applicationName)",
                "Scan receipt with \(.applicationName)",
            ],
            shortTitle: "Scan Receipt",
            systemImageName: "doc.viewfinder")
    }
}
