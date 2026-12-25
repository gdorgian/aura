import XCTest
import WhoopProtocol
@testable import StrandAnalytics

final class LooseStrapHRTests: XCTestCase {
    /// 20 min resting with beats, 20 min of HR 95 (rest 55), then 20 min resting with beats.
    /// `beatsInMiddle` gives the middle a beat every second; `moving` swings the wrist there.
    private func day(beatsInMiddle: Bool = false, moving: Bool = false)
        -> (hr: [HRSample], rr: [RRInterval], gravity: [GravitySample]) {
        var hr: [HRSample] = [], rr: [RRInterval] = [], gravity: [GravitySample] = []
        for t in 0..<3_600 {
            let middle = t >= 1_200 && t < 2_400
            hr.append(HRSample(ts: t, bpm: middle ? 95 : 56))
            if !middle || beatsInMiddle { rr.append(RRInterval(ts: t, rrMs: 1_000, srcChannel: nil)) }
            let swing = middle && moving ? (t % 2 == 0 ? 0.3 : -0.3) : 0
            gravity.append(GravitySample(ts: t, x: swing, y: 0, z: 1))
        }
        return (hr, rr, gravity)
    }

    func testStillBeatlessHighSpanIsLeftOut() {
        let d = day()
        let kept = LooseStrapHR.strainHR(d.hr, rr: d.rr, gravity: d.gravity, family: .whoop4, restingHR: 55)
        // The span is the beatless core, 1,224...2,375: nearer the edges the ±30 s window still holds beats.
        XCTAssertEqual(LooseStrapHR.looseSpans(d.hr, rr: d.rr, gravity: d.gravity, family: .whoop4, restingHR: 55),
                       [1_224...2_375])
        XCTAssertEqual(d.hr.count - kept.count, 1_152)
        XCTAssertTrue(kept.contains { $0.ts == 0 } && kept.contains { $0.ts == 3_599 })
    }

    func testMovingBeatlessHighSpanIsKept() {
        let d = day(moving: true)
        XCTAssertEqual(LooseStrapHR.strainHR(d.hr, rr: d.rr, gravity: d.gravity, family: .whoop4, restingHR: 55), d.hr)
    }

    func testSpanWithBeatsIsKept() {
        let d = day(beatsInMiddle: true)
        XCTAssertEqual(LooseStrapHR.strainHR(d.hr, rr: d.rr, gravity: d.gravity, family: .whoop4, restingHR: 55), d.hr)
    }

    func testOtherFamiliesAndUnknownRestAreUntouched() {
        let d = day()
        for family in [DeviceFamily.whoop5, nil] {
            XCTAssertEqual(LooseStrapHR.strainHR(d.hr, rr: d.rr, gravity: d.gravity, family: family, restingHR: 55), d.hr)
        }
        XCTAssertEqual(LooseStrapHR.strainHR(d.hr, rr: d.rr, gravity: d.gravity, family: .whoop4, restingHR: nil), d.hr)
    }

    func testSpanWithoutGravityOrNearRestOrShortIsKept() {
        let d = day()
        // No gravity: motion is unknown.
        XCTAssertEqual(LooseStrapHR.strainHR(d.hr, rr: d.rr, gravity: [], family: .whoop4, restingHR: 55), d.hr)
        // Median 95 is not 15 above a resting 85.
        XCTAssertEqual(LooseStrapHR.strainHR(d.hr, rr: d.rr, gravity: d.gravity, family: .whoop4, restingHR: 85), d.hr)
        // A 5-min beatless span is too short.
        let short = d.rr + (1_200..<1_500).map { RRInterval(ts: $0, rrMs: 1_000, srcChannel: nil) }
            + (1_800..<2_400).map { RRInterval(ts: $0, rrMs: 1_000, srcChannel: nil) }
        XCTAssertEqual(LooseStrapHR.strainHR(d.hr, rr: short, gravity: d.gravity, family: .whoop4, restingHR: 55), d.hr)
    }

    func testHROutsideTheStoredBeatsIsNotJudged() {
        let d = day()
        // Beats stop at 1,199: the beatless afternoon after it is unknown, not loose.
        let rr = d.rr.filter { $0.ts < 1_200 }
        XCTAssertEqual(LooseStrapHR.strainHR(d.hr, rr: rr, gravity: d.gravity, family: .whoop4, restingHR: 55), d.hr)
    }
}
