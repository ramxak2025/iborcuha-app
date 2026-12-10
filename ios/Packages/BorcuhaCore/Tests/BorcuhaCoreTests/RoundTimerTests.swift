import Foundation
import Testing
import BorcuhaCore

@Suite
struct RoundTimerTests {
    private let epoch = Date(timeIntervalSinceReferenceDate: 1_000)

    private func time(_ seconds: TimeInterval) -> Date {
        epoch.addingTimeInterval(seconds)
    }

    @Test
    func zeroPreparationAndRestStartImmediatelyAndEndAtExactBoundary() throws {
        let plan = try RoundPlan(rounds: 2, workSeconds: 5, restSeconds: 0)
        var timer = RoundTimerSession(plan: plan)

        #expect(plan.totalSeconds == 10)
        #expect(timer.schedule(at: time(0)).isEmpty)
        let started = timer.start(at: time(0))
        #expect(started)
        let duplicateStart = timer.start(at: time(0))
        #expect(!duplicateStart)
        #expect(timer.snapshot(at: time(0)).phase == .work(round: 1))
        #expect(timer.snapshot(at: time(4.99)).remainingSeconds == 1)
        #expect(timer.snapshot(at: time(5)).phase == .work(round: 2))
        #expect(timer.snapshot(at: time(5)).completedRounds == 1)
        #expect(timer.snapshot(at: time(9.99)).nextPhase == .finished)
        #expect(timer.snapshot(at: time(10)).finishReason == .completed)
        #expect(timer.snapshot(at: time(10)).completedRounds == 2)
        #expect(timer.nextTransition(at: time(10)) == nil)
        let refreshed = timer.refresh(at: time(1_000_000))
        #expect(refreshed)
        let refreshedAfterFinish = timer.refresh(at: time(2_000_000))
        #expect(!refreshedAfterFinish)
        #expect(timer.snapshot(at: time(2_000_000)).elapsedSeconds == 10)
    }

    @Test
    func scheduleIncludesEachFutureBoundaryOnceAndSurvivesCheckpoint() throws {
        let plan = try RoundPlan(rounds: 2, workSeconds: 5, restSeconds: 7, preparationSeconds: 3)
        var timer = RoundTimerSession(plan: plan)
        timer.start(at: time(0))

        let transitions = timer.schedule(at: time(0))
        #expect(transitions.map(\.date) == [time(3), time(8), time(15), time(20)])
        #expect(transitions.map(\.phase) == [.work(round: 1), .rest(afterRound: 1), .work(round: 2), .finished])
        #expect(transitions.map(\.kind) == [.phaseChanged, .phaseChanged, .phaseChanged, .completed])
        #expect(Set(transitions.map(\.id)).count == 4)
        #expect(timer.snapshot(at: time(0)).nextPhase == .work(round: 1))
        #expect(timer.nextTransition(at: time(2.99)) == transitions[0])
        let refreshed = timer.refresh(at: time(3))
        #expect(refreshed)
        let duplicateRefresh = timer.refresh(at: time(3))
        #expect(!duplicateRefresh)
        #expect(timer.schedule(at: time(3)) == Array(transitions.dropFirst()))
        #expect(timer.nextTransition(at: time(8)) == transitions[2])

        let restored = try JSONDecoder().decode(RoundTimerSession.self, from: JSONEncoder().encode(timer))
        #expect(restored == timer)
        #expect(restored.schedule(at: time(8)) == Array(transitions.dropFirst(2)))
        #expect(restored.snapshot(at: time(100)).finishReason == .completed)
        #expect(restored.snapshot(at: time(100)).elapsedSeconds == 20)
        #expect(restored.schedule(at: time(100)).isEmpty)
    }

    @Test
    func pauseAcrossLongJumpKeepsElapsedAndReanchorsSchedule() throws {
        let plan = try RoundPlan(rounds: 1, workSeconds: 10, restSeconds: 60)
        var timer = RoundTimerSession(plan: plan)
        timer.start(at: time(0))
        let paused = timer.pause(at: time(2.5))
        #expect(paused)
        let duplicatePause = timer.pause(at: time(3))
        #expect(!duplicatePause)
        #expect(timer.snapshot(at: time(100)) == timer.snapshot(at: time(2.5)))
        #expect(timer.snapshot(at: time(100)).remainingSeconds == 8)
        #expect(timer.snapshot(at: time(100)).elapsedSeconds == 2.5)
        #expect(timer.schedule(at: time(100)).isEmpty)

        timer = try JSONDecoder().decode(RoundTimerSession.self, from: JSONEncoder().encode(timer))
        let resumed = timer.resume(at: time(100))
        #expect(resumed)
        let duplicateResume = timer.resume(at: time(101))
        #expect(!duplicateResume)
        #expect(timer.nextTransition(at: time(100))?.date == time(107.5))
        #expect(timer.snapshot(at: time(107.49)).remainingSeconds == 1)
        #expect(timer.snapshot(at: time(107.5)).status == .finished)
    }

    @Test
    func refreshingProtectsObservedProgressAgainstBackwardClockChanges() throws {
        let plan = try RoundPlan(rounds: 1, workSeconds: 10, restSeconds: 0)
        var timer = RoundTimerSession(plan: plan)
        timer.start(at: time(0))
        let refreshed = timer.refresh(at: time(4))
        #expect(refreshed)
        let backwardsRefresh = timer.refresh(at: time(-100))
        #expect(!backwardsRefresh)
        #expect(timer.snapshot(at: time(-100)).elapsedSeconds == 4)
        #expect(timer.snapshot(at: time(-100)).remainingSeconds == 6)
        #expect(timer.nextTransition(at: time(-100))?.date == time(10))
        #expect(timer.snapshot(at: time(5)).elapsedSeconds == 5)
    }

    @Test
    func rebasePreservesLiveProgressWhenPersistedClockDiffers() throws {
        let plan = try RoundPlan(rounds: 1, workSeconds: 10, restSeconds: 0)
        var live = RoundTimerSession(plan: plan)
        live.start(at: time(0))

        var persisted = live
        persisted.rebase(from: time(2.5), to: time(-100))
        let restored = try JSONDecoder().decode(RoundTimerSession.self, from: JSONEncoder().encode(persisted))
        #expect(live.nextTransition(at: time(3))?.date == time(10))
        #expect(restored.snapshot(at: time(-99)).elapsedSeconds == 3.5)
        #expect(restored.nextTransition(at: time(-99))?.date == time(-92.5))

        live.rebase(from: time(11), to: time(0))
        #expect(live.status == .finished)
        #expect(live.finishReason == .completed)
    }

    @Test
    func advanceAccountsForSkippedRoundsAndIgnoresStalePhaseActions() throws {
        let plan = try RoundPlan(rounds: 3, workSeconds: 10, restSeconds: 5, preparationSeconds: 3)
        var timer = RoundTimerSession(plan: plan)
        timer.start(at: time(0))
        let skippedPreparation = timer.advance(at: time(1), expecting: .preparation)
        #expect(skippedPreparation)
        let repeatedPreparationSkip = timer.advance(at: time(1), expecting: .preparation)
        #expect(!repeatedPreparationSkip)
        #expect(timer.snapshot(at: time(1)).phase == .work(round: 1))
        let skippedFirstRound = timer.advance(at: time(2), expecting: .work(round: 1))
        #expect(skippedFirstRound)
        #expect(timer.snapshot(at: time(2)).elapsedSeconds == 2)
        #expect(timer.snapshot(at: time(2)).skippedRounds == 1)
        #expect(timer.snapshot(at: time(2)).completedRounds == 0)
        let skippedFirstRest = timer.advance(at: time(2), expecting: .rest(afterRound: 1))
        #expect(skippedFirstRest)
        #expect(timer.nextTransition(at: time(2))?.date == time(12))
        #expect(timer.snapshot(at: time(12)).completedRounds == 1)
        let paused = timer.pause(at: time(12))
        #expect(paused)
        let skippedSecondRest = timer.advance(at: time(100), expecting: .rest(afterRound: 2))
        #expect(skippedSecondRest)
        #expect(timer.snapshot(at: time(100)).status == .paused)
        let skippedFinalRound = timer.advance(at: time(100), expecting: .work(round: 3))
        #expect(skippedFinalRound)
        #expect(timer.snapshot(at: time(100)).finishReason == .skipped)
        #expect(timer.snapshot(at: time(100)).completedRounds == 1)
        #expect(timer.snapshot(at: time(100)).skippedRounds == 2)
        let advancedAfterFinish = timer.advance(at: time(100))
        #expect(!advancedAfterFinish)
        let resumedAfterFinish = timer.resume(at: time(100))
        #expect(!resumedAfterFinish)
        let finishedAgain = timer.finish(at: time(100))
        #expect(!finishedAgain)
        #expect(timer.schedule(at: time(100)).isEmpty)
    }

    @Test
    func manualFinishKeepsElapsedAndCompletedCounts() throws {
        let plan = try RoundPlan(rounds: 2, workSeconds: 10, restSeconds: 5)
        var timer = RoundTimerSession(plan: plan)
        timer.start(at: time(0))
        let finished = timer.finish(at: time(17))
        #expect(finished)
        let snapshot = timer.snapshot(at: time(100))
        #expect(snapshot.finishReason == .manual)
        #expect(snapshot.elapsedSeconds == 17)
        #expect(snapshot.completedRounds == 1)
        #expect(snapshot.totalRemainingSeconds == 0)
        #expect(timer.nextTransition(at: time(100)) == nil)
    }

    @Test
    func invalidPlanAndCorruptedStateFailDecoding() throws {
        #expect(throws: RoundPlan.ValidationError.workSeconds) {
            try RoundPlan(rounds: 1, workSeconds: 4, restSeconds: 0)
        }
        let invalidJSON = Data(#"{"rounds":21,"workSeconds":5,"restSeconds":0,"preparationSeconds":0}"#.utf8)
        #expect(throws: RoundPlan.ValidationError.rounds) {
            try JSONDecoder().decode(RoundPlan.self, from: invalidJSON)
        }

        let plan = try RoundPlan(rounds: 2, workSeconds: 10, restSeconds: 5)
        var timer = RoundTimerSession(plan: plan)
        timer.start(at: time(0))
        let encoded = try JSONEncoder().encode(timer)
        let object = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        let corruptValues: [[String: Any]] = [
            ["version": 100],
            ["anchor": NSNull()],
            ["status": "paused"],
            ["elapsedSeconds": 1],
            ["timelineSeconds": 25],
            ["skippedWorkRounds": [2]],
            ["finishReason": "manual"],
        ]
        for changes in corruptValues {
            let modified = object.merging(changes) { _, value in value }
            let data = try JSONSerialization.data(withJSONObject: modified)
            #expect(throws: DecodingError.self) {
                try JSONDecoder().decode(RoundTimerSession.self, from: data)
            }
        }
    }

    @Test
    func maximumPlanHasBoundedScheduleAndNoTrailingRest() throws {
        let plan = try RoundPlan(rounds: 20, workSeconds: 3_600, restSeconds: 3_600, preparationSeconds: 3_600)
        var timer = RoundTimerSession(plan: plan)
        timer.start(at: time(0))

        let schedule = timer.schedule(at: time(0))
        #expect(schedule.count == 40)
        #expect(schedule.last?.date == time(144_000))
        #expect(schedule.dropLast().last?.phase == .work(round: 20))
        #expect(timer.snapshot(at: time(144_000)).completedRounds == 20)
    }
}
