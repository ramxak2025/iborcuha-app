import BorcuhaCore
import Foundation
import Testing

@Suite
struct MaterialVideoLinkTests {
    @Test(arguments: [
        " https://www.youtube.com/watch?v=M7lc1UVf-VE&si=tracking ",
        "https://youtu.be/M7lc1UVf-VE?token=internal",
        "https://m.youtube.com/shorts/M7lc1UVf-VE",
        "https://www.youtube.com/live/M7lc1UVf-VE/",
        "https://youtube.com/embed/M7lc1UVf-VE?autoplay=1",
    ])
    func normalizesYouTubePlayback(_ source: String) throws {
        let link = try #require(MaterialVideoLink(source))
        #expect(link.provider == .youtube)
        #expect(link.canonicalURL.absoluteString == "https://www.youtube.com/watch?v=M7lc1UVf-VE")
        #expect(link.embedURL.absoluteString == "https://www.youtube.com/embed/M7lc1UVf-VE")
        #expect(MaterialVideoLink.isEmbedNavigation(link.embedURL, for: .youtube))
    }

    @Test
    func keepsPrivacyEnhancedYouTubeEmbed() throws {
        let link = try #require(MaterialVideoLink("https://www.youtube-nocookie.com/embed/M7lc1UVf-VE"))
        #expect(link.embedURL.host == "www.youtube-nocookie.com")
        #expect(link.canonicalURL == link.embedURL)
    }

    @Test(arguments: [
        "https://vkvideo.ru/video-442_24111507",
        "https://m.vk.com/video-442_24111507",
        "https://vk.ru/videos-442?z=video-442_24111507%2Fpl_-442_0",
        "https://vk.com/wall-442_123?z=video-442_24111507%2Fpl_wall_-442",
    ])
    func resolvesVKVideoWatchAndModalURLs(_ source: String) throws {
        let link = try #require(MaterialVideoLink(source))
        #expect(link.provider == .vk)
        #expect(link.embedURL.absoluteString == "https://vkvideo.ru/video_ext.php?oid=-442&id=24111507")
        #expect(MaterialVideoLink.isEmbedNavigation(link.embedURL, for: .vk))
    }

    @Test
    func retainsVKExportCredentialsAndUsesClipPlayer() throws {
        let video = try #require(MaterialVideoLink("https://vk.com/video_ext.php?oid=-442&id=24111507&hash=abc_123&list=ln-Z9&autoplay=1"))
        #expect(video.canonicalURL == video.embedURL)
        #expect(video.embedURL.absoluteString == "https://vk.com/video_ext.php?oid=-442&id=24111507&hash=abc_123&list=ln-Z9")
        let clip = try #require(MaterialVideoLink("https://m.vk.ru/clip-212509704_456240364"))
        #expect(clip.embedURL.absoluteString == "https://vk.ru/clip_ext.php?oid=-212509704&id=456240364")
        #expect(MaterialVideoLink.isEmbedNavigation(clip.embedURL, for: .vk))
        #expect(!MaterialVideoLink.isEmbedNavigation(clip.canonicalURL, for: .vk))
    }

    @Test(arguments: [
        "http://youtube.com/watch?v=M7lc1UVf-VE",
        "https://youtube.com.evil.example/watch?v=M7lc1UVf-VE",
        "https://evil.example@youtube.com/watch?v=M7lc1UVf-VE",
        "https://youtube.com:8443/watch?v=M7lc1UVf-VE",
        "https://%79outu.be/M7lc1UVf-VE",
        "https://youtube.com/watch?v=M7lc1UVf-VE&v=aaaaaaaaaaa",
        "https://youtu.be/M7lc1UVf-VE/extra",
        "https://youtu.be/M7lc1UVf-VE%22",
        "https://www.youtube-nocookie.com/watch?v=M7lc1UVf-VE",
        "https://www.youtube.com/playlist?list=M7lc1UVf-VE",
        "https://youtube.com/redirect?q=https%3A%2F%2Fyoutu.be%2FM7lc1UVf-VE",
        "https://vk.com/logout?z=video-442_24111507",
        "https://vk.com/-442_24111507",
        "https://vk.com/video_ext.php?oid=0&id=24111507",
        "https://vk.com/video_ext.php?oid=2&id=2147483648",
        "https://vk.com/video_ext.php?oid=2&id=2&hash=%22%3Escript",
        "https://vk.com/video_ext.php?oid=2&id=2&list=a&list=b",
        "https://vk.com/video_ext.php?oid=2&id=2&list=https%3A%2F%2Fexample.test",
        "https://vk.ru.evil.example/clip-442_24111507",
        "javascript:alert(1)",
        "<iframe src=\"https://vk.com/video_ext.php?oid=-442&id=24111507\"></iframe>",
    ])
    func rejectsUnsupportedAndAmbiguousLinks(_ source: String) {
        #expect(MaterialVideoLink(source) == nil)
    }
}
