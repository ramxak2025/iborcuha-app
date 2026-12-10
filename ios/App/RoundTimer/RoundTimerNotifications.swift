import BorcuhaCore
import Foundation
import UserNotifications

struct RoundTimerNotificationRoute: Sendable {
    private static let prefix = "matori-round-timer."

    let account: String
    let sessionID: UUID
    let notificationID: String?

    static func owns(_ identifier: String) -> Bool {
        identifier.hasPrefix(prefix)
    }

    init(account: String, sessionID: UUID) {
        self.account = account
        self.sessionID = sessionID
        notificationID = nil
    }

    init?(identifier: String) {
        guard Self.owns(identifier) else { return nil }
        let components = identifier.dropFirst(Self.prefix.count).split(separator: ".")
        guard components.count == 4, let id = UUID(uuidString: String(components[1])) else { return nil }
        account = String(components[0])
        sessionID = id
        notificationID = identifier
    }

    func identifier(revision: UUID, index: Int) -> String {
        Self.prefix + "\(account).\(sessionID.uuidString).\(revision.uuidString).\(index)"
    }
}

@MainActor
final class RoundTimerNotifications {
    private let center = UNUserNotificationCenter.current()
    private var revision = UUID()
    private var scheduledIDs = Set<String>()
    private var requests: Task<Void, Never>?
    var onIssueUpdate: ((String?) -> Void)?

    static let permissionIssue = "Разрешите уведомления Matori в настройках iOS."
    static let lockScreenIssue = "Включите показ уведомлений Matori на экране блокировки в настройках iOS."
    static let schedulingIssue = "Уведомления таймера могут прийти не для всех фаз. Проверьте настройки iOS и повторно включите уведомления таймера."

    func requestAuthorization() async -> Bool {
        let settings = await center.notificationSettings()
        if settings.authorizationStatus == .notDetermined || settings.authorizationStatus == .provisional {
            return (try? await center.requestAuthorization(options: [.alert, .sound])) == true
        }
        return settings.authorizationStatus == .authorized || settings.authorizationStatus == .ephemeral
    }

    func replace(
        route: RoundTimerNotificationRoute?,
        enabled: Bool = false,
        transitions: [RoundTimerTransition] = [],
        logicalNow: Date = Date(),
        sound: Bool = false,
        clearDelivered: Bool = false
    ) {
        let revision = UUID()
        self.revision = revision
        center.removePendingNotificationRequests(withIdentifiers: Array(scheduledIDs))
        scheduledIDs.removeAll()
        let previous = requests
        let now = ContinuousClock.now
        requests = Task { [weak self] in
            await previous?.value
            guard let self else { return }
            if clearDelivered {
                let delivered = await center.deliveredNotifications()
                    .map(\.request.identifier)
                    .filter(RoundTimerNotificationRoute.owns)
                center.removeDeliveredNotifications(withIdentifiers: delivered)
            }
            guard self.revision == revision else { return }
            let pending = await center.pendingNotificationRequests()
                .map(\.identifier)
                .filter(RoundTimerNotificationRoute.owns)
            guard self.revision == revision else { return }
            center.removePendingNotificationRequests(withIdentifiers: pending)
            guard enabled else {
                onIssueUpdate?(nil)
                return
            }
            let settings = await center.notificationSettings()
            guard self.revision == revision else { return }
            switch settings.authorizationStatus {
            case .authorized, .ephemeral, .provisional: break
            default:
                onIssueUpdate?(Self.permissionIssue)
                return
            }
            let issue = settings.lockScreenSetting == .disabled ? Self.lockScreenIssue : nil
            guard let route, !transitions.isEmpty else {
                onIssueUpdate?(issue)
                return
            }
            var failed = false
            for (index, transition) in transitions.enumerated() {
                guard self.revision == revision else { return }
                let elapsed = now.duration(to: .now).components
                let delay = transition.date.timeIntervalSince(logicalNow)
                    - Double(elapsed.seconds) - Double(elapsed.attoseconds) / 1e18
                guard delay.isFinite, delay > 0 else { continue }
                let identifier = route.identifier(revision: revision, index: index)
                let trigger = UNTimeIntervalNotificationTrigger(timeInterval: delay, repeats: false)
                let content = content(for: transition, sound: sound)
                let request = UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)
                do {
                    try await center.add(request)
                    guard self.revision == revision else {
                        center.removePendingNotificationRequests(withIdentifiers: [identifier])
                        center.removeDeliveredNotifications(withIdentifiers: [identifier])
                        return
                    }
                    scheduledIDs.insert(identifier)
                } catch {
                    guard self.revision == revision else { return }
                    failed = true
                }
            }
            onIssueUpdate?(issue ?? (failed ? Self.schedulingIssue : nil))
        }
    }

    private func content(for transition: RoundTimerTransition, sound: Bool) -> UNNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = "Таймер раундов"
        let cue: RoundTimerCue
        switch transition.phase {
        case .preparation:
            content.body = "Подготовка"
            cue = .round
        case .work(let round):
            content.body = "Раунд \(round)"
            cue = .round
        case .rest:
            content.body = "Отдых"
            cue = .rest
        case .finished:
            content.body = "Таймер завершён"
            cue = .finish
        }
        if sound {
            content.sound = UNNotificationSound(named: UNNotificationSoundName(rawValue: cue.soundFileName))
        }
        return content
    }
}
