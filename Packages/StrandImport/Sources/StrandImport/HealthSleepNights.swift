import Foundation

/// Turns another wearable's sleep-stage samples, as its app wrote them to Apple Health, into nights.
///
/// A wearable app writes one Health sample per stage block. Aura keeps a night as one session with a
/// hypnogram, so this joins the blocks into sessions and names each block in the stage vocabulary the
/// export importers use ("deep" / "light" / "rem" / "wake"). Kept free of HealthKit so it runs in the
/// package tests; the bridge hands in each sample's start, end and `HKCategoryValueSleepAnalysis` value.
public enum HealthSleepNights {
    /// One sleep-analysis sample. `value` is the `HKCategoryValueSleepAnalysis` raw value:
    /// 0 in bed, 1 asleep (no stage), 2 awake, 3 core, 4 deep, 5 REM.
    public struct Sample: Sendable, Equatable {
        public let start: Date
        public let end: Date
        public let value: Int
        public init(start: Date, end: Date, value: Int) {
            self.start = start; self.end = end; self.value = value
        }
    }

    /// Blocks further apart than this start a new session (a nap, or the next night).
    public static let sessionGap: TimeInterval = 60 * 60

    /// The sessions in `samples`, oldest first. "In bed" blocks carry no stage and are left out.
    public static func sessions(_ samples: [Sample]) -> [WearableSleepSession] {
        let blocks = samples
            .compactMap { s -> WearableSleepStageInterval? in
                guard s.end > s.start, let stage = stage(s.value) else { return nil }
                return WearableSleepStageInterval(stage: stage, start: s.start, end: s.end)
            }
            .sorted { $0.start < $1.start }
        var groups: [[WearableSleepStageInterval]] = []
        var groupEnd = Date.distantPast
        for block in blocks {
            if groups.isEmpty || block.start.timeIntervalSince(groupEnd) > sessionGap {
                groups.append([block])
            } else {
                groups[groups.count - 1].append(block)
            }
            groupEnd = max(groupEnd, block.end)
        }
        return groups.compactMap(session)
    }

    /// The longest session that ends on each local day, keyed `yyyy-MM-dd`: the night a day's figures
    /// come from, the same choice the Google Health export reader makes.
    public static func mainNights(_ sessions: [WearableSleepSession],
                                  timeZone: TimeZone = .current) -> [String: WearableSleepSession] {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        var out: [String: WearableSleepSession] = [:]
        for s in sessions {
            let c = cal.dateComponents([.year, .month, .day], from: s.end)
            guard let y = c.year, let m = c.month, let d = c.day else { continue }
            let day = String(format: "%04d-%02d-%02d", y, m, d)
            if (s.totalSleepMin ?? 0) > (out[day]?.totalSleepMin ?? -1) { out[day] = s }
        }
        return out
    }

    /// A session's hypnogram in the stored segment shape (`[{"start","end","stage"}]`, unix seconds), the
    /// shape the export importers write and the Health write-back reads. nil for a session with no blocks.
    public static func stagesJSON(_ stages: [WearableSleepStageInterval]) -> String? {
        guard !stages.isEmpty else { return nil }
        let segments: [[String: Any]] = stages.map {
            ["start": Int($0.start.timeIntervalSince1970), "end": Int($0.end.timeIntervalSince1970), "stage": $0.stage]
        }
        return (try? JSONSerialization.data(withJSONObject: segments, options: [.sortedKeys]))
            .flatMap { String(data: $0, encoding: .utf8) }
    }

    static func stage(_ value: Int) -> String? {
        switch value {
        case 1, 3: return "light"
        case 2: return "wake"
        case 4: return "deep"
        case 5: return "rem"
        default: return nil
        }
    }

    private static func session(_ blocks: [WearableSleepStageInterval]) -> WearableSleepSession? {
        guard let start = blocks.map(\.start).min(), let end = blocks.map(\.end).max() else { return nil }
        func minutes(_ stages: Set<String>) -> Double? {
            let matching = blocks.filter { stages.contains($0.stage) }
            guard !matching.isEmpty else { return nil }
            return matching.reduce(0) { $0 + $1.end.timeIntervalSince($1.start) } / 60
        }
        let asleep = minutes(["light", "deep", "rem"])
        let awake = minutes(["wake"])
        let inBed = (asleep ?? 0) + (awake ?? 0)
        return WearableSleepSession(
            start: start, end: end,
            deepMin: minutes(["deep"]), lightMin: minutes(["light"]), remMin: minutes(["rem"]),
            awakeMin: awake, totalSleepMin: asleep,
            efficiencyPct: asleep.flatMap { inBed > 0 ? min(100, $0 / inBed * 100) : nil },
            stages: blocks)
    }
}
