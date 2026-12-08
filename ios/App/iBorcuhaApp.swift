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
    @State private var model = AppModel()
    @AppStorage(TrainingAppearance.key) private var appearance = TrainingAppearance.system

    var body: some Scene {
        WindowGroup {
            Group {
                if model.restoring {
                    ProgressView("Вход в Matori…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(TrainingStyle.canvas.ignoresSafeArea())
                } else if model.account != nil {
                    TrainingTabs()
                        .id(model.account?.id)
                } else {
                    AuthenticationScreen()
                }
            }
            .preferredColorScheme(appearance.colorScheme)
            .environment(model)
            .tint(TrainingStyle.action)
            .task {
                notifications.onToken = { token in await model.registerNotificationToken(token) }
                notifications.onRegistrationFailure = { model.didFailPushRegistration() }
                await model.restore()
            }
            .onOpenURL { url in model.open(url) }
        }
    }
}

@MainActor
final class NotificationDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    var onToken: ((String) async -> Void)?
    var onRegistrationFailure: (() -> Void)?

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
        [.banner, .list, .sound]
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
    let client: BorcuhaClient?
    private let apiURL: URL?
    var account: Account?
    var role: Role = .athlete
    var restoring = true
    var restoreError: String?
    var authLink: AuthLink?
    var authNotice: String?
    var pendingInvitation: String?

    init() {
        let address = Bundle.main.object(forInfoDictionaryKey: "BorcuhaAPIBaseURL") as? String
        if let address, let url = URL(string: address), BorcuhaClient.isSupportedBaseURL(url) {
            apiURL = url
            client = BorcuhaClient(baseURL: url)
        } else {
            apiURL = nil
            client = nil
        }
    }

    func requireClient() throws -> BorcuhaClient {
        guard let client else { throw AppIssue.configuration }
        return client
    }

    func url(for page: ServicePage) -> URL? {
        guard let apiURL else { return nil }
        return URL(string: page.rawValue, relativeTo: apiURL)?.absoluteURL
    }

    func restore() async {
        restoring = true
        restoreError = nil
        defer { restoring = false }
        do {
            if let restored = try await requireClient().restoreSession() {
                didAuthenticate(restored)
            }
        } catch {
            restoreError = readableError(error)
        }
    }

    func didAuthenticate(_ account: Account) {
        self.account = account
        let saved = UserDefaults.standard.string(forKey: roleKey(account.id)).flatMap(Role.init(rawValue:))
        role = account.isCoach ? (saved ?? account.preferredRole) : .athlete
        if pendingInvitation != nil { selectRole(.athlete) }
        restoreError = nil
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

    func signOut() async {
        account = nil
        role = .athlete
        pendingInvitation = nil
        notificationError = nil
        UIApplication.shared.unregisterForRemoteNotifications()
        UNUserNotificationCenter.current().removeAllDeliveredNotifications()
        if let client {
            try? await client.logout()
        }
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
