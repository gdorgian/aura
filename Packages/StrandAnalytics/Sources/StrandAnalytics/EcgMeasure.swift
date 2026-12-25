import Foundation

// MARK: - Measurements from one single-lead ECG strip
//
// Input: a WHOOP MG reading, 100 samples a second in microvolts, taken between the wrist and a finger of
// the other hand, about 30 s long, possibly in segments where packets went missing. Every step is a
// textbook method; the accuracy each measurement reaches on public, expert-annotated ECG data made to look
// like an MG strip is checked by `Tools/EcgCheck` and shown in the app beside the number.
//
//   1. Baseline: two median filters (200 ms, then 600 ms) estimate the wander, which is subtracted.
//   2. Beats: Pan-Tompkins (derivative, squared, 150 ms moving window) with an adaptive threshold, a
//      250 ms refractory period and a search back at half threshold when a beat looks missed. The R peak
//      is then placed on the trace itself, at the dominant polarity, so a reversed lead still measures.
//   3. Rhythm: RR intervals; a beat more than 20 % off the median of its neighbours is called irregular
//      and kept out of HRV (RMSSD, SDNN, pNN50 over normal-to-normal pairs only).
//   4. Median beat: the beats that correlate with the first median (r >= 0.9) are averaged; averaging is
//      what makes the small P and T waves measurable on a wrist lead.
//   5. Intervals on the median beat (experimental): QRS onset and end by slope, P onset by slope before
//      the P peak, T end by the tangent at the T wave's steepest fall; QTc by Fridericia.
//
// Hard limits: 100 Hz gives about 10 ms of resolution, one lead gives no axis, the strap's own filter and
// scale are unverified. Nothing here is a diagnosis, and nothing names a rhythm.

public struct EcgMeasurements: Equatable, Sendable {
    /// R peaks as sample indices on the joined trace (gaps removed).
    public let beatIndices: [Int]
    /// RR intervals in milliseconds, within segments only (never across a gap).
    public let rrMs: [Double]
    /// Whether each RR was within 20 % of the median of its neighbours.
    public let rrNormal: [Bool]
    public let heartRate: Double?
    public let rmssdMs: Double?
    public let sdnnMs: Double?
    public let pnn50: Double?
    /// RR intervals more than 20 % off their neighbours.
    public let irregularBeats: Int
    /// The dominant deflection points down (other wrist, or reversed contact).
    public let inverted: Bool
    public let medianBeat: MedianBeat?
    public let intervals: Intervals?

    public struct MedianBeat: Equatable, Sendable {
        /// Microvolts at 100 Hz, R up.
        public let samples: [Double]
        /// Index of the R peak in `samples`.
        public let rIndex: Int
        public let beatsAveraged: Int
        /// Median correlation of the averaged beats with the result, 0 to 1.
        public let consistency: Double
    }

    public struct Intervals: Equatable, Sendable {
        public let prMs: Double?
        public let qrsMs: Double?
        public let qtMs: Double?
        /// QT corrected by Fridericia: QT / RR^(1/3), RR in seconds.
        public let qtcMs: Double?
    }
}

public enum EcgMeasure {
    public static let sampleRate = 100.0

    /// Fewer beats than this and nothing beyond the beat list is reported.
    static let minBeatsForRhythm = 8
    /// Fewer regular beats than this and no median beat or interval is reported.
    static let minBeatsForMedian = 8

    /// The WHOOP MG's live stream behaves like a first-order high-pass at about this cutoff: measured on one
    /// wearer (2026-10-08) by passing Apple Watch strips taken right after strap readings through such a
    /// filter until they matched. An unvalidated figure. It deepens the dip after the R wave and flattens
    /// P and T, so the interval path undoes it before measuring; beats and HRV do not need that.
    public static let mgHighPassHz = 1.5

    public static func measure(segments: [[Int16]], sampleRate: Double = sampleRate,
                               compensateHighPassHz: Double? = mgHighPassHz) -> EcgMeasurements {
        measure(segments: segments.map { $0.map(Double.init) }, sampleRate: sampleRate,
                compensateHighPassHz: compensateHighPassHz)
    }

    public static func measure(segments: [[Double]], sampleRate fs: Double = sampleRate,
                               compensateHighPassHz: Double? = nil) -> EcgMeasurements {
        var cleaned: [[Double]] = []
        var shaped: [[Double]] = []
        var peaksPerSegment: [[Int]] = []
        var polarityVotes: [Double] = []
        // Every segment keeps its place, so beat indices line up with the trace; one too short to read
        // (under 2 s) just has no beats.
        for raw in segments {
            let x = removeBaseline(raw, fs: fs)
            let peaks = raw.count >= Int(fs * 2) ? detectBeats(x, fs: fs) : []
            cleaned.append(x)
            shaped.append(compensateHighPassHz.map { removeBaseline(undoHighPass(raw, cutoffHz: $0, fs: fs), fs: fs) } ?? x)
            peaksPerSegment.append(peaks)
            polarityVotes += peaks.map { x[$0] }
        }
        // Dominant polarity: the median R value's sign. Peaks were found on |slope|, so they sit on the
        // biggest deflection either way.
        let inverted = (polarityVotes.sorted().middle ?? 0) < 0

        var beatIndices: [Int] = []
        var rr: [Double] = []
        var offset = 0
        var beats: [(segment: Int, index: Int)] = []
        for (s, peaks) in peaksPerSegment.enumerated() {
            let x = cleaned[s]
            let refined = peaks.map { refinePeak(x, at: $0, inverted: inverted, fs: fs) }
            let unique = dedupe(refined, minGap: Int(0.25 * fs))
            beatIndices += unique.map { $0 + offset }
            beats += unique.map { (s, $0) }
            for i in unique.indices.dropFirst() { rr.append(Double(unique[i] - unique[i - 1]) / fs * 1000) }
            offset += x.count
        }

        let normal = classifyRR(rr)
        let irregular = normal.filter { !$0 }.count
        var hr: Double?
        var rmssd: Double?
        var sdnn: Double?
        var pnn50: Double?
        if beatIndices.count >= minBeatsForRhythm, !rr.isEmpty {
            let nn = zip(rr, normal).filter(\.1).map(\.0)
            let basis = nn.count >= rr.count / 2 ? nn : rr
            hr = 60_000 / mean(basis)
            // Too many irregular beats and HRV says more about missed or extra beats than about the heart.
            if nn.count >= 6, Double(irregular) <= 0.2 * Double(rr.count) {
                sdnn = standardDeviation(nn)
                var diffs: [Double] = []
                for i in rr.indices.dropFirst() where normal[i] && normal[i - 1] { diffs.append(rr[i] - rr[i - 1]) }
                if diffs.count >= 5 {
                    rmssd = sqrt(mean(diffs.map { $0 * $0 }))
                    pnn50 = Double(diffs.filter { abs($0) > 50 }.count) / Double(diffs.count)
                }
            }
        }

        let median = medianBeat(cleaned: shaped, beats: beats, rr: rr, normal: normal, inverted: inverted, fs: fs)
        let intervals = median.flatMap { intervalsOn($0, meanRRms: hr.map { 60_000 / $0 }, fs: fs) }
        return EcgMeasurements(beatIndices: beatIndices, rrMs: rr, rrNormal: normal, heartRate: hr, rmssdMs: rmssd,
                               sdnnMs: sdnn, pnn50: pnn50, irregularBeats: irregular, inverted: inverted,
                               medianBeat: median, intervals: intervals)
    }

    // MARK: Baseline

    static func removeBaseline(_ x: [Double], fs: Double) -> [Double] {
        let first = medianFilter(x, window: oddWindow(0.2 * fs))
        let wander = medianFilter(first, window: oddWindow(0.6 * fs))
        return zip(x, wander).map { $0 - $1 }
    }

    private static func oddWindow(_ n: Double) -> Int { max(3, Int(n.rounded()) | 1) }

    static func medianFilter(_ x: [Double], window w: Int) -> [Double] {
        guard x.count > 1 else { return x }
        let h = w / 2
        var out = [Double](repeating: 0, count: x.count)
        var buf: [Double] = []
        buf.reserveCapacity(w)
        for i in x.indices {
            let lo = max(0, i - h), hi = min(x.count - 1, i + h)
            buf.removeAll(keepingCapacity: true)
            buf.append(contentsOf: x[lo...hi])
            buf.sort()
            out[i] = buf[buf.count / 2]
        }
        return out
    }

    /// Invert a first-order high-pass at `cutoffHz`, leaking at 0.05 Hz (the usual diagnostic lower corner)
    /// so the inverse cannot drift.
    static func undoHighPass(_ y: [Double], cutoffHz: Double, fs: Double) -> [Double] {
        guard y.count > 1 else { return y }
        let rc = 1 / (2 * Double.pi * cutoffHz), a = rc / (rc + 1 / fs)
        let leak = exp(-2 * Double.pi * 0.05 / fs)
        var x = [Double](repeating: 0, count: y.count)
        for k in 1..<y.count { x[k] = leak * x[k - 1] + (y[k] - a * y[k - 1]) / a }
        return x
    }

    // MARK: Beats (Pan-Tompkins)

    static func detectBeats(_ x: [Double], fs: Double) -> [Int] {
        let n = x.count
        guard n > Int(fs) else { return [] }
        // Band-limit: a 5-point moving average keeps QRS energy and drops some noise at 100 Hz.
        let smooth = movingAverage(x, window: 3)
        // Five-point derivative, squared.
        var energy = [Double](repeating: 0, count: n)
        for i in 2..<(n - 2) {
            let d = (2 * smooth[i + 2] + smooth[i + 1] - smooth[i - 1] - 2 * smooth[i - 2]) / 8
            energy[i] = d * d
        }
        let integrated = movingAverage(energy, window: Int(0.15 * fs))

        // Candidate peaks: local maxima of the integrated signal, at least 200 ms apart.
        var candidates: [Int] = []
        let minGap = Int(0.2 * fs)
        for i in 1..<(n - 1) where integrated[i] > integrated[i - 1] && integrated[i] >= integrated[i + 1] {
            if let last = candidates.last, i - last < minGap {
                if integrated[i] > integrated[last] { candidates[candidates.count - 1] = i }
            } else {
                candidates.append(i)
            }
        }
        guard !candidates.isEmpty else { return [] }

        // Initialise the levels from the first two seconds.
        let head = integrated.prefix(Int(2 * fs))
        var signalLevel = (head.max() ?? 0) * 0.5
        var noiseLevel = mean(Array(head)) * 0.5
        var threshold = noiseLevel + 0.25 * (signalLevel - noiseLevel)
        var beats: [Int] = []
        var rrAverage: Double?
        let refractory = Int(0.25 * fs)

        func accept(_ i: Int) {
            if let last = beats.last {
                let rr = Double(i - last)
                rrAverage = rrAverage.map { 0.875 * $0 + 0.125 * rr } ?? rr
            }
            beats.append(i)
            signalLevel = 0.125 * integrated[i] + 0.875 * signalLevel
        }

        for c in candidates {
            if let last = beats.last, c - last < refractory { continue }
            // Search back: a gap well over the average RR suggests a missed beat between.
            if let last = beats.last, let avg = rrAverage, Double(c - last) > 1.66 * avg {
                let between = candidates.filter { $0 > last + refractory && $0 < c - refractory }
                if let best = between.max(by: { integrated[$0] < integrated[$1] }),
                   integrated[best] > threshold * 0.5 {
                    accept(best)
                }
            }
            if integrated[c] > threshold {
                accept(c)
            } else {
                noiseLevel = 0.125 * integrated[c] + 0.875 * noiseLevel
            }
            threshold = noiseLevel + 0.25 * (signalLevel - noiseLevel)
        }
        return beats
    }

    /// The R peak on the trace near an integrated-energy peak, which lags the QRS by part of its window.
    static func refinePeak(_ x: [Double], at i: Int, inverted: Bool, fs: Double) -> Int {
        let lo = max(0, i - Int(0.15 * fs)), hi = min(x.count - 1, i + Int(0.05 * fs))
        guard lo <= hi else { return i }
        let sign: Double = inverted ? -1 : 1
        return (lo...hi).max { sign * x[$0] < sign * x[$1] } ?? i
    }

    private static func dedupe(_ peaks: [Int], minGap: Int) -> [Int] {
        var out: [Int] = []
        for p in peaks.sorted() {
            if let last = out.last, p - last < minGap { continue }
            out.append(p)
        }
        return out
    }

    // MARK: Rhythm

    /// Each RR is normal when within 20 % of the median of the five around it.
    static func classifyRR(_ rr: [Double]) -> [Bool] {
        rr.indices.map { i in
            let lo = max(0, i - 2), hi = min(rr.count - 1, i + 2)
            let local = Array(rr[lo...hi]).sorted()
            guard let m = local.middle, m > 0 else { return true }
            return abs(rr[i] - m) / m <= 0.2
        }
    }

    // MARK: Median beat

    static let beatBefore = 0.4    // s before R: room for the P wave and the level before it
    static let beatAfter = 0.6     // s after R: room for the T wave's end

    static func medianBeat(cleaned: [[Double]], beats: [(segment: Int, index: Int)], rr: [Double],
                           normal: [Bool], inverted: Bool, fs: Double) -> EcgMeasurements.MedianBeat? {
        let pre = Int(beatBefore * fs), post = Int(beatAfter * fs)
        let sign: Double = inverted ? -1 : 1
        var windows: [[Double]] = []
        for b in beats {
            let x = cleaned[b.segment]
            guard b.index - pre >= 0, b.index + post < x.count else { continue }
            windows.append(x[(b.index - pre)...(b.index + post)].map { $0 * sign })
        }
        guard windows.count >= minBeatsForMedian else { return nil }
        // Beats are compared on their own core (250 ms before R to 450 ms after); the wider window also
        // holds parts of the neighbours, which move with the heart rate.
        let core = (pre - Int(0.25 * fs))...(pre + Int(0.45 * fs))
        let first = pointwiseMedian(windows)
        let correlations = windows.map { correlation(Array($0[core]), Array(first[core])) }
        let kept = zip(windows, correlations).filter { $0.1 >= 0.9 }.map(\.0)
        guard kept.count >= minBeatsForMedian else { return nil }
        let result = pointwiseMedian(kept)
        let consistency = kept.map { correlation(Array($0[core]), Array(result[core])) }.sorted().middle ?? 0
        return .init(samples: result, rIndex: pre, beatsAveraged: kept.count, consistency: consistency)
    }

    private static func pointwiseMedian(_ windows: [[Double]]) -> [Double] {
        guard let n = windows.first?.count else { return [] }
        return (0..<n).map { i in windows.map { $0[i] }.sorted().middle ?? 0 }
    }

    // MARK: Intervals (experimental)

    /// Fiducial points on the median beat, searched on a 4x linear upsample. The upsample only places a
    /// crossing between samples; it adds no information the 100 Hz trace does not carry.
    ///
    /// The isoelectric level is the PR segment (just before the QRS). The QRS starts and ends where the
    /// slope falls below `qrsSlopeFraction` of its peak for 20 ms. The P wave is the biggest bump 60 to
    /// 300 ms before the QRS; it starts where it rises above `pOnsetFraction` of its height. The T wave is
    /// the biggest deflection after the QRS; it ends where the tangent at its steepest fall meets the
    /// isoelectric level.
    static let qrsSlopeFraction = 0.06
    static let pOnsetFraction = 0.12

    static func intervalsOn(_ beat: EcgMeasurements.MedianBeat, meanRRms: Double?, fs: Double)
        -> EcgMeasurements.Intervals? {
        let up = 4
        let z = upsample(beat.samples, by: up)
        let r = beat.rIndex * up
        let ufs = fs * Double(up)
        func n(_ seconds: Double) -> Int { Int(seconds * ufs) }
        func ms(_ samples: Double) -> Double { samples / ufs * 1000 }
        guard r > n(0.3), r < z.count - n(0.3) else { return nil }
        let slope = derivative(z)
        let maxSlope = (max(0, r - n(0.08))...min(z.count - 1, r + n(0.08))).map { abs(slope[$0]) }.max() ?? 0
        guard maxSlope > 0 else { return nil }
        let flat = qrsSlopeFraction * maxSlope
        let hold = n(0.02)

        var onset: Int?
        var i = r
        while i > max(hold, r - n(0.12)) {
            if (i - hold...i).allSatisfy({ abs(slope[$0]) < flat }) { onset = i; break }
            i -= 1
        }
        var end: Int?
        i = r
        while i < min(z.count - hold - 1, r + n(0.14)) {
            if (i...i + hold).allSatisfy({ abs(slope[$0]) < flat }) { end = i; break }
            i += 1
        }
        guard let qOn = onset, let jPoint = end else { return nil }
        let qrs = ms(Double(jPoint - qOn))
        let isoWindow = Array(z[max(0, qOn - n(0.03))...max(0, qOn - n(0.005))]).sorted()
        let iso = isoWindow[isoWindow.count / 2]
        let rHeight = z[r] - iso

        // P wave.
        var pr: Double?
        let pLo = max(0, qOn - n(0.30)), pHi = max(0, qOn - n(0.06))
        if pHi > pLo, let pPeak = (pLo...pHi).max(by: { z[$0] < z[$1] }), z[pPeak] - iso > 0.02 * rHeight {
            let level = iso + pOnsetFraction * (z[pPeak] - iso)
            let floor = max(0, qOn - n(0.36))
            var k = pPeak
            while k > floor, z[k] > level { k -= 1 }
            if k > floor { pr = ms(Double(qOn - k)) }
        }

        // T wave.
        var qt: Double?
        let rrSamples = (meanRRms ?? 1000) / 1000 * ufs
        let tLo = min(z.count - 1, jPoint + n(0.06))
        let tHi = min(z.count - 2, r + Int(min(0.62 * rrSamples, Double(n(0.55)))))
        if tHi > tLo {
            let tPeak = (tLo...tHi).max { abs(z[$0] - iso) < abs(z[$1] - iso) } ?? tLo
            let up = z[tPeak] >= iso
            let fallEnd = min(z.count - 2, tPeak + n(0.15))
            if fallEnd > tPeak,
               let steep = (tPeak...fallEnd).max(by: { (up ? -slope[$0] : slope[$0]) < (up ? -slope[$1] : slope[$1]) }),
               (up ? slope[steep] < 0 : slope[steep] > 0) {
                let crossing = Double(steep) + (iso - z[steep]) / slope[steep]
                if crossing > Double(tPeak), crossing < Double(z.count) {
                    qt = ms(crossing - Double(qOn))
                }
            }
        }
        var qtc: Double?
        if let qt, let rrMs = meanRRms, rrMs > 0 { qtc = qt / cbrt(rrMs / 1000) }
        return .init(prMs: pr, qrsMs: qrs, qtMs: qt, qtcMs: qtc)
    }

    // MARK: Helpers

    static func movingAverage(_ x: [Double], window: Int) -> [Double] {
        let w = max(1, window)
        var out = [Double](repeating: 0, count: x.count)
        var sum = 0.0
        for i in x.indices {
            sum += x[i]
            if i >= w { sum -= x[i - w] }
            out[i] = sum / Double(min(i + 1, w))
        }
        // Centre it, so a peak is not shifted by half the window.
        let shift = w / 2
        return (0..<x.count).map { out[min(x.count - 1, $0 + shift)] }
    }

    private static func upsample(_ x: [Double], by k: Int) -> [Double] {
        guard x.count > 1 else { return x }
        var out: [Double] = []
        out.reserveCapacity((x.count - 1) * k + 1)
        for i in 0..<(x.count - 1) {
            for j in 0..<k { out.append(x[i] + (x[i + 1] - x[i]) * Double(j) / Double(k)) }
        }
        out.append(x[x.count - 1])
        return out
    }

    private static func derivative(_ x: [Double]) -> [Double] {
        guard x.count > 2 else { return [Double](repeating: 0, count: x.count) }
        return x.indices.map { i in
            let a = x[max(0, i - 1)], b = x[min(x.count - 1, i + 1)]
            return (b - a) / 2
        }
    }

    static func mean(_ x: [Double]) -> Double { x.isEmpty ? 0 : x.reduce(0, +) / Double(x.count) }

    private static func standardDeviation(_ x: [Double]) -> Double {
        let m = mean(x)
        return sqrt(x.map { ($0 - m) * ($0 - m) }.reduce(0, +) / Double(max(1, x.count - 1)))
    }

    private static func correlation(_ a: [Double], _ b: [Double]) -> Double {
        let ma = mean(a), mb = mean(b)
        var num = 0.0, da = 0.0, db = 0.0
        for i in a.indices {
            num += (a[i] - ma) * (b[i] - mb)
            da += (a[i] - ma) * (a[i] - ma)
            db += (b[i] - mb) * (b[i] - mb)
        }
        return da > 0 && db > 0 ? num / sqrt(da * db) : 0
    }
}

private extension Array where Element == Double {
    var middle: Double? { isEmpty ? nil : self[count / 2] }
}
