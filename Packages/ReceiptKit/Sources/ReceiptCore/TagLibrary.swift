import Foundation
import Observation

/// A tag as the app displays it. Receipts store only the name (`Receipt.tagNames`).
public struct TagPreference: Codable, Hashable, Sendable {
    public var name: String
    /// A system color name, e.g. "green".
    public var colorName: String

    public init(name: String, colorName: String) {
        self.name = name
        self.colorName = colorName
    }
}

/// The user's tag list, persisted as JSON in `UserDefaults`.
/// Names are unique ignoring case.
@MainActor
@Observable
public final class TagLibrary {
    public static let starterTags: [TagPreference] = [
        TagPreference(name: "HSA", colorName: "green"),
        TagPreference(name: "Warranty", colorName: "blue"),
        TagPreference(name: "Tax", colorName: "orange"),
    ]

    static let defaultsKey = "tagLibrary.v1"

    public private(set) var tags: [TagPreference]

    @ObservationIgnored private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.defaultsKey),
           let saved = try? JSONDecoder().decode([TagPreference].self, from: data) {
            tags = saved
        } else {
            tags = Self.starterTags
        }
    }

    /// Appends the tag. Ignored if the name is blank or already present (ignoring case).
    public func add(_ tag: TagPreference) {
        let name = tag.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, index(of: name) == nil else { return }
        tags.append(TagPreference(name: name, colorName: tag.colorName))
        persist()
    }

    public func remove(_ name: String) {
        guard let i = index(of: name) else { return }
        tags.remove(at: i)
        persist()
    }

    /// Renames in place, keeping the color. Ignored if the new name is blank
    /// or belongs to a different tag.
    public func rename(_ name: String, to newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let i = index(of: name) else { return }
        if let other = index(of: trimmed), other != i { return }
        tags[i].name = trimmed
        persist()
    }

    private func index(of name: String) -> Int? {
        let key = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return tags.firstIndex { $0.name.caseInsensitiveCompare(key) == .orderedSame }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(tags) {
            defaults.set(data, forKey: Self.defaultsKey)
        }
    }
}
