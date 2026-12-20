import Foundation
import Testing
import ReceiptCore
@testable import ReceiptReminders

private let calendar: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "America/New_York")!
    return c
}()

private func date(_ m: Int, _ d: Int, _ h: Int = 0) -> Date {
    calendar.date(from: DateComponents(year: 2026, month: m, day: d, hour: h))!
}

/// Return-by is stored as 23:59:59 on the last day.
private func returnBy(_ m: Int, _ d: Int) -> Date {
    calendar.date(from: DateComponents(year: 2026, month: m, day: d, hour: 23, minute: 59, second: 59))!
}

private struct Candidate: Equatable {
    let id = UUID()
    var returnBy: Date?
    var status: ReturnStatus = .open
}

private func select(_ candidates: [Candidate], now: Date, limit: Int) -> [UUID] {
    ReminderSelection.receiptsToRemind(
        candidates.map { ($0.id, $0.returnBy, $0.status) }, now: now, hour: 9, calendar: calendar, limit: limit)
}

// F5: at most `limit` receipts (2 reminders each), soonest return-by first.
@Suite struct ReminderSelectionTests {
    @Test func soonestOpenReturnsWithinLimit() {
        let now = date(12, 10, 12)
        let late = Candidate(returnBy: returnBy(12, 30))
        let soon = Candidate(returnBy: returnBy(12, 12))
        let mid = Candidate(returnBy: returnBy(12, 20))
        let today = Candidate(returnBy: returnBy(12, 10)) // 09:00 today has passed: nothing left to fire
        let past = Candidate(returnBy: returnBy(12, 1))
        let kept = Candidate(returnBy: returnBy(12, 11), status: .kept)
        let untracked = Candidate(returnBy: nil)
        let all = [late, soon, mid, today, past, kept, untracked]
        #expect(select(all, now: now, limit: 2) == [soon.id, mid.id])
        #expect(select(all, now: now, limit: 30) == [soon.id, mid.id, late.id])
        // Before 09:00 the day-of reminder for today is still ahead.
        #expect(select(all, now: date(12, 10, 8), limit: 1) == [today.id])
    }

    @Test func defaultLimitKeepsPendingUnderSixty() {
        #expect(ReminderSelection.maxReceipts * 2 <= 60)
    }
}
