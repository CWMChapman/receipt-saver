import Foundation
import Testing
@testable import ReceiptProcessing

@Suite struct ReceiptItemsTests {
    private func d(_ s: String) -> Decimal { Decimal(string: s, locale: Locale(identifier: "en_US_POSIX"))! }

    private func items(_ text: String, _ total: String) -> [String]? {
        ReceiptItems.parse(text, total: d(total))?.map { "\($0.name) \($0.amount)" }
    }

    private func fixture(_ name: String) throws -> String {
        let url = try #require(Bundle.module.url(forResource: "Fixtures/\(name)", withExtension: "txt"))
        return try String(contentsOf: url, encoding: .utf8)
    }

    @Test func danishWithDiscountsDepositAndFee() {
        let text = """
            KØBMANDEN
            Testvej 1
            CVR. NR.12345678
            SMØR 25,95
            RABAT 5,95-
            2 ØL 44 CL
            A 20,00 40,00
            SØDMÆLK 3,5% 1/2 LT 8,95
            GEBYR 1,05
            AT BETALE 70,00
            BETALINGSKORT 70,00
            HERAF MOMS 14,00
            """
        #expect(items(text, "70") == ["SMØR 25.95", "RABAT -5.95", "2 ØL 44 CL 40", "SØDMÆLK 3,5% 1/2 LT 8.95", "GEBYR 1.05"])
    }

    @Test func nameAboveUnitPriceAndItemNumber() {
        let text = """
            BOLIGHUSET
            Pude 50x70cm
            2 stk a DKK15,00
            Varenr. 4911 30,00
            Dyne
            1 stk a DKK240,00
            Varenr. 3432 240,00
            TOTAL 270,00DKK
            """
        #expect(items(text, "270") == ["Pude 50x70cm 30", "Dyne 240"])
    }

    @Test func americanTaxIsALineButSubtotalsAreNot() throws {
        #expect(items(try fixture("target"), "42.18") == [
            "EQUATE ALLERGY RELIEF 12.49", "PAPER TOWELS 6PK 11.99", "COTTON TOWEL SET 14.52", "TAX 3.18",
        ])
        #expect(items(try fixture("cvs"), "16.19") == ["VITAMIN D3 2000IU 14.99", "TOTAL TAX 1.2"])
        #expect(items(try fixture("costco"), "29.29")?.count == 3)
        #expect(items(try fixture("homedepot"), "1353.13")?.count == 2)
    }

    @Test func nothingUnlessItAddsUp() {
        let text = "BUTIK\nSMØR 25,95\nBRØD 1O,00\nTOTAL 35,95"
        #expect(items(text, "35.95") == nil)
        #expect(items("BUTIK\nSMØR 25,95\nTOTAL 25,95", "30") == nil)
        #expect(items("BUTIK\nSMØR 25,95", "25.95") == nil)
        #expect(items("", "0") == nil)
    }

    @Test func aPaymentIsNotAnItem() {
        #expect(items("BUTIK\nVISA 25,95\nTOTAL 25,95", "25.95") == nil)
        #expect(items("BUTIK\nKONTANT 25,95\nI ALT 25,95", "25.95") == nil)
    }

    @Test func currencyAndTaxMarksAroundTheAmount() {
        #expect(items("SHOP\nMILK $2.50 T\nCOUPON -$0.50\nBREAK 3.00 USD\nTOTAL $5.00", "5") == ["MILK 2.5", "COUPON -0.5", "BREAK 3"])
    }
}
