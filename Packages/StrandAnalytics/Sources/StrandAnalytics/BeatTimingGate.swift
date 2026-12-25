import Foundation
import WhoopProtocol

/// Beat-timing noise check for a night's R-R (OpenHoop `beatTiming.ts`, Apache-2.0, ported by Aura).
///
/// Independent timing error makes successive differences alternate: their lag-1 autocorrelation is -0.5
/// when the error sits in the intervals and -2/3 when it sits in the beat times, whatever its size. Slow
/// breathing at a low heart rate can give the same value, but breathing shows as a line in the spectrum of
/// the intervals, where timing error is flat. A 5-minute tile is noise only when the beats of BOTH cleaning
/// rules (the 200 ms step rule and the relative 16 bpm rule) say so. A tile that cannot be judged counts
/// as good. The night is noise when it has at least `minTiles` tiles and more than half of them are noise.
///
/// INSTRUMENTATION ONLY. The thresholds come from OpenHoop's simulation. Replayed on one wearer's 42 WHOOP 5.0
/// nights (2 Nov-13 Dec 2026) it held none: at most 5.4 % of a night's tiles read as noise (median 0.8 %),
/// against the 50 % line. White jitter added to the same beat times held 0 of 42 nights at 10 ms, 30-32 at
/// 20 ms and 41 at 30-40 ms, then 0 again at 60-80 ms, where so many beats are cut that no tile can be
/// judged. With no real noisy night to check it against, it only writes the `hrv beatTiming` trace line and,
/// under Lab › "Shadow checks", one `hrvGate(shadow):` strap-log line (`shadowLine`). It never changes the
/// value (CONTRIBUTING.md, derived-signal rule).
public enum BeatTimingGate {
    public static let tileSeconds = 300
    static let segment = 64
    static let minSegments = 4
    public static let minTiles = 6
    public static let maxAcf1 = -0.35
    public static let minPeakRatio = 4.0
    static let bandFrom = 0.1
    static let maxSilenceSeconds = 2
    static let maxFilledShare = 0.2
    static let stepBridge = 2
    static let relativeBridge = 5

    static let rrMinMs = 300.0
    static let rrMaxMs = 2000.0
    static let rrMaxStepMs = 200.0
    static let artefactBpm = 16.0
    static let medianSpan = 7
    static let normalNeighbours = 2
    static let medianMinValues = 4

    public struct Verdict: Equatable, Sendable {
        public let acf1: Double
        public let peakRatio: Double
        public let noisy: Bool
    }

    /// Consecutive beats. A beat that is not kept was dropped and is filled in by interpolation, for the
    /// spectrum only.
    struct Run: Equatable {
        var rr: [Double] = []
        var kept: [Bool] = []
    }

    private struct RunBuilder {
        let bridge: Int
        var runs: [Run] = []
        var run = Run()
        var dropped = 0

        init(bridge: Int) { self.bridge = bridge }

        var last: Double? { run.rr.last }

        mutating func add(_ x: Double) {
            if let last {
                for i in stride(from: 1, through: dropped, by: 1) {
                    run.rr.append(last + (x - last) * Double(i) / Double(dropped + 1))
                    run.kept.append(false)
                }
            }
            dropped = 0
            run.rr.append(x)
            run.kept.append(true)
        }

        mutating func drop() {
            dropped += 1
            if dropped > bridge { close() }
        }

        mutating func close() {
            if run.rr.count > 2 { runs.append(run) }
            run = Run()
            dropped = 0
        }
    }

    static func inRange(_ x: Double) -> Bool { x >= rrMinMs && x <= rrMaxMs }

    /// The beats the step rule scores: a beat 200 ms or more from the last one is left out.
    static func stepRuns(_ rr: [Double]) -> [Run] {
        var b = RunBuilder(bridge: stepBridge)
        for x in rr {
            if inRange(x), b.last.map({ abs(x - $0) < rrMaxStepMs }) ?? true { b.add(x) } else { b.drop() }
        }
        b.close()
        return b.runs
    }

    /// The beats the relative cleaning scores.
    static func relativeRuns(_ rr: [Double]) -> [Run] {
        let accepted = relativeAccepted(rr)
        var b = RunBuilder(bridge: relativeBridge)
        for (i, x) in rr.enumerated() {
            if accepted[i] { b.add(x) } else { b.drop() }
        }
        b.close()
        return b.runs
    }

    /// A beat is normal when it is within 16 bpm of the median of the 7 around it; it is accepted only when
    /// the 2 before and the 2 after are normal too.
    static func relativeAccepted(_ rr: [Double]) -> [Bool] {
        let n = rr.count
        let half = (medianSpan - 1) / 2
        var normal = [Bool](repeating: false, count: n)
        for i in 0..<n where inRange(rr[i]) {
            var near: [Double] = []
            for j in max(0, i - half)...min(n - 1, i + half) where inRange(rr[j]) { near.append(rr[j]) }
            guard near.count >= medianMinValues else { continue }
            near.sort()
            let mid = near.count / 2
            let median = near.count % 2 == 1 ? near[mid] : (near[mid - 1] + near[mid]) / 2
            normal[i] = abs(60_000 / rr[i] - 60_000 / median) <= artefactBpm
        }
        var accepted = [Bool](repeating: false, count: n)
        if n > 2 * normalNeighbours {
            for i in normalNeighbours..<(n - normalNeighbours) {
                accepted[i] = (i - normalNeighbours...i + normalNeighbours).allSatisfy { normal[$0] }
            }
        }
        return accepted
    }

    static func differenceAcf1(_ runs: [Run]) -> Double? {
        var series: [Double?] = []
        var sum = 0.0
        var count = 0
        for run in runs {
            series.append(nil)
            for i in 1..<run.rr.count {
                guard run.kept[i], run.kept[i - 1] else { series.append(nil); continue }
                let d = run.rr[i] - run.rr[i - 1]
                series.append(d)
                sum += d
                count += 1
            }
        }
        guard count > 0 else { return nil }
        let mean = sum / Double(count)
        var variance = 0.0
        var covariance = 0.0
        var prev: Double?
        for raw in series {
            let d = raw.map { $0 - mean }
            if let d {
                variance += d * d
                if let prev { covariance += d * prev }
            }
            prev = d
        }
        return variance > 0 ? covariance / variance : nil
    }

    private static let window: [Double] = (0..<segment).map { 0.5 - 0.5 * cos(2 * .pi * Double($0) / Double(segment)) }
    private static let cosTable: [Double] = (0..<segment).map { cos(2 * .pi * Double($0) / Double(segment)) }
    private static let sinTable: [Double] = (0..<segment).map { sin(2 * .pi * Double($0) / Double(segment)) }
    private static let firstBin = Int((bandFrom * Double(segment)).rounded(.up))
    private static let lastBin = segment / 2

    private static func addSegment(_ run: [Double], from: Int, power: inout [Double]) {
        let n = segment
        let centre = Double(n - 1) / 2
        var mean = 0.0
        for i in 0..<n { mean += run[from + i] / Double(n) }
        var slope = 0.0
        var spread = 0.0
        for i in 0..<n {
            slope += (Double(i) - centre) * run[from + i]
            spread += (Double(i) - centre) * (Double(i) - centre)
        }
        slope /= spread
        let x = (0..<n).map { window[$0] * (run[from + $0] - mean - slope * (Double($0) - centre)) }
        for k in firstBin...lastBin {
            var re = 0.0
            var im = 0.0
            for i in 0..<n {
                re += x[i] * cosTable[(k * i) % n]
                im += x[i] * sinTable[(k * i) % n]
            }
            power[k] += re * re + im * im
        }
    }

    static func peakToMedian(_ runs: [Run]) -> Double? {
        var power = [Double](repeating: 0, count: lastBin + 1)
        var segments = 0
        for run in runs {
            var from = 0
            while from + segment <= run.rr.count {
                addSegment(run.rr, from: from, power: &power)
                segments += 1
                from += segment / 2
            }
        }
        guard segments >= minSegments else { return nil }
        let band = power[firstBin...].sorted()
        let middle = band[band.count >> 1]
        let peak = band[band.count - 1]
        return middle > 0 ? peak / middle : nil
    }

    static func filledShare(_ runs: [Run]) -> Double {
        let total = runs.reduce(0) { $0 + $1.kept.count }
        let filled = runs.reduce(0) { $0 + $1.kept.filter { !$0 }.count }
        return total > 0 ? Double(filled) / Double(total) : 1
    }

    static func judge(_ runs: [Run]) -> Verdict? {
        guard filledShare(runs) <= maxFilledShare,
              let acf1 = differenceAcf1(runs),
              let peak = peakToMedian(runs) else { return nil }
        return Verdict(acf1: acf1, peakRatio: peak, noisy: acf1 < maxAcf1 && peak < minPeakRatio)
    }

    /// A tile's beats split where the stream falls silent for more than 2 s. `rr` must be ts-sorted.
    static func stretches(_ rr: [RRInterval]) -> [[Double]] {
        var out: [[Double]] = []
        var last = Int.min
        for beat in rr {
            if out.isEmpty || beat.ts - last > maxSilenceSeconds { out.append([]) }
            out[out.count - 1].append(Double(beat.rrMs))
            last = beat.ts
        }
        return out
    }

    /// The two verdicts for one tile, step rule first. nil = that rule could not judge the tile.
    public static func judgeTile(_ rr: [RRInterval]) -> (step: Verdict?, relative: Verdict?) {
        let parts = stretches(rr)
        return (judge(parts.flatMap(stepRuns)), judge(parts.flatMap(relativeRuns)))
    }

    public static func tileIsNoisy(_ rr: [RRInterval]) -> Bool {
        let v = judgeTile(rr)
        return v.step?.noisy == true && v.relative?.noisy == true
    }

    /// A session's tiles: the beats of each 5-minute window that gives `SleepStager.sessionHrvWindows` a
    /// value (the same `[t, t + 300)` buckets, final one closed on `end`, at least `HRVAnalyzer.minBeats`
    /// clean beats). `rr` must be ts-sorted, as for `sessionHrvWindows`.
    public static func sessionTiles(start: Int, end: Int, rr: [RRInterval]) -> [[RRInterval]] {
        let seg = rr.filter { $0.ts >= start && $0.ts <= end }
        guard !seg.isEmpty else { return [] }
        var out: [[RRInterval]] = []
        var t = start
        var i = 0
        repeat {
            let isFinal = t + tileSeconds >= end
            var j = i
            while j < seg.count && (isFinal || seg[j].ts < t + tileSeconds) { j += 1 }
            let bucket = Array(seg[i..<j])
            i = j
            if HRVAnalyzer.cleanRRGapAware(bucket.map { Double($0.rrMs) }).nn.count >= HRVAnalyzer.minBeats {
                out.append(bucket)
            }
            t += tileSeconds
        } while t < end
        return out
    }

    /// Whether the night's successive differences are beat-timing error rather than heart rhythm.
    public static func nightIsNoisy(tiles: [[RRInterval]]) -> Bool {
        nightIsNoisy(tiles: tiles.count, noisy: tiles.filter(tileIsNoisy).count)
    }

    /// The night rule on counts: at least `minTiles` tiles and more than half of them noise.
    public static func nightIsNoisy(tiles: Int, noisy: Int) -> Bool {
        tiles >= minTiles && 2 * noisy > tiles
    }

    // MARK: - Shadow line (Lab toggle, instrumentation only)

    /// The `hrvGate(shadow):` strap-log line for one night's tile counts.
    public static func shadowLine(day: String, start: Int, end: Int, tiles: Int, noisy: Int) -> String {
        let share = tiles == 0 ? 0 : Int((100 * Double(noisy) / Double(tiles)).rounded())
        return "hrvGate(shadow): day=\(day) start=\(start) end=\(end) tiles=\(tiles) noisyTiles=\(noisy) "
            + "noisyShare=\(share)% wouldHold=\(nightIsNoisy(tiles: tiles, noisy: noisy))"
    }

    /// The line for the day's longest night, or nil when that night is under an hour, ended more than
    /// `maxAgeSec` before `now` (a full-history rescore must not judge every past night), or has no tile.
    /// Each night is judged once per input: the line is remembered by window and in-window beat count.
    public static func shadowLine(day: String, sessions: [SleepSession], rr: [RRInterval], now: Int,
                                  maxAgeSec: Int = 3 * 86_400) -> String? {
        guard let night = sessions.max(by: { ($0.end - $0.start) < ($1.end - $1.start) }),
              night.end - night.start >= 3_600, now - night.end <= maxAgeSec else { return nil }
        let seg = rr.filter { $0.ts >= night.start && $0.ts <= night.end }
        let key = "\(night.start)-\(night.end)-\(seg.count)"
        shadowLock.lock()
        let cached = shadowCache[key]
        shadowLock.unlock()
        if let cached { return cached.isEmpty ? nil : cached }
        let tiles = sessionTiles(start: night.start, end: night.end, rr: seg.sortedByTsStable())
        let line = tiles.isEmpty ? nil : shadowLine(day: day, start: night.start, end: night.end,
                                                    tiles: tiles.count, noisy: tiles.filter(tileIsNoisy).count)
        shadowLock.lock()
        if shadowCache.count >= 64 { shadowCache.removeAll() }
        shadowCache[key] = line ?? ""
        shadowLock.unlock()
        return line
    }

    private static let shadowLock = NSLock()
    nonisolated(unsafe) private static var shadowCache: [String: String] = [:]
}
