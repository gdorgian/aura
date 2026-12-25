import XCTest
import WhoopProtocol
@testable import StrandAnalytics

final class DaytimeHRVTests: XCTestCase {
    private let dayStart = 1_765_065_600   // a local midnight

    /// Beats from `from` for `seconds`, alternating around `meanMs` by `swing`, keeping every `keep`-th beat.
    private func beats(_ from: Int, _ seconds: Int, meanMs: Int, swing: Int = 25, keep: Int = 1) -> [RRInterval] {
        var out: [RRInterval] = []
        var t = Double(from), i = 0
        while t < Double(from + seconds) {
            let ms = meanMs + (i % 2 == 0 ? swing : -swing)
            if i % keep == 0 { out.append(RRInterval(ts: Int(t), rrMs: ms)) }
            t += Double(ms) / 1000; i += 1
        }
        return out
    }

    func testTheCalmestCleanStretchOfASlotIsItsReading() {
        // 10:00–12:00: a busy hour at 90 bpm, then 20 calm minutes at 60 bpm.
        let s = dayStart + 10 * 3600
        let rr = beats(s, 3600, meanMs: 667) + beats(s + 3600, 1200, meanMs: 1000)
        let r = DaytimeHRV.readings(rr: rr, dayStart: dayStart, end: dayStart + 86_400, sleep: [])
        XCTAssertEqual(r.count, 1)
        XCTAssertEqual(r.first?.slot, 5)
        XCTAssertGreaterThanOrEqual(r.first!.start, s + 3600)
        XCTAssertEqual(r.first!.rmssd, 50, accuracy: 1)
    }

    func testPatchyBeatsSleepAndUnfinishedSlotsGiveNothing() {
        let s = dayStart + 10 * 3600
        // A quarter of the beats, as the strap records most of the day.
        XCTAssertTrue(DaytimeHRV.readings(rr: beats(s, 7200, meanMs: 1000, keep: 4), dayStart: dayStart,
                                          end: dayStart + 86_400, sleep: []).isEmpty)
        let full = beats(s, 7200, meanMs: 1000)
        // Inside a sleep session.
        XCTAssertTrue(DaytimeHRV.readings(rr: full, dayStart: dayStart, end: dayStart + 86_400,
                                          sleep: [(start: s - 60, end: s + 7300)]).isEmpty)
        // The slot has not finished yet.
        XCTAssertTrue(DaytimeHRV.readings(rr: full, dayStart: dayStart, end: s + 3600, sleep: []).isEmpty)
    }

    func testTheDayValueIsTheMedianReading() {
        func r(_ v: Double) -> DaytimeHRVReading { .init(slot: 0, start: 0, rmssd: v, sdnn: nil) }
        XCTAssertNil(DaytimeHRV.dayValue([]))
        XCTAssertEqual(DaytimeHRV.dayValue([r(30), r(50), r(40)]), 40)
        XCTAssertEqual(DaytimeHRV.dayValue([r(30), r(50)]), 40)
    }
}
