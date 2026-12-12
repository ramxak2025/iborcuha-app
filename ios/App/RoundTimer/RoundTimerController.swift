import BorcuhaCore
import Foundation
import Observation
import UIKit

@MainActor @Observable
final class RoundTimerController {
    private(set) var plan = RoundTimerPreset.defaultPlan
    private(set) var selectedPresetID: UUID?
    private(set) var preferences = RoundTimerPreferences()
    private(set) var session: RoundTimerSession?
    private(set) var openRequestID: UUID?
    private(set) var lockScreenAlertsIssue: String?
    var isGuestPresetStorage: Bool { owner == RoundTimerStorage.guestKey }
    var canSavePresets: Bool { authenticated }
    private var customPresets: [RoundTimerPreset] = []

    var presets: [RoundTimerPreset] { RoundTimerPreset.builtIns + customPresets }
    var snapshot: RoundTimerSnapshot? { session?.snapshot(at: logicalNow) }
    var displayTickAnchor: Date {
        let now = logicalNow
        guard let transition = session?.nextTransition(at: now) else { return Date() }
        let remaining = transition.date.timeIntervalSince(now)
        return Date().addingTimeInterval(remaining - ceil(remaining))
    }
    var isActive: Bool {
        guard let status = snapshot?.status else { return false }
        return status == .running || status == .paused
    }

    private let storage: RoundTimerStorage
    private let feedback = RoundTimerFeedback()
    private let notifications = RoundTimerNotifications()
    private let wallAnchor = Date()
    private let clockAnchor = ContinuousClock.now
    private var owner = RoundTimerStorage.guestKey
    private var authenticated = false
    @ObservationIgnored private var quarantinedRun: RoundTimerStorage.LocalRun?
    @ObservationIgnored private var pendingNotificationRoute: RoundTimerNotificationRoute?
    @ObservationIgnored private var handledNotificationIDs: Set<String> = []
    @ObservationIgnored private var accountGeneration = UUID()
    @ObservationIgnored private var alertPreferenceRevision = UUID()
    @ObservationIgnored private var foregroundTask: Task<Void, Never>?
    @ObservationIgnored private var cueRevision = UUID()
    @ObservationIgnored private var warnedTransitionID: String?
    @ObservationIgnored private var announceWorkOnResume = false
    @ObservationIgnored private var sceneActive = false
    @ObservationIgnored private var timerVisible = false
    @ObservationIgnored private var previousIdleTimerDisabled: Bool?

    private var logicalNow: Date {
        let elapsed = clockAnchor.duration(to: .now).components
        return wallAnchor.addingTimeInterval(Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18)
    }

    init(storage: RoundTimerStorage = .init()) {
        self.storage = storage
        quarantinedRun = storage.localRun()
        notifications.onIssueUpdate = { [weak self] issue in
            self?.lockScreenAlertsIssue = issue
        }
    }

    private func restore(_ stored: RoundTimerStorage.LocalRun) {
        owner = stored.owner
        var restored = stored.session
        restored.rebase(from: Date(), to: logicalNow)
        session = restored
        preferences = stored.preferences
    }

    func authenticate(origin: URL, id: String) {
        let newOwner = RoundTimerStorage.accountKey(origin: origin, accountID: id)
        if authenticated, newOwner == owner { return }
        if let quarantinedRun, session == nil,
           quarantinedRun.owner == newOwner || quarantinedRun.owner == RoundTimerStorage.guestKey {
            restore(quarantinedRun)
        }
        quarantinedRun = nil
        let runPreferences = owner == newOwner && isActive ? preferences : nil
        let adoptGuestRun = isGuestPresetStorage && isActive
        let keepRun = session != nil && (owner == newOwner || adoptGuestRun)
        if !keepRun {
            clearRun()
        } else if adoptGuestRun {
            clearNotificationRouting()
            accountGeneration = UUID()
        }
        owner = newOwner
        authenticated = true
        (plan, customPresets, selectedPresetID, preferences) = storage.configuration(for: newOwner)
        if let runPreferences, runPreferences != preferences {
            preferences = runPreferences
            saveConfiguration()
        } else if keepRun {
            checkpoint()
        }
        synchronizeNotifications(clearDelivered: adoptGuestRun)
        synchronizeForeground()
        openPendingNotificationRoute()
    }

    func signOut() {
        clearRun()
        owner = RoundTimerStorage.guestKey
        authenticated = false
        (plan, customPresets, selectedPresetID, preferences) = storage.configuration(for: owner)
        synchronizeNotifications(clearDelivered: false)
        synchronizeForeground()
    }

    func deleteAuthenticatedConfiguration() {
        guard authenticated else { return }
        storage.deleteConfiguration(for: owner)
    }

    func requestOpen() {
        guard authenticated else { return }
        openRequestID = UUID()
    }

    func consumeOpenRequest(_ requestedID: UUID) {
        if openRequestID == requestedID { openRequestID = nil }
    }

    func resolveNotificationRoute(_ route: RoundTimerNotificationRoute) {
        guard let identifier = route.notificationID, route.account != RoundTimerStorage.guestKey else { return }
        if authenticated {
            guard route.account == owner, route.sessionID == session?.id,
                  isActive, handledNotificationIDs.insert(identifier).inserted else { return }
            checkpoint()
            requestOpen()
        } else {
            guard route.account == quarantinedRun?.owner, route.sessionID == quarantinedRun?.session.id,
                  handledNotificationIDs.insert(identifier).inserted else { return }
            pendingNotificationRoute = route
        }
    }

    private func openPendingNotificationRoute() {
        let pending = pendingNotificationRoute
        pendingNotificationRoute = nil
        guard let pending, pending.account == owner, pending.sessionID == session?.id, isActive else { return }
        requestOpen()
    }

    private func clearNotificationRouting() {
        pendingNotificationRoute = nil
        handledNotificationIDs.removeAll()
    }

    private func clearRun() {
        quarantinedRun = nil
        clearNotificationRouting()
        accountGeneration = UUID()
        openRequestID = nil
        warnedTransitionID = nil
        announceWorkOnResume = false
        lockScreenAlertsIssue = nil
        session = nil
        storage.saveLocalRun(nil)
        feedback.stop()
        notifications.replace(route: nil, clearDelivered: true)
    }

    func setSceneActive(_ active: Bool) {
        guard sceneActive != active else { return }
        sceneActive = active
        if !active { feedback.stop() }
        checkpoint()
        if authenticated && ((active && preferences.lockScreenAlertsEnabled) || session?.status == .finished) {
            synchronizeNotifications(clearDelivered: false)
        }
        synchronizeForeground()
    }

    func setTimerVisible(_ visible: Bool) {
        timerVisible = authenticated && visible
        updateIdleTimer()
    }

    func wallClockDidChange() {
        checkpoint()
    }

    func setPlan(_ plan: RoundPlan) {
        guard authenticated, !isActive else { return }
        self.plan = plan
        selectedPresetID = nil
        saveConfiguration()
    }

    func applyPreset(_ preset: RoundTimerPreset) {
        guard authenticated, !isActive, presets.contains(preset) else { return }
        plan = preset.plan
        selectedPresetID = preset.id
        saveConfiguration()
    }

    @discardableResult
    func savePreset(name: String) -> Bool {
        guard canSavePresets, customPresets.count < RoundTimerPreset.maximumCustomPresets else { return false }
        let name = RoundTimerPreset.cleanedName(name)
        guard !name.isEmpty else { return false }
        let preset = RoundTimerPreset(id: UUID(), name: name, plan: plan, isBuiltIn: false)
        customPresets.append(preset)
        selectedPresetID = preset.id
        saveConfiguration()
        return true
    }

    func deletePreset(_ id: UUID) {
        guard authenticated else { return }
        customPresets.removeAll { $0.id == id }
        if selectedPresetID == id { selectedPresetID = nil }
        saveConfiguration()
    }

    func setSoundEnabled(_ enabled: Bool) {
        guard authenticated, preferences.soundEnabled != enabled else { return }
        preferences.soundEnabled = enabled
        if !enabled { feedback.stop() }
        saveConfiguration()
        synchronizeNotifications(clearDelivered: false)
    }

    func setHapticsEnabled(_ enabled: Bool) {
        guard authenticated else { return }
        preferences.hapticsEnabled = enabled
        saveConfiguration()
    }

    func setWarningsEnabled(_ enabled: Bool) {
        guard authenticated else { return }
        preferences.warningsEnabled = enabled
        saveConfiguration()
        synchronizeForeground()
    }

    func setKeepAwakeEnabled(_ enabled: Bool) {
        guard authenticated else { return }
        preferences.keepAwakeEnabled = enabled
        saveConfiguration()
        updateIdleTimer()
    }

    @discardableResult
    func setLockScreenAlertsEnabled(_ enabled: Bool) async -> Bool {
        guard authenticated else { return false }
        let generation = accountGeneration
        let request = UUID()
        alertPreferenceRevision = request
        let authorized = enabled ? await notifications.requestAuthorization() : false
        guard generation == accountGeneration, request == alertPreferenceRevision else { return false }
        preferences.lockScreenAlertsEnabled = enabled
        if enabled && !authorized {
            lockScreenAlertsIssue = RoundTimerNotifications.permissionIssue
        } else if !enabled {
            lockScreenAlertsIssue = nil
        }
        saveConfiguration()
        synchronizeNotifications(clearDelivered: !authorized)
        return !enabled || authorized
    }

    func start() {
        guard authenticated, !isActive else { return }
        begin(plan)
    }

    func repeatRun() {
        guard let session, snapshot?.status == .finished else { return }
        begin(session.plan)
    }

    func pause() {
        let now = logicalNow
        guard var session else { return }
        session.refresh(at: now)
        guard session.pause(at: now) || session.status != self.session?.status else { return }
        feedback.stop()
        apply(session, at: now)
    }

    func resume() {
        let now = logicalNow
        guard var session, session.resume(at: now) else { return }
        apply(session, at: now)
        let phase = session.snapshot(at: now).phase
        if announceWorkOnResume, case .work = phase { playCue(for: phase) }
        announceWorkOnResume = false
    }

    func skip(expecting phase: RoundPhase? = nil) {
        let now = logicalNow
        guard var session else { return }
        let didAdvance = session.advance(at: now, expecting: phase)
        guard didAdvance || session.status != self.session?.status else { return }
        let next = session.snapshot(at: now)
        apply(session, at: now)
        if didAdvance {
            if next.status != .paused {
                playCue(for: next.phase)
            } else {
                announceWorkOnResume = true
            }
        }
    }

    func finish() {
        let now = logicalNow
        guard var session else { return }
        let didFinish = session.finish(at: now)
        guard didFinish || session.status != self.session?.status else { return }
        apply(session, at: now)
        if didFinish { playCue(for: .finished) }
    }

    func reset() {
        guard session != nil else { return }
        clearNotificationRouting()
        openRequestID = nil
        feedback.stop()
        warnedTransitionID = nil
        announceWorkOnResume = false
        apply(nil, at: logicalNow)
    }

    private func begin(_ plan: RoundPlan) {
        let now = logicalNow
        var next = RoundTimerSession(plan: plan)
        guard next.start(at: now) else { return }
        quarantinedRun = nil
        clearNotificationRouting()
        openRequestID = nil
        warnedTransitionID = nil
        announceWorkOnResume = false
        apply(next, at: now)
        if case .work = next.snapshot(at: now).phase { playCue(for: .work(round: 1)) }
    }

    private func apply(_ session: RoundTimerSession?, at now: Date) {
        self.session = session
        saveSession(at: now)
        synchronizeForeground()
        synchronizeNotifications(clearDelivered: true)
    }

    private func checkpoint() {
        let now = logicalNow
        if var session, session.refresh(at: now) { self.session = session }
        saveSession(at: now)
    }

    private func saveConfiguration() {
        if canSavePresets {
            storage.saveConfiguration(
                plan: plan,
                customPresets: customPresets,
                selectedPresetID: selectedPresetID,
                preferences: preferences,
                for: owner
            )
        }
        saveSession(at: logicalNow)
    }

    private func saveSession(at now: Date) {
        guard authenticated else { return }
        // iOS supplies a monotonic clock while this process survives. Cold restoration
        // estimates elapsed time from the last wall-clock checkpoint.
        var persisted = session
        persisted?.rebase(from: now, to: Date())
        storage.saveLocalRun(persisted.map { .init(owner: owner, session: $0, preferences: preferences) })
    }

    private func synchronizeNotifications(clearDelivered: Bool) {
        let now = logicalNow
        if preferences.lockScreenAlertsEnabled, let session {
            notifications.replace(
                route: .init(account: owner, sessionID: session.id),
                enabled: true,
                transitions: session.schedule(at: now),
                logicalNow: now,
                sound: preferences.soundEnabled,
                clearDelivered: clearDelivered
            )
        } else {
            notifications.replace(route: nil, enabled: preferences.lockScreenAlertsEnabled, clearDelivered: clearDelivered)
        }
    }

    private func synchronizeForeground() {
        let revision = UUID()
        cueRevision = revision
        foregroundTask?.cancel()
        foregroundTask = nil
        updateIdleTimer()
        let now = logicalNow
        guard sceneActive, let session, let transition = session.nextTransition(at: now) else { return }
        let sessionID = session.id
        foregroundTask = Task { [weak self] in
            guard let self else { return }
            if preferences.warningsEnabled, warnedTransitionID != transition.id,
               transition.date.timeIntervalSince(now) > 3 {
                do { try await sleep(until: transition.date.addingTimeInterval(-3)) } catch { return }
                guard matches(revision: revision, sessionID: sessionID) else { return }
                if transition.date.timeIntervalSince(logicalNow) > 2 {
                    warnedTransitionID = transition.id
                    emit(.warning)
                }
            }

            do { try await sleep(until: transition.date) } catch { return }
            guard matches(revision: revision, sessionID: sessionID) else { return }
            let delay = logicalNow.timeIntervalSince(transition.date)
            checkpoint()
            if delay < 1, snapshot?.phase == transition.phase {
                playCue(for: transition.phase)
            }
            synchronizeForeground()
        }
    }

    private func sleep(until date: Date) async throws {
        let delay = date.timeIntervalSince(logicalNow)
        if delay > 0 { try await Task.sleep(for: .seconds(delay), tolerance: .milliseconds(50)) }
    }

    private func matches(revision: UUID, sessionID: UUID) -> Bool {
        !Task.isCancelled && sceneActive && revision == cueRevision && sessionID == session?.id
    }

    private func playCue(for phase: RoundPhase) {
        switch phase {
        case .preparation: break
        case .work: emit(.round)
        case .rest: emit(.rest)
        case .finished: emit(.finish)
        }
    }

    private func emit(_ cue: RoundTimerCue) {
        guard sceneActive else { return }
        feedback.play(cue, sound: preferences.soundEnabled, haptics: preferences.hapticsEnabled)
    }

    private func updateIdleTimer() {
        if timerVisible && sceneActive && preferences.keepAwakeEnabled && snapshot?.status == .running {
            if previousIdleTimerDisabled == nil {
                previousIdleTimerDisabled = UIApplication.shared.isIdleTimerDisabled
                UIApplication.shared.isIdleTimerDisabled = true
            }
        } else if let previousIdleTimerDisabled {
            UIApplication.shared.isIdleTimerDisabled = previousIdleTimerDisabled
            self.previousIdleTimerDisabled = nil
        }
    }
}
