import AppIntents

/// Opens the app and starts a scan. Runs from Shortcuts, Siri, Spotlight and the Action button.
struct ScanReceiptIntent: AppIntent {
    static let title: LocalizedStringResource = "Scan Receipt"
    static let description = IntentDescription("Opens Receipt Saver and starts scanning a receipt.")
    static let supportedModes: IntentModes = .foreground

    @MainActor
    func perform() async throws -> some IntentResult {
        // The active window consumes this once it can (immediately, or after a cold launch).
        // On iPhone and iPad it opens the scanner, falling back to the file importer without a
        // camera; on the Mac `scanReceipt()` opens the importer, so no platform check is needed.
        AppModel.shared.scanRequested = true
        return .result()
    }
}
