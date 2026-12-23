import Foundation

/// Names of common chains, to settle what text recognition and the model get wrong at the top
/// of a receipt: a logo misread as a letter ("PJYSK"), or a slogan taken for part of the name.
/// Other stores work without being listed.
enum KnownStores {
    private static let names = [
        // Denmark
        "7-Eleven", "Apoteket", "Bauhaus", "Bilka", "Bog & idé", "Brugsen", "Coop", "Coop 365", "Dagli'Brugsen",
        "Davidsen", "Elgiganten", "Fakta", "Føtex", "H&M", "Harald Nyborg", "Imerco", "Irma", "jem & fix", "JYSK",
        "Kvickly", "Lidl", "Løvbjerg", "Magasin", "Matas", "MENY", "Min Købmand", "Netto", "Normal", "POWER",
        "REMA 1000", "Salling", "Silvan", "Sinful", "SPAR", "Sport 24", "Sportmaster", "STARK", "SuperBrugsen",
        "Thansen", "XL-BYG", "ALDI", "IKEA", "Flying Tiger Copenhagen", "Søstrene Grene",
        // United States
        "Best Buy", "Costco", "Costco Wholesale", "CVS", "CVS/pharmacy", "Home Depot", "The Home Depot", "Kroger",
        "Lowe's", "Macy's", "Safeway", "Staples", "Target", "Trader Joe's", "Walgreens", "Walmart",
        "Whole Foods", "Whole Foods Market",
    ]

    private static let keys = Set(names.map(key))
    /// The top of a receipt, where the store's name is.
    private static let headerLines = 8
    /// The most lines a logo is split over.
    private static let nameLines = 3

    static func contains(_ name: String) -> Bool { keys.contains(key(name)) }

    /// The known store named at the top of a receipt, as printed; a name set on several lines
    /// is joined with spaces. The name must fill its lines, except that the first line may go
    /// on after it ("REMA 1000 Aalborg").
    static func name(in text: String) -> String? {
        // The first amount ends the header: below it, "Netto" labels the pre-tax amount.
        let header = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .prefix(headerLines)
            .prefix { !ReceiptText.endsWithAmount($0) }
        for start in header.indices {
            for end in (start..<min(start + nameLines, header.endIndex)).reversed() {
                let joined = header[start...end].joined(separator: " ")
                if contains(joined) { return joined }
            }
        }
        let words = header.first?.split(separator: " ") ?? []
        return words.indices.reversed().lazy
            .map { words[...$0].joined(separator: " ") }
            .first(where: contains)
    }

    /// Letters and digits only, lowercased: "SuperBrugsen" and "Super Brugsen" are the same.
    private static func key(_ name: String) -> String {
        String(name.lowercased().filter { $0.isLetter || $0.isNumber })
    }
}

/// What can be told from the shape of a line.
enum ReceiptText {
    static func containsAmount(_ text: String) -> Bool { text.contains(/\d[.,] ?\d{2}(?!\d)/) }
    /// "KAFFE 25,00", "RABAT 9,95-", "TOTAL 920,00DKK".
    static func endsWithAmount(_ line: String) -> Bool { line.contains(/\d[.,] ?\d{2}\D{0,4}$/) }
}
