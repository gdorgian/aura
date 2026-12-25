import Foundation
import WhoopProtocol
import WhoopStore

/// One daytime HRV reading: the calmest clean five minutes of a two-hour stretch awake.
public struct DaytimeHRVReading: Codable, Equatable, Sendable {
    /// Which two-hour stretch of the local day, 0 (00:00–02:00) to 11.
    public let slot: Int
    /// Unix seconds the five minutes began.
    public let start: Int
    /// RMSSD (ms), the measure the night's HRV is shown in.
    public let rmssd: Double
    /// SDNN (ms) through the export's trust gates, the measure Apple Health stores; nil when they refuse it.
    public let sdnn: Double?

    public init(slot: Int, start: Int, rmssd: Double, sdnn: Double?) {
        self.slot = slot; self.start = start; self.rmssd = rmssd; self.sdnn = sdnn
    }
}

/// HRV readings taken during the day, the way a watch takes them: in each two-hour stretch of the local day
/// spent awake, the five minutes with the calmest heart rate among those whose beats are clean and cover
/// the window. They feed the HRV sheet's daytime view and Apple Health only; recovery and every baseline keep
/// using the night. The strap records only part of the day's beats, so many stretches give no reading.
/// Idea from kernstrap/kern-app (`KernDaytimeHrv`); slots here follow the local day, not UTC.
public enum DaytimeHRV {
    static let slotSeconds = 2 * 3_600
    static let windowSeconds = 300
    static let stepSeconds = 60
    /// Share of a window's beats that must survive cleaning: movement shows up as rejected beats.
    static let minCleanFraction = 0.9
    /// Share of the window the clean beats must cover.
    static let minCoverage = 0.8
    /// Above this the wearer is not at rest, and a reading says little.
    static let maxHeartRate = 100.0

    /// One reading per finished two-hour stretch of the local day starting at `dayStart` (unix seconds),
    /// up to `end`. `rr` is sorted by time; `sleep` holds the night's sessions, which are never read here.
    public static func readings(rr: [RRInterval], dayStart: Int, end: Int,
                                sleep: [(start: Int, end: Int)]) -> [DaytimeHRVReading] {
        var out: [DaytimeHRVReading] = []
        var lo = 0
        for slot in 0..<(86_400 / slotSeconds) {
            let s = dayStart + slot * slotSeconds
            guard s + slotSeconds <= end else { break }
            var best: (hr: Double, start: Int, beats: ArraySlice<RRInterval>, rmssd: Double)?
            var w = s
            while w + windowSeconds <= s + slotSeconds {
                defer { w += stepSeconds }
                if sleep.contains(where: { $0.start < w + windowSeconds && $0.end > w }) { continue }
                while lo < rr.count, rr[lo].ts < w { lo += 1 }
                var hi = lo
                while hi < rr.count, rr[hi].ts < w + windowSeconds { hi += 1 }
                let beats = rr[lo..<hi]
                // Most daytime windows hold a fraction of the beats; skip them before cleaning anything.
                guard beats.count >= HRVAnalyzer.minBeats,
                      Double(beats.reduce(0) { $0 + $1.rrMs }) / 1000 >= minCoverage * Double(windowSeconds)
                else { continue }
                let a = HRVAnalyzer.analyze(rawRR: beats.map { Double($0.rrMs) })
                guard let meanNN = a.meanNN, let rmssd = a.rmssd, a.nInput > 0,
                      Double(a.nClean) / Double(a.nInput) >= minCleanFraction,
                      Double(a.nClean) * meanNN / 1000 >= minCoverage * Double(windowSeconds) else { continue }
                let hr = 60_000 / meanNN
                guard hr <= maxHeartRate else { continue }
                if best == nil || hr < best!.hr { best = (hr, w, beats, rmssd) }
            }
            if let best {
                out.append(DaytimeHRVReading(slot: slot, start: best.start, rmssd: best.rmssd,
                                             sdnn: HRVAnalyzer.trustedSdnnForExport(Array(best.beats)).sdnn))
            }
        }
        return out
    }

    // MARK: - Stored series

    /// The day's value on the HRV sheet (RMSSD, ms).
    public static let dayKey = "hrv_day"
    /// One Apple Health reading per two-hour stretch: its SDNN and when its five minutes began.
    public static func sdnnKey(_ slot: Int) -> String { "hrv_day_sdnn.\(slot)" }
    public static func startKey(_ slot: Int) -> String { "hrv_day_at.\(slot)" }
    /// Every key a scoring pass rewrites for the days it scored, so a reading that is gone is gone.
    public static let allKeys: [String] = [dayKey] + (0..<12).flatMap { [sdnnKey($0), startKey($0)] }

    /// The rows one day stores.
    public static func metricPoints(day: String, readings: [DaytimeHRVReading]) -> [MetricPoint] {
        var out: [MetricPoint] = []
        if let v = dayValue(readings) { out.append(MetricPoint(day: day, key: dayKey, value: v)) }
        for r in readings {
            guard let sdnn = r.sdnn else { continue }
            out.append(MetricPoint(day: day, key: sdnnKey(r.slot), value: sdnn))
            out.append(MetricPoint(day: day, key: startKey(r.slot), value: Double(r.start)))
        }
        return out
    }

    /// The day's value on the HRV sheet: the median of its readings' RMSSD, nil with none.
    public static func dayValue(_ readings: [DaytimeHRVReading]) -> Double? {
        let v = readings.map(\.rmssd).sorted()
        guard !v.isEmpty else { return nil }
        return v.count % 2 == 1 ? v[v.count / 2] : (v[v.count / 2 - 1] + v[v.count / 2]) / 2
    }
}
