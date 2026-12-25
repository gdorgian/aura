import XCTest
@testable import NOOP_Staging

/// Aura's one banner shows what matters most right now instead of stacking a second banner.
final class AuraBannerFocusTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func water(behindIn seconds: TimeInterval, drank: Int = 1_330, goal: Int = 3_700) -> WaterActivityAttributes.ContentState {
        .init(drankMl: drank, goalMl: goal, glassMl: 250, behindAt: now.addingTimeInterval(seconds), behindMl: 0)
    }

    private var streak: StreakActivityAttributes.ContentState {
        .init(phase: .atRisk, days: 12, deadline: now.addingTimeInterval(3_600), title: "Keep your 12-day streak", detail: "")
    }

    private func pick(water: WaterActivityAttributes.ContentState? = nil, waterUntil: Date? = nil,
                      streak: StreakActivityAttributes.ContentState? = nil, streakUntil: Date? = nil) -> NOOPActivityAttributes.Focus? {
        AuraBannerFocus.pick(water: water, waterUntil: waterUntil, streak: streak, streakUntil: streakUntil, now: now)
    }

    func testNothingLeavesThePulse() {
        XCTAssertNil(pick())
    }

    func testWaterShowsOnlyOnceAGlassBehind() {
        XCTAssertNil(pick(water: water(behindIn: 600)), "on pace: the pulse stays")
        XCTAssertEqual(pick(water: water(behindIn: -60))?.water?.drankMl, 1_330)
    }

    func testGoalMetShowsUntilItsTime() {
        let met = water(behindIn: 600, drank: 3_800)
        XCTAssertNotNil(pick(water: met, waterUntil: now.addingTimeInterval(60)))
        XCTAssertNil(pick(water: met, waterUntil: now.addingTimeInterval(-60)))
        XCTAssertNil(pick(water: met), "no time given: not shown")
    }

    func testOrderIsWaterThenStreak() {
        let behind = water(behindIn: -60)
        XCTAssertNotNil(pick(water: behind, streak: streak)?.water)
        XCTAssertNotNil(pick(water: water(behindIn: 600), streak: streak)?.streak)
    }

    func testAFastShowsOnlyWhenNothingElseNeedsTheBanner() {
        let fast = FastActivityAttributes.ContentState(startedAt: now.addingTimeInterval(-3_600), goalAt: now.addingTimeInterval(54_000),
                                                       goalHours: 16, title: "Fasting · 16 h goal", detail: "")
        let alone = AuraBannerFocus.pick(water: nil, waterUntil: nil,
                                         streak: nil, streakUntil: nil, fast: fast, now: now)
        XCTAssertEqual(alone?.fast?.goalHours, 16)
        let withStreak = AuraBannerFocus.pick(water: nil, waterUntil: nil,
                                              streak: streak, streakUntil: nil, fast: fast, now: now)
        XCTAssertNotNil(withStreak?.streak)
    }

    func testTimerComesFirstAndLeavesAfterItsMoment() {
        let t = NOOPActivityAttributes.Countdown(label: "Nap", endsAt: now.addingTimeInterval(600))
        let both = AuraBannerFocus.pick(timer: t, water: water(behindIn: -60), waterUntil: nil,
                                        streak: streak, streakUntil: nil, now: now)
        XCTAssertEqual(both?.timer?.label, "Nap")
        var done = t
        done.done = true
        let after = AuraBannerFocus.pick(timer: done, timerUntil: now.addingTimeInterval(-1),
                                         water: water(behindIn: -60), waterUntil: nil, streak: nil, streakUntil: nil, now: now)
        XCTAssertNotNil(after?.water, "Time's up has had its moment: the next focus shows")
    }

    /// An urge has the banner for its half hour, whatever else is running.
    func testAnUrgeComesFirstAndLeavesWithItsTime() {
        let timer = NOOPActivityAttributes.Countdown(label: "Nap", endsAt: now.addingTimeInterval(600))
        let urge = SoberUrgeActivityAttributes.ContentState(urge: "1", startedAt: now, until: now.addingTimeInterval(1_800))
        func at(_ seconds: TimeInterval) -> NOOPActivityAttributes.Focus? {
            AuraBannerFocus.pick(timer: timer, water: nil, waterUntil: nil, streak: nil, streakUntil: nil, urge: urge, now: now.addingTimeInterval(seconds))
        }
        XCTAssertNotNil(at(0)?.urge)
        XCTAssertNil(at(0)?.timer)
        XCTAssertNotNil(at(1_800)?.timer)
    }

    func testTimerTimeLeft() {
        let running = AuraTimer.State(label: "Timer", total: 300, endsAt: now.addingTimeInterval(120.4))
        XCTAssertEqual(running.remaining(at: now), 121, "rounded up, so the last second reads 1, not 0")
        XCTAssertEqual(running.remaining(at: now.addingTimeInterval(500)), 0)
        var paused = running
        paused.pausedRemaining = 45
        XCTAssertEqual(paused.remaining(at: now.addingTimeInterval(999)), 45, "paused: time stands still")
        var done = running
        done.doneAt = now
        XCTAssertEqual(done.remaining(at: now), 0)
    }

    func testClosedStatesLeave() {
        var past = streak
        past.deadline = now.addingTimeInterval(-1)
        XCTAssertNil(pick(streak: past), "midnight has passed")
    }
}
