import AppIntents

/// Opens one receipt. Runs from Shortcuts, and when a receipt is chosen in Spotlight.
struct OpenReceiptIntent: OpenIntent {
    static let title: LocalizedStringResource = "Open Receipt"
    static let description = IntentDescription("Opens a receipt in Receipt Saver.")
    static let supportedModes: IntentModes = .foreground

    @Parameter(title: "Receipt")
    var target: ReceiptEntity

    @MainActor
    func perform() async throws -> some IntentResult {
        // The active window consumes this; a receipt deleted meanwhile shows "Receipt Not Found".
        AppModel.shared.requestedSelection = target.id
        return .result()
    }
}
