import Foundation
import WhoopProtocol

// AlarmWake.swift — after an alarm the wearer heard, they are awake until the wrist is clearly still again.
//
// THE PROBLEM. After an alarm many people stay in bed: scrolling the phone in the other hand, or dozing while
// it rings. The strap wrist barely moves and the pulse sits near its sleeping level, so the stager calls it
// light sleep or REM, and the strap's own state often still says "asleep". On the test mornings this put
// 30–60 minutes of lying awake into the night as sleep.
//
// THE SIGNAL. The strap wrist is not dead still while awake in bed: small movements keep its dynamic
// acceleration up. Measured as the 90th percentile over 10-minute windows, sleep sat at 0.007–0.008 g and
// scrolling or dozing through a ring at 0.011–0.024 g. Before an alarm the same level is not enough (late REM
// can move as much), which is why the rule only starts at a ring.
//
// THE RULE. From the first ring inside the night, every sleep epoch is awake until the wrist settles: two
// windows in a row (10 minutes each, stepped 5 minutes) under the night's own sleep level × `settleFactor`
// (never under `floorG`). From the settle point on the stager's labels stand. Dozing through a ringing alarm
// counts as awake. It only turns sleep into wake, only between the ring and the
// night's end, and a night without enough sleep before the ring to measure its level is left unchanged.
//
// A wrist that never settles before the night's end leaves the night unchanged too. Over 33 strap-alarm
// mornings (8 Nov to 10 Dec 2026) that case was most often morning sleep a little above the night's level
// (p90 0.011–0.013 g against a bar of 0.009 g, the strap's own state "asleep", pulse at or under the night's
// sleeping median), or a tail too short for two windows. Wake to the end there called up to 116 minutes of
// that sleep awake, and after `NightTimesMix` (which calls the span up to its own later waking light sleep)
// it only erased REM. The mornings that do settle keep the rule.
//
// Pure and deterministic, no I/O. Fitted on three mornings; an approximation from wrist motion, not
// polysomnography, and not medical advice.

public enum AlarmWake {
    public static let windowS = 600
    public static let stepS = 300
    /// The settle bar: this many times the night's own sleeping wrist level.
    public static let settleFactor = 1.0
    /// The bar never goes under this, so a dead-still night does not need a near-zero wrist to settle.
    public static let floorG = 0.008
    /// Quiet windows in a row that count as asleep again.
    public static let settleWindows = 2
    /// Sleep windows before the ring needed to measure the night's level.
    public static let minLevelWindows = 6
    /// A window needs this many motion samples (about a third of its seconds) to be read at all.
    public static let minSamples = windowS / 3

    /// `rings`: unix seconds of alarm rings the wearer heard (strap buzz or phone ring). Only the first one
    /// inside `(start, end)` counts; later rings and snoozes belong to the same wake.
    public static func apply(_ stages: [StageSegment], start: Int, end: Int, grav: [GravitySample],
                             rings: [Int]) -> [StageSegment] {
        guard let span = wakeSpan(stages, start: start, end: end, grav: grav, rings: rings) else { return stages }
        return relabelSleepAsWake(stages, from: span.start, to: span.end)
    }

    /// The span `apply` scores awake, from the ring to the settle point; nil when it changes nothing. The same
    /// on the stages before or after `apply`: the night's level is read before the ring, which `apply` leaves.
    public static func wakeSpan(_ stages: [StageSegment], start: Int, end: Int, grav: [GravitySample],
                                rings: [Int]) -> (start: Int, end: Int)? {
        guard let ring = rings.filter({ $0 > start && $0 < end }).min(), !stages.isEmpty else { return nil }
        let motion = grav.compactMap { g in g.dynAccel.map { (ts: g.ts, g: $0) } }.sorted { $0.ts < $1.ts }
        guard let level = sleepLevel(stages, start: start, ring: ring, motion: motion) else { return nil }
        let bar = max(level * settleFactor, floorG)
        guard let settle = settleTime(from: ring, end: end, bar: bar, motion: motion), settle > ring else { return nil }
        return (ring, settle)
    }

    /// The night's sleeping wrist level: the median p90 of the windows before the ring that sit in sleep.
    static func sleepLevel(_ stages: [StageSegment], start: Int, ring: Int,
                           motion: [(ts: Int, g: Double)]) -> Double? {
        var levels: [Double] = []
        var t = start
        while t + windowS <= ring {
            let mid = t + windowS / 2
            let asleep = stages.first { $0.start <= mid && mid < $0.end }.map { $0.stage != "wake" } ?? false
            if asleep, let p = p90(motion, from: t, to: t + windowS) { levels.append(p) }
            t += stepS
        }
        guard levels.count >= minLevelWindows else { return nil }
        return median(levels)
    }

    /// The start of the first run of `settleWindows` quiet windows after the ring; nil when it never settles.
    static func settleTime(from ring: Int, end: Int, bar: Double, motion: [(ts: Int, g: Double)]) -> Int? {
        var run = 0
        var runStart = ring
        var t = ring
        while t + windowS <= end {
            if let p = p90(motion, from: t, to: t + windowS), p < bar {
                if run == 0 { runStart = t }
                run += 1
                if run >= settleWindows { return runStart }
            } else {
                run = 0
            }
            t += stepS
        }
        return nil
    }

    /// 90th percentile of the motion samples in `[from, to)`, linear between ranks; nil when too sparse.
    static func p90(_ motion: [(ts: Int, g: Double)], from: Int, to: Int) -> Double? {
        let lo = lowerBound(motion, from)
        let hi = lowerBound(motion, to)
        guard hi - lo >= minSamples else { return nil }
        let values = motion[lo..<hi].map(\.g).sorted()
        let rank = 0.9 * Double(values.count - 1)
        let below = Int(rank.rounded(.down))
        let above = min(below + 1, values.count - 1)
        return values[below] + (values[above] - values[below]) * (rank - Double(below))
    }

    private static func lowerBound(_ motion: [(ts: Int, g: Double)], _ ts: Int) -> Int {
        var lo = 0, hi = motion.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if motion[mid].ts < ts { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    private static func median(_ values: [Double]) -> Double {
        let s = values.sorted()
        return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
    }

    /// Every sleep stage inside `[from, to)` becomes wake; segments are split at the edges, neighbours merged.
    static func relabelSleepAsWake(_ stages: [StageSegment], from: Int, to: Int) -> [StageSegment] {
        var out: [StageSegment] = []
        func push(_ s: StageSegment) {
            guard s.end > s.start else { return }
            if let last = out.last, last.stage == s.stage, last.end == s.start {
                out[out.count - 1].end = s.end
            } else {
                out.append(s)
            }
        }
        for s in stages {
            guard s.stage != "wake", s.end > from, s.start < to else { push(s); continue }
            push(StageSegment(start: s.start, end: max(s.start, from), stage: s.stage))
            push(StageSegment(start: max(s.start, from), end: min(s.end, to), stage: "wake"))
            push(StageSegment(start: min(s.end, to), end: s.end, stage: s.stage))
        }
        return out
    }
}
