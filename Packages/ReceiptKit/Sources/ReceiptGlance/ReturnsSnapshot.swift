import Foundation

/// One open return, as the widget shows it.
public struct UpcomingReturn: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    /// Nil when the receipt has no store name.
    public let store: String?
    /// The end of the last day.
    public let returnBy: Date

    public init(id: UUID, store: String?, returnBy: Date) {
        self.id = id
        self.store = store
        self.returnBy = returnBy
    }

    /// 0 on the last day.
    public func daysLeft(on date: Date, calendar: Calendar) -> Int {
        calendar.dateComponents(
            [.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: returnBy)).day ?? 0
    }
}

/// The open returns, soonest first. The app writes this to the App Group; the widget only reads it.
public struct ReturnsSnapshot: Codable, Sendable, Equatable {
    public let returns: [UpcomingReturn]

    public init(returns: [UpcomingReturn]) {
        self.returns = returns.sorted {
            ($0.returnBy, $0.id.uuidString) < ($1.returnBy, $1.id.uuidString)
        }
    }

    /// Those whose last day hasn't passed on `date`.
    public func upcoming(on date: Date, calendar: Calendar) -> [UpcomingReturn] {
        let today = calendar.startOfDay(for: date)
        return returns.filter { $0.returnBy >= today }
    }

    /// When the widget must be drawn again: now, then each midnight (at most `limit`) up to
    /// the one after which nothing is left.
    public func redrawDates(from now: Date, calendar: Calendar, limit: Int) -> [Date] {
        var dates = [now]
        var date = now
        while dates.count <= limit, !upcoming(on: date, calendar: calendar).isEmpty,
              let next = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: date)) {
            dates.append(next)
            date = next
        }
        return dates
    }

    /// Nil if there is no file yet, or it can't be read.
    public static func load(from url: URL) -> ReturnsSnapshot? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(ReturnsSnapshot.self, from: data)
    }

    /// Returns false, writing nothing, if the file already says the same.
    public func save(to url: URL) throws -> Bool {
        guard Self.load(from: url) != self else { return false }
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
        return true
    }
}
