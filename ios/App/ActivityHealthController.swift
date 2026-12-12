import BorcuhaCore
import Foundation
import HealthKit
import Observation
import Security

enum ActivityHealthStatus: Equatable {
    case disconnected, unavailable, loading, connected, failure
}

@MainActor @Observable
final class ActivityHealthController {
    private(set) var status: ActivityHealthStatus
    private(set) var days: [ActivityDay] = []
    var canDisconnect: Bool { ownerActive && (optedIn || needsOptOut) }

    let ownerID: String
    private let store: HKHealthStore?
    private var optedIn: Bool
    private var needsOptOut = false
    private var ownerActive = true
    @ObservationIgnored private var viewers: Set<UUID> = []
    @ObservationIgnored private var sceneActive = false
    @ObservationIgnored private var pendingSuspension: (viewerID: UUID, task: Task<Void, Never>)?
    @ObservationIgnored private var operation: (id: UUID, task: Task<Void, Never>)?

    init(ownerID: String) {
        self.ownerID = ownerID
        #if BORCUHA_HEALTHKIT_UNAVAILABLE
        store = nil
        #else
        store = !ownerID.isEmpty && HKHealthStore.isHealthDataAvailable() ? HKHealthStore() : nil
        #endif
        let consent = !ownerID.isEmpty && ActivityHealthOptIn.contains(ownerID)
        optedIn = consent
        status = store == nil ? .unavailable : (consent ? .loading : .disconnected)
    }

    func enter(_ viewerID: UUID, active: Bool) {
        guard ownerActive else { return }
        let isFirst = viewers.isEmpty
        let isHandoff = pendingSuspension != nil
        pendingSuspension?.task.cancel()
        pendingSuspension = nil
        viewers.insert(viewerID)
        if active {
            let becameActive = !sceneActive
            sceneActive = true
            if becameActive || (isFirst && (!isHandoff || calendarDaysChanged)) {
                refreshVisible()
            }
        } else if isFirst {
            sceneActive = false
            suspend()
        }
    }

    func leave(_ viewerID: UUID) {
        guard viewers.remove(viewerID) != nil, viewers.isEmpty else { return }
        // SwiftUI can deliver disappearance before appearance during a navigation handoff.
        let task = Task { [weak self] in
            await Task.yield()
            guard !Task.isCancelled, let self, self.viewers.isEmpty else { return }
            self.pendingSuspension = nil
            self.suspend()
        }
        pendingSuspension = (viewerID, task)
    }

    func sceneDidBecomeActive(_ viewerID: UUID) {
        guard viewers.contains(viewerID), !sceneActive else { return }
        sceneActive = true
        refreshVisible()
    }

    func sceneDidEnterBackground(_ viewerID: UUID) {
        guard sceneActive, viewers.contains(viewerID) || pendingSuspension?.viewerID == viewerID else { return }
        sceneActive = false
        pendingSuspension?.task.cancel()
        pendingSuspension = nil
        suspend()
    }

    func visibleCalendarDidChange(_ viewerID: UUID) {
        guard viewers.contains(viewerID) else { return }
        refreshVisible()
    }

    func connect() async {
        await startLoad(requestAuthorization: !optedIn)?.value
    }

    func refresh() async {
        guard optedIn else { return }
        await startLoad(requestAuthorization: false)?.value
    }

    func retry() async {
        if needsOptOut {
            disconnect()
        } else {
            await connect()
        }
    }

    func disconnect() {
        guard ownerActive else { return }
        optedIn = false
        needsOptOut = !ownerID.isEmpty && !ActivityHealthOptIn.remove(ownerID)
        suspend()
    }

    static func forget(ownerID: String) {
        _ = ActivityHealthOptIn.remove(ownerID)
    }

    private func suspend() {
        operation?.task.cancel()
        operation = nil
        days = []
        status = needsOptOut ? .failure : (store == nil ? .unavailable : (optedIn ? .loading : .disconnected))
    }

    func deactivateOwner() {
        ownerActive = false
        viewers.removeAll()
        pendingSuspension?.task.cancel()
        pendingSuspension = nil
        suspend()
    }

    private func refreshVisible() {
        guard optedIn else { return }
        _ = startLoad(requestAuthorization: false)
    }

    private var calendarDaysChanged: Bool {
        guard !days.isEmpty else { return false }
        let current = ActivityWeek(now: .now, calendar: .current)
        return days.map(\.date) != current?.intervals.map(\.start)
    }

    private func startLoad(requestAuthorization: Bool) -> Task<Void, Never>? {
        guard ownerActive, sceneActive, !viewers.isEmpty, !needsOptOut, let store else { return nil }
        if let operation { return operation.task }

        days = []
        status = .loading
        let id = UUID()
        let task = Task { [weak self] in
            defer {
                if self?.operation?.id == id { self?.operation = nil }
            }
            let stepsType = HKQuantityType(.stepCount)
            let distanceType = HKQuantityType(.distanceWalkingRunning)

            do {
                try Task.checkCancellation()
                if requestAuthorization {
                    try await store.requestAuthorization(toShare: [], read: [stepsType, distanceType])
                    guard let self, self.acceptsResult(id) else { return }
                    guard ActivityHealthOptIn.insert(self.ownerID) else {
                        self.status = .failure
                        return
                    }
                    self.optedIn = true
                }
            } catch {
                guard let self, self.acceptsResult(id) else { return }
                switch (error as? HKError)?.code {
                case .errorUserCanceled:
                    self.status = .disconnected
                case .errorHealthDataUnavailable, .errorHealthDataRestricted:
                    self.status = .unavailable
                default:
                    self.status = .failure
                }
                return
            }

            while self?.acceptsResult(id) == true, self?.optedIn == true {
                let calendar = Calendar.current
                guard let week = ActivityWeek(now: .now, calendar: calendar) else {
                    self?.status = .failure
                    return
                }
                async let steps = Self.read(stepsType, unit: .count(), week: week, calendar: calendar, store: store)
                async let distance = Self.read(distanceType, unit: .meter(), week: week, calendar: calendar, store: store)
                let (stepResult, distanceResult) = await (steps, distance)
                guard let self, self.acceptsResult(id) else { return }
                // A request can cross midnight or finish after a time-zone change.
                guard ActivityWeek(now: .now, calendar: .current) == week else { continue }
                self.days = week.days(steps: stepResult.totals, distanceMeters: distanceResult.totals)
                if stepResult.state == .unavailable && distanceResult.state == .unavailable {
                    self.status = .unavailable
                } else if stepResult.state == .failure || distanceResult.state == .failure {
                    self.status = .failure
                } else {
                    self.status = .connected
                }
                return
            }
        }
        operation = (id, task)
        return task
    }

    private func acceptsResult(_ id: UUID) -> Bool {
        operation?.id == id && !Task.isCancelled
    }

    private struct MetricRead: Sendable {
        enum State: Sendable { case loaded, unavailable, failure }
        var totals: [Date: Double] = [:]
        var state: State = .loaded
    }

    private nonisolated static func read(
        _ type: HKQuantityType, unit: HKUnit, week: ActivityWeek, calendar: Calendar, store: HKHealthStore
    ) async -> MetricRead {
        guard let first = week.intervals.first, let last = week.intervals.last else {
            return MetricRead(state: .failure)
        }
        var result = MetricRead()
        do {
            let intervalComponents = DateComponents(calendar: calendar, timeZone: calendar.timeZone, day: 1)
            let descriptor = descriptor(type, start: first.start, end: last.end, interval: intervalComponents)
            let collection = try await descriptor.result(for: store)
            for day in week.intervals {
                try Task.checkCancellation()
                if let statistics = collection.statistics(for: day.start),
                   statistics.startDate == day.start, statistics.endDate == day.end {
                    result.totals[day.start] = statistics.sumQuantity()?.doubleValue(for: unit)
                } else {
                    // A fixed-duration collection can shift away from local midnight at a DST boundary.
                    let exact = Self.descriptor(type, start: day.start, end: day.end,
                                                interval: DateComponents(second: Int(day.duration)))
                    do {
                        if let daily = try await exact.result(for: store).statistics(for: day.start) {
                            if daily.startDate == day.start, daily.endDate == day.end {
                                result.totals[day.start] = daily.sumQuantity()?.doubleValue(for: unit)
                            } else {
                                result.state = .failure
                            }
                        }
                    } catch let error as HKError where error.code == .errorNoData {
                        continue
                    }
                }
            }
        } catch let error as HKError where error.code == .errorNoData {
            // Missing samples and denied read access have the same appearance in HealthKit.
        } catch let error as HKError where error.code == .errorHealthDataUnavailable || error.code == .errorHealthDataRestricted {
            result.state = .unavailable
        } catch {
            result.state = .failure
        }
        return result
    }

    private nonisolated static func descriptor(
        _ type: HKQuantityType, start: Date, end: Date, interval: DateComponents
    ) -> HKStatisticsCollectionQueryDescriptor {
        // HealthKit merges overlapping cumulative samples using its source priorities.
        HKStatisticsCollectionQueryDescriptor(
            predicate: .quantitySample(type: type, predicate: HKQuery.predicateForSamples(withStart: start, end: end)),
            options: .cumulativeSum, anchorDate: start, intervalComponents: interval
        )
    }
}

private enum ActivityHealthOptIn {
    private static func query(_ ownerID: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "ru.iborcuha.activity-health-opt-in",
         kSecAttrAccount as String: ownerID,
         kSecAttrSynchronizable as String: false]
    }

    static func contains(_ ownerID: String) -> Bool {
        SecItemCopyMatching(query(ownerID) as CFDictionary, nil) == errSecSuccess
    }

    static func insert(_ ownerID: String) -> Bool {
        var attributes = query(ownerID)
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        attributes[kSecValueData as String] = Data([1])
        let status = SecItemAdd(attributes as CFDictionary, nil)
        return status == errSecSuccess || status == errSecDuplicateItem
    }

    static func remove(_ ownerID: String) -> Bool {
        let status = SecItemDelete(query(ownerID) as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }
}
