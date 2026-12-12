public struct AccountUpdate: Codable, Sendable, Equatable {
    public var name: String?
    public var phone: String?
    public var isCoach: Bool?
    public var preferredRole: Role?

    public init(
        name: String? = nil,
        phone: String? = nil,
        isCoach: Bool? = nil,
        preferredRole: Role? = nil
    ) {
        self.name = name
        self.phone = phone
        self.isCoach = isCoach
        self.preferredRole = preferredRole
    }
}

public struct GroupCreate: Codable, Sendable, Equatable {
    public var name: String
    public var sport: String
    public var location: String
    public var scheduleText: String

    public init(
        name: String,
        sport: String,
        location: String,
        scheduleText: String
    ) {
        self.name = name
        self.sport = sport
        self.location = location
        self.scheduleText = scheduleText
    }
}

public struct GroupUpdate: Codable, Sendable, Equatable {
    public var name: String?
    public var sport: String?
    public var location: String?
    public var scheduleText: String?

    public init(
        name: String? = nil,
        sport: String? = nil,
        location: String? = nil,
        scheduleText: String? = nil
    ) {
        self.name = name
        self.sport = sport
        self.location = location
        self.scheduleText = scheduleText
    }
}

public struct SessionCreate: Codable, Sendable, Equatable {
    public var groupId: String
    public var startsAt: String
    public var endsAt: String
    public var location: String

    public init(
        groupId: String,
        startsAt: String,
        endsAt: String,
        location: String
    ) {
        self.groupId = groupId
        self.startsAt = startsAt
        self.endsAt = endsAt
        self.location = location
    }
}

public struct SessionUpdate: Codable, Sendable, Equatable {
    public var startsAt: String?
    public var endsAt: String?
    public var location: String?
    public var status: SessionStatus?

    public init(
        startsAt: String? = nil,
        endsAt: String? = nil,
        location: String? = nil,
        status: SessionStatus? = nil
    ) {
        self.startsAt = startsAt
        self.endsAt = endsAt
        self.location = location
        self.status = status
    }
}

public struct MembershipCreate: Codable, Sendable, Equatable {
    public var athleteId: String
    public var groupId: String?
    public var title: String
    public var type: MembershipType
    public var priceMinor: Int
    public var startsOn: String
    public var endsOn: String?
    public var visitsTotal: Int?
    public var paymentAmountMinor: Int
    public var paidAt: String?
    public var note: String?

    public init(
        athleteId: String,
        groupId: String? = nil,
        title: String,
        type: MembershipType,
        priceMinor: Int,
        startsOn: String,
        endsOn: String? = nil,
        visitsTotal: Int? = nil,
        paymentAmountMinor: Int,
        paidAt: String? = nil,
        note: String? = nil
    ) {
        self.athleteId = athleteId
        self.groupId = groupId
        self.title = title
        self.type = type
        self.priceMinor = priceMinor
        self.startsOn = startsOn
        self.endsOn = endsOn
        self.visitsTotal = visitsTotal
        self.paymentAmountMinor = paymentAmountMinor
        self.paidAt = paidAt
        self.note = note
    }
}

public struct PaymentCreate: Codable, Sendable, Equatable {
    public var membershipId: String
    public var amountMinor: Int
    public var paidAt: String
    public var note: String

    public init(
        membershipId: String,
        amountMinor: Int,
        paidAt: String,
        note: String
    ) {
        self.membershipId = membershipId
        self.amountMinor = amountMinor
        self.paidAt = paidAt
        self.note = note
    }
}

public struct MaterialCreate: Codable, Sendable, Equatable {
    public var title: String
    public var url: String
    public var category: String
    public var categoryId: String?
    public var groupIds: [String]

    public init(
        title: String,
        url: String,
        category: String = "Без категории",
        categoryId: String? = nil,
        groupIds: [String]
    ) {
        self.title = title
        self.url = url
        self.category = category
        self.categoryId = categoryId
        self.groupIds = groupIds
    }
}

public struct MaterialUpdate: Codable, Sendable, Equatable {
    public var title: String?
    public var url: String?
    public var category: String?
    public var categoryId: String?
    public var clearCategory: Bool
    public var groupIds: [String]?

    public init(
        title: String? = nil,
        url: String? = nil,
        category: String? = nil,
        categoryId: String? = nil,
        clearCategory: Bool = false,
        groupIds: [String]? = nil
    ) {
        self.title = title
        self.url = url
        self.category = category
        self.categoryId = categoryId
        self.clearCategory = clearCategory
        self.groupIds = groupIds
    }

    private enum CodingKeys: String, CodingKey { case title, url, category, categoryId, groupIds }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        title = try container.decodeIfPresent(String.self, forKey: .title)
        url = try container.decodeIfPresent(String.self, forKey: .url)
        category = try container.decodeIfPresent(String.self, forKey: .category)
        categoryId = try container.decodeIfPresent(String.self, forKey: .categoryId)
        clearCategory = container.contains(.categoryId) && categoryId == nil
        groupIds = try container.decodeIfPresent([String].self, forKey: .groupIds)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(title, forKey: .title)
        try container.encodeIfPresent(url, forKey: .url)
        try container.encodeIfPresent(groupIds, forKey: .groupIds)
        if clearCategory {
            try container.encodeNil(forKey: .categoryId)
        } else {
            try container.encodeIfPresent(category, forKey: .category)
            try container.encodeIfPresent(categoryId, forKey: .categoryId)
        }
    }
}

public struct MaterialCategoryCreate: Codable, Sendable, Equatable {
    public var name: String
    public var parentId: String?

    public init(name: String, parentId: String? = nil) {
        self.name = name
        self.parentId = parentId
    }
}

public struct MaterialCategoryUpdate: Codable, Sendable, Equatable {
    public var name: String

    public init(name: String) {
        self.name = name
    }
}

public struct MaterialCategoryOrder: Encodable, Sendable, Equatable {
    public var parentId: String?
    public var categoryIds: [String]

    public init(parentId: String?, categoryIds: [String]) {
        self.parentId = parentId
        self.categoryIds = categoryIds
    }

    private enum CodingKeys: String, CodingKey { case parentId, categoryIds }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(parentId, forKey: .parentId)
        try container.encode(categoryIds, forKey: .categoryIds)
    }
}

public struct AnnouncementCreate: Codable, Sendable, Equatable {
    public var title: String
    public var body: String
    public var groupIds: [String]

    public init(title: String, body: String, groupIds: [String]) {
        self.title = title
        self.body = body
        self.groupIds = groupIds
    }
}

public struct ProgressCreate: Codable, Sendable, Equatable {
    public var kind: ProgressKind
    public var value: String
    public var sport: String?
    public var occurredOn: String
    public var note: String

    public init(
        kind: ProgressKind,
        value: String,
        sport: String? = nil,
        occurredOn: String,
        note: String
    ) {
        self.kind = kind
        self.value = value
        self.sport = sport
        self.occurredOn = occurredOn
        self.note = note
    }
}

public struct NotificationSettingsUpdate: Codable, Sendable, Equatable {
    public var announcements: Bool?
    public var schedule: Bool?
    public var payments: Bool?

    public init(announcements: Bool? = nil, schedule: Bool? = nil, payments: Bool? = nil) {
        self.announcements = announcements
        self.schedule = schedule
        self.payments = payments
    }
}
