import Foundation

public struct TournamentCalendar: Codable, Sendable, Equatable {
    public let items: [TournamentEvent]
    public let sources: [TournamentSourceStatus]

    public init(items: [TournamentEvent], sources: [TournamentSourceStatus]) {
        self.items = items
        self.sources = sources
    }
}

public struct TournamentEvent: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let title: String
    public let sports: [String]
    public let startsOn: String
    public let endsOn: String?
    public let location: String?
    public let sourceName: String
    public let sourceURL: URL
    public let organizer: String?
    public let posterURL: URL?
    public let posterThumbnailURL: URL?

    public init?(
        id: String, title: String, sports: [String], startsOn: String, endsOn: String? = nil,
        location: String? = nil, sourceName: String, sourceURL: URL, organizer: String? = nil,
        posterURL: URL? = nil, posterThumbnailURL: URL? = nil
    ) {
        guard let components = URLComponents(url: sourceURL, resolvingAgainstBaseURL: false),
              components.scheme?.lowercased() == "https", let host = components.host,
              host.contains("."), components.user == nil, components.password == nil else { return nil }
        self.id = id
        self.title = title
        self.sports = sports
        self.startsOn = startsOn
        self.endsOn = endsOn
        self.location = location
        self.sourceName = sourceName
        self.sourceURL = sourceURL
        self.organizer = organizer
        self.posterURL = Self.validPosterURL(posterURL)
        self.posterThumbnailURL = self.posterURL == nil ? nil : Self.validPosterURL(posterThumbnailURL)
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, sports, startsOn, endsOn, location, sourceName, sourceURL, organizer, posterURL, posterThumbnailURL
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let url = try container.decode(URL.self, forKey: .sourceURL)
        guard let item = try Self(
            id: container.decode(String.self, forKey: .id),
            title: container.decode(String.self, forKey: .title),
            sports: container.decode([String].self, forKey: .sports),
            startsOn: container.decode(String.self, forKey: .startsOn),
            endsOn: container.decodeIfPresent(String.self, forKey: .endsOn),
            location: container.decodeIfPresent(String.self, forKey: .location),
            sourceName: container.decode(String.self, forKey: .sourceName),
            sourceURL: url,
            organizer: container.decodeIfPresent(String.self, forKey: .organizer),
            posterURL: try? container.decodeIfPresent(URL.self, forKey: .posterURL),
            posterThumbnailURL: try? container.decodeIfPresent(URL.self, forKey: .posterThumbnailURL)
        ) else {
            throw DecodingError.dataCorruptedError(forKey: .sourceURL, in: container,
                                                   debugDescription: "Expected an absolute HTTPS source URL")
        }
        self = item
    }

    private static func validPosterURL(_ url: URL?) -> URL? {
        guard let url, let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme?.lowercased() == "https", let host = components.host,
              components.user == nil, components.password == nil, components.port == nil || components.port == 443 else { return nil }
        if host == "62.217.182.252" {
            let path = components.path
            guard path.range(of: #"^/api/v1/tournaments/shaka:[a-f0-9]{64}/poster/[a-f0-9]{64}$"#,
                             options: .regularExpression) != nil,
                  components.query == nil, components.fragment == nil else { return nil }
            return url
        }
        guard ["acbjj.com", "shakasports.com"].contains(host.lowercased()),
              ["png", "jpg", "jpeg", "webp"].contains(url.pathExtension.lowercased()) else { return nil }
        return url
    }
}

public struct TournamentSourceStatus: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let name: String
    public let lastUpdatedAt: String?
    public let isStale: Bool

    public init(id: String, name: String, lastUpdatedAt: String? = nil, isStale: Bool) {
        self.id = id
        self.name = name
        self.lastUpdatedAt = lastUpdatedAt
        self.isStale = isStale
    }
}

public struct TournamentFact: Codable, Sendable, Equatable {
    public let label: String
    public let value: String

    public init(label: String, value: String) {
        self.label = label
        self.value = value
    }
}

public struct TournamentDetail: Codable, Sendable, Equatable {
    public let event: TournamentEvent
    public let facts: [TournamentFact]
    public let registrationURL: URL?

    public init?(event: TournamentEvent, facts: [TournamentFact], registrationURL: URL? = nil) {
        if let registrationURL {
            guard let components = URLComponents(url: registrationURL, resolvingAgainstBaseURL: false),
                  components.scheme?.lowercased() == "https", let host = components.host,
                  host.contains("."), components.user == nil, components.password == nil,
                  components.port == nil || components.port == 443 else { return nil }
        }
        self.event = event
        self.facts = facts
        self.registrationURL = registrationURL
    }

    private enum CodingKeys: String, CodingKey {
        case event, facts, registrationURL
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let url = try container.decodeIfPresent(URL.self, forKey: .registrationURL)
        guard let detail = try Self(event: container.decode(TournamentEvent.self, forKey: .event),
                                    facts: container.decode([TournamentFact].self, forKey: .facts),
                                    registrationURL: url) else {
            throw DecodingError.dataCorruptedError(forKey: .registrationURL, in: container,
                                                   debugDescription: "Expected an absolute HTTPS registration URL")
        }
        self = detail
    }
}
