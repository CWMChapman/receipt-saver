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

    /// Chains named after an everyday word. Such a line may well be about something else
    /// ("Netto" labels the pre-tax amount), so it isn't enough to name the store.
    private static let everydayNames = [
        "Coop", "Davidsen", "Fakta", "Magasin", "Netto", "Normal", "POWER", "SPAR", "STARK", "Staples", "Target",
    ]

    private static let keys = Set(names.map(key))
    private static let everydayKeys = Set(everydayNames.map(key))
    /// The most lines a logo is split over.
    private static let nameLines = 3

    static func contains(_ name: String) -> Bool { keys.contains(key(name)) }

    /// The known store named at the top of a receipt, as printed; a name set on several lines
    /// is joined with spaces. The name must start on one of the first two lines and fill the
    /// lines it is on.
    static func name(in text: String) -> String? {
        let header = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .prefix(1 + nameLines)
        for start in header.indices.prefix(2) {
            for end in (start..<min(start + nameLines, header.endIndex)).reversed() {
                let joined = header[start...end].joined(separator: " ")
                if contains(joined), !everydayKeys.contains(key(joined)) { return joined }
            }
        }
        return nil
    }

    /// Whether one name is the other and more, such as a slogan.
    static func overlap(_ a: String, _ b: String) -> Bool {
        key(a).contains(key(b)) || key(b).contains(key(a))
    }

    /// Letters and digits only, lowercased: "SuperBrugsen" and "Super Brugsen" are the same.
    private static func key(_ name: String) -> String {
        String(name.lowercased().filter { $0.isLetter || $0.isNumber })
    }
}

/// What can be told from the shape of a line.
enum ReceiptText {
    /// Not part of a date or a phone number ("24.12.26", "12.34.56.78").
    private static let amount = #"(?<![\d.,])(?:\d{1,3}(?:[.,]\d{3})+|\d+)"#

    static func containsAmount(_ text: String) -> Bool {
        text.range(of: amount + #"[.,]\d{2}(?!\d|[.,]\d)"#, options: .regularExpression) != nil
    }

    /// "KAFFE 25,00", "RABAT 9,95-", "TOTAL 920,00DKK". Text recognition sometimes adds a
    /// space after the decimal mark.
    static func endsWithAmount(_ line: String) -> Bool {
        line.range(of: amount + #"[.,] ?\d{2}\D{0,4}$"#, options: .regularExpression) != nil
    }
}
