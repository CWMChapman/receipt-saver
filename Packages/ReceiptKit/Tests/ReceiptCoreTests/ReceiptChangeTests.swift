import CoreGraphics
import Foundation
import SwiftData
import Testing
@testable import ReceiptCore

private func makePage() -> CGImage {
    let ctx = CGContext(
        data: nil, width: 60, height: 120, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(CGColor(gray: 0.5, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: 60, height: 120))
    return ctx.makeImage()!
}

/// An in-memory container plus an ImageStore on a unique temp folder, removed afterwards.
private func withStore(_ body: (ReceiptStore) async throws -> Void) async throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("ReceiptChangeTests-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    try await body(ReceiptStore(
        modelContainer: try makeModelContainer(inMemory: true), imageStore: ImageStore(root: root)))
}

private func day(_ y: Int, _ m: Int, _ d: Int) -> Date {
    Calendar.current.date(from: DateComponents(year: y, month: m, day: d, hour: 12))!
}

/// "No further event" is checked by making one more known write and expecting its event next.
/// The time limit turns a missing event into a failure rather than a hang.
@Suite(.timeLimit(.minutes(1))) struct ReceiptChangeTests {
    @Test func createEmitsChanged() async throws {
        try await withStore { store in
            var events = store.changes.makeAsyncIterator()
            let id = try await store.createReceipt(pages: [makePage()], collection: .personal)
            #expect(await events.next() == .changed([id]))
        }
    }

    @Test func editEmitsChanged() async throws {
        try await withStore { store in
            var events = store.changes.makeAsyncIterator()
            let id = try await store.createReceipt(pages: [makePage()], collection: .personal)
            _ = await events.next()
            var edits = FieldEdits()
            edits.merchantName = "Target"
            try await store.applyUserEdits(edits, to: id)
            #expect(await events.next() == .changed([id]))
        }
    }

    @Test func deleteEmitsDeleted() async throws {
        try await withStore { store in
            var events = store.changes.makeAsyncIterator()
            let id = try await store.createReceipt(pages: [makePage()], collection: .personal)
            _ = await events.next()
            try await store.delete(id)
            #expect(await events.next() == .deleted([id]))
        }
    }

    @Test func renameTagEmitsEveryAffectedID() async throws {
        try await withStore { store in
            var events = store.changes.makeAsyncIterator()
            var ids: [UUID] = []
            for _ in 0..<3 {
                ids.append(try await store.createReceipt(pages: [makePage()], collection: .personal))
            }
            try await store.setTags(["HSA"], on: ids[0])
            try await store.setTags(["HSA"], on: ids[2])
            for _ in 0..<5 { _ = await events.next() }

            try await store.renameTag("HSA", to: "Health")
            #expect(await events.next() == .changed([ids[0], ids[2]]))
            try await store.setTags(["A"], on: ids[1])
            #expect(await events.next() == .changed([ids[1]]))
        }
    }

    @Test func noChangeNoEvent() async throws {
        try await withStore { store in
            var events = store.changes.makeAsyncIterator()
            let id = try await store.createReceipt(pages: [makePage()], collection: .personal)
            let other = try await store.createReceipt(pages: [makePage()], collection: .personal)
            for _ in 0..<2 { _ = await events.next() }
            try await store.setTags(["Tax"], on: other)
            _ = await events.next()

            try await store.renameTag("Nope", to: "Other")
            try await store.setTags(["A"], on: id)
            #expect(await events.next() == .changed([id]))
        }
    }

    @Test func importRecordEmitsChanged() async throws {
        try await withStore { store in
            var events = store.changes.makeAsyncIterator()
            let record = ReceiptRecord(Receipt())
            let outcome = try await store.importRecord(record)
            #expect(outcome == .added)
            #expect(await events.next() == .changed([record.id]))
        }
    }

    @Test func policyOnlySaveEmitsNothing() async throws {
        try await withStore { store in
            var events = store.changes.makeAsyncIterator()
            let id = try await store.createReceipt(pages: [makePage()], collection: .personal)
            _ = await events.next()
            let policy = MerchantPolicyRecord(MerchantPolicy())
            let outcome = try await store.importPolicy(policy)
            #expect(outcome == .added)
            try await store.setTags(["A"], on: id)
            #expect(await events.next() == .changed([id]))
        }
    }

    /// Two receipts, so a stray event for the first can't be mistaken for the last write's.
    @Test func sameReturnWindowEmitsNothing() async throws {
        try await withStore { store in
            var events = store.changes.makeAsyncIterator()
            let id = try await store.createReceipt(pages: [makePage()], collection: .personal)
            let other = try await store.createReceipt(pages: [makePage()], collection: .personal)
            _ = try await store.applyExtracted(
                ExtractedFieldValues(merchantName: "Target", purchaseDate: day(2026, 12, 1)), to: id)
            try await store.setReturnWindow(days: 30, forMerchantOf: id)
            for _ in 0..<4 { _ = await events.next() }
            let before = try #require(try await store.snapshot(id))
            #expect(before.returnByDate != nil)

            try await store.setReturnWindow(days: 30, forMerchantOf: id)
            try await store.setTags(["A"], on: other)
            #expect(await events.next() == .changed([other]))
            #expect(try await store.snapshot(id) == before)
        }
    }

    @Test func recomputeEmitsOnlyChangedReceipts() async throws {
        try await withStore { store in
            var events = store.changes.makeAsyncIterator()
            let settled = try await store.createReceipt(pages: [makePage()], collection: .personal)
            _ = try await store.applyExtracted(
                ExtractedFieldValues(merchantName: "Target", purchaseDate: day(2026, 12, 1)), to: settled)
            try await store.setReturnWindow(days: 30, forMerchantOf: settled)
            var missing = ReceiptRecord(Receipt())
            missing.merchantName = "Target"
            missing.purchaseDate = day(2026, 12, 5)
            _ = try await store.importRecord(missing)
            for _ in 0..<4 { _ = await events.next() }

            try await store.recomputeReturnByForAll()
            #expect(await events.next() == .changed([missing.id]))
        }
    }
}
