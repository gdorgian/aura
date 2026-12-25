import Foundation
import XCTest
import WhoopProtocol
import WhoopStore
@testable import StrandAnalytics

/// Consecutive nights from live heart rate alone: a strap whose stored history is held back, so no motion
/// reaches the store and every night is staged by `SleepStager.hrOnlySessions`.
///
/// `nights(on:now:)` mirrors the day scan in `IntelligenceEngine`: the read window starts
/// `StreamReadCap.lookbackSeconds` before the day's local midnight and ends where
/// `IntelligenceEngine.sleepReadWindowEnd` ends it (the next midnight, or now for today); with no motion the
/// HR-only sessions of that window go to `analyzeDay` as `providedSleep`, which keeps those that end on the day.
///
/// The window of a day also holds the night before it. With the window-wide anchor (10th percentile × 1.05),
/// two long nights in one window pull the anchor into the sleeping pulse and the second night is missed.
/// With the day's local midnight passed in, the anchor is taken without the earlier night
/// (`SleepStager.hrOnlyAnchorWithoutEarlierNights`).
final class HrOnlyConsecutiveNightsTests: XCTestCase {

    private let tz = 2 * 3600   // UTC+2, no daylight saving in December
    private let profile = UserProfile(weightKg: 75, heightCm: 178, age: 30, sex: "male")

    /// Deterministic noise in [0, 1).
    private struct Lcg {
        var s: UInt64
        mutating func next() -> Double {
            s = s &* 6364136223846793005 &+ 1442695040888963407
            return Double(s >> 11) / Double(1 << 53)
        }
    }

    private func at(_ day: String, _ hour: Double) -> Int {
        AnalyticsEngine.dayStartUtcSeconds(day) - tz + Int(hour * 3600)
    }

    /// 1 Hz live HR (and R-R when asked) from `start` to `end`; asleep inside `nights`, awake elsewhere.
    /// No gravity, no strap sleep state.
    private func stream(start: Int, end: Int, nights: [(Int, Int)], sleep: ClosedRange<Int> = 52...60,
                        awake: ClosedRange<Int> = 75...90, withRR: Bool = false,
                        seed: UInt64 = 7) -> ([HRSample], [RRInterval]) {
        var g = Lcg(s: seed)
        var hr: [HRSample] = []
        var rr: [RRInterval] = []
        var bpm = Double(awake.lowerBound)
        for ts in start..<end {
            let band = nights.contains { ts >= $0.0 && ts < $0.1 } ? sleep : awake
            let lo = Double(band.lowerBound), hi = Double(band.upperBound)
            // A slow walk inside the band, so neighbouring seconds agree as a real pulse does.
            bpm += (g.next() - 0.5) * 2
            if bpm < lo || bpm > hi { bpm = lo + g.next() * (hi - lo) }
            hr.append(HRSample(ts: ts, bpm: Int(bpm.rounded())))
            if withRR { rr.append(RRInterval(ts: ts, rrMs: Int(60_000 / bpm))) }
        }
        return (hr, rr)
    }

    /// The sessions `day` keeps when the scan runs at `now`. `ownAnchor` passes the day's local midnight,
    /// as the app does; without it the anchor is the window-wide one.
    private func sessions(on day: String, now: Int, hr allHr: [HRSample], rr allRr: [RRInterval],
                          ownAnchor: Bool = true) -> [SleepSession] {
        let dayStart = at(day, 0)
        let nowLocalMidnight = at(AnalyticsEngine.dayString(now, offsetSec: tz), 0)
        let from = dayStart - StreamReadCap.lookbackSeconds
        let to = dayStart < nowLocalMidnight ? dayStart + 86_400 : min(dayStart + 86_400, now)
        let hr = allHr.filter { $0.ts >= from && $0.ts <= to }
        let rr = allRr.filter { $0.ts >= from && $0.ts <= to }
        let provided = SleepStager.hrOnlySessions(day: day, hr: hr, rr: rr, resp: [],
                                                  dayStart: ownAnchor ? dayStart : nil)
        let res = AnalyticsEngine.analyzeDay(day: day, hr: hr, rr: rr, profile: profile,
                                             tzOffsetSeconds: tz, providedSleep: provided)
        return res.sleepSessions
    }

    /// The nights `day` keeps, as (start, end).
    private func nights(on day: String, now: Int, hr: [HRSample], rr: [RRInterval],
                        ownAnchor: Bool = true) -> [(Int, Int)] {
        sessions(on: day, now: now, hr: hr, rr: rr, ownAnchor: ownAnchor).map { ($0.start, $0.end) }
    }

    private let day1 = "2026-12-09", day2 = "2026-12-10", day3 = "2026-12-11"
    /// The app was installed at noon the day before the first night.
    private var start: Int { at("2026-12-08", 12) }
    /// Just after the report was written, the afternoon after the second night.
    private var afternoon: Int { at(day2, 14.2) }

    private func twoNights(on: Double, off: Double) -> [(Int, Int)] {
        [(at(day1, on), at(day1, off)), (at(day2, on), at(day2, off))]
    }

    /// The report: two nights 03:00-13:00. Both are found the afternoon after the second, with or without
    /// R-R, and the second wakes near 13:00. The window-wide anchor still misses it (the fault).
    func testSecondLongNightIsFoundTheAfternoonAfter() {
        for withRR in [false, true] {
            let (hr, rr) = stream(start: start, end: afternoon, nights: twoNights(on: 3, off: 13), withRR: withRR)
            XCTAssertEqual(nights(on: day1, now: afternoon, hr: hr, rr: rr).count, 1, "rr=\(withRR)")
            let found = nights(on: day2, now: afternoon, hr: hr, rr: rr)
            XCTAssertEqual(found.count, 1, "rr=\(withRR)")
            if let n = found.first {
                XCTAssertLessThanOrEqual(abs(n.0 - at(day2, 3)), 3600, "onset near 03:00")
                XCTAssertLessThanOrEqual(abs(n.1 - at(day2, 13)), 3600, "wake near 13:00")
            }
            XCTAssertTrue(nights(on: day2, now: afternoon, hr: hr, rr: rr, ownAnchor: false).isEmpty,
                          "window-wide anchor, rr=\(withRR)")
        }
    }

    /// The same second night with no night before it in the window is found.
    func testSecondNightIsFoundWhenTheWindowHoldsNoEarlierNight() {
        let (hr, rr) = stream(start: start, end: afternoon, nights: [(at(day2, 3), at(day2, 13))])
        XCTAssertEqual(nights(on: day2, now: afternoon, hr: hr, rr: rr).count, 1)
    }

    /// Other seeds and an earlier onset give the same result: a rule, not one noise draw.
    func testFixIsNotOneNoiseDraw() {
        for (seed, on, off) in [(UInt64(2), 3.0, 13.0), (7, 2.5, 12.5)] {
            let (hr, rr) = stream(start: start, end: afternoon, nights: twoNights(on: on, off: off), seed: seed)
            XCTAssertEqual(nights(on: day1, now: afternoon, hr: hr, rr: rr).count, 1, "seed=\(seed) on=\(on)")
            XCTAssertEqual(nights(on: day2, now: afternoon, hr: hr, rr: rr).count, 1, "seed=\(seed) on=\(on)")
        }
    }

    /// Eight-hour nights in the same pulse bands are both found, at 03:00-11:00 and at 23:00-07:00, and the
    /// second night's bounds stay within 30 min of the 8 h truth.
    func testEightHourNightsAreBothFound() {
        for (on, off) in [(3.0, 11.0), (-1.0, 7.0)] {
            let (hr, rr) = stream(start: start, end: afternoon, nights: twoNights(on: on, off: off))
            XCTAssertEqual(nights(on: day1, now: afternoon, hr: hr, rr: rr).count, 1, "on=\(on)")
            let found = nights(on: day2, now: afternoon, hr: hr, rr: rr)
            XCTAssertEqual(found.count, 1, "on=\(on)")
            if let n = found.first {
                XCTAssertLessThanOrEqual(abs(n.0 - at(day2, on)), 1800, "onset, on=\(on)")
                XCTAssertLessThanOrEqual(abs(n.1 - at(day2, off)), 1800, "wake, on=\(on)")
            }
        }
    }

    /// Scored as a past day, after its midnight, the night is found too, ending near 13:00.
    func testLongNightIsFoundWhenTheDayIsScoredAfterItsMidnight() {
        let nextMorning = at(day3, 6)
        let (hr, rr) = stream(start: start, end: nextMorning, nights: twoNights(on: 3, off: 13))
        let found = nights(on: day2, now: nextMorning, hr: hr, rr: rr)
        XCTAssertEqual(found.count, 1)
        if let n = found.first {
            XCTAssertLessThanOrEqual(abs(n.1 - at(day2, 13)), 3600, "wake near 13:00")
        }
    }

    /// A wider sleeping pulse (50-62) is still missed on the second night: removing the earlier night lifts
    /// the anchor, but p10 × 1.05 stays under the top of a pulse that wide. Pinned so a change is seen.
    func testWideSleepingPulseIsMissed() {
        let nextMorning = at(day3, 6)
        let (hr, rr) = stream(start: start, end: nextMorning, nights: twoNights(on: 3, off: 13), sleep: 50...62)
        XCTAssertTrue(nights(on: day2, now: afternoon, hr: hr, rr: rr).isEmpty)
        XCTAssertTrue(nights(on: day2, now: nextMorning, hr: hr, rr: rr).isEmpty)
    }

    /// Three 10 h nights in a row: the third day's window holds the second night, and its night is found.
    func testThreeLongNightsInARowAreAllFound() {
        let thirdAfternoon = at(day3, 14.2)
        let n = [(at(day1, 3), at(day1, 13)), (at(day2, 3), at(day2, 13)), (at(day3, 3), at(day3, 13))]
        let (hr, rr) = stream(start: start, end: thirdAfternoon, nights: n)
        XCTAssertEqual(nights(on: day1, now: thirdAfternoon, hr: hr, rr: rr).count, 1)
        XCTAssertEqual(nights(on: day2, now: thirdAfternoon, hr: hr, rr: rr).count, 1)
        XCTAssertEqual(nights(on: day3, now: thirdAfternoon, hr: hr, rr: rr).count, 1)
    }

    /// A 10 h night after a 6 h one is found.
    func testLongNightAfterAShortOneIsFound() {
        let n = [(at(day1, 1), at(day1, 7)), (at(day2, 3), at(day2, 13))]
        let (hr, rr) = stream(start: start, end: afternoon, nights: n)
        XCTAssertEqual(nights(on: day1, now: afternoon, hr: hr, rr: rr).count, 1)
        XCTAssertEqual(nights(on: day2, now: afternoon, hr: hr, rr: rr).count, 1)
    }

    /// A 90 min nap on the day between two long nights stays on its own day and changes nothing on the
    /// next: the first day keeps the same sessions as with the window-wide anchor, and the second day finds
    /// the same night with or without the nap.
    func testNapOnTheDayBetweenChangesNothing() {
        let nap = (at(day1, 17), at(day1, 18.5))
        let withNap = twoNights(on: 3, off: 13) + [nap]
        let (hr, rr) = stream(start: start, end: afternoon, nights: withNap)
        let (hrNoNap, rrNoNap) = stream(start: start, end: afternoon, nights: twoNights(on: 3, off: 13))
        XCTAssertEqual(sessions(on: day1, now: afternoon, hr: hr, rr: rr),
                       sessions(on: day1, now: afternoon, hr: hr, rr: rr, ownAnchor: false))
        let day2Nights = nights(on: day2, now: afternoon, hr: hr, rr: rr)
        let day2NoNap = nights(on: day2, now: afternoon, hr: hrNoNap, rr: rrNoNap)
        XCTAssertEqual(day2Nights.count, 1)
        XCTAssertEqual(day2NoNap.count, 1)
        // The nap changes the noise draw after it, so the bounds may differ by a few minutes.
        for (a, b) in zip(day2Nights, day2NoNap) {
            XCTAssertLessThanOrEqual(abs(a.0 - b.0), 600)
            XCTAssertLessThanOrEqual(abs(a.1 - b.1), 600)
        }
    }

    /// On a regular 23:00-07:00 schedule a 90 min afternoon nap is kept or dropped as with the window-wide
    /// anchor. The higher anchor may move an edge by a few minutes.
    func testNapOnARegularDayIsUnchanged() {
        let nextMorning = at(day3, 6)
        let n = twoNights(on: -1, off: 7) + [(at(day2, 15), at(day2, 16.5))]
        let (hr, rr) = stream(start: start, end: nextMorning, nights: n)
        let own = nights(on: day2, now: nextMorning, hr: hr, rr: rr)
        let wide = nights(on: day2, now: nextMorning, hr: hr, rr: rr, ownAnchor: false)
        XCTAssertEqual(own.count, 2)
        XCTAssertEqual(own.count, wide.count)
        for (a, b) in zip(own, wide) {
            XCTAssertLessThanOrEqual(abs(a.0 - b.0), 600)
            XCTAssertLessThanOrEqual(abs(a.1 - b.1), 600)
        }
    }

    /// A window that holds one night gives exactly the sessions it gave before: same bounds, stages,
    /// resting heart rate and HRV.
    func testOneNightWindowIsUnchanged() {
        for (on, off) in [(3.0, 13.0), (-1.0, 7.0)] {
            let (hr, rr) = stream(start: start, end: afternoon,
                                  nights: [(at(day2, on), at(day2, off))], withRR: true)
            let own = sessions(on: day2, now: afternoon, hr: hr, rr: rr)
            XCTAssertEqual(own.count, 1, "on=\(on)")
            XCTAssertEqual(own, sessions(on: day2, now: afternoon, hr: hr, rr: rr, ownAnchor: false), "on=\(on)")
        }
    }

    /// Too little pulse left after the earlier night: the window-wide anchor is kept.
    func testTooLittleLeftKeepsTheWindowAnchor() {
        let n = [(at(day1, 20), at(day2, 0) - 3600)]
        let (hr, _) = stream(start: at(day1, 19), end: at(day2, 2), nights: n)
        XCTAssertLessThan(SleepStager.distinctEpochs(hr.filter { $0.ts < n[0].0 || $0.ts > n[0].1 }),
                          SleepStager.hrOnlyOwnAnchorMinEpochs)
        XCTAssertNil(SleepStager.hrOnlyAnchorWithoutEarlierNights(hr, dayStart: at(day2, 0),
                                                                    minMinutes: SleepStager.minSleepMin))
    }
}
