import Foundation
import FoundationModels
import ReceiptCore

/// What the on-device model is asked to produce. Every field is optional so the model can say "not present".
@Generable
public struct ReceiptFieldsGuess: Sendable, Equatable {
    @Guide(description: "The store or merchant name as printed at the top of the receipt.")
    public var merchantName: String?

    @Guide(description: "The purchase date in yyyy-MM-dd format.")
    public var purchaseDateISO: String?

    @Guide(description: "The final total paid, including tax or VAT (moms), never a net, pre-tax or subtotal amount. Digits and decimal point only, for example 42.17.")
    public var totalAmount: String?

    @Guide(description: "The three-letter ISO 4217 currency code, for example USD.")
    public var currencyCode: String?

    @Guide(description: "The store's street address as printed on the receipt.")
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
        t = t.replacingOccurrences(of: #"^\s*(?:[$€£]|kr\.?|[A-Za-z]{3})\s*|\s*(?:[$€£]|kr\.?|[A-Za-z]{3})\s*$"#,
                                   with: "", options: [.regularExpression, .caseInsensitive])
        // "920,00" and "1.234,50" as well as "1,234.50".
        if let value = HeuristicExtractor.decimal(t) { return value }
        t = t.replacingOccurrences(of: ",", with: "")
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

    public init() {}

    public func extract(from text: String) async throws -> ExtractedFieldValues {
        let model = SystemLanguageModel.default
        guard case .available = model.availability else { throw Unavailable() }
        let session = LanguageModelSession(model: model, instructions: Self.instructions)
        let prompt = String(text.prefix(Self.maxCharacters))
        let response = try await session.respond(to: prompt, generating: ReceiptFieldsGuess.self)
        return ExtractedFieldValues(guess: response.content)
    }
}

/// Uses `primary`; if it throws, uses `fallback`; otherwise fills the primary's nil fields from the
/// fallback, and takes the fallback's total over the primary's. The fallback's total comes from a
/// line labelled TOTAL, which beats the model: on a receipt that also prints a pre-tax amount
/// (Danish "Netto") the model sometimes picks that one. The currency stays the primary's.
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
        result.merchantAddress = result.merchantAddress ?? backup.merchantAddress
        result.purchaseDate = result.purchaseDate ?? backup.purchaseDate
        result.currencyCode = result.currencyCode ?? backup.currencyCode
        result.recognizedText = result.recognizedText ?? backup.recognizedText
        result.barcodes = result.barcodes ?? backup.barcodes
        result.latitude = result.latitude ?? backup.latitude
        result.longitude = result.longitude ?? backup.longitude
        return result
    }
}
