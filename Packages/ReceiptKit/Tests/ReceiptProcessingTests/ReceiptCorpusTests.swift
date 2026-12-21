import CoreGraphics
import Foundation
import FoundationModels
import Testing
import ReceiptCore
@testable import ReceiptProcessing

// Real receipts in Fixtures/Receipts, each with the values a person would enter
// (expected.json). Real receipts carry personal details (card digits, where and when
// someone shopped), so the folder is git-ignored and stays on the developer's machine;
// without it both tests are skipped. Two checks:
//
// - `fallbackMatchesBaseline`: text recognition plus `HeuristicExtractor`, which are
//   deterministic. Every field must match except a receipt's `knownMisses`, and a known
//   miss that starts matching fails too, so the lists only ever shrink.
// - `modelScorecard` (opt-in: RECEIPT_EVAL=1): the full chain the app uses, on-device model
//   first. The model varies between runs, so each receipt is read RECEIPT_EVAL_RUNS times
//   (default 3) and the scorecard prints how often each field came out right. It never fails.
//
// To add a receipt: put the PDF in Fixtures/Receipts and add an entry to expected.json:
//
//   [{ "file": "store-2026-01-15.pdf", "merchant": "Store", "address": "Street 1, 1000 City",
//      "date": "2026-01-15", "total": "123.45", "currency": "DKK", "knownMisses": ["address"] }]
//
// then run the tests and list any fields the fallback gets wrong in its `knownMisses`.

/// One receipt's correct values. `total` is a decimal string ("920.00"); `date` is yyyy-MM-dd.
private struct ExpectedReceipt: Decodable, Sendable, CustomTestStringConvertible {
    let file: String
    let merchant: String
    let address: String
    let date: String
    let total: String
    let currency: String
    /// Fields the fallback currently gets wrong, by `Field` name. Remove one when a fix makes
    /// it pass; never add one to hide a regression.
    let knownMisses: [String]?

    var testDescription: String { file }
}

private enum Field: String, CaseIterable {
    case merchant, address, date, total, currency
}

private enum Corpus {
    static let directory = Bundle.module.resourceURL!
        .appendingPathComponent("Fixtures/Receipts", isDirectory: true)

    static let expectedURL = directory.appendingPathComponent("expected.json")

    /// Whether this machine has the (git-ignored) receipts.
    static var isAvailable: Bool { FileManager.default.fileExists(atPath: expectedURL.path) }

    /// Empty without the receipts; a malformed expected.json fails the tests rather than skipping them.
    static let receipts: [ExpectedReceipt] = {
        guard isAvailable else { return [] }
        return try! JSONDecoder().decode([ExpectedReceipt].self, from: Data(contentsOf: expectedURL))
    }()

    /// The page images the app would make on import: each PDF page at 2×, at most 4000 px
    /// on its longest side, on white (mirrors `render(_:)` in the app's ImportHandling.swift).
    static func pages(of receipt: ExpectedReceipt) throws -> [CGImage] {
        let url = directory.appendingPathComponent(receipt.file)
        let document = try #require(CGPDFDocument(url as CFURL), "\(receipt.file) is not a readable PDF")
        return try (1...max(1, document.numberOfPages)).map { number in
            let page = try #require(document.page(at: number))
            let box = page.getBoxRect(.cropBox).standardized
            let quarterTurns = ((page.rotationAngle / 90) % 4 + 4) % 4
            let size = quarterTurns % 2 == 0 ? box.size : CGSize(width: box.height, height: box.width)
            let scale = min(2, 4000 / max(size.width, size.height))
            let width = Int((size.width * scale).rounded()), height = Int((size.height * scale).rounded())
            let context = try #require(CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            context.interpolationQuality = .high
            context.scaleBy(x: scale, y: scale)
            context.concatenate(page.getDrawingTransform(
                .cropBox, rect: CGRect(origin: .zero, size: size), rotate: 0, preserveAspectRatio: true))
            context.clip(to: box)
            context.drawPDFPage(page)
            return try #require(context.makeImage())
        }
    }

    static func text(of receipt: ExpectedReceipt) async throws -> String {
        try await TextRecognizer().recognize(pages(of: receipt))
    }

    /// Letters and digits only, lowercased: "Eksempelvej 1, 1000 København" == "EKSEMPELVEJ 1 1000 KØBENHAVN".
    static func key(_ s: String?) -> String {
        String((s ?? "").lowercased().filter { $0.isLetter || $0.isNumber })
    }

    static func matches(_ field: Field, _ values: ExtractedFieldValues, _ expected: ExpectedReceipt) -> Bool {
        switch field {
        case .merchant: return key(values.merchantName) == key(expected.merchant)
        case .address: return key(values.merchantAddress) == key(expected.address)
        case .currency: return values.currencyCode == expected.currency
        case .total: return values.total == Decimal(string: expected.total, locale: Locale(identifier: "en_US_POSIX"))
        case .date:
            guard let date = values.purchaseDate else { return false }
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = .current
            let c = calendar.dateComponents([.year, .month, .day], from: date)
            return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0) == expected.date
        }
    }

    static func describe(_ field: Field, _ values: ExtractedFieldValues) -> String {
        switch field {
        case .merchant: values.merchantName ?? "nil"
        case .address: values.merchantAddress ?? "nil"
        case .currency: values.currencyCode ?? "nil"
        case .total: values.total.map { "\($0)" } ?? "nil"
        case .date: values.purchaseDate.map { $0.formatted(.iso8601.year().month().day()) } ?? "nil"
        }
    }
}

@Suite struct ReceiptCorpusTests {
    @Test(.enabled(if: Corpus.isAvailable, "no receipts in Fixtures/Receipts (kept local, see ReceiptCorpusTests.swift)"),
          arguments: Corpus.receipts)
    fileprivate func fallbackMatchesBaseline(_ receipt: ExpectedReceipt) async throws {
        let values = try await HeuristicExtractor().extract(from: Corpus.text(of: receipt))
        for field in Field.allCases {
            let id = "\(receipt.file).\(field.rawValue)"
            let ok = Corpus.matches(field, values, receipt)
            let known = receipt.knownMisses?.contains(field.rawValue) ?? false
            if !ok, !known {
                Issue.record("\(id): got \(Corpus.describe(field, values)), expected \(expected(field, receipt))")
            } else if ok, known {
                Issue.record("\(id) now passes: remove it from the receipt's knownMisses")
            }
        }
    }

    private func expected(_ field: Field, _ r: ExpectedReceipt) -> String {
        switch field {
        case .merchant: r.merchant
        case .address: r.address
        case .date: r.date
        case .total: r.total
        case .currency: r.currency
        }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["RECEIPT_EVAL"] != nil,
                   "set RECEIPT_EVAL=1 to run the on-device model scorecard"),
          .enabled(if: Corpus.isAvailable, "no receipts in Fixtures/Receipts"))
    func modelScorecard() async throws {
        try #require(SystemLanguageModel.default.isAvailable, "The on-device model isn't available")
        let runs = Int(ProcessInfo.processInfo.environment["RECEIPT_EVAL_RUNS"] ?? "") ?? 3
        let chain = ChainedExtractor(primary: ModelExtractor(), fallback: HeuristicExtractor())
        var lines = ["", "Receipt scorecard: correct runs out of \(runs), on-device model then fallback", ""]
        let header = ["receipt"] + Field.allCases.map(\.rawValue)
        lines.append(header.map { $0.padding(toLength: $0 == "receipt" ? 42 : 10, withPad: " ", startingAt: 0) }.joined())
        var totals = [Field: Int]()
        for receipt in Corpus.receipts {
            let text = try await Corpus.text(of: receipt)
            var hits = [Field: Int]()
            var misses: [String] = []
            for _ in 0..<runs {
                let values = try await chain.extract(from: text)
                for field in Field.allCases {
                    if Corpus.matches(field, values, receipt) {
                        hits[field, default: 0] += 1
                    } else {
                        misses.append("    \(field.rawValue): \(Corpus.describe(field, values).prefix(80))")
                    }
                }
            }
            for (field, n) in hits { totals[field, default: 0] += n }
            let cells = Field.allCases.map { "\(hits[$0] ?? 0)/\(runs)".padding(toLength: 10, withPad: " ", startingAt: 0) }
            lines.append(receipt.file.padding(toLength: 42, withPad: " ", startingAt: 0) + cells.joined())
            lines += Array(Set(misses)).sorted()
        }
        let all = Corpus.receipts.count * runs
        lines.append("")
        lines.append("all".padding(toLength: 42, withPad: " ", startingAt: 0)
            + Field.allCases.map { "\(totals[$0] ?? 0)/\(all)".padding(toLength: 10, withPad: " ", startingAt: 0) }.joined())
        print(lines.joined(separator: "\n"))
    }
}
