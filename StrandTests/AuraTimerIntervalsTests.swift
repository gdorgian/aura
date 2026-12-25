import XCTest
@testable import NOOP_Staging

final class AuraTimerIntervalsTests: XCTestCase {
    typealias I = AuraTimer.Intervals

    func testTotalHasNoRestAfterTheLastRound() {
        XCTAssertEqual(I.tabata.total, 8 * 20 + 7 * 10)
        XCTAssertEqual(I(work: 60, rest: 0, rounds: 3).total, 180)
    }

    func testPhaseWalksWorkAndRest() {
        let t = I.tabata
        XCTAssertEqual(t.phase(elapsed: 0).round, 1)
        XCTAssertTrue(t.phase(elapsed: 0).working)
        XCTAssertEqual(t.phase(elapsed: 0).left, 20)
        let rest = t.phase(elapsed: 25)
        XCTAssertEqual(rest.round, 1); XCTAssertFalse(rest.working); XCTAssertEqual(rest.left, 5)
        let second = t.phase(elapsed: 30)
        XCTAssertEqual(second.round, 2); XCTAssertTrue(second.working); XCTAssertEqual(second.left, 20)
        let last = t.phase(elapsed: t.total - 1)
        XCTAssertEqual(last.round, 8); XCTAssertTrue(last.working); XCTAssertEqual(last.left, 1)
        XCTAssertEqual(t.phase(elapsed: t.total).left, 0)
    }

    func testChangesAreEachRestAndEachLaterRound() {
        XCTAssertEqual(I(work: 20, rest: 10, rounds: 3).changes, [20, 30, 50, 60])
        XCTAssertEqual(I(work: 60, rest: 0, rounds: 3).changes, [60, 120])
        XCTAssertEqual(I(work: 60, rest: 30, rounds: 1).changes, [])
    }

    func testCountdownTicksTheLastThreeSecondsOfEachRest() {
        XCTAssertEqual(I(work: 20, rest: 10, rounds: 3).countdown, [27, 28, 29, 57, 58, 59])
        XCTAssertEqual(I(work: 20, rest: 2, rounds: 2).countdown, [20, 21])
        XCTAssertEqual(I(work: 60, rest: 0, rounds: 3).countdown, [])
    }

    func testNextNamesTheFollowingPhase() {
        let s = running(I(work: 20, rest: 10, rounds: 2), elapsed: 0)
        XCTAssertEqual(s.next(elapsed: 0), .init(number: 1, count: 2, name: nil, working: false, left: 10))
        // Exactly on a change the new phase has begun, so the one after it is next.
        XCTAssertEqual(s.next(elapsed: 20), .init(number: 2, count: 2, name: nil, working: true, left: 20))
        XCTAssertNil(s.next(elapsed: 30))
    }

    private func running(_ plan: I, elapsed: Int, paused: Bool = false) -> AuraTimer.State {
        let now = Date(timeIntervalSince1970: 1_000)
        let left = plan.total - elapsed
        return .init(label: "Rounds", total: plan.total, endsAt: now.addingTimeInterval(TimeInterval(left)),
                     pausedRemaining: paused ? left : nil, intervals: plan)
    }

    /// A plan of named steps: walked, skipped and given more time without moving the steps already done.
    func testStepsWalkSkipAndExtend() throws {
        let now = Date(timeIntervalSince1970: 1_000)
        let steps: [AuraTimer.Step] = [.init(name: "Swim", seconds: 100), .init(name: "Change", seconds: 20, working: false),
                                       .init(name: "Ride", seconds: 200)]
        let s = AuraTimer.State(label: "", total: 320, endsAt: now.addingTimeInterval(320), steps: steps)
        XCTAssertEqual(s.changes, [100, 120])
        XCTAssertEqual(s.countdown, [97, 98, 99, 117, 118, 119])
        XCTAssertEqual(s.stage(elapsed: 99), .init(number: 1, count: 3, name: "Swim", working: true, left: 1))
        XCTAssertEqual(s.stage(elapsed: 100), .init(number: 2, count: 3, name: "Change", working: false, left: 20))
        XCTAssertEqual(s.next(elapsed: 100)?.name, "Ride")
        XCTAssertNil(s.next(elapsed: 120))

        let skipped = try XCTUnwrap(s.skipped(at: now.addingTimeInterval(40)))
        XCTAssertEqual(skipped.remaining(at: now.addingTimeInterval(40)), 220)
        XCTAssertNil(skipped.skippedRounds)

        let longer = try XCTUnwrap(s.extended(by: 60, at: now.addingTimeInterval(110)))
        XCTAssertEqual(longer.changes, [100, 180])
        XCTAssertEqual(longer.stage(elapsed: 110)?.left, 70)
        XCTAssertEqual(longer.remaining(at: now.addingTimeInterval(110)), 270)
        XCTAssertNil(running(.tabata, elapsed: 5).extended(by: 60, at: now), "rounds keep their schedule")

        XCTAssertEqual(AuraTimer.scaled(steps, to: 640).map(\.seconds), [200, 40, 400])
    }

    func testSkipMovesTheTimersOwnEnd() throws {
        let now = Date(timeIntervalSince1970: 1_000)
        let plan = I(work: 20, rest: 10, rounds: 2)
        let rest = try XCTUnwrap(running(plan, elapsed: 5).skipped(at: now))
        XCTAssertEqual(rest.remaining(at: now), 30)
        XCTAssertEqual(rest.skippedRounds, 1)
        let work = try XCTUnwrap(rest.skipped(at: now))
        XCTAssertEqual(work.remaining(at: now), 20)
        XCTAssertEqual(work.skippedRounds, 1, "a skipped rest takes no round away")
        XCTAssertNil(work.skipped(at: now), "the last round has nothing after it")
    }

    func testSkipStaysPaused() throws {
        let s = try XCTUnwrap(running(I(work: 20, rest: 10, rounds: 2), elapsed: 5, paused: true)
            .skipped(at: Date(timeIntervalSince1970: 5_000)))
        XCTAssertEqual(s.pausedRemaining, 30)
    }

    func testAPlainOrFinishedTimerDoesNotSkip() {
        let now = Date(timeIntervalSince1970: 1_000)
        XCTAssertNil(AuraTimer.State(label: "Timer", total: 60, endsAt: now + 60).skipped(at: now))
        var done = running(.tabata, elapsed: 5)
        done.doneAt = now
        XCTAssertNil(done.skipped(at: now))
    }

    func testOwnRoundsStepFinerUnderAMinute() {
        XCTAssertEqual(NoopTimerCard.step(40, by: 1, floor: 5), 45)
        XCTAssertEqual(NoopTimerCard.step(60, by: 1, floor: 5), 75)
        XCTAssertEqual(NoopTimerCard.step(60, by: -1, floor: 5), 55)
        XCTAssertEqual(NoopTimerCard.step(300, by: 1, floor: 5), 330)
        XCTAssertEqual(NoopTimerCard.step(5, by: -1, floor: 5), 5)
        XCTAssertEqual(NoopTimerCard.step(5, by: -1, floor: 0), 0)
        XCTAssertEqual(NoopTimerCard.step(600, by: 1, floor: 0), 600)
    }

    func testOldSavedStateStillDecodes() throws {
        let old = #"{"label":"Timer","total":300,"endsAt":0}"#.data(using: .utf8)!
        let s = try JSONDecoder().decode(AuraTimer.State.self, from: old)
        XCTAssertNil(s.intervals)
    }
}
