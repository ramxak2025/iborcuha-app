import BorcuhaCore
import SwiftUI
import Testing
@testable import iBorcuha

@MainActor
struct TournamentEventCardTests {
    @Test
    func cardsShareOneSizeAtEachWidthAndTextSize() throws {
        let official = try #require(URL(string: "https://example.test/tournament"))
        let wide = try #require(URL(string: "https://acbjj.com/reference-wide.jpg"))
        let portrait = try #require(URL(string: "https://shakasports.com/reference-portrait.jpg"))
        let events = try [
            #require(TournamentEvent(id: "acbjj", title: "ACBJJ WORLD OPEN CHAMPIONSHIP", sports: ["bjj"],
                                     startsOn: "2026-12-11", endsOn: "2026-12-14", location: "Dubai, Hamdan Sports Complex",
                                     sourceName: "ACBJJ", sourceURL: official, posterURL: wide)),
            #require(TournamentEvent(id: "portrait", title: "Открытый всероссийский турнир по джиу-джитсу среди юношей и девушек",
                                     sports: ["bjj", "grappling"], startsOn: "2026-12-30", endsOn: "2027-01-03",
                                     location: "Химки, Юбилейный проспект, городской спортивный комплекс",
                                     sourceName: "Shaka Sports", sourceURL: official, posterURL: portrait)),
            #require(TournamentEvent(id: "short", title: "Кубок", sports: ["judo"], startsOn: "2026-12-13",
                                     sourceName: "Федерация дзюдо", sourceURL: official)),
            #require(TournamentEvent(id: "minimal", title: "Первенство", sports: [], startsOn: "2026-12-14",
                                     sourceName: "", sourceURL: official))
        ]
        for width: CGFloat in [280, 362] {
            var regularHeight: CGFloat = 0
            for category: DynamicTypeSize in [.large, .xxxLarge, .accessibility3, .accessibility5] {
                let sizes = events.map { event in
                    let card = TournamentEventCard(event: event)
                        .environment(\.dynamicTypeSize, category)
                        .frame(width: width).fixedSize(horizontal: false, vertical: true)
                    let host = UIHostingController(rootView: card)
                    host.safeAreaRegions = []
                    return host.sizeThatFits(in: CGSize(width: width, height: 4_000))
                }
                let reference = try #require(sizes.first)
                #expect(reference.width == width)
                #expect(reference.height > 0)
                for (event, size) in zip(events, sizes) {
                    #expect(size == reference, "Event \(event.id), width \(width), Dynamic Type \(category): \(size) vs \(reference)")
                }
                if category == .large { regularHeight = reference.height }
                if category.isAccessibilitySize { #expect(reference.height > regularHeight) }
            }
        }
    }
}
