import Foundation
import Testing
@testable import ReceiptCore

@Suite struct ReceiptSummaryTests {
    private let utc = TimeZone(identifier: "UTC")!
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = utc
        return c
    }

    private func day(_ y: Int, _ m: Int, _ d: Int, hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: hour))!
    }

    private func record(_ change: (inout ReceiptRecord) -> Void = { _ in }) -> ReceiptRecord {
        var record = ReceiptRecord(Receipt())
        change(&record)
        return record
    }

    private func subtitle(_ record: ReceiptRecord) -> String {
        ReceiptSummary.subtitle(for: record, locale: Locale(identifier: "en_US"), timeZone: utc)
    }

    @Test func summarySubtitle() {
        #expect(subtitle(record {
            $0.purchaseDate = day(2026, 12, 3)
            $0.total = Decimal(string: "42.10")!
            $0.currencyCode = "USD"
        }) == "Dec 3, 2026 · $42.10")
        #expect(subtitle(record { $0.purchaseDate = day(2026, 12, 3) }) == "Dec 3, 2026")
        #expect(subtitle(record { $0.total = 5 }) == "$5.00")
    }

    @Test func summaryForBlankReceipt() {
        let blank = record()
        #expect(subtitle(blank) == "")
        #expect(ReceiptSummary.searchableText(for: blank) == "")
        #expect(ReceiptSummary.keywords(for: blank) == ["receipt"])
    }

    @Test func returnByShownOnlyWhileOpenAndNotPassed() {
        let now = day(2026, 12, 21, hour: 18)
        func shows(_ status: ReturnStatus, _ by: Date?) -> Bool {
            ReceiptSummary.showsReturnBy(
                record { $0.returnStatus = status; $0.returnByDate = by }, now: now, calendar: calendar)
        }
        #expect(shows(.open, day(2026, 12, 21, hour: 9)))
        #expect(!shows(.open, day(2026, 12, 20, hour: 23)))
        #expect(!shows(.returned, day(2027, 1, 10)))
        #expect(!shows(.open, nil))
    }

    @Test func searchableTextJoinsTextAndNotes() {
        #expect(ReceiptSummary.searchableText(for: record {
            $0.recognizedText = "MILK 2.99"
            $0.notes = "gift"
        }) == "MILK 2.99\ngift")
        #expect(ReceiptSummary.searchableText(for: record { $0.notes = "gift" }) == "gift")
    }

    @Test func keywordsAreTagsPlusReceipt() {
        #expect(ReceiptSummary.keywords(for: record { $0.tagNames = ["HSA", "Tax"] }) == ["HSA", "Tax", "receipt"])
    }
}
