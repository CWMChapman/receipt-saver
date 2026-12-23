import Foundation
import Testing
import ReceiptCore
@testable import ReceiptProcessing

@Suite struct KnownStoresTests {
    @Test func namesOnOneLine() {
        #expect(KnownStores.name(in: "JYSK\nEksempelvej 1") == "JYSK")
        #expect(KnownStores.name(in: "\n  Netto  \n") == "Netto")
        #expect(KnownStores.name(in: "THE HOME DEPOT\nMore saving.") == "THE HOME DEPOT")
    }

    // A logo set on two lines, with a slogan under it.
    @Test func nameAcrossLinesWithoutTheSlogan() {
        #expect(KnownStores.name(in: "Super\nBrugsen\nLidt mere omtanke\nEksempelvej 1") == "Super Brugsen")
    }

    @Test func firstLineMayGoOnAfterTheName() {
        #expect(KnownStores.name(in: "REMA 1000 Eksempelby\nEksempelvej 1") == "REMA 1000")
        #expect(KnownStores.name(in: "JYSK A/S") == "JYSK")
        // The longer name wins.
        #expect(KnownStores.name(in: "COSTCO WHOLESALE\n#123") == "COSTCO WHOLESALE")
    }

    @Test func onlyWholeNamesNearTheTopCount() {
        #expect(KnownStores.name(in: "Nettobutikken") == nil)
        #expect(KnownStores.name(in: "Eksempelkiosken\nSmager af Netto") == nil)
        #expect(KnownStores.name(in: "Kiosken\n1\n2\n3\n4\n5\n6\n7\nNetto") == nil)
        #expect(KnownStores.name(in: "") == nil)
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
        // An ordinary long address stays.
        let long = "4500 Industrial Oaks Blvd, Suite 210, Austin, TX 78735-1234"
        #expect(values(.init(storeAddress: long), "").merchantAddress == long)
    }

    // "kr" alone could be Danish, Swedish or Norwegian; a Danish registration number settles it.
    @Test func danishRegistrationSettlesKroner() {
        #expect(values(.init(currencyCode: "NOK"), "CVR.NR.12345678").currencyCode == "DKK")
        #expect(values(.init(currencyCode: "EUR"), "CVR.NR.12345678").currencyCode == "EUR")
        #expect(values(.init(currencyCode: "NOK"), "Org.nr 123 456 789").currencyCode == "NOK")
    }

    private func date(_ iso: String, printed text: String) -> String? {
        values(.init(purchaseDateISO: iso), text).purchaseDate.map {
            let c = Calendar.current.dateComponents([.year, .month, .day], from: $0)
            return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
        }
    }

    @Test func dateNotOnTheReceiptIsDropped() {
        // Day and month swapped; the 16 of the time taken for the day.
        #expect(date("2026-07-11", printed: "Bon: 123 07 11 2026 12:30:15") == nil)
        #expect(date("2026-12-16", printed: "Bon : 123 10 12 2026 16:20:10") == nil)
        #expect(date("2026-11-07", printed: "Bon: 123 07 11 2026 12:30:15") == "2026-11-07")
    }

    @Test func dateOnTheReceiptIsKept() {
        // Slashes can be either order; the model may know which from the rest of the receipt.
        #expect(date("2026-04-03", printed: "03/04/2026") == "2026-04-03")
        #expect(date("2026-03-04", printed: "03/04/2026") == "2026-03-04")
        // Any date printed will do, also with a short year or a month name.
        #expect(date("2026-11-24", printed: "Gavekort 2027-01-31\n24-11-26 12:42") == "2026-11-24")
        #expect(date("2026-12-18", printed: "Expires 01/31/2027\nDec 18, 2026") == "2026-12-18")
        // Nothing to check against.
        #expect(date("2026-12-18", printed: "Tak for besøget") == "2026-12-18")
    }
}
