import Foundation

public struct ActivityDay: Identifiable, Equatable, Sendable {
    public let date: Date
    public let steps: Int?
    public let distanceMeters: Double?
    public var id: Date { date }
}

public struct ActivityWeek: Equatable, Sendable {
    /// Oldest first, ending with today's local calendar interval.
    public let intervals: [DateInterval]

    public init?(now: Date, calendar: Calendar) {
        var date = now
        var days: [DateInterval] = []
        for _ in 0..<7 {
            guard let interval = calendar.dateInterval(of: .day, for: date) else { return nil }
            days.append(interval)
            date = interval.start.addingTimeInterval(-1)
        }
        intervals = days.reversed()
    }

    public func days(steps: [Date: Double], distanceMeters: [Date: Double]) -> [ActivityDay] {
        intervals.map { interval in
            let date = interval.start
            return ActivityDay(
                date: date,
                steps: Self.valid(steps[date]).flatMap { Int(exactly: $0.rounded()) },
                distanceMeters: Self.valid(distanceMeters[date])
            )
        }
    }

    private static func valid(_ value: Double?) -> Double? {
        guard let value, value.isFinite, value >= 0 else { return nil }
        return value
    }
}
