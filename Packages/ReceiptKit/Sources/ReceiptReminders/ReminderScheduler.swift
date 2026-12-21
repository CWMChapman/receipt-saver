import Foundation
import UserNotifications
import ReceiptCore

/// The slice of `UNUserNotificationCenter` the scheduler needs, so tests can fake it.
public protocol NotificationCenterProtocol: Sendable {
    func add(_ request: sending UNNotificationRequest) async throws
    func removePendingNotificationRequests(withIdentifiers identifiers: [String]) async
    func pendingNotificationRequestIdentifiers() async -> [String]
}

extension UNUserNotificationCenter: NotificationCenterProtocol {
    // `add(_:)` and `removePendingNotificationRequests(withIdentifiers:)` already
    // satisfy the protocol requirements.
    public func pendingNotificationRequestIdentifiers() async -> [String] {
        await pendingNotificationRequests().map(\.identifier)
    }
}

/// Schedules the "return window closing" reminders: `leadDays` before the
/// return-by day and on the day itself, both at `hour`:00 local time.
public struct ReminderScheduler: Sendable {
    private let center: any NotificationCenterProtocol
    private let leadDays: Int
    private let hour: Int
    private let calendar: Calendar

    public init(
        center: any NotificationCenterProtocol,
        leadDays: Int = 3,
        hour: Int = 9,
        calendar: Calendar = .current
    ) {
        self.center = center
        self.leadDays = max(0, leadDays)
        self.hour = hour
        self.calendar = calendar
    }

    static func identifiers(for receiptID: UUID) -> (early: String, dayOf: String) {
        ("return-\(receiptID)-early", "return-\(receiptID)-dayof")
    }

    /// The receipt a reminder identifier made by `identifiers(for:)` belongs to; nil for any other string.
    static func receiptID(fromIdentifier identifier: String) -> UUID? {
        let prefix = "return-"
        guard identifier.hasPrefix(prefix) else { return nil }
        for suffix in ["-early", "-dayof"] where identifier.hasSuffix(suffix) {
            return UUID(uuidString: String(identifier.dropFirst(prefix.count).dropLast(suffix.count)))
        }
        return nil
    }

    /// The receipts with at least one reminder pending, read in one call to the center.
    public func receiptIDsWithPendingReminders() async -> Set<UUID> {
        Set(await center.pendingNotificationRequestIdentifiers().compactMap(Self.receiptID(fromIdentifier:)))
    }

    /// Replaces any pending reminders for the receipt. Only an open return with
    /// a return-by date gets reminders, and never for a time already past.
    public func reschedule(
        receiptID: UUID, merchant: String?, returnBy: Date?, status: ReturnStatus, now: Date
    ) async {
        await cancel(receiptID: receiptID)
        guard status == .open, let returnBy else { return }

        // Return-by is stored as 23:59:59 on the last day; work from its calendar day.
        let lastDay = calendar.startOfDay(for: returnBy)
        let ids = Self.identifiers(for: receiptID)

        if leadDays > 0,
           let earlyDay = calendar.date(byAdding: .day, value: -leadDays, to: lastDay) {
            await schedule(
                id: ids.early, day: earlyDay, now: now, receiptID: receiptID,
                title: String(localized: "reminder.early.title", bundle: .module),
                body: earlyBody(merchant: merchant))
        }
        await schedule(
            id: ids.dayOf, day: lastDay, now: now, receiptID: receiptID,
            title: String(localized: "reminder.dayof.title", bundle: .module),
            body: dayOfBody(merchant: merchant))
    }

    public func cancel(receiptID: UUID) async {
        let ids = Self.identifiers(for: receiptID)
        await center.removePendingNotificationRequests(withIdentifiers: [ids.early, ids.dayOf])
    }

    private func schedule(
        id: String, day: Date, now: Date, receiptID: UUID, title: String, body: String
    ) async {
        guard let fireDate = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day),
              fireDate > now else { return }

        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.userInfo = ["receiptID": receiptID.uuidString]

        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fireDate)
        let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
        let request = UNNotificationRequest(identifier: id, content: content, trigger: trigger)
        // Reminders are best-effort; a failed add must never crash or block saving.
        try? await center.add(request)
    }

    private func earlyBody(merchant: String?) -> String {
        let days = String(localized: "reminder.days \(leadDays)", bundle: .module)
        if let merchant {
            return String(format: String(localized: "reminder.early.body", bundle: .module), merchant, days)
        }
        return String(format: String(localized: "reminder.early.body.generic", bundle: .module), days)
    }

    private func dayOfBody(merchant: String?) -> String {
        if let merchant {
            return String(format: String(localized: "reminder.dayof.body", bundle: .module), merchant)
        }
        return String(localized: "reminder.dayof.body.generic", bundle: .module)
    }
}
