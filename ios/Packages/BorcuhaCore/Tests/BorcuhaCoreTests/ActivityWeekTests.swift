import BorcuhaCore
import Foundation
import Testing

@Suite
struct ActivityWeekTests {
    @Test(arguments: ["2026-03-08T20:00:00Z", "2026-11-01T20:00:00Z"])
    func weekUsesSevenLocalMidnightsAcrossClockChanges(now: String) throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let currentDate = try #require(ISO8601DateFormatter().date(from: now))
        let week = try #require(ActivityWeek(now: currentDate, calendar: calendar))
        let first = try #require(week.intervals.first)
        let today = try #require(week.intervals.last)
        let expectedHours: Double = now.contains("03-08") ? 23 : 25

        #expect(week.intervals.count == 7)
        #expect(week.intervals.allSatisfy { calendar.component(.hour, from: $0.start) == 0 })
        #expect(zip(week.intervals, week.intervals.dropFirst()).allSatisfy { $0.end == $1.start })
        #expect(calendar.dateComponents([.day], from: first.start, to: today.start).day == 6)
        #expect(today.contains(currentDate))
        #expect(today.duration == expectedHours * 3_600)

        let followingWeek = try #require(ActivityWeek(now: today.end, calendar: calendar))
        #expect(followingWeek.intervals.last?.start == today.end)
        #expect(followingWeek.intervals.first == week.intervals.dropFirst().first)
    }

    @Test
    func partialTotalsKeepMissingAndMeasuredZeroDistinctByMetric() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
        let now = try #require(ISO8601DateFormatter().date(from: "2026-12-10T12:00:00Z"))
        let week = try #require(ActivityWeek(now: now, calendar: calendar))
        let older = week.intervals[3].start
        let yesterday = week.intervals[5].start
        let today = week.intervals[6].start
        let outside = week.intervals[0].start.addingTimeInterval(-1)
        let days = week.days(steps: [today: 0, older: 42, outside: 999], distanceMeters: [yesterday: 0, older: 31.7])

        #expect(days.count == 7)
        #expect(days[0].steps == nil && days[0].distanceMeters == nil)
        #expect(days[3].steps == 42 && days[3].distanceMeters == 31.7)
        #expect(days[5].steps == nil && days[5].distanceMeters == 0)
        #expect(days[6].steps == 0 && days[6].distanceMeters == nil)
    }
}
