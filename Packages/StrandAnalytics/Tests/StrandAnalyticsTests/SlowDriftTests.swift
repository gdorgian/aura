import XCTest
@testable import StrandAnalytics

final class SlowDriftTests: XCTestCase {
    private let today = "2026-03-31"
    private func day(_ back: Int) -> String { CorrelationEngine.shiftDay(today, by: -back)! }

    /// 37 days with a small daily wobble; the last 7 shifted by `recent` (pulse, HRV, breathing).
    private func days(count: Int = 37, pulseUp: Double = 0, hrvDown: Double = 0, breathingUp: Double = 0) -> [SlowDrift.Day] {
        (0..<count).map { back in
            let w = Double([0, 1, -1, 2, -2, 1, 0][back % 7])
            let late = back < SlowDrift.recentDays
            return SlowDrift.Day(day: day(back),
                                 restingPulse: 52 + w + (late ? pulseUp : 0),
                                 hrv: 70 + 2 * w - (late ? hrvDown : 0),
                                 breathing: 14.5 + 0.1 * w + (late ? breathingUp : 0),
                                 sleepMin: 450 + 10 * w)
        }
    }

    func testFiresWhenTwoSignalsDriftTheWorseWay() {
        let moves = SlowDrift.detect(days: days(pulseUp: 5, hrvDown: 14), today: today)
        XCTAssertEqual(Set(moves?.map(\.signal) ?? []), [.restingPulse, .hrv])
        let hrv = moves?.first { $0.signal == .hrv }
        XCTAssertEqual(hrv?.fraction ?? 0, -0.2, accuracy: 0.01)
    }

    func testOneSignalAloneSaysNothing() {
        XCTAssertNil(SlowDrift.detect(days: days(pulseUp: 6), today: today))
    }

    func testABetterWeekSaysNothing() {
        XCTAssertNil(SlowDrift.detect(days: days(pulseUp: -6, hrvDown: -20), today: today))
    }

    func testMovesUnderTheFloorSayNothing() {
        // 2 bpm and 8 %: clear of the wobble, under the floors.
        XCTAssertNil(SlowDrift.detect(days: days(pulseUp: 2, hrvDown: 5.6), today: today))
    }

    func testTooLittleData() {
        XCTAssertNil(SlowDrift.detect(days: days(count: 20, pulseUp: 6, hrvDown: 20), today: today))
        XCTAssertNil(SlowDrift.detect(days: [], today: today))
        // Days after today do not count as recent.
        XCTAssertNil(SlowDrift.detect(days: days(pulseUp: 6, hrvDown: 20), today: day(10)))
    }

    // MARK: Once per episode

    func testShowsOnTheFirstMorningAndAllThatDay() {
        let first = SlowDrift.decide(fires: true, charge: 72, explained: false, today: today, episode: nil)
        XCTAssertTrue(first.show)
        XCTAssertEqual(first.episode, SlowDrift.Episode(start: today, lastFired: today, shownOn: today))
        // A reload the same day keeps it, even if the drift is no longer found.
        XCTAssertTrue(SlowDrift.decide(fires: true, charge: 72, explained: false, today: today, episode: first.episode).show)
        XCTAssertTrue(SlowDrift.decide(fires: false, charge: 72, explained: false, today: today, episode: first.episode).show)
    }

    func testLaterMorningsOfTheSameDriftStayQuiet() {
        let first = SlowDrift.decide(fires: true, charge: 72, explained: false, today: day(2), episode: nil).episode
        let next = SlowDrift.decide(fires: true, charge: 72, explained: false, today: day(1), episode: first)
        XCTAssertFalse(next.show)
        XCTAssertEqual(next.episode?.lastFired, day(1))
        XCTAssertEqual(next.episode?.start, day(2))
        // Two quiet days, then it fires again: still the same drift.
        XCTAssertFalse(SlowDrift.decide(fires: true, charge: 72, explained: false, today: CorrelationEngine.shiftDay(day(1), by: 3)!,
                                        episode: next.episode).show)
    }

    func testANewDriftAfterAGapShowsAgain() {
        let old = SlowDrift.Episode(start: day(20), lastFired: day(10), shownOn: day(20))
        let r = SlowDrift.decide(fires: true, charge: 60, explained: false, today: today, episode: old)
        XCTAssertTrue(r.show)
        XCTAssertEqual(r.episode?.start, today)
    }

    func testLowChargeOrAnExplanationSaysNothing() {
        XCTAssertFalse(SlowDrift.decide(fires: true, charge: 30, explained: false, today: today, episode: nil).show)
        XCTAssertFalse(SlowDrift.decide(fires: true, charge: nil, explained: false, today: today, episode: nil).show)
        let explained = SlowDrift.decide(fires: true, charge: 80, explained: true, today: today, episode: nil)
        XCTAssertFalse(explained.show)
        // The explained drift is kept, so the next morning does not bring it back as new.
        XCTAssertFalse(SlowDrift.decide(fires: true, charge: 80, explained: false, today: CorrelationEngine.shiftDay(today, by: 1)!,
                                        episode: explained.episode).show)
        XCTAssertFalse(SlowDrift.decide(fires: false, charge: 80, explained: false, today: today, episode: nil).show)
    }

    func testCompareIsTheTrendVerdictTest() {
        // The Trends reading and the drift share one test.
        let r = TrendVerdict.read(.init(key: "rhr", weekly: [50, 51, 50, 51, 55, 56, 55, 56], higherIsBetter: false, minimumChange: 1))
        let c = TrendVerdict.compare(early: [50, 51, 50, 51], late: [55, 56, 55, 56], minimumChange: 1, higherIsBetter: false)
        XCTAssertEqual(r.call, c.call)
        XCTAssertEqual(r.change, c.change)
    }
}
