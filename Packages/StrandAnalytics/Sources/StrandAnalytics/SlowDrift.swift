import Foundation

// SlowDrift.swift — a good Charge on a morning when a slow trend is building under it.
//
// One morning's Charge can be fine while resting pulse creeps up and HRV slips over a week. The detector compares
// the last 7 days with the 30 days before them, per signal, with the Trends verdict's own test
// (`TrendVerdict.compare`: the change must clear two standard errors of the difference and a floor no one would
// feel below). It speaks only when two or more signals have moved the worse way, today's Charge is not low, there
// are 21 days or more to judge from, and nothing already explains it (a trip, a logged illness, the illness
// heads-up). It says so once per drift: the first morning of an episode, and all of that day.

public enum SlowDrift {
    public enum Signal: String, Sendable, CaseIterable {
        case restingPulse, hrv, breathing, skinTemp, sleep

        /// Which way is worse: +1 up, −1 down.
        var worse: Int { self == .hrv || self == .sleep ? -1 : 1 }

        /// The smallest change worth calling, in the signal's unit, given its baseline mean. Set on a replay of
        /// recorded nights: below these a week's mean wanders without meaning anything.
        func floor(baseline: Double) -> Double {
            switch self {
            case .restingPulse: return 3            // bpm
            case .hrv: return 0.12 * abs(baseline)  // 12 %
            case .breathing: return 0.6             // breaths a minute
            case .skinTemp: return 0.3              // °C
            case .sleep: return 40                  // minutes
            }
        }
    }

    /// One day's readings (`yyyy-MM-dd`, the wake day).
    public struct Day: Equatable, Sendable {
        public let day: String
        public var restingPulse: Double?
        public var hrv: Double?
        public var breathing: Double?
        public var skinTemp: Double?
        public var sleepMin: Double?
        public init(day: String, restingPulse: Double? = nil, hrv: Double? = nil, breathing: Double? = nil,
                    skinTemp: Double? = nil, sleepMin: Double? = nil) {
            self.day = day; self.restingPulse = restingPulse; self.hrv = hrv; self.breathing = breathing
            self.skinTemp = skinTemp; self.sleepMin = sleepMin
        }

        func value(_ s: Signal) -> Double? {
            switch s {
            case .restingPulse: restingPulse
            case .hrv: hrv
            case .breathing: breathing
            case .skinTemp: skinTemp
            case .sleep: sleepMin
            }
        }
    }

    /// One signal that moved the worse way.
    public struct Move: Equatable, Sendable {
        public let signal: Signal
        /// Last 7 days' mean minus the 30 days' before, in the signal's unit.
        public let change: Double
        /// The same change against the 30 days' mean (0.12 for 12 %).
        public let fraction: Double
        /// The change over the signal's floor: how clearly it moved.
        let size: Double
    }

    /// The last days compared.
    public static let recentDays = 7
    /// The days before them that make the baseline.
    public static let baselineDays = 30
    /// Days with a reading needed across both before anything is said.
    public static let minDays = 21
    /// Readings a signal needs in each window to be judged.
    static let minRecent = 5, minBaseline = 14
    /// Signals that must agree.
    public static let minAgreeing = 2
    /// Charge under this is low, and a low Charge already says it.
    public static let lowCharge = 34.0
    /// Days without a fire after which a new fire starts a new episode.
    public static let episodeGap = 3

    /// The signals that moved the worse way over the last 7 days, strongest first, when at least two did; nil
    /// otherwise, and when there is too little data. `days` may come in any order; `today` is today's wake day.
    public static func detect(days: [Day], today: String) -> [Move]? {
        guard let recentFrom = CorrelationEngine.shiftDay(today, by: -(recentDays - 1)),
              let baseFrom = CorrelationEngine.shiftDay(today, by: -(recentDays + baselineDays - 1)) else { return nil }
        let recent = days.filter { $0.day >= recentFrom && $0.day <= today }
        let base = days.filter { $0.day >= baseFrom && $0.day < recentFrom }
        let withData = (recent + base).filter { d in Signal.allCases.contains { d.value($0) != nil } }
        guard Set(withData.map(\.day)).count >= minDays else { return nil }
        let moves: [Move] = Signal.allCases.compactMap { s in
            let late = recent.compactMap { $0.value(s) }.filter(\.isFinite)
            let early = base.compactMap { $0.value(s) }.filter(\.isFinite)
            guard late.count >= minRecent, early.count >= minBaseline else { return nil }
            let baseline = early.reduce(0, +) / Double(early.count)
            // Up is "better" here only so that `.worse` means the signal's own worse way.
            let (call, change) = TrendVerdict.compare(early: early, late: late, minimumChange: s.floor(baseline: baseline),
                                                      higherIsBetter: s.worse < 0)
            guard call == .worse else { return nil }
            return Move(signal: s, change: change, fraction: baseline == 0 ? 0 : change / abs(baseline),
                        size: abs(change) / max(s.floor(baseline: baseline), .ulpOfOne))
        }
        guard moves.count >= minAgreeing else { return nil }
        return moves.sorted { $0.size > $1.size }
    }

    /// One drift, kept between launches: when it began, the last morning it fired and the morning it was shown.
    public struct Episode: Codable, Equatable, Sendable {
        public var start: String
        public var lastFired: String
        public var shownOn: String
        public init(start: String, lastFired: String, shownOn: String) {
            self.start = start; self.lastFired = lastFired; self.shownOn = shownOn
        }
    }

    /// Whether the line shows today, and the episode to keep.
    /// - Parameters:
    ///   - fires: `detect` found a drift this morning.
    ///   - charge: today's Charge; nil or low says nothing.
    ///   - explained: something already explains it (a trip, a logged illness, the illness heads-up).
    public static func decide(fires: Bool, charge: Double?, explained: Bool, today: String,
                              episode: Episode?) -> (show: Bool, episode: Episode?) {
        // The morning it was shown, it stays for the whole day, whatever a later reload finds.
        if episode?.shownOn == today { return (true, episode) }
        guard fires else { return (false, episode) }
        if var running = episode, let gap = days(from: running.lastFired, to: today), gap >= 0, gap <= episodeGap {
            // The same drift as before: say nothing again.
            running.lastFired = today
            return (false, running)
        }
        // A drift something already explains is kept, unshown, so it does not come back as new once that ends.
        if explained { return (false, Episode(start: today, lastFired: today, shownOn: "")) }
        // A low Charge already says the morning is off; a good one later in the same drift may still say it.
        guard let charge, charge >= lowCharge else { return (false, episode) }
        return (true, Episode(start: today, lastFired: today, shownOn: today))
    }

    private static func days(from a: String, to b: String) -> Int? {
        guard let x = DayNumber.of(a), let y = DayNumber.of(b) else { return nil }
        return y - x
    }
}
