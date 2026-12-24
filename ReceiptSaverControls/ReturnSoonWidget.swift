import ReceiptGlance
import SwiftUI
import WidgetKit

/// The next open returns, from the summary the app leaves in the App Group.
struct ReturnSoonWidget: Widget {
    private static var families: [WidgetFamily] {
        #if os(iOS)
        [.systemSmall, .systemMedium, .systemLarge, .accessoryCircular, .accessoryRectangular, .accessoryInline]
        #else
        [.systemSmall, .systemMedium, .systemLarge]
        #endif
    }

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: GlanceStorage.returnSoonKind, provider: ReturnSoonProvider()) { entry in
            ReturnSoonView(entry: entry)
                .containerBackground(.background, for: .widget)
        }
        .configurationDisplayName("Return Soon")
        .description("Shows which purchases to return next, and by when.")
        .supportedFamilies(Self.families)
    }
}

struct ReturnSoonEntry: TimelineEntry {
    let date: Date
    /// Soonest first. Nil when the app hasn't shared anything yet.
    let returns: [UpcomingReturn]?
}

struct ReturnSoonProvider: TimelineProvider {
    /// Two weeks of midnights; the app's own updates usually come long before the end.
    private static let maxMidnights = 14

    func placeholder(in context: Context) -> ReturnSoonEntry { Self.sample }

    func getSnapshot(in context: Context, completion: @escaping (ReturnSoonEntry) -> Void) {
        let entry = Self.entry(on: .now, from: Self.load())
        // The widget gallery shows what the widget is for, even with nothing to return.
        completion(context.isPreview && entry.returns?.isEmpty != false ? Self.sample : entry)
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ReturnSoonEntry>) -> Void) {
        let now = Date.now
        guard let snapshot = Self.load() else {
            // Usually the app has never run, but reading can also fail for a while.
            return completion(Timeline(
                entries: [Self.entry(on: now, from: nil)], policy: .after(now.addingTimeInterval(3600))))
        }
        let dates = snapshot.redrawDates(from: now, calendar: .current, limit: Self.maxMidnights)
        completion(Timeline(
            entries: dates.map { Self.entry(on: $0, from: snapshot) },
            policy: dates.count > 1 ? .atEnd : .never))
    }

    private static func load() -> ReturnsSnapshot? {
        GlanceStorage.snapshotURL.flatMap(ReturnsSnapshot.load(from:))
    }

    private static func entry(on date: Date, from snapshot: ReturnsSnapshot?) -> ReturnSoonEntry {
        ReturnSoonEntry(date: date, returns: snapshot?.upcoming(on: date, calendar: .current))
    }

    static var sample: ReturnSoonEntry {
        let now = Date.now
        let today = Calendar.current.startOfDay(for: now)
        func item(_ store: String, _ days: Int) -> UpcomingReturn {
            let by = Calendar.current.date(byAdding: .day, value: days, to: today) ?? now
            return UpcomingReturn(id: UUID(), store: store, returnBy: by)
        }
        return ReturnSoonEntry(date: now, returns: [item("Target", 2), item("Best Buy", 9), item("Home Depot", 24)])
    }
}
