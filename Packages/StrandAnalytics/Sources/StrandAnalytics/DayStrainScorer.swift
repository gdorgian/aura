import Foundation
import WhoopProtocol

/// The shared daily Effort resolver for calendar days, sleep-onset days and live day readouts.
/// Workout bouts deliberately keep using `StrainScorer` directly.
public enum DayStrainScorer {
    /// Aura's own scale, unless the build has a model installed (`tables`, a `StrainModel`) and the wearer's HRmax
    /// is usable. A day the installed model finds no usable heart rate in stays unknown rather than becoming a
    /// measured zero. `endTimestamp` is the exclusive observation-window end when the caller knows it; readings at
    /// or after it never count.
    public static func score(_ hr: [HRSample],
                             maxHR: Double? = nil,
                             restingHR: Double = StrainScorer.defaultRestingHR,
                             method: StrainScorer.Method = .edwards,
                             sex: String = "male",
                             diag: ((String) -> Void)? = nil,
                             day: String = "",
                             tables: (any StrainModel)? = InstalledStrain.model,
                             endTimestamp: Double? = nil) -> Double? {
        let fallbackReason: String
        if tables == nil {
            fallbackReason = "tables absent"
        } else if maxHR == nil {
            fallbackReason = "HRmax unavailable"
        } else if let maxHR, !maxHR.isFinite || !restingHR.isFinite || maxHR <= restingHR {
            fallbackReason = "invalid HRmax/resting HR"
        } else if let maxHR {
            let strain21 = tables?.dayStrain21(hr, restingHR: restingHR, hrMax: maxHR, endTimestamp: endTimestamp)
            if let strain21 {
                diag?("effort method: local tables")
                return StrainScorer.effortValue(fromWhoopStrain: strain21)
            }
            diag?("effort method: local tables (no usable HR)")
            return nil
        } else {
            fallbackReason = "HRmax unavailable"
        }
        let fallbackHR = endTimestamp.map { end in hr.filter { Double($0.ts) < end } } ?? hr
        let result = StrainScorer.strain(fallbackHR, maxHR: maxHR, restingHR: restingHR,
                                         method: method, sex: sex, diag: diag, day: day)
        if method == .edwards, tables == nil, result != nil, let maxHR, maxHR.isFinite, maxHR > restingHR {
            diag?("effort method: aura day scale (tables absent)")
            return auraDayValue(fallbackHR, maxHR: maxHR, restingHR: restingHR)
        }
        diag?("effort method: \(methodName(method)) (fallback: \(fallbackReason))")
        return result
    }

    // MARK: - The Aura day scale
    //
    // How hard a day was, on 0-21, from three things: the day's peak (`auraDayPeak`) and its mean heart rate,
    // both as a share of heart-rate reserve, and the day's sessions, scored on
    // DX23876's fitted curve with their loads added. A day never reads below its hardest session. Summing
    // time above a threshold reads ordinary days as 0, because most of a day sits below any threshold.
    //
    // Fitted on 12 people's shared exports with reference day strain (5,113 days, ryanbr/noop#2438), every
    // person weighing the same. Scoring each person with a fit made without them: mean error 1.53 points,
    // worst person 3.39. Their maximum heart rate there is a stand-in from their own peaks. Those figures
    // predate `auraDayPeak` and the weighting by time worn; the constants have not been refitted since.

    static let auraDayIntercept = -2.2852
    static let auraDayPeakSlope = 0.1015
    static let auraDayMeanSlope = 0.3952
    static let auraDaySessionWeight = 0.2883
    /// A silence this long or shorter between readings still counts as worn, so a source that samples
    /// every few minutes reads like a strap that samples every second.
    static let auraDayWornGapMinutes = 15

    /// The day before its sessions, on the 0-100 Effort axis. Unknown without any readings.
    public static func auraDayValue(_ hr: [HRSample], maxHR: Double, restingHR: Double) -> Double? {
        guard maxHR > restingHR, !hr.isEmpty else { return nil }
        let reserve = maxHR - restingHR
        let mean = hr.reduce(0.0) { $0 + Double($1.bpm) } / Double(hr.count)
        var minutes: [Int: [Int]] = [:]
        for sample in hr { minutes[sample.ts / 60, default: []].append(sample.bpm) }
        // A short wear is not a whole day: the mean was fitted on full days, which include sleep.
        let readMinutes = minutes.keys.sorted()
        let worn = zip(readMinutes, readMinutes.dropFirst()).reduce(1) { $0 + min($1.1 - $1.0, auraDayWornGapMinutes) }
        let coverage = min(Double(worn) / 1_440, 1)
        let strain = auraDayIntercept
            + auraDayPeakSlope * min(100 * (auraDayPeak(minutes) - restingHR) / reserve, 100)
            + auraDayMeanSlope * coverage * 100 * (mean - restingHR) / reserve
        return StrainScorer.effortValue(fromWhoopStrain: min(max(strain, 0), StrainScorer.whoopMaxStrain))
    }

    /// The day's peak: the third-highest minute, by each minute's median. A few bad readings cannot set it,
    /// and neither can a minute holding far fewer readings than usual, which is what a low-confidence estimate
    /// filling a gap looks like. A real hard effort lasts longer than that, and its workout carries the rest.
    private static func auraDayPeak(_ minutes: [Int: [Int]]) -> Double {
        func median(_ values: [Int]) -> Double {
            let sorted = values.sorted(), mid = sorted.count / 2
            return sorted.count % 2 == 0 ? Double(sorted[mid - 1] + sorted[mid]) / 2 : Double(sorted[mid])
        }
        let usual = median(minutes.values.map(\.count))
        let peaks = minutes.values.filter { Double($0.count) >= usual / 2 }.map(median).sorted(by: >)
        return peaks[min(2, peaks.count - 1)]
    }

    /// What a set of sessions scores together on the curve, on the 0-100 axis.
    static func sessionsValue(_ scores: [Double]) -> Double {
        StrainScorer.effortValue(load: scores.reduce(0) { $0 + StrainScorer.effortLoad(forEffortValue: $1) })
    }

    /// The day with `workouts` taken into account. `counted` are sessions `day` already holds, so adding more
    /// later replaces their share rather than stacking on it.
    public static func adding(_ day: Double?, workouts: [Double?], counted: [Double?] = []) -> Double? {
        let new = workouts.compactMap { $0 }, old = counted.compactMap { $0 }
        guard !new.isEmpty else { return day }
        let base = max((day ?? 0) - auraDaySessionWeight * sessionsValue(old), 0)
        let held = base + auraDaySessionWeight * sessionsValue(old + new)
        return min(max(max(held, day ?? 0), (old + new).max() ?? 0), StrainScorer.maxStrain - 0.01)
    }

    /// The day with its workouts, by how it was scored. The Aura day scale leaves sessions out, so they are
    /// added; an installed model scores the whole day's heart rate, workouts included, so they only hold it up.
    public static func holding(_ day: Double?, workouts: [Double?], counted: [Double?] = [],
                               method: StrainScorer.Method,
                               tables: (any StrainModel)? = InstalledStrain.model) -> Double? {
        method == .edwards && tables == nil
            ? adding(day, workouts: workouts, counted: counted)
            : atLeast(day, workouts: workouts)
    }

    /// A wearable's day from its own heart rate (a Fitbit's, one reading a minute), with the day's workouts, the
    /// way a strap day is scored. `maxHR` is not optional: without one `score` falls back to time above half of
    /// heart-rate reserve, which reads a day without a workout as 0. nil while nothing can be said yet: no
    /// readings, or too short a stretch to rise above 0 (a part-day, as in `WearableImporter.scoreStoredHistory`).
    public static func wearableDay(_ hr: [HRSample], maxHR: Double, restingHR: Double?, workouts: [Double?],
                                   method: StrainScorer.Method, sex: String, day: String = "",
                                   tables: (any StrainModel)? = InstalledStrain.model,
                                   endTimestamp: Double? = nil) -> Double? {
        guard !hr.isEmpty else { return nil }
        let read = score(hr, maxHR: maxHR, restingHR: restingHR ?? StrainScorer.defaultRestingHR, method: method,
                         sex: sex, day: day, tables: tables, endTimestamp: endTimestamp)
        return holding(read, workouts: workouts, method: method, tables: tables).flatMap { $0 > 0 ? $0 : nil }
    }

    /// A day holds its workouts, so it never reads below the hardest of them.
    public static func atLeast(_ day: Double?, workouts: [Double?]) -> Double? {
        workouts.reduce(day) { best, workout in
            guard let workout else { return best }
            return max(best ?? workout, workout)
        }
    }

    /// Stable identity for persisted and in-memory analysis caches. Bump the recipe version
    /// whenever daily arithmetic changes. An installed model names itself (`StrainModel.identity`).
    public static func cacheIdentity(method: StrainScorer.Method = .edwards,
                                     tables: (any StrainModel)? = InstalledStrain.model) -> String {
        // v10 (gdorgian/aura#7): a WHOOP 4.0 day leaves its loose-strap spans out (`LooseStrapHR`).
        let prefix = "day-strain-v10:fallback=\(methodName(method))"
        guard let tables else { return prefix + ":tables=absent" }
        return prefix + ":tables=" + tables.identity
    }

    private static func methodName(_ method: StrainScorer.Method) -> String {
        switch method {
        case .edwards: return "edwards"
        case .curve: return "curve"
        case .banister: return "banister"
        }
    }
}
