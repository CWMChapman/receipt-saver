import Foundation
import Testing
@testable import ReceiptCore

/// Runs `body` with a UserDefaults suite that is removed afterwards.
@MainActor
private func withDefaults(_ body: (UserDefaults) throws -> Void) rethrows {
    let suite = "TagLibraryTests-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    try body(defaults)
}

@MainActor
@Suite struct TagLibraryTests {
    @Test func tagLibraryStartsWithStarterTags() {
        withDefaults { defaults in
            let library = TagLibrary(defaults: defaults)
            #expect(library.tags.map(\.name) == ["HSA", "Warranty", "Tax"])
            #expect(library.tags.allSatisfy { !$0.colorName.isEmpty })
        }
    }

    @Test func renameTagPersists() {
        withDefaults { defaults in
            let library = TagLibrary(defaults: defaults)
            let color = library.tags.first { $0.name == "Tax" }!.colorName
            library.rename("Tax", to: "Taxes 2026")
            let reloaded = TagLibrary(defaults: defaults)
            #expect(reloaded.tags.map(\.name) == ["HSA", "Warranty", "Taxes 2026"])
            #expect(reloaded.tags.last?.colorName == color)
        }
    }

    @Test func addIgnoresDuplicatesAndRemovePersists() {
        withDefaults { defaults in
            let library = TagLibrary(defaults: defaults)
            library.add(TagPreference(name: "Gifts", colorName: "pink"))
            library.add(TagPreference(name: "hsa", colorName: "red"))
            library.remove("Warranty")
            let reloaded = TagLibrary(defaults: defaults)
            #expect(reloaded.tags.map(\.name) == ["HSA", "Tax", "Gifts"])
            #expect(reloaded.tags.first?.colorName == "green")
        }
    }
}
