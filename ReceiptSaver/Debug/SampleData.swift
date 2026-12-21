#if DEBUG
import Foundation
import SwiftData
import ReceiptCore

/// Sample receipts for SwiftUI previews only: an in-memory container with six receipts
/// spread over three months, two of them in their return window.
enum SampleData {
    static let appModel: AppModel = {
        let container: ModelContainer
        do {
            container = try makeModelContainer(inMemory: true)
        } catch {
            fatalError("Preview container: \(error)")
        }
        insertSamples(into: container.mainContext)
        let images = ImageStore(root: FileManager.default.temporaryDirectory
            .appendingPathComponent("PreviewReceipts", isDirectory: true))
        return AppModel(modelContainer: container, imageStore: images)
    }()

    /// Writes straight to the preview context. Previews only; the app writes via `ReceiptStore`.
    static func insertSamples(into context: ModelContext, now: Date = .now) {
        let calendar = Calendar.current
        func daysAgo(_ n: Int) -> Date { calendar.date(byAdding: .day, value: -n, to: now) ?? now }
        func daysAhead(_ n: Int) -> Date {
            let day = calendar.date(byAdding: .day, value: n, to: calendar.startOfDay(for: now)) ?? now
            return day.addingTimeInterval(86_399)
        }

        let samples: [(merchant: String?, total: Decimal?, purchased: Date?, created: Date,
                       returnBy: Date?, status: ReturnStatus, review: Bool, tags: [String])] = [
            ("Target", 45.20, daysAgo(2), daysAgo(2), daysAhead(28), .open, false, []),
            ("Best Buy", 329.99, daysAgo(12), daysAgo(11), daysAhead(0), .open, false, ["Warranty"]),
            ("Walgreens", 18.47, daysAgo(5), daysAgo(5), nil, .none, false, ["HSA"]),
            (nil, nil, nil, daysAgo(1), nil, .none, true, []),
            ("Home Depot", 87.03, daysAgo(40), daysAgo(40), daysAgo(10), .open, false, ["Tax"]),
            ("Trader Joe's", 62.15, daysAgo(70), daysAgo(69), nil, .none, true, []),
        ]
        for sample in samples {
            let receipt = Receipt()
            receipt.merchantName = sample.merchant
            receipt.total = sample.total
            receipt.purchaseDate = sample.purchased
            receipt.createdAt = sample.created
            receipt.modifiedAt = sample.created
            receipt.returnByDate = sample.returnBy
            receipt.returnStatus = sample.status
            receipt.needsReview = sample.review
            receipt.tagNames = sample.tags
            receipt.recognizedText = sample.merchant ?? ""
            context.insert(receipt)
        }
        try? context.save()
    }
}
#endif
