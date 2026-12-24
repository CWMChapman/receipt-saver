import Foundation
import Testing
import ReceiptGlance

@Suite struct SharedInboxTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    private func file(_ text: String, _ ext: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).\(ext)")
        try Data(text.utf8).write(to: url)
        return url
    }

    @Test func aMissingInboxIsEmpty() {
        #expect(SharedInbox(folder: root).files().isEmpty)
    }

    @Test func keepsOrderContentsAndExtension() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let inbox = SharedInbox(folder: root)
        for i in 0..<5 { try inbox.add(copying: file("\(i)", i == 0 ? "PDF" : "heic"), fallbackExtension: "jpeg") }
        let files = inbox.files()
        #expect(try files.map { try String(contentsOf: $0, encoding: .utf8) } == ["0", "1", "2", "3", "4"])
        #expect(files.map(\.pathExtension) == ["pdf", "heic", "heic", "heic", "heic"])
    }

    @Test func usesTheFallbackExtensionWhenThereIsNone() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let bare = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data("x".utf8).write(to: bare)
        let inbox = SharedInbox(folder: root)
        try inbox.add(copying: bare, fallbackExtension: "jpeg")
        #expect(inbox.files().map(\.pathExtension) == ["jpeg"])
    }

    @Test func aHalfCopiedFileIsNotListed() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: root.appendingPathComponent(".partial.heic"))
        #expect(SharedInbox(folder: root).files().isEmpty)
    }

    /// A file that took the app down must not be tried again by itself at the next launch.
    @Test func anInterruptedFileIsSetAsideNotRetried() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let inbox = SharedInbox(folder: root)
        try inbox.add(copying: file("bad", "pdf"), fallbackExtension: "pdf")
        try inbox.add(copying: file("good", "pdf"), fallbackExtension: "pdf")
        _ = try inbox.begin(inbox.files()[0])

        let relaunched = SharedInbox(folder: root)
        #expect(try relaunched.files().map { try String(contentsOf: $0, encoding: .utf8) } == ["good"])
        #expect(relaunched.setAsideInterrupted() == 1)
        #expect(relaunched.setAsideInterrupted() == 0)
        #expect(try relaunched.setAsideFiles().map { try String(contentsOf: $0, encoding: .utf8) } == ["bad"])
        #expect(relaunched.files().count == 1)

        try relaunched.putBack(relaunched.setAsideFiles()[0])
        #expect(try relaunched.files().map { try String(contentsOf: $0, encoding: .utf8) } == ["bad", "good"])
    }

    @Test func aFileThatCannotBeReadIsKept() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let inbox = SharedInbox(folder: root)
        try inbox.add(copying: file("locked", "pdf"), fallbackExtension: "pdf")
        try inbox.setAside(inbox.begin(inbox.files()[0]))
        #expect(inbox.files().isEmpty)
        let kept = try #require(inbox.setAsideFiles().first)
        #expect(abs(try #require(SharedInbox.dateShared(kept)).timeIntervalSinceNow) < 60)
        try inbox.remove(kept)
        #expect(inbox.setAsideFiles().isEmpty)
    }

    @Test func oldHalfCopiedFilesAreCleanedUp() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let old = root.appendingPathComponent(".old.pdf"), new = root.appendingPathComponent(".new.pdf")
        for url in [old, new] { try Data("x".utf8).write(to: url) }
        try FileManager.default.setAttributes([.modificationDate: Date.now.addingTimeInterval(-2 * 86_400)], ofItemAtPath: old.path)
        SharedInbox(folder: root).removeAbandonedCopies()
        #expect(!FileManager.default.fileExists(atPath: old.path))
        #expect(FileManager.default.fileExists(atPath: new.path))
    }

    @Test func removedFilesAreGone() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let inbox = SharedInbox(folder: root)
        try inbox.add(copying: file("a", "png"), fallbackExtension: "png")
        try inbox.add(copying: file("b", "png"), fallbackExtension: "png")
        try inbox.remove(inbox.files()[0])
        #expect(try inbox.files().map { try String(contentsOf: $0, encoding: .utf8) } == ["b"])
    }
}
