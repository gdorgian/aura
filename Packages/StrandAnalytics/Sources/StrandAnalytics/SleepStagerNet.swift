import Foundation
import WhoopProtocol

// SleepStagerNet.swift — a small trained sleep stage model, run BESIDE `SleepStagerV2`, never instead of it.
//
// Port of an Apache-2.0 TypeScript model (credits and licence texts: docs/aura/NOTICE-sleep-stage-net.md).
// Thirty-second epochs from three per-second signals: heart rate, the strap's gravity-removed wrist motion
// (`GravitySample.dynAccel`, WHOOP 5/MG `dynamic_acceleration@41`) and R-R intervals. Every feature is
// relative to the night itself (heart rate against its median of the hour either side, motion against the
// night's median and ranks, beat measures against their own night median and MAD). Three one-hidden-layer
// networks (16 ReLU units) give wake / light / deep / REM log-probabilities; their mean is tempered against
// the class prior and smoothed by a four-state HMM (forward-backward). Wake epochs are the ones most likely
// awake, as many as the night's summed wake probability; the others take their most likely sleep stage.
//
// STATUS: instrumentation only (CONTRIBUTING.md "validate against the artifact"). The trained weights ship as
// `Resources/SleepStagerNetModel.json`, unchanged from the source. Nothing reads this stager's output for
// a score, recovery or sleep need. WHOOP 4.0 has no `dynAccel`, so its nights are not staged here.
//
// The port follows the source line for line, including JavaScript's edge behaviour (round-half-up,
// NaN-propagating max/min, out-of-range reads as NaN), because its parity fixture checks every feature,
// every posterior and every label at 1e-6 (`SleepStagerNetTests`).

public enum SleepStagerNet {

    public static let epochSeconds = 30
    static let minValidSeconds = 10
    static let minCoverage = 0.8

    // MARK: - Public API

    /// One second of input. `rr` holds the beat intervals (ms) stamped in this second, in arrival order.
    public struct Sample: Equatable {
        public let t: Int
        public let hr: Double?
        public let rr: [Double]
        public let motion: Double?
        public init(t: Int, hr: Double?, rr: [Double] = [], motion: Double?) {
            self.t = t; self.hr = hr; self.rr = rr; self.motion = motion
        }
    }

    /// A sleep period, `offset` inclusive (the last second inside it).
    public struct Span: Equatable {
        public let onset: Int
        public let offset: Int
        public init(onset: Int, offset: Int) { self.onset = onset; self.offset = offset }
    }

    public enum Failure: String, Error, Equatable {
        case noSleep = "no-sleep"
        case missingSignal = "missing-signal"
        case lowCoverage = "low-coverage"
        case noModel = "no-model"
    }

    public struct Night: Equatable {
        /// Scored epochs only, oldest first: (epoch start, stage).
        public let epochs: [Epoch]
        /// Share of the epochs inside the spans that carried heart rate and motion.
        public let coverage: Double
        public struct Epoch: Equatable {
            public let t: Int
            public let stage: String
        }
        public func seconds(_ stage: String) -> Int {
            epochs.reduce(0) { $0 + ($1.stage == stage ? SleepStagerNet.epochSeconds : 0) }
        }
        /// Consecutive equal epochs joined into segments. An unscored epoch ends a segment.
        public var segments: [StageSegment] {
            var out: [StageSegment] = []
            for e in epochs {
                if let last = out.last, last.stage == e.stage, last.end == e.t {
                    out[out.count - 1].end = e.t + SleepStagerNet.epochSeconds
                } else {
                    out.append(StageSegment(start: e.t, end: e.t + SleepStagerNet.epochSeconds, stage: e.stage))
                }
            }
            return out
        }
    }

    /// Stage the night inside `spans`. The model's own entry point.
    public static func classify(_ samples: [Sample], spans: [Span]) -> Result<Night, Failure> {
        guard let model = model else { return .failure(.noModel) }
        return stageNight(samples, spans: spans, model: model)
    }

    /// Stage an Aura session `[start, end)` from the streams `SleepStagerV2` receives. Motion is the strap's
    /// own `dynAccel`; a night whose gravity rows carry none (WHOOP 4.0, or rows banked before the column)
    /// fails with `.missingSignal`. Rows outside the window are ignored.
    public static func stageSession(start: Int, end: Int, grav: [GravitySample], hr: [HRSample],
                                    rr: [RRInterval]) -> Result<Night, Failure> {
        guard end - start >= epochSeconds else { return .failure(.noSleep) }
        let samples = perSecond(start: start, end: end, grav: grav, hr: hr, rr: rr)
        return classify(samples, spans: [Span(onset: start, offset: end - 1)])
    }

    /// Fold the three streams into one row per second of `[start, end)`.
    static func perSecond(start: Int, end: Int, grav: [GravitySample], hr: [HRSample],
                          rr: [RRInterval]) -> [Sample] {
        var hrAt = [Int: Double](), motionAt = [Int: Double](), rrAt = [Int: [Double]]()
        for h in hr where h.ts >= start && h.ts < end && hrAt[h.ts] == nil { hrAt[h.ts] = Double(h.bpm) }
        for g in grav where g.ts >= start && g.ts < end && motionAt[g.ts] == nil {
            if let d = g.dynAccel { motionAt[g.ts] = d }
        }
        for r in rr where r.ts >= start && r.ts < end { rrAt[r.ts, default: []].append(Double(r.rrMs)) }
        let seconds = Set(hrAt.keys).union(motionAt.keys).union(rrAt.keys).sorted()
        return seconds.map { Sample(t: $0, hr: hrAt[$0], rr: rrAt[$0] ?? [], motion: motionAt[$0]) }
    }

    // MARK: - Shadow line (Experimental toggle, instrumentation only)

    /// One strap-log line comparing this model with `SleepStagerV2` on a finished night, or nil when the night
    /// has too little `dynAccel` (WHOOP 4.0, old rows) or is older than `maxAgeSec` (a full-history rescore
    /// must not stage thousands of past nights). Each night is staged at most once per input: the result is
    /// remembered by window and in-window row counts. Read by nothing but the log.
    public static func shadowLine(day: String, start: Int, end: Int, grav: [GravitySample], hr: [HRSample],
                                  rr: [RRInterval], now: Int, maxAgeSec: Int = 3 * 86_400) -> String? {
        guard end - start >= 3_600, now - end <= maxAgeSec else { return nil }
        let inWindow = { (t: Int) in t >= start && t < end }
        let dynCount = grav.reduce(0) { $0 + (inWindow($1.ts) && $1.dynAccel != nil ? 1 : 0) }
        guard Double(dynCount) >= 0.5 * Double(end - start) else { return nil }
        let key = "\(start)-\(end)-\(dynCount)-\(hr.reduce(0) { $0 + (inWindow($1.ts) ? 1 : 0) })-\(rr.reduce(0) { $0 + (inWindow($1.ts) ? 1 : 0) })"
        shadowLock.lock()
        let cached = shadowCache[key]
        shadowLock.unlock()
        if let cached { return cached }
        let v2 = SleepStagerV2.stageSession(start: start, end: end, grav: grav, hr: hr, rr: rr, resp: [])
        let line: String
        switch stageSession(start: start, end: end, grav: grav, hr: hr, rr: rr) {
        case .failure(let e):
            line = "sleepNet(shadow): day=\(day) start=\(start) end=\(end) failed=\(e.rawValue)"
        case .success(let night):
            var same = 0
            var v2Sec = [String: Int]()
            for e in night.epochs {
                let v = v2.first { $0.start <= e.t + 15 && e.t + 15 < $0.end }?.stage ?? "wake"
                v2Sec[v, default: 0] += epochSeconds
                if v == e.stage { same += 1 }
            }
            let mins = { (stage: String, sec: Int) in "\(stage)=\(sec / 60)" }
            let net = ["wake", "light", "deep", "rem"].map { mins($0, night.seconds($0)) }.joined(separator: " ")
            let old = ["wake", "light", "deep", "rem"].map { mins($0, v2Sec[$0] ?? 0) }.joined(separator: " ")
            let agree = night.epochs.isEmpty ? 0 : Int((100 * Double(same) / Double(night.epochs.count)).rounded())
            line = "sleepNet(shadow): day=\(day) start=\(start) end=\(end) coverage=\(Int((night.coverage * 100).rounded()))% "
                + "net[\(net)] v2[\(old)] agree=\(agree)%"
        }
        shadowLock.lock()
        if shadowCache.count >= 64 { shadowCache.removeAll() }
        shadowCache[key] = line
        shadowLock.unlock()
        return line
    }

    private static let shadowLock = NSLock()
    nonisolated(unsafe) private static var shadowCache: [String: String] = [:]

    // MARK: - Model

    struct Net: Decodable, Sendable {
        let hidden: [[Double]]
        let hiddenBias: [Double]
        let output: [[Double]]
        let outputBias: [Double]
    }

    struct Network: Decodable, Sendable {
        let features: [String]
        let beatsFrom: Int
        let priorPower: [Double]
        let mean: [Double]
        let scale: [Double]
        let nets: [Net]
    }

    struct Model: Decodable, Sendable {
        let classes: [String]
        let weightUnit: Double
        let inputCap: Double
        let temper: Double
        let wakeShare: Double
        let prior: [Double]
        let transition: [[Double]]
        let night: Network
    }

    /// Loaded on first use, so a build that never stages with this model never reads the file.
    static let model: Model? = {
        guard let url = Bundle.module.url(forResource: "SleepStagerNetModel", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Model.self, from: data)
    }()

    // MARK: - JavaScript number semantics

    /// `Math.round`: halves go up.
    @inline(__always) static func jsRound(_ x: Double) -> Double { (x + 0.5).rounded(.down) }
    /// `Math.max` / `Math.min` of two: NaN if either is NaN.
    @inline(__always) static func jsMax(_ a: Double, _ b: Double) -> Double { a.isNaN || b.isNaN ? .nan : (a > b ? a : b) }
    @inline(__always) static func jsMin(_ a: Double, _ b: Double) -> Double { a.isNaN || b.isNaN ? .nan : (a < b ? a : b) }
    @inline(__always) static func at(_ v: [Double], _ k: Int) -> Double { k >= 0 && k < v.count ? v[k] : .nan }

    // MARK: - Windows over epochs (half width w: epochs k - w ... k + w)

    static func bounds(_ k: Int, _ count: Int, _ w: Int) -> (low: Int, high: Int) {
        (max(k - w, 0), min(k + w, count - 1) + 1)
    }

    static func nanSeries(_ n: Int) -> [Double] { [Double](repeating: .nan, count: n) }

    static func seriesMedian<C: Collection>(_ values: C) -> Double where C.Element == Double {
        let s = values.filter { $0.isFinite }.sorted()
        let n = s.count
        if n == 0 { return .nan }
        let mid = n >> 1
        return n % 2 == 1 ? s[mid] : (s[mid - 1] + s[mid]) / 2
    }

    static func windowSum(_ values: [Double], _ w: Int) -> [Double] {
        let count = values.count
        var sums = [Double](repeating: 0, count: count + 1)
        for k in 0..<count { sums[k + 1] = sums[k] + values[k] }
        return (0..<count).map { k in let b = bounds(k, count, w); return sums[b.high] - sums[b.low] }
    }

    static func windowMean(_ values: [Double], _ w: Int) -> [Double] {
        let n = windowSum(values.map { $0.isFinite ? 1 : 0 }, w)
        let total = windowSum(values.map { $0.isFinite ? $0 : 0 }, w)
        return zip(total, n).map { $1 > 0 ? $0 / $1 : .nan }
    }

    static func windowSd(_ values: [Double], _ w: Int) -> [Double] {
        var sum = 0.0, n = 0
        for v in values where v.isFinite { sum += v; n += 1 }
        if n == 0 { return nanSeries(values.count) }
        let centred = values.map { $0 - sum / Double(n) }
        let mean = windowMean(centred, w)
        let square = windowMean(centred.map { $0 * $0 }, w)
        return zip(square, mean).map { s, m in
            let variance = s - m * m
            return variance < 1e-12 ? 0 : variance.squareRoot()
        }
    }

    static func windowMax(_ values: [Double], _ w: Int) -> [Double] {
        (0..<values.count).map { k in
            let b = bounds(k, values.count, w)
            var best = -Double.infinity
            for i in b.low..<b.high where values[i] > best { best = values[i] }
            return best.isFinite ? best : .nan
        }
    }

    static func windowMin(_ values: [Double], _ w: Int) -> [Double] {
        windowMax(values.map { -$0 }, w).map { -$0 }
    }

    static func windowMedian(_ values: [Double], _ w: Int) -> [Double] {
        (0..<values.count).map { k in
            let b = bounds(k, values.count, w)
            return seriesMedian(values[b.low..<b.high])
        }
    }

    /// The share of the finite values below each value, equal values counting half; rounded to 1e-9 first.
    static func ranks(_ values: [Double]) -> [Double] {
        let rounded = values.map { jsRound($0 * 1e9) / 1e9 }
        let sorted = rounded.filter { $0.isFinite }.sorted()
        func below(_ v: Double, _ orEqual: Bool) -> Int {
            var low = 0, high = sorted.count
            while low < high {
                let mid = (low + high) >> 1
                let m = sorted[mid]
                if m < v || (orEqual && m == v) { low = mid + 1 } else { high = mid }
            }
            return low
        }
        return rounded.map { v in
            v.isFinite ? Double(below(v, false) + below(v, true)) / Double(2 * sorted.count) : .nan
        }
    }

    // MARK: - Epoch series

    struct EpochSeries {
        var hr: [Double]
        var spread: [Double]
        var motion: [Double]
    }

    static func isValidHr(_ hr: Double?) -> Bool {
        guard let hr else { return false }
        return hr >= 25 && hr <= 230
    }

    /// Sorted by time, one row per second (the first of equal times).
    static func sortedUnique(_ samples: [Sample]) -> [Sample] {
        var ordered = true
        for i in samples.indices.dropFirst() where samples[i].t <= samples[i - 1].t { ordered = false; break }
        if ordered { return samples }
        let sorted = samples.enumerated().sorted { $0.element.t != $1.element.t ? $0.element.t < $1.element.t : $0.offset < $1.offset }
        var out: [Sample] = []
        for (_, s) in sorted where out.last?.t != s.t { out.append(s) }
        return out
    }

    static func lowerBound(_ rows: [Sample], _ t: Int) -> Int {
        var lo = 0, hi = rows.count
        while lo < hi {
            let mid = (lo + hi) >> 1
            if rows[mid].t < t { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    static func epochSeries(_ rows: [Sample], start: Int, epochs: Int) -> EpochSeries {
        var hrSum = [Double](repeating: 0, count: epochs), hrSquare = hrSum, hrN = hrSum, motSum = hrSum, motN = hrSum
        let end = start + epochs * epochSeconds
        var i = lowerBound(rows, start)
        while i < rows.count, rows[i].t < end {
            let r = rows[i]
            let k = (r.t - start) / epochSeconds
            if isValidHr(r.hr), let hr = r.hr {
                hrSum[k] += hr; hrSquare[k] += hr * hr; hrN[k] += 1
            }
            if let m = r.motion, m.isFinite, m >= 0 { motSum[k] += m; motN[k] += 1 }
            i += 1
        }
        func mean(_ sum: [Double], _ n: [Double]) -> [Double] {
            zip(sum, n).map { $1 >= Double(minValidSeconds) ? $0 / $1 : .nan }
        }
        let hr = mean(hrSum, hrN)
        let spread = hr.indices.map { k -> Double in
            hr[k].isNaN ? .nan : max(hrSquare[k] / hrN[k] - hr[k] * hr[k], 0).squareRoot()
        }
        return EpochSeries(hr: hr, spread: spread, motion: mean(motSum, motN))
    }

    static func hasSignal(_ s: EpochSeries) -> Bool {
        s.hr.contains { $0.isFinite } && s.motion.contains { $0.isFinite }
    }

    // MARK: - Heart rate, motion and clock features

    typealias Columns = [String: [Double]]

    static func since(_ values: [Double], _ limit: Double, backwards: Bool) -> [Double] {
        let count = values.count
        var out = [Double](repeating: 0, count: count)
        var run = 0
        for i in 0..<count {
            let k = backwards ? count - 1 - i : i
            run = values[k] > limit ? 0 : min(run + 1, 120)
            out[k] = log(1 + Double(run))
        }
        return out
    }

    static func heartRateFeatures(_ s: EpochSeries, into out: inout Columns) {
        let hr = s.hr
        let base = windowMedian(hr, 120)
        let delta = zip(hr, base).map { $0 - $1 }
        let scale = jsMax(1.4826 * seriesMedian(delta.map { abs($0) }), 1)
        let scaled = { (v: [Double]) in v.map { $0 / scale } }
        out["hr_2m"] = scaled(windowMean(delta, 2))
        out["hr_10m"] = scaled(windowMean(delta, 10))
        out["hr_min_5m"] = scaled(zip(windowMin(hr, 5), base).map { $0 - $1 })
        out["hr_max_5m"] = scaled(zip(windowMax(hr, 5), base).map { $0 - $1 })
        func centredAndRanked(_ name: String, _ values: [Double]) {
            let logs = values.map { log($0 + 0.1) }
            let middle = seriesMedian(logs)
            out[name] = logs.map { $0 - middle }
            out[name + "_rank"] = ranks(logs)
        }
        for w in [2, 5, 10, 20] { centredAndRanked("sd_\(w)m", windowSd(hr, w)) }
        let step = hr.indices.map { k in k == 0 ? Double.nan : abs(hr[k] - hr[k - 1]) }
        for w in [5, 10] { centredAndRanked("step_\(w)m", windowMean(step, w)) }
        let logSpread = s.spread.map { log($0 + 0.1) }
        let spreadMiddle = seriesMedian(logSpread)
        let spread = logSpread.map { $0 - spreadMiddle }
        out["spread"] = spread
        out["spread_5m"] = windowMean(spread, 5)
        out["spread_15m"] = windowMean(spread, 15)
        out["level_rank"] = ranks(windowMean(hr, 5))
    }

    static func motionFeatures(_ motion: [Double], into out: inout Columns) {
        let middle = jsMax(seriesMedian(motion), 1e-4)
        let level = motion.map { log($0 / middle + 0.1) }
        let active = motion.map { $0.isFinite ? ($0 > 2 * middle ? 1.0 : 0.0) : .nan }
        out["m_0"] = level
        for w in [1, 2, 5, 10, 20, 60] { out["m_\(w)m"] = windowMean(level, w) }
        out["m_max_3m"] = windowMax(level, 3)
        out["m_max_10m"] = windowMax(level, 10)
        out["active_10m"] = windowMean(active, 10)
        out["active_30m"] = windowMean(active, 30)
        out["quiet_before"] = since(motion, 2 * middle, backwards: false)
        out["still_before"] = since(motion, 6 * middle, backwards: false)
        out["quiet_after"] = since(motion, 2 * middle, backwards: true)
        out["still_after"] = since(motion, 6 * middle, backwards: true)
    }

    static func clockFeatures(_ epochs: Int, into out: inout Columns) {
        let hours = (0..<epochs).map { (Double($0) + 0.5) * Double(epochSeconds) / 3600 }
        out["hours"] = hours.map { min($0, 8) }
        out["hours_start"] = hours.map { min($0, 1.5) }
        out["fraction"] = (0..<epochs).map { (Double($0) + 0.5) / Double(epochs) }
    }

    // MARK: - Beat features

    static let fs = 2.0
    static let spectrumN = 128
    static let spectrumMinValues = 103
    static let epochSteps = 60
    static let freqCount = 37
    static let hfFrom = 11
    static let lfTo = 11
    static let vlfTo = 4
    static let minBeatsPerEpoch = 10
    static let minBeatEpochs = 60

    static func frequency(_ index: Int) -> Double { jsRound((0.04 + Double(index) * 0.01) * 100) / 100 }

    struct SpectrumTables {
        let hann: [Double]
        let cos: [Double]
        let sin: [Double]
        let centredSquares: Double
    }

    static let tables: SpectrumTables = {
        var hann = [Double](repeating: 0, count: spectrumN)
        var c = [Double](repeating: 0, count: freqCount * spectrumN), s = c
        let centre = Double(spectrumN - 1) / 2
        var centredSquares = 0.0
        for n in 0..<spectrumN {
            hann[n] = 0.5 - 0.5 * Foundation.cos((2 * Double.pi * Double(n)) / Double(spectrumN - 1))
            centredSquares += (Double(n) - centre) * (Double(n) - centre)
            for f in 0..<freqCount {
                let angle = (2 * Double.pi * frequency(f) * Double(n)) / fs
                c[f * spectrumN + n] = Foundation.cos(angle)
                s[f * spectrumN + n] = Foundation.sin(angle)
            }
        }
        return SpectrumTables(hann: hann, cos: c, sin: s, centredSquares: centredSquares)
    }()

    struct BeatList {
        var second: [Int] = []
        var rr: [Double] = []
    }

    static func beatList(_ rows: [Sample], start: Int, epochs: Int) -> BeatList {
        var out = BeatList()
        let end = start + epochs * epochSeconds
        var i = lowerBound(rows, start)
        while i < rows.count, rows[i].t < end {
            for x in rows[i].rr where x.isFinite && x > 0 {
                out.second.append(rows[i].t - start)
                out.rr.append(x)
            }
            i += 1
        }
        return out
    }

    static func inRrRange(_ x: Double) -> Bool { x >= 300 && x <= 2000 }

    /// A beat is normal when it is within 16 bpm of the median of the 7 around it; it is accepted when it
    /// and the 2 on either side are normal.
    static func cleanRrRelative(_ rr: [Double]) -> [Bool] {
        let n = rr.count
        var normal = [Bool](repeating: false, count: n)
        var near = [Double](repeating: 0, count: 7)
        for i in 0..<n {
            let x = rr[i]
            if !inRrRange(x) { continue }
            var count = 0
            for j in max(0, i - 3)...min(n - 1, i + 3) where inRrRange(rr[j]) { near[count] = rr[j]; count += 1 }
            if count < 4 { continue }
            let sorted = near[0..<count].sorted()
            let mid = count >> 1
            let median = count % 2 == 1 ? sorted[mid] : (sorted[mid - 1] + sorted[mid]) / 2
            normal[i] = abs(60_000 / x - 60_000 / median) <= 16
        }
        var accepted = [Bool](repeating: false, count: n)
        if n > 4 {
            for i in 2..<(n - 2) { accepted[i] = (i - 2...i + 2).allSatisfy { normal[$0] } }
        }
        return accepted
    }

    static func placeBeats(_ beats: BeatList) -> (times: [Double], joined: [Bool]) {
        var times = [Double](repeating: 0, count: beats.rr.count)
        var joined = [Bool](repeating: false, count: beats.rr.count)
        var before = -Double.infinity
        for i in beats.rr.indices {
            let second = Double(beats.second[i])
            let t = before + beats.rr[i] / 1000
            let fits = t >= second - 1 && t <= second + 2
            before = fits ? t : max(second + 0.5, before + 0.001)
            joined[i] = fits
            times[i] = before
        }
        return (times, joined)
    }

    static func tachogram(_ times: [Double], _ rr: [Double], _ accepted: [Bool], steps: Int) -> [Double] {
        var t: [Double] = [], v: [Double] = []
        for i in rr.indices where accepted[i] { t.append(times[i]); v.append(rr[i]) }
        var out = nanSeries(steps)
        if t.count < minBeatsPerEpoch { return out }
        var next = 0
        for i in 0..<steps {
            let q = (Double(i) + 0.5) / fs
            while next < t.count && t[next] < q { next += 1 }
            if next == 0 || next >= t.count { continue }
            let t0 = t[next - 1], t1 = t[next]
            if t1 - t0 > 4 { continue }
            let v0 = v[next - 1]
            out[i] = v0 + ((v[next] - v0) * (q - t0)) / (t1 - t0)
        }
        return out
    }

    struct Spectra {
        var hf, lf, lfhf, vlf, peak, entropy, breath: [Double]
        init(_ n: Int) {
            hf = nanSeries(n); lf = hf; lfhf = hf; vlf = hf; peak = hf; entropy = hf; breath = hf
        }
    }

    static func spectra(_ series: [Double], epochs: Int) -> Spectra {
        var out = Spectra(epochs)
        let tab = tables
        let n = spectrumN
        let centre = Double(n - 1) / 2
        var piece = [Double](repeating: 0, count: n)
        var power = [Double](repeating: 0, count: freqCount)
        for k in 0..<epochs {
            let end = k * epochSteps + epochSteps / 2 + n / 2
            var count = 0
            var sum = 0.0
            for i in 0..<n {
                let v = at(series, end - n + i)
                piece[i] = v
                if v.isNaN { continue }
                count += 1
                sum += v
            }
            if count < spectrumMinValues { continue }
            let mean = sum / Double(count)
            var slope = 0.0
            for i in 0..<n {
                let d = piece[i].isNaN ? 0 : piece[i] - mean
                piece[i] = d
                slope += (Double(i) - centre) * d
            }
            slope /= tab.centredSquares
            for i in 0..<n { piece[i] = (piece[i] - slope * (Double(i) - centre)) * tab.hann[i] }
            for f in 0..<freqCount {
                var re = 0.0, im = 0.0
                let j = f * n
                for m in 0..<n {
                    re += piece[m] * tab.cos[j + m]
                    im += piece[m] * tab.sin[j + m]
                }
                power[f] = re * re + im * im
            }
            summarise(power, &out, k)
        }
        return out
    }

    static func summarise(_ power: [Double], _ out: inout Spectra, _ k: Int) {
        var lf = 0.0, vlf = 0.0, hf = 0.0, total = 0.0
        var top = hfFrom
        var best = -1.0
        var breath = [Double](repeating: 0, count: freqCount)
        for f in 0..<freqCount {
            let p = power[f]
            if f < lfTo {
                lf += p
                if f < vlfTo { vlf += p }
                continue
            }
            hf += p
            let fr = frequency(f)
            let b = p * (fr * fr)
            breath[f] = b
            total += b
            if b > best { best = b; top = f }
        }
        total += 1e-9
        var near = 0.0, entropy = 0.0
        for f in hfFrom..<freqCount {
            let b = breath[f]
            if abs(f - top) <= 2 { near += b }
            let share = b / total + 1e-12
            entropy -= share * log(share)
        }
        let logHf = log(hf + 1), logLf = log(lf + 1)
        out.hf[k] = logHf
        out.lf[k] = logLf
        out.lfhf[k] = logLf - logHf
        out.vlf[k] = log(vlf + 1) - log(lf + hf + 1)
        out.peak[k] = near / total
        out.entropy[k] = entropy
        out.breath[k] = frequency(top)
    }

    /// The beat measures of every epoch before they are referenced to the night; nil without beats.
    static func beatMeasures(_ beats: BeatList, epochs: Int) -> Columns? {
        if beats.rr.isEmpty { return nil }
        let accepted = cleanRrRelative(beats.rr)
        let (times, joined) = placeBeats(beats)
        let spectrum = spectra(tachogram(times, beats.rr, accepted, steps: epochs * epochSteps), epochs: epochs)
        var n = [Double](repeating: 0, count: epochs), sum = n, square = n, pairs = n, diff = n
        for i in beats.rr.indices {
            let rr = beats.rr[i]
            let k = Int((times[i] / Double(epochSeconds)).rounded(.down))
            if !accepted[i] || k < 0 || k >= epochs { continue }
            n[k] += 1; sum[k] += rr; square[k] += rr * rr
            if i == 0 || !accepted[i - 1] || !joined[i] { continue }
            pairs[k] += 1
            let d = rr - beats.rr[i - 1]
            diff[k] += d * d
        }
        var out = Columns()
        let named: [(String, [Double])] = [("hf", spectrum.hf), ("lf", spectrum.lf), ("lfhf", spectrum.lfhf),
                                           ("vlf", spectrum.vlf), ("peak", spectrum.peak), ("entropy", spectrum.entropy)]
        for (name, column) in named {
            for w in [2, 5, 15] { out["\(name)_\(w)m"] = windowMean(column, w) }
        }
        for w in [2, 5] { out["breath_\(w)m"] = windowMedian(spectrum.breath, w) }
        for w in [2, 5, 10] { out["breath_sd_\(w)m"] = windowSd(spectrum.breath, w).map { log($0 + 0.005) } }
        for w in [2, 5] {
            let need = Double(minBeatsPerEpoch * (2 * w + 1))
            let beatsIn = windowSum(n, w), pairsIn = windowSum(pairs, w)
            let sums = windowSum(sum, w), squares = windowSum(square, w), diffs = windowSum(diff, w)
            let mean = (0..<epochs).map { beatsIn[$0] >= need ? sums[$0] / beatsIn[$0] : .nan }
            let sdnn = (0..<epochs).map { k -> Double in
                let m = mean[k]
                return m.isNaN ? .nan : log(max(squares[k] / beatsIn[k] - m * m, 0).squareRoot() + 1)
            }
            let rmssd = (0..<epochs).map { pairsIn[$0] >= need ? log((diffs[$0] / pairsIn[$0]).squareRoot() + 1) : .nan }
            out["sdnn_\(w)m"] = sdnn
            out["rmssd_\(w)m"] = rmssd
            out["ratio_\(w)m"] = zip(sdnn, rmssd).map { $0 - $1 }
            out["rr_\(w)m"] = mean
        }
        return out
    }

    /// Each measure against its own median and MAD over the epochs that have all of them; nil if too few.
    static func beatFeatures(_ measures: Columns?, epochs: Int) -> Columns? {
        guard let measures else { return nil }
        var complete = [Bool](repeating: true, count: epochs)
        for column in measures.values {
            for k in 0..<epochs where !column[k].isFinite { complete[k] = false }
        }
        if complete.filter({ $0 }).count < minBeatEpochs { return nil }
        var out = Columns()
        for (name, column) in measures {
            let kept = (0..<epochs).map { complete[$0] ? column[$0] : .nan }
            let middle = seriesMedian(kept)
            let spread = jsMax(1.4826 * seriesMedian(kept.map { abs($0 - middle) }), 1e-3)
            out[name] = kept.map { jsMin(jsMax(($0 - middle) / spread, -5), 5) }
        }
        return out
    }

    // MARK: - Features, network, smoothing

    struct Features {
        var rows: [[Double]]
        var scored: [Bool]
    }

    static func stageFeatures(_ rows: [Sample], series: EpochSeries, start: Int, names: [String]) -> Features {
        let epochs = series.hr.count
        var columns = Columns()
        heartRateFeatures(series, into: &columns)
        motionFeatures(series.motion, into: &columns)
        clockFeatures(epochs, into: &columns)
        let beats = beatFeatures(beatMeasures(beatList(rows, start: start, epochs: epochs), epochs: epochs), epochs: epochs)
        for (name, column) in beats ?? [:] { columns[name] = column }
        let missing = nanSeries(epochs)
        let ordered = names.map { columns[$0] ?? missing }
        let out = (0..<epochs).map { k in ordered.map { $0[k] } }
        let scored = (0..<epochs).map { series.hr[$0].isFinite && series.motion[$0].isFinite }
        return Features(rows: out, scored: scored)
    }

    static func networkInput(_ net: Network, _ row: [Double], cap: Double) -> [Double] {
        let count = net.features.count
        var input = [Double](repeating: 0, count: count + 2)
        for f in 0..<count {
            let z = (row[f] - net.mean[f]) / net.scale[f]
            input[f] = z.isFinite ? min(max(z, -cap), cap) : 0
        }
        input[count] = 1
        input[count + 1] = row[net.beatsFrom].isFinite ? 1 : 0
        return input
    }

    static func weighted(_ weights: [Double], _ input: [Double], _ bias: Double, _ unit: Double) -> Double {
        var sum = bias
        for i in weights.indices { sum += weights[i] * input[i] }
        return sum * unit
    }

    static func emission(_ model: Model, _ row: [Double], scored: Bool) -> [Double] {
        if !scored { return [1, 1, 1, 1] }
        let network = model.night
        let input = networkInput(network, row, cap: model.inputCap)
        var total = [Double](repeating: 0, count: 4)
        for net in network.nets {
            let hidden = net.hidden.indices.map { h in max(weighted(net.hidden[h], input, net.hiddenBias[h], model.weightUnit), 0) }
            let logits = net.output.indices.map { c in weighted(net.output[c], hidden, net.outputBias[c], model.weightUnit) }
            let top = logits.max()!
            var sum = 0.0
            for v in logits { sum += exp(v - top) }
            for c in 0..<4 { total[c] += logits[c] - top - log(sum) }
        }
        let e = (0..<4).map { c in
            model.temper * (total[c] / Double(network.nets.count) - network.priorPower[c] * log(model.prior[c]))
        }
        let top = e.max()!
        return e.map { exp($0 - top) }
    }

    static func normalize(_ v: [Double]) -> [Double] {
        var sum = 0.0
        for x in v { sum += x }
        return v.map { $0 / sum }
    }

    static func forwardBackward(_ em: [[Double]], prior: [Double], transition: [[Double]]) -> [[Double]] {
        var alpha: [[Double]] = []
        alpha.reserveCapacity(em.count)
        for k in em.indices {
            let pred: [Double]
            if k == 0 {
                pred = prior
            } else {
                let prev = alpha[k - 1]
                pred = (0..<4).map { j in
                    var acc = 0.0
                    for i in 0..<4 { acc += prev[i] * transition[i][j] }
                    return acc
                }
            }
            alpha.append(normalize((0..<4).map { pred[$0] * em[k][$0] }))
        }
        var beta = [[Double]](repeating: [1, 1, 1, 1], count: em.count)
        if em.count >= 2 {
            for k in stride(from: em.count - 2, through: 0, by: -1) {
                let next = em[k + 1], after = beta[k + 1]
                beta[k] = normalize(transition.map { row in
                    var acc = 0.0
                    for j in 0..<4 { acc += row[j] * next[j] * after[j] }
                    return acc
                })
            }
        }
        return alpha.indices.map { k in normalize((0..<4).map { alpha[k][$0] * beta[k][$0] }) }
    }

    /// The features and smoothed probabilities behind the stages, for the parity tests.
    static func trace(_ samples: [Sample], onset: Int, epochs: Int, model: Model) -> (features: [[Double]], scored: [Bool], posterior: [[Double]])? {
        let rows = sortedUnique(samples)
        let series = epochSeries(rows, start: onset, epochs: epochs)
        if !hasSignal(series) { return nil }
        let f = stageFeatures(rows, series: series, start: onset, names: model.night.features)
        let em = f.rows.indices.map { emission(model, f.rows[$0], scored: f.scored[$0]) }
        return (f.rows, f.scored, forwardBackward(em, prior: model.prior, transition: model.transition))
    }

    static func stageNight(_ samples: [Sample], spans: [Span], model: Model) -> Result<Night, Failure> {
        let sorted = spans.sorted { $0.onset < $1.onset }
        guard let first = sorted.first, let last = sorted.last else { return .failure(.noSleep) }
        let onset = first.onset
        let count = Int((Double(last.offset + 1 - onset) / Double(epochSeconds)).rounded(.down))
        if count <= 0 { return .failure(.noSleep) }
        guard let tr = trace(samples, onset: onset, epochs: count, model: model) else { return .failure(.missingSignal) }
        let inside = { (t: Int) in sorted.contains { t >= $0.onset && t + epochSeconds <= $0.offset + 1 } }
        var picked: [Int] = []
        var expected = 0
        for k in 0..<count where inside(onset + k * epochSeconds) {
            expected += 1
            if tr.scored[k] { picked.append(k) }
        }
        if expected == 0 { return .failure(.noSleep) }
        let coverage = Double(picked.count) / Double(expected)
        if coverage < minCoverage { return .failure(.lowCoverage) }
        let posterior = tr.posterior
        var expectedWake = 0.0
        for k in picked { expectedWake += posterior[k][0] }
        let awakeCount = Int(jsRound(model.wakeShare * expectedWake))
        let awake = Set(picked.sorted { a, b in
            posterior[a][0] != posterior[b][0] ? posterior[a][0] > posterior[b][0] : a < b
        }.prefix(awakeCount))
        let epochs = picked.map { k -> Night.Epoch in
            let stage: String
            if awake.contains(k) {
                stage = model.classes[0]
            } else {
                var best = 1
                for c in 2...3 where posterior[k][c] > posterior[k][best] { best = c }
                stage = model.classes[best]
            }
            return Night.Epoch(t: onset + k * epochSeconds, stage: stage)
        }
        return .success(Night(epochs: epochs, coverage: coverage))
    }
}
