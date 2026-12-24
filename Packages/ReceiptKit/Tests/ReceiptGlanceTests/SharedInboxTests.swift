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

    @Test func removedFilesAreGone() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let inbox = SharedInbox(folder: root)
        try inbox.add(copying: file("a", "png"), fallbackExtension: "png")
        try inbox.add(copying: file("b", "png"), fallbackExtension: "png")
        try inbox.remove(inbox.files()[0])
        #expect(try inbox.files().map { try String(contentsOf: $0, encoding: .utf8) } == ["b"])
    }
}
