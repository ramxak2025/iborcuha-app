# Native API

Import `BorcuhaCore`. Construct `BorcuhaClient(baseURL: URL)` with the full `/api/v1` base. The actor owns the session and secure refresh token. Methods are `async throws`. Use `restoreSession() -> Account?` at launch, `login(email:password:) -> Account`, and `logout()` for local sign-out and server revocation. Clear the screen's account state and data immediately on logout while the actor clears credentials before attempting revocation. A `BorcuhaError` exposes its user-facing `localizedDescription`, optional server `code`, and indicators `requiresLogin` and `isOffline`.

DTOs and field names follow [Architecture](ARCHITECTURE.md). Enum types are `Role` (`.athlete`, `.coach`), `MembershipType` (`.period`, `.visits`), `SessionStatus` (`.scheduled`, `.cancelled`), `ProgressKind` (`.weight`, `.rank`, `.achievement`). Membership status is String. Optional request values default to nil. Methods returning no value omit their return type below.

~~~swift
register(email: String, password: String, name: String, isCoach: Bool = false) -> Registration
login(email: String, password: String) -> Account
restoreSession() -> Account?
refresh() -> Account
logout()
verify(token: String, password: String? = nil)
pendingRegistration() throws -> PendingRegistration? // Actor-isolated. Use try await from the app.
resendVerification(email: String, registrationAttempt: String? = nil)
forgotPassword(email: String)
resetPassword(token: String, password: String)
currentAccount() -> Account
updateAccount(_ input: AccountUpdate) -> Account
deleteAccount(password: String)

connections() -> [CoachConnection]
disconnect(coachId: String)
createInvitation(groupId: String? = nil) -> Invitation
join(code: String) -> CoachConnection
groups(role: Role) -> [TrainingGroup]
createGroup(_ input: GroupCreate) -> TrainingGroup
updateGroup(id: String, _ input: GroupUpdate) -> TrainingGroup
deleteGroup(id: String)
athletes(groupId: String? = nil) -> [AthleteSummary]
addGroupMember(groupId: String, athleteId: String)
removeGroupMember(groupId: String, athleteId: String)

sessions(role: Role, from: String? = nil, to: String? = nil) -> [TrainingSession]
createSession(_ input: SessionCreate) -> TrainingSession
updateSession(id: String, _ input: SessionUpdate) -> TrainingSession
attendance(sessionId: String) -> [AttendanceMember]
setAttendance(sessionId: String, athleteId: String, present: Bool) -> AttendanceMember
attendanceQR(sessionId: String) -> AttendanceQR
checkIn(token: String) -> CheckInResult

memberships(role: Role) -> [Membership]
payments(role: Role) -> [Payment]
createMembership(_ input: MembershipCreate, idempotencyKey: UUID) -> Membership
createPayment(_ input: PaymentCreate, idempotencyKey: UUID) -> Payment

materials(role: Role) -> [TrainingMaterial]
material(id: String, role: Role) -> TrainingMaterial
materialCategories(role: Role) -> [MaterialCategory]
createMaterialCategory(_ input: MaterialCategoryCreate) -> MaterialCategory
updateMaterialCategory(id: String, _ input: MaterialCategoryUpdate) -> MaterialCategory
reorderMaterialCategories(_ input: MaterialCategoryOrder)
deleteMaterialCategory(id: String)
practice(role: Role, date: String? = nil, groupId: String? = nil) -> [GroupPractice]
setPractice(groupId: String, date: String, materialIds: [String]) -> GroupPractice
tournaments() -> TournamentCalendar
tournamentDetail(id: String) -> TournamentDetail
createMaterial(_ input: MaterialCreate) -> TrainingMaterial
updateMaterial(id: String, _ input: MaterialUpdate) -> TrainingMaterial
deleteMaterial(id: String)
announcements(role: Role) -> [Announcement]
createAnnouncement(_ input: AnnouncementCreate) -> Announcement
deleteAnnouncement(id: String)
readAnnouncement(id: String)
progress() -> [ProgressEntry]
createProgress(_ input: ProgressCreate) -> ProgressEntry
deleteProgress(id: String)
registerDevice(token: String, environment: String)
deleteDevice(token: String)
notificationSettings() -> NotificationSettings
updateNotificationSettings(_ input: NotificationSettingsUpdate) -> NotificationSettings
~~~

Every request type accepts memberwise parameters in wire order. Updates accept optional fields. Reuse a finance UUID for retries of the same submitted form. `APIDate.parse(_:timeZone:)` interprets a calendar date in the supplied time zone, which defaults to the current time zone. ISO timestamps with offsets retain their absolute instant. `APIDate` also provides `timestamp(_:)` and `dateOnly(_:timeZone:)`. `Money` provides `formatted(_:currency:locale:)` and `minorUnits(from:locale:)`.

`Registration.registrationAttempt` is an optional nonce. The client stores a returned nonce and the normalized email in a separate per-origin Keychain record, which `pendingRegistration()` can read after relaunch. Pass the matching nonce when resending verification. The server returns a generic success for requests without a matching nonce. `verify(token:password:)` includes the stored nonce automatically and sends a password only when supplied explicitly. On a different device, verification requires the password entered during registration. Successful verification or login for the matching email clears the pending record. The registration record stores only the email and nonce.

## Build and configuration

Run `xcodegen generate --spec ios/project.yml` at the repository root, then open `ios/iBorcuha.xcodeproj`. The app targets iPhone on iOS 18 and later. The shared iBorcuha scheme includes Core tests. Run portable package tests with `swift test --package-path ios/Packages/BorcuhaCore`.

The app reads `BorcuhaAPIBaseURL` from its Info.plist. Debug defaults to `http://localhost:3100/api/v1` for the simulator and accepts HTTP only for loopback hosts. Release defaults to `https://62.217.182.252/api/v1`. Set `BORCUHA_API_BASE_URL = https:$(SLASH)$(SLASH)example.com/api/v1` in the ignored `ios/Configuration/Local.xcconfig` or provide the full URL as an Xcode build-setting override.

Device builds use `Configuration/Push.entitlements`. Enable Push Notifications on the explicit App ID and use a provisioning profile with the appropriate entitlement. Debug and Release are development builds and report `sandbox` to the server. Distribution reports `production`. Both app metadata and the requested entitlement use the same build setting. See [native signing](NATIVE_BUILD.md) for a development archive without push and current provisioning status.

Email links open the server-hosted action page, which can launch `iborcuha://verify?token=…` or `iborcuha://reset-password?token=…`. Invitation links use `iborcuha://join?code=…`. The attendance QR response contains an opaque signed `token` and an ISO timestamp `expiresAt`. Encode the raw token when displaying a QR; the reader may also accept `iborcuha://check-in?token=…`. The server validates expiry, group access, and duplicate scans.
