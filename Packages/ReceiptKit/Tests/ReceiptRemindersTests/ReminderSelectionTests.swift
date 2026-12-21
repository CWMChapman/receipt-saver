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

/// The reconcile picks its selection from one snapshot, but each receipt's queued work
/// decides from the receipt's state when it runs, so a receipt that started tracking a
/// return after the snapshot is scheduled, not cancelled.
@Suite struct ReminderFreshDecisionTests {
    private let now = date(12, 10, 12)

    private func selection(_ candidates: [Candidate], limit: Int) -> ReminderSelection.Selection {
        ReminderSelection.select(
            candidates.map { ($0.id, $0.returnBy, $0.status) }, now: now, hour: 9, calendar: calendar, limit: limit)
    }

    private func decide(_ fresh: Candidate, _ selection: ReminderSelection.Selection?) -> Bool {
        ReminderSelection.shouldSchedule(
            id: fresh.id, returnBy: fresh.returnBy, status: fresh.status,
            in: selection, now: now, hour: 9, calendar: calendar)
    }

    @Test func selectionRecordsIdsAndCutoffWhenFull() {
        let a = Candidate(returnBy: returnBy(12, 12))
        let b = Candidate(returnBy: returnBy(12, 20))
        let c = Candidate(returnBy: returnBy(12, 30))
        let full = selection([c, a, b], limit: 2)
        #expect(full.ids == [a.id, b.id])
        #expect(full.cutoff?.returnBy == returnBy(12, 20))
        #expect(full.cutoff?.id == b.id)
        // Room left: no cutoff, any qualifying receipt fits.
        #expect(selection([a, b], limit: 3).cutoff == nil)
    }

    @Test func absentFromSnapshotButFreshOpenAndSoonIsScheduled() {
        var processed = Candidate(returnBy: nil) // no return-by when the snapshot was taken
        let a = Candidate(returnBy: returnBy(12, 15))
        let b = Candidate(returnBy: returnBy(12, 20))
        let snapshot = selection([processed, a, b], limit: 2)
        #expect(!snapshot.ids.contains(processed.id))
        processed.returnBy = returnBy(12, 12) // processing finished: sooner than the cutoff
        #expect(decide(processed, snapshot))
        // With room in the selection, any future open return fits.
        processed.returnBy = returnBy(12, 30)
        #expect(decide(processed, selection([a], limit: 2)))
    }

    @Test func freshNoneIsCancelled() {
        let a = Candidate(returnBy: returnBy(12, 15))
        let snapshot = selection([a], limit: 30)
        #expect(decide(a, snapshot))
        var gone = a
        gone.returnBy = nil
        #expect(!decide(gone, snapshot)) // selected in the snapshot, untracked now
        var kept = a
        kept.status = .kept
        #expect(!decide(kept, snapshot))
        var past = a
        past.returnBy = returnBy(12, 10) // 09:00 today already passed
        #expect(!decide(past, snapshot))
        #expect(!decide(gone, nil))
    }

    @Test func freshOpenButLaterThanCutoffIsCancelled() {
        var late = Candidate(returnBy: nil)
        let a = Candidate(returnBy: returnBy(12, 15))
        let b = Candidate(returnBy: returnBy(12, 20))
        let snapshot = selection([late, a, b], limit: 2)
        late.returnBy = returnBy(12, 25)
        #expect(!decide(late, snapshot))
    }

    @Test func selectedReceiptStaysScheduledAndNoSelectionMeansUncapped() {
        var b = Candidate(returnBy: returnBy(12, 20))
        let a = Candidate(returnBy: returnBy(12, 15))
        let snapshot = selection([a, b], limit: 2)
        b.returnBy = returnBy(12, 28) // moved later but still holds its slot
        #expect(decide(b, snapshot))
        #expect(decide(Candidate(returnBy: returnBy(12, 28)), nil))
    }
}
