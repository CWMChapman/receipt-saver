import CoreGraphics
import Foundation
import ImageIO
import ReceiptCore
import UniformTypeIdentifiers

/// What a yearly export contains: the receipts bought that year, and what had to be left out.
public struct YearExportPlan: Sendable {
    public struct Entry: Sendable {
        public var record: ReceiptRecord
        /// The receipt's PDF, or empty if it has no images.
        public var fileName: String
    }

    public struct Total: Sendable {
        public var currencyCode: String
        public var amount: Decimal
    }

    /// Oldest first.
    public private(set) var entries: [Entry]
    /// Without returned purchases and their refunds. Never added across currencies.
    public let totals: [Total]
    /// Receipts that match the tag but have no purchase date, so no year.
    public let undated: Int
    public let withoutTotal: Int
    public let returned: Int
    private let refunds: Set<UUID>
    private let calendar: Calendar

    /// `tag` nil means every receipt.
    public init(records: [ReceiptRecord], year: Int, tag: String?, calendar: Calendar) {
        let tagged = records.filter { record in
            tag.map { tag in record.tagNames.contains { $0.caseInsensitiveCompare(tag) == .orderedSame } } ?? true
        }
        let chosen = tagged
            .filter { record in record.purchaseDate.map { calendar.component(.year, from: $0) == year } ?? false }
            .sorted { ($0.purchaseDate!, $0.createdAt) < ($1.purchaseDate!, $1.createdAt) }
        var taken: Set<String> = []
        entries = chosen.map { record in
            guard !record.pageFileNames.isEmpty else { return Entry(record: record, fileName: "") }
            let name = "\(Self.day(record.purchaseDate!, calendar)) \(Self.safeName(record.merchantName))"
            var candidate = name
            var n = 2
            // Most disks here ignore case, and take "ß" and "SS" for the same.
            while !taken.insert(candidate.folding(options: .caseInsensitive, locale: nil)).inserted {
                candidate = "\(name) \(n)"
                n += 1
            }
            return Entry(record: record, fileName: "\(candidate).pdf")
        }
        let refunds = Self.refundsOfReturned(chosen)
        totals = Dictionary(grouping: chosen.filter { $0.total != nil && $0.returnStatus != .returned && !refunds.contains($0.id) }, by: \.currencyCode)
            .map { Total(currencyCode: $0.key, amount: $0.value.reduce(0) { $0 + $1.total! }) }
            .sorted { $0.currencyCode < $1.currencyCode }
        undated = tagged.count { $0.purchaseDate == nil }
        withoutTotal = chosen.count { $0.total == nil }
        returned = chosen.count { $0.returnStatus == .returned || refunds.contains($0.id) }
        self.refunds = refunds
        self.calendar = calendar
    }

    /// The refund receipts that belong to a purchase marked as returned: from the same store or
    /// of the same amount, and no more than was paid. The purchase is already left out, so
    /// subtracting them too would count the return twice.
    private static func refundsOfReturned(_ records: [ReceiptRecord]) -> Set<UUID> {
        var purchases = records.compactMap { r in
            r.returnStatus == .returned && (r.total ?? 0) > 0 ? (record: r, left: r.total!) : nil
        }
        var found: Set<UUID> = []
        for refund in records where (refund.total ?? 0) < 0 && refund.returnStatus != .returned {
            let amount = -refund.total!
            let match = purchases.firstIndex { purchase in
                purchase.record.currencyCode == refund.currencyCode && amount <= purchase.left
                    && (amount == purchase.record.total
                        || refund.merchantName.map { purchase.record.merchantName?.caseInsensitiveCompare($0) == .orderedSame } == true)
            }
            if let match {
                purchases[match].left -= amount
                found.insert(refund.id)
            }
        }
        return found
    }

    /// The years that have receipts, newest first.
    public static func years(in records: [ReceiptRecord], calendar: Calendar) -> [Int] {
        Set(records.compactMap(\.purchaseDate).map { calendar.component(.year, from: $0) }).sorted(by: >)
    }

    mutating func removeFile(at index: Int) {
        entries[index].fileName = ""
    }

    func csv() -> String {
        var rows = [["date", "store", "total", "currency", "status", "tags", "notes", "file"]]
        for entry in entries {
            let r = entry.record
            rows.append([
                Self.day(r.purchaseDate!, calendar),
                ArchiveService.csvText(r.merchantName ?? ""),
                r.total.map { "\($0)" } ?? "",
                r.currencyCode,
                r.returnStatus == .returned ? "returned" : refunds.contains(r.id) ? "refund" : "",
                ArchiveService.csvText(r.tagNames.joined(separator: ";")),
                ArchiveService.csvText(r.notes ?? ""),
                entry.fileName,
            ])
        }
        rows.append([])
        for total in totals { rows.append(["Total", "", "\(total.amount)", total.currencyCode, "", "", "", ""]) }
        return rows.map { $0.map(ArchiveService.csvField).joined(separator: ",") + "\r\n" }.joined()
    }

    private static func day(_ date: Date, _ calendar: Calendar) -> String {
        date.formatted(Date.ISO8601FormatStyle(timeZone: calendar.timeZone).year().month().day())
    }

    /// The store's name without characters that Windows, macOS or iCloud Drive refuse.
    static func safeName(_ name: String?) -> String {
        let refused = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters).union(.newlines)
        var safe = (name ?? "").components(separatedBy: refused).joined(separator: " ")
            .split(separator: " ").joined(separator: " ")
        // A file name has room for 255 bytes; a letter can take several.
        while safe.utf8.count > 150 { safe.removeLast() }
        safe = safe.trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        return safe.isEmpty ? "Receipt" : safe
    }
}

public struct YearExportResult: Sendable {
    public var folder: URL
    public var receipts: Int
    public var undated: Int
    public var withoutTotal: Int
    /// Listed, but not in the totals.
    public var returned: Int
    /// Receipts listed without a PDF because an image is missing or unreadable.
    public var missingImages: Int
}

extension ArchiveService {
    public func years(calendar: Calendar) async throws -> [Int] {
        YearExportPlan.years(in: try await allRecords(), calendar: calendar)
    }

    /// Writes a folder named `name` (with " 2", " 3", ... if taken) in `parent`: one PDF per
    /// receipt and `Summary.csv`. Assembled under a hidden name, so a failure leaves nothing.
    @concurrent
    public func exportYear(
        _ year: Int, tag: String?, named name: String, to parent: URL, calendar: Calendar
    ) async throws -> YearExportResult {
        var plan = YearExportPlan(records: try await allRecords(), year: year, tag: tag, calendar: calendar)
        let fm = FileManager.default
        let staging = parent.appendingPathComponent(".ReceiptSaver Export \(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        do {
            var missing = 0
            for (index, entry) in plan.entries.enumerated() where !entry.fileName.isEmpty {
                let pages = entry.record.pageFileNames.map { imageURL($0, receipt: entry.record.id) }
                let file = staging.appendingPathComponent(entry.fileName)
                if try !Self.writePDF(of: pages, to: file) {
                    missing += 1
                    plan.removeFile(at: index)
                }
            }
            // The mark makes Excel read it as UTF-8.
            try Data(("\u{FEFF}" + plan.csv()).utf8)
                .write(to: staging.appendingPathComponent("Summary.csv"), options: .atomic)
            let folder = Self.uniqueFolder(in: parent, named: YearExportPlan.safeName(name))
            try fm.moveItem(at: staging, to: folder)
            return YearExportResult(
                folder: folder, receipts: plan.entries.count, undated: plan.undated,
                withoutTotal: plan.withoutTotal, returned: plan.returned, missingImages: missing)
        } catch {
            try? fm.removeItem(at: staging)
            throw error
        }
    }

    /// False, and no file, if any page can't be read. Throws if the file can't be written.
    private static func writePDF(of pages: [URL], to file: URL) throws -> Bool {
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data), let pdf = CGContext(consumer: consumer, mediaBox: nil, nil)
        else { throw CocoaError(.fileWriteUnknown) }
        for page in pages {
            let drawn = autoreleasepool { () -> Bool in
                guard let image = jpeg(of: page) else { return false }
                // As long as an A4 page at most; the image keeps all its pixels.
                let scale = min(1, 842 / CGFloat(max(image.width, image.height)))
                var box = CGRect(x: 0, y: 0, width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
                pdf.beginPage(mediaBox: &box)
                pdf.draw(image, in: box)
                pdf.endPage()
                return true
            }
            guard drawn else { return false }
        }
        pdf.closePDF()
        try data.write(to: file, options: .atomic)
        return true
    }

    /// PDFs store a JPEG as it is, but would unpack a HEIC to many times its size.
    private static func jpeg(of url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        guard CGImageDestinationFinalize(destination), let provider = CGDataProvider(data: data) else { return nil }
        return CGImage(
            jpegDataProviderSource: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}
