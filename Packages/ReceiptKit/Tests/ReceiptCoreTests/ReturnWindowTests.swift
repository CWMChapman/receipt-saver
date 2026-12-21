import Foundation
import Testing
@testable import ReceiptCore

@Suite struct ReturnWindowTests {
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12, _ min: Int = 0, _ s: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min, second: s))!
    }

    private func policy(_ name: String, days: Int, _ collection: CollectionID, modified: Date) -> MerchantPolicy {
        let p = MerchantPolicy()
        p.normalizedMerchantName = name
        p.returnWindowDays = days
        p.collection = collection
        p.modifiedAt = modified
        return p
    }

    @Test func variantsNormalizeTogether() {
        for name in ["TARGET #1234", "Target Store T-1234", " target ", "Target."] {
            #expect(MerchantNameNormalizer.normalize(name) == "target")
        }
        #expect(MerchantNameNormalizer.normalize("Home Depot #0421") == "home depot")
    }

    @Test func returnByAddsDays() {
        let result = ReturnWindow.returnBy(purchase: date(2026, 12, 18), windowDays: 90, calendar: calendar)
        #expect(result == date(2027, 3, 18, 23, 59, 59))
    }

    @Test func newestPolicyWinsAcrossCollections() {
        let personal = policy("target", days: 30, .personal, modified: date(2026, 1, 1))
        let family = policy("target", days: 90, .family, modified: date(2026, 6, 1))
        let other = policy("costco", days: 7, .personal, modified: date(2026, 12, 1))
        let best = ReturnWindow.bestPolicy(for: "TARGET #12", in: [personal, family, other])
        #expect(best?.returnWindowDays == 90)
        #expect(ReturnWindow.bestPolicy(for: "Walmart", in: [personal, family]) == nil)
    }

    @Test func expiredWindowNotReturnSoon() {
        let now = Date.now
        let purchase = Calendar.current.date(byAdding: .day, value: -120, to: now)!
        let r = Receipt()
        r.purchaseDate = purchase
        r.returnStatus = .open
        r.returnByDate = ReturnWindow.returnBy(purchase: purchase, windowDays: 90, calendar: Calendar.current)
        #expect(!ReturnWindow.isReturnSoon(r, now: now))
    }

    @Test func openWindowIsReturnSoon() {
        let now = Date.now
        let r = Receipt()
        r.returnStatus = .open
        r.returnByDate = Calendar.current.date(byAdding: .day, value: 5, to: now)
        #expect(ReturnWindow.isReturnSoon(r, now: now))
        r.returnStatus = .returned
        #expect(!ReturnWindow.isReturnSoon(r, now: now))
    }
}
