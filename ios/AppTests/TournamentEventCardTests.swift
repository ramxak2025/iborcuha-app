import BorcuhaCore
import SwiftUI
import Testing
@testable import iBorcuha

@MainActor
struct TournamentEventCardTests {
    @Test
    func largerThumbnailIsRequestedOnlyForUndersizedFillWithASeparateOriginal() throws {
        let official = try #require(URL(string: "https://acbjj.com/acbjj21"))
        let original = try #require(URL(string: "https://acbjj.com/acbjj21/banner-1920.jpg"))
        let thumbnail = try #require(URL(string: "https://acbjj.com/acbjj21/banner-1080.jpg"))
        func asset(_ preview: URL?) throws -> TournamentPosterAsset {
            let event = try #require(TournamentEvent(id: "test", title: "Турнир", sports: ["bjj"],
                                                     startsOn: "2026-12-11", sourceName: "ACBJJ", sourceURL: official,
                                                     posterURL: original, posterThumbnailURL: preview))
            return try #require(TournamentPosterAsset(event))
        }
        let target = CGSize(width: 1200, height: 407)
        let separate = try asset(thumbnail)
        #expect(!TournamentPosterPreview.shouldTryOriginal(for: separate, thumbnail: try stripedPoster(width: 1080, height: 366), filling: target))
        let portrait = try stripedPoster(width: 596, height: 800)
        #expect(TournamentPosterPreview.shouldTryOriginal(for: separate, thumbnail: portrait, filling: target))
        #expect(TournamentPosterPreview.shouldTryOriginal(for: separate, thumbnail: try stripedPoster(width: 1920, height: 150), filling: target))
        #expect(!TournamentPosterPreview.shouldTryOriginal(for: try asset(nil), thumbnail: portrait, filling: target))
    }

    @Test
    func portraitThumbnailFillsTheBannerWithACenteredCrop() throws {
        let poster = try stripedPoster(width: 60, height: 160)
        let banner = TournamentCardBanner(image: poster) { Color.clear }
            .frame(width: 295).padding(10).background(Color(red: 0, green: 0, blue: 1))
        let image = try #require(ImageRenderer(content: banner).cgImage)
        #expect(image.width == 315 && image.height == 120)
        for x in [12, 157, 302] {
            for y in [12, 60, 107] {
                let centerStripe = try pixel(image, x: x, y: y)
                #expect(centerStripe[1] > 230 && max(centerStripe[0], centerStripe[2]) < 25)
            }
        }
        for y in [4, 115] {
            let outside = try pixel(image, x: 157, y: y)
            #expect(outside[2] > 230 && max(outside[0], outside[1]) < 25)
        }
    }

    @Test
    func detailUsesTheFullWidthAndShowsBothEdgesOfThePortrait() throws {
        let poster = try stripedPoster(width: 60, height: 80)
        let detail = TournamentDetailArtwork(image: poster, aspectRatio: 0.75, failed: false).frame(width: 300)
        let image = try #require(ImageRenderer(content: detail).cgImage)
        #expect(image.width == 300 && image.height == 400)
        for y in [3, 396] {
            let edge = try pixel(image, x: 150, y: y)
            #expect(edge[0] > 230 && max(edge[1], edge[2]) < 25)
        }
        for x in [3, 296] {
            let center = try pixel(image, x: x, y: 200)
            #expect(center[1] > 230 && max(center[0], center[2]) < 25)
        }
        for (ratio, height): (CGFloat?, CGFloat) in [(nil, 300), (0.75, 400), (3, 100)] {
            let loading = TournamentDetailArtwork(image: nil, aspectRatio: ratio, failed: false).frame(width: 300)
            let host = UIHostingController(rootView: loading)
            host.safeAreaRegions = []
            #expect(host.sizeThatFits(in: CGSize(width: 300, height: 2_000)).height == height)
        }
    }

    @Test
    func zoomStopsAtTheDecodedResolutionOfTheCurrentImageAndDisplay() throws {
        let scroll = PosterScrollView(frame: CGRect(x: 0, y: 0, width: 390, height: 640))
        let small = try stripedPoster(width: 596, height: 800)
        scroll.configure(image: small, title: "Турнир", preview: true, displayScale: 3, reduceMotion: true)
        scroll.layoutIfNeeded()
        scroll.change(scale: 8)
        #expect(scroll.maximumZoomScale == 1 && scroll.zoomScale == 1)

        let full = try stripedPoster(width: 1920, height: 640)
        for scale: CGFloat in [3, 2] {
            scroll.configure(image: full, title: "Турнир", preview: false, displayScale: scale, reduceMotion: true)
            scroll.layoutIfNeeded()
            let native = 1920 / (390 * scale)
            #expect(abs(scroll.maximumZoomScale - native) < 0.001)
            scroll.change(scale: 8)
            #expect(abs(scroll.zoomScale - native) < 0.001)
            scroll.change(scale: 1)
            #expect(scroll.zoomScale == 1)
        }
    }

    private func stripedPoster(width: Int, height: Int) throws -> CGImage {
        let size = CGSize(width: width, height: height)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor.green.setFill()
            context.fill(CGRect(x: 0, y: size.height / 3, width: size.width, height: size.height / 3))
        }
        return try #require(image.cgImage)
    }

    private func pixel(_ image: CGImage, x: Int, y: Int) throws -> [UInt8] {
        let sample = try #require(image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)))
        var bytes = [UInt8](repeating: 0, count: 4)
        let sRGB = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        try bytes.withUnsafeMutableBytes { storage in
            let context = try #require(CGContext(data: storage.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
                                                 bytesPerRow: 4, space: sRGB,
                                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(sample, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        return bytes
    }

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
