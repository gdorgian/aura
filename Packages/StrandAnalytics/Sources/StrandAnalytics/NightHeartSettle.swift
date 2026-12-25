import Foundation

/// How long the heart took to settle after falling asleep: the first quarter hour, counted from sleep
/// onset, whose mean came within `bandBpm` of the night's low, read as "settled in" the end of that quarter
/// hour. The time of the single lowest reading is a poor stand-in: on a flat night the pulse sits within a
/// beat or two of its low for hours and the lowest minutes can fall anywhere. The low is the quietest
/// five minutes, the same window resting heart rate uses. A readout only: it scores nothing. Idea from
/// kernstrap/kern-app (`KernHeartSettle`), counted here from falling asleep rather than from getting into bed.
public enum NightHeartSettle {
    static let stepSeconds = 15 * 60.0
    static let lowWindowSeconds = 5 * 60.0
    static let bandBpm = 3.0
    /// A quarter hour (or five minutes) with fewer readings than this is a gap. The Sleep page's heart line
    /// is thinned to about one reading every 90 s, so a full quarter hour holds about ten.
    static let minReadings = 3

    /// Minutes from `asleep` to the end of the quarter hour in which the heart settled; nil when the
    /// readings cannot tell. `heart` is oldest first, times in unix seconds.
    public static func minutes(heart: [(time: Double, bpm: Double)], asleep: Double, woke: Double) -> Int? {
        guard woke - asleep >= stepSeconds else { return nil }
        let night = heart.filter { $0.time >= asleep && $0.time < woke }
        func mean(_ from: Double, _ to: Double) -> Double? {
            let w = night.filter { $0.time >= from && $0.time < to }
            return w.count >= minReadings ? w.reduce(0) { $0 + $1.bpm } / Double(w.count) : nil
        }
        var low: (bpm: Double, at: Double)?
        var t = asleep
        while t < woke {
            if let m = mean(t, t + lowWindowSeconds), low == nil || m < low!.bpm { low = (m, t) }
            t += lowWindowSeconds
        }
        guard let low else { return nil }
        let lowStep = Int((low.at - asleep) / stepSeconds)
        var step = 0
        while step < lowStep {
            let from = asleep + Double(step) * stepSeconds
            if let m = mean(from, from + stepSeconds), m <= low.bpm + bandBpm { break }
            step += 1
        }
        return (step + 1) * Int(stepSeconds) / 60
    }
}
