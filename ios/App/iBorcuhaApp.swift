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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var model = AppModel()
    @State private var timerAccountID: String?
    @AppStorage(TrainingAppearance.key) private var appearance = TrainingAppearance.system

    var body: some Scene {
        WindowGroup {
            ZStack {
                switch model.sessionState {
                case .authenticated(let account):
                    authenticatedContent(accountID: account.id)
                        .id(account.id)
                        .transition(.identity)
                case .signedOut:
                    AuthenticationScreen().transition(.identity)
                case .starting, .restoring, .retryRequired:
                    MatoriSessionOpeningView(error: recoveryMessage,
                                            retry: { Task { await model.restore() } },
                                            signIn: { model.beginAuthenticationInteraction() })
                        .zIndex(1).transition(.opacity)
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: isOpening)
            .preferredColorScheme(isOpening ? nil : appearance.colorScheme)
            .environment(model)
            .environment(model.roundTimer)
            .onChange(of: model.account?.id) { _, accountID in
                if timerAccountID != accountID { timerAccountID = nil }
            }
            .onChange(of: model.authLink) { _, link in
                if link != nil { timerAccountID = nil }
            }
            .onChange(of: scenePhase, initial: true) { _, phase in
                model.roundTimer.setSceneActive(phase == .active)
                if phase == .active { Task { await model.restoreOnLaunch() } }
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

    private var isOpening: Bool {
        switch model.sessionState {
        case .starting, .restoring, .retryRequired: true
        case .signedOut, .authenticated: false
        }
    }

    private var recoveryMessage: String? {
        if case .retryRequired(let reason) = model.sessionState { return reason }
        return nil
    }

    private func authenticatedContent(accountID: String) -> some View {
        TrainingTabs()
            .fullScreenCover(isPresented: Binding(
                get: { timerAccountID == accountID && model.account?.id == accountID && model.authLink == nil },
                set: { if !$0 && timerAccountID == accountID { timerAccountID = nil } }
            )) {
                if model.account?.id == accountID, model.authLink == nil {
                    RoundTimerView()
                }
            }
            .onChange(of: model.roundTimer.openRequestID, initial: true) { _, request in
                guard let request else { return }
                model.roundTimer.consumeOpenRequest(request)
                if model.account?.id == accountID, model.authLink == nil {
                    timerAccountID = accountID
                }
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

@MainActor @Observable
final class AppModel {
    enum SessionState: Equatable {
        case starting
        case restoring
        case signedOut
        case authenticated(Account)
        case retryRequired(String)

        fileprivate var account: Account? {
            guard case .authenticated(let account) = self else { return nil }
            return account
        }
    }

    let client: BorcuhaClient?
    private let apiURL: URL?
    @ObservationIgnored private var sessionObserver: Task<Void, Never>?
    @ObservationIgnored private var authenticationRevision = UUID()
    @ObservationIgnored private var restoration: (id: UUID, task: Task<Void, Never>)?
    @ObservationIgnored private var signingIn: (attempt: BorcuhaClient.LoginAttempt, task: Task<Account, Error>)?
    let roundTimer: RoundTimerController
    private(set) var activityHealth: ActivityHealthController?
    private(set) var sessionState: SessionState = .starting {
        didSet {
            if let account, let apiURL {
                roundTimer.authenticate(origin: apiURL, id: account.id)
            } else if oldValue.account != nil {
                roundTimer.signOut()
            }
            if oldValue.account?.id != account?.id { updateActivityHealthOwner() }
        }
    }
    var account: Account? { sessionState.account }
    private(set) var role: Role = .athlete {
        didSet {
            if oldValue != role { updateActivityHealthOwner() }
        }
    }
    var restoreError: String? {
        if client == nil { return readableError(AppIssue.configuration) }
        if case .retryRequired(let message) = sessionState { return message }
        return nil
    }
    var authLink: AuthLink?
    var authNotice: String?
    var pendingInvitation: String?

    convenience init() {
        let address = Bundle.main.object(forInfoDictionaryKey: "BorcuhaAPIBaseURL") as? String
        if let address, let url = URL(string: address), BorcuhaClient.isSupportedBaseURL(url) {
            self.init(apiURL: url, client: BorcuhaClient(baseURL: url))
        } else {
            self.init(apiURL: nil, client: nil)
        }
    }

    init(apiURL: URL?, client: BorcuhaClient?, roundTimer: RoundTimerController = .init()) {
        self.apiURL = apiURL
        self.client = client
        self.roundTimer = roundTimer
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
        signingIn?.task.cancel()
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
        switch sessionState {
        case .starting, .restoring: await restore()
        case .signedOut, .authenticated, .retryRequired: break
        }
    }

    func restore() async {
        if let restoration {
            await restoration.task.value
            return
        }
        switch sessionState {
        case .starting, .retryRequired: break
        case .restoring, .signedOut, .authenticated: return
        }
        guard let client else {
            sessionState = .signedOut
            return
        }

        sessionState = .restoring
        let id = UUID()
        let revision = authenticationRevision
        let task = Task { [weak self] in
            guard let self else { return }
            await performRestoration(client: client, id: id, revision: revision)
        }
        restoration = (id, task)
        await task.value
    }

    private func performRestoration(client: BorcuhaClient, id: UUID, revision: UUID) async {
        defer { if restoration?.id == id { restoration = nil } }
        do {
            let restored = try await client.restoreSession()
            guard isCurrentRestoration(id: id, revision: revision) else { return }
            if let restored {
                didAuthenticate(restored)
            } else {
                sessionState = .signedOut
            }
        } catch {
            guard isCurrentRestoration(id: id, revision: revision) else { return }
            sessionState = .retryRequired(readableError(error))
        }
    }

    private func isCurrentRestoration(id: UUID, revision: UUID) -> Bool {
        !Task.isCancelled && restoration?.id == id && authenticationRevision == revision
    }

    func beginAuthenticationInteraction() {
        switch sessionState {
        case .starting, .restoring, .retryRequired:
            cancelRestoration()
            sessionState = .signedOut
        case .signedOut, .authenticated:
            break
        }
    }

    private func cancelRestoration() {
        authenticationRevision = UUID()
        restoration?.task.cancel()
        restoration = nil
    }

    func pendingRegistration() async throws -> PendingRegistration? {
        try await requireClient().pendingRegistration()
    }

    func login(email: String, password: String) async throws {
        guard authLink == nil else { throw CancellationError() }
        guard signingIn == nil else { throw BorcuhaError.sessionChanged }
        let client = try requireClient()
        beginAuthenticationInteraction()
        let attempt = BorcuhaClient.LoginAttempt()
        let task = Task { try await client.login(email: email, password: password, attempt: attempt) }
        signingIn = (attempt, task)
        let result = await withTaskCancellationHandler {
            await task.result
        } onCancel: {
            _ = attempt.cancelUnlessCommitted()
            task.cancel()
        }
        guard signingIn?.attempt === attempt else { throw CancellationError() }
        signingIn = nil
        didAuthenticate(try result.get())
    }

    private func interruptLogin() -> Account? {
        guard let signingIn else { return nil }
        self.signingIn = nil
        let committed = signingIn.attempt.cancelUnlessCommitted()
        if committed == nil { signingIn.task.cancel() }
        return committed
    }

    private func didAuthenticate(_ account: Account) {
        authenticationRevision = UUID()
        let saved = UserDefaults.standard.string(forKey: roleKey(account.id)).flatMap(Role.init(rawValue:))
        if pendingInvitation != nil {
            role = .athlete
            UserDefaults.standard.set(Role.athlete.rawValue, forKey: roleKey(account.id))
        } else {
            role = account.isCoach ? (saved ?? account.preferredRole) : .athlete
        }
        sessionState = .authenticated(account)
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
        sessionState = .authenticated(updated)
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
        cancelRestoration()
        _ = interruptLogin()
        let deletedOwnerID = deletingLocalData ? account?.id : nil
        if deletingLocalData { roundTimer.deleteAuthenticatedConfiguration() }
        sessionState = .signedOut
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
            beginAuthenticationInteraction()
            if let committed = interruptLogin() { didAuthenticate(committed) }
            authLink = link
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
