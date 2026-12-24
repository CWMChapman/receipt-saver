import CoreGraphics
import Foundation
import Testing
import ReceiptGlance
@testable import ReceiptCore

@Suite struct ReturnsSnapshotStoreTests {
    @Test func holdsOpenReturnsWhoseLastDayHasNotPassed() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ReceiptStore(modelContainer: try makeModelContainer(inMemory: true), imageStore: ImageStore(root: root))
        let now = Date.now
        let calendar = Calendar.current
        let page = CGContext(
            data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!.makeImage()!

        func add(_ name: String?, inDays days: Int?, _ status: ReturnStatus = .open) async throws -> UUID {
            let id = try await store.createReceipt(pages: [page], collection: .personal)
            var edits = FieldEdits()
            if let name { edits.merchantName = .some(name) }
            if let days {
                edits.returnByDate = .some(ReturnWindow.returnBy(purchase: now, windowDays: days, calendar: calendar))
            }
            try await store.applyUserEdits(edits, to: id)
            try await store.setReturnStatus(status, on: id)
            return id
        }
        let later = try await add("Later", inDays: 9)
        let today = try await add(nil, inDays: 0)
        _ = try await add("Passed", inDays: -1)
        _ = try await add("Returned", inDays: 4, .returned)
        _ = try await add("No date", inDays: nil)

        let snapshot = try await store.returnsSnapshot(now: now, calendar: calendar)
        #expect(snapshot.returns.map(\.id) == [today, later])
        #expect(snapshot.returns.map(\.store) == [nil, "Later"])
    }
}
