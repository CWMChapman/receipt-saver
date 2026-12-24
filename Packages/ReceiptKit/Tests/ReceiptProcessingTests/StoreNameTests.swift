import Foundation
import Testing
import ReceiptCore
@testable import ReceiptProcessing

@Suite struct KnownStoresTests {
    @Test func namesOnOneLine() {
        #expect(KnownStores.name(in: "JYSK\nEksempelvej 1") == "JYSK")
        #expect(KnownStores.name(in: "\n  Lidl  \n") == "Lidl")
        #expect(KnownStores.name(in: "Velkommen til\nMENY") == "MENY")
        #expect(KnownStores.name(in: "THE HOME DEPOT\nMore saving.") == "THE HOME DEPOT")
    }

    @Test(arguments: [
        "KOPI", "KUNDEKVITTERING", "SALES RECEIPT", "CUSTOMER COPY", "FAKTURA", "TAK FOR BESØGET", "DIN BUTIK", "Bon",
        "THANK YOU FOR SHOPPING",
    ])
    func aLineThatSaysNothingComesFirst(line: String) {
        #expect(KnownStores.name(in: "\(line)\nJYSK\nEksempelvej 1") == "JYSK")
    }

    // A logo set on two lines, with a slogan under it.
    @Test func nameAcrossLinesWithoutTheSlogan() {
        #expect(KnownStores.name(in: "Super\nBrugsen\nLidt mere omtanke\nEksempelvej 1") == "Super Brugsen")
    }

    @Test func onlyWholeLinesNearTheTopCount() {
        #expect(KnownStores.name(in: "Lidlbutikken") == nil)
        #expect(KnownStores.name(in: "Salling Bank\nEksempelvej 1") == nil)
        #expect(KnownStores.name(in: "Kaffebaren\nDu blev betjent af\nIrma") == nil)
        #expect(KnownStores.name(in: "Føtex Food\nEksempelvej 1\nSalling") == nil)
        #expect(KnownStores.name(in: "") == nil)
    }

    // Chains named after an everyday word: the line may be about something else.
    @Test func everydayWordsAreNotEnough() {
        #expect(KnownStores.name(in: "Café Eksempel\nMagasin\nEksempeltorv 1") == nil)
        #expect(KnownStores.name(in: "Starbucks\nTarget\n1 Main St") == nil)
        #expect(KnownStores.name(in: "Normal\nCafé") == nil)
    }

    /// Salling is also a place, and Irma a person.
    @Test func aKnownNameBelowAnotherLineIsNotTheStore() async throws {
        #expect(KnownStores.name(in: "Café Eksempel\nLidl\nEksempelvej 1") == nil)
        let h = HeuristicExtractor()
        #expect(try await h.extract(from: "Café Eksempel\nSalling\nEksempelvej 1").merchantName == "Café Eksempel")
        #expect(try await h.extract(from: "Betjent af\nIrma\nKiosken").merchantName != "Irma")
        #expect(try await h.extract(from: "Irma\nEksempelvej 1").merchantName == "Irma")
    }

    // On Danish receipts "Netto" also labels the pre-tax amount.
    @Test func nettoAmountIsNotTheStore() {
        #expect(KnownStores.name(in: "Kiosken\nKaffe 25,00\nNetto\n20,00") == nil)
        #expect(KnownStores.name(in: "Netto DKK 736,00") == nil)
    }

    // Vision rates "PJYSK" and "JYSK" alike when it reads the bird in the logo as a letter.
    @Test func unsureReadingPrefersAKnownStore() {
        #expect(TextRecognizer.best(of: [("PJYSK", 0.3), ("JYSK", 0.3), ("PYSK", 0.3)]) == "JYSK")
        #expect(TextRecognizer.best(of: [("Kiosk", 0.3), ("Kiosken", 0.3)]) == "Kiosk")
        // A confident reading stands.
        #expect(TextRecognizer.best(of: [("LIDO", 1.0), ("LIDL", 0.3)]) == "LIDO")
        #expect(TextRecognizer.best(of: []) == nil)
    }
}

/// How a model answer is checked against the text it came from.
@Suite struct ModelAnswerTests {
    private func values(_ guess: ReceiptFieldsGuess, _ text: String) -> ExtractedFieldValues {
        ModelExtractor.values(from: guess, text: text)
    }

    @Test func knownStoreBeatsTheModel() {
        let text = "Super\nBrugsen\nLidt mere omtanke"
        #expect(values(.init(merchantName: "Super Brugsen Lidt mere omtanke"), text).merchantName == "Super Brugsen")
    }

    @Test func aDifferentNameFromTheModelStands() {
        #expect(values(.init(merchantName: "Power Yoga Studio"), "Power Yoga Studio\n1 Main St").merchantName == "Power Yoga Studio")
        #expect(values(.init(merchantName: "Café Eksempel"), "Café Eksempel\nSalling\nEksempelvej 1").merchantName == "Café Eksempel")
    }

    @Test func aNameThatOnlyContainsAKnownStoreStands() {
        #expect(values(.init(merchantName: "Salling Boghandel"), "Boghandel\nSalling").merchantName == "Salling Boghandel")
        #expect(values(.init(merchantName: "Café Irma"), "Café\nIrma").merchantName == "Café Irma")
        #expect(values(.init(merchantName: "Café Lidl"), "Lidl\nCafé").merchantName == "Café Lidl")
    }

    @Test(arguments: [
        ("-49.95", "-49.95"), ("-49,95", "-49.95"), ("49,95-", "-49.95"), ("-kr. 49,95", "-49.95"), ("49,5", "49.5"),
        ("1.234,50", "1234.5"), ("1 234,50 kr", "1234.5"), ("499,-", "499"), ("kr. 499,-", "499"),
        ("DKK 499,-", "499"), ("499.-", "499"), ("1.299,-", "1299"), ("499,00-", "-499"), ("1,234", "1234"), ("920,00DKK", "920"),
    ])
    func totalsKeepSignAndDecimals(printed: String, expected: String) {
        #expect(values(.init(totalAmount: printed), "TOTAL \(printed)").total == Decimal(string: expected))
    }

    @Test func aCalculationIsNotATotal() {
        #expect(values(.init(totalAmount: "2 x 12.50"), "KAFFE 2 x 12.50").total == nil)
    }

    @Test func knownStoreReplacesAnItem() {
        #expect(values(.init(merchantName: "JULEØL"), "MENY\nEksempelvej 1\nJULEØL 39,95").merchantName == "MENY")
    }

    // A date or a phone number after the name is not an amount.
    @Test func nameNextToADateOrPhoneNumberIsKept() {
        #expect(values(.init(merchantName: "Café Eksempel"), "Café Eksempel 24.12.26\nEksempelvej 1").merchantName == "Café Eksempel")
        #expect(values(.init(merchantName: "Café Eksempel"), "Kvittering\nCafé Eksempel tlf 12.34.56.78").merchantName == "Café Eksempel")
    }

    @Test func aParagraphIsNotAName() {
        #expect(values(.init(merchantName: String(repeating: "Kiosken ", count: 20)), "").merchantName == nil)
    }

    @Test func amountsAtTheEndOfALine() {
        for line in ["KAFFE 25,00", "RABAT 9,95-", "TOTAL 920,00DKK", "TV 1.234,50", "TV 1,234.50", "KAFFE 25, 00", "-25,00"] {
            #expect(ReceiptText.endsWithAmount(line), "\(line)")
        }
        for line in ["Kiosken 24.12.26", "Tlf 12.34.56.78", "Kiosken", "Eksempelvej 10"] {
            #expect(!ReceiptText.endsWithAmount(line), "\(line)")
        }
    }

    @Test func anItemIsNotTheStore() {
        let text = "Kiosken\nEksempelvej 1\nJULEØL 50 CL 39,95\nRABAT 9,99-\nAT BETALE 29,96"
        #expect(values(.init(merchantName: "JULEØL"), text).merchantName == nil)
        #expect(values(.init(merchantName: "Kiosken"), text).merchantName == "Kiosken")
        // Not printed as such (the model tidied it up): kept.
        #expect(values(.init(merchantName: "Kiosken ApS"), text).merchantName == "Kiosken ApS")
        // Only named in the footer, because the logo wasn't read.
        #expect(values(.init(merchantName: "Hjørnet"), text + "\nTak fordi du handlede hos Hjørnet").merchantName == "Hjørnet")
    }

    @Test func strayQuotesAreTrimmedFromTheAddress() {
        #expect(values(.init(storeAddress: "Eksempelvej 10, 1000 København”, "), "").merchantAddress == "Eksempelvej 10, 1000 København")
        #expect(values(.init(storeAddress: "“Eksempelvej 10”"), "").merchantAddress == "Eksempelvej 10")
    }

    @Test func pastedReceiptIsNotAnAddress() {
        #expect(values(.init(storeAddress: "Eksempelvej 10, 1000 København, KAFFE 25,00, RABAT 5,00-"), "").merchantAddress == nil)
        #expect(values(.init(storeAddress: String(repeating: "Eksempelvej 10, ", count: 20)), "").merchantAddress == nil)
        // House numbers and floors aren't amounts.
        for address in ["Eksempelpladsen 16, 19. sal, 1550 København V", "Eksempelvej 10, 12 tv, 8000 Aarhus C",
                        "Eksempelvej 43, 45 og 47, 2800 Lyngby", "Eksempelvej 10, 1000 København, Tlf. 12.34.56.78"] {
            #expect(values(.init(storeAddress: address), "").merchantAddress == address)
        }
        // An ordinary long address stays.
        let long = "4500 Industrial Oaks Blvd, Suite 210, Austin, TX 78735-1234"
        #expect(values(.init(storeAddress: long), "").merchantAddress == long)
    }

    // "kr" alone could be Danish, Swedish or Norwegian; a Danish registration number settles it.
    @Test func danishRegistrationSettlesKroner() {
        #expect(values(.init(totalAmount: "99,95", currencyCode: "NOK"), "99,95 kr\nCVR.NR.12345678").currencyCode == "DKK")
        #expect(values(.init(totalAmount: "99,95", currencyCode: "EUR"), "99,95 EUR\nCVR.NR.12345678").currencyCode == "EUR")
        #expect(values(.init(totalAmount: "99,95", currencyCode: "NOK"), "99,95 kr\nOrg.nr 123 456 789").currencyCode == "NOK")
    }

    private func date(_ iso: String, printed text: String) -> String? {
        values(.init(purchaseDateISO: iso), text).purchaseDate.map {
            let c = Calendar.current.dateComponents([.year, .month, .day], from: $0)
            return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
        }
    }

    @Test func misreadDateIsCorrected() {
        // Day and month swapped; the 16 of the time taken for the day.
        #expect(date("2026-07-11", printed: "Bon: 123 07 11 2026 12:30:15") == "2026-11-07")
        #expect(date("2026-12-16", printed: "Bon : 123 10 12 2026 16:20:10") == "2026-12-10")
        // The same number elsewhere on the receipt doesn't make it the day.
        #expect(date("2026-12-16", printed: "KAFFE 16 STK\n10 12 2026 16:20:10") == "2026-12-10")
        #expect(date("2026-11-07", printed: "Bon: 123 07 11 2026 12:30:15") == "2026-11-07")
    }

    // A date we can't read ourselves is no reason to prefer another one on the receipt.
    @Test func dateInAnotherFormatIsKept() {
        for printed in ["24. oktober 2026 12:40", "24/10-26", "24 10 26", "24. 10. 2026", "20261024", "26-10-24 16:20"] {
            #expect(date("2026-10-24", printed: printed + "\nByttes inden 24-01-2027") == "2026-10-24", "\(printed)")
        }
        #expect(date("2026-10-24", printed: "Tlf. 12.10.22.33\n24. okt 2026") == "2026-10-24")
        #expect(date("2026-12-16", printed: "16. december 2026 16:10\nByttes inden 31-12-2026") == "2026-12-16")
    }

    @Test func dateOnTheReceiptIsKept() {
        // Slashes can be either order; the model may know which from the rest of the receipt.
        #expect(date("2026-04-03", printed: "03/04/2026") == "2026-04-03")
        #expect(date("2026-03-04", printed: "03/04/2026") == "2026-03-04")
        // Any date printed will do, also with a short year or a month name.
        #expect(date("2026-11-24", printed: "Gavekort 2027-01-31\n24-11-26 12:42") == "2026-11-24")
        #expect(date("2026-12-18", printed: "Expires 01/31/2027\nDec 18, 2026") == "2026-12-18")
    }
}

/// The model sometimes makes up a total, date and currency when the text has none.
@Suite struct InventedAnswerTests {
    private func values(_ guess: ReceiptFieldsGuess, _ text: String) -> ExtractedFieldValues {
        ModelExtractor.values(from: guess, text: text)
    }

    private func total(_ amount: String, printed text: String) -> Decimal? {
        values(.init(totalAmount: amount), text).total
    }

    private func keepsDate(_ iso: String, printed text: String) -> Bool {
        values(.init(purchaseDateISO: iso), text).purchaseDate != nil
    }

    @Test func nothingIsMadeUpForATextWithoutAmountsOrDates() {
        let made = values(.init(merchantName: "TESTBUTIK", purchaseDateISO: "2023-10-01", totalAmount: "125.00", currencyCode: "EUR"),
                          "TESTBUTIK SIDE 1\nTESTBUTIK SIDE 2")
        #expect(made == ExtractedFieldValues(merchantName: "TESTBUTIK"))
    }

    @Test(arguments: [
        ("499", "499,-"), ("499.00", "TOTAL 499.-"), ("1299", "1.299,-"), ("1234.50", "1.234,50"), ("1234.50", "1 234,50"),
        ("1234.50", "1,234.50"), ("1234.50", "1234,50"), ("1234567.50", "1.234.567,50"), ("25.00", "KAFFE 25, 00"),
        ("25.00", "KAFFE 25 ,00"), ("920.00", "920,00DKK"), ("342.28", "TOTAL 342,28šŚ"), ("49.5", "49,5"), ("49.50", "49,50"),
        ("-49.95", "RETUR -49,95"), ("-49.95", "49,95-"), ("-49.95", "-kr. 49,95"), ("49.95", "-49,95"), ("0.95", "0,95"),
        // Text recognition takes 0 for O and 1 for I.
        ("120.00", "TOTAL I2O,00"),
        // Whole amounts, with something to say they are amounts.
        ("499", "TOTAL 499"), ("499", "499 kr"), ("499", "Kr.499"), ("499", "$499"), ("1299", "1.299 DKK"), ("499", "I ALT\n499"),
        ("499", "ATT BETALA: 499"),
    ])
    func aPrintedTotalIsKept(amount: String, text: String) {
        #expect(total(amount, printed: text) == Decimal(string: amount), "\(text)")
    }

    @Test(arguments: [
        ("125.00", "KAFFE 25,00"), ("25.00", "KAFFE 125,00"), ("25.00", "KAFFE 25,50"), ("234.50", "TV 1.234,50"),
        ("1.00", "SIDE 1"), ("125.00", "Eksempelvej 125\n1000 København"), ("24.12", "24.12.2026"), ("12.26", "24.12.26"),
        ("34.56", "Tlf. 12.34.56.78"), ("25.00", "MOMS 25%"), ("25.00", "MOMS 25,00 %"), ("50.00", ""),
        ("12.00", "TOTAL 12 VARER"),
    ])
    func aTotalThatIsNotPrintedIsDropped(amount: String, text: String) {
        #expect(total(amount, printed: text) == nil, "\(text)")
    }

    @Test(arguments: [
        "24-10-2026", "24/10/2026", "10/24/2026", "2026-10-24T16:20:10", "2026/10/24", "24.10.26", "24/10 2026", "24/10-26", "24 10 26",
        "20261024", "20261024162010", "24102026", "241026", "261024", "24 - 10 - 2026", "24-10-202616:20", "24.1O.2026",
        "24. oktober 2026", "24 okt. 2026", "24.okt.26", "24OKT2026", "OCT 24, 2026", "October 24th, 2026", "24th of October 2026",
        "lørdag d. 24. oktober 2026 kl. 16:20", "Sat Oct 24 16:20:10 2026", "Sat Oct 24 16:20:10 CEST 2026", "24. Oktober 2026", "24 octobre 2026",
    ])
    func aPrintedDateIsKept(text: String) {
        #expect(keepsDate("2026-10-24", printed: "Bon 123 \(text)"), "\(text)")
    }

    @Test func danishMonthNamesAreRead() {
        for (month, name) in zip(1..., ["januar", "februar", "marts", "april", "maj", "juni", "juli", "august", "september", "oktober", "november", "december"]) {
            let iso = String(format: "2026-%02d-05", month)
            #expect(keepsDate(iso, printed: "5. \(name) 2026"), "\(name)")
            #expect(keepsDate(iso, printed: "05 \(name.prefix(3).uppercased()) 26"), "\(name)")
        }
    }

    @Test(arguments: [
        "Tak for besøget", "24. december 2026", "25. oktober 2026", "24. oktober 2025", "24-11-2026 16:20",
        // No year, so the model made it up.
        "24/10 16:20", "24. oktober",
        // A time, and numbers that don't belong together.
        "Kl. 24:10:26", "SIDE 24\n10\n2026", "Tlf. 24.10.26.33", "Varenr. 1241026", "KAFFE 24 STK 10 KR 2026",
    ])
    func aDateThatIsNotPrintedIsDropped(text: String) {
        #expect(!keepsDate("2026-10-24", printed: text), "\(text)")
    }

    /// Without a total the currency is only worth keeping, for a total typed in later, if the
    /// receipt says which it is.
    @Test func aCurrencyWithoutATotalMustBePrinted() {
        func currency(_ code: String, _ text: String) -> String? { values(.init(currencyCode: code), text).currencyCode }
        #expect(currency("EUR", "Kiosken") == nil)
        #expect(currency("EUR", "EUROPA KIOSKEN 25,00 kr") == nil)
        #expect(currency("EUR", "Alle priser i EUR") == "EUR")
        #expect(currency("EUR", "Kaffe €2") == "EUR")
        #expect(currency("USD", "COFFEE $2") == "USD")
        #expect(currency("GBP", "TEA £2") == "GBP")
        #expect(currency("DKK", "Alle priser i kr.") == "DKK")
        #expect(currency("SEK", "KAFFE 25kr") == "SEK")
        #expect(currency("DKK", "Kiosken\nCVR 12345678") == "DKK")
    }

    /// With a total, it may follow from the rest of the receipt, such as its language.
    @Test func aCurrencyWithATotalIsKept() async throws {
        #expect(values(.init(totalAmount: "99,95", currencyCode: "DKK"), "KAFFE 99,95").currencyCode == "DKK")
        // Also when the total is only read by the rules.
        let text = "Tak for besøget\nAT BETALE 99,95"
        let guess = values(.init(totalAmount: "125.00", currencyCode: "DKK"), text)
        #expect(guess.total == nil)
        #expect(guess.currencyCode == "DKK")
    }
}
