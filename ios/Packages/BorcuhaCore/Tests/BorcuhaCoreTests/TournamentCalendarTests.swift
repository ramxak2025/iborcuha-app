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
        #expect(item.posterURL == nil)
        #expect(item.posterThumbnailURL == nil)
        #expect(calendar.sources == [.init(id: "federation", name: "Федерация", isStale: true)])
    }

    @Test
    func keepsOfficialAndCachedPostersAndIgnoresInvalidMedia() throws {
        let poster = "https://acbjj.com/acbjj24/world-v1-1920.webp"
        let thumbnail = "https://acbjj.com/acbjj24/world-v1-640.webp"
        let source = event(source: "https://acbjj.com/athletes/?event=world")
        let fixture = "{\(source),\"posterURL\":\"\(poster)\",\"posterThumbnailURL\":\"\(thumbnail)\"}"
        let item = try JSONDecoder().decode(TournamentEvent.self, from: Data(fixture.utf8))
        #expect(item.posterURL?.absoluteString == poster)
        #expect(item.posterThumbnailURL?.absoluteString == thumbnail)

        let hash = String(repeating: "a", count: 64)
        let cached = "https://62.217.182.252/api/v1/tournaments/shaka%3A\(hash)/poster/\(hash)"
        let detail = "{\"event\":{\(source),\"posterURL\":\"\(cached)\"},\"facts\":[],\"registrationURL\":null}"
        #expect(try JSONDecoder().decode(TournamentDetail.self, from: Data(detail.utf8)).event.posterURL?.absoluteString == cached)

        for invalid in ["https://fake.acbjj.com/image.webp", "http://acbjj.com/image.webp", "https://acbjj.com/image.svg", "https://62.217.182.252/account"] {
            let fixture = "{\(source),\"posterURL\":\"\(invalid)\",\"posterThumbnailURL\":\"\(thumbnail)\"}"
            let item = try JSONDecoder().decode(TournamentEvent.self, from: Data(fixture.utf8))
            #expect(item.posterURL == nil)
            #expect(item.posterThumbnailURL == nil)
        }
    }

    @Test(arguments: ["/calendar/item", "http://example.org/item", "https://user@example.org/item", "https://localhost/item"])
    func rejectsNonPublicHTTPSLinks(_ source: String) {
        let fixture = "{\(event(source: source))}"
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(TournamentEvent.self, from: Data(fixture.utf8))
        }
    }

    @Test
    func decodesStructuredDetailsAndOptionalRegistration() throws {
        let url = "https://shakasports.com/reg/2306"
        let detail = try JSONDecoder().decode(TournamentDetail.self, from: detailFixture(registration: "\"\(url)\""))
        #expect(detail.facts == [.init(label: "Участники", value: "Дети и взрослые")])
        #expect(detail.registrationURL?.absoluteString == url)
        #expect(try JSONDecoder().decode(TournamentDetail.self, from: detailFixture(registration: "null")).registrationURL == nil)
    }

    @Test(arguments: ["/reg/1", "http://example.org/reg/1", "https://user@example.org/reg/1", "https://example.org:9443/reg/1"])
    func rejectsNonPublicRegistrationLinks(_ registration: String) {
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(TournamentDetail.self, from: detailFixture(registration: "\"\(registration)\""))
        }
    }

    private func detailFixture(registration: String) -> Data {
        Data("""
        {"event":{\(event(source: "https://shakasports.com/event/2306"))},
         "facts":[{"label":"Участники","value":"Дети и взрослые"}],"registrationURL":\(registration)}
        """.utf8)
    }

    private func event(source: String) -> String {
        """
        "id":"one","title":"Турнир","sports":["bjj","grappling"],"startsOn":"2026-12-19",
        "endsOn":null,"location":"Москва","sourceName":"Федерация","sourceURL":"\(source)"
        """
    }
}
