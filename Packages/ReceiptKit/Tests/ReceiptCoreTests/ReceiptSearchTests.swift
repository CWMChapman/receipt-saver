import Foundation
import Testing
@testable import ReceiptCore

@Suite struct ReceiptSearchTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func receipt(
        merchant: String? = nil,
        text: String = "",
        notes: String? = nil,
        tags: [String] = [],
        total: Decimal? = nil
    ) -> Receipt {
        let r = Receipt()
        r.merchantName = merchant
        r.recognizedText = text
        r.notes = notes
        r.tagNames = tags
        r.total = total
        return r
    }

    private func matches(_ r: Receipt, _ text: String) -> Bool {
        ReceiptSearch.matches(r, filter: ReceiptFilter(text: text), now: now)
    }

    @Test func matchesMerchantCaseInsensitive() {
        #expect(matches(receipt(merchant: "Target"), "target"))
        #expect(!matches(receipt(merchant: "Costco"), "target"))
    }

    @Test func matchesItemInRecognizedText() {
        #expect(matches(receipt(text: "1 DEWALT DRL 20V  129.00"), "dewalt"))
    }

    @Test func matchesTagAndNotes() {
        let r = receipt(notes: "birthday gift", tags: ["Warranty"])
        #expect(matches(r, "warranty"))
        #expect(matches(r, "birthday"))
        #expect(!matches(r, "taxes"))
    }

    @Test func amountWholeDollar() {
        let r = receipt(total: Decimal(string: "42.18")!)
        #expect(matches(r, "42"))
        #expect(matches(r, "$42.18"))
        #expect(matches(r, "42.18"))
        #expect(!matches(r, "421"))
    }

    @Test func amountRejectsTrailingGarbage() {
        #expect(!matches(receipt(total: Decimal(string: "42.00")!), "42x"))
        #expect(!matches(receipt(total: Decimal(string: "42.18")!), "42.18abc"))
    }

    @Test func multipleWordsAllMustMatch() {
        let a = receipt(merchant: "Target", tags: ["HSA"])
        let b = receipt(merchant: "Target")
        let c = receipt(merchant: "Costco", tags: ["HSA"])
        #expect(matches(a, "target hsa"))
        #expect(!matches(b, "target hsa"))
        #expect(!matches(c, "target hsa"))
    }

    @Test func emptyTextMatchesEverything() {
        #expect(matches(receipt(), ""))
        #expect(matches(receipt(), "   "))
    }

    @Test func filtersCollectionTagReturnable() {
        let startOfToday = Calendar.current.startOfDay(for: now)
        let open = receipt(tags: ["HSA"])
        open.returnStatus = .open
        open.returnByDate = startOfToday

        let expired = receipt()
        expired.returnStatus = .open
        expired.returnByDate = startOfToday.addingTimeInterval(-1)

        let returned = receipt()
        returned.returnStatus = .returned
        returned.returnByDate = startOfToday.addingTimeInterval(86_400)

        let family = receipt()
        family.collection = .family

        func f(_ filter: ReceiptFilter, _ r: Receipt) -> Bool {
            ReceiptSearch.matches(r, filter: filter, now: now)
        }
        let returnable = ReceiptFilter(returnableOnly: true)
        #expect(f(returnable, open))
        #expect(!f(returnable, expired))
        #expect(!f(returnable, returned))
        #expect(!f(returnable, receipt()))

        let fam = ReceiptFilter(collection: .family)
        #expect(f(fam, family))
        #expect(!f(fam, open))

        let tagged = ReceiptFilter(tag: "hsa")
        #expect(f(tagged, open))
        #expect(!f(tagged, expired))
    }
}
