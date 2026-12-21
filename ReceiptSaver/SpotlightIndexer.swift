import AppIntents
import CoreSpotlight
import Foundation
import OSLog
import ReceiptCore

/// Keeps the system's search index in step with the receipts. Follows `ReceiptStore.changes`,
/// and now and then re-indexes everything, which repairs whatever was missed (a crash, a
/// cleared index). Failures are logged and left for the next full pass; the user never sees one.
///
/// Everything that touches the index or the state file is a job on one queue, and a job runs to
/// its end before the next starts (the main actor alone wouldn't do: other work runs at every
/// `await`). An indexing job reads its receipts from the store itself, so a receipt deleted
/// before that read isn't indexed, and one deleted after it has its removal waiting behind.
@MainActor
final class SpotlightIndexer {
    private let store: ReceiptStore
    private let stateURL: URL
    /// Not `Sendable`, but only ever used by one job at a time.
    private nonisolated(unsafe) let index: CSSearchableIndex

    /// Every receipt that may be in the index. An id goes in before it is indexed and out only
    /// once it is deleted there, so a crash can leave one too many but never one too few.
    private var indexedIDs: Set<UUID> = []
    /// There was no usable state file, so the index may hold entries nobody knows about. Until
    /// a full pass has emptied it, no state file is written: one would hide this next launch.
    private var needsReset: Bool

    private var lastJob: Task<Void, Never>?
    private var listener: Task<Void, Never>?
    private var pendingChanges: Set<UUID> = []
    private var pendingFlush: Task<Void, Never>?

    private static let batchSize = 100
    private static let logger = Logger(subsystem: "ReceiptSaver", category: "Spotlight")

    init(store: ReceiptStore, stateURL: URL, index: CSSearchableIndex = .default()) {
        self.store = store
        self.stateURL = stateURL
        self.index = index
        if let data = try? Data(contentsOf: stateURL),
           let ids = try? JSONDecoder().decode(Set<UUID>.self, from: data) {
            indexedIDs = ids
            needsReset = false
        } else {
            needsReset = true
        }
    }

    /// Starts following the store's changes, those since launch included. Later calls do nothing.
    func start() {
        guard listener == nil else { return }
        listener = Task { [weak self, changes = store.changes] in
            for await change in changes {
                self?.receive(change)
            }
        }
    }

    /// Indexes every receipt again and removes entries whose receipt is gone. Goes through the
    /// queue one batch at a time, so changes made meanwhile get their turn in between.
    func runFullPass() async {
        if needsReset {
            await enqueue(priority: .utility) { await self.reset() }.value
        }
        let ids: [UUID]
        do {
            ids = Array(try await store.allReceiptIDs())
        } catch {
            Self.logger.error("allReceiptIDs failed: \(error, privacy: .private)")
            return
        }
        for batch in Self.batches(ids) {
            await enqueue(priority: .utility) { await self.reindex(batch) }.value
        }
        await enqueue(priority: .utility) { await self.removeOrphans() }.value
    }

    // MARK: - Changes

    private func receive(_ change: ReceiptChange) {
        switch change {
        case .changed(let ids):
            pendingChanges.formUnion(ids)
            pendingFlush?.cancel()
            pendingFlush = Task {
                // Saving, reading and editing a receipt come in bursts.
                do {
                    try await Task.sleep(for: .milliseconds(500))
                } catch {
                    return
                }
                flush()
            }
        case .deleted(let ids):
            pendingChanges.subtract(ids)
            enqueue { await self.remove(ids) }
        }
    }

    private func flush() {
        let ids = Array(pendingChanges)
        pendingChanges = []
        for batch in Self.batches(ids) {
            enqueue { await self.reindex(batch) }
        }
    }

    // MARK: - Jobs (call only from the queue)

    /// Runs `job` once every job queued before it has finished.
    @discardableResult
    private func enqueue(
        priority: TaskPriority? = nil, _ job: @escaping @MainActor () async -> Void
    ) -> Task<Void, Never> {
        let previous = lastJob
        let task = Task(priority: priority) {
            await previous?.value
            await job()
        }
        lastJob = task
        return task
    }

    private func reset() async {
        do {
            try await index.deleteAppEntities(ofType: ReceiptEntity.self)
        } catch {
            Self.logger.error("Emptying the index failed: \(error, privacy: .private)")
            return
        }
        indexedIDs = []
        needsReset = false
        saveState()
    }

    /// Indexes these receipts as they are now; those that no longer exist are removed.
    private func reindex(_ ids: [UUID]) async {
        do {
            let records = try await store.records(for: ids)
            let found = Set(records.map(\.id))
            if !found.isSubset(of: indexedIDs) {
                indexedIDs.formUnion(found)
                saveState()
            }
            if !records.isEmpty {
                try await index.indexAppEntities(records.map(ReceiptEntity.init))
            }
            let missing = Set(ids).subtracting(found)
            if !missing.isEmpty { await remove(missing) }
        } catch {
            Self.logger.error("Indexing \(ids.count) receipts failed: \(error, privacy: .private)")
        }
    }

    private func remove(_ ids: Set<UUID>) async {
        do {
            try await index.deleteAppEntities(identifiedBy: Array(ids), ofType: ReceiptEntity.self)
        } catch {
            Self.logger.error("Removing \(ids.count) receipts failed: \(error, privacy: .private)")
            return
        }
        guard !indexedIDs.isDisjoint(with: ids) else { return }
        indexedIDs.subtract(ids)
        saveState()
    }

    private func removeOrphans() async {
        do {
            let orphans = indexedIDs.subtracting(try await store.allReceiptIDs())
            if !orphans.isEmpty { await remove(orphans) }
        } catch {
            Self.logger.error("allReceiptIDs failed: \(error, privacy: .private)")
        }
    }

    private func saveState() {
        guard !needsReset else { return }
        do {
            try JSONEncoder().encode(indexedIDs).write(to: stateURL, options: .atomic)
        } catch {
            Self.logger.error("Saving the state file failed: \(error, privacy: .private)")
        }
    }

    private static func batches(_ ids: [UUID]) -> [[UUID]] {
        stride(from: 0, to: ids.count, by: batchSize).map {
            Array(ids[$0..<min($0 + batchSize, ids.count)])
        }
    }
}
