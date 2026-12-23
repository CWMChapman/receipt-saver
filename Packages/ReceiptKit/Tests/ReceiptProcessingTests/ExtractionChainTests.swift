import Foundation
import Testing
import ReceiptCore
@testable import ReceiptProcessing

private struct FakeExtractor: FieldExtractor {
    var result: ExtractedFieldValues?
    func extract(from text: String) async throws -> ExtractedFieldValues {
        guard let result else { throw FakeError.boom }
        return result
    }
}

private enum FakeError: Error { case boom }

@Suite struct ExtractionChainTests {
    @Test func chainUsesFallbackWhenPrimaryThrows() async throws {
        let fallback = ExtractedFieldValues(merchantName: "Target", total: 12)
        let chain = ChainedExtractor(primary: FakeExtractor(result: nil), fallback: FakeExtractor(result: fallback))
        #expect(try await chain.extract(from: "x") == fallback)
    }

    @Test func chainFillsMissingFieldsFromFallback() async throws {
        let primary = ExtractedFieldValues(merchantName: "Model Store", total: 5)
        let fallback = ExtractedFieldValues(merchantName: "Heuristic", merchantAddress: "1 Main St", currencyCode: "USD")
        let chain = ChainedExtractor(primary: FakeExtractor(result: primary), fallback: FakeExtractor(result: fallback))
        let out = try await chain.extract(from: "x")
        #expect(out.merchantName == "Model Store")
        #expect(out.total == 5)
        #expect(out.merchantAddress == "1 Main St")
        #expect(out.currencyCode == "USD")
    }

    // The model sometimes picks the pre-tax "Netto" amount; an amount on a TOTAL line is more reliable.
    @Test func chainPrefersFallbackTotal() async throws {
        let primary = ExtractedFieldValues(merchantName: "Model Store", merchantAddress: "1 Main St",
                                           purchaseDate: .now, total: 736, currencyCode: "DKK",
                                           recognizedText: "x", barcodes: [], latitude: 1, longitude: 1)
        let fallback = ExtractedFieldValues(total: 920, currencyCode: "USD")
        let chain = ChainedExtractor(primary: FakeExtractor(result: primary), fallback: FakeExtractor(result: fallback))
        let out = try await chain.extract(from: "x")
        #expect(out.total == 920)
        #expect(out.currencyCode == "DKK")
    }

    // The model sometimes leaves out the street.
    @Test func chainTakesTheFullerAddress() async throws {
        func address(_ primary: String, _ fallback: String) async throws -> String? {
            try await ChainedExtractor(
                primary: FakeExtractor(result: ExtractedFieldValues(merchantAddress: primary)),
                fallback: FakeExtractor(result: ExtractedFieldValues(merchantAddress: fallback))
            ).extract(from: "x").merchantAddress
        }
        #expect(try await address("1000 København", "Eksempelvej 10, 1000 KØBENHAVN") == "Eksempelvej 10, 1000 KØBENHAVN")
        #expect(try await address("Eksempelvej 10, 1000 København", "1000 København") == "Eksempelvej 10, 1000 København")
        #expect(try await address("Eksempelvej 10, 1000 København", "Andenvej 2, 2000 Frederiksberg") == "Eksempelvej 10, 1000 København")
        // The same address: the model's spelling stays.
        #expect(try await address("Eksempelvej 10, 1000 København", "EKSEMPELVEJ 10 1000 KØBENHAVN") == "Eksempelvej 10, 1000 København")
    }

    @Test func chainReturnsPrimaryWhenFallbackThrows() async throws {
        let primary = ExtractedFieldValues(merchantName: "A")
        let chain = ChainedExtractor(primary: FakeExtractor(result: primary), fallback: FakeExtractor(result: nil))
        #expect(try await chain.extract(from: "x") == primary)
    }

    @Test func modelGuessParsing() {
        let good = ExtractedFieldValues(guess: ReceiptFieldsGuess(
            merchantName: "  Target ", purchaseDateISO: "2026-03-14", totalAmount: "$1,234.50",
            currencyCode: "usd", storeAddress: " 1 Main St "))
        #expect(good.merchantName == "Target")
        #expect(good.merchantAddress == "1 Main St")
        #expect(good.total == Decimal(string: "1234.50"))
        #expect(good.currencyCode == "USD")
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        let c = cal.dateComponents([.year, .month, .day, .hour], from: good.purchaseDate!)
        #expect(c.year == 2026 && c.month == 3 && c.day == 14 && c.hour == 12)

        let bad = ExtractedFieldValues(guess: ReceiptFieldsGuess(
            merchantName: "", purchaseDateISO: "03/14/2026", totalAmount: "about 12",
            currencyCode: "US", storeAddress: "  "))
        #expect(bad.merchantName == nil)
        #expect(bad.purchaseDate == nil)
        #expect(bad.total == nil)
        #expect(bad.currencyCode == nil)
        #expect(bad.merchantAddress == nil)

        #expect(ExtractedFieldValues(guess: ReceiptFieldsGuess(purchaseDateISO: "2026-02-30")).purchaseDate == nil)
        // A comma decimal is a decimal, not a thousands separator.
        #expect(ExtractedFieldValues(guess: ReceiptFieldsGuess(totalAmount: "920,00")).total == Decimal(string: "920.00"))
        #expect(ExtractedFieldValues(guess: ReceiptFieldsGuess(totalAmount: "1.234,50")).total == Decimal(string: "1234.50"))
        // The model sometimes copies the currency printed with the amount.
        #expect(ExtractedFieldValues(guess: ReceiptFieldsGuess(totalAmount: "920,00DKK")).total == Decimal(string: "920.00"))
        #expect(ExtractedFieldValues(guess: ReceiptFieldsGuess(totalAmount: "12.50 USD")).total == Decimal(string: "12.50"))
        #expect(ExtractedFieldValues(guess: ReceiptFieldsGuess(totalAmount: "kr. 99,95")).total == Decimal(string: "99.95"))
        #expect(ExtractedFieldValues(guess: ReceiptFieldsGuess()) == ExtractedFieldValues())
    }
}
