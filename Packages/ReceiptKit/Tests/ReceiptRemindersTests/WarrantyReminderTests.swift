import Foundation
import Testing
import UserNotifications
import ReceiptCore
@testable import ReceiptReminders

@Suite struct WarrantyReminderTests {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Copenhagen")!
        return c
    }()

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
    }

    private func replace(_ warranties: [Warranty], in center: FakeCenter, now: Date) async {
        await WarrantyReminders(center: center, calendar: calendar).replaceAll(with: warranties, now: now)
    }

    @Test func comesThirtyDaysBefore() async throws {
        let center = FakeCenter()
        let warranty = Warranty(id: UUID(), merchantName: "Jysk", until: date(2028, 11, 24, 23))
        await replace([warranty], in: center, now: date(2026, 12, 24))
        let request = try #require(await center.requests["warranty-\(warranty.id)"])
        let parts = try #require(request.components)
        #expect([parts.year, parts.month, parts.day, parts.hour] == [2028, 10, 25, 9])
        #expect(request.receiptID == warranty.id.uuidString)
        #expect(request.body.contains("Jysk"))
        #expect(request.body.contains("2028"))
    }

    @Test func fallsBackToAWeekThenToNothing() async throws {
        let center = FakeCenter()
        let warranty = Warranty(id: UUID(), merchantName: nil, until: date(2027, 1, 10, 23))
        await replace([warranty], in: center, now: date(2026, 12, 24))
        let parts = try #require(await center.requests["warranty-\(warranty.id)"]?.components)
        #expect([parts.month, parts.day] == [1, 3])
        await replace([warranty], in: center, now: date(2027, 1, 5))
        #expect(await center.requests.isEmpty)
    }

    @Test func keepsOnlyTheSoonestAndLeavesReturnsAlone() async throws {
        let center = FakeCenter()
        let returned = UUID()
        await ReminderScheduler(center: center, calendar: calendar).reschedule(
            receiptID: returned, merchant: nil, returnBy: date(2027, 3, 1), status: .open, now: date(2026, 12, 24))
        let all = (0..<12).map { Warranty(id: UUID(), merchantName: nil, until: date(2028 + $0, 1, 1)) }
        await replace(all.reversed(), in: center, now: date(2026, 12, 24))
        let pending = Set(await center.pendingNotificationRequestIdentifiers())
        #expect(pending.filter { $0.hasPrefix("warranty-") } == Set(all.prefix(10).map { "warranty-\($0.id)" }))
        #expect(pending.count == 12)

        await replace([], in: center, now: date(2026, 12, 24))
        #expect(await center.requests.count == 2)
        #expect(await ReminderScheduler(center: center, calendar: calendar).receiptIDsWithPendingReminders() == [returned])
    }

    @Test func everythingFitsUnderTheSystemLimit() {
        #expect(ReminderSelection.maxReceipts * 2 + WarrantyReminders.maxCount <= 60)
    }
}
