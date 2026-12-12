import BorcuhaCore
import Foundation
import Testing

@Suite
struct TournamentCalendarTests {
    @Test
    func decodesDatesMultipleSportsAndSourceStatus() throws {
        let fixture = """
        {"items":[{\(event(source: "https://example.org/calendar/item?year=2026"))}],
         "sources":[{"id":"federation","name":"Федерация","lastUpdatedAt":null,"isStale":true}]}
        """
        let calendar = try JSONDecoder().decode(TournamentCalendar.self, from: Data(fixture.utf8))
        let item = try #require(calendar.items.first)
        #expect(item.startsOn == "2026-12-19")
        #expect(item.endsOn == nil)
        #expect(item.sports == ["bjj", "grappling"])
        #expect(item.sourceURL.absoluteString == "https://example.org/calendar/item?year=2026")
        #expect(calendar.sources == [.init(id: "federation", name: "Федерация", isStale: true)])
    }

    @Test(arguments: ["/calendar/item", "http://example.org/item", "https://user@example.org/item", "https://localhost/item"])
    func rejectsNonPublicHTTPSLinks(_ source: String) {
        let fixture = "{\(event(source: source))}"
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(TournamentEvent.self, from: Data(fixture.utf8))
        }
    }

    private func event(source: String) -> String {
        """
        "id":"one","title":"Турнир","sports":["bjj","grappling"],"startsOn":"2026-12-19",
        "endsOn":null,"location":"Москва","sourceName":"Федерация","sourceURL":"\(source)"
        """
    }
}
