import AppIntents
import CoreSpotlight
import Foundation
import ReceiptCore

/// A receipt as Siri, Shortcuts and Spotlight see it. A copy made when it was read; the
/// receipt may have changed or gone since.
nonisolated struct ReceiptEntity: AppEntity, IndexedEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Receipt")
    static let defaultQuery = ReceiptEntityQuery()

    let id: UUID

    @ComputedProperty(title: "Store")
    var store: String? { record.merchantName }

    @ComputedProperty(title: "Date")
    var purchaseDate: Date? { record.purchaseDate }

    private let record: ReceiptRecord
    /// Nil when the receipt has no thumbnail file.
    private let thumbnailURL: URL?

    @MainActor
    init(_ record: ReceiptRecord) {
        id = record.id
        self.record = record
        let url = AppModel.shared.imageStore.thumbnailURL(for: record.id)
        thumbnailURL = FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    private var title: String {
        guard let name = record.merchantName, !name.isEmpty else { return String(localized: "Receipt") }
        return name
    }

    private var subtitle: String {
        ReceiptSummary.subtitle(for: record, locale: .current, timeZone: .current)
    }

    /// The Shortcuts picker shows no image when given the file's URL.
    private var thumbnail: Data? {
        thumbnailURL.flatMap { try? Data(contentsOf: $0) }
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "\(title)",
            subtitle: subtitle.isEmpty ? nil : "\(subtitle)",
            image: thumbnail.map { DisplayRepresentation.Image(data: $0) } ?? .init(systemName: "doc.text"))
    }

    /// What Spotlight indexes.
    var attributeSet: CSSearchableItemAttributeSet {
        let attributes = defaultAttributeSet
        attributes.title = title
        attributes.displayName = title
        var description = subtitle
        if let returnBy = record.returnByDate,
           ReceiptSummary.showsReturnBy(record, now: .now, calendar: .current) {
            let line = String(localized: "Return by \(returnBy.formatted(date: .abbreviated, time: .omitted))")
            description = description.isEmpty ? line : "\(description) · \(line)"
        }
        attributes.contentDescription = description
        attributes.textContent = ReceiptSummary.searchableText(for: record)
        attributes.keywords = ReceiptSummary.keywords(for: record)
        attributes.contentCreationDate = record.purchaseDate
        attributes.thumbnailURL = thumbnailURL
        return attributes
    }
}

/// Looks receipts up for the system. Text matches exactly what the app's search field does.
nonisolated struct ReceiptEntityQuery: EntityStringQuery {
    /// Ids whose receipt is gone (an old shortcut, a stale search result) are left out.
    @MainActor
    func entities(for identifiers: [UUID]) async throws -> [ReceiptEntity] {
        try await AppModel.shared.store.records(for: identifiers).map(ReceiptEntity.init)
    }

    @MainActor
    func entities(matching string: String) async throws -> [ReceiptEntity] {
        try await AppModel.shared.store.search(text: string, limit: 25).map(ReceiptEntity.init)
    }

    /// The picker's first page in Shortcuts.
    @MainActor
    func suggestedEntities() async throws -> [ReceiptEntity] {
        try await AppModel.shared.store.recentRecords(limit: 10).map(ReceiptEntity.init)
    }
}
