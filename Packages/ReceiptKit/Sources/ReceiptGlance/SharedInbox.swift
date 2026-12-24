import Foundation

/// Files the share extension leaves for the app to import.
public struct SharedInbox: Sendable {
    private let folder: URL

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
        let found = try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
        return (found ?? []).sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    public func remove(_ file: URL) throws {
        try FileManager.default.removeItem(at: file)
    }
}
