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
        let fallback = ExtractedFieldValues(merchantName: "Heuristic", merchantAddress: "1 Main St", total: 9, currencyCode: "USD")
        let chain = ChainedExtractor(primary: FakeExtractor(result: primary), fallback: FakeExtractor(result: fallback))
        let out = try await chain.extract(from: "x")
        #expect(out.merchantName == "Model Store")
        #expect(out.total == 5)
        #expect(out.merchantAddress == "1 Main St")
        #expect(out.currencyCode == "USD")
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
            merchantName: "", purchaseDateISO: "03/14/2026", totalAmount: "12.50 USD",
            currencyCode: "US", storeAddress: "  "))
        #expect(bad.merchantName == nil)
        #expect(bad.purchaseDate == nil)
        #expect(bad.total == nil)
        #expect(bad.currencyCode == nil)
        #expect(bad.merchantAddress == nil)

        #expect(ExtractedFieldValues(guess: ReceiptFieldsGuess(purchaseDateISO: "2026-02-30")).purchaseDate == nil)
        #expect(ExtractedFieldValues(guess: ReceiptFieldsGuess()) == ExtractedFieldValues())
    }
}
