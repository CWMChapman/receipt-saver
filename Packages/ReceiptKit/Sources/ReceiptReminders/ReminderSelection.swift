import Foundation
import ReceiptCore

/// Which receipts get reminders when everything is rescheduled. iOS keeps at most 64
/// pending notifications per app, and each receipt takes up to two, so only the soonest
/// open returns are scheduled; the rest are picked up by a later reconcile.
public enum ReminderSelection {
    /// 30 receipts × 2 reminders = 60 pending, under the system's limit of 64.
    public static let maxReceipts = 30

    /// The ids of open receipts whose day-of reminder (`hour`:00 on the return-by day) is
    /// still ahead of `now`, soonest return-by first, at most `limit` of them.
    public static func receiptsToRemind(
        _ receipts: [(id: UUID, returnBy: Date?, status: ReturnStatus)],
        now: Date, hour: Int = 9, calendar: Calendar, limit: Int = maxReceipts
    ) -> [UUID] {
        receipts
            .compactMap { receipt -> (id: UUID, returnBy: Date)? in
                guard receipt.status == .open, let returnBy = receipt.returnBy,
                      let lastFire = calendar.date(
                        bySettingHour: hour, minute: 0, second: 0, of: calendar.startOfDay(for: returnBy)),
                      lastFire > now
                else { return nil }
                return (receipt.id, returnBy)
            }
            .sorted { ($0.returnBy, $0.id.uuidString) < ($1.returnBy, $1.id.uuidString) }
            .prefix(max(0, limit))
            .map(\.id)
    }
}
