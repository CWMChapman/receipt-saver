import CoreGraphics
import Foundation
import Observation
import OSLog
import SwiftData
import UserNotifications
import ReceiptArchive
import ReceiptCore
import ReceiptProcessing
import ReceiptReminders

/// Shared services and the single entry point for writes from the UI.
/// Views read receipts with `@Query`; every change goes through `store`.
/// Per-window UI state (filter, selection, presentation) lives in `WindowState`.
@MainActor
@Observable
final class AppModel {
    /// The one instance. The App, its commands and (later) App Intents all use it.
    static let shared = AppModel.makeShared()

    /// UserDefaults key for the reminder lead time in days (Settings, Task 16).
    static let reminderLeadDaysKey = "reminderLeadDays"
    static let defaultReminderLeadDays = 3
    /// UserDefaults key for the collection new receipts go to (Settings), a `CollectionID` raw value.
    static let defaultCollectionKey = "defaultCollection"
    /// UserDefaults key for the currency of new receipts that don't show one (Settings), an ISO code.
    static let defaultCurrencyKey = "defaultCurrency"

    let modelContainer: ModelContainer
    let imageStore: ImageStore
    let store: ReceiptStore
    let processor: ReceiptProcessor
    let tags: TagLibrary
    /// Map previews of receipts' printed addresses, cached in Caches/MapSnapshots
    /// (the cache creates the folder on its first write).
    let mapSnapshots: MapSnapshotCache
    /// Nil when nothing should reach the system's search: previews and temporary storage.
    @ObservationIgnored private let spotlight: SpotlightIndexer?
    /// Nil in the same cases.
    @ObservationIgnored private let widgets: WidgetUpdater?
    @ObservationIgnored private var changeListener: Task<Void, Never>?
    @ObservationIgnored var isImportingSharedFiles = false
    /// When the last full Spotlight pass was started; nil until the first since launch.
    @ObservationIgnored private var lastSpotlightPass: Date?
    @ObservationIgnored private var dayChanges: Task<Void, Never>?

    // One-shot requests from outside any window (notification tap, App Intents — Task 17).
    // The active window consumes each one and clears it, so only one window reacts.
    /// Show this receipt.
    var requestedSelection: UUID?
    /// Show the whole list, searched for this text (empty shows everything).
    var requestedSearch: String?
    /// Start a scan (the Mac imports instead).
    var scanRequested = false
    /// Open the file importer.
    var importRequested = false
    /// Whether any request is still waiting for a window to take it.
    var hasPendingRequest: Bool {
        requestedSelection != nil || requestedSearch != nil || scanRequested || importRequested
    }

    /// A user-facing error message, shown in an alert and cleared when dismissed.
    var lastError: String?

    @ObservationIgnored private var reminderQueue: [UUID: Task<Void, Never>] = [:]
    /// The latest reconcile's capped selection; nil until the first reconcile runs.
    @ObservationIgnored private var reminderSelection: ReminderSelection.Selection?
    @ObservationIgnored private var didRequestNotificationAuthorization = false
    @ObservationIgnored private var reconcileDebounce: Task<Void, Never>?
    @ObservationIgnored private var warrantyReminders: Task<Void, Never>?
    @ObservationIgnored private var didScheduleLaunchReconcile = false

    // The processing queue: one receipt at a time, first in first out.
    @ObservationIgnored private var processingQueue: [UUID] = []
    /// Queued or being processed right now; enqueuing one of these again does nothing.
    /// Observed, so views can show that a receipt is still being read.
    private var processingIDs: Set<UUID> = []
    @ObservationIgnored private var processingWorker: Task<Void, Never>?
    /// Receipts the unfinished-processing sweep has already queued since launch.
    @ObservationIgnored private var sweptIDs: Set<UUID> = []

    private static let logger = Logger(subsystem: "ReceiptSaver", category: "AppModel")
    /// Reminders come at 09:00 local time.
    private static let reminderHour = 9

    init(
        modelContainer: ModelContainer, imageStore: ImageStore, launchError: String? = nil,
        sharesWithSystem: Bool = false
    ) {
        self.modelContainer = modelContainer
        self.imageStore = imageStore
        let store = ReceiptStore(modelContainer: modelContainer, imageStore: imageStore)
        self.store = store
        self.processor = ReceiptProcessor(
            store: store,
            images: imageStore,
            recognizer: TextRecognizer(),
            extractor: ChainedExtractor(primary: ModelExtractor(), fallback: HeuristicExtractor()),
            geocoder: MapKitGeocoder())
        self.tags = TagLibrary(defaults: .standard)
        self.mapSnapshots = MapSnapshotCache(directory: URL.cachesDirectory
            .appendingPathComponent("MapSnapshots", isDirectory: true))
        self.spotlight = sharesWithSystem
            ? SpotlightIndexer(
                store: store,
                stateURL: URL.applicationSupportDirectory.appendingPathComponent("SpotlightIndexedIDs.json"))
            : nil
        self.widgets = sharesWithSystem ? WidgetUpdater(store: store) : nil
        self.lastError = launchError
    }

    /// Opens persistent storage. If that fails, falls back to in-memory storage and
    /// a temporary image folder so the app still runs, and tells the user nothing will be kept.
    private static func makeShared() -> AppModel {
        do {
            let container = try makeModelContainer(inMemory: false)
            let images = try ImageStore.appDefault()
            return AppModel(modelContainer: container, imageStore: images, sharesWithSystem: true)
        } catch {
            logger.error("Persistent storage unavailable: \(error, privacy: .private)")
            let images = ImageStore(root: FileManager.default.temporaryDirectory
                .appendingPathComponent("Receipts-\(UUID().uuidString)", isDirectory: true))
            let container: ModelContainer
            do {
                container = try makeModelContainer(inMemory: true)
            } catch {
                fatalError("Couldn't create even an in-memory model container: \(error)")
            }
            return AppModel(
                modelContainer: container, imageStore: images,
                launchError: String(localized: "Receipt Saver couldn't open its storage. Receipts you add now won't be kept after you quit."))
        }
    }

    // MARK: - Capture

    /// Saves the pages as a new receipt in the default collection and currency (Settings), then queues it
    /// for processing, which also schedules its reminders (processing may set a return-by
    /// date). Returns the new id so the window that started the capture can select it; nil
    /// if saving failed (`lastError` set).
    @discardableResult
    func ingest(pages: [CGImage]) async -> UUID? {
        let id: UUID
        do {
            id = try await store.createReceipt(
                pages: pages, collection: Self.defaultCollection(), currencyCode: Self.defaultCurrency())
        } catch {
            Self.logger.error("createReceipt failed: \(error, privacy: .private)")
            lastError = String(localized: "The receipt couldn't be saved.")
            return nil
        }
        enqueueProcessing(id)
        return id
    }

    /// The collection chosen in Settings, or Mine if none (or an unknown one) is stored.
    static func defaultCollection(defaults: UserDefaults = .standard) -> CollectionID {
        defaults.string(forKey: defaultCollectionKey).flatMap(CollectionID.init(rawValue:)) ?? .personal
    }

    /// The currency chosen in Settings, or the region's if none is.
    static func defaultCurrency(defaults: UserDefaults = .standard) -> String {
        defaults.string(forKey: defaultCurrencyKey) ?? regionCurrency
    }

    static var regionCurrency: String { Locale.current.currency?.identifier ?? "USD" }

    // MARK: - Processing

    /// Whether the receipt is queued or being processed right now.
    func isProcessing(_ id: UUID) -> Bool {
        processingIDs.contains(id)
    }

    /// Queues the receipt for processing (text, fields, barcodes, location), after which its
    /// reminders are rescheduled. Receipts are processed one at a time, in order. Does
    /// nothing if it is already queued or being processed. Fields the user edited are never
    /// overwritten, so this is also "Read Receipt Again".
    func enqueueProcessing(_ id: UUID) {
        guard processingIDs.insert(id).inserted else { return }
        processingQueue.append(id)
        guard processingWorker == nil else { return }
        // Runs on the main actor between awaits, so the empty check and clearing the worker
        // can't interleave with an enqueue.
        processingWorker = Task {
            while !processingQueue.isEmpty {
                let next = processingQueue.removeFirst()
                await processor.process(next)
                processingIDs.remove(next)
                await rescheduleReminders(for: next)
            }
            processingWorker = nil
        }
    }

    /// Queues every receipt whose processing never finished (e.g. the app was quit
    /// mid-way, or text recognition failed), oldest first. Each receipt is queued by this
    /// sweep once per launch: one whose pages can't be read would otherwise be processed
    /// again every time the app came to the front. "Read Receipt Again" still works.
    func processUnfinishedReceipts() async {
        let ids: [UUID]
        do {
            ids = try await store.unprocessedReceiptIDs()
        } catch {
            Self.logger.error("unprocessedReceiptIDs failed: \(error, privacy: .private)")
            return
        }
        for id in ids where sweptIDs.insert(id).inserted {
            enqueueProcessing(id)
        }
    }

    /// Call at launch and whenever the app becomes active: sweeps for unfinished
    /// processing, and the first time also reconciles all reminders a little later, off
    /// the launch path (without asking for notification permission). Also keeps Spotlight going.
    func appBecameActive() {
        followChanges()
        updateSpotlight()
        widgets?.update(reloading: true)
        // Not into temporary storage, where they would be lost.
        if widgets != nil { Task { await importSharedFiles() } }
        Task {
            await processUnfinishedReceipts()
            guard !didScheduleLaunchReconcile else { return }
            didScheduleLaunchReconcile = true
            scheduleReminderReconcile(after: .seconds(2), requestingAuthorization: false)
            updateWarrantyReminders(after: .seconds(2))
        }
    }

    /// Passes the store's changes, those since launch included, to Spotlight and the widget.
    /// Both go through here because the stream allows only one reader. Later calls do nothing.
    private func followChanges() {
        guard changeListener == nil, spotlight != nil || widgets != nil else { return }
        changeListener = Task { [weak self, changes = store.changes] in
            for await change in changes {
                self?.spotlight?.receive(change)
                self?.widgets?.update()
                self?.updateWarrantyReminders(after: .seconds(1))
            }
        }
    }

    /// Re-indexes everything shortly after
    /// launch and whenever a new day starts (a "Return by" line whose date has
    /// passed goes away).
    private func updateSpotlight() {
        guard let spotlight else { return }
        if dayChanges == nil {
            // A Mac window stays active for days, so no activation marks the new day.
            dayChanges = Task { [weak self] in
                for await _ in NotificationCenter.default.notifications(named: .NSCalendarDayChanged).map({ _ in () }) {
                    self?.updateSpotlight()
                }
            }
        }
        if let last = lastSpotlightPass, Calendar.current.isDateInToday(last) { return }
        lastSpotlightPass = .now
        Task(priority: .utility) {
            try? await Task.sleep(for: .seconds(3))
            await spotlight.runFullPass()
        }
    }

    // MARK: - Delete

    /// Deletes the receipt and cancels its reminders. Returns false if the delete failed
    /// (`lastError` set). Windows clear their own selection.
    @discardableResult
    func delete(_ id: UUID) async -> Bool {
        do {
            try await store.delete(id)
        } catch {
            Self.logger.error("delete failed: \(error, privacy: .private)")
            lastError = String(localized: "The receipt couldn't be deleted.")
            return false
        }
        await enqueueReminderWork(for: id) {
            await Self.makeScheduler().cancel(receiptID: id)
        }
        return true
    }

    // MARK: - Tags (Settings)

    /// Renames the tag on every receipt, then in the library (receipts first, so a failed
    /// write leaves both unchanged). Callers check the name first (`tagNameProblem`).
    func renameTag(_ old: String, to newName: String) async throws {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        try await store.renameTag(old, to: name)
        tags.rename(old, to: name)
    }

    /// Removes the tag from every receipt, then from the library.
    func removeTag(_ name: String) async throws {
        try await store.removeTag(name)
        tags.remove(name)
    }

    /// How many receipts carry the tag (ignoring case, like the tag filter).
    func receiptCount(taggedWith name: String) async throws -> Int {
        try await store.receiptCount(taggedWith: name)
    }

    /// Why `name` can't be used for a new tag, or for renaming `renaming`; nil if it can.
    func tagNameProblem(_ name: String, renaming: String? = nil) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return String(localized: "Enter a name for the tag.") }
        let clash = tags.tags.first { $0.name.caseInsensitiveCompare(trimmed) == .orderedSame }
        if let clash, renaming.map({ clash.name.caseInsensitiveCompare($0) != .orderedSame }) ?? true {
            return String(localized: "A tag named “\(clash.name)” already exists.")
        }
        return nil
    }

    // MARK: - Export / import (Settings)

    /// Exports everything into a new folder inside `parent` (a folder the user picked, so
    /// security-scoped). The copying runs off the main actor. Returns the new folder.
    func exportAll(to parent: URL) async throws -> URL {
        let accessing = parent.startAccessingSecurityScopedResource()
        defer {
            if accessing { parent.stopAccessingSecurityScopedResource() }
        }
        return try await archiveService.export(to: parent, tags: tags.tags)
    }

    /// The years that have receipts, newest first.
    func exportableYears() async -> [Int] {
        (try? await archiveService.years(calendar: .gregorianCurrent)) ?? []
    }

    /// Writes one year's receipts as PDFs with a summary, for taxes or an HSA. `tag` nil means all.
    func exportYear(_ year: Int, tag: String?, to parent: URL) async throws -> YearExportResult {
        let accessing = parent.startAccessingSecurityScopedResource()
        defer {
            if accessing { parent.stopAccessingSecurityScopedResource() }
        }
        let name = tag.map { String(localized: "\($0) Receipts \(String(year))") }
            ?? String(localized: "Receipts \(String(year))")
        return try await archiveService.exportYear(
            year, tag: tag, named: name, to: parent, calendar: .gregorianCurrent)
    }

    /// Imports an export folder the user picked. The archive's tags are added to the library
    /// if missing (existing ones keep their color), and reminders are rescheduled in the
    /// background so the summary can show at once.
    func importArchive(at folder: URL) async throws -> ImportSummary {
        let accessing = folder.startAccessingSecurityScopedResource()
        defer {
            if accessing { folder.stopAccessingSecurityScopedResource() }
        }
        let summary = try await archiveService.importArchive(at: folder)
        for tag in summary.tags {
            tags.add(tag)
        }
        Task {
            await self.rescheduleAllReminders()
            guard let warranties = try? await self.store.warranties(),
                  warranties.contains(where: { $0.until > .now })
            else { return }
            await self.requestNotificationAuthorizationIfNeeded()
            self.updateWarrantyReminders(after: .zero)
        }
        return summary
    }

    /// Created per use; it holds no state of its own.
    private var archiveService: ArchiveService {
        ArchiveService(store: store, images: imageStore)
    }

    // MARK: - Reminders

    /// Re-reads the receipt and replaces its pending reminders. Work for one receipt is
    /// serialized, so two calls for the same id never interleave. The decision is made inside
    /// the queued work from the receipt's state at that moment, checked against the latest
    /// reconcile's capped selection (`ReminderSelection.shouldSchedule`): a receipt that no
    /// longer tracks an open future return, or that would push past the cap, is cancelled;
    /// anything else is scheduled. With `requestingAuthorization` false it never asks for
    /// notification permission.
    func rescheduleReminders(for id: UUID, requestingAuthorization: Bool = true) async {
        let store = store
        await enqueueReminderWork(for: id) { [weak self] in
            let record: ReceiptRecord?
            do {
                record = try await store.snapshot(id)
            } catch {
                Self.logger.error("snapshot failed: \(error, privacy: .private)")
                return
            }
            let scheduler = Self.makeScheduler()
            let now = Date.now
            guard let record,
                  ReminderSelection.shouldSchedule(
                    id: id, returnBy: record.returnByDate, status: record.returnStatus,
                    in: self?.reminderSelection, now: now, hour: Self.reminderHour,
                    calendar: .autoupdatingCurrent)
            else {
                await scheduler.cancel(receiptID: id)
                return
            }
            if requestingAuthorization {
                await self?.requestNotificationAuthorizationIfNeeded()
            }
            await scheduler.reschedule(
                receiptID: id, merchant: record.merchantName, returnBy: record.returnByDate,
                status: record.returnStatus, now: now)
        }
    }

    /// After a store's return window changed: `setReturnWindow` recomputes return-by on every
    /// receipt from that store (by normalized name, in any collection), so reschedule each of
    /// them. Receipts it left alone are rescheduled to the same reminders, which is harmless.
    func rescheduleReminders(forMerchant merchant: String) async {
        let key = MerchantNameNormalizer.normalize(merchant)
        guard !key.isEmpty else { return }
        let ids: [UUID]
        do {
            ids = try await store.receiptIDs(forMerchantKey: key)
        } catch {
            Self.logger.error("receiptIDs(forMerchantKey:) failed: \(error, privacy: .private)")
            return
        }
        for id in ids {
            await rescheduleReminders(for: id)
        }
    }

    /// Reconciles every receipt's reminders. The soonest open returns, up to
    /// `ReminderSelection.maxReceipts` (2 reminders each, keeping under the system's 64
    /// pending notifications), get reminders for the current lead time; every other receipt
    /// has its reminders cancelled, which also covers an import replacing a receipt with a
    /// copy that no longer tracks a return. Receipts left out are picked up by a later
    /// reconcile once sooner ones pass. Used at launch, after the lead time changes and after
    /// an import. Stops early if its task is cancelled (a newer debounced pass supersedes it).
    ///
    /// The selection comes from one snapshot, but nothing here acts on that snapshot: it is
    /// stored as `reminderSelection`, and each receipt's queued work re-reads the receipt and
    /// decides against it. So a receipt the processing queue finishes (and schedules) while
    /// this pass runs is not cancelled by a stale "no return-by" view of it.
    ///
    /// Only receipts that could need a change are visited: those with reminders pending (read
    /// from the system once) and those selected. Any other receipt has no reminders and gets
    /// none, so it is skipped; if it changes later, that change reschedules it. A pending
    /// reminder whose receipt is gone is cancelled too.
    func rescheduleAllReminders(requestingAuthorization: Bool = true) async {
        let states: [ReturnState]
        do {
            states = try await store.returnStates()
        } catch {
            Self.logger.error("returnStates failed: \(error, privacy: .private)")
            return
        }
        let selection = ReminderSelection.select(
            states.map { ($0.id, $0.returnByDate, $0.returnStatus) },
            now: .now, hour: Self.reminderHour, calendar: .autoupdatingCurrent)
        reminderSelection = selection
        // Work already queued may have decided against the previous selection; once it has
        // finished, whatever it scheduled shows up as pending below.
        for task in Array(reminderQueue.values) {
            await task.value
        }
        guard !Task.isCancelled else { return }
        let pending = await Self.makeScheduler().receiptIDsWithPendingReminders()
        // Cancellations first, so the pending count never passes the cap on the way.
        for id in Array(pending.subtracting(selection.ids)) + Array(selection.ids) {
            guard !Task.isCancelled else { return }
            await rescheduleReminders(for: id, requestingAuthorization: requestingAuthorization)
        }
    }

    /// Sets or removes a receipt's warranty. The change itself updates the reminders.
    func setWarranty(until: Date?, on id: UUID) async {
        do {
            try await store.setWarranty(until: until, on: id)
        } catch ReceiptStoreError.notFound {
            return // Deleted meanwhile.
        } catch {
            Self.logger.error("setWarranty failed: \(error, privacy: .private)")
            lastError = String(localized: "The warranty couldn't be saved.")
            return
        }
        guard until != nil else { return }
        await requestNotificationAuthorizationIfNeeded()
        // The pass the change set off may have run before the user answered.
        updateWarrantyReminders(after: .zero)
    }

    /// Brings the warranty reminders up to date with every receipt, `delay` after the last
    /// call. One pass at a time: a newer one waits for one that has already begun.
    private func updateWarrantyReminders(after delay: Duration) {
        let previous = warrantyReminders
        previous?.cancel()
        warrantyReminders = Task { [store] in
            await previous?.value
            guard (try? await Task.sleep(for: delay)) != nil,
                  let warranties = try? await store.warranties()
            else { return }
            await WarrantyReminders(
                center: UNUserNotificationCenter.current(), hour: Self.reminderHour, calendar: .autoupdatingCurrent
            ).replaceAll(with: warranties, now: .now)
        }
    }

    /// Call when the reminder lead time changes. Reschedules everything 0.5 s after the
    /// last change, so stepping through several values reschedules once. Lives here rather
    /// than in Settings so closing Settings right away doesn't lose it.
    func reminderLeadDaysChanged() {
        scheduleReminderReconcile(after: .milliseconds(500), requestingAuthorization: true)
    }

    /// Runs `rescheduleAllReminders` after `delay`, replacing any pass still waiting.
    private func scheduleReminderReconcile(after delay: Duration, requestingAuthorization: Bool) {
        reconcileDebounce?.cancel()
        reconcileDebounce = Task { [weak self] in
            do {
                try await Task.sleep(for: delay)
            } catch {
                return
            }
            await self?.rescheduleAllReminders(requestingAuthorization: requestingAuthorization)
        }
    }

    /// Chains `work` after any reminder work already queued for `id` and waits for it.
    private func enqueueReminderWork(for id: UUID, _ work: @escaping @MainActor () async -> Void) async {
        let previous = reminderQueue[id]
        let task = Task {
            await previous?.value
            await work()
        }
        reminderQueue[id] = task
        await task.value
        if reminderQueue[id] == task { reminderQueue[id] = nil }
    }

    /// Built per call so time-zone and lead-time changes take effect.
    private static func makeScheduler() -> ReminderScheduler {
        let stored = UserDefaults.standard.object(forKey: reminderLeadDaysKey) as? Int
        return ReminderScheduler(
            center: UNUserNotificationCenter.current(),
            leadDays: stored ?? defaultReminderLeadDays,
            hour: reminderHour,
            calendar: .autoupdatingCurrent)
    }

    /// Asked once, the first time a receipt has a return-by date (never at launch).
    private func requestNotificationAuthorizationIfNeeded() async {
        guard !didRequestNotificationAuthorization else { return }
        didRequestNotificationAuthorization = true
        do {
            _ = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        } catch {
            Self.logger.error("Notification authorization failed: \(error, privacy: .private)")
        }
    }
}

private extension Calendar {
    /// Tax years are Gregorian whatever calendar the device shows.
    static var gregorianCurrent: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }
}
