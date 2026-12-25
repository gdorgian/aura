import Foundation

/// A night corrected by hand: in bed, fell asleep, woke up, out of bed, and the stage minutes between
/// falling asleep and waking. The result is an ordinary stage timeline, so every reader of `stagesJSON`
/// (the Sleep page, the sleep score, need and debt, Recovery, the charts) reads the corrected night
/// without a change of its own.
///
/// Rule: light + deep + REM + awake = woke up − fell asleep. Awake here is only the time awake inside
/// that window; the time before falling asleep and after waking comes from the four times.
public enum SleepNightEdit {

    /// Stage minutes in `[from, to]` of a timeline. Light, deep and REM are the staged minutes; awake is
    /// the rest of the window, so the four always sum to the window (time with no stage counts as awake).
    public static func minutes(in segments: [StageSegment], from: Int, to: Int) -> SleepStageTotals.Minutes {
        var m = SleepStageTotals.Minutes()
        for s in segments {
            let a = max(s.start, from), b = min(s.end, to)
            guard b > a else { continue }
            let mins = Double(b - a) / 60
            switch s.stage {
            case "light": m.light += mins
            case "deep": m.deep += mins
            case "rem": m.rem += mins
            default: continue
            }
        }
        m.awake = max(0, Double(max(0, to - from)) / 60 - m.asleep)
        return m
    }

    /// The first and last staged sleep of a timeline, or nil when it holds no sleep.
    public static func sleepBounds(_ segments: [StageSegment]) -> (fellAsleep: Int, wokeUp: Int)? {
        let sleep = segments.filter { $0.stage == "light" || $0.stage == "deep" || $0.stage == "rem" }
        guard let a = sleep.map(\.start).min(), let b = sleep.map(\.end).max(), b > a else { return nil }
        return (a, b)
    }

    /// The corrected timeline. `template` (the measured or re-staged night) gives the order of the stages
    /// inside the asleep window; each stage's pieces are stretched so its total meets `target`. A stage the
    /// template lacks is added as one block. Awake inside the window is `window − (light + deep + REM)` and
    /// always sits between two pieces of sleep, so the first and last sleep are exactly `fellAsleep` and
    /// `wokeUp`. Nil when the times are out of order or no sleep is left.
    public static func timeline(template: [StageSegment], inBed: Int, fellAsleep: Int, wokeUp: Int,
                                outOfBed: Int, target: SleepStageTotals.Minutes) -> [StageSegment]? {
        guard inBed <= fellAsleep, fellAsleep < wokeUp, wokeUp <= outOfBed else { return nil }
        let window = Double(wokeUp - fellAsleep)
        var want: [String: Double] = ["light": max(0, target.light) * 60, "deep": max(0, target.deep) * 60,
                                      "rem": max(0, target.rem) * 60]
        let sleepTotal = want.values.reduce(0, +)
        guard sleepTotal > 0 else { return nil }
        // Sleep never runs past the window; awake takes what is left.
        if sleepTotal > window { want = want.mapValues { $0 * window / sleepTotal } }
        want["wake"] = max(0, window - want.values.reduce(0, +))

        // The template inside the window, in order, same stages joined.
        var pieces: [(stage: String, sec: Double)] = []
        for s in template.sorted(by: { $0.start < $1.start }) {
            let a = max(s.start, fellAsleep), b = min(s.end, wokeUp)
            guard b > a else { continue }
            let stage = ["light", "deep", "rem"].contains(s.stage) ? s.stage : "wake"
            if pieces.last?.stage == stage { pieces[pieces.count - 1].sec += Double(b - a) }
            else { pieces.append((stage, Double(b - a))) }
        }
        var have: [String: Double] = [:]
        for p in pieces { have[p.stage, default: 0] += p.sec }
        pieces = pieces.compactMap { p in
            guard let h = have[p.stage], h > 0, let w = want[p.stage], w > 0 else { return nil }
            return (p.stage, p.sec * w / h)
        }
        for stage in ["light", "deep", "rem"] where (have[stage] ?? 0) == 0 && (want[stage] ?? 0) > 0 {
            pieces.append((stage, want[stage]!))
        }
        // Awake at either edge moves inside, so the night starts and ends asleep.
        var edgeWake = 0.0
        while let first = pieces.first, first.stage == "wake" { edgeWake += first.sec; pieces.removeFirst() }
        while let last = pieces.last, last.stage == "wake" { edgeWake += last.sec; pieces.removeLast() }
        if (have["wake"] ?? 0) == 0 { edgeWake += want["wake"] ?? 0 }
        if edgeWake > 0 {
            if let i = pieces.indices.dropFirst().first(where: { pieces[$0].stage == "wake" }) {
                pieces[i].sec += edgeWake
            } else if pieces.count >= 2 {
                pieces.insert(("wake", edgeWake), at: 1)
            } else if let only = pieces.first {
                pieces = [(only.stage, only.sec / 2), ("wake", edgeWake), (only.stage, only.sec / 2)]
            }
        }

        // Lay the pieces end to end from falling asleep; the last one ends exactly at waking.
        var out: [StageSegment] = []
        if fellAsleep > inBed { out.append(StageSegment(start: inBed, end: fellAsleep, stage: "wake")) }
        var cum = 0.0, start = fellAsleep
        for (i, p) in pieces.enumerated() {
            cum += p.sec
            let end = i == pieces.count - 1 ? wokeUp : min(wokeUp, fellAsleep + Int(cum.rounded()))
            guard end > start else { continue }
            if out.last?.stage == p.stage, out.last?.end == start { out[out.count - 1].end = end }
            else { out.append(StageSegment(start: start, end: end, stage: p.stage)) }
            start = end
        }
        if outOfBed > wokeUp { out.append(StageSegment(start: wokeUp, end: outOfBed, stage: "wake")) }
        return out
    }
}
