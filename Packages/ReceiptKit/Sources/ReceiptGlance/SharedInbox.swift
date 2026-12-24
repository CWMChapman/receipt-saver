import Foundation

/// Files the share extension leaves for the app to import. A file is moved out of the way
/// before it is read, so one that takes the app down isn't read again at every launch, and
/// one that can't be read is set aside, not deleted: it may be the only copy.
public struct SharedInbox: Sendable {
    private let folder: URL
    private var trying: URL { folder.appendingPathComponent("Trying", isDirectory: true) }
    private var aside: URL { folder.appendingPathComponent("Set Aside", isDirectory: true) }

    public init(folder: URL) {
        self.folder = folder
    }

    /// Copies the file in. It is listed only once it is complete.
    public func add(copying source: URL, fallbackExtension: String) throws {
        let files = FileManager.default
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let ext = source.pathExtension.isEmpty ? fallbackExtension : source.pathExtension.lowercased()
        // Microseconds since 1970 have 16 digits until the year 2286, so names sort by age.
        let name = "\(Int(Date.now.timeIntervalSince1970 * 1_000_000))-\(UUID().uuidString).\(ext)"
        let partial = folder.appendingPathComponent(".\(name)")
        do {
            try files.copyItem(at: source, to: partial)
            try files.moveItem(at: partial, to: folder.appendingPathComponent(name))
        } catch {
            try? files.removeItem(at: partial)
            throw error
        }
    }

    /// The complete files, oldest first.
    public func files() -> [URL] {
        files(in: folder)
    }

    /// Call before reading a file. Read it, and remove or move it, at the returned place.
    public func begin(_ file: URL) throws -> URL {
        try move(file, to: trying)
    }

    /// Keeps a file that couldn't be read for the user to decide about.
    public func setAside(_ file: URL) throws {
        try move(file, to: aside)
    }

    /// Sets aside what was being read when the app last ended. Returns how many files.
    public func setAsideInterrupted() -> Int {
        files(in: trying).count { (try? setAside($0)) != nil }
    }

    public func setAsideFiles() -> [URL] {
        files(in: aside)
    }

    /// Queues a file again.
    public func putBack(_ file: URL) throws {
        try move(file, to: folder)
    }

    /// When a file from here was shared.
    public static func dateShared(_ file: URL) -> Date? {
        file.lastPathComponent.split(separator: "-").first.flatMap { Double($0) }
            .map { Date(timeIntervalSince1970: $0 / 1_000_000) }
    }

    /// What is left of copies the extension never finished.
    public func removeAbandonedCopies() {
        let files = FileManager.default
        let found = try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])
        for file in found ?? [] where file.lastPathComponent.hasPrefix(".") {
            let modified = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            if let modified, modified < .now.addingTimeInterval(-86_400) { try? files.removeItem(at: file) }
        }
    }

    private func files(in folder: URL) -> [URL] {
        let found = try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)
        return (found ?? [])
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) != true }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    @discardableResult
    private func move(_ file: URL, to folder: URL) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let place = folder.appendingPathComponent(file.lastPathComponent)
        try FileManager.default.moveItem(at: file, to: place)
        return place
    }

    public func remove(_ file: URL) throws {
        try FileManager.default.removeItem(at: file)
    }
}
