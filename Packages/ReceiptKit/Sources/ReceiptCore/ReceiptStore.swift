import CoreGraphics
import Foundation
import ReceiptGlance
import SwiftData

public enum ReceiptStoreError: Error, Equatable, Sendable {
    /// No receipt with that id (it may have been deleted).
    case notFound
    /// A return window needs a store name, and the receipt has none.
    case noMerchant
    /// Return windows are zero or more days.
    case invalidWindowDays
    /// A tag name can't be empty or only whitespace.
    case invalidTagName
}

/// What importing one archived record did.
public enum ImportOutcome: Sendable, Equatable {
    /// No local record had that id; it was inserted.
    case added
    /// The local record was older; it was overwritten.
    case updated
    /// The local record was as new or newer; it was kept.
    case skipped
}

/// What Find Receipt should show for a phrase.
public enum FindResult: Sendable, Equatable {
    /// Exactly one receipt matches: open it.
    case open(UUID)
    /// Several or none match: show the list searched for this text.
    case list(String)
}

/// What reminders need to know about a receipt.
public struct ReturnState: Sendable, Equatable {
    public let id: UUID
    public let returnByDate: Date?
    public let returnStatus: ReturnStatus
}

/// A user's edits to a receipt. For each field, `nil` means "no change" and
/// `.some(nil)` means "clear it". Every field set here except `notes` is
/// recorded in `userEditedFields`, so later extraction never overwrites it.
public struct FieldEdits: Sendable, Equatable {
    public struct Coordinate: Sendable, Equatable, Codable {
        public var latitude: Double
        public var longitude: Double

        public init(latitude: Double, longitude: Double) {
            self.latitude = latitude
            self.longitude = longitude
        }
    }

    public var merchantName: String??
    public var merchantAddress: String??
    public var purchaseDate: Date??
    public var total: Decimal??
    /// Clearing resets it to "USD" (the model's default), since the model requires a value.
    public var currencyCode: String??
    public var returnByDate: Date??
    /// Marks `ReceiptField.location`.
    public var location: Coordinate??
    /// Not a `ReceiptField`; editing it does not touch `userEditedFields`.
    public var notes: String??
    /// Clears the coordinates WITHOUT marking `ReceiptField.location` as edited: for an
    /// address that changed but couldn't be looked up (e.g. offline), so the old pin goes
    /// and a later save can look the new address up again. Ignored if `location` is set.
    public var clearLocationForLookup = false

    public init() {}
}

/// The only writer of receipts, policies and receipt images.
// Not `@ModelActor`: its generated `init(modelContainer:)` can't initialize `imageStore`; these members are what it would add.
public actor ReceiptStore: ModelActor {
    public nonisolated let modelExecutor: any ModelExecutor
    public nonisolated let modelContainer: ModelContainer
    private let imageStore: ImageStore

    /// The receipts each successful save added, edited or deleted. For one consumer: events
    /// are divided among several. Events sent before it starts reading are kept.
    public nonisolated let changes: AsyncStream<ReceiptChange>
    private let changesContinuation: AsyncStream<ReceiptChange>.Continuation

    public init(modelContainer: ModelContainer, imageStore: ImageStore) {
        self.modelExecutor = DefaultSerialModelExecutor(modelContext: ModelContext(modelContainer))
        self.modelContainer = modelContainer
        self.imageStore = imageStore
        (changes, changesContinuation) = AsyncStream.makeStream()
    }

    // MARK: - Create / delete

    /// Saves the page images first, then inserts the receipt with `needsReview = true`.
    /// If the insert fails, the images are removed again. The images are encoded off this
    /// actor, so other calls are served meanwhile; none of them can know the new id yet.
    /// `currencyCode` stands until processing finds the receipt's own, or the user changes it.
    public func createReceipt(
        pages: [CGImage], collection: CollectionID, currencyCode: String = "USD"
    ) async throws -> UUID {
        let id = UUID()
        let names = try await imageStore.savePages(pages, for: id)
        do {
            let receipt = Receipt()
            receipt.id = id
            receipt.collection = collection
            receipt.currencyCode = currencyCode
            receipt.pageFileNames = names
            receipt.needsReview = true
            modelContext.insert(receipt)
            try save()
        } catch {
            try? imageStore.deleteAll(for: id)
            throw error
        }
        return id
    }

    /// Deletes the model (saved first), then its image folder. A crash between the two
    /// leaves an orphan folder, never a receipt with missing images. Deleting an id
    /// that is already gone succeeds and still removes any leftover folder.
    public func delete(_ id: UUID) async throws {
        if let receipt = try fetch(id) {
            modelContext.delete(receipt)
            try save()
        }
        try imageStore.deleteAll(for: id)
    }

    // MARK: - Field values

    /// A store name the user types is remembered for the receipt's store address: see
    /// `rememberedName(for:)`. Other receipts at that address, in the same collection, whose
    /// name the user hasn't typed take the new name too.
    public func applyUserEdits(_ edits: FieldEdits, to id: UUID) async throws {
        let r = try existing(id)
        var edited: [ReceiptField] = []
        if let v = edits.merchantName { r.merchantName = v; edited.append(.merchantName) }
        if let v = edits.merchantAddress { r.merchantAddress = v; edited.append(.merchantAddress) }
        if let v = edits.purchaseDate { r.purchaseDate = v; edited.append(.purchaseDate) }
        if let v = edits.total { r.total = v; edited.append(.total) }
        if let v = edits.currencyCode { r.currencyCode = v ?? "USD"; edited.append(.currencyCode) }
        if let v = edits.returnByDate { r.returnByDate = v; edited.append(.returnByDate) }
        if let v = edits.location {
            r.latitude = v?.latitude
            r.longitude = v?.longitude
            edited.append(.location)
        } else if edits.clearLocationForLookup {
            r.latitude = nil
            r.longitude = nil
        }
        if let v = edits.notes { r.notes = v }
        for field in edited where !r.userEditedFields.contains(field.rawValue) {
            r.userEditedFields.append(field.rawValue)
        }
        if edits.purchaseDate != nil || edits.merchantName != nil {
            recomputeReturnBy(r, from: try policyModels())
        }
        if let name = edits.merchantName ?? nil, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            try renameStoreAtAddress(of: r, to: name)
        }
        // A user-set return-by is tracked; clearing it stops tracking. Never touches .returned/.kept.
        if let v = edits.returnByDate {
            if v != nil, r.returnStatus == .none { r.returnStatus = .open }
            if v == nil, r.returnStatus == .open { r.returnStatus = .none }
        }
        r.modifiedAt = .now
        try save()
    }

    /// Applies extracted values, skipping fields the user edited. A store name the user typed
    /// for the same address wins over the extracted one. Returns false if
    /// the receipt no longer exists (e.g. deleted while processing). Does not clear
    /// `needsReview`. Sets `processedAt` unless `markProcessed` is false (a run that
    /// couldn't read the pages, which should be retried).
    /// Coordinates are only taken when they belong to the receipt's address: not when the
    /// user changed the address to something other than the extracted one.
    public func applyExtracted(
        _ fields: ExtractedFieldValues, to id: UUID, markProcessed: Bool = true
    ) async throws -> Bool {
        guard let r = try fetch(id) else { return false }
        let edited = Set(r.userEditedFields.compactMap(ReceiptField.init(rawValue:)))
        let before = (merchant: r.merchantName, date: r.purchaseDate)
        if let v = fields.merchantName, !edited.contains(.merchantName) { r.merchantName = v }
        if let v = fields.merchantAddress, !edited.contains(.merchantAddress) { r.merchantAddress = v }
        if !edited.contains(.merchantName), let remembered = try rememberedName(for: r) {
            r.merchantName = remembered
        }
        if let v = fields.purchaseDate, !edited.contains(.purchaseDate) { r.purchaseDate = v }
        if let v = fields.total, !edited.contains(.total) { r.total = v }
        if let v = fields.currencyCode, !edited.contains(.currencyCode) { r.currencyCode = v }
        let addressIsUsers = edited.contains(.merchantAddress) && fields.merchantAddress != r.merchantAddress
        if let lat = fields.latitude, let lon = fields.longitude, !edited.contains(.location), !addressIsUsers {
            r.latitude = lat
            r.longitude = lon
        }
        if let v = fields.recognizedText { r.recognizedText = v }
        if let v = fields.barcodes {
            r.barcodes = v
            if let i = r.preferredBarcodeIndex, !v.indices.contains(i) { r.preferredBarcodeIndex = nil }
        }
        if r.merchantName != before.merchant || r.purchaseDate != before.date {
            recomputeReturnBy(r, from: try policyModels())
        }
        let now = Date.now
        if markProcessed { r.processedAt = now }
        r.modifiedAt = now
        try save()
        return true
    }

    // MARK: - Simple setters

    public func setTags(_ names: [String], on id: UUID) async throws {
        try update(id) { $0.tagNames = names }
    }

    public func setReturnStatus(_ s: ReturnStatus, on id: UUID) async throws {
        try update(id) { $0.returnStatus = s }
    }

    /// Nil removes the warranty.
    public func setWarranty(until: Date?, on id: UUID) async throws {
        try update(id) { $0.warrantyUntil = until }
    }

    public func setPreferredBarcode(index: Int?, on id: UUID) async throws {
        try update(id) { $0.preferredBarcodeIndex = index }
    }

    public func move(_ id: UUID, to collection: CollectionID) async throws {
        try update(id) { $0.collection = collection }
    }

    public func markReviewed(_ id: UUID) async throws {
        try update(id) { $0.needsReview = false }
    }

    // MARK: - Tags

    /// Renames a tag on every receipt, in every collection. `old` matches ignoring case,
    /// like the tag filter and `TagLibrary`; `new` is trimmed. A receipt that already has
    /// `new` (ignoring case) keeps one copy, at its first position. Bumps `modifiedAt` only
    /// on receipts it changed. A no-op if `old == new`; throws `invalidTagName` if `new`
    /// is empty or whitespace, without changing anything.
    public func renameTag(_ old: String, to new: String) async throws {
        let newName = new.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !newName.isEmpty else { throw ReceiptStoreError.invalidTagName }
        guard old != newName else { return }
        try rewriteTags(matching: old) { _ in newName }
    }

    /// Removes a tag (matched ignoring case) from every receipt, in every collection.
    /// Bumps `modifiedAt` only on receipts it changed.
    public func removeTag(_ name: String) async throws {
        try rewriteTags(matching: name) { _ in nil }
    }

    /// For every receipt carrying `name` (ignoring case), replaces each matching entry with
    /// `replacement(match)` or drops it when that is nil, then removes duplicates (ignoring
    /// case, first one kept). Saves once.
    private func rewriteTags(matching name: String, replacement: (String) -> String?) throws {
        let key = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        func matches(_ tag: String) -> Bool { tag.caseInsensitiveCompare(key) == .orderedSame }
        let now = Date.now
        var changed = false
        for receipt in try modelContext.fetch(FetchDescriptor<Receipt>())
        where receipt.tagNames.contains(where: matches) {
            var result: [String] = []
            for tag in receipt.tagNames {
                guard let kept = matches(tag) ? replacement(tag) : tag else { continue }
                if !result.contains(where: { $0.caseInsensitiveCompare(kept) == .orderedSame }) {
                    result.append(kept)
                }
            }
            if result != receipt.tagNames {
                receipt.tagNames = result
                receipt.modifiedAt = now
                changed = true
            }
        }
        if changed { try save() }
    }

    // MARK: - Store policies

    /// Upserts the policy for this receipt's store in the receipt's collection, then
    /// recomputes return-by for every open (or not yet tracked) receipt from that store,
    /// in any collection, whose return-by date the user hasn't edited.
    public func setReturnWindow(days: Int, forMerchantOf id: UUID) async throws {
        guard days >= 0 else { throw ReceiptStoreError.invalidWindowDays }
        let r = try existing(id)
        let key = MerchantNameNormalizer.normalize(r.merchantName ?? "")
        guard !key.isEmpty else { throw ReceiptStoreError.noMerchant }

        let now = Date.now
        let collectionRaw = r.collectionIDRaw
        let existingPolicy = try policyModels().first {
            $0.collectionIDRaw == collectionRaw && $0.normalizedMerchantName == key
        }
        let policy = existingPolicy ?? {
            let p = MerchantPolicy()
            p.collectionIDRaw = collectionRaw
            p.normalizedMerchantName = key
            modelContext.insert(p)
            return p
        }()
        policy.returnWindowDays = days
        policy.modifiedAt = now

        let candidates = try modelContext.fetch(FetchDescriptor<Receipt>(
            predicate: #Predicate { $0.merchantName != nil && $0.purchaseDate != nil }))
        for receipt in candidates
        where MerchantNameNormalizer.normalize(receipt.merchantName ?? "") == key {
            if apply(days: days, to: receipt) { receipt.modifiedAt = now }
        }
        try save()
    }

    // MARK: - Reads

    public func snapshot(_ id: UUID) async throws -> ReceiptRecord? {
        try fetch(id).map(ReceiptRecord.init)
    }

    /// Every receipt, oldest first.
    public func allRecords() async throws -> [ReceiptRecord] {
        try modelContext.fetch(FetchDescriptor<Receipt>(sortBy: [SortDescriptor(\.createdAt)]))
            .map(ReceiptRecord.init)
    }

    /// Every warranty, in no particular order.
    public func warranties() async throws -> [Warranty] {
        var descriptor = FetchDescriptor<Receipt>(predicate: #Predicate { $0.warrantyUntil != nil })
        descriptor.propertiesToFetch = [\.id, \.merchantName, \.warrantyUntil]
        return try modelContext.fetch(descriptor).compactMap { receipt in
            receipt.warrantyUntil.map { Warranty(id: receipt.id, merchantName: receipt.merchantName, until: $0) }
        }
    }

    /// Every receipt's return-by date and status, in no particular order, without loading
    /// the rest of each record (recognized text, barcodes).
    public func returnStates() async throws -> [ReturnState] {
        var descriptor = FetchDescriptor<Receipt>()
        descriptor.propertiesToFetch = [\.id, \.returnByDate, \.returnStatusRaw]
        return try modelContext.fetch(descriptor).map {
            ReturnState(id: $0.id, returnByDate: $0.returnByDate, returnStatus: $0.returnStatus)
        }
    }

    /// What the widget shows: open returns whose last day hasn't passed, soonest first.
    public func returnsSnapshot(now: Date, calendar: Calendar) async throws -> ReturnsSnapshot {
        var descriptor = FetchDescriptor<Receipt>()
        descriptor.propertiesToFetch = [\.id, \.merchantName, \.returnByDate, \.returnStatusRaw]
        let today = calendar.startOfDay(for: now)
        let returns = try modelContext.fetch(descriptor).compactMap { receipt -> UpcomingReturn? in
            guard ReturnWindow.isReturnSoon(receipt, startOfToday: today), let by = receipt.returnByDate
            else { return nil }
            let name = receipt.merchantName.flatMap { $0.isEmpty ? nil : $0 }
            return UpcomingReturn(id: receipt.id, store: name, returnBy: by)
        }
        return ReturnsSnapshot(returns: returns)
    }

    /// The receipts whose store name normalizes (`MerchantNameNormalizer`) to `key`, in any
    /// collection, oldest first. Loads only ids and names.
    public func receiptIDs(forMerchantKey key: String) async throws -> [UUID] {
        var descriptor = FetchDescriptor<Receipt>(
            predicate: #Predicate { $0.merchantName != nil }, sortBy: [SortDescriptor(\.createdAt)])
        descriptor.propertiesToFetch = [\.id, \.merchantName]
        return try modelContext.fetch(descriptor)
            .filter { MerchantNameNormalizer.normalize($0.merchantName ?? "") == key }
            .map(\.id)
    }

    /// How many receipts carry the tag (ignoring case, like the tag filter). Loads only tags.
    public func receiptCount(taggedWith name: String) async throws -> Int {
        var descriptor = FetchDescriptor<Receipt>()
        descriptor.propertiesToFetch = [\.tagNames]
        return try modelContext.fetch(descriptor).count { receipt in
            receipt.tagNames.contains { $0.caseInsensitiveCompare(name) == .orderedSame }
        }
    }

    /// Receipts whose processing never finished, oldest first: `processedAt` is nil and
    /// there is no recognized text and no barcode. (A record imported from an archive made
    /// before `processedAt` existed has text or barcodes and counts as processed.)
    public func unprocessedReceiptIDs() async throws -> [UUID] {
        try modelContext.fetch(FetchDescriptor<Receipt>(
            predicate: #Predicate { $0.processedAt == nil && $0.recognizedText == "" },
            sortBy: [SortDescriptor(\.createdAt)]))
            .filter { $0.barcodes.isEmpty }
            .map(\.id)
    }

    /// Every store policy, oldest first.
    public func allPolicies() async throws -> [MerchantPolicyRecord] {
        try modelContext.fetch(FetchDescriptor<MerchantPolicy>(sortBy: [SortDescriptor(\.createdAt)]))
            .map(MerchantPolicyRecord.init)
    }

    /// These receipts, in the order given. Ids with no receipt (deleted since) are left out.
    public func records(for ids: [UUID]) async throws -> [ReceiptRecord] {
        let found = try modelContext.fetch(FetchDescriptor<Receipt>(predicate: #Predicate { ids.contains($0.id) }))
        let byID = Dictionary(found.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return ids.compactMap { byID[$0].map(ReceiptRecord.init) }
    }

    public func allReceiptIDs() async throws -> Set<UUID> {
        var descriptor = FetchDescriptor<Receipt>()
        descriptor.propertiesToFetch = [\.id]
        return Set(try modelContext.fetch(descriptor).map(\.id))
    }

    // MARK: - Search

    /// The receipts, in any collection, that the app's search field would find for `text`,
    /// newest first. Blank text finds nothing.
    public func search(text: String, limit: Int) async throws -> [ReceiptRecord] {
        try matches(text).prefix(limit).map(ReceiptRecord.init)
    }

    /// The newest receipts in any collection.
    public func recentRecords(limit: Int) async throws -> [ReceiptRecord] {
        try newestFirst().prefix(limit).map(ReceiptRecord.init)
    }

    /// What to show for a phrase typed or spoken to Find Receipt. "Which receipt?" tends to
    /// be answered "the Target receipt", so filler words count only on receipts that have them
    /// in the store name, tags or notes ("The Home Depot"). In the recognized text they mean
    /// nothing: many receipts print "keep this receipt". If no receipt has them, the phrase is
    /// tried without them. `.list` carries the text that found its receipts.
    public func find(text: String) async throws -> FindResult {
        let phrase = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let words = phrase.split(whereSeparator: \.isWhitespace).map(String.init)
        let fillers = Set(words.map { $0.lowercased() }).intersection(Self.fillerWords)
        let asGiven = try matches(phrase).filter { fillers.isSubset(of: Self.writtenWords(of: $0)) }
        if let result = Self.result(asGiven, for: phrase) { return result }
        let telling = words.filter { !fillers.contains($0.lowercased()) }.joined(separator: " ")
        return Self.result(try matches(telling), for: telling) ?? .list(phrase)
    }

    /// The whole words of the store name, tags and notes, lowercased.
    private static func writtenWords(of receipt: Receipt) -> Set<String> {
        let text = ([receipt.merchantName ?? "", receipt.notes ?? ""] + receipt.tagNames).joined(separator: " ")
        return Set(text.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init))
    }

    private static let fillerWords: Set<String> = [
        "a", "an", "the", "my", "from", "for", "receipt", "receipts",
    ]

    /// Nil when nothing matches.
    private static func result(_ found: [Receipt], for text: String) -> FindResult? {
        guard let first = found.first else { return nil }
        return found.count == 1 ? .open(first.id) : .list(text)
    }

    private func matches(_ text: String) throws -> [Receipt] {
        guard text.contains(where: { !$0.isWhitespace }) else { return [] }
        let matcher = ReceiptSearch.Matcher(filter: ReceiptFilter(text: text), now: .now)
        return try newestFirst().filter(matcher.matches)
    }

    /// By purchase date, or when it was added if that is unknown.
    private func newestFirst() throws -> [Receipt] {
        try modelContext.fetch(FetchDescriptor<Receipt>())
            .sorted { ($0.purchaseDate ?? $0.createdAt) > ($1.purchaseDate ?? $1.createdAt) }
    }

    // MARK: - Archive import

    /// What `importRecord` would do with this record right now, without writing anything.
    public func importOutcome(for record: ReceiptRecord) async throws -> ImportOutcome {
        Self.outcome(incoming: record.modifiedAt, local: try fetch(record.id)?.modifiedAt)
    }

    /// Matches by id. A new id is inserted with every field copied verbatim, timestamps
    /// included; an existing one is overwritten verbatim only if the incoming `modifiedAt`
    /// is strictly newer. `modifiedAt` is never bumped: the record's timestamp is the truth.
    public func importRecord(_ record: ReceiptRecord) async throws -> ImportOutcome {
        let local = try fetch(record.id)
        let outcome = Self.outcome(incoming: record.modifiedAt, local: local?.modifiedAt)
        switch outcome {
        case .skipped:
            return .skipped
        case .added:
            let receipt = Receipt()
            record.write(to: receipt)
            modelContext.insert(receipt)
        case .updated:
            if let local { record.write(to: local) }
        }
        try save()
        return outcome
    }

    /// The same rule as `importRecord`, for store policies.
    public func importPolicy(_ record: MerchantPolicyRecord) async throws -> ImportOutcome {
        let id = record.id
        var descriptor = FetchDescriptor<MerchantPolicy>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        let local = try modelContext.fetch(descriptor).first
        let outcome = Self.outcome(incoming: record.modifiedAt, local: local?.modifiedAt)
        switch outcome {
        case .skipped:
            return .skipped
        case .added:
            let policy = MerchantPolicy()
            record.write(to: policy)
            modelContext.insert(policy)
        case .updated:
            if let local { record.write(to: local) }
        }
        try save()
        return outcome
    }

    /// After importing policies: sets return-by from the best policy on every open (or not
    /// yet tracked) receipt with a store and purchase date whose return-by the user hasn't
    /// edited, except `excluded` (receipts just imported verbatim keep their own return-by).
    /// Never clears a return-by. Bumps `modifiedAt` only on receipts it actually changed.
    public func recomputeReturnByForAll(excluding excluded: Set<UUID> = []) async throws {
        let policies = try policyModels()
        guard !policies.isEmpty else { return }
        let now = Date.now
        let candidates = try modelContext.fetch(FetchDescriptor<Receipt>(
            predicate: #Predicate { $0.merchantName != nil && $0.purchaseDate != nil }))
        for receipt in candidates where !excluded.contains(receipt.id) {
            guard let policy = ReturnWindow.bestPolicy(for: receipt.merchantName ?? "", in: policies)
            else { continue }
            let before = (receipt.returnByDate, receipt.returnStatus)
            apply(days: policy.returnWindowDays, to: receipt)
            if receipt.returnByDate != before.0 || receipt.returnStatus != before.1 {
                receipt.modifiedAt = now
            }
        }
        try save()
    }

    private static func outcome(incoming: Date, local: Date?) -> ImportOutcome {
        guard let local else { return .added }
        return incoming > local ? .updated : .skipped
    }

    /// For tests.
    func policyCount() throws -> Int {
        try modelContext.fetchCount(FetchDescriptor<MerchantPolicy>())
    }

    // MARK: - Private

    private func fetch(_ id: UUID) throws -> Receipt? {
        var descriptor = FetchDescriptor<Receipt>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try modelContext.fetch(descriptor).first
    }

    private func existing(_ id: UUID) throws -> Receipt {
        guard let r = try fetch(id) else { throw ReceiptStoreError.notFound }
        return r
    }

    private func update(_ id: UUID, _ change: (Receipt) -> Void) throws {
        let r = try existing(id)
        change(r)
        r.modifiedAt = .now
        try save()
    }

    // MARK: Remembered store names

    /// Lowercased letters and digits only, so "Eksempelvej 1, 1000 København" and "EKSEMPELVEJ 1 1000 KØBENHAVN" match.
    static func addressKey(_ address: String?) -> String {
        String((address ?? "").lowercased().filter { $0.isLetter || $0.isNumber })
    }

    /// Receipts in `r`'s collection at `r`'s store address, `r` excluded. Empty without an address.
    private func receiptsAtAddress(of r: Receipt) throws -> [Receipt] {
        let key = Self.addressKey(r.merchantAddress)
        guard !key.isEmpty else { return [] }
        let collectionRaw = r.collectionIDRaw
        let id = r.id
        return try modelContext.fetch(FetchDescriptor<Receipt>(
            predicate: #Predicate { $0.collectionIDRaw == collectionRaw && $0.id != id && $0.merchantAddress != nil }))
            .filter { Self.addressKey($0.merchantAddress) == key }
    }

    /// The store name the user last typed on a receipt at `r`'s address, in `r`'s collection.
    /// Store names read from a logo are often wrong ("PJYSK" for JYSK); the address is
    /// printed in plain text and reads reliably, so it identifies the store.
    private func rememberedName(for r: Receipt) throws -> String? {
        try receiptsAtAddress(of: r)
            .filter { $0.userEditedFields.contains(ReceiptField.merchantName.rawValue) }
            .filter { !($0.merchantName ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .max { $0.modifiedAt < $1.modifiedAt }?
            .merchantName
    }

    /// Gives `name` to the other receipts at `r`'s address whose name the user hasn't typed,
    /// re-deriving their return-by. Bumps `modifiedAt` only on receipts it changed. Doesn't save.
    private func renameStoreAtAddress(of r: Receipt, to name: String) throws {
        let others = try receiptsAtAddress(of: r).filter {
            !$0.userEditedFields.contains(ReceiptField.merchantName.rawValue) && $0.merchantName != name
        }
        guard !others.isEmpty else { return }
        let policies = try policyModels()
        let now = Date.now
        for other in others {
            other.merchantName = name
            recomputeReturnBy(other, from: policies)
            other.modifiedAt = now
        }
    }

    private func policyModels() throws -> [MerchantPolicy] {
        try modelContext.fetch(FetchDescriptor<MerchantPolicy>())
    }

    /// After the merchant or purchase date changed: a return-by the user didn't set only
    /// ever comes from a policy, so re-derive it, or clear it (and `.open` back to `.none`)
    /// when no policy applies or there is no purchase date. A user-edited return-by and a
    /// `.returned`/`.kept` status are never touched.
    private func recomputeReturnBy(_ r: Receipt, from policies: [MerchantPolicy]) {
        guard r.returnStatus == .none || r.returnStatus == .open,
              !r.userEditedFields.contains(ReceiptField.returnByDate.rawValue)
        else { return }
        if r.purchaseDate != nil, let merchant = r.merchantName,
           let policy = ReturnWindow.bestPolicy(for: merchant, in: policies) {
            apply(days: policy.returnWindowDays, to: r)
        } else {
            if r.returnByDate != nil { r.returnByDate = nil }
            if r.returnStatus == .open { r.returnStatus = .none }
        }
    }

    /// Sets return-by = purchase date + `days` when the receipt has a purchase date,
    /// is open or untracked, and its return-by isn't user-edited. Untracked becomes open.
    /// Returns whether it changed anything. Assigns only values that differ: SwiftData counts
    /// setting an equal value as a change, which `save()` would announce.
    @discardableResult
    private func apply(days: Int, to r: Receipt) -> Bool {
        guard let purchase = r.purchaseDate,
              r.returnStatus == .none || r.returnStatus == .open,
              !r.userEditedFields.contains(ReceiptField.returnByDate.rawValue)
        else { return false }
        let returnBy = ReturnWindow.returnBy(purchase: purchase, windowDays: days, calendar: .current)
        var changed = false
        if r.returnByDate != returnBy {
            r.returnByDate = returnBy
            changed = true
        }
        if r.returnStatus == .none {
            r.returnStatus = .open
            changed = true
        }
        return changed
    }

    /// Saves, or discards the unsaved changes and rethrows, so a failed write never
    /// lingers in the context to be saved by a later call. A successful save is announced
    /// on `changes`; every write must go through here.
    private func save() throws {
        // Read before saving, which empties these lists.
        let deleted = Self.receiptIDs(in: modelContext.deletedModelsArray)
        let changed = Self.receiptIDs(in: modelContext.insertedModelsArray)
            .union(Self.receiptIDs(in: modelContext.changedModelsArray))
            .subtracting(deleted)
        do {
            try modelContext.save()
        } catch {
            modelContext.rollback()
            throw error
        }
        if !changed.isEmpty { changesContinuation.yield(.changed(changed)) }
        if !deleted.isEmpty { changesContinuation.yield(.deleted(deleted)) }
    }

    private static func receiptIDs(in models: [any PersistentModel]) -> Set<UUID> {
        Set(models.compactMap { ($0 as? Receipt)?.id })
    }
}
