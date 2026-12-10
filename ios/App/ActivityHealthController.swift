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

    func connect() async {
        guard !needsOptOut else { return }
        await load(requestAuthorization: !optedIn)
    }

    func refresh() async {
        guard optedIn, !needsOptOut else { return }
        await load(requestAuthorization: false)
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

    func suspend() {
        operation?.task.cancel()
        operation = nil
        days = []
        status = needsOptOut ? .failure : (store == nil ? .unavailable : (optedIn ? .loading : .disconnected))
    }

    func deactivateOwner() {
        ownerActive = false
        suspend()
    }

    private func load(requestAuthorization: Bool) async {
        guard ownerActive, let store else { return }
        if let operation {
            await operation.task.value
            return
        }

        days = []
        status = .loading
        let id = UUID()
        let task = Task { [weak self] in
            guard let self else { return }
            await fetch(id: id, store: store, requestAuthorization: requestAuthorization)
        }
        operation = (id, task)
        await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
    }

    private func fetch(id: UUID, store: HKHealthStore, requestAuthorization: Bool) async {
        defer { if operation?.id == id { operation = nil } }
        let stepsType = HKQuantityType(.stepCount)
        let distanceType = HKQuantityType(.distanceWalkingRunning)

        do {
            try Task.checkCancellation()
            if requestAuthorization {
                try await store.requestAuthorization(toShare: [], read: [stepsType, distanceType])
                guard operation?.id == id, !Task.isCancelled else { return }
                guard ActivityHealthOptIn.insert(ownerID) else {
                    status = .failure
                    return
                }
                optedIn = true
            }
        } catch {
            guard operation?.id == id, !Task.isCancelled else { return }
            switch (error as? HKError)?.code {
            case .errorUserCanceled:
                status = .disconnected
            case .errorHealthDataUnavailable, .errorHealthDataRestricted:
                status = .unavailable
            default:
                status = .failure
            }
            return
        }

        while operation?.id == id, !Task.isCancelled, optedIn {
            let calendar = Calendar.current
            guard let week = ActivityWeek(now: .now, calendar: calendar) else {
                status = .failure
                return
            }
            async let steps = Self.read(stepsType, unit: .count(), week: week, calendar: calendar, store: store)
            async let distance = Self.read(distanceType, unit: .meter(), week: week, calendar: calendar, store: store)
            let (stepResult, distanceResult) = await (steps, distance)
            guard operation?.id == id, !Task.isCancelled else { return }
            // A request can cross midnight or finish after a time-zone change.
            guard ActivityWeek(now: .now, calendar: .current) == week else { continue }
            days = week.days(steps: stepResult.totals, distanceMeters: distanceResult.totals)
            if stepResult.state == .unavailable && distanceResult.state == .unavailable {
                status = .unavailable
            } else if stepResult.state == .failure || distanceResult.state == .failure {
                status = .failure
            } else {
                status = .connected
            }
            return
        }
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
