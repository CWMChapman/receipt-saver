import Foundation
import OSLog
import ReceiptCore
import ReceiptGlance
import WidgetKit

/// Keeps the summary the Return Soon widget reads up to date, and redraws the widget when it
/// changes. Failures are logged and left for the next update; the user never sees one.
@MainActor
final class WidgetUpdater {
    private let store: ReceiptStore
    private var pending: Task<Void, Never>?
    /// Redraw at the next update even if the summary is the same.
    private var mustReload = false

    private static let logger = Logger(subsystem: "ReceiptSaver", category: "Widget")

    init(store: ReceiptStore) {
        self.store = store
    }

    /// Updates shortly, once a burst of changes is over. `reloading` redraws the widget even if
    /// nothing changed, which repairs countdowns planned in another time zone.
    func update(reloading: Bool = false) {
        if reloading { mustReload = true }
        pending?.cancel()
        pending = Task {
            do {
                try await Task.sleep(for: .milliseconds(300))
                let snapshot = try await store.returnsSnapshot(now: .now, calendar: .current)
                // A newer update may have started meanwhile. From here on nothing waits, so
                // an older summary can't be written over a newer one.
                try Task.checkCancellation()
                guard let url = GlanceStorage.snapshotURL else {
                    Self.logger.error("No App Group; the widget can't be updated")
                    return
                }
                if try snapshot.save(to: url) || mustReload {
                    mustReload = false
                    WidgetCenter.shared.reloadTimelines(ofKind: GlanceStorage.returnSoonKind)
                }
            } catch is CancellationError {
            } catch {
                Self.logger.error("Updating the widget failed: \(error, privacy: .private)")
            }
        }
    }
}
