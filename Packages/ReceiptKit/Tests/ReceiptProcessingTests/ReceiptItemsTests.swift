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

    /// The sum is right, but the names belong to the prices above them.
    @Test func pricesAboveTheirNamesGiveNothing() {
        #expect(items("SHOP\n1 Main St\n123456 99.00\nDRILL\n234567 5.00\nTAPE\nTOTAL 104.00", "104") == nil)
        #expect(items("BUTIK\n1 x 25,00 25,00\nSMØR\n1 x 10,00 10,00\nBRØD\nTOTAL 35,00", "35") == nil)
    }

    @Test(arguments: ["MASTER CARD", "CONTACTLESS", "BANKKORT", "SUBTOT", "SUM", "BELØB", "VARER I ALT"])
    func aSumOrPaymentIsNotAnItem(label: String) {
        #expect(items("BUTIK\nSMØR 2O,00\n\(label) 20,00\nTOTAL 20,00", "20") == nil)
        #expect(items("BUTIK\nSMØR\n\(label) 20,00\nTOTAL 20,00", "20") == nil)
    }

    @Test func netAndTaxAreNotItems() {
        #expect(items("BUTIK\nNETTO 80,00\n25% MOMS 20,00\nTOTAL 100,00", "100") == nil)
    }

    /// The rest happens to add up without it.
    @Test func aMisreadPriceGivesNothing() {
        #expect(items("BUTIK\nPOSE O,00\nSMØR 20,00\nTOTAL 20,00", "20") == nil)
    }

    @Test func weighedGoodsKeepTheirName() {
        #expect(items("BUTIK\nBANANER\n0,456 kg x 20,00 9,12\nTOTAL 9,12", "9.12") == ["BANANER 9.12"])
        #expect(items("SHOP\nBANANAS\n1.20 lb @ 0.59 /lb 0.71\nTOTAL 0.71", "0.71") == ["BANANAS 0.71"])
    }

    @Test func ordinaryLinesDoNotHideTheList() {
        #expect(items("BUTIK\nCOCA COLA 1,5L\n2 x 12,50 25,00\nTOTAL 25,00", "25") == ["COCA COLA 1,5L 25"])
        for line in ["Antal varer: 3", "2 varer", "----------", "ITEMS 2", "2 items"] {
            #expect(items("BUTIK\nSMØR\n2 x 12,50 25,00\n\(line)\nTOTAL 25,00", "25") == ["SMØR 25"], "\(line)")
        }
        #expect(items("BUTIK\nNETTO POSE 4,00\nSMØR 20,00\nTOTAL 24,00", "24") == ["NETTO POSE 4", "SMØR 20"])
    }

    @Test(arguments: ["2 @ 1.50 ea 3.00", "2 stk a 1,50 pr. stk 3,00", "0,120 kg x 25,00 kr/kg 3,00", "2 x 1,50 3,00"])
    func theQuantityLineIsNotTheName(line: String) {
        #expect(items("BUTIK\nCOLA\n\(line)\nTOTAL 3,00", "3") == ["COLA 3"])
    }

    @Test func aCountBeforeTheNameIsPartOfIt() {
        #expect(items("SHOP\nOpen daily\n2 X SODA 5.00\nTOTAL 5.00", "5") == ["2 X SODA 5"])
    }

    @Test func currencyAndTaxMarksAroundTheAmount() {
        #expect(items("SHOP\nMILK $2.50 T\nCOUPON -$0.50\nBREAK 3.00 USD\nTOTAL $5.00", "5") == ["MILK 2.5", "COUPON -0.5", "BREAK 3"])
    }
}
