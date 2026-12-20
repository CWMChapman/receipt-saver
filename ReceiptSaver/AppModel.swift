import CoreGraphics
import Foundation
import Observation
import OSLog
import SwiftData
import UserNotifications
import ReceiptCore
import ReceiptProcessing
import ReceiptReminders

/// App-wide state and the single entry point for writes from the UI.
/// Views read receipts with `@Query`; every change goes through `store`.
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

    var filter = ReceiptFilter()
    var selection: UUID?
    /// Task 14 presents the document scanner from this flag.
    var isScannerPresented = false
    /// Task 14 presents the file importer from this flag.
    var pendingImport = false
    /// The receipt awaiting delete confirmation; the root view shows the dialog.
    var pendingDeletion: UUID?
    /// A user-facing error message, shown in an alert and cleared when dismissed.
    var lastError: String?

    @ObservationIgnored private var reminderQueue: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var didRequestNotificationAuthorization = false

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

    /// Scan Receipt (toolbar, ⌘N). The Mac has no document camera, so it imports instead.
    func scanReceipt() {
        #if os(macOS)
        pendingImport = true
        #else
        isScannerPresented = true
        #endif
    }

    /// Import (toolbar, ⌘I).
    func importReceipts() {
        pendingImport = true
    }

    /// Saves the pages as a new personal receipt, selects it, then processes it in the
    /// background and schedules reminders (processing may set a return-by date).
    func ingest(pages: [CGImage]) async {
        let id: UUID
        do {
            id = try await store.createReceipt(pages: pages, collection: .personal)
        } catch {
            Self.logger.error("createReceipt failed: \(error, privacy: .public)")
            lastError = String(localized: "The receipt couldn't be saved.")
            return
        }
        selection = id
        let processor = processor
        Task {
            await processor.process(id)
            await self.rescheduleReminders(for: id)
        }
    }

    // MARK: - Delete

    /// Asks for confirmation (the root view shows the dialog).
    func requestDelete(_ id: UUID?) {
        pendingDeletion = id
    }

    func delete(_ id: UUID) async {
        do {
            try await store.delete(id)
        } catch {
            Self.logger.error("delete failed: \(error, privacy: .public)")
            lastError = String(localized: "The receipt couldn't be deleted.")
            return
        }
        if selection == id { selection = nil }
        await enqueueReminderWork(for: id) {
            await Self.makeScheduler().cancel(receiptID: id)
        }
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
