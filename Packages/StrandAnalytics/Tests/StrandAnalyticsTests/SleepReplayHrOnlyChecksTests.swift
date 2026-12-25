import XCTest
import WhoopProtocol
@testable import StrandAnalytics

/// A heart-rate-only night needs a real pulse drop and the strap's agreement (audit 2026-12-19).
final class SleepReplayHrOnlyChecksTests: XCTestCase {
    private let day = SleepReplay.day
    private var t: Int { SleepReplay.t }

    private func analyze(_ hr: [HRSample], band: [(ts: Int, state: Int)] = [],
                         wristOff: [(start: Int, end: Int)] = []) -> AnalyticsEngine.DayResult {
        let fallback = SleepStager.hrOnlySessions(day: day, hr: hr, rr: [], resp: [], dayStart: t)
        return AnalyticsEngine.analyzeDay(day: day, hr: hr, profile: UserProfile(), wristOff: wristOff,
                                          bandSleepState: band, mixNightTimes: true, providedSleep: fallback)
    }

    func testANapTheStrapReadAwakeIsNotSleep() {
        let hr = SleepReplay.pulse(-720, -60, 80) + SleepReplay.pulse(-60, 420, 55) + SleepReplay.pulse(420, 900, 80)
            + SleepReplay.pulse(900, 975, 55) + SleepReplay.pulse(975, 1140, 80)
        XCTAssertFalse(analyze(hr).sleepSessions.filter { $0.start >= t + 900 * 60 }.isEmpty, "fixture: a nap without strap state")
        for state in [0, 3] {
            let band = stride(from: t + 900 * 60, to: t + 975 * 60, by: 5).map { (ts: $0, state: state) }
            let r = analyze(hr, band: band)
            XCTAssertTrue(r.sleepSessions.filter { $0.start >= t + 900 * 60 }.isEmpty, "strap state \(state)")
            XCTAssertGreaterThan(r.daily.totalSleepMin ?? 0, 400, "the night stays")
        }
    }

    func testANightMostlyOffTheWristIsNotSleep() {
        let hr = SleepReplay.pulse(-720, -60, 80) + SleepReplay.pulse(-60, 420, 55) + SleepReplay.pulse(420, 600, 80)
        XCTAssertNil(analyze(hr, wristOff: [(start: t - 3600, end: t + 6 * 3600)]).daily.totalSleepMin)
    }

    func testAFlatDaytimePulseIsNotSleep() {
        XCTAssertNil(analyze(SleepReplay.pulse(600, 1020, 80)).daily.totalSleepMin)
    }

    func testAPulseWithoutADropIsNotSleep() {
        let hr = SleepReplay.pulse(-720, -60, 80) + SleepReplay.pulse(-60, 420, 77) + SleepReplay.pulse(420, 600, 80)
        XCTAssertNil(analyze(hr).daily.totalSleepMin)
    }

    func testADaytimeSleeperIsStillFound() {
        let hr = SleepReplay.pulse(-720, 480, 80) + SleepReplay.pulse(480, 960, 55) + SleepReplay.pulse(960, 1140, 80)
        XCTAssertGreaterThan(analyze(hr).daily.totalSleepMin ?? 0, 400)
    }
}
