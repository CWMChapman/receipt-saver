import Foundation
import Testing
import ReceiptCore
@testable import ReceiptProcessing

private func fixture(_ name: String) throws -> String {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: "txt", subdirectory: "Fixtures"))
    return try String(contentsOf: url, encoding: .utf8)
}



@Suite struct HeuristicExtractorTests {
    @Test func heuristicFindsTotal() async throws {
        let r = try await HeuristicExtractor().extract(from: fixture("target"))
        #expect(r.total == Decimal(string: "42.18"))
        #expect(r.currencyCode == "USD")
        #expect(r.recognizedText == nil)
    }

    @Test func totalVariants() async throws {
        let h = HeuristicExtractor()
        #expect(try await h.extract(from: fixture("costco")).total == Decimal(string: "29.29"))
        #expect(try await h.extract(from: fixture("cvs")).total == Decimal(string: "16.19"))
        #expect(try await h.extract(from: fixture("homedepot")).total == Decimal(string: "1353.13"))
    }

    @Test func noTotalMeansNoCurrency() async throws {
        let r = try await HeuristicExtractor().extract(from: "SUBTOTAL 5.00\nTOTAL SAVINGS 1.00")
        #expect(r.total == nil)
        #expect(r.currencyCode == nil)
    }

    @Test func lastQualifyingTotalWins() async throws {
        let r = try await HeuristicExtractor().extract(from: "TOTAL 10.00\nTOTAL DUE 12.00")
        #expect(r.total == Decimal(string: "12.00"))
    }

    // A Danish receipt: comma decimals, the currency after the amount, and the pre-tax
    // "Netto" line below the tax-inclusive TOTAL. The TOTAL line wins.
    @Test func danishTotalIncludesTax() async throws {
        let r = try await HeuristicExtractor().extract(from: fixture("jysk"))
        #expect(r.total == Decimal(string: "920.00"))
        #expect(r.currencyCode == "DKK")
    }

    @Test func europeanAmountFormats() async throws {
        let h = HeuristicExtractor()
        #expect(try await h.extract(from: "I ALT 1.234,50 kr.").total == Decimal(string: "1234.50"))
        #expect(try await h.extract(from: "AT BETALE DKK 99,95").total == Decimal(string: "99.95"))
        #expect(try await h.extract(from: "TOTAL 12,00 EUR").currencyCode == "EUR")
        #expect(try await h.extract(from: "TOTAL 1,234.50").total == Decimal(string: "1234.50"))
        #expect(try await h.extract(from: "Netto DKK 736,00\nMoms 25% DKK 184,00").total == nil)
    }

    // Text recognition sometimes adds stray marks after the amount ("342,28šŚ").
    @Test func strayCharactersAfterTotal() async throws {
        let h = HeuristicExtractor()
        #expect(try await h.extract(from: "TOTAL 342,28šŚ").total == Decimal(string: "342.28"))
        #expect(try await h.extract(from: "AT BETALE 131,56łźł").total == Decimal(string: "131.56"))
        #expect(try await h.extract(from: "TOTAL 42.18 *").total == Decimal(string: "42.18"))
        // A word after the amount is still not a total line.
        #expect(try await h.extract(from: "TOTAL 5.00 SAVED").total == nil)
    }

    // Danish receipts print day-month-year with spaces, dashes or dots, or ISO dates.
    @Test func europeanAndISODates() async throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let cases: [(String, Int, Int)] = [
            ("Kasse:1 Bon:100 07 11 2026 10:00:00", 11, 7),
            ("07-12-2026 10:00 0001 001 0001 01 001", 12, 7),
            ("Dato: 10.12.2026", 12, 10),
            ("2026-11-24 10:00", 11, 24),
        ]
        for (text, month, day) in cases {
            let date = try #require(try await HeuristicExtractor().extract(from: text).purchaseDate, "\(text)")
            let c = calendar.dateComponents([.year, .month, .day], from: date)
            #expect(c.year == 2026 && c.month == month && c.day == day, "\(text)")
        }
        // A phone number is not a date.
        #expect(try await HeuristicExtractor().extract(from: "Tlf: 98 21 32 11").purchaseDate == nil)
    }

    // A total with no currency printed is in DKK when the receipt carries a Danish CVR or SE number.
    @Test func danishRegistrationImpliesDKK() async throws {
        let h = HeuristicExtractor()
        #expect(try await h.extract(from: "CVR.NR.12345678\nAT BETALE 141,19").currencyCode == "DKK")
        #expect(try await h.extract(from: "SE-nr. 87654321\nTOTAL 342,28").currencyCode == "DKK")
        #expect(try await h.extract(from: "CVR 11223344\nI ALT 99,95 kr.").currencyCode == "DKK")
        #expect(try await h.extract(from: "AT BETALE 141,19").currencyCode == nil)
    }

    @Test func heuristicFindsDate() async throws {
        let r = try await HeuristicExtractor().extract(from: fixture("target"))
        let date = try #require(r.purchaseDate)
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        #expect(c.year == 2026 && c.month == 12 && c.day == 18)
    }

    @Test func twoDigitYearDate() async throws {
        let r = try await HeuristicExtractor().extract(from: fixture("costco"))
        let date = try #require(r.purchaseDate)
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        #expect(c.year == 2026 && c.month == 12 && c.day == 18)
    }

    @Test func ambiguousNumericDateIsUSOrder() async throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        for text in ["03/04/2026", "03/04/26", "Thanks!\n3/4/2026 10:15"] {
            let r = try await HeuristicExtractor().extract(from: text)
            let date = try #require(r.purchaseDate)
            let c = calendar.dateComponents([.year, .month, .day], from: date)
            #expect(c.year == 2026 && c.month == 3 && c.day == 4, "\(text)")
        }
    }

    private func day(_ text: String) async throws -> String? {
        try await HeuristicExtractor().extract(from: text).purchaseDate.map {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = .current
            let c = calendar.dateComponents([.year, .month, .day], from: $0)
            return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
        }
    }

    /// The return-by date, the reminders and the widget all follow from the purchase date.
    @Test(arguments: [
        ("24. december 2026 12:40\nByttes inden 24-01-2027", "2026-12-24"),
        ("24-12-2026 12:40\nByttes inden 2027-01-31", "2026-12-24"),
        ("10. maj 2026\nByttes inden 10-06-2026", "2026-05-10"),
        ("Byttes inden 24-01-2027\n24-12-2026", "2026-12-24"),
        ("Byttes senest\n24-01-2027\n24-12-2026 12:40", "2026-12-24"),
        ("Dato 24-12-2026 byttes inden 24-01-2027", "2026-12-24"),
        ("Return by 01/17/2027\nDec 18, 2026", "2026-12-18"),
        ("Gavekort gyldigt til 2027-12-24\n24. okt. 2026", "2026-10-24"),
        ("Medlem siden 01-02-2020\n24-12-2026 12:40", "2026-12-24"),
    ])
    func theDeadlineIsNotThePurchase(text: String, expected: String) async throws {
        #expect(try await day(text) == expected)
    }

    /// Streets that start like a month, with a house number and a postcode.
    @Test(arguments: [
        "Marievej 12, 2610 Rødovre", "Marielundvej 30\n2730 Herlev", "Augustenborggade 12\n8000 Aarhus C",
        "Julivej 5 4000 Roskilde", "Maj 5 4000 Roskilde", "1 Marts Plads 4\n2000 Frederiksberg",
    ])
    func anAddressIsNotADate(address: String) async throws {
        #expect(try await day("KIOSKEN\n\(address)\n24.12.2026") == "2026-12-24")
    }

    @Test(arguments: [
        "Betalt med gavekort\n24-12-2026 14:32", "PAID BY GIFT CARD\n12/24/2026 14:32", "GIFT CARD 12/24/2026 14:32",
        "Byttes inden 14 dage fra 24.12.2026", "Returns valid 30 days from 12/24/2026", "NOT VALID WITHOUT RECEIPT 12/24/2026",
        "Order date 12/24/2026\nPickup 12/28/2026 10:00 AM", "Ordredato 24.12.2026\nAfhentes 28.12.2026 kl. 10:00",
        "Dato 24.12.2026\nNytårsaften 31.12.2026 kl. 10:00 - 14:00", "24.12.2026\nPeriode 01.01.2027 kr. 25.00",
        "24.12.2026\nLevering 28.12.2026 10:00",
    ])
    func thePurchaseDateIsKept(text: String) async throws {
        #expect(try await day(text) == "2026-12-24")
    }

    @Test func aGreetingIsNotTheStore() async throws {
        #expect(try await HeuristicExtractor().extract(from: "KUNDEKVITTERING\nCorner Cafe").merchantName == "Corner Cafe")
    }

    @Test func onlyADeadlineIsNoPurchaseDate() async throws {
        #expect(try await day("Kiosken\nByttes inden 24-01-2027") == nil)
    }

    @Test func slashesAreDayFirstOnADanishReceipt() async throws {
        #expect(try await day("CVR 12345678\n03/04/2026") == "2026-04-03")
        #expect(try await day("03/04/2026") == "2026-03-04")
        #expect(try await day("24/12/2026") == "2026-12-24")
    }

    @Test func invalidNumericDateIsRejected() async throws {
        let r = try await HeuristicExtractor().extract(from: "02/30/2026")
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        if let date = r.purchaseDate {
            #expect(calendar.dateComponents([.month, .day], from: date).day != 30)
        }
    }

    @Test func timeOnlyIsNotADate() async throws {
        let r = try await HeuristicExtractor().extract(from: "Cashier 4\n14:32")
        #expect(r.purchaseDate == nil)
    }

    @Test func heuristicMerchantIsFirstMeaningfulLine() async throws {
        let h = HeuristicExtractor()
        #expect(try await h.extract(from: fixture("target")).merchantName == "TARGET")
        #expect(try await h.extract(from: fixture("costco")).merchantName == "COSTCO WHOLESALE")
        #expect(try await h.extract(from: fixture("cvs")).merchantName == "CVS/pharmacy")
        #expect(try await h.extract(from: fixture("homedepot")).merchantName == "THE HOME DEPOT")
        #expect(try await h.extract(from: "\n  \n12/18/2026\n(612) 555-0142\n123 Main St\n  Corner Cafe  \n").merchantName == "Corner Cafe")
    }

    @Test func heuristicAddressViaDataDetector() async throws {
        let r = try await HeuristicExtractor().extract(from: fixture("homedepot"))
        let address = try #require(r.merchantAddress)
        #expect(address.contains("4500 Industrial"))
        #expect(address.contains("Austin"))
    }

    @Test func emptyTextYieldsNothing() async throws {
        let r = try await HeuristicExtractor().extract(from: "")
        #expect(r == ExtractedFieldValues())
    }
}
