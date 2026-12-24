import Foundation
import Testing
import ReceiptGlance

@Suite struct ReturnsSnapshotTests {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Copenhagen")!
        return c
    }()

    private func day(_ d: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2027, month: 3, day: d, hour: hour, minute: minute))!
    }

    /// The end of the day, as the app stores return-by dates.
    private func item(_ store: String, _ d: Int) -> UpcomingReturn {
        UpcomingReturn(id: UUID(), store: store, returnBy: day(d + 1).addingTimeInterval(-1))
    }

    @Test func soonestComesFirst() {
        let s = ReturnsSnapshot(returns: [item("B", 9), item("A", 5)])
        #expect(s.returns.map(\.store) == ["A", "B"])
    }

    @Test func aReturnIsListedThroughItsLastDayOnly() {
        let s = ReturnsSnapshot(returns: [item("A", 5)])
        #expect(s.upcoming(on: day(5, 23, 30), calendar: calendar).count == 1)
        #expect(s.upcoming(on: day(6), calendar: calendar).isEmpty)
    }

    @Test func daysLeftCountsCalendarDays() {
        let r = item("A", 5)
        #expect(r.daysLeft(on: day(5, 23, 30), calendar: calendar) == 0)
        #expect(r.daysLeft(on: day(4, 23, 30), calendar: calendar) == 1)
        // Copenhagen's clocks change on March 28.
        #expect(item("B", 30).daysLeft(on: day(27, 12), calendar: calendar) == 3)
    }

    @Test func redrawsNowAndAtEachMidnightUntilTheLastReturnIsGone() {
        let s = ReturnsSnapshot(returns: [item("A", 5), item("B", 6)])
        #expect(s.redrawDates(from: day(5, 14), calendar: calendar, limit: 14) == [day(5, 14), day(6), day(7)])
    }

    @Test func redrawsStopAtTheLimit() {
        let s = ReturnsSnapshot(returns: [item("A", 25)])
        #expect(s.redrawDates(from: day(5, 14), calendar: calendar, limit: 3) == [day(5, 14), day(6), day(7), day(8)])
    }

    @Test func nothingUpcomingNeedsNoFurtherRedraw() {
        let s = ReturnsSnapshot(returns: [item("A", 3)])
        #expect(s.redrawDates(from: day(5, 14), calendar: calendar, limit: 14) == [day(5, 14)])
    }

    @Test func savingReportsWhetherAnythingChanged() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(ReturnsSnapshot.load(from: url) == nil)
        let s = ReturnsSnapshot(returns: [item("A", 5)])
        #expect(try s.save(to: url))
        #expect(ReturnsSnapshot.load(from: url) == s)
        #expect(try !s.save(to: url))
        #expect(try ReturnsSnapshot(returns: []).save(to: url))
        #expect(ReturnsSnapshot.load(from: url) == ReturnsSnapshot(returns: []))
    }

    @Test func aDamagedFileIsReplaced() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("{".utf8).write(to: url)
        #expect(ReturnsSnapshot.load(from: url) == nil)
        #expect(try ReturnsSnapshot(returns: []).save(to: url))
    }

    @Test func linksNameOneReceipt() {
        let id = UUID()
        #expect(ReceiptLink.receiptID(from: ReceiptLink.url(for: id)) == id)
        for other in ["receiptsaver://receipt/nope", "receiptsaver://other/\(id)", "https://receipt/\(id)",
                      "receiptsaver://receipt/\(id)/more"] {
            #expect(ReceiptLink.receiptID(from: URL(string: other)!) == nil)
        }
    }
}
