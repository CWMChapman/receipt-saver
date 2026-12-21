import AppIntents

/// Makes "Scan Receipt" and "Find Receipt" available in Shortcuts, Spotlight, Siri and the Action button with no setup.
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
        AppShortcut(
            intent: FindReceiptIntent(),
            phrases: [
                "Find a receipt in \(.applicationName)",
                "Find receipt in \(.applicationName)",
                "Search \(.applicationName)",
            ],
            shortTitle: "Find Receipt",
            systemImageName: "magnifyingglass")
    }
}
