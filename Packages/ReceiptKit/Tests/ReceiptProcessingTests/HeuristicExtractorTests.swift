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
