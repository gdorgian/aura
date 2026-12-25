import Foundation
import WhoopProtocol

/// How evenly one night's heartbeats followed each other: each beat set against the next. It describes the beats
/// the strap sent and judges nothing; what it cannot read it leaves out and counts, so the page can say so.
public enum BeatRhythm {
    /// A beat is close in length to the one before within this share of it, the same fifth the HRV cleaning uses.
    public static let close = HRVAnalyzer.ectopicThreshold
    static let tileSeconds = 300
    /// A tile counts when its beats fill its time to within a tenth: fewer were missed, more were sent twice.
    static let coverage = 0.9...1.1
    /// Less than half an hour of tiles says nothing about a night.
    static let minTiles = 6
    /// Two rows further apart than this are not neighbours. The strap stamps whole seconds.
    static let maxStep = 3
    static let plausible = Int(HRVAnalyzer.rrMinMs)...Int(HRVAnalyzer.rrMaxMs)

    /// One beat and the one after it, in milliseconds.
    public struct Pair: Equatable, Sendable {
        public let beat: Int
        public let next: Int
        public init(beat: Int, next: Int) { self.beat = beat; self.next = next }
    }

    public struct Night: Equatable, Sendable {
        /// 0 … 1: beats close in length to the one before.
        public let closeShare: Double
        /// Minutes of the night whose beats could be read.
        public let minutesRead: Int
        /// At most `most` pairs, taken evenly over the night.
        public let pairs: [Pair]
    }

    /// Nil when too little of the night could be read. `rr` oldest first.
    public static func night(_ rr: [RRInterval], start: Int, end: Int, most: Int = 1500) -> Night? {
        var pairs: [Pair] = [], tiles = 0, i = 0, from = start
        while i < rr.count, rr[i].ts < start { i += 1 }
        while from + tileSeconds <= end {
            var j = i
            while j < rr.count, rr[j].ts < from + tileSeconds { j += 1 }
            let tile = rr[i..<j]
            i = j
            from += tileSeconds
            let filled = tile.reduce(0) { $0 + (plausible.contains($1.rrMs) ? $1.rrMs : 0) }
            guard coverage.contains(Double(filled) / Double(tileSeconds * 1000)) else { continue }
            tiles += 1
            for (a, b) in zip(tile, tile.dropFirst())
            where b.ts - a.ts <= maxStep && plausible.contains(a.rrMs) && plausible.contains(b.rrMs) {
                pairs.append(Pair(beat: a.rrMs, next: b.rrMs))
            }
        }
        guard tiles >= minTiles, !pairs.isEmpty else { return nil }
        let near = pairs.filter { abs(Double($0.next - $0.beat)) <= close * Double($0.beat) }.count
        let step = max(1, Int((Double(pairs.count) / Double(max(1, most))).rounded(.up)))
        return Night(closeShare: Double(near) / Double(pairs.count), minutesRead: tiles * tileSeconds / 60,
                     pairs: stride(from: 0, to: pairs.count, by: step).map { pairs[$0] })
    }
}
