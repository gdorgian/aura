import Foundation

/// The strap's beat-to-beat intervals as moments in time, the shape Apple Health keeps them in (24 Dec 2026).
public enum HeartbeatSeries {
    /// One heartbeat, seconds after the series' start. `gap`: beats are missing before it.
    public struct Beat: Equatable, Sendable {
        public var at: Double
        public var gap: Bool
    }
    public struct Run: Equatable, Sendable {
        /// Unix seconds, one second before the first beat: Health takes only times after the start.
        public var start: Double
        public var beats: [Beat]
    }

    /// An interval outside these is a missed or doubled beat, not a heart rate (30 to 200 bpm).
    static let plausible = 300...2000
    /// The strap stamps whole seconds and sends beats in batches, so the running sum may stray this far from the
    /// stamp before it counts as a gap.
    static let drift = 5.0

    /// `intervals` oldest first: the second each was stamped with, and its length. An interval keeps its exact
    /// length between two beats; where time is missing, the next beat is marked and set by its stamp. At most
    /// `most` beats to a run, Health's limit; a run that follows a full one starts on that one's last beat.
    public static func runs(_ intervals: [(ts: Int, ms: Int)], most: Int) -> [Run] {
        guard most >= 2 else { return [] }
        var beats: [(at: Double, gap: Bool)] = []
        for i in intervals where plausible.contains(i.ms) {
            let length = Double(i.ms) / 1000, stamp = Double(i.ts)
            if let last = beats.last?.at, abs(last + length - stamp) <= drift {
                beats.append((last + length, false))
            } else {
                // The beat that opens the interval, never before the last one written.
                let open = max(stamp - length, (beats.last?.at ?? -.infinity) + 0.3)
                beats.append((open, !beats.isEmpty))
                beats.append((open + length, false))
            }
        }
        var out: [Run] = []
        var i = 0
        while i < beats.count - 1 {
            let end = min(i + most, beats.count)
            let start = beats[i].at - 1
            out.append(Run(start: start, beats: beats[i..<end].enumerated().map { n, b in Beat(at: b.at - start, gap: n > 0 && b.gap) }))
            if end == beats.count { break }
            i = end - 1
        }
        return out
    }
}
