import Foundation
import XCTest
import WhoopProtocol
@testable import StrandAnalytics

/// A 5/MG lying unworn keeps sending a plausible pulse; room-temperature skin marks it off the wrist.
final class ColdSkinOffWristTests: XCTestCase {

    private func skin(_ from: Int, _ seconds: Int, celsius: Double, every: Int = 60) -> [SkinTempSample] {
        stride(from: from, to: from + seconds, by: every).map { SkinTempSample(ts: $0, raw: Int(celsius * 100)) }
    }

    func testAColdStretchOfTwentyMinutesIsOffTheWrist() {
        let t = 1_765_000_000
        let s = skin(t, 3600, celsius: 33) + skin(t + 3600, 30 * 60, celsius: 19) + skin(t + 5400, 3600, celsius: 33)
        let spans = AnalyticsEngine.coldSkinIntervals(s)
        XCTAssertEqual(spans.count, 1)
        XCTAssertEqual(spans.first?.start, t + 3600)
        XCTAssertEqual(spans.first?.end, t + 3600 + 29 * 60)
    }

    func testAShortColdStretchAWarmNightAndAStreamGapCountForNothing() {
        let t = 1_765_000_000
        // A shower: 10 cold minutes.
        XCTAssertTrue(AnalyticsEngine.coldSkinIntervals(skin(t, 10 * 60, celsius: 20)).isEmpty)
        // A cold night on the wrist stays above the floor.
        XCTAssertTrue(AnalyticsEngine.coldSkinIntervals(skin(t, 8 * 3600, celsius: 28.5)).isEmpty)
        // Two 15-minute cold pieces 10 minutes apart with nothing between: a gap is not evidence.
        let gapped = skin(t, 15 * 60, celsius: 18) + skin(t + 25 * 60, 15 * 60, celsius: 18)
        XCTAssertTrue(AnalyticsEngine.coldSkinIntervals(gapped).isEmpty)
        // A zero reading is no reading.
        XCTAssertTrue(AnalyticsEngine.coldSkinIntervals(skin(t, 3600, celsius: 0)).isEmpty)
    }

    /// The 25 °C floor against one wearer's real 5.0 stream (six weeks).
    /// Worn nights never went under 27.0 °C, and no 20-minute stretch inside a night went under 28 °C, so
    /// the rule cut no worn night. Awake and moving on cold evenings the same wrist did read 22.7-25 °C
    /// for up to 85 minutes; the rule marks that off the wrist, which can only matter to sleep detection.
    func testTheWearersColdestWornNightKeepsItsNight() {
        let t = 1_765_000_000
        let wornWinterNight = skin(t, 3 * 3600, celsius: 33) + skin(t + 3 * 3600, 25 * 60, celsius: 27.0)
            + skin(t + 3 * 3600 + 25 * 60, 4 * 3600, celsius: 32)
        XCTAssertTrue(AnalyticsEngine.coldSkinIntervals(wornWinterNight).isEmpty, "a cold worn wrist keeps its night")
        XCTAssertLessThan(AnalyticsEngine.coldSkinFloorC, 27.0)
    }

    /// Awake for 16 hours on a moving wrist, then 10 still hours with a steady low pulse: a night unless the
    /// skin says the strap was off the wrist.
    private func stillNight() -> (day: String, dayStart: Int, t0: Int, hr: [HRSample], grav: [GravitySample]) {
        let day = "2026-12-09"
        let dayStart = AnalyticsEngine.dayStartUtcSeconds(day)
        let t0 = dayStart - 16 * 3600
        var hr: [HRSample] = [], grav: [GravitySample] = []
        for i in 0..<(16 * 3600) {               // awake: moving wrist, livelier pulse
            hr.append(HRSample(ts: t0 + i, bpm: 74 + Int(sin(Double(i) / 500.0) * 11)))
            let a = Double(i) / 40.0
            grav.append(GravitySample(ts: t0 + i, x: sin(a) * 0.7, y: cos(a) * 0.7, z: 0.1))
        }
        for j in 0..<(10 * 3600) {               // the stretch in question: no motion, a steady low pulse
            hr.append(HRSample(ts: dayStart + j, bpm: 58 + Int(sin(Double(j) / 900.0) * 3)))
            grav.append(GravitySample(ts: dayStart + j, x: 0.02, y: 0.03, z: 0.99))
        }
        return (day, dayStart, t0, hr, grav)
    }

    private let profile = UserProfile(weightKg: 75, heightCm: 178, age: 30, sex: "male")

    /// The tester's case through `analyzeDay`: a still strap with a steady pulse reads as a night while its
    /// skin is warm, and as nothing once the skin is at room temperature.
    func testAStrapOnATableIsNotANight() {
        let n = stillNight()
        func run(_ celsius: Double) -> [SleepSession] {
            let skinStream = skin(n.t0, 16 * 3600, celsius: 33) + skin(n.dayStart, 10 * 3600, celsius: celsius)
            return AnalyticsEngine.analyzeDay(day: n.day, hr: n.hr, gravity: n.grav, skinTemp: skinStream,
                                              coldSkinOffWrist: true, profile: profile).sleepSessions
        }
        XCTAssertFalse(run(33).isEmpty, "on a warm wrist the same streams are a night, so the cold case tests something")
        XCTAssertTrue(run(18).isEmpty, "room-temperature skin: the strap was on a table")
        XCTAssertTrue(run(10).isEmpty, "a strap in a box or drawer (OpenHoop saw 5-12 °C) is not a night")
    }

    /// A worn WHOOP 4.0 whose family did not resolve reaches `analyzeDay` as `.whoop5`; its raw skin ADC
    /// (about 826) then reads as 8 °C. Without a confirmed 5/MG the cold rule stays off and the night stays.
    func testAWornFourWithAnUnresolvedFamilyKeepsItsNight() {
        let n = stillNight()
        let raws = stride(from: n.t0, to: n.dayStart + 10 * 3600, by: 60)
            .map { SkinTempSample(ts: $0, raw: 820 + ($0 / 60) % 11) }
        let night = AnalyticsEngine.analyzeDay(day: n.day, hr: n.hr, gravity: n.grav, skinTemp: raws,
                                               skinTempFamily: .whoop5, profile: profile).sleepSessions
        XCTAssertFalse(night.isEmpty, "an unconfirmed family must never switch the cold rule on")
    }
}
