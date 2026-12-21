import AppIntents
import OSLog
import ReceiptCore

/// Finds a receipt by whatever the app's search field finds: opens it when it is the only
/// match, and otherwise shows the list with the search filled in.
struct FindReceiptIntent: AppIntent {
    static let title: LocalizedStringResource = "Find Receipt"
    static let description = IntentDescription(
        "Finds a receipt by store, item, tag or amount and opens it in Receipt Saver.")
    static let supportedModes: IntentModes = .foreground

    @Parameter(title: "Search", requestValueDialog: "Which receipt?")
    var searchText: String

    private static let logger = Logger(subsystem: "ReceiptSaver", category: "FindReceipt")

    @MainActor
    func perform() async throws -> some IntentResult {
        let app = AppModel.shared
        do {
            switch try await app.store.find(text: searchText) {
            case .open(let id): app.requestedSelection = id
            case .list(let text): app.requestedSearch = text
            }
        } catch {
            Self.logger.error("find failed: \(error, privacy: .private)")
            app.requestedSearch = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return .result()
    }
}
