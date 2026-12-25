import Foundation

// ActivityStudyPlan.swift — the pure time arithmetic of the labelled activity study.
//
// A study keeps every sensor stream around each labelled activity, plus a few unlabelled control
// windows so later analysis also sees ordinary life. Control windows are only "nothing was logged
// here", not proof that nothing happened, and exports must say so.
//
// Pure / headless: no I/O, no clock. All timestamps are unix SECONDS.

public enum ActivityStudyPlan {
    public struct Span: Equatable, Sendable {
        public let from: Int
        public let to: Int
        public init(from: Int, to: Int) {
            self.from = from
            self.to = to
        }

        func overlaps(_ other: Span) -> Bool { from <= other.to && other.from <= to }
    }

    /// Time kept on each side of an activity, so onset and recovery are both visible.
    public static let marginSeconds = 30 * 60
    public static let durationDays = 7
    public static let controlCount = 10
    public static let controlSeconds = 60 * 60

    /// An activity's window with its margins, or nil when the times cannot make one.
    public static func window(start: Int, end: Int) -> Span? {
        guard end > start else { return nil }
        return Span(from: start - marginSeconds, to: end + marginSeconds)
    }

    /// Control windows inside `study` that touch nothing in `excluded`, chronological. The same seed
    /// gives the same windows, so a second export of one study does not change them. Returns fewer
    /// than `count` when the study does not have room, and never pads with an overlapping window.
    public static func controlWindows(study: Span, excluded: [Span], seed: UInt64,
                                      count: Int = controlCount,
                                      length: Int = controlSeconds) -> [Span] {
        let room = study.to - study.from - length
        guard room > 0, count > 0, length > 0 else { return [] }
        var state = seed
        var chosen: [Span] = []
        var attempts = 0
        while chosen.count < count, attempts < count * 200 {
            attempts += 1
            let offset = Int(next(&state) % UInt64(room + 1))
            let candidate = Span(from: study.from + offset, to: study.from + offset + length)
            guard !excluded.contains(where: candidate.overlaps),
                  !chosen.contains(where: candidate.overlaps) else { continue }
            chosen.append(candidate)
        }
        return chosen.sorted { $0.from < $1.from }
    }

    /// A seed from the study id. FNV-1a, because `hashValue` changes on every launch.
    public static func seed(from id: String) -> UInt64 {
        id.utf16.reduce(0xcbf29ce484222325) { ($0 ^ UInt64($1)) &* 0x100000001b3 }
    }

    /// SplitMix64.
    private static func next(_ state: inout UInt64) -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}
