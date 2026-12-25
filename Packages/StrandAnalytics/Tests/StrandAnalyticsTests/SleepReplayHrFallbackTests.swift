import XCTest
import WhoopProtocol
@testable import StrandAnalytics

/// A heart-rate-only night is judged inside its own interval (audit 2026-12-19).
final class SleepReplayHrFallbackTests: XCTestCase {
    private let day = SleepReplay.day
    private var t: Int { SleepReplay.t }
    private let hr = SleepReplay.pulse(-720, -60, 80) + SleepReplay.pulse(-60, 420, 55) + SleepReplay.pulse(420, 600, 80)

    private func total(_ grav: [GravitySample]) -> Double? {
        let fallback = SleepStager.hrFallbackSessions(day: day, hr: hr, rr: [], resp: [], grav: grav, dayStart: t)
        return AnalyticsEngine.analyzeDay(day: day, hr: hr, gravity: grav, profile: UserProfile(),
                                          mixNightTimes: true, providedSleep: fallback).daily.totalSleepMin
    }

    func testAfternoonMotionDoesNotHideTheNight() {
        let afternoon = [0, 60].map { GravitySample(ts: t - 11 * 3600 + $0, x: 0, y: 0, z: 1) }
        XCTAssertGreaterThan(total([]) ?? 0, 400)
        XCTAssertEqual(total(afternoon), total([]))
    }

    func testMotionInsideTheNightLeavesItToDetection() {
        let night = stride(from: t - 3600, to: t + 7 * 3600, by: 30).map { GravitySample(ts: $0, x: 0, y: 0, z: 1) }
        XCTAssertTrue(SleepStager.hrFallbackSessions(day: day, hr: hr, rr: [], resp: [], grav: night, dayStart: t).isEmpty)
    }
}

/// The heart-rate fallback stays off on a morning pass over a night with motion throughout: the hours from now
/// to noon are not read as a motion gap (review 20 Dec 2026).
final class SleepReplayHrFallbackMorningTests: XCTestCase {
    func testAMorningPassOverANightWithMotionDoesNotRunTheFallback() {
        let t = SleepReplay.t
        let now = t + 9 * 3600
        let grav = stride(from: t - 12 * 3600, to: now - 600, by: 30).map { GravitySample(ts: $0, x: 0, y: 0, z: 1) }
        let hr = SleepReplay.pulse(-720, 540, 60)
        XCTAssertFalse(SleepStager.nightHasMotionGap(grav: grav, hr: hr, dayStart: t))
        // A real gap still opens it.
        let gap = grav.filter { $0.ts < t || $0.ts > t + 3 * 3600 }
        XCTAssertTrue(SleepStager.nightHasMotionGap(grav: gap, hr: hr, dayStart: t))
    }
}
