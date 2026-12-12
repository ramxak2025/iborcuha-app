import Foundation

public struct MaterialVideoLink: Hashable, Sendable {
    public enum Provider: String, Sendable {
        case youtube, vk
    }

    public let provider: Provider
    public let canonicalURL: URL
    public let embedURL: URL

    public init?(_ rawValue: String) {
        let value = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.utf8.contains(where: { [9, 10, 13, 92].contains($0) }),
              let input = URLComponents(string: value),
              let host = Self.secureHost(input) else { return nil }
        let links: (canonical: URL, embed: URL)?
        switch host {
        case "youtube.com", "www.youtube.com", "m.youtube.com", "youtu.be", "www.youtu.be",
             "youtube-nocookie.com", "www.youtube-nocookie.com":
            provider = .youtube
            links = Self.youtube(input, host: host)
        case "vk.com", "www.vk.com", "m.vk.com", "vk.ru", "www.vk.ru", "m.vk.ru",
             "vkvideo.ru", "www.vkvideo.ru", "m.vkvideo.ru":
            provider = .vk
            links = Self.vk(input, host: host)
        default:
            return nil
        }
        guard let links else { return nil }
        canonicalURL = links.canonical
        embedURL = links.embed
    }

    public static func isEmbedNavigation(_ url: URL, for provider: Provider) -> Bool {
        guard let input = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let host = secureHost(input) else { return false }
        let path = pathWithoutTrailingSlash(input.percentEncodedPath)
        switch provider {
        case .youtube:
            return ["youtube.com", "www.youtube.com", "m.youtube.com", "youtube-nocookie.com", "www.youtube-nocookie.com"]
                .contains(host) && path.hasPrefix("/embed/") && youtubeID(String(path.dropFirst("/embed/".count)))
        case .vk:
            return ["/video_ext.php", "/clip_ext.php"].contains(path) && MaterialVideoLink(url.absoluteString)?.provider == .vk
        }
    }

    private static func youtube(_ input: URLComponents, host: String) -> (URL, URL)? {
        let path = pathWithoutTrailingSlash(input.percentEncodedPath)
        let privateEmbed = host == "youtube-nocookie.com" || host == "www.youtube-nocookie.com"
        let id: String?
        if host == "youtu.be" || host == "www.youtu.be" {
            id = String(path.dropFirst())
        } else if path.hasPrefix("/embed/") {
            id = String(path.dropFirst("/embed/".count))
        } else if !privateEmbed && path == "/watch" {
            id = query("v", in: input)
        } else if !privateEmbed && path.hasPrefix("/shorts/") {
            id = String(path.dropFirst("/shorts/".count))
        } else if !privateEmbed && path.hasPrefix("/live/") {
            id = String(path.dropFirst("/live/".count))
        } else {
            return nil
        }
        guard let id, youtubeID(id),
              let embed = url(host: privateEmbed ? "www.youtube-nocookie.com" : "www.youtube.com", path: "/embed/\(id)"),
              let watch = url(host: "www.youtube.com", path: "/watch", query: [URLQueryItem(name: "v", value: id)]) else { return nil }
        return (privateEmbed ? embed : watch, embed)
    }

    private static func vk(_ input: URLComponents, host: String) -> (URL, URL)? {
        let path = pathWithoutTrailingSlash(input.percentEncodedPath)
        let fromEmbed = ["/video_ext.php", "/clip_ext.php"].contains(path)
        let token: String
        if fromEmbed {
            guard let oid = query("oid", in: input), let id = query("id", in: input) else { return nil }
            let prefix = path == "/clip_ext.php" ? "clip" : "video"
            token = "\(prefix)\(oid)_\(id)"
        } else if vkIDs(from: String(path.dropFirst())) != nil {
            token = String(path.dropFirst())
        } else if vkVideoContainer(path), let modal = query("z", in: input) {
            token = String(modal.prefix(while: { $0 != "/" }))
        } else {
            return nil
        }
        guard let ids = vkIDs(from: token) else { return nil }
        var parameters = [URLQueryItem(name: "oid", value: ids.owner), URLQueryItem(name: "id", value: ids.video)]
        for name in ["hash", "list"] {
            guard input.queryItems?.contains(where: { $0.name == name }) == true else { continue }
            guard let value = query(name, in: input), (1...256).contains(value.utf8.count),
                  value.utf8.allSatisfy(isTokenByte) else { return nil }
            parameters.append(URLQueryItem(name: name, value: value))
        }
        // VK-issued embed URLs keep their service host for access by link.
        let isClip = token.hasPrefix("clip")
        let embedHost: String
        if fromEmbed {
            embedHost = host.hasPrefix("m.") || host.hasPrefix("www.")
                ? host.split(separator: ".").dropFirst().joined(separator: ".") : host
        } else {
            embedHost = isClip ? "vk.ru" : "vkvideo.ru"
        }
        let embedPath = isClip ? "/clip_ext.php" : "/video_ext.php"
        guard let embed = url(host: embedHost, path: embedPath, query: parameters),
              let watch = url(host: embedHost, path: "/\(token)") else { return nil }
        return (fromEmbed || parameters.count > 2 ? embed : watch, embed)
    }

    private static func secureHost(_ input: URLComponents) -> String? {
        guard input.scheme?.lowercased() == "https", input.user == nil, input.password == nil,
              input.port == nil || input.port == 443, let host = input.host?.lowercased(),
              input.percentEncodedHost?.lowercased() == host else { return nil }
        return host
    }

    private static func pathWithoutTrailingSlash(_ path: String) -> String {
        path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path.isEmpty ? "/" : path
    }

    private static func query(_ name: String, in input: URLComponents) -> String? {
        let matches = input.queryItems?.filter { $0.name == name } ?? []
        return matches.count == 1 ? matches.first?.value : nil
    }

    private static func url(host: String, path: String, query: [URLQueryItem] = []) -> URL? {
        var result = URLComponents()
        result.scheme = "https"
        result.host = host
        result.path = path
        if !query.isEmpty { result.queryItems = query }
        return result.url
    }

    private static func youtubeID(_ id: String) -> Bool {
        id.utf8.count == 11 && id.utf8.allSatisfy(isTokenByte)
    }

    private static func isTokenByte(_ byte: UInt8) -> Bool {
        (65...90).contains(byte) || (97...122).contains(byte) || (48...57).contains(byte) || byte == 45 || byte == 95
    }

    private static func vkIDs(from token: String) -> (owner: String, video: String)? {
        let prefix: String
        if token.hasPrefix("video") { prefix = "video" }
        else if token.hasPrefix("clip") { prefix = "clip" }
        else { return nil }
        let ids = token.dropFirst(prefix.count).split(separator: "_", omittingEmptySubsequences: false)
        guard ids.count == 2, signedID(ids[0]) != nil, ids[1].utf8.count <= 10,
              decimalDigits(ids[1]), let video = Int32(ids[1]), video > 0 else { return nil }
        return (String(ids[0]), String(ids[1]))
    }

    private static func signedID(_ value: Substring) -> Int64? {
        let digits = value.hasPrefix("-") ? value.dropFirst() : value
        guard digits.utf8.count <= 19, decimalDigits(digits), let id = Int64(value), id != 0 else { return nil }
        return id
    }

    private static func decimalDigits(_ value: Substring) -> Bool {
        !value.isEmpty && value.utf8.allSatisfy { (48...57).contains($0) }
    }

    private static func vkVideoContainer(_ path: String) -> Bool {
        if ["/", "/feed", "/video", "/videos"].contains(path) { return true }
        if path.hasPrefix("/videos") { return signedID(path.dropFirst("/videos".count)) != nil }
        if path.hasPrefix("/wall") { return vkIDs(from: "video" + path.dropFirst("/wall".count)) != nil }
        return false
    }
}
