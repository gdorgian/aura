import XCTest
@testable import StrandAnalytics
import WhoopProtocol

/// Nightly HRV takes successive differences only between truly successive beats, and a night measured in one
/// short stretch gets no HRV (audit 2026-12-19, cases A04.1 and A04.2).
final class NightlyHrvContinuityCoverageTests: XCTestCase {
    private let start = 1_790_000_000

    /// A04.2: ten 950 ms beats at seconds 0-9, ten 1,050 ms beats at 280-289. Before: 22.9416 ms, all of it
    /// from the one difference across the 271 s gap. Each run is steady, so there is no variability.
    func testNoDifferenceIsTakenAcrossATimeGap() {
        let rr = (0..<10).map { RRInterval(ts: start + $0, rrMs: 950) }
            + (280..<290).map { RRInterval(ts: start + $0, rrMs: 1_050) }
        let windows = SleepStager.sessionHrvWindows(start: start, end: start + 300, rr: rr, stages: [])
        XCTAssertEqual(windows.count, 1)
        XCTAssertEqual(windows[0].cleanBeats, 20)
        XCTAssertEqual(windows[0].rmssd ?? -1, 0, accuracy: 1e-9)
    }

    /// Several beats stamped with one second keep their stored order as successive beats.
    func testSameTimestampBatchKeepsItsSequence() {
        // Three beats per timestamp, steps of 2-3 s between timestamps, alternating 980 / 1,020 ms: RMSSD 40.
        var rr: [RRInterval] = []
        var ts = start
        for k in 0..<30 {
            rr.append(RRInterval(ts: ts, rrMs: k % 2 == 0 ? 980 : 1_020))
            if k % 3 == 2 { ts += 3 }
        }
        let windows = SleepStager.sessionHrvWindows(start: start, end: start + 300, rr: rr, stages: [])
        XCTAssertEqual(windows[0].rmssd ?? -1, 40, accuracy: 1e-9)
    }

    /// A04.1: eight hours with one 20-beat group (980 / 1,020 ms) in one of 96 windows. Before: a 40 ms night.
    func testOneShortWindowGivesNoNightlyHrv() {
        let end = start + 8 * 3600
        let group = (0..<20).map { RRInterval(ts: start + 3600 + $0, rrMs: $0 % 2 == 0 ? 980 : 1_020) }
        let windows = SleepStager.sessionHrvWindows(start: start, end: end, rr: group, stages: [])
        XCTAssertEqual(windows.count, 96)
        XCTAssertEqual(windows.compactMap(\.rmssd).count, 1, "the window itself still measures")
        XCTAssertNil(SleepStager.sessionAvgHRV(start: start, end: end, rr: group))
    }

    /// A night measured in half its windows or more keeps its value.
    func testANightMeasuredInHalfItsWindowsKeepsItsValue() {
        let end = start + 8 * 3600
        // Beats through the first four hours only: 48 of 96 windows.
        let rr = (0..<(4 * 3600)).map { RRInterval(ts: start + $0, rrMs: $0 % 2 == 0 ? 980 : 1_020) }
        XCTAssertEqual(SleepStager.sessionAvgHRV(start: start, end: end, rr: rr) ?? -1, 40, accuracy: 1e-9)
        // One window fewer is under half.
        let fewer = rr.filter { $0.ts < start + 4 * 3600 - 300 }
        XCTAssertNil(SleepStager.sessionAvgHRV(start: start, end: end, rr: fewer))
    }
}
