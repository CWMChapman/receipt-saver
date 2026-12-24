import Foundation

/// Whether a value the model gave is printed in the receipt's text. The model sometimes makes
/// up a total, date or currency when the text has none.
enum PrintedValues {
    // MARK: Total

    /// Whether `amount` is printed, whichever side its minus is on, if any: "1.234,50",
    /// "1 234,50", "25, 00", "499,-". A whole number alone could be anything ("SIDE 1",
    /// "Eksempelvej 125"), so it needs a currency or a word for the total beside it.
    static func contains(total amount: Decimal, in text: String) -> Bool {
        // In hundredths; an amount with more decimals isn't one.
        let hundredths = NSDecimalNumber(decimal: abs(amount) * 100)
        guard hundredths == hundredths.rounding(accordingToBehavior: wholeNumber) else { return false }
        let digits = hundredths.stringValue
        let padded = String(repeating: "0", count: max(0, 3 - digits.count)) + digits
        let cents = String(padded.suffix(2))
        let whole = #"(?<!\d)(?<!\d[.,'’])"# + grouped(String(padded.dropLast(2)))
        let end = #"(?![.,]?\d)(?!\h?%)"#

        // "49,5" is 49.50.
        var decimals = cents.hasSuffix("0") ? "\(misreadable(cents.prefix(1)))[0O]?" : misreadable(cents)
        if cents == "00" { decimals = "(?:\(decimals)|[-–—]+)" }
        if matches(whole + #"\h?[.,]\h?"# + decimals + end, text) { return true }

        guard cents == "00" else { return false }
        return matches(currency + #"\h?[-:]?\h?"# + whole + end, text)
            || matches(whole + end + #"\h?"# + currency + #"(?!\h?\d)"#, text)
            || matches(totalLabel + #"[^\p{L}\d\n]*\n?[^\p{L}\d\n]*"# + whole + end + #"[^\p{L}\d\n]*$"#, text)
    }

    private static let wholeNumber = NSDecimalNumberHandler(
        roundingMode: .plain, scale: 0, raiseOnExactness: false, raiseOnOverflow: false,
        raiseOnUnderflow: false, raiseOnDivideByZero: false)
    private static let currency = #"(?:[$€£¥]|(?<!\p{L})(?:kr|DKK|SEK|NOK|EUR|USD|GBP|CHF|PLN|CAD|AUD|JPY)(?!\p{L})\.?)"#
    private static let totalLabel = #"(?<!\p{L})(?:total\p{L}{0,2}|i alt|at betale|til betaling|att betala|å betale|balance due"#
        + #"|amount due|amount|paid|beløb|betalt|sum|summa|summe|gesamt)(?!\p{L})"#

    /// A whole number, with or without separators between the thousands.
    private static func grouped(_ digits: String) -> String {
        var rest = Substring(digits), groups: [String] = []
        while !rest.isEmpty {
            groups.insert(misreadable(rest.suffix(3)), at: 0)
            rest = rest.dropLast(3)
        }
        return groups.joined(separator: #"(?:[.,'’]\h?|\h)?"#)
    }

    // MARK: Date

    /// Whether the text has the day, month and year of `date` side by side, in any order and
    /// with any separators or none, the month as a number or a name. A date printed without
    /// its year doesn't count: the model can only have made the year up.
    static func contains(date: Date, in text: String) -> Bool {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        guard let year = parts.year, let month = parts.month, let day = parts.day else { return false }

        func loose(_ n: Int) -> String { n < 10 ? "[0O]?\(n)" : misreadable(String(n)) }
        func padded(_ n: Int) -> String { misreadable(String(format: "%02d", n % 100)) }
        let (d, m, dd, mm, yy) = (loose(day), loose(month), padded(day), padded(month), padded(year))
        let yyyy = misreadable(String(year))
        // Text recognition can lose the space before the time: "24-10-202616:20".
        let lastYear = #"(?:\#(yyyy)(?:(?!\d)|(?=\d{1,2}[:.]\d{2}))|['’]?\#(yy)(?![:./\-]?\d))"#
        let firstYear = "(?:\(yyyy)|\(yy))"
        let gap = #"[ \t.,/\-–—]{1,3}"#
        let nth = #"(?:st|nd|rd|th)?"#
        let name = #"(?<!\p{L})(?:\#(monthNames[month - 1].joined(separator: "|")))(?!\p{L})"#
        // "Oct 24 16:20:10 CEST 2026"
        let time = #"(?:\d{1,2}:\d{2}(?::\d{2})?\h(?:[A-Z]{3,4}\h)?)?"#

        return [
            "\(d)\(gap)\(m)\(gap)\(lastYear)",
            "\(m)\(gap)\(d)\(gap)\(lastYear)",
            "\(firstYear)\(gap)\(m)\(gap)\(d)(?!\\d)",
            "\(d)\(nth)(?:\(gap))?(?:of\\h)?\(name)(?:\(gap))?\(lastYear)",
            "\(name)(?:\(gap))?\(d)\(nth)\(gap)\(time)\(lastYear)",
            "\(firstYear)(?:\(gap))?\(name)(?:\(gap))?\(d)(?!\\d)",
            // Digits only, the first also with a time after it: "20261024162010".
            "\(yyyy)\(mm)\(dd)(?=(?:\\d{4}(?:\\d{2})?)?(?!\\d))",
            "\(dd)\(mm)(?:\(yyyy)|\(yy))(?!\\d)",
            "\(yy)\(mm)\(dd)(?!\\d)",
        ].contains { matches(#"(?<!\d)"# + $0, text) }
    }

    /// The names and short names of each month in the languages receipts are likely to be in.
    private static let monthNames: [[String]] = {
        let calendars = ["da", "en_US", "en_GB", "sv", "nb", "de", "nl", "fr", "es", "it"].map {
            var calendar = Calendar(identifier: .gregorian)
            calendar.locale = Locale(identifier: $0)
            return calendar
        }
        return (0..<12).map { month in
            let names = calendars.flatMap { [$0.monthSymbols[month], $0.shortMonthSymbols[month]] }
                .map { $0.trimmingCharacters(in: .punctuationCharacters) }
            return Set(names + names.map { String($0.prefix(3)) }).sorted().map(NSRegularExpression.escapedPattern)
        }
    }()

    // MARK: Currency

    /// Whether the text names the currency, by its code or a symbol used for it, or has a
    /// registration number that implies it.
    static func contains(currency code: String, in text: String) -> Bool {
        if HeuristicExtractor.impliedCurrency(in: text) == code { return true }
        let symbol: String? = switch code {
        case "EUR": #"€|(?<!\p{L})euros?(?!\p{L})"#
        case "GBP": "£"
        case "JPY", "CNY": "¥"
        case "USD", "CAD", "AUD", "NZD": #"\$"#
        case "DKK", "SEK", "NOK": #"(?<!\p{L})kr(?!\p{L})"#
        default: nil
        }
        return matches(#"(?<!\p{L})\#(code)(?!\p{L})"#, text) || symbol.map { matches($0, text) } ?? false
    }

    // MARK: Matching

    /// The digits, also as the letters text recognition takes for them ("I2O,00"). Not a digit
    /// by itself, which would then match any such letter.
    private static func misreadable(_ digits: some StringProtocol) -> String {
        guard digits.count > 1 else { return String(digits) }
        return digits.map { ["0": "[0O]", "1": "[1Il]", "5": "[5S]", "8": "[8B]"][$0] ?? String($0) }.joined()
    }

    private static func matches(_ pattern: String, _ text: String) -> Bool {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .anchorsMatchLines]) else { return false }
        return regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }
}
