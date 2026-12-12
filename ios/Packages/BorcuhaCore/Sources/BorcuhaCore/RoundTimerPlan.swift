import Foundation

public struct RoundPlan: Codable, Equatable, Sendable {
    public enum ValidationError: Error, Equatable, Sendable {
        case rounds
        case workSeconds
        case restSeconds
        case preparationSeconds
    }

    public static let roundsRange = 1...20
    public static let workSecondsRange = 5...3_600
    public static let restSecondsRange = 0...3_600
    public static let preparationSecondsRange = 0...3_600

    public let rounds: Int
    public let workSeconds: Int
    public let restSeconds: Int
    public let preparationSeconds: Int

    public var totalSeconds: Int {
        preparationSeconds + rounds * workSeconds + (rounds - 1) * restSeconds
    }

    public init(rounds: Int, workSeconds: Int, restSeconds: Int, preparationSeconds: Int = 0) throws {
        guard Self.roundsRange.contains(rounds) else { throw ValidationError.rounds }
        guard Self.workSecondsRange.contains(workSeconds) else { throw ValidationError.workSeconds }
        guard Self.restSecondsRange.contains(restSeconds) else { throw ValidationError.restSeconds }
        guard Self.preparationSecondsRange.contains(preparationSeconds) else { throw ValidationError.preparationSeconds }

        self.rounds = rounds
        self.workSeconds = workSeconds
        self.restSeconds = restSeconds
        self.preparationSeconds = preparationSeconds
    }

    private enum CodingKeys: String, CodingKey {
        case rounds, workSeconds, restSeconds, preparationSeconds
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            rounds: container.decode(Int.self, forKey: .rounds),
            workSeconds: container.decode(Int.self, forKey: .workSeconds),
            restSeconds: container.decode(Int.self, forKey: .restSeconds),
            preparationSeconds: container.decode(Int.self, forKey: .preparationSeconds)
        )
    }

    struct Segment {
        let phase: RoundPhase
        let end: TimeInterval
    }

    var segments: [Segment] {
        var segments: [Segment] = []
        var end = 0
        if preparationSeconds > 0 {
            end += preparationSeconds
            segments.append(Segment(phase: .preparation, end: TimeInterval(end)))
        }

        for round in 1...rounds {
            end += workSeconds
            segments.append(Segment(phase: .work(round: round), end: TimeInterval(end)))
            if round < rounds && restSeconds > 0 {
                end += restSeconds
                segments.append(Segment(phase: .rest(afterRound: round), end: TimeInterval(end)))
            }
        }
        return segments
    }
}

public enum RoundPhase: Equatable, Sendable {
    case preparation
    case work(round: Int)
    case rest(afterRound: Int)
    case finished
}
