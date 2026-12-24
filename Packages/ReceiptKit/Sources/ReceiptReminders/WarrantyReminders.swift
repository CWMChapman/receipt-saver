import Foundation
import UserNotifications
import ReceiptCore

/// One reminder a month before each warranty ends, so the item can be looked over in time.
public struct WarrantyReminders: Sendable {
    /// With the return reminders this stays under the system's limit of 64 pending.
    public static let maxCount = 10
    private static let prefix = "warranty-"
    /// The first of these that is still ahead is used.
    private static let leadDays = [30, 7]

    private let center: any NotificationCenterProtocol
    private let hour: Int
    private let calendar: Calendar

    public init(center: any NotificationCenterProtocol, hour: Int = 9, calendar: Calendar = .current) {
        self.center = center
        self.hour = hour
        self.calendar = calendar
    }

    /// Makes the pending warranty reminders match: the soonest `maxCount` that are still ahead.
    public func replaceAll(with warranties: [Warranty], now: Date) async {
        let old = await center.pendingNotificationRequestIdentifiers().filter { $0.hasPrefix(Self.prefix) }
        await center.removePendingNotificationRequests(withIdentifiers: old)
        let upcoming = warranties
            .compactMap { warranty in fireDate(for: warranty, now: now).map { (warranty, $0) } }
            .sorted { ($0.1, $0.0.id.uuidString) < ($1.1, $1.0.id.uuidString) }
            .prefix(Self.maxCount)
        for (warranty, date) in upcoming {
            let content = UNMutableNotificationContent()
            content.title = String(localized: "warranty.title", bundle: .module)
            content.body = body(for: warranty)
            content.sound = .default
            content.userInfo = ["receiptID": warranty.id.uuidString]
            let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
            let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
            // Best-effort, like the return reminders.
            try? await center.add(UNNotificationRequest(
                identifier: Self.prefix + warranty.id.uuidString, content: content, trigger: trigger))
        }
    }

    private func fireDate(for warranty: Warranty, now: Date) -> Date? {
        let lastDay = calendar.startOfDay(for: warranty.until)
        return Self.leadDays.lazy
            .compactMap { calendar.date(byAdding: .day, value: -$0, to: lastDay) }
            .compactMap { calendar.date(bySettingHour: hour, minute: 0, second: 0, of: $0) }
            .first { $0 > now }
    }

    private func body(for warranty: Warranty) -> String {
        var style = Date.FormatStyle(date: .long, time: .omitted)
        style.timeZone = calendar.timeZone
        let date = warranty.until.formatted(style)
        guard let merchant = warranty.merchantName, !merchant.isEmpty else {
            return String(format: String(localized: "warranty.body.generic", bundle: .module), date)
        }
        return String(format: String(localized: "warranty.body", bundle: .module), merchant, date)
    }
}
