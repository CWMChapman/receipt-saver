import Foundation
import FoundationModels
import ReceiptCore

/// What the on-device model is asked to produce. Every field is optional so the model can say "not present".
@Generable
public struct ReceiptFieldsGuess: Sendable, Equatable {
    @Guide(description: "The store or merchant name as printed at the top of the receipt. Only the name, without a slogan or tagline.")
    public var merchantName: String?

    @Guide(description: "The purchase date in yyyy-MM-dd format.")
    public var purchaseDateISO: String?

    @Guide(description: "The final total paid, including tax or VAT (moms), never a net, pre-tax or subtotal amount. Digits and decimal point only, for example 42.17.")
    public var totalAmount: String?

    @Guide(description: "The three-letter ISO 4217 currency code, for example USD.")
    public var currencyCode: String?

    @Guide(description: "The store's street address, postcode and town, as printed near the top of the receipt.")
    public var storeAddress: String?

    public init(
        merchantName: String? = nil,
        purchaseDateISO: String? = nil,
        totalAmount: String? = nil,
        currencyCode: String? = nil,
        storeAddress: String? = nil
    ) {
        self.merchantName = merchantName
        self.purchaseDateISO = purchaseDateISO
        self.totalAmount = totalAmount
        self.currencyCode = currencyCode
        self.storeAddress = storeAddress
    }
}

private extension ReceiptFieldsGuess {
    init(partial: PartiallyGenerated) {
        self.init(
            merchantName: partial.merchantName ?? nil,
            purchaseDateISO: partial.purchaseDateISO ?? nil,
            totalAmount: partial.totalAmount ?? nil,
            currencyCode: partial.currencyCode ?? nil,
            storeAddress: partial.storeAddress ?? nil)
    }

    var fieldCount: Int {
        [merchantName, purchaseDateISO, totalAmount, currencyCode, storeAddress].count { $0 != nil }
    }
}

extension ExtractedFieldValues {
    /// Converts a model guess into typed values. Anything unparseable becomes nil.
    /// The date is noon in the current time zone, matching `HeuristicExtractor`.
    public init(guess: ReceiptFieldsGuess) {
        self.init(
            merchantName: Self.clean(guess.merchantName),
            merchantAddress: Self.clean(guess.storeAddress),
            purchaseDate: Self.date(fromISO: guess.purchaseDateISO),
            total: Self.decimal(from: guess.totalAmount),
            currencyCode: Self.currency(from: guess.currencyCode)
        )
    }

    private static func clean(_ s: String?) -> String? {
        guard let t = s?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        return t
    }

    private static func date(fromISO s: String?) -> Date? {
        guard let s = clean(s) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.isLenient = false
        guard let day = formatter.date(from: s) else { return nil }
        return calendar.date(bySettingHour: 12, minute: 0, second: 0, of: day)
    }

    private static func decimal(from s: String?) -> Decimal? {
        guard var t = clean(s) else { return nil }
        // A currency printed with the amount ("920,00DKK", "kr. 99,95", "$12.50") is not part of it.
        let currency = #"^\s*(?:[$€£]|kr\.?|[A-Za-z]{3})\s*|\s*(?:[$€£]|kr\.?|[A-Za-z]{3})\s*$"#
        t = t.replacingOccurrences(of: currency, with: "", options: [.regularExpression, .caseInsensitive])
        // "499,-" is whole kroner, not a refund.
        if let mark = t.range(of: #"[.,]\s*[-–—]+$"#, options: .regularExpression) {
            let whole = t[..<mark.lowerBound]
            guard whole.range(of: #"^(?:\d{1,3}(?:[., ]\d{3})+|\d+)$"#, options: .regularExpression) != nil else { return nil }
            return Decimal(string: whole.filter(\.isNumber))
        }
        // A refund, with the minus on either side of the amount or the currency.
        let isNegative = t.hasPrefix("-") || t.hasSuffix("-")
        t = t.trimmingCharacters(in: CharacterSet(charactersIn: "- "))
        t = t.replacingOccurrences(of: currency, with: "", options: [.regularExpression, .caseInsensitive])
        // "1 234,50"
        t = t.replacingOccurrences(of: #"(?<=\d) (?=\d{3}(?:\D|$))|(?<=[.,]) "#, with: "", options: .regularExpression)
        guard let value = amount(t) else { return nil }
        return isNegative ? -value : value
    }

    private static func amount(_ text: String) -> Decimal? {
        // "2 x 12.50" is not one amount.
        guard text.allSatisfy({ $0.isNumber || $0 == "." || $0 == "," }) else { return nil }
        // "920,00" and "1.234,50" as well as "1,234.50".
        if let value = HeuristicExtractor.decimal(text) { return value }
        // "49,5"
        let isDecimalComma = text.range(of: #"^\d+,\d$"#, options: .regularExpression) != nil
        let t = text.replacingOccurrences(of: ",", with: isDecimalComma ? "." : "")
        guard !t.isEmpty else { return nil }
        // Decimal(string:) accepts a numeric prefix, so require the whole string to be a number.
        let scanner = Scanner(string: t)
        scanner.locale = Locale(identifier: "en_US_POSIX")
        guard let value = scanner.scanDecimal(), scanner.isAtEnd else { return nil }
        return value
    }

    private static func currency(from s: String?) -> String? {
        guard let t = clean(s)?.uppercased(), t.count == 3,
              t.unicodeScalars.allSatisfy({ ("A"..."Z").contains($0) }) else { return nil }
        return t
    }
}

/// Extracts fields with the on-device language model.
public struct ModelExtractor: FieldExtractor {
    public struct Unavailable: Error, Sendable, Equatable {
        public init() {}
    }

    static let instructions = "Extract fields from receipt text. Return nil for anything not present."
    static let maxCharacters = 6_000
    /// The likeliest answer rather than a random one: these are facts to copy. A full answer
    /// takes about 80 tokens; the limit is for when the model doesn't stop, which otherwise
    /// lasts minutes.
    private static let options = GenerationOptions(samplingMode: .greedy, maximumResponseTokens: 300)

    public init() {}

    /// The guess as typed values, without what the receipt's text shows to be wrong.
    static func values(from guess: ReceiptFieldsGuess, text: String) -> ExtractedFieldValues {
        var values = ExtractedFieldValues(guess: guess)
        if let name = values.merchantName, name.count > 80 || isItem(name, in: text) {
            values.merchantName = nil
        }
        // A known store settles the name's extent, but doesn't replace a different name.
        if let known = KnownStores.name(in: text), values.merchantName.map({ KnownStores.extent(of: $0, isSettledBy: known) }) ?? true {
            values.merchantName = known
        }
        values.merchantAddress = values.merchantAddress.flatMap(address)
        if let date = values.purchaseDate, let correction = HeuristicExtractor.correction(of: date, in: text) {
            values.purchaseDate = correction
        }
        // A total or date that isn't printed is made up, and worse than none.
        if let total = values.total, !PrintedValues.contains(total: total, in: text) { values.total = nil }
        if let date = values.purchaseDate, !PrintedValues.contains(date: date, in: text) { values.purchaseDate = nil }
        // "kr" doesn't say which country's; a Danish registration number does.
        if ["NOK", "SEK"].contains(values.currencyCode), let implied = HeuristicExtractor.impliedCurrency(in: text) {
            values.currencyCode = implied
        }
        // With a total, the currency may follow from the rest of the receipt, such as its language.
        // Without one, here or for the rules to find, only a printed currency is worth keeping.
        if let currency = values.currencyCode, values.total == nil,
           !text.components(separatedBy: .newlines).contains(where: { HeuristicExtractor.totalAmount(in: $0) != nil }),
           !PrintedValues.contains(currency: currency, in: text) {
            values.currencyCode = nil
        }
        return values
    }

    /// Whether `name` is only printed on lines with an amount, so something bought.
    private static func isItem(_ name: String, in text: String) -> Bool {
        let lines = text.components(separatedBy: .newlines).filter { $0.localizedCaseInsensitiveContains(name) }
        return !lines.isEmpty && lines.allSatisfy(ReceiptText.endsWithAmount)
    }

    /// Without quotes and separators the model leaves around it. Nil if the model pasted more
    /// of the receipt than an address.
    private static func address(_ guess: String) -> String? {
        let trimmed = guess.trimmingCharacters(in: CharacterSet(charactersIn: "\"“”„‘’',;").union(.whitespacesAndNewlines))
        guard !trimmed.isEmpty, trimmed.count <= 120, !ReceiptText.containsAmount(trimmed) else { return nil }
        return trimmed
    }

    public func extract(from text: String) async throws -> ExtractedFieldValues {
        let model = SystemLanguageModel.default
        guard case .available = model.availability else { throw Unavailable() }
        let session = LanguageModelSession(model: model, instructions: Self.instructions)
        let prompt = String(text.prefix(Self.maxCharacters))
        // Streamed, so an answer cut off at the limit still gives the fields finished before it.
        var guess = ReceiptFieldsGuess()
        var finished = ReceiptFieldsGuess()
        var isComplete = false
        for try await snapshot in session.streamResponse(
            to: prompt, generating: ReceiptFieldsGuess.self, options: Self.options) {
            let next = ReceiptFieldsGuess(partial: snapshot.content)
            // Fields are written one at a time: a new one means the others are finished.
            if next.fieldCount > guess.fieldCount { finished = guess }
            guess = next
            isComplete = snapshot.rawContent.isComplete
        }
        if !isComplete { guess = finished }
        return Self.values(from: guess, text: text)
    }
}

/// Uses `primary`; if it throws, uses `fallback`; otherwise fills the primary's nil fields from the
/// fallback, and takes the fallback's total over the primary's. The fallback's total comes from a
/// line labelled TOTAL, which beats the model: on a receipt that also prints a pre-tax amount
/// (Danish "Netto") the model sometimes picks that one. The currency stays the primary's. The
/// fallback's address is also taken when it is the primary's and more: the model sometimes
/// leaves out the street.
public struct ChainedExtractor: FieldExtractor {
    private let primary: any FieldExtractor
    private let fallback: any FieldExtractor

    public init(primary: any FieldExtractor, fallback: any FieldExtractor) {
        self.primary = primary
        self.fallback = fallback
    }

    public func extract(from text: String) async throws -> ExtractedFieldValues {
        var result: ExtractedFieldValues
        do {
            result = try await primary.extract(from: text)
        } catch {
            return try await fallback.extract(from: text)
        }
        guard let backup = try? await fallback.extract(from: text) else { return result }
        result.total = backup.total ?? result.total
        result.merchantName = result.merchantName ?? backup.merchantName
        if let address = backup.merchantAddress, Self.adds(address, to: result.merchantAddress) {
            result.merchantAddress = address
        }
        result.purchaseDate = result.purchaseDate ?? backup.purchaseDate
        result.currencyCode = result.currencyCode ?? backup.currencyCode
        result.recognizedText = result.recognizedText ?? backup.recognizedText
        result.barcodes = result.barcodes ?? backup.barcodes
        result.latitude = result.latitude ?? backup.latitude
        result.longitude = result.longitude ?? backup.longitude
        return result
    }

    /// Whether `address` is all of `partial` and more, comparing letters and digits only.
    private static func adds(_ address: String, to partial: String?) -> Bool {
        guard let partial else { return true }
        func key(_ s: String) -> String { String(s.lowercased().filter { $0.isLetter || $0.isNumber }) }
        return key(address) != key(partial) && key(address).contains(key(partial))
    }
}
