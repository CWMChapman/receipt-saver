import Foundation
import ReceiptCore

/// The contents of `receipts.json`.
public struct ArchiveManifest: Codable, Equatable, Sendable {
    public static let currentFormatVersion = 1

    public var formatVersion: Int = ArchiveManifest.currentFormatVersion
    public var exportedAt: Date
    public var receipts: [ReceiptRecord]
    public var policies: [MerchantPolicyRecord]
    public var tags: [TagPreference]

    public init(formatVersion: Int = ArchiveManifest.currentFormatVersion, exportedAt: Date,
                receipts: [ReceiptRecord], policies: [MerchantPolicyRecord], tags: [TagPreference]) {
        self.formatVersion = formatVersion
        self.exportedAt = exportedAt
        self.receipts = receipts
        self.policies = policies
        self.tags = tags
    }
}

/// What an import did. Counts are receipts only; `tags` are the archive's tags, for the
/// caller to merge into `TagLibrary` on the main actor.
public struct ImportSummary: Equatable, Sendable {
    public var added: Int
    public var updated: Int
    /// The local copy was as new or newer and nothing needed repairing.
    public var skipped: Int
    /// The local copy was as new or newer, but was missing image files the archive had;
    /// those were copied in. (Not also counted in `skipped`.)
    public var repaired: Int
    /// Receipts that couldn't be imported (unreadable files, invalid file names); the rest
    /// of the archive was still imported.
    public var failed: Int
    public var tags: [TagPreference]

    public init(added: Int, updated: Int, skipped: Int, repaired: Int = 0, failed: Int = 0,
                tags: [TagPreference]) {
        self.added = added
        self.updated = updated
        self.skipped = skipped
        self.repaired = repaired
        self.failed = failed
        self.tags = tags
    }
}

public enum ArchiveError: Error, Equatable, Sendable {
    /// The archive was written by a newer version of the app.
    case unsupportedVersion
    /// The folder has no `receipts.json`.
    case missingManifest
    /// `receipts.json` could not be read or decoded; the detail says why.
    case unreadableManifest(String)
    /// A receipt names an image file that isn't a plain file name (e.g. "../x").
    case invalidFileName(String)
}

/// Exports everything to a self-contained folder and imports such folders back,
/// matching by id so that the newer `modifiedAt` wins and re-imports add nothing.
public struct ArchiveService: Sendable {
    static let manifestName = "receipts.json"
    static let csvName = "receipts.csv"
    static let imagesName = "images"
    static let csvHeader = "id,purchaseDate,merchant,total,currency,collection,tags,returnBy,returnStatus,notes"

    private let store: ReceiptStore
    private let images: ImageStore

    public init(store: ReceiptStore, images: ImageStore) {
        self.store = store
        self.images = images
    }

    func allRecords() async throws -> [ReceiptRecord] {
        try await store.allRecords()
    }

    func imageURL(_ fileName: String, receipt id: UUID) -> URL {
        images.url(for: fileName, receipt: id)
    }

    // MARK: - Export

    /// Writes `ReceiptSaver Export yyyy-MM-dd HHmm/` (with " 2", " 3", ... appended if
    /// taken) inside `parent`: `receipts.json`, `images/<id>/<files>` and `receipts.csv`.
    /// The folder is assembled under a hidden name and renamed at the end, so a failed
    /// export leaves nothing behind. Returns the folder.
    public func export(to parent: URL, tags: [TagPreference]) async throws -> URL {
        let exportedAt = Date.now
        let receipts = try await store.allRecords()
        let policies = try await store.allPolicies()
        let manifest = ArchiveManifest(exportedAt: exportedAt, receipts: receipts, policies: policies, tags: tags)

        let fm = FileManager.default
        let staging = parent.appendingPathComponent(".ReceiptSaver Export \(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        do {
            try Self.encoder().encode(manifest)
                .write(to: staging.appendingPathComponent(Self.manifestName), options: .atomic)
            let imagesFolder = staging.appendingPathComponent(Self.imagesName, isDirectory: true)
            try fm.createDirectory(at: imagesFolder, withIntermediateDirectories: false)
            for receipt in receipts {
                let source = images.folder(for: receipt.id)
                guard fm.fileExists(atPath: source.path) else { continue }
                let dest = imagesFolder.appendingPathComponent(receipt.id.uuidString, isDirectory: true)
                try fm.createDirectory(at: dest, withIntermediateDirectories: false)
                for file in try ImageStore.regularFiles(in: source) {
                    try fm.copyItem(at: file, to: dest.appendingPathComponent(file.lastPathComponent))
                }
            }
            try Data(Self.csv(receipts).utf8)
                .write(to: staging.appendingPathComponent(Self.csvName), options: .atomic)

            let final = Self.uniqueFolder(in: parent, named: Self.folderName(for: exportedAt))
            try fm.moveItem(at: staging, to: final)
            return final
        } catch {
            try? fm.removeItem(at: staging)
            throw error
        }
    }

    // MARK: - Import

    /// Imports `receipts.json` from an export folder. Policies first, then receipts, each
    /// matched by id: a new id is added, an existing one is replaced only if the archive's
    /// `modifiedAt` is newer, and anything else is skipped. Image files are copied byte for
    /// byte: an added receipt takes whatever the archive has; an updated receipt keeps its
    /// local images unless the archive has every page it names; and for any receipt not
    /// fully copied, page files (and the thumbnail) missing locally are copied in from the
    /// archive if it has them, so a later complete archive repairs an earlier partial import.
    ///
    /// A receipt that fails (unreadable files, a file name that isn't a plain name) is
    /// counted in `failed` and the rest are still imported. Reads are coordinated
    /// (`NSFileCoordinator`), and iCloud placeholders are asked to download; a file that is
    /// still missing counts as absent, not as a failure. If any policy changed, return-by
    /// dates of the other local receipts are recomputed afterwards, even if a policy fails.
    public func importArchive(at folder: URL) async throws -> ImportSummary {
        let manifest = try Self.coordinatedRead(at: folder) { folder in
            Self.requestDownloads(in: folder)
            return try Self.readManifest(in: folder)
        }

        var policyChanged = false
        do {
            for policy in manifest.policies {
                if try await store.importPolicy(policy) != .skipped { policyChanged = true }
            }
        } catch {
            // The policies saved so far stay saved and a re-import would skip them, so apply them now.
            if policyChanged { try? await store.recomputeReturnByForAll() }
            throw error
        }

        var summary = ImportSummary(added: 0, updated: 0, skipped: 0, tags: manifest.tags)
        var importedIDs: Set<UUID> = []
        for record in manifest.receipts {
            let result: ReceiptImportResult
            do {
                result = try await importReceipt(record, from: folder)
            } catch {
                summary.failed += 1
                continue
            }
            switch result {
            case .added: summary.added += 1
            case .updated: summary.updated += 1
            case .skipped: summary.skipped += 1
            case .repaired: summary.repaired += 1
            }
            if result == .added || result == .updated { importedIDs.insert(record.id) }
        }

        // After the receipts, so a recompute can't bump a local receipt's modifiedAt
        // past the archive's newer copy and make the import skip it.
        if policyChanged {
            try await store.recomputeReturnByForAll(excluding: importedIDs)
        }
        return summary
    }

    private enum ReceiptImportResult {
        case added, updated, skipped, repaired
    }

    private func importReceipt(_ record: ReceiptRecord, from folder: URL) async throws -> ReceiptImportResult {
        // Before any path is built from them.
        for name in record.pageFileNames where !Self.isPlainFileName(name) {
            throw ArchiveError.invalidFileName(name)
        }
        let planned = try await store.importOutcome(for: record)
        let source = folder
            .appendingPathComponent(Self.imagesName, isDirectory: true)
            .appendingPathComponent(record.id.uuidString, isDirectory: true)

        guard planned != .skipped else {
            // Keep the local record; only fill in image files it names but lacks.
            guard let local = try await store.snapshot(record.id) else { return .skipped }
            let copied = try repairImages(named: local.pageFileNames, of: record.id, from: source)
            return copied > 0 ? .repaired : .skipped
        }

        // Files first, so a saved record never points at missing images. An added receipt
        // takes whichever of its pages and thumbnail the archive has; an updated one keeps its local folder unless the
        // archive's folder is complete, so a damaged archive can't replace good images.
        let copied = try Self.coordinatedRead(at: source) { source -> Bool in
            guard FileManager.default.fileExists(atPath: source.path) else { return false }
            Self.requestDownloads(in: source)
            let available = Set(try ImageStore.regularFiles(in: source).map(\.lastPathComponent))
            guard planned == .added || record.pageFileNames.allSatisfy(available.contains) else { return false }
            try images.importFiles(
                named: record.pageFileNames + [ImageStore.thumbnailName], from: source, for: record.id)
            return true
        }
        let outcome: ImportOutcome
        do {
            outcome = try await store.importRecord(record)
        } catch {
            if planned == .added, copied { try? images.deleteAll(for: record.id) }
            throw error
        }
        if !copied {
            _ = try repairImages(named: record.pageFileNames, of: record.id, from: source)
        }
        switch outcome {
        case .added: return .added
        case .updated: return .updated
        case .skipped: return .skipped
        }
    }

    /// Copies the named page files, plus the thumbnail, that the receipt's local folder
    /// lacks and the archive folder has. Returns how many were copied.
    private func repairImages(named pageNames: [String], of id: UUID, from source: URL) throws -> Int {
        let local = images.folder(for: id)
        let missing = (pageNames + [ImageStore.thumbnailName]).filter {
            !FileManager.default.fileExists(atPath: local.appendingPathComponent($0).path)
        }
        guard !missing.isEmpty else { return 0 }
        return try Self.coordinatedRead(at: source) { source in
            guard FileManager.default.fileExists(atPath: source.path) else { return 0 }
            Self.requestDownloads(in: source)
            return try images.copyMissingFiles(missing, from: source, for: id)
        }
    }

    /// A single path component that names a visible file: not empty, no "/" or NUL, not
    /// starting with "." (which also rules out "." and ".."). Archive file names must pass
    /// before they are joined to any path.
    public static func isPlainFileName(_ name: String) -> Bool {
        ImageStore.isPlainFileName(name)
    }

    /// Runs `body` inside a coordinated read of `url` (`.withoutChanges`), so a sync
    /// provider or another app writing the folder finishes first.
    static func coordinatedRead<T>(at url: URL, _ body: (URL) throws -> T) throws -> T {
        var coordinationError: NSError?
        var result: Result<T, any Error>?
        NSFileCoordinator(filePresenter: nil).coordinate(
            readingItemAt: url, options: .withoutChanges, error: &coordinationError
        ) { url in
            result = Result { try body(url) }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw CocoaError(.fileReadUnknown) }
        return try result.get()
    }

    /// For an iCloud Drive folder: asks to download every not-yet-downloaded item directly
    /// inside it (legacy `.name.icloud` placeholders, and dataless files). Doesn't wait;
    /// anything still missing when read is treated as absent.
    static func requestDownloads(in folder: URL) {
        let fm = FileManager.default
        guard fm.isUbiquitousItem(at: folder),
              let names = try? fm.contentsOfDirectory(atPath: folder.path)
        else { return }
        for name in names {
            let url: URL
            if name.hasPrefix("."), name.hasSuffix(".icloud"), name.count > ".icloud".count + 1 {
                url = folder.appendingPathComponent(String(name.dropFirst().dropLast(".icloud".count)))
            } else {
                url = folder.appendingPathComponent(name)
                let status = try? url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey])
                    .ubiquitousItemDownloadingStatus
                guard status == .notDownloaded else { continue }
            }
            try? fm.startDownloadingUbiquitousItem(at: url)
        }
    }

    // MARK: - Manifest

    private struct VersionHeader: Decodable {
        var formatVersion: Int
    }

    /// Checks the version before decoding the rest, so a newer format is reported as
    /// such rather than as a decoding failure.
    static func readManifest(in folder: URL) throws -> ArchiveManifest {
        let url = folder.appendingPathComponent(manifestName)
        guard FileManager.default.fileExists(atPath: url.path) else { throw ArchiveError.missingManifest }
        let decoder = decoder()
        do {
            let data = try Data(contentsOf: url)
            let header = try decoder.decode(VersionHeader.self, from: data)
            guard header.formatVersion <= ArchiveManifest.currentFormatVersion else {
                throw ArchiveError.unsupportedVersion
            }
            return try decoder.decode(ArchiveManifest.self, from: data)
        } catch let error as ArchiveError {
            throw error
        } catch {
            throw ArchiveError.unreadableManifest(String(describing: error))
        }
    }

    static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(ArchiveDate.string(from: date))
        }
        return encoder
    }

    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let string = try container.decode(String.self)
            guard let date = ArchiveDate.date(from: string) else {
                throw DecodingError.dataCorruptedError(
                    in: container, debugDescription: "Not an ISO 8601 date: \(string)")
            }
            return date
        }
        return decoder
    }

    // MARK: - Folder name

    static func folderName(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd HHmm"
        return "ReceiptSaver Export \(formatter.string(from: date))"
    }

    static func uniqueFolder(in parent: URL, named name: String) -> URL {
        var candidate = parent.appendingPathComponent(name, isDirectory: true)
        var n = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = parent.appendingPathComponent("\(name) \(n)", isDirectory: true)
            n += 1
        }
        return candidate
    }

    // MARK: - CSV (export only)

    /// RFC 4180: CRLF line endings, and a field containing a comma, quote, CR or LF is
    /// quoted with its quotes doubled. Dates are local `yyyy-MM-dd`; tags are joined with `;`.
    static func csv(_ receipts: [ReceiptRecord]) -> String {
        let day = Date.ISO8601FormatStyle(timeZone: .current).year().month().day()
        var lines = [csvHeader]
        for r in receipts {
            let fields: [String] = [
                r.id.uuidString,
                r.purchaseDate.map { $0.formatted(day) } ?? "",
                csvText(r.merchantName ?? ""),
                r.total.map { "\($0)" } ?? "",
                r.currencyCode,
                r.collection.rawValue,
                csvText(r.tagNames.joined(separator: ";")),
                r.returnByDate.map { $0.formatted(day) } ?? "",
                r.returnStatus.rawValue,
                csvText(r.notes ?? ""),
            ]
            lines.append(fields.map(csvField).joined(separator: ","))
        }
        return lines.map { $0 + "\r\n" }.joined()
    }

    /// Free text for a CSV cell. Text that starts with "=", "+", "-", "@", a tab or a
    /// return gets a leading "'", so a spreadsheet shows it as text instead of running it
    /// as a formula (a merchant name read from a receipt could be "=HYPERLINK(...)").
    static func csvText(_ value: String) -> String {
        guard let first = value.unicodeScalars.first, "=+-@\t\r".unicodeScalars.contains(first)
        else { return value }
        return "'" + value
    }

    static func csvField(_ value: String) -> String {
        guard value.contains(where: { $0 == "," || $0 == "\"" || $0 == "\r" || $0 == "\n" || $0 == "\r\n" })
        else { return value }
        return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}

/// ISO 8601 in UTC with as many fractional-second digits as it takes to give back the
/// exact same `Date`, e.g. `2026-12-20T15:04:05.123456835746765Z`. Millisecond precision
/// would change `createdAt`/`modifiedAt` on a round trip and break newer-wins comparisons.
enum ArchiveDate {
    static func string(from date: Date) -> String {
        let t = date.timeIntervalSinceReferenceDate
        let whole = t.rounded(.down)
        // Exact for |t| >= 1 (Sterbenz), i.e. every date not within a second of 2001-01-01.
        let fraction = t - whole
        let base = Date(timeIntervalSinceReferenceDate: whole).formatted(.iso8601)
        guard fraction > 0, base.hasSuffix("Z") else { return base }
        return String(base.dropLast()) + "." + fractionDigits(fraction) + "Z"
    }

    static func date(from string: String) -> Date? {
        let whole = Date.ISO8601FormatStyle()
        guard let dot = string.firstIndex(of: "."), string.hasSuffix("Z") else {
            return (try? whole.parse(string))
                ?? (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(string))
        }
        let digits = string[string.index(after: dot)..<string.index(before: string.endIndex)]
        guard !digits.isEmpty, digits.allSatisfy(\.isASCII), digits.allSatisfy(\.isNumber),
              let base = try? whole.parse(String(string[..<dot]) + "Z"),
              let fraction = Double("0." + digits)
        else { return nil }
        return Date(timeIntervalSinceReferenceDate: base.timeIntervalSinceReferenceDate + fraction)
    }

    /// The digits after "0." of the shortest decimal that parses back to exactly `fraction`.
    static func fractionDigits(_ fraction: Double) -> String {
        let shortest = "\(fraction)" // e.g. "0.25" or "1.5e-05"
        guard let e = shortest.firstIndex(of: "e") else {
            return String(shortest.drop { $0 != "." }.dropFirst())
        }
        let mantissa = shortest[..<e].filter(\.isNumber)
        let exponent = -(Int(shortest[shortest.index(after: e)...]) ?? 0) // "e-05" -> 5
        return String(repeating: "0", count: max(exponent - 1, 0)) + mantissa
    }
}
