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

    let modelContainer: ModelContainer
    let imageStore: ImageStore
    let store: ReceiptStore
    let processor: ReceiptProcessor
    let tags: TagLibrary
    /// Map previews of receipts' printed addresses, cached in Caches/MapSnapshots
    /// (the cache creates the folder on its first write).
    let mapSnapshots: MapSnapshotCache

    // One-shot requests from outside any window (notification tap, App Intents — Task 17).
    // The active window consumes each one and clears it, so only one window reacts.
    /// Show this receipt.
    var requestedSelection: UUID?
    /// Start a scan (the Mac imports instead).
    var scanRequested = false
    /// Open the file importer.
    var importRequested = false

    /// A user-facing error message, shown in an alert and cleared when dismissed.
    var lastError: String?

    @ObservationIgnored private var reminderQueue: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var didRequestNotificationAuthorization = false
    @ObservationIgnored private var leadDaysDebounce: Task<Void, Never>?

    private static let logger = Logger(subsystem: "ReceiptSaver", category: "AppModel")

    init(modelContainer: ModelContainer, imageStore: ImageStore, launchError: String? = nil) {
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
        self.lastError = launchError
    }

    /// Opens persistent storage. If that fails, falls back to in-memory storage and
    /// a temporary image folder so the app still runs, and tells the user nothing will be kept.
    private static func makeShared() -> AppModel {
        do {
            let container = try makeModelContainer(inMemory: false)
            let images = try ImageStore.appDefault()
            return AppModel(modelContainer: container, imageStore: images)
        } catch {
            logger.error("Persistent storage unavailable: \(error, privacy: .public)")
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

    /// Saves the pages as a new personal receipt, then processes it in the background and
    /// schedules reminders (processing may set a return-by date). Returns the new id so the
    /// window that started the capture can select it; nil if saving failed (`lastError` set).
    @discardableResult
    func ingest(pages: [CGImage]) async -> UUID? {
        let id: UUID
        do {
            id = try await store.createReceipt(pages: pages, collection: .personal)
        } catch {
            Self.logger.error("createReceipt failed: \(error, privacy: .public)")
            lastError = String(localized: "The receipt couldn't be saved.")
            return nil
        }
        let processor = processor
        Task {
            await processor.process(id)
            await self.rescheduleReminders(for: id)
        }
        return id
    }

    // MARK: - Delete

    /// Deletes the receipt and cancels its reminders. Returns false if the delete failed
    /// (`lastError` set). Windows clear their own selection.
    @discardableResult
    func delete(_ id: UUID) async -> Bool {
        do {
            try await store.delete(id)
        } catch {
            Self.logger.error("delete failed: \(error, privacy: .public)")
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
        try await store.allRecords().count { record in
            record.tagNames.contains { $0.caseInsensitiveCompare(name) == .orderedSame }
        }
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
        Task { await self.rescheduleAllReminders() }
        return summary
    }

    /// Created per use; it holds no state of its own.
    private var archiveService: ArchiveService {
        ArchiveService(store: store, images: imageStore)
    }

    // MARK: - Reminders

    /// Re-reads the receipt and replaces its pending reminders. Work for one receipt is
    /// serialized, so two calls for the same id never interleave.
    func rescheduleReminders(for id: UUID) async {
        let store = store
        await enqueueReminderWork(for: id) { [weak self] in
            let record: ReceiptRecord?
            do {
                record = try await store.snapshot(id)
            } catch {
                Self.logger.error("snapshot failed: \(error, privacy: .public)")
                return
            }
            let scheduler = Self.makeScheduler()
            guard let record else {
                await scheduler.cancel(receiptID: id)
                return
            }
            if record.returnByDate != nil, record.returnStatus == .open {
                await self?.requestNotificationAuthorizationIfNeeded()
            }
            await scheduler.reschedule(
                receiptID: id, merchant: record.merchantName, returnBy: record.returnByDate,
                status: record.returnStatus, now: .now)
        }
    }

    /// After a store's return window changed: `setReturnWindow` recomputes return-by on every
    /// receipt from that store (by normalized name, in any collection), so reschedule each of
    /// them. Receipts it left alone are rescheduled to the same reminders, which is harmless.
    func rescheduleReminders(forMerchant merchant: String) async {
        let key = MerchantNameNormalizer.normalize(merchant)
        guard !key.isEmpty else { return }
        let records: [ReceiptRecord]
        do {
            records = try await store.allRecords()
        } catch {
            Self.logger.error("allRecords failed: \(error, privacy: .public)")
            return
        }
        for record in records where MerchantNameNormalizer.normalize(record.merchantName ?? "") == key {
            await rescheduleReminders(for: record.id)
        }
    }

    /// Reschedules every receipt: an open one with a return-by date gets reminders for the
    /// current lead time; any other (no return-by, or not open) has its reminders cancelled,
    /// which covers an import replacing a receipt with a copy that no longer tracks a return.
    /// Used after the lead time changes and after an import. Stops early if its task is
    /// cancelled (a newer debounced pass supersedes it).
    func rescheduleAllReminders() async {
        let records: [ReceiptRecord]
        do {
            records = try await store.allRecords()
        } catch {
            Self.logger.error("allRecords failed: \(error, privacy: .public)")
            return
        }
        for record in records {
            guard !Task.isCancelled else { return }
            await rescheduleReminders(for: record.id)
        }
    }

    /// Call when the reminder lead time changes. Reschedules everything 0.5 s after the
    /// last change, so stepping through several values reschedules once. Lives here rather
    /// than in Settings so closing Settings right away doesn't lose it.
    func reminderLeadDaysChanged() {
        leadDaysDebounce?.cancel()
        leadDaysDebounce = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(500))
            } catch {
                return
            }
            await self?.rescheduleAllReminders()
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
            hour: 9,
            calendar: .autoupdatingCurrent)
    }

    /// Asked once, the first time a receipt has a return-by date (never at launch).
    private func requestNotificationAuthorizationIfNeeded() async {
        guard !didRequestNotificationAuthorization else { return }
        didRequestNotificationAuthorization = true
        do {
            _ = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        } catch {
            Self.logger.error("Notification authorization failed: \(error, privacy: .public)")
        }
    }
}
