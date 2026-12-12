import Foundation

public enum RoundTimerStatus: String, Codable, Equatable, Sendable {
    case idle
    case running
    case paused
    case finished
}

public enum RoundTimerFinishReason: String, Codable, Equatable, Sendable {
    case completed
    case manual
    case skipped
}

public struct RoundTimerSnapshot: Equatable, Sendable {
    public let status: RoundTimerStatus
    public let finishReason: RoundTimerFinishReason?
    public let phase: RoundPhase
    public let nextPhase: RoundPhase?
    public let remainingSeconds: Int
    public let totalRemainingSeconds: Int
    public let elapsedSeconds: TimeInterval
    public let completedRounds: Int
    public let skippedRounds: Int
}

public struct RoundTimerTransition: Identifiable, Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case phaseChanged
        case completed
    }

    public let id: String
    public let date: Date
    public let phase: RoundPhase
    public let kind: Kind
}

public struct RoundTimerSession: Codable, Equatable, Sendable {
    public let id: UUID
    public let plan: RoundPlan
    public private(set) var status: RoundTimerStatus = .idle
    public private(set) var finishReason: RoundTimerFinishReason?

    private var timelineSeconds: TimeInterval = 0
    private var elapsedSeconds: TimeInterval = 0
    private var anchor: Date?
    private var skippedWorkRounds: Set<Int> = []

    public init(plan: RoundPlan, id: UUID = UUID()) {
        self.plan = plan
        self.id = id
    }

    /// The date must be in the same time domain as later calls. A clock moved backwards
    /// leaves progress at its last observed position until that clock catches up.
    @discardableResult
    public mutating func start(at now: Date) -> Bool {
        guard status == .idle, now.timeIntervalSinceReferenceDate.isFinite else { return false }
        status = .running
        anchor = now
        return true
    }

    /// Checkpoints observed progress for persistence and protects it against a backwards clock jump.
    @discardableResult
    public mutating func refresh(at now: Date) -> Bool {
        guard let anchor, now.timeIntervalSinceReferenceDate.isFinite, now > anchor else { return false }
        let position = position(at: now)
        timelineSeconds = position.timeline
        elapsedSeconds = position.elapsed
        self.anchor = now
        if timelineSeconds == TimeInterval(plan.totalSeconds) {
            end(reason: .completed)
        }
        return true
    }

    /// Transfers a running checkpoint between clock domains while preserving observed progress.
    /// Use a copy to persist a wall-clock anchor while the live timer uses a continuous clock.
    public mutating func rebase(from logicalNow: Date, to persistedNow: Date) {
        guard status == .running, logicalNow.timeIntervalSinceReferenceDate.isFinite,
              persistedNow.timeIntervalSinceReferenceDate.isFinite else { return }
        refresh(at: logicalNow)
        if status == .running {
            anchor = persistedNow
        }
    }

    @discardableResult
    public mutating func pause(at now: Date) -> Bool {
        guard status == .running, now.timeIntervalSinceReferenceDate.isFinite else { return false }
        refresh(at: now)
        guard status == .running else { return false }
        anchor = nil
        status = .paused
        return true
    }

    @discardableResult
    public mutating func resume(at now: Date) -> Bool {
        guard status == .paused, now.timeIntervalSinceReferenceDate.isFinite else { return false }
        status = .running
        anchor = now
        return true
    }

    /// Pass the displayed phase to ignore an advance action delivered after that phase has ended.
    @discardableResult
    public mutating func advance(at now: Date, expecting expectedPhase: RoundPhase? = nil) -> Bool {
        guard status == .running || status == .paused, now.timeIntervalSinceReferenceDate.isFinite else {
            return false
        }
        refresh(at: now)
        let segments = plan.segments
        guard let segment = segments.first(where: { $0.end > timelineSeconds }),
              expectedPhase == nil || segment.phase == expectedPhase else {
            return false
        }
        if case .work(let round) = segment.phase {
            skippedWorkRounds.insert(round)
        }
        timelineSeconds = segment.end
        if timelineSeconds == TimeInterval(plan.totalSeconds) {
            end(reason: .skipped)
        }
        return true
    }

    @discardableResult
    public mutating func finish(at now: Date) -> Bool {
        guard status == .running || status == .paused, now.timeIntervalSinceReferenceDate.isFinite else {
            return false
        }
        refresh(at: now)
        guard status != .finished else { return false }
        end(reason: .manual)
        return true
    }

    public func snapshot(at now: Date) -> RoundTimerSnapshot {
        let position = position(at: now)
        let segments = plan.segments
        let index = segments.firstIndex { $0.end > position.timeline }
        let isFinished = status == .finished || index == nil
        let phase = index.map { segments[$0].phase } ?? .finished
        let phaseEnd = index.map { segments[$0].end } ?? position.timeline
        let nextPhase: RoundPhase? = index.map {
            segments.indices.contains($0 + 1) ? segments[$0 + 1].phase : .finished
        }
        let endedWorkRounds = segments.filter { segment in
            if case .work = segment.phase { return segment.end <= position.timeline }
            return false
        }.count

        return RoundTimerSnapshot(
            status: isFinished ? .finished : status,
            finishReason: isFinished ? (finishReason ?? .completed) : nil,
            phase: isFinished ? .finished : phase,
            nextPhase: isFinished ? nil : nextPhase,
            remainingSeconds: isFinished ? 0 : Int(ceil(phaseEnd - position.timeline)),
            totalRemainingSeconds: isFinished ? 0 : Int(ceil(TimeInterval(plan.totalSeconds) - position.timeline)),
            elapsedSeconds: position.elapsed,
            completedRounds: endedWorkRounds - skippedWorkRounds.count,
            skippedRounds: skippedWorkRounds.count
        )
    }

    /// Future boundaries in chronological order. Each identifier belongs to one boundary in this
    /// session and survives refresh and restore. Rescheduling may move that boundary's date.
    public func schedule(at now: Date) -> [RoundTimerTransition] {
        guard let anchor, now.timeIntervalSinceReferenceDate.isFinite else { return [] }
        let position = position(at: now)
        let segments = plan.segments
        return segments.enumerated().compactMap { index, segment in
            guard segment.end > position.timeline else { return nil }
            let nextIndex = index + 1
            let nextPhase = segments.indices.contains(nextIndex) ? segments[nextIndex].phase : .finished
            return RoundTimerTransition(
                id: "\(id.uuidString)-\(index)",
                date: anchor.addingTimeInterval(segment.end - timelineSeconds),
                phase: nextPhase,
                kind: nextPhase == .finished ? .completed : .phaseChanged
            )
        }
    }

    public func nextTransition(at now: Date) -> RoundTimerTransition? {
        schedule(at: now).first
    }

    private func position(at now: Date) -> (timeline: TimeInterval, elapsed: TimeInterval) {
        guard let anchor, now.timeIntervalSinceReferenceDate.isFinite, now > anchor else {
            return (timelineSeconds, elapsedSeconds)
        }
        let advancement = min(now.timeIntervalSince(anchor), TimeInterval(plan.totalSeconds) - timelineSeconds)
        return (timelineSeconds + advancement, elapsedSeconds + advancement)
    }

    private mutating func end(reason: RoundTimerFinishReason) {
        status = .finished
        finishReason = reason
        anchor = nil
    }

    private enum CodingKeys: String, CodingKey {
        case version, id, plan, status, finishReason, timelineSeconds, elapsedSeconds, anchor, skippedWorkRounds
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let version = try container.decode(Int.self, forKey: .version)
        guard version == 1 else {
            throw DecodingError.dataCorruptedError(forKey: .version, in: container, debugDescription: "Unsupported round timer session version")
        }
        id = try container.decode(UUID.self, forKey: .id)
        plan = try container.decode(RoundPlan.self, forKey: .plan)
        status = try container.decode(RoundTimerStatus.self, forKey: .status)
        finishReason = try container.decodeIfPresent(RoundTimerFinishReason.self, forKey: .finishReason)
        timelineSeconds = try container.decode(TimeInterval.self, forKey: .timelineSeconds)
        elapsedSeconds = try container.decode(TimeInterval.self, forKey: .elapsedSeconds)
        anchor = try container.decodeIfPresent(Date.self, forKey: .anchor)
        let skipped = try container.decode([Int].self, forKey: .skippedWorkRounds)
        skippedWorkRounds = Set(skipped)

        guard isValid, skipped.count == skippedWorkRounds.count else {
            throw DecodingError.dataCorruptedError(forKey: .status, in: container, debugDescription: "Inconsistent round timer state")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(1, forKey: .version)
        try container.encode(id, forKey: .id)
        try container.encode(plan, forKey: .plan)
        try container.encode(status, forKey: .status)
        try container.encodeIfPresent(finishReason, forKey: .finishReason)
        try container.encode(timelineSeconds, forKey: .timelineSeconds)
        try container.encode(elapsedSeconds, forKey: .elapsedSeconds)
        try container.encodeIfPresent(anchor, forKey: .anchor)
        try container.encode(skippedWorkRounds.sorted(), forKey: .skippedWorkRounds)
    }

    private var isValid: Bool {
        let total = TimeInterval(plan.totalSeconds)
        guard timelineSeconds.isFinite, elapsedSeconds.isFinite,
              (0...total).contains(timelineSeconds), (0...timelineSeconds).contains(elapsedSeconds) else {
            return false
        }

        let endedWorkRounds = plan.segments.compactMap { segment -> Int? in
            guard segment.end <= timelineSeconds, case .work(let round) = segment.phase else { return nil }
            return round
        }
        guard skippedWorkRounds.isSubset(of: endedWorkRounds) else { return false }

        switch status {
        case .idle:
            return anchor == nil && finishReason == nil && timelineSeconds == 0
        case .running:
            return anchor?.timeIntervalSinceReferenceDate.isFinite == true && finishReason == nil && timelineSeconds < total
        case .paused:
            return anchor == nil && finishReason == nil && timelineSeconds < total
        case .finished:
            guard anchor == nil, let finishReason else { return false }
            switch finishReason {
            case .completed:
                return timelineSeconds == total && !skippedWorkRounds.contains(plan.rounds)
            case .manual:
                return timelineSeconds < total
            case .skipped:
                return timelineSeconds == total && skippedWorkRounds.contains(plan.rounds)
            }
        }
    }
}
