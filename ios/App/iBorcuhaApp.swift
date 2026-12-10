import BorcuhaCore
import SwiftUI
import UserNotifications

enum TrainingAppearance: String, CaseIterable, Identifiable {
    static let key = "training-appearance"

    case system, dark, light
    var id: Self { self }

    var title: String {
        switch self {
        case .system: "Как в системе"
        case .dark: "Тёмное"
        case .light: "Светлое"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .dark: .dark
        case .light: .light
        }
    }
}

@main
struct iBorcuhaApp: App {
    @UIApplicationDelegateAdaptor(NotificationDelegate.self) private var notifications
    @Environment(\.scenePhase) private var scenePhase
    @State private var model = AppModel()
    @State private var showsRoundTimer = false
    @AppStorage(TrainingAppearance.key) private var appearance = TrainingAppearance.system

    var body: some Scene {
        WindowGroup {
            Group {
                if model.account != nil {
                    TrainingTabs()
                        .id(model.account?.id)
                } else if model.sessionRestoration == .idle {
                    AuthenticationScreen()
                } else {
                    MatoriSessionRecoveryView(
                        state: model.sessionRestoration,
                        activeTimer: model.roundTimer.isActive,
                        openTimer: { model.roundTimer.requestOpen() },
                        retry: { Task { await model.restore() } },
                        signIn: { model.showSignInAfterRestoreFailure() }
                    )
                }
            }
            .fullScreenCover(isPresented: $showsRoundTimer, onDismiss: {
                model.roundTimer.setTimerVisible(false)
            }) {
                RoundTimerView()
                    .environment(model.roundTimer)
            }
            .preferredColorScheme(appearance.colorScheme)
            .environment(model)
            .environment(model.roundTimer)
            .onChange(of: model.roundTimer.openRequestID, initial: true) { _, request in
                if let request {
                    showsRoundTimer = true
                    model.roundTimer.consumeOpenRequest(request)
                }
            }
            .onChange(of: scenePhase, initial: true) { _, phase in
                model.roundTimer.setSceneActive(phase == .active)
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
                model.roundTimer.wallClockDidChange()
            }
            .tint(TrainingStyle.action)
            .task {
                notifications.onToken = { token in await model.registerNotificationToken(token) }
                notifications.onRegistrationFailure = { model.didFailPushRegistration() }
                notifications.onTimerRoute = { route in model.roundTimer.resolveNotificationRoute(route) }
                await model.restoreOnLaunch()
            }
            .onOpenURL { url in model.open(url) }
        }
    }
}

@MainActor
final class NotificationDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    var onToken: ((String) async -> Void)?
    var onRegistrationFailure: (() -> Void)?
    var onTimerRoute: ((RoundTimerNotificationRoute) -> Void)? {
        didSet {
            if let route = pendingTimerRoute {
                pendingTimerRoute = nil
                onTimerRoute?(route)
            }
        }
    }

    private var pendingTimerRoute: RoundTimerNotificationRoute?

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        let token = deviceToken.map { String(format: "%02x", $0) }.joined()
        Task { await onToken?(token) }
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: any Error) {
        onRegistrationFailure?()
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        if RoundTimerNotificationRoute.owns(notification.request.identifier) { return [] }
        return [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier,
              let route = RoundTimerNotificationRoute(identifier: response.notification.request.identifier) else { return }
        await openTimer(route)
    }

    private func openTimer(_ route: RoundTimerNotificationRoute) {
        if let onTimerRoute {
            onTimerRoute(route)
        } else {
            pendingTimerRoute = route
        }
    }
}

enum ServicePage: String, CaseIterable {
    case support = "/support"
    case privacy = "/privacy"

    var title: String {
        switch self {
        case .support: "Поддержка"
        case .privacy: "Конфиденциальность"
        }
    }
}

enum SessionRestorationState: Equatable {
    case idle, restoring, slow, failed(String)
}

@MainActor @Observable
final class AppModel {
    private static let slowRestorationDelay: Duration = .seconds(3)

    let client: BorcuhaClient?
    private let apiURL: URL?
    @ObservationIgnored private var sessionObserver: Task<Void, Never>?
    @ObservationIgnored private var authenticationRevision = UUID()
    @ObservationIgnored private var launchRestorationAttempted = false
    @ObservationIgnored private var needsLocalSessionLookup = false
    @ObservationIgnored private var restoration: (id: UUID, task: Task<Void, Never>)?
    @ObservationIgnored private var signingIn = false
    let roundTimer: RoundTimerController
    private(set) var activityHealth: ActivityHealthController?
    private(set) var account: Account? {
        didSet {
            if let account, let apiURL {
                roundTimer.authenticate(origin: apiURL, id: account.id)
            } else if oldValue != nil {
                roundTimer.signOut()
            }
            if oldValue?.id != account?.id { updateActivityHealthOwner() }
        }
    }
    var role: Role = .athlete {
        didSet {
            if oldValue != role { updateActivityHealthOwner() }
        }
    }
    private(set) var sessionRestoration: SessionRestorationState = .idle
    var restoreError: String? {
        if client == nil { return readableError(AppIssue.configuration) }
        if case .failed(let message) = sessionRestoration { return message }
        return nil
    }
    var authLink: AuthLink?
    var authNotice: String?
    var pendingInvitation: String?

    init() {
        let address = Bundle.main.object(forInfoDictionaryKey: "BorcuhaAPIBaseURL") as? String
        if let address, let url = URL(string: address), BorcuhaClient.isSupportedBaseURL(url) {
            apiURL = url
            let credentials = KeychainRefreshTokenStore(account: url.absoluteString)
            client = BorcuhaClient(baseURL: url, tokenStore: credentials)
            let saved = Result { try credentials.localSession() }
            let ownerID = (try? saved.get())?.accountID
            let owner = ownerID.map { RoundTimerStorage.accountKey(origin: url, accountID: $0) }
            roundTimer = RoundTimerController(offlineOwner: owner)
            switch saved {
            case .success(nil):
                roundTimer.discardUnverifiedAccountRun()
            case .success(.some):
                sessionRestoration = .restoring
            case .failure(let error):
                needsLocalSessionLookup = true
                sessionRestoration = .failed(readableError(error))
            }
        } else {
            apiURL = nil
            client = nil
            roundTimer = RoundTimerController()
        }
        if let client {
            sessionObserver = Task { [weak self, invalidations = client.sessionInvalidations] in
                for await invalidation in invalidations {
                    await self?.sessionInvalidated(invalidation)
                }
            }
        }
    }

    deinit {
        sessionObserver?.cancel()
        restoration?.task.cancel()
    }

    func requireClient() throws -> BorcuhaClient {
        guard let client else { throw AppIssue.configuration }
        return client
    }

    func url(for page: ServicePage) -> URL? {
        guard let apiURL else { return nil }
        return URL(string: page.rawValue, relativeTo: apiURL)?.absoluteURL
    }

    func restoreOnLaunch() async {
        guard !launchRestorationAttempted else { return }
        launchRestorationAttempted = true
        if sessionRestoration == .restoring { await restore() }
    }

    func restore() async {
        guard account == nil, !signingIn, sessionRestoration != .idle, let client else { return }
        if let restoration {
            await restoration.task.value
            return
        }

        let id = UUID()
        let revision = authenticationRevision
        sessionRestoration = .restoring
        let task = Task { [weak self] in
            guard let self else { return }
            await performRestoration(client: client, id: id, revision: revision)
        }
        restoration = (id, task)
        await task.value
    }

    private func performRestoration(client: BorcuhaClient, id: UUID, revision: UUID) async {
        defer { if restoration?.id == id { restoration = nil } }
        let slowNotice = Task { [weak self] in
            do { try await Task.sleep(for: Self.slowRestorationDelay) } catch { return }
            guard let self, isCurrentRestoration(id: id, revision: revision) else { return }
            sessionRestoration = .slow
        }
        defer { slowNotice.cancel() }

        do {
            if needsLocalSessionLookup, let apiURL {
                let credentials = KeychainRefreshTokenStore(account: apiURL.absoluteString)
                let saved = try await Task.detached { try credentials.localSession() }.value
                guard isCurrentRestoration(id: id, revision: revision) else { return }
                needsLocalSessionLookup = false
                if let ownerID = saved?.accountID {
                    roundTimer.establishLocalOwner(RoundTimerStorage.accountKey(origin: apiURL, accountID: ownerID))
                }
            }

            let restored = try await client.restoreSession()
            guard isCurrentRestoration(id: id, revision: revision) else { return }
            if let restored {
                restoration = nil
                didAuthenticate(restored)
            } else {
                roundTimer.discardUnverifiedAccountRun()
                sessionRestoration = .idle
            }
        } catch {
            guard isCurrentRestoration(id: id, revision: revision) else { return }
            sessionRestoration = authLink == nil ? .failed(readableError(error)) : .idle
        }
    }

    private func isCurrentRestoration(id: UUID, revision: UUID) -> Bool {
        !Task.isCancelled && restoration?.id == id && authenticationRevision == revision && account == nil
    }

    func showSignInAfterRestoreFailure() {
        guard case .failed = sessionRestoration else { return }
        sessionRestoration = .idle
    }

    func login(email: String, password: String) async throws {
        guard !signingIn else { throw BorcuhaError.sessionChanged }
        let client = try requireClient()
        let revision = authenticationRevision
        signingIn = true
        defer { signingIn = false }
        // Let the client finish an outstanding token rotation without applying its result to this view.
        restoration?.task.cancel()
        restoration = nil
        if sessionRestoration == .restoring || sessionRestoration == .slow { sessionRestoration = .idle }
        let authenticated = try await client.login(email: email, password: password)
        guard authenticationRevision == revision else { throw BorcuhaError.sessionChanged }
        didAuthenticate(authenticated)
    }

    private func didAuthenticate(_ account: Account) {
        authenticationRevision = UUID()
        sessionRestoration = .idle
        self.account = account
        let saved = UserDefaults.standard.string(forKey: roleKey(account.id)).flatMap(Role.init(rawValue:))
        role = account.isCoach ? (saved ?? account.preferredRole) : .athlete
        if pendingInvitation != nil { selectRole(.athlete) }
        Task {
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            if self.account?.id == account.id && settings.authorizationStatus == .authorized {
                requestPushRegistration()
            }
        }
    }

    func selectRole(_ selected: Role) {
        guard let account, selected == .athlete || account.isCoach else { return }
        role = selected
        UserDefaults.standard.set(selected == .coach ? "coach" : "athlete", forKey: roleKey(account.id))
    }

    func updateAccount(_ input: AccountUpdate) async throws {
        guard let ownerID = account?.id else { throw BorcuhaError.unauthenticated }
        let revision = authenticationRevision
        let updated = try await requireClient().updateAccount(input)
        guard revision == authenticationRevision, account?.id == ownerID, updated.id == ownerID else {
            throw BorcuhaError.sessionChanged
        }
        account = updated
    }

    func signOut(deletingLocalData: Bool = false) async {
        clearLocalAccount(deletingLocalData: deletingLocalData)
        if let client {
            try? await client.logout()
        }
    }

    private func sessionInvalidated(_ invalidation: UUID) async {
        guard let ownerID = account?.id, let client else { return }
        let revision = authenticationRevision
        guard await client.currentSessionInvalidation == invalidation,
              revision == authenticationRevision, account?.id == ownerID else { return }
        clearLocalAccount(deletingLocalData: false)
    }

    private func clearLocalAccount(deletingLocalData: Bool) {
        authenticationRevision = UUID()
        restoration?.task.cancel()
        restoration = nil
        sessionRestoration = .idle
        let deletedOwnerID = deletingLocalData ? account?.id : nil
        if deletingLocalData { roundTimer.deleteAuthenticatedConfiguration() }
        if account == nil { roundTimer.discardUnverifiedAccountRun() }
        account = nil
        if let deletedOwnerID { ActivityHealthController.forget(ownerID: deletedOwnerID) }
        role = .athlete
        pendingInvitation = nil
        notificationError = nil
        UIApplication.shared.unregisterForRemoteNotifications()
        UNUserNotificationCenter.current().removeAllDeliveredNotifications()
    }

    private func updateActivityHealthOwner() {
        let ownerID = role == .athlete ? account?.id : nil
        guard activityHealth?.ownerID != ownerID else { return }
        activityHealth?.deactivateOwner()
        activityHealth = ownerID.map(ActivityHealthController.init(ownerID:))
    }

    func registerNotificationToken(_ token: String) async {
        guard let accountId = account?.id, let client, let environment = pushEnvironment else { return }
        do {
            try await client.registerDevice(token: token, environment: environment)
            if account?.id == accountId { notificationError = nil }
        } catch {
            if account?.id == accountId { notificationError = readableError(error) }
        }
    }

    var notificationError: String?

    private var pushEnvironment: String? {
        switch Bundle.main.object(forInfoDictionaryKey: "BorcuhaAPNSEnvironment") as? String {
        case "development", "sandbox": "sandbox"
        case "production": "production"
        default: nil
        }
    }

    func requestPushRegistration() {
        guard account != nil else { return }
        guard pushEnvironment != nil else {
            notificationError = "В этой сборке push-уведомления не подключены."
            return
        }
        UIApplication.shared.registerForRemoteNotifications()
    }

    func didFailPushRegistration() {
        guard account != nil else { return }
        notificationError = "iOS не удалось зарегистрировать push-уведомления. Проверьте подключение и откройте настройки уведомлений снова."
    }

    func open(_ url: URL) {
        let customScheme = url.scheme?.lowercased() == "iborcuha"
        let ownOrigin = url.scheme == "https" && apiURL?.scheme == "https"
            && url.host?.lowercased() == apiURL?.host?.lowercased()
            && (url.port ?? 443) == (apiURL?.port ?? 443)
        guard (customScheme || ownOrigin), url.user == nil, url.password == nil else { return }
        if let link = AuthLink(url: url) {
            authLink = link
            showSignInAfterRestoreFailure()
        } else if url.host == "join",
                  let code = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                    .queryItems?.first(where: { $0.name == "code" })?.value?.optionalValue {
            if account != nil { selectRole(.athlete) }
            pendingInvitation = code
        }
    }

    private func roleKey(_ id: String) -> String { "training-role.\(id)" }
}

struct AuthLink: Equatable, Identifiable {
    enum Kind { case verify, reset }
    let kind: Kind
    let token: String
    var id: String { token }

    init?(url: URL) {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let token = components.queryItems?.first(where: { $0.name == "token" })?.value,
              !token.isEmpty else { return nil }
        switch [components.host ?? "", components.path].joined(separator: "/").split(separator: "/").last {
        case "verify", "verify-email": kind = .verify
        case "reset", "reset-password": kind = .reset
        default: return nil
        }
        self.token = token
    }
}

enum AppIssue: LocalizedError {
    case configuration, message(String)

    var errorDescription: String? {
        switch self {
        case .configuration: "Адрес сервера Matori не настроен."
        case .message(let text): text
        }
    }
}

func readableError(_ error: Error) -> String {
    if let urlError = error as? URLError, urlError.code == .notConnectedToInternet {
        return "Нет подключения к интернету. Проверьте сеть и повторите."
    }
    return error.localizedDescription
}
