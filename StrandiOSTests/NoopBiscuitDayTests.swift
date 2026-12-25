#if os(iOS)
import XCTest
import Biscuit
@testable import NOOP_Staging

/// The order Biscuit's moods are read from the day in: first match wins.
final class NoopBiscuitDayTests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c
    }()

    /// Thursday 2026-11-05 at `hour`; Saturday with `weekend`.
    private func at(_ hour: Int, weekend: Bool = false) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: weekend ? 7 : 5, hour: hour))!
    }

    private func mood(_ day: NoopBiscuitDay, _ hour: Int, weekend: Bool = false, live: Bool = false) -> BiscuitMood {
        day.mood(at: at(hour, weekend: weekend), canSleep: true, sessionLive: live, calendar: calendar)
    }

    func testOrdinaryDay() {
        XCTAssertEqual(mood(NoopBiscuitDay(recovery: 50), 14), .neutral)
        XCTAssertEqual(mood(NoopBiscuitDay(recovery: 50), 21), .calm)
        XCTAssertEqual(mood(NoopBiscuitDay(recovery: 50), 1), .asleep)
    }

    func testRecovery() {
        XCTAssertEqual(mood(NoopBiscuitDay(recovery: 80), 14), .happy)
        XCTAssertEqual(mood(NoopBiscuitDay(recovery: 80), 14, weekend: true), .playful)
        XCTAssertEqual(mood(NoopBiscuitDay(recovery: 20), 14), .sleepy)
    }

    /// A day woken at 7 with a resting heart rate of 55, and the last 30 minutes at `bpm` before `hour`.
    private func hrDay(recovery: Double?, bpm: Double?, before hour: Int) -> NoopBiscuitDay {
        var d = NoopBiscuitDay(recovery: recovery)
        d.wokeAt = at(7); d.restingHR = 55
        if let bpm {
            let end = Int(at(hour).timeIntervalSince1970)
            d.dayHR = stride(from: end - 1500, through: end - 300, by: 300).map { ($0, bpm) }
        }
        return d
    }

    func testPoorNightOnlyWhileWakingUp() {
        XCTAssertEqual(mood(hrDay(recovery: 20, bpm: 70, before: 8), 8), .sleepy, "an hour after waking")
        XCTAssertEqual(mood(hrDay(recovery: 20, bpm: 70, before: 14), 14), .neutral)
        XCTAssertEqual(mood(hrDay(recovery: 20, bpm: nil, before: 14), 14), .neutral, "no heart rate: ordinary day")
        var d = hrDay(recovery: 50, bpm: 70, before: 14); d.hrvDip = true
        XCTAssertEqual(mood(d, 14), .neutral)
        d.wokeAt = at(13)
        XCTAssertEqual(mood(d, 14), .sleepy)
    }

    func testVitalsOffOnlyWhileWakingUp() {
        var d = hrDay(recovery: 50, bpm: 70, before: 8); d.vitalsOff = true
        XCTAssertEqual(mood(d, 8), .worried, "an hour after waking")
        d = hrDay(recovery: 50, bpm: 70, before: 14); d.vitalsOff = true
        XCTAssertEqual(mood(d, 14), .neutral)
        d.stressHigh = true
        XCTAssertEqual(mood(d, 14), .worried, "stress is now, not last night")
    }

    func testFollowsHeartRate() {
        XCTAssertEqual(mood(hrDay(recovery: 20, bpm: 85, before: 14), 14), .playful, "moving")
        XCTAssertEqual(mood(hrDay(recovery: 20, bpm: 58, before: 14), 14), .calm, "sitting still")
        XCTAssertEqual(mood(hrDay(recovery: 80, bpm: 70, before: 14), 14), .happy)
        XCTAssertEqual(mood(hrDay(recovery: 80, bpm: 85, before: 1), 1), .asleep, "night comes first")
        // Readings older than 30 minutes say nothing about now.
        XCTAssertEqual(mood(hrDay(recovery: 20, bpm: 85, before: 12), 14), .neutral)
    }

    func testNewSignals() {
        var d = NoopBiscuitDay(recovery: 50)
        d.strainOnTarget = true
        XCTAssertEqual(mood(d, 14), .confident)
        d.strainOnTarget = false; d.strainPastTarget = true
        XCTAssertEqual(mood(d, 14), .overwhelmed)
        d = NoopBiscuitDay(recovery: 50); d.stressHigh = true
        XCTAssertEqual(mood(d, 14), .worried)
        d = NoopBiscuitDay(recovery: 50); d.vitalsOff = true
        XCTAssertEqual(mood(d, 14), .worried)
        d = NoopBiscuitDay(); d.noHeartRate = true
        XCTAssertEqual(mood(d, 9), .neutral, "too early to say the strap is off")
        XCTAssertEqual(mood(d, 14), .skeptical)
        d = NoopBiscuitDay(recovery: 50); d.sleepScore = 0.95
        XCTAssertEqual(mood(d, 8), .delighted)
        XCTAssertEqual(mood(d, 15), .neutral, "a good night is a morning mood")
        d = NoopBiscuitDay(recovery: 80); d.streakBroke = true
        XCTAssertEqual(mood(d, 8), .sad)
        XCTAssertEqual(mood(d, 15), .happy)
    }

    func testPriorities() {
        var d = NoopBiscuitDay(recovery: 20)
        d.milestoneToday = true; d.trainedToday = true
        XCTAssertEqual(mood(d, 14, live: true), .radiant)
        d.milestoneToday = false
        XCTAssertEqual(mood(d, 14, live: true), .focused, "a live session comes before the day")
        XCTAssertEqual(mood(d, 14), .proud)
        d = NoopBiscuitDay(recovery: 20); d.streakAtRisk = true
        XCTAssertEqual(mood(d, 19), .worried)
        d = NoopBiscuitDay(recovery: 20); d.stressHigh = true
        XCTAssertEqual(mood(d, 14), .worried, "stress is said before low recovery")
        d = NoopBiscuitDay(recovery: 80); d.strainPastTarget = true; d.sleepScore = 0.95
        XCTAssertEqual(mood(d, 8), .overwhelmed)
    }

    /// A tier landing makes Biscuit proud; Tier IV, Tier V or a rare medal radiant. A live session still comes first.
    func testMedalsOfTheDay() {
        var d = NoopBiscuitDay(recovery: 20); d.tierUpToday = true
        XCTAssertEqual(mood(d, 14), .proud)
        d.grandMedalToday = true
        XCTAssertEqual(mood(d, 14), .radiant)
        XCTAssertEqual(mood(d, 14, live: true), .focused)
    }
}
#endif
