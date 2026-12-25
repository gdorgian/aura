import XCTest
import WhoopProtocol
@testable import StrandAnalytics

/// A day read again and again while it goes on: summing only what came after its finished hours, and scoring the
/// whole day each time, against the scoring as it was before (`scoredBefore`). All three agree to the last digit.
final class DaytimeStressFinishedHoursTests: XCTestCase {

    private struct Day {
        var hr: [HRSample] = []
        var rr: [RRInterval] = []
        var gravity: [GravitySample] = []
    }

    /// 24 October 2026, 00:00 UTC.
    private let midnight = 1_792_800_000

    /// A made-up day: a heart rate, its beats and the wrist, with `off` hours where the strap was off and motion
    /// in the hours of `moving`.
    private func day(from start: Int, hours: Int, seed: UInt64, off: Set<Int> = [], moving: Set<Int> = [],
                     hrStep: Int = 5) -> Day {
        var state = seed
        func random(_ n: Int) -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int(state >> 33) % n
        }
        var out = Day()
        for ts in stride(from: start, to: start + hours * 3600, by: 1) {
            let hour = (ts - start) / 3600
            guard !off.contains(hour) else { continue }
            let bpm = 55 + (hour * 7) % 40 + random(9)
            if ts % hrStep == 0 { out.hr.append(HRSample(ts: ts, bpm: bpm)) }
            if ts % 2 == 0 { out.rr.append(RRInterval(ts: ts, rrMs: 60_000 / bpm + random(60) - (random(200) == 0 ? 400 : 0))) }
            if ts % 10 == 0 {
                let swing = moving.contains(hour) ? 0.4 : 0.004
                out.gravity.append(GravitySample(ts: ts, x: swing * Double(random(100)) / 100, y: 0.1,
                                                 z: 1 - swing * Double(random(100)) / 100))
            }
        }
        return out
    }

    private var personal: DaytimeStress.ScoringMode {
        let hr = Baselines.foldHistory([60, 62, 61, 63, 60, 59, 61, 62, 60, 61], cfg: Baselines.restingHRCfg)
        return .baselineRelative(hr: hr, rmssd: nil)
    }

    /// Reads `day` at each of `times`, once whole and once from the finished hours, as `StressDayCurve` does.
    /// Returns how many of the reads started later than the day.
    @discardableResult
    private func check(_ day: Day, from start: Int, at times: [Int], tz: Int = 0, asleep: [ClosedRange<Int>] = [],
                       line: UInt = #line) -> Int {
        var finished: DaytimeStress.FinishedHours?
        var later = 0
        for (i, now) in times.enumerated() {
            let readFrom = max(start, finished?.readFrom ?? start)
            if readFrom > start { later += 1 }
            let hr = day.hr.filter { $0.ts <= now }, rr = day.rr.filter { $0.ts <= now }
            let gravity = day.gravity.filter { $0.ts <= now }
            let mode = i % 2 == 0 ? .dayRelative : personal
            let whole = DaytimeStress.analyze(hr: hr, rr: rr, gravity: gravity, tzOffsetSeconds: tz, mode: mode,
                                              includeTimeline: true, asleep: asleep)
            let before = DaytimeStress.scoredBefore(hr: hr, rr: rr, gravity: gravity, tzOffsetSeconds: tz, mode: mode,
                                                    includeTimeline: true, asleep: asleep)
            XCTAssertEqual(whole, before, "whole read at \(now - start) s", line: line)
            XCTAssertEqual(DaytimeStress.analyze(hr: hr, rr: rr, gravity: gravity, tzOffsetSeconds: tz, mode: mode, asleep: asleep),
                           DaytimeStress.scoredBefore(hr: hr, rr: rr, gravity: gravity, tzOffsetSeconds: tz, mode: mode,
                                                      includeTimeline: false, asleep: asleep), line: line)
            let beats = (finished?.heartRows ?? 0) + hr.filter { $0.ts >= finished?.before ?? start }.count
            XCTAssertEqual(beats, hr.count, "rows at \(now - start) s", line: line)
            let kept = DaytimeStress.analyze(day: hr.filter { $0.ts >= readFrom }, rr: rr,
                                             gravity: gravity.filter { $0.ts >= readFrom },
                                             finished: finished, tzOffsetSeconds: tz, mode: mode, asleep: asleep)
            XCTAssertEqual(kept.result, whole, "read at \(now - start) s", line: line)
            finished = kept.finished
        }
        return later
    }

    func testAnEmptyDay() {
        XCTAssertEqual(check(Day(), from: midnight, at: [midnight, midnight + 9 * 3600]), 0)
    }

    func testOneReading() {
        var one = Day()
        one.hr = [HRSample(ts: midnight + 8 * 3600, bpm: 70)]
        one.rr = [RRInterval(ts: midnight + 8 * 3600, rrMs: 850)]
        one.gravity = [GravitySample(ts: midnight + 8 * 3600, x: 0, y: 0, z: 1)]
        check(one, from: midnight, at: [midnight, midnight + 8 * 3600, midnight + 9 * 3600, midnight + 20 * 3600])
    }

    func testAWholeDayReadOften() {
        let full = day(from: midnight, hours: 24, seed: 11, moving: [9, 13, 18])
        let later = check(full, from: midnight, at: Array(stride(from: midnight + 1800, to: midnight + 86_400, by: 2_617)),
                          asleep: [midnight...(midnight + 7 * 3600)])
        XCTAssertGreaterThan(later, 25, "the finished hours were used")
    }

    /// The first motion after hours off the wrist is still measured from the last one before them.
    func testHoursOffTheWrist() {
        let gaps = day(from: midnight, hours: 24, seed: 5, off: [0, 3, 10, 11, 12, 19], moving: [2, 13])
        check(gaps, from: midnight, at: (1...48).map { midnight + $0 * 1800 })
        check(gaps, from: midnight, at: (1...12).map { midnight + $0 * 7200 - 1 })
    }

    /// Too few readings an hour to score on their own.
    func testASparseDay() {
        check(day(from: midnight, hours: 24, seed: 3, hrStep: 15), from: midnight, at: (1...12).map { midnight + $0 * 7000 })
    }

    /// Zones off the whole hour, west of UTC, and the 25-hour day a clock change makes, whose offset moves at noon
    /// of the reads: the finished hours are dropped with the old offset, as `StressDayCurve` does.
    func testTimeZones() {
        for tz in [19_800, 20_700, -12_600, -18_000, 46_800] {
            let start = midnight - tz
            check(day(from: start, hours: 24, seed: UInt64(tz.magnitude)), from: start,
                  at: (1...30).map { start + $0 * 2_900 }, tz: tz)
        }
        let start = midnight - 10_800
        let long = day(from: start, hours: 25, seed: 8, moving: [4])
        check(long, from: start, at: (1...6).map { start + $0 * 1_700 }, tz: 10_800)
        check(long, from: start, at: (4...25).map { start + $0 * 3600 }, tz: 7_200)
    }

    /// A reading that lands exactly on the hour the finished hours end at belongs to the next one.
    func testReadingsOnTheEdge() {
        let full = day(from: midnight, hours: 12, seed: 21)
        check(full, from: midnight, at: (1...12).map { midnight + $0 * 3600 } + [midnight + 12 * 3600 + 1])
    }
}
