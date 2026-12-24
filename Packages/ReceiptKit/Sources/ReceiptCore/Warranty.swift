import Foundation

/// A receipt's warranty, as reminders need it.
public struct Warranty: Sendable, Equatable {
    public var id: UUID
    public var merchantName: String?
    public var until: Date

    public init(id: UUID, merchantName: String?, until: Date) {
        self.id = id
        self.merchantName = merchantName
        self.until = until
    }

    /// The last second of the same day `years` later (28 February for 29 February).
    public static func end(purchase: Date, years: Int, calendar: Calendar) -> Date {
        endOfDay(calendar.date(byAdding: .year, value: years, to: purchase) ?? purchase, calendar: calendar)
    }

    public static func endOfDay(_ date: Date, calendar: Calendar) -> Date {
        ReturnWindow.returnBy(purchase: date, windowDays: 0, calendar: calendar)
    }
}
