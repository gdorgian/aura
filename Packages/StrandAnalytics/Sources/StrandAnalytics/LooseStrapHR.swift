import Foundation
import WhoopProtocol

/// WHOOP 4.0 heart rate from a loose strap, kept out of Effort (gdorgian/aura#7).
///
/// A loose 4.0 still reports heart rate but no R-R beats, and that heart rate reads high (tester nights: 12-41 bpm
/// above an Apple Watch). A 4.0 also reports no beats while the wearer moves, so "no beats" alone removed real
/// workouts (upstream #84, switched off in #111). The wrist's gravity vector breaks the tie: a long beatless span
/// with a still wrist and a raised heart rate is a loose strap at rest; any movement keeps the span.
///
/// Stored rows are never changed. Only the heart rate handed to Effort leaves these spans out.
///
/// Thresholds, checked on one week of a 4.0 (600,947 HR seconds, 12.3 % beatless):
/// - every beatless run of 5 min or more (53) had a still share of 0.23 or less;
/// - 5-min windows with beats had a still share of 0.9 or more in most cases (973 of 1,557).
/// So `minStillShare` 0.8 sits well clear of exercise. `minSpanS` 10 min matches the shortest activity bout
/// (`ActivityBoutDetector`): rest between sets, or a short pause, is never a span.
public enum LooseStrapHR {
    /// Half-width of the window over which beats are counted around each HR second (upstream #84's definition).
    static let windowS = 30
    /// A second is beatless when its window holds fewer R-R intervals than this per HR second.
    static let minBeatsPerHRSecond = 0.1
    /// Beatless seconds further apart than this belong to different spans, so a gap in the record ends a span.
    static let maxRunGapS = 5
    /// Shortest span that can be left out.
    static let minSpanS = 600
    /// The span's median heart rate must be at least this far above the wearer's resting heart rate.
    static let minRiseBpm = 15.0
    /// Share of the span's gravity steps below `SleepStager.gravityStillThresholdG` for the wrist to count as still.
    static let minStillShare = 0.8
    /// Share of the span's seconds that must carry a gravity step. Less is unknown motion, and the span is kept.
    static let minGravityCoverage = 0.8

    /// `hr` without its loose-strap spans. Unchanged unless `family` is a confirmed WHOOP 4.0 with a measured
    /// `restingHR` and stored beats. Seconds outside the stored beats' time range are never judged.
    public static func strainHR(_ hr: [HRSample], rr: [RRInterval], gravity: [GravitySample],
                                family: DeviceFamily?, restingHR: Double?) -> [HRSample] {
        let spans = looseSpans(hr, rr: rr, gravity: gravity, family: family, restingHR: restingHR)
        guard !spans.isEmpty else { return hr }
        return hr.filter { s in !spans.contains { $0.contains(s.ts) } }
    }

    /// The `[first ts, last ts]` of each loose-strap span, ascending.
    static func looseSpans(_ hr: [HRSample], rr: [RRInterval], gravity: [GravitySample],
                           family: DeviceFamily?, restingHR: Double?) -> [ClosedRange<Int>] {
        guard family == .whoop4, let restingHR, !hr.isEmpty,
              let firstBeat = rr.map(\.ts).min(), let lastBeat = rr.map(\.ts).max() else { return [] }
        let sorted = hr.sorted { $0.ts < $1.ts }
        let rrTs = rr.map(\.ts).sorted()

        // Beatless runs, by the R-R count in ±windowS around each second (two pointers per stream).
        var runs: [(start: Int, end: Int, bpm: [Int])] = []
        var run: (start: Int, end: Int, bpm: [Int])?
        var hrLo = 0, hrHi = 0, rrLo = 0, rrHi = 0
        for s in sorted {
            let lo = s.ts - windowS, hi = s.ts + windowS
            while sorted[hrLo].ts < lo { hrLo += 1 }
            while hrHi < sorted.count && sorted[hrHi].ts <= hi { hrHi += 1 }
            while rrLo < rrTs.count && rrTs[rrLo] < lo { rrLo += 1 }
            if rrHi < rrLo { rrHi = rrLo }
            while rrHi < rrTs.count && rrTs[rrHi] <= hi { rrHi += 1 }
            let judged = s.ts >= firstBeat && s.ts <= lastBeat
            let beatless = judged && Double(rrHi - rrLo) < minBeatsPerHRSecond * Double(hrHi - hrLo)
            if beatless, var open = run, s.ts - open.end <= maxRunGapS {
                open.end = s.ts; open.bpm.append(s.bpm); run = open
            } else {
                if let open = run { runs.append(open) }
                run = beatless ? (s.ts, s.ts, [s.bpm]) : nil
            }
        }
        if let open = run { runs.append(open) }

        let long = runs.filter { $0.end - $0.start >= minSpanS }
        guard !long.isEmpty else { return [] }
        let grav = gravity.sorted { $0.ts < $1.ts }
        var spans: [ClosedRange<Int>] = []
        for r in long {
            let bpm = r.bpm.sorted()
            guard Double(bpm[bpm.count / 2]) >= restingHR + minRiseBpm else { continue }
            // Gravity steps between consecutive readings at most 2 s apart, inside the span.
            var lo = 0, hi = grav.count
            while lo < hi { let mid = (lo + hi) / 2; if grav[mid].ts < r.start { lo = mid + 1 } else { hi = mid } }
            var steps = 0, still = 0
            var i = lo + 1
            while i < grav.count && grav[i].ts <= r.end {
                let a = grav[i - 1], b = grav[i]
                if a.ts >= r.start, b.ts - a.ts <= 2 {
                    steps += 1
                    let dx = b.x - a.x, dy = b.y - a.y, dz = b.z - a.z
                    if (dx * dx + dy * dy + dz * dz).squareRoot() < SleepStager.gravityStillThresholdG { still += 1 }
                }
                i += 1
            }
            let seconds = Double(r.end - r.start)
            guard Double(steps) >= minGravityCoverage * seconds,
                  Double(still) >= minStillShare * Double(steps) else { continue }
            spans.append(r.start...r.end)
        }
        return spans
    }
}
