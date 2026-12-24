import Foundation
import ReceiptCore

/// A small rule-based fallback for when the on-device model is unavailable:
/// dates and addresses via `NSDataDetector`, the amount next to a TOTAL label, and the first
/// meaningful line, or a known store named near the top, as the merchant. It does not set `recognizedText`; the pipeline does.
public struct HeuristicExtractor: FieldExtractor {
    public init() {}

    public func extract(from text: String) async throws -> ExtractedFieldValues {
        let lines = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let total = Self.total(in: lines)
        return ExtractedFieldValues(
            merchantName: KnownStores.name(in: text) ?? Self.merchant(in: lines),
            merchantAddress: Self.address(in: text),
            purchaseDate: Self.date(in: text),
            total: total?.amount,
            currencyCode: total.flatMap { $0.currency ?? Self.impliedCurrency(in: text) }
        )
    }

    // MARK: Total

    private static let currency = #"(\$|€|£|kr\.?|DKK|SEK|NOK|EUR|USD|GBP)"#
    /// 1,234.56 or 1234.56 (US), 1.234,56 or 1234,56 (European).
    private static let number = #"(\d{1,3}(?:[.,]\d{3})+[.,]\d{2}|\d+[.,]\d{2})"#
    /// A TOTAL-style label, then only the amount, with an optional currency before or after it.
    /// "SUBTOTAL", "TOTAL SAVINGS", "TOTAL TAX", "TOTAL ITEMS 2" and the Danish pre-tax "Netto"
    /// don't match because another word or a bare count follows the label, or there is no label.
    /// The Danish labels ("I ALT", "AT BETALE", "TIL BETALING") are the tax-inclusive total.
    /// Anything after the amount other than ASCII letters and digits is ignored: text
    /// recognition sometimes adds stray marks there ("342,28šŚ").
    private static let totalLine = try! NSRegularExpression(
        pattern: #"^[^A-Za-z]*(?:GRAND TOTAL|TOTAL DUE|TOTAL|BALANCE DUE|AMOUNT DUE|I ALT|AT BETALE|TIL BETALING)[\s.:]*"#
            + currency + #"?\s*"# + number + #"\s*"# + currency + #"?[^A-Za-z0-9]*$"#,
        options: [.caseInsensitive])

    /// The last TOTAL line from the bottom of the receipt. Its currency comes from the symbol or
    /// code printed with it; a bare amount with a decimal point is taken as USD, as before;
    /// "kr" alone (Danish, Swedish or Norwegian) and a bare comma amount give no currency.
    private static func total(in lines: [String]) -> (amount: Decimal, currency: String?)? {
        lines.reversed().lazy.compactMap(totalAndCurrency).first
    }

    /// The amount if this is a TOTAL line.
    static func totalAmount(in line: String) -> Decimal? {
        totalAndCurrency(in: line)?.amount
    }

    private static func totalAndCurrency(in line: String) -> (amount: Decimal, currency: String?)? {
        let range = NSRange(line.startIndex..., in: line)
        guard let match = totalLine.firstMatch(in: line, range: range),
              let r = Range(match.range(at: 2), in: line),
              let amount = decimal(String(line[r])) else { return nil }
        let symbol = [1, 3].lazy.compactMap { Range(match.range(at: $0), in: line).map { String(line[$0]) } }.first
        return (amount, currencyCode(symbol: symbol, number: String(line[r])))
    }

    /// A Danish business registration number (CVR or SE number) means the receipt is Danish,
    /// so a total printed without a currency, or with the ambiguous "kr", is in DKK.
    private static let danishRegistration = try! NSRegularExpression(
        pattern: #"\b(?:CVR|SE)[\s.\-:]*(?:NR|NUMMER)?[\s.:]*\d{8}\b"#, options: [.caseInsensitive])

    static func impliedCurrency(in text: String) -> String? {
        let range = NSRange(text.startIndex..., in: text)
        return danishRegistration.firstMatch(in: text, range: range) == nil ? nil : "DKK"
    }

    /// The last "." or "," followed by exactly two digits is the decimal mark; other separators are grouping.
    static func decimal(_ number: String) -> Decimal? {
        guard number.count >= 3 else { return nil }
        let cut = number.index(number.endIndex, offsetBy: -3)
        guard [".", ","].contains(number[cut]) else { return nil }
        let whole = number[..<cut].filter(\.isNumber)
        let fraction = number[number.index(after: cut)...]
        guard !whole.isEmpty, fraction.allSatisfy(\.isNumber) else { return nil }
        return Decimal(string: "\(whole).\(fraction)", locale: Locale(identifier: "en_US_POSIX"))
    }

    private static func currencyCode(symbol: String?, number: String) -> String? {
        switch symbol?.uppercased() {
        case nil: return number.dropLast(2).last == "." ? "USD" : nil
        case "$": return "USD"
        case "€": return "EUR"
        case "£": return "GBP"
        case "KR", "KR.": return nil
        case let code?: return code
        }
    }

    // MARK: Date and address

    private static func firstMatch(in text: String, type: NSTextCheckingResult.CheckingType) -> NSTextCheckingResult? {
        guard let detector = try? NSDataDetector(types: type.rawValue) else { return nil }
        return detector.firstMatch(in: text, range: NSRange(text.startIndex..., in: text))
    }

    private static let numericDate = try! NSRegularExpression(pattern: #"\b(\d{1,2})/(\d{1,2})/(\d{2}|\d{4})\b"#)
    /// 2026-11-24.
    private static let isoDate = try! NSRegularExpression(pattern: #"\b(\d{4})-(\d{1,2})-(\d{1,2})\b"#)
    /// Day, month, four-digit year, separated alike by spaces, dashes or dots: "07 11 2026",
    /// "07-12-2026", "10.12.2026", the European order Danish receipts print.
    private static let dayMonthYear = try! NSRegularExpression(pattern: #"\b(\d{1,2})([ .\-])(\d{1,2})\2(\d{4})\b"#)
    /// A detector match only counts as a date if its text has a month name or a numeric date shape.
    private static let dateShape = try! NSRegularExpression(
        pattern: #"\d+[/.\-]\d+|jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec"#, options: [.caseInsensitive])

    /// "24. december 2026", "10. maj 2026" and "Dec 18, 2026", in Danish or English.
    private static let monthName = #"(january|januar|jan|february|februar|feb|march|marts|mar|april|apr|maj|may|june|juni|jun|july|juli|jul"#
        + #"|august|aug|september|sept|sep|oktober|october|okt|oct|november|nov|december|dec)(?!\p{L})"#
    private static let dayMonthNameYear = try! NSRegularExpression(
        pattern: #"\b(\d{1,2})\.?[ \t]*"# + monthName + #"\.?,?[ \t]*(\d{4})\b"#, options: [.caseInsensitive])
    private static let monthNameDayYear = try! NSRegularExpression(
        pattern: #"\b"# + monthName + #"\.?[ \t]*(\d{1,2}),?[ \t]+(\d{4})\b"#, options: [.caseInsensitive])

    /// Words before a date that isn't the purchase: until when something can be returned or
    /// used, or when it is picked up or delivered.
    private static let otherDate = try! NSRegularExpression(
        pattern: #"\b(?:inden|senest|byttes|ombyttes|bytte(?:dato|frist)|retur(?:dato|frist|neres)|udløb\w*|gyldig\w*(?! uden)"#
            + #"|afhent\w*|levering\w*|leveres|leveret|pick-?\s?up|deliver\w*|visit|appointment"#
            + #"|return(?:s|ed|able)? (?:by|before|until|date)|exchange(?:s|d)? (?:by|before|until)|until|expir\w*|valid(?! without))\b"#,
        options: [.caseInsensitive])
    /// The words right before the purchase date.
    private static let purchaseLabel =
        #"(?i)\b(?:dato|date|(?:ordre|købs|bon|salgs|faktura)dato)\W*$"#
    private static let time = #"(?:[01]?\d|2[0-3])[:.][0-5]\d"#
    /// A time after a date. Not a price, another date, or opening hours ("10:00 - 14:00").
    private static let timeAfter = #"(?i)^(?!\D{0,10}(?:kr|dkk|usd|eur|[$€£]))\D{0,10}"# + time
        + #"(?![.\d]*[/.\-]\d)(?!\s*[-–]\s*\d)"#

    /// The purchase date: of the dates that aren't something else, the first labelled as a date,
    /// or else the first with a time beside it, or else the first. Slashes are US order (MM/DD), but day first on a Danish receipt; the
    /// other order if that isn't a date. All independent of the device locale; the result is
    /// noon in the current time zone on the Gregorian calendar. Only if there is none does
    /// `NSDataDetector` get a say; its time-only matches (no day component) are ignored.
    private static func date(in text: String) -> Date? {
        let monthFirst = Shape(numericDate, year: 3, month: 1, day: 2)
        let dayFirst = Shape(numericDate, year: 3, month: 2, day: 1)
        let slashes = impliedCurrency(in: text) == "DKK" ? [dayFirst, monthFirst] : [monthFirst, dayFirst]
        // Stable: of the two readings of one date with slashes, the preferred one stays first.
        let found = datesWithRanges(in: text, slashes + [
            Shape(isoDate, year: 1, month: 2, day: 3), Shape(dayMonthYear, year: 4, month: 3, day: 1),
            Shape(dayMonthNameYear, year: 3, month: 2, day: 1), Shape(monthNameDayYear, year: 3, month: 1, day: 2),
        ]).enumerated().sorted {
            ($0.element.range.lowerBound, $0.offset) < ($1.element.range.lowerBound, $1.offset)
        }.map(\.element)
        let candidates = (found.isEmpty ? detectedDatesWithRanges(in: text) : found)
            .filter { !isOtherDate($0.range, in: text) }
        return (candidates.first { isLabelled($0.range, in: text) } ?? candidates.first { hasTimeBeside($0.range, in: text) } ?? candidates.first)?.date
    }

    private static func isLabelled(_ range: Range<String.Index>, in text: String) -> Bool {
        text[text.lineRange(for: range).lowerBound..<range.lowerBound].range(of: purchaseLabel, options: .regularExpression) != nil
    }

    private static func hasTimeBeside(_ range: Range<String.Index>, in text: String) -> Bool {
        let line = text.lineRange(for: range)
        return text[range.upperBound..<line.upperBound].range(of: timeAfter, options: .regularExpression) != nil
            || text[line.lowerBound..<range.lowerBound].range(of: #"(?<![\d.,])"# + time + #"(?::\d{2})?\D{0,6}$"#, options: .regularExpression) != nil
    }

    /// Whether a word for another date comes before this one on its line, or ends the line
    /// above it. "14 days from 24-12-2026" does name the purchase.
    private static func isOtherDate(_ range: Range<String.Index>, in text: String) -> Bool {
        func words(in part: Range<String.Index>) -> [NSTextCheckingResult] {
            otherDate.matches(in: text, range: NSRange(part, in: text))
        }
        let line = text.lineRange(for: range)
        if !words(in: line.lowerBound..<range.lowerBound).isEmpty {
            return text[line.lowerBound..<range.lowerBound]
                .range(of: #"(?i)\b(?:fra|efter|af|from|after|of)\W*$"#, options: .regularExpression) == nil
        }
        guard !hasTimeBeside(range, in: text), line.lowerBound > text.startIndex,
              !text[line.lowerBound..<range.lowerBound].contains(where: { $0.isLetter || $0.isNumber })
        else { return false }
        let above = text.lineRange(for: text.index(before: line.lowerBound)..<line.lowerBound)
        guard let last = words(in: above).last, let end = Range(last.range, in: text)?.upperBound else { return false }
        return !text[end..<above.upperBound].contains { $0.isLetter || $0.isNumber }
    }

    /// 24-11-26, 24.11.26. Not used to find the date, only to check one.
    private static let dayMonthShortYear = try! NSRegularExpression(pattern: #"\b(\d{1,2})([.\-])(\d{1,2})\2(\d{2})\b"#)

    /// Every date the text could be read to contain, for checking the model's answer. Slashes
    /// are read in both orders.
    static func possibleDates(in text: String) -> [Date] {
        (datesWithRanges(in: text, [
            Shape(numericDate, year: 3, month: 1, day: 2), Shape(numericDate, year: 3, month: 2, day: 1),
            Shape(isoDate, year: 1, month: 2, day: 3), Shape(dayMonthYear, year: 4, month: 3, day: 1),
            Shape(dayMonthShortYear, year: 4, month: 3, day: 1),
        ]) + detectedDatesWithRanges(in: text)).map(\.date)
    }

    /// The printed date the model misread as `date`, if it made one of the mistakes it is known
    /// for: swapping day and month, or taking the day from the time ("10 12 2026 16:20" as
    /// the 16th). Any other date stands, since it may be printed in a way not read here.
    static func correction(of date: Date, in text: String) -> Date? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        func parts(_ date: Date) -> DateComponents { calendar.dateComponents([.year, .month, .day], from: date) }
        let guess = parts(date)
        let printed = possibleDates(in: text)
        guard let day = guess.day, !printed.contains(where: { parts($0) == guess }) else { return nil }
        if let swapped = printed.first(where: {
            let p = parts($0)
            return p.year == guess.year && p.month == guess.day && p.day == guess.month
        }) { return swapped }

        let dateThenHour = #"\d{1,4}[ ./\-]\d{1,2}[ ./\-]\d{1,4}(?=\D{1,10}0?\#(day):\d{2})"#
        guard let r = text.range(of: dateThenHour, options: .regularExpression) else { return nil }
        return possibleDates(in: String(text[r])).first {
            parts($0).year == guess.year && parts($0).month == guess.month
        }
    }

    /// A way to print a date; `year`, `month` and `day` are capture groups.
    private struct Shape {
        let regex: NSRegularExpression
        let year, month, day: Int

        init(_ regex: NSRegularExpression, year: Int, month: Int, day: Int) {
            self.regex = regex
            self.year = year
            self.month = month
            self.day = day
        }
    }

    private static let months = ["jan", "feb", "mar", "apr", "maj", "jun", "jul", "aug", "sep", "okt", "nov", "dec"]

    private static func number(ofMonth name: String) -> Int? {
        let short = String(name.lowercased().prefix(3))
        let name = ["may": "maj", "oct": "okt"][short] ?? short
        return months.firstIndex(of: name).map { $0 + 1 }
    }

    /// The valid dates of these shapes, in the order of the shapes, then of the text.
    private static func datesWithRanges(in text: String, _ shapes: [Shape]) -> [(date: Date, range: Range<String.Index>)] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return shapes.flatMap { shape in
            shape.regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
                func part(_ i: Int) -> Int? {
                    Range(match.range(at: i), in: text).flatMap { Int(text[$0]) ?? number(ofMonth: String(text[$0])) }
                }
                guard let rawYear = part(shape.year), let month = part(shape.month), let day = part(shape.day),
                      let range = Range(match.range, in: text)
                else { return nil }
                let year = rawYear < 100 ? 2000 + rawYear : rawYear
                // Rejects month/day out of range and days the month doesn't have.
                // A house number and a postcode can look like a date, but not in these years.
                guard (2000...calendar.component(.year, from: .now) + 1).contains(year),
                      (1...12).contains(month), (1...31).contains(day),
                      let date = calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12)),
                      calendar.component(.day, from: date) == day
                else { return nil }
                return (date, range)
            }
        }
    }

    private static func detectedDatesWithRanges(in text: String) -> [(date: Date, range: Range<String.Index>)] {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue) else { return [] }
        return detector.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            guard let r = Range(match.range, in: text), let date = match.date else { return nil }
            let matched = String(text[r])
            guard dateShape.firstMatch(in: matched, range: NSRange(matched.startIndex..., in: matched)) != nil else { return nil }
            return (date, r)
        }
    }

    private static func address(in text: String) -> String? {
        guard let match = firstMatch(in: text, type: .address),
              let r = Range(match.range, in: text) else { return nil }
        return text[r].components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: ", ")
    }

    // MARK: Merchant

    private static let phone = try! NSRegularExpression(pattern: #"^\D{0,6}\(?\d{3}\)?[\s.\-]*\d{3}[\s.\-]*\d{4}$"#)
    private static let streetLine = try! NSRegularExpression(pattern: #"^\d+\s+[A-Za-z]"#)

    private static func merchant(in lines: [String]) -> String? {
        lines.first { line in
            guard line.contains(where: \.isLetter), !KnownStores.isGreeting(line) else { return false }
            let range = NSRange(line.startIndex..., in: line)
            if phone.firstMatch(in: line, range: range) != nil { return false }
            if streetLine.firstMatch(in: line, range: range) != nil { return false }
            if let m = firstMatch(in: line, type: .date), m.range.length == range.length { return false }
            if let m = firstMatch(in: line, type: .address), m.range.length == range.length { return false }
            return true
        }
    }
}
