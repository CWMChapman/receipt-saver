import Foundation
import ReceiptCore

/// Which receipts get reminders when everything is rescheduled. iOS keeps at most 64
/// pending notifications per app, and each receipt takes up to two, so only the soonest
/// open returns are scheduled; the rest are picked up by a later reconcile.
public enum ReminderSelection {
    /// 25 receipts × 2 reminders, plus `WarrantyReminders.maxCount`, stay under the system's 64.
    public static let maxReceipts = 25

    /// The result of a reconcile's selection: the chosen ids and, when the cap was reached,
    /// the last (latest) receipt chosen. Per-receipt work compares fresh state against it.
    public struct Selection: Sendable, Equatable {
        public struct Cutoff: Sendable, Equatable {
            public let returnBy: Date
            public let id: UUID
        }

        public let ids: Set<UUID>
        /// The latest selected receipt when the selection is full; nil when there was room.
        public let cutoff: Cutoff?
    }

    /// The ids of open receipts whose day-of reminder (`hour`:00 on the return-by day) is
    /// still ahead of `now`, soonest return-by first, at most `limit` of them.
    public static func receiptsToRemind(
        _ receipts: [(id: UUID, returnBy: Date?, status: ReturnStatus)],
        now: Date, hour: Int = 9, calendar: Calendar, limit: Int = maxReceipts
    ) -> [UUID] {
        ranked(receipts, now: now, hour: hour, calendar: calendar, limit: limit).map(\.id)
    }

    /// `receiptsToRemind` plus the cutoff needed to judge receipts that change afterwards.
    public static func select(
        _ receipts: [(id: UUID, returnBy: Date?, status: ReturnStatus)],
        now: Date, hour: Int = 9, calendar: Calendar, limit: Int = maxReceipts
    ) -> Selection {
        let chosen = ranked(receipts, now: now, hour: hour, calendar: calendar, limit: limit)
        let cutoff = chosen.count >= max(0, limit)
            ? chosen.last.map { Selection.Cutoff(returnBy: $0.returnBy, id: $0.id) }
            : nil
        return Selection(ids: Set(chosen.map(\.id)), cutoff: cutoff)
    }

    /// Whether a receipt, in the state read when its queued reminder work runs, should have
    /// reminders. It must be open with a day-of reminder still ahead of `now`; then it is
    /// scheduled if it was selected, if the selection had room, or if it sorts before the
    /// cutoff. With no selection (no reconcile has run yet) a qualifying receipt is scheduled.
    public static func shouldSchedule(
        id: UUID, returnBy: Date?, status: ReturnStatus,
        in selection: Selection?, now: Date, hour: Int = 9, calendar: Calendar
    ) -> Bool {
        guard let returnBy, qualifies(status: status, returnBy: returnBy, now: now, hour: hour, calendar: calendar)
        else { return false }
        guard let selection, !selection.ids.contains(id), let cutoff = selection.cutoff else { return true }
        return sortsBefore((returnBy, id), (cutoff.returnBy, cutoff.id))
    }

    private static func ranked(
        _ receipts: [(id: UUID, returnBy: Date?, status: ReturnStatus)],
        now: Date, hour: Int, calendar: Calendar, limit: Int
    ) -> [(id: UUID, returnBy: Date)] {
        Array(receipts
            .compactMap { receipt -> (id: UUID, returnBy: Date)? in
                guard let returnBy = receipt.returnBy,
                      qualifies(status: receipt.status, returnBy: returnBy, now: now, hour: hour, calendar: calendar)
                else { return nil }
                return (receipt.id, returnBy)
            }
            .sorted { sortsBefore(($0.returnBy, $0.id), ($1.returnBy, $1.id)) }
            .prefix(max(0, limit)))
    }

    private static func qualifies(
        status: ReturnStatus, returnBy: Date, now: Date, hour: Int, calendar: Calendar
    ) -> Bool {
        guard status == .open,
              let lastFire = calendar.date(
                bySettingHour: hour, minute: 0, second: 0, of: calendar.startOfDay(for: returnBy))
        else { return false }
        return lastFire > now
    }

    private static func sortsBefore(_ a: (Date, UUID), _ b: (Date, UUID)) -> Bool {
        (a.0, a.1.uuidString) < (b.0, b.1.uuidString)
    }
}
