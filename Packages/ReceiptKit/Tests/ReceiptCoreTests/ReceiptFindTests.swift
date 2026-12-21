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

private func withStore(_ body: (ReceiptStore) async throws -> Void) async throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("ReceiptFindTests-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    try await body(ReceiptStore(
        modelContainer: try makeModelContainer(inMemory: true), imageStore: ImageStore(root: root)))
}

private func day(_ y: Int, _ m: Int, _ d: Int) -> Date {
    Calendar.current.date(from: DateComponents(year: y, month: m, day: d, hour: 12))!
}

@discardableResult
private func add(
    _ merchant: String, total: String? = nil, on date: Date? = nil,
    in collection: CollectionID = .personal, to store: ReceiptStore
) async throws -> UUID {
    let id = try await store.createReceipt(pages: [makePage()], collection: collection)
    var edits = FieldEdits()
    edits.merchantName = merchant
    if let total { edits.total = Decimal(string: total)! }
    if let date { edits.purchaseDate = date }
    try await store.applyUserEdits(edits, to: id)
    return id
}

@Suite struct ReceiptFindTests {
    @Test func searchMatchesLikeTheApp() async throws {
        try await withStore { store in
            let target = try await add("Target", total: "42.10", to: store)
            try await add("Costco", total: "12.00", to: store)
            #expect(try await store.search(text: "target", limit: 10).map(\.id) == [target])
            #expect(try await store.search(text: "42.10", limit: 10).map(\.id) == [target])
        }
    }

    @Test func searchCoversBothCollections() async throws {
        try await withStore { store in
            let mine = try await add("Target", on: day(2026, 2, 1), to: store)
            let family = try await add("Target", on: day(2026, 1, 1), in: .family, to: store)
            #expect(try await store.search(text: "target", limit: 10).map(\.id) == [mine, family])
        }
    }

    @Test func searchNewestFirstAndLimited() async throws {
        try await withStore { store in
            try await add("Target", on: day(2026, 1, 1), to: store)
            let march = try await add("Target", on: day(2026, 3, 1), to: store)
            let february = try await add("Target", on: day(2026, 2, 1), to: store)
            #expect(try await store.search(text: "Target", limit: 2).map(\.id) == [march, february])
        }
    }

    @Test func searchEmptyTextReturnsNothing() async throws {
        try await withStore { store in
            try await add("Target", to: store)
            #expect(try await store.search(text: "   ", limit: 10).isEmpty)
        }
    }

    @Test func recentRecordsNewestFirst() async throws {
        try await withStore { store in
            try await add("Target", on: day(2026, 1, 1), to: store)
            let march = try await add("Target", on: day(2026, 3, 1), to: store)
            let february = try await add("Target", on: day(2026, 2, 1), to: store)
            #expect(try await store.recentRecords(limit: 2).map(\.id) == [march, february])
        }
    }

    @Test func undatedReceiptsSortByWhenTheyWereAdded() async throws {
        try await withStore { store in
            let old = try await add("Target", on: day(2020, 1, 1), to: store)
            let undated = try await add("Target", to: store)
            #expect(try await store.recentRecords(limit: 5).map(\.id) == [undated, old])
        }
    }

    @Test func recordsForIDsSkipsMissing() async throws {
        try await withStore { store in
            let a = try await add("A", to: store)
            let b = try await add("B", to: store)
            #expect(try await store.records(for: [b, UUID(), a]).map(\.id) == [b, a])
        }
    }

    @Test func allReceiptIDsListsEveryReceipt() async throws {
        try await withStore { store in
            let a = try await add("A", to: store)
            let b = try await add("B", in: .family, to: store)
            #expect(try await store.allReceiptIDs() == [a, b])
        }
    }

    @Test func findSingleMatchOpens() async throws {
        try await withStore { store in
            let costco = try await add("Costco", to: store)
            try await add("Target", to: store)
            #expect(try await store.find(text: " costco ") == .open(costco))
        }
    }

    @Test func findSeveralShowsList() async throws {
        try await withStore { store in
            try await add("Target", to: store)
            try await add("Target", to: store)
            #expect(try await store.find(text: "Target") == .list("Target"))
        }
    }

    @Test func findNoneShowsList() async throws {
        try await withStore { store in
            try await add("Target", to: store)
            #expect(try await store.find(text: "Nowhere") == .list("Nowhere"))
        }
    }

    @Test func findEmptyTextShowsList() async throws {
        try await withStore { store in
            try await add("Target", to: store)
            #expect(try await store.find(text: "  ") == .list(""))
        }
    }

    @Test func findDropsFillerWords() async throws {
        try await withStore { store in
            let costco = try await add("Costco", to: store)
            try await add("Target", to: store)
            try await add("Target", to: store)
            #expect(try await store.find(text: "my Costco receipt") == .open(costco))
            #expect(try await store.find(text: "the Target receipt") == .list("Target"))
        }
    }

    @Test func findKeepsFillerWordsThatMatch() async throws {
        try await withStore { store in
            let the = try await add("The Home Depot", to: store)
            try await add("Home Depot", to: store)
            #expect(try await store.find(text: "The Home Depot") == .open(the))
        }
    }

    @Test func findOnlyFillerWordsShowsList() async throws {
        try await withStore { store in
            try await add("Target", to: store)
            #expect(try await store.find(text: "my receipt") == .list("my receipt"))
        }
    }

    @Test func findFillerRetryWithoutMatchKeepsThePhrase() async throws {
        try await withStore { store in
            try await add("Target", to: store)
            #expect(try await store.find(text: "my Nowhere receipt") == .list("my Nowhere receipt"))
        }
    }

    /// "the" and "receipt" are printed on many receipts; that must not pick one out.
    @Test func findIgnoresFillerWordsPrintedOnAReceipt() async throws {
        try await withStore { store in
            let old = try await add("Target", on: day(2024, 1, 1), to: store)
            _ = try await store.applyExtracted(
                ExtractedFieldValues(recognizedText: "Keep this receipt for the return"), to: old)
            try await add("Target", on: day(2026, 12, 1), to: store)
            #expect(try await store.find(text: "the Target receipt") == .list("Target"))
        }
    }

    @Test func findUsesFillerWordsTheUserWrote() async throws {
        try await withStore { store in
            let tagged = try await add("Target", to: store)
            try await store.setTags(["for mum"], on: tagged)
            try await add("Target", to: store)
            #expect(try await store.find(text: "Target for mum") == .open(tagged))
        }
    }
}
