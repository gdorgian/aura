import XCTest
import WhoopProtocol
@testable import StrandAnalytics

/// The `@82` candidate read window by window: 30-second windows about every 1,200 s while asleep.
final class Spo2WindowNightlyTests: XCTestCase {

    private func session(_ start: Int, _ durSec: Int) -> SleepSession {
        SleepSession(start: start, end: start + durSec, efficiency: 0.9, stages: [], restingHR: 50, avgHRV: 60)
    }

    /// A night as the strap writes it: `values` per window, one per second, zeros between windows.
    private func night(from t0: Int, windows: [[Int]]) -> [V18AuxSample] {
        var out: [V18AuxSample] = []
        for (k, w) in windows.enumerated() {
            let start = t0 + k * 1200
            out += (0..<1200).map { s in V18AuxSample(ts: start + s, auxByte82: s < w.count ? w[s] : 0) }
        }
        return out
    }

    func testRecoversTheInjectedLevelOfEachNight() throws {
        for level in [91, 94, 97] {
            let windows = (0..<8).map { k in (0..<30).map { s in s % 10 == 0 ? 32 : level + (k % 3) - 1 } }
            let r = try XCTUnwrap(AnalyticsEngine.nightlySpo2WindowMean([session(0, 8 * 1200)],
                                                                       aux: night(from: 0, windows: windows)))
            XCTAssertEqual(r.mean, Double(level) - 1.0 / 8.0, accuracy: 1e-9, "level \(level)")
            XCTAssertEqual(r.validWindows, 8)
            XCTAssertEqual(r.windows, 8)
            XCTAssertEqual(r.statusSeconds, 8 * 3, "status codes inside the windows are counted, never averaged")
        }
    }

    /// The window median resists a few stray readings, which the plain per-second mean does not.
    func testAWindowGivesItsMedian() throws {
        let w = [96, 96, 96, 96, 96, 70, 70]
        let r = try XCTUnwrap(AnalyticsEngine.nightlySpo2WindowMean([session(0, 3 * 1200)],
                                                                   aux: night(from: 0, windows: [w, w, w])))
        XCTAssertEqual(r.mean, 96)
    }

    func testThinWindowsAndThinNightsGiveNothing() throws {
        let good = Array(repeating: 95, count: 30)
        let thin = [95, 95, 95, 95, 160, 160]
        let r = try XCTUnwrap(AnalyticsEngine.nightlySpo2WindowMean([session(0, 4 * 1200)],
                                                                   aux: night(from: 0, windows: [good, thin, good, good])))
        XCTAssertEqual(r.validWindows, 3)
        XCTAssertEqual(r.windows, 4)
        XCTAssertNil(AnalyticsEngine.nightlySpo2WindowMean([session(0, 2 * 1200)],
                                                          aux: night(from: 0, windows: [good, good])),
                     "fewer than 3 valid windows")
        XCTAssertNil(AnalyticsEngine.nightlySpo2WindowMean([], aux: night(from: 0, windows: [good, good, good])))
    }

    /// A gap over 2 s splits a run into two windows; windows outside the sessions do not count.
    func testWindowEdges() throws {
        let split = (0..<10).map { V18AuxSample(ts: 100 + $0, auxByte82: 95) }
            + (0..<10).map { V18AuxSample(ts: 113 + $0, auxByte82: 95) }
        let more = night(from: 1000, windows: [Array(repeating: 95, count: 30), Array(repeating: 95, count: 30)])
        let r = try XCTUnwrap(AnalyticsEngine.nightlySpo2WindowMean([session(0, 4000)], aux: split + more))
        XCTAssertEqual(r.windows, 4)
        let outside = night(from: 50_000, windows: [Array(repeating: 80, count: 30)])
        let r2 = try XCTUnwrap(AnalyticsEngine.nightlySpo2WindowMean([session(0, 4000)], aux: split + more + outside))
        XCTAssertEqual(r2.windows, 4)
        XCTAssertEqual(r2.mean, 95)
    }

    /// The Lab "Shadow checks" line: window value beside the per-second candidate on the same samples.
    func testShadowLine() {
        let windows = (0..<4).map { k in (0..<30).map { s in s == 0 ? 32 : (k < 2 ? 95 : 97) } }
        let aux = night(from: 0, windows: windows)
        XCTAssertEqual(AnalyticsEngine.spo2WindowShadowLine(day: "2026-12-16", sessions: [session(0, 4 * 1200)], aux: aux),
                       "spo2Window(shadow): day=2026-12-16 mean=96.0 windows=4/4 statusSec=4 candidate=96 vsCandidate=+0.0")
        let w = AnalyticsEngine.Spo2WindowNight(mean: 94.25, validWindows: 7, windows: 9, statusSeconds: 12)
        XCTAssertEqual(AnalyticsEngine.spo2WindowShadowLine(day: "d", window: w, candidate: 95),
                       "spo2Window(shadow): day=d mean=94.2 windows=7/9 statusSec=12 candidate=95 vsCandidate=-0.8")
        XCTAssertTrue(AnalyticsEngine.spo2WindowShadowLine(day: "d", window: w, candidate: nil).hasSuffix("candidate=nil vsCandidate=nil"))
        XCTAssertNil(AnalyticsEngine.spo2WindowShadowLine(day: "d", sessions: [session(0, 4 * 1200)],
                                                          aux: night(from: 0, windows: Array(windows.prefix(2)))),
                     "under 3 valid windows: no line")
    }
}
