public enum Role: String, Codable, Sendable, CaseIterable {
    case athlete, coach
}

public enum MembershipType: String, Codable, Sendable, CaseIterable {
    case period, visits
}

public enum SessionStatus: String, Codable, Sendable, CaseIterable {
    case scheduled, cancelled
}

public enum ProgressKind: String, Codable, Sendable, CaseIterable {
    case weight, rank, achievement
}

public struct Account: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let email: String
    public let name: String
    public let phone: String?
    public let isCoach: Bool
    public let isSuperadmin: Bool
    public let preferredRole: Role
    public let verifiedAt: String?
    public let createdAt: String

    public init(
        id: String,
        email: String,
        name: String,
        phone: String? = nil,
        isCoach: Bool,
        isSuperadmin: Bool,
        preferredRole: Role,
        verifiedAt: String? = nil,
        createdAt: String
    ) {
        self.id = id
        self.email = email
        self.name = name
        self.phone = phone
        self.isCoach = isCoach
        self.isSuperadmin = isSuperadmin
        self.preferredRole = preferredRole
        self.verifiedAt = verifiedAt
        self.createdAt = createdAt
    }
}

public struct Registration: Codable, Sendable, Equatable {
    public let verificationRequired: Bool
    public let email: String
    public let registrationAttempt: String?

    public init(verificationRequired: Bool, email: String, registrationAttempt: String? = nil) {
        self.verificationRequired = verificationRequired
        self.email = email
        self.registrationAttempt = registrationAttempt
    }
}

public struct PendingRegistration: Codable, Sendable, Equatable {
    public let email: String
    public let registrationAttempt: String

    public init(email: String, registrationAttempt: String) {
        self.email = email
        self.registrationAttempt = registrationAttempt
    }
}

public struct CoachConnection: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let coachId: String
    public let coachName: String
    public let clubName: String?
    public let createdAt: String

    public init(
        id: String,
        coachId: String,
        coachName: String,
        clubName: String? = nil,
        createdAt: String
    ) {
        self.id = id
        self.coachId = coachId
        self.coachName = coachName
        self.clubName = clubName
        self.createdAt = createdAt
    }
}

public struct TrainingGroup: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let coachId: String
    public let name: String
    public let sport: String
    public let location: String
    public let scheduleText: String
    public let memberCount: Int

    public init(
        id: String,
        coachId: String,
        name: String,
        sport: String,
        location: String,
        scheduleText: String,
        memberCount: Int
    ) {
        self.id = id
        self.coachId = coachId
        self.name = name
        self.sport = sport
        self.location = location
        self.scheduleText = scheduleText
        self.memberCount = memberCount
    }
}

public struct AthleteSummary: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let name: String
    public let email: String
    public let phone: String?
    public let groupIds: [String]
    public let weight: String?
    public let rank: String?
    public let sport: String?

    public init(
        id: String,
        name: String,
        email: String,
        phone: String? = nil,
        groupIds: [String],
        weight: String? = nil,
        rank: String? = nil,
        sport: String? = nil
    ) {
        self.id = id
        self.name = name
        self.email = email
        self.phone = phone
        self.groupIds = groupIds
        self.weight = weight
        self.rank = rank
        self.sport = sport
    }
}

public struct TrainingSession: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let groupId: String
    public let groupName: String
    public let coachId: String
    public let coachName: String
    public let sport: String
    public let startsAt: String
    public let endsAt: String
    public let location: String
    public let status: SessionStatus
    public let attendanceCount: Int
    public let isPresent: Bool

    public init(
        id: String,
        groupId: String,
        groupName: String,
        coachId: String,
        coachName: String,
        sport: String,
        startsAt: String,
        endsAt: String,
        location: String,
        status: SessionStatus,
        attendanceCount: Int,
        isPresent: Bool
    ) {
        self.id = id
        self.groupId = groupId
        self.groupName = groupName
        self.coachId = coachId
        self.coachName = coachName
        self.sport = sport
        self.startsAt = startsAt
        self.endsAt = endsAt
        self.location = location
        self.status = status
        self.attendanceCount = attendanceCount
        self.isPresent = isPresent
    }
}

public struct AttendanceMember: Codable, Sendable, Equatable {
    public let athleteId: String
    public let name: String
    public let present: Bool
    public let remainingVisits: Int?

    public init(
        athleteId: String,
        name: String,
        present: Bool,
        remainingVisits: Int? = nil
    ) {
        self.athleteId = athleteId
        self.name = name
        self.present = present
        self.remainingVisits = remainingVisits
    }
}

public struct Membership: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let athleteId: String
    public let athleteName: String
    public let coachId: String
    public let coachName: String
    public let groupId: String?
    public let title: String
    public let type: MembershipType
    public let priceMinor: Int
    public let currency: String
    public let startsOn: String
    public let endsOn: String?
    public let visitsTotal: Int?
    public let visitsRemaining: Int?
    public let status: String

    public init(
        id: String,
        athleteId: String,
        athleteName: String,
        coachId: String,
        coachName: String,
        groupId: String? = nil,
        title: String,
        type: MembershipType,
        priceMinor: Int,
        currency: String,
        startsOn: String,
        endsOn: String? = nil,
        visitsTotal: Int? = nil,
        visitsRemaining: Int? = nil,
        status: String
    ) {
        self.id = id
        self.athleteId = athleteId
        self.athleteName = athleteName
        self.coachId = coachId
        self.coachName = coachName
        self.groupId = groupId
        self.title = title
        self.type = type
        self.priceMinor = priceMinor
        self.currency = currency
        self.startsOn = startsOn
        self.endsOn = endsOn
        self.visitsTotal = visitsTotal
        self.visitsRemaining = visitsRemaining
        self.status = status
    }
}

public struct Payment: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let membershipId: String
    public let athleteId: String
    public let athleteName: String
    public let amountMinor: Int
    public let currency: String
    public let paidAt: String
    public let note: String

    public init(
        id: String,
        membershipId: String,
        athleteId: String,
        athleteName: String,
        amountMinor: Int,
        currency: String,
        paidAt: String,
        note: String
    ) {
        self.id = id
        self.membershipId = membershipId
        self.athleteId = athleteId
        self.athleteName = athleteName
        self.amountMinor = amountMinor
        self.currency = currency
        self.paidAt = paidAt
        self.note = note
    }
}

public struct TrainingMaterial: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let coachId: String
    public let coachName: String
    public let title: String
    public let url: String
    public let category: String
    public let categoryId: String?
    public let groupIds: [String]
    public let createdAt: String

    public init(
        id: String,
        coachId: String,
        coachName: String,
        title: String,
        url: String,
        category: String,
        categoryId: String? = nil,
        groupIds: [String],
        createdAt: String
    ) {
        self.id = id
        self.coachId = coachId
        self.coachName = coachName
        self.title = title
        self.url = url
        self.category = category
        self.categoryId = categoryId
        self.groupIds = groupIds
        self.createdAt = createdAt
    }
}

public struct MaterialCategory: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let coachId: String
    public let coachName: String
    public let name: String
    public let parentId: String?
    public let position: Int

    public init(id: String, coachId: String, coachName: String, name: String, parentId: String? = nil, position: Int) {
        self.id = id
        self.coachId = coachId
        self.coachName = coachName
        self.name = name
        self.parentId = parentId
        self.position = position
    }
}

public struct GroupPractice: Codable, Sendable, Equatable, Identifiable {
    public let groupId: String
    public let groupName: String
    public let coachId: String
    public let coachName: String
    public let date: String
    public let materials: [TrainingMaterial]
    public var id: String { "\(groupId):\(date)" }

    public init(groupId: String, groupName: String, coachId: String, coachName: String, date: String, materials: [TrainingMaterial]) {
        self.groupId = groupId
        self.groupName = groupName
        self.coachId = coachId
        self.coachName = coachName
        self.date = date
        self.materials = materials
    }
}

public struct Announcement: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let coachId: String
    public let coachName: String
    public let title: String
    public let body: String
    public let groupIds: [String]
    public let createdAt: String
    public let readAt: String?

    public init(
        id: String,
        coachId: String,
        coachName: String,
        title: String,
        body: String,
        groupIds: [String],
        createdAt: String,
        readAt: String? = nil
    ) {
        self.id = id
        self.coachId = coachId
        self.coachName = coachName
        self.title = title
        self.body = body
        self.groupIds = groupIds
        self.createdAt = createdAt
        self.readAt = readAt
    }
}

public struct ProgressEntry: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let kind: ProgressKind
    public let value: String
    public let sport: String?
    public let occurredOn: String
    public let note: String
    public let createdAt: String

    public init(
        id: String,
        kind: ProgressKind,
        value: String,
        sport: String? = nil,
        occurredOn: String,
        note: String,
        createdAt: String
    ) {
        self.id = id
        self.kind = kind
        self.value = value
        self.sport = sport
        self.occurredOn = occurredOn
        self.note = note
        self.createdAt = createdAt
    }
}

public struct Invitation: Codable, Sendable, Equatable {
    public let code: String
    public let expiresAt: String
    public let coachName: String
    public let groupId: String?

    public init(
        code: String,
        expiresAt: String,
        coachName: String,
        groupId: String? = nil
    ) {
        self.code = code
        self.expiresAt = expiresAt
        self.coachName = coachName
        self.groupId = groupId
    }
}

public struct AttendanceQR: Codable, Sendable, Equatable {
    public let token: String
    public let expiresAt: String

    public init(token: String, expiresAt: String) {
        self.token = token
        self.expiresAt = expiresAt
    }
}

public struct CheckInResult: Codable, Sendable, Equatable {
    public let ok: Bool
    public let sessionId: String

    public init(ok: Bool, sessionId: String) {
        self.ok = ok
        self.sessionId = sessionId
    }
}

public struct NotificationSettings: Codable, Sendable, Equatable {
    public let announcements: Bool
    public let schedule: Bool
    public let payments: Bool

    public init(announcements: Bool, schedule: Bool, payments: Bool) {
        self.announcements = announcements
        self.schedule = schedule
        self.payments = payments
    }
}
