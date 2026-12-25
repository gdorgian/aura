import Foundation

/// Lab › "Shadow checks": what would change on the wearer's nights if the three shadow checks were used, read
/// back from the strap-log lines they write (`SleepStagerNet.shadowLine`, `BeatTimingGate.shadowLine`,
/// `AnalyticsEngine.spo2WindowShadowLine`) and Aura's own `hrv day=` line. The page's numbers are the log's
/// numbers, so the two always agree. Read only.
public enum ShadowComparison {

    /// Minutes of each stage in one night.
    public struct Stages: Equatable, Sendable {
        public let wake: Int, light: Int, deep: Int, rem: Int
        public init(wake: Int, light: Int, deep: Int, rem: Int) {
            self.wake = wake; self.light = light; self.deep = deep; self.rem = rem
        }
    }

    /// One night: Aura's value beside each check's, nil where that check wrote nothing for the night.
    public struct Night: Equatable, Sendable {
        public let day: String
        /// Aura's stage model and the second model over the same window.
        public var auraStages: Stages?
        public var netStages: Stages?
        /// Aura's nightly HRV (ms) and whether the beat-timing gate would hold it back.
        public var hrv: Double?
        public var hrvHeld: Bool?
        /// The SpO₂ value Aura has now (the candidate mean) and the window rule's.
        public var spo2Now: Int?
        public var spo2Window: Double?

        public init(day: String) { self.day = day }

        var hasShadow: Bool { netStages != nil || hrvHeld != nil || spo2Window != nil }
    }

    public struct Summary: Equatable, Sendable {
        public var nights = 0
        public var stageNights = 0
        /// Nights whose deep sleep moves by more than `deepChangeMinutes`.
        public var deepChanged = 0
        public var hrvNights = 0
        public var hrvHeld = 0
        public var spo2Nights = 0
        public var spo2Low: Double?
        public var spo2High: Double?
        public init() {}
    }

    /// A deep-sleep change above this many minutes counts as a change.
    public static let deepChangeMinutes = 10

    /// The nights in `log` that have at least one shadow line, newest day first. A night logged again as more
    /// data arrived keeps its last line per check; a failed staging line is skipped.
    public static func nights(fromLog log: String) -> [Night] {
        var byDay: [String: Night] = [:]
        var hrvByDay: [String: Double?] = [:]
        for raw in log.split(separator: "\n", omittingEmptySubsequences: true) {
            if let at = raw.range(of: "sleepNet(shadow): ") {
                let line = raw[at.upperBound...]
                guard let day = value("day", in: line), value("failed", in: line) == nil,
                      let aura = stages("v2", in: line), let net = stages("net", in: line) else { continue }
                byDay[day, default: Night(day: day)].auraStages = aura
                byDay[day, default: Night(day: day)].netStages = net
            } else if let at = raw.range(of: "hrvGate(shadow): ") {
                let line = raw[at.upperBound...]
                guard let day = value("day", in: line), let hold = value("wouldHold", in: line) else { continue }
                byDay[day, default: Night(day: day)].hrvHeld = hold == "true"
            } else if let at = raw.range(of: "spo2Window(shadow): ") {
                let line = raw[at.upperBound...]
                guard let day = value("day", in: line), let mean = value("mean", in: line).flatMap(Double.init)
                else { continue }
                byDay[day, default: Night(day: day)].spo2Window = mean
                byDay[day, default: Night(day: day)].spo2Now = value("candidate", in: line).flatMap { Int($0) }
            } else if let at = raw.range(of: "hrv day=") {
                let line = raw[at.lowerBound...].dropFirst("hrv ".count)
                guard let day = value("day", in: line), let avg = value("avgHrv", in: line) else { continue }
                hrvByDay[day] = Double(avg)
            }
        }
        return byDay.values.filter(\.hasShadow).map { night in
            var n = night
            n.hrv = hrvByDay[n.day] ?? nil
            return n
        }.sorted { $0.day > $1.day }
    }

    public static func summary(_ nights: [Night]) -> Summary {
        var s = Summary()
        s.nights = nights.count
        for n in nights {
            if let a = n.auraStages, let b = n.netStages {
                s.stageNights += 1
                if abs(b.deep - a.deep) > deepChangeMinutes { s.deepChanged += 1 }
            }
            if let held = n.hrvHeld {
                s.hrvNights += 1
                if held { s.hrvHeld += 1 }
            }
            if let v = n.spo2Window {
                s.spo2Nights += 1
                s.spo2Low = min(s.spo2Low ?? v, v)
                s.spo2High = max(s.spo2High ?? v, v)
            }
        }
        return s
    }

    /// `name=value` up to the next space, from a line of space-separated pairs.
    static func value(_ name: String, in line: Substring) -> String? {
        for token in line.split(separator: " ") where token.hasPrefix(name + "=") {
            return String(token.dropFirst(name.count + 1))
        }
        return nil
    }

    /// `name[wake=1 light=2 deep=3 rem=4]`.
    static func stages(_ name: String, in line: Substring) -> Stages? {
        guard let open = line.range(of: name + "["),
              let close = line[open.upperBound...].firstIndex(of: "]") else { return nil }
        let inner = line[open.upperBound..<close]
        guard let wake = value("wake", in: inner).flatMap({ Int($0) }),
              let light = value("light", in: inner).flatMap({ Int($0) }),
              let deep = value("deep", in: inner).flatMap({ Int($0) }),
              let rem = value("rem", in: inner).flatMap({ Int($0) }) else { return nil }
        return Stages(wake: wake, light: light, deep: deep, rem: rem)
    }
}
