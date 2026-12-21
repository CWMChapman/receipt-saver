import AppIntents

/// What Scan Receipt does when it runs. This folder is compiled into both the app and the
/// Control Center extension, and the extension has no `AppModel`, so the app fills this in at
/// launch. The system runs the intent in the app (it is foreground-only), never the extension.
enum ScanRequest {
    @MainActor static var handler: @MainActor () -> Void = {}
}

/// Opens the app and starts a scan. Runs from Shortcuts, Siri, Spotlight, the Action button
/// and the Control Center button.
struct ScanReceiptIntent: AppIntent {
    static let title: LocalizedStringResource = "Scan Receipt"
    static let description = IntentDescription("Opens Receipt Saver and starts scanning a receipt.")
    static let supportedModes: IntentModes = .foreground

    @MainActor
    func perform() async throws -> some IntentResult {
        // The active window consumes the request once it can (immediately, or after a cold launch).
        // On iPhone and iPad it opens the scanner, falling back to the file importer without a
        // camera; on the Mac `scanReceipt()` opens the importer, so no platform check is needed.
        ScanRequest.handler()
        return .result()
    }
}
