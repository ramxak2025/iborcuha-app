import Foundation

extension BorcuhaClient {
    public func resendVerification(email: String, registrationAttempt: String? = nil) async throws {
        struct Input: Encodable { let email: String; let registrationAttempt: String? }
        let _: OK = try await send("POST", ["auth", "resend-verification"], body: Input(
            email: email, registrationAttempt: registrationAttempt
        ))
    }

    public func forgotPassword(email: String) async throws {
        let _: OK = try await send("POST", ["auth", "forgot-password"], body: ["email": email])
    }

    public func resetPassword(token: String, password: String) async throws {
        let _: OK = try await send("POST", ["auth", "reset-password"], body: ["token": token, "password": password])
    }

    public func connections() async throws -> [CoachConnection] {
        let response: Items<CoachConnection> = try await authorized("GET", ["connections"])
        return response.items
    }

    public func disconnect(coachId: String) async throws {
        let _: OK = try await authorized("DELETE", ["connections", coachId])
    }

    public func createInvitation(groupId: String? = nil) async throws -> Invitation {
        struct Input: Encodable { let groupId: String? }
        return try await authorized("POST", ["invitations"], body: Input(groupId: groupId))
    }

    public func join(code: String) async throws -> CoachConnection {
        try await authorized("POST", ["connections", "join"], body: ["code": code])
    }

    public func groups(role: Role) async throws -> [TrainingGroup] {
        try await roleList("groups", role: role)
    }

    public func createGroup(_ input: GroupCreate) async throws -> TrainingGroup {
        try await authorized("POST", ["groups"], body: input)
    }

    public func updateGroup(id: String, _ input: GroupUpdate) async throws -> TrainingGroup {
        try await authorized("PATCH", ["groups", id], body: input)
    }

    public func deleteGroup(id: String) async throws {
        let _: OK = try await authorized("DELETE", ["groups", id])
    }

    public func athletes(groupId: String? = nil) async throws -> [AthleteSummary] {
        let query = groupId.map { [URLQueryItem(name: "groupId", value: $0)] } ?? []
        let response: Items<AthleteSummary> = try await authorized("GET", ["athletes"], query: query)
        return response.items
    }

    public func addGroupMember(groupId: String, athleteId: String) async throws {
        let _: OK = try await authorized("PUT", ["groups", groupId, "members", athleteId])
    }

    public func removeGroupMember(groupId: String, athleteId: String) async throws {
        let _: OK = try await authorized("DELETE", ["groups", groupId, "members", athleteId])
    }

    public func sessions(role: Role, from: String? = nil, to: String? = nil) async throws -> [TrainingSession] {
        var query = [URLQueryItem(name: "role", value: role.rawValue)]
        if let from { query.append(URLQueryItem(name: "from", value: from)) }
        if let to { query.append(URLQueryItem(name: "to", value: to)) }
        let response: Items<TrainingSession> = try await authorized("GET", ["sessions"], query: query)
        return response.items
    }

    public func createSession(_ input: SessionCreate) async throws -> TrainingSession {
        try await authorized("POST", ["sessions"], body: input)
    }

    public func updateSession(id: String, _ input: SessionUpdate) async throws -> TrainingSession {
        try await authorized("PATCH", ["sessions", id], body: input)
    }

    public func attendance(sessionId: String) async throws -> [AttendanceMember] {
        let response: Items<AttendanceMember> = try await authorized("GET", ["sessions", sessionId, "attendance"])
        return response.items
    }

    public func setAttendance(sessionId: String, athleteId: String, present: Bool) async throws -> AttendanceMember {
        try await authorized("PUT", ["sessions", sessionId, "attendance", athleteId], body: ["present": present])
    }

    public func attendanceQR(sessionId: String) async throws -> AttendanceQR {
        try await authorized("POST", ["sessions", sessionId, "qr"])
    }

    public func checkIn(token: String) async throws -> CheckInResult {
        try await authorized("POST", ["attendance", "check-in"], body: ["token": token])
    }

    public func memberships(role: Role) async throws -> [Membership] {
        try await roleList("memberships", role: role)
    }

    public func payments(role: Role) async throws -> [Payment] {
        try await roleList("payments", role: role)
    }

    public func createMembership(_ input: MembershipCreate, idempotencyKey: UUID) async throws -> Membership {
        try await authorized("POST", ["memberships"], body: input, idempotencyKey: idempotencyKey)
    }

    public func createPayment(_ input: PaymentCreate, idempotencyKey: UUID) async throws -> Payment {
        try await authorized("POST", ["payments"], body: input, idempotencyKey: idempotencyKey)
    }

    public func materials(role: Role) async throws -> [TrainingMaterial] {
        try await roleList("materials", role: role)
    }

    public func material(id: String, role: Role) async throws -> TrainingMaterial {
        try await authorized("GET", ["materials", id], query: [URLQueryItem(name: "role", value: role.rawValue)])
    }

    public func createMaterial(_ input: MaterialCreate) async throws -> TrainingMaterial {
        try await authorized("POST", ["materials"], body: input)
    }

    public func updateMaterial(id: String, _ input: MaterialUpdate) async throws -> TrainingMaterial {
        try await authorized("PATCH", ["materials", id], body: input)
    }

    public func deleteMaterial(id: String) async throws {
        let _: OK = try await authorized("DELETE", ["materials", id])
    }

    public func materialCategories(role: Role) async throws -> [MaterialCategory] {
        try await roleList("material-categories", role: role)
    }

    public func createMaterialCategory(_ input: MaterialCategoryCreate) async throws -> MaterialCategory {
        try await authorized("POST", ["material-categories"], body: input)
    }

    public func updateMaterialCategory(id: String, _ input: MaterialCategoryUpdate) async throws -> MaterialCategory {
        try await authorized("PATCH", ["material-categories", id], body: input)
    }

    public func reorderMaterialCategories(_ input: MaterialCategoryOrder) async throws {
        let _: OK = try await authorized("PUT", ["material-categories", "order"], body: input)
    }

    public func deleteMaterialCategory(id: String) async throws {
        let _: OK = try await authorized("DELETE", ["material-categories", id])
    }

    public func practice(role: Role, date: String? = nil, groupId: String? = nil) async throws -> [GroupPractice] {
        var query = [URLQueryItem(name: "role", value: role.rawValue)]
        if let date { query.append(URLQueryItem(name: "date", value: date)) }
        if let groupId { query.append(URLQueryItem(name: "groupId", value: groupId)) }
        let response: Items<GroupPractice> = try await authorized("GET", ["practice"], query: query)
        return response.items
    }

    public func setPractice(groupId: String, date: String, materialIds: [String]) async throws -> GroupPractice {
        try await authorized("PUT", ["groups", groupId, "practice", date], body: ["materialIds": materialIds])
    }

    public func tournaments() async throws -> TournamentCalendar {
        try await authorized("GET", ["tournaments"])
    }

    public func tournamentDetail(id: String) async throws -> TournamentDetail {
        try await authorized("GET", ["tournaments", id])
    }

    public func announcements(role: Role) async throws -> [Announcement] {
        try await roleList("announcements", role: role)
    }

    public func createAnnouncement(_ input: AnnouncementCreate) async throws -> Announcement {
        try await authorized("POST", ["announcements"], body: input)
    }

    public func deleteAnnouncement(id: String) async throws {
        let _: OK = try await authorized("DELETE", ["announcements", id])
    }

    public func readAnnouncement(id: String) async throws {
        let _: OK = try await authorized("POST", ["announcements", id, "read"])
    }

    public func progress() async throws -> [ProgressEntry] {
        let response: Items<ProgressEntry> = try await authorized("GET", ["progress"])
        return response.items
    }

    public func createProgress(_ input: ProgressCreate) async throws -> ProgressEntry {
        try await authorized("POST", ["progress"], body: input)
    }

    public func deleteProgress(id: String) async throws {
        let _: OK = try await authorized("DELETE", ["progress", id])
    }

    public func registerDevice(token: String, environment: String) async throws {
        let _: OK = try await authorized("PUT", ["devices"], body: ["token": token, "environment": environment])
    }

    public func deleteDevice(token: String) async throws {
        let _: OK = try await authorized("DELETE", ["devices", token])
    }

    public func notificationSettings() async throws -> NotificationSettings {
        try await authorized("GET", ["notification-settings"])
    }

    public func updateNotificationSettings(_ input: NotificationSettingsUpdate) async throws -> NotificationSettings {
        try await authorized("PATCH", ["notification-settings"], body: input)
    }

    private func roleList<Item: Decodable>(_ resource: String, role: Role) async throws -> [Item] {
        let query = [URLQueryItem(name: "role", value: role.rawValue)]
        let result: Items<Item> = try await authorized("GET", [resource], query: query)
        return result.items
    }
}
