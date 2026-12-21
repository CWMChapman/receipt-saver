import Foundation
import Testing
import UserNotifications
import ReceiptCore
@testable import ReceiptReminders

/// Sendable snapshot of a scheduled request (UNNotificationRequest itself is not Sendable).
struct Recorded: Sendable {
    let title: String
    let body: String
    let receiptID: String?
    let components: DateComponents?
    let repeats: Bool?
}

actor FakeCenter: NotificationCenterProtocol {
    private(set) var requests: [String: Recorded] = [:]
    private(set) var removedBatches: [[String]] = []

    func add(_ request: sending UNNotificationRequest) async throws {
        let trigger = request.trigger as? UNCalendarNotificationTrigger
        requests[request.identifier] = Recorded(
            title: request.content.title, body: request.content.body,
            receiptID: request.content.userInfo["receiptID"] as? String,
            components: trigger?.dateComponents, repeats: trigger?.repeats)
    }

    func removePendingNotificationRequests(withIdentifiers identifiers: [String]) async {
        removedBatches.append(identifiers)
        for id in identifiers { requests[id] = nil }
    }

    func pendingNotificationRequestIdentifiers() async -> [String] {
        Array(requests.keys).sorted()
    }
}

private let calendar: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "America/New_York")!
    return c
}()

private func date(_ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0, _ s: Int = 0) -> Date {
    calendar.date(from: DateComponents(year: 2026, month: m, day: d, hour: h, minute: min, second: s))!
}

private func scheduler(_ center: FakeCenter, leadDays: Int = 3) -> ReminderScheduler {
    ReminderScheduler(center: center, leadDays: leadDays, calendar: calendar)
}

@Suite struct ReminderSchedulerTests {
    let id = UUID()
    // Return-by dates are stored as 23:59:59 on the last day.
    var returnBy: Date { date(3, 18, 23, 59, 59) }

    @Test func schedulesEarlyAndDayOf() async throws {
        let center = FakeCenter()
        await scheduler(center).reschedule(
            receiptID: id, merchant: "Target", returnBy: returnBy, status: .open, now: date(3, 1, 12))
        let early = try #require(await center.requests["return-\(id)-early"])
        let dayOf = try #require(await center.requests["return-\(id)-dayof"])
        #expect(await center.requests.count == 2)

        let e = try #require(early.components)
        #expect([e.year, e.month, e.day, e.hour, e.minute] == [2026, 3, 15, 9, 0])
        let d = try #require(dayOf.components)
        #expect([d.year, d.month, d.day, d.hour, d.minute] == [2026, 3, 18, 9, 0])
        #expect(early.repeats == false)

        #expect(early.receiptID == id.uuidString)
        #expect(dayOf.receiptID == id.uuidString)
        #expect(early.body.contains("Target"))
        #expect(early.body.contains("3 days"))
        #expect(dayOf.body.contains("Target"))
        #expect(!early.title.isEmpty)
        #expect(!dayOf.title.isEmpty)
    }

    @Test func pastDatesNotScheduled() async throws {
        let center = FakeCenter()
        let s = scheduler(center)
        await s.reschedule(receiptID: id, merchant: "Target", returnBy: returnBy, status: .open, now: date(3, 16, 12))
        #expect(await center.pendingNotificationRequestIdentifiers() == ["return-\(id)-dayof"])

        await s.reschedule(receiptID: id, merchant: "Target", returnBy: returnBy, status: .open, now: date(3, 19, 12))
        #expect(await center.pendingNotificationRequestIdentifiers().isEmpty)
    }

    @Test func morningAlreadyPassedOnDayOfSkipsIt() async throws {
        let center = FakeCenter()
        await scheduler(center).reschedule(
            receiptID: id, merchant: nil, returnBy: returnBy, status: .open, now: date(3, 18, 10))
        #expect(await center.pendingNotificationRequestIdentifiers().isEmpty)
    }

    @Test func nonOpenStatusCancels() async throws {
        let center = FakeCenter()
        let s = scheduler(center)
        await s.reschedule(receiptID: id, merchant: "Target", returnBy: returnBy, status: .open, now: date(3, 1, 12))
        #expect(await center.requests.count == 2)
        await s.reschedule(receiptID: id, merchant: "Target", returnBy: returnBy, status: .returned, now: date(3, 2, 12))
        #expect(await center.requests.isEmpty)
        let removed = await center.removedBatches.last ?? []
        #expect(Set(removed) == ["return-\(id)-early", "return-\(id)-dayof"])
    }

    @Test func nilReturnByCancels() async throws {
        let center = FakeCenter()
        let s = scheduler(center)
        await s.reschedule(receiptID: id, merchant: "Target", returnBy: returnBy, status: .open, now: date(3, 1, 12))
        await s.reschedule(receiptID: id, merchant: "Target", returnBy: nil, status: .open, now: date(3, 2, 12))
        #expect(await center.requests.isEmpty)
    }

    @Test func rescheduleReplacesOld() async throws {
        let center = FakeCenter()
        let s = scheduler(center)
        await s.reschedule(receiptID: id, merchant: "Target", returnBy: returnBy, status: .open, now: date(3, 1, 12))
        await s.reschedule(receiptID: id, merchant: "Target", returnBy: date(4, 10, 23, 59, 59), status: .open, now: date(3, 2, 12))
        #expect(await center.requests.count == 2)
        let early = try #require(await center.requests["return-\(id)-early"])
        let dayOf = try #require(await center.requests["return-\(id)-dayof"])
        #expect(early.components?.month == 4 && early.components?.day == 7)
        #expect(dayOf.components?.month == 4 && dayOf.components?.day == 10)
    }

    @Test func cancelRemovesBoth() async throws {
        let center = FakeCenter()
        let s = scheduler(center)
        await s.reschedule(receiptID: id, merchant: "Target", returnBy: returnBy, status: .open, now: date(3, 1, 12))
        await s.cancel(receiptID: id)
        #expect(await center.requests.isEmpty)
    }

    @Test func zeroLeadSchedulesOnlyDayOf() async throws {
        let center = FakeCenter()
        await scheduler(center, leadDays: 0).reschedule(
            receiptID: id, merchant: "Target", returnBy: returnBy, status: .open, now: date(3, 1, 12))
        #expect(await center.pendingNotificationRequestIdentifiers() == ["return-\(id)-dayof"])
    }

    @Test func oneDayLeadReadsSingular() async throws {
        let center = FakeCenter()
        await scheduler(center, leadDays: 1).reschedule(
            receiptID: id, merchant: "Target", returnBy: returnBy, status: .open, now: date(3, 1, 12))
        let early = try #require(await center.requests["return-\(id)-early"])
        #expect(early.body.contains("1 day."))
        #expect(!early.body.contains("1 days"))
    }

    @Test func nilMerchantUsesGenericCopy() async throws {
        let center = FakeCenter()
        await scheduler(center).reschedule(
            receiptID: id, merchant: nil, returnBy: returnBy, status: .open, now: date(3, 1, 12))
        let early = try #require(await center.requests["return-\(id)-early"])
        let dayOf = try #require(await center.requests["return-\(id)-dayof"])
        #expect(early.body.hasPrefix("A receipt's return window"))
        #expect(!early.body.contains("%"))
        #expect(!dayOf.body.contains("%"))
    }

    @Test func pendingReceiptIDsComeFromReminderIdentifiers() async throws {
        let center = FakeCenter()
        let other = UUID()
        for stray in ["something-else", "return-not-a-uuid-early"] {
            try await center.add(UNNotificationRequest(
                identifier: stray, content: UNMutableNotificationContent(), trigger: nil))
        }
        await scheduler(center).reschedule(
            receiptID: id, merchant: "Target", returnBy: returnBy, status: .open, now: date(3, 1, 12))
        await scheduler(center, leadDays: 0).reschedule(
            receiptID: other, merchant: nil, returnBy: returnBy, status: .open, now: date(3, 1, 12))
        #expect(await scheduler(center).receiptIDsWithPendingReminders() == [id, other])
    }
}
