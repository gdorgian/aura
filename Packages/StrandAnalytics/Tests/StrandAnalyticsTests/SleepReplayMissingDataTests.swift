import XCTest
import WhoopProtocol
@testable import StrandAnalytics

/// Missing data stays missing, gaps split, units match the strap (audit 2026-12-19).
final class SleepReplayMissingDataTests: XCTestCase {
    private var t: Int { SleepReplay.t }

    func testWithoutAStepStreamStepsAreUnknown() {
        let grav = (t..<t + 600).map { GravitySample(ts: $0, x: 0, y: 0, z: 1) }
        let none = NightEvents.minutes(from: t, to: t + 600, hr: [], gravity: grav, band: [], steps: [], skinTemp: [], rr: [])
        XCTAssertTrue(none.allSatisfy { $0.steps.isNaN })
        let steps = [StepSample(ts: t + 5, counter: 10), StepSample(ts: t + 65, counter: 10)]
        let some = NightEvents.minutes(from: t, to: t + 600, hr: [], gravity: grav, band: [], steps: steps, skinTemp: [], rr: [])
        XCTAssertTrue(some.allSatisfy { $0.steps == 0 }, "with a step stream a quiet minute is zero steps")
    }

    func testSkinIsReadInDegreesForEachStrap() {
        let five = NightEvents.minutes(from: t, to: t + 60, hr: [], gravity: [], band: [], steps: [],
                                       skinTemp: [SkinTempSample(ts: t, raw: 3300)], rr: [], family: .whoop5)
        let four = NightEvents.minutes(from: t, to: t + 60, hr: [], gravity: [], band: [], steps: [],
                                       skinTemp: [SkinTempSample(ts: t, raw: 330)], rr: [], family: .whoop4)
        XCTAssertEqual(five.first?.skinTempC, 33)
        XCTAssertEqual(four.first?.skinTempC, 33)
    }

    func testSkinCoolingDuringAnUnlockReadsTheSameOnEveryStrap() {
        let n = SleepReplay.night()
        let unlock = (start: n.mid, end: n.mid + 1800)
        func temp(_ scale: Int) -> [SkinTempSample] {
            stride(from: n.start, to: n.end, by: 60).map {
                SkinTempSample(ts: $0, raw: (unlock.start..<unlock.end).contains($0) ? 31 * scale : 33 * scale)
            }
        }
        let five = NightTimesMix.phoneWake(SleepReplay.block(0, 480), phone: [unlock], hr: n.hr, gravity: n.grav,
                                           skinTemp: temp(100), family: .whoop5)
        let four = NightTimesMix.phoneWake(SleepReplay.block(0, 480), phone: [unlock], hr: n.hr, gravity: n.grav,
                                           skinTemp: temp(10), family: .whoop4)
        XCTAssertEqual(SleepReplay.wake(five.stages), SleepReplay.wake(four.stages))
    }

    func testMotionAndBeatsAreReadOnlyInsideRuns() throws {
        let early = (0..<11).map { RRInterval(ts: t - 40 + $0, rrMs: 900) }
        let late = (0..<10).map { RRInterval(ts: t + 55 + $0, rrMs: 1000) }
        let still = (0..<30).map { GravitySample(ts: t + $0, x: 0, y: 0, z: 1) }
        let sparse = [still[0], GravitySample(ts: t + 29, x: 1, y: 0, z: 0)]
        func epoch(_ g: [GravitySample]) throws -> SleepStagerV2.Epoch {
            try XCTUnwrap(SleepStagerV2.features(start: t, end: t + 30, grav: g,
                                                 hr: [HRSample(ts: t, bpm: 60)], rr: early + late).first)
        }
        XCTAssertNil(try epoch([]).moveFrac, "no motion is not stillness")
        XCTAssertEqual(try epoch(still).moveFrac, 0)
        XCTAssertNil(try epoch(sparse).moveFrac, "no two consecutive seconds")
        XCTAssertEqual(try epoch(sparse).jerkMax, 0, "no jerk across a 29 s gap")
        XCTAssertNil(try epoch(still).rmssd, "19 differences inside runs, none across the 85 s gap")
    }
}
