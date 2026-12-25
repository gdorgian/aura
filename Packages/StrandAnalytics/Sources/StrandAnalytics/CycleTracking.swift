import Foundation

// CycleTracking.swift — the calendar half of cycle tracking: periods from the days the wearer logged (or Apple
// Health held) bleeding. Pure, deterministic, DB-free; day keys are "yyyy-MM-dd" and all day arithmetic is UTC
// (the `CyclePhaseEngine` helpers), so a time zone change never moves a period.
//
// Awareness only, like `CyclePhaseEngine`: no fertile window, never framed as contraception, and every forecast is
// a window of days, never one date.
public enum CycleTracking {

    /// A logged day's bleeding. Spotting alone never starts or makes a period.
    public enum Flow: Int, Codable, Sendable, CaseIterable {
        case spotting = 1, light = 2, medium = 3, heavy = 4
    }

    /// One period: its first and last bleeding day, both inclusive.
    public struct Period: Equatable, Sendable {
        public let start: String
        public let end: String
        public init(start: String, end: String) { self.start = start; self.end = end }
        /// Days from start to end, both counted.
        public var length: Int { (CyclePhaseEngine.daysBetween(start, end) ?? 0) + 1 }
        /// Only the first day is known (the setup's last start, an older build's start): its length is not.
        public var onlyStart: Bool { start == end }
        /// The length phases use: the logged one, or `usual` when only the first day is known.
        public func length(usual: Int) -> Int { onlyStart ? usual : length }
    }

    /// Bleeding days at most this far apart belong to one period: a day without a log inside a period is common.
    public static let periodGapDays = 2

    /// Periods from the bleeding days, oldest first. `bleeding` maps a day to its flow (nil: bleeding, amount not
    /// given). Spotting days join a period they touch but never make one. `starts` are period starts known
    /// without a flow (an older log kept only the first day); each becomes a one-day period unless a logged
    /// period already covers it.
    public static func periods(bleeding: [String: Flow?], starts: [String] = []) -> [Period] {
        let real = bleeding.filter { $0.value != .spotting }.map(\.key)
        let days = Set(real + starts).sorted()
        var out: [Period] = []
        for day in days {
            if let last = out.last, let gap = CyclePhaseEngine.daysBetween(last.end, day), gap <= periodGapDays {
                out[out.count - 1] = Period(start: last.start, end: day)
            } else {
                out.append(Period(start: day, end: day))
            }
        }
        // Spotting right before or after a period is part of it.
        let spotting = bleeding.filter { $0.value == .spotting }.map(\.key).sorted()
        for day in spotting {
            guard let i = out.firstIndex(where: { p in
                (CyclePhaseEngine.daysBetween(day, p.start).map { (0...1).contains($0) } ?? false)
                    || (CyclePhaseEngine.daysBetween(p.end, day).map { (0...1).contains($0) } ?? false)
            }) else { continue }
            let p = out[i]
            out[i] = Period(start: min(p.start, day), end: max(p.end, day))
        }
        return out
    }

    /// Whether `day` opens a period: it bleeds (not spotting) and no bleeding day falls in the gap before it.
    public static func opensPeriod(_ day: String, bleeding: [String: Flow?]) -> Bool {
        guard let flow = bleeding[day], flow != .spotting else { return false }
        for back in 1...periodGapDays {
            guard let before = CyclePhaseEngine.shiftDay(day, by: -back) else { continue }
            if let f = bleeding[before], f != .spotting { return false }
        }
        return true
    }
}

// MARK: - Where you are in the cycle

extension CycleTracking {

    /// The four phases, as the Cycle page names them.
    public enum Phase: String, CaseIterable, Sendable {
        case menstrual, follicular, ovulation, luteal
    }

    /// Where the phase came from: a logged period, the body's nightly signals (`CyclePhaseEngine`), or the
    /// calendar from the last start and the usual length.
    public enum PhaseSource: String, Sendable { case logged, body, calendar }

    /// Why there is no forecast now.
    public enum Pause: String, Sendable {
        /// Hormonal birth control evens out the cycle's signals.
        case hormonal
        /// The last cycles differ too much in length for a window to mean anything.
        case irregular
        /// The period is later than the window said: the next one is not forecast until it comes.
        case late
    }

    /// A forecast window of days, both inclusive. Never one date.
    public struct Window: Equatable, Sendable {
        public let earliest: String
        public let latest: String
    }

    public struct Status: Equatable, Sendable {
        /// Day 1 is the first day of the last period; nil before any period is known.
        public let cycleDay: Int?
        public let phase: Phase?
        public let phaseSource: PhaseSource?
        /// The cycle length forecasts use: the median of your recent cycles, else the usual length you gave.
        public let cycleLength: Int
        /// Whether `cycleLength` comes from your own cycles.
        public let lengthLearned: Bool
        public let nextPeriod: Window?
        public let paused: Pause?
        /// Days past the window's last day, while `paused == .late`.
        public let daysLate: Int?
    }

    /// Cycles shorter or longer than this are a missed log, not a cycle, and are left out of every average.
    public static let plausibleCycle = 15...60
    /// The spread (longest minus shortest of the last six) above which forecasts pause.
    public static let irregularSpread = 9
    /// How many recent cycles the averages and the spread read.
    public static let recentCycles = 6

    /// The lengths of the completed cycles, oldest first: start to next start.
    public static func cycleLengths(_ periods: [Period]) -> [Int] {
        zip(periods, periods.dropFirst()).compactMap { a, b in
            CyclePhaseEngine.daysBetween(a.start, b.start).flatMap { plausibleCycle.contains($0) ? $0 : nil }
        }
    }

    /// Where `today` sits. `body` is the engine's nightly read, used for the phase between periods when it found
    /// one. Hormonal birth control: the bleeding is still shown, the phases and the forecast are not.
    public static func status(periods: [Period], today: String, typicalCycle: Int, typicalPeriod: Int, hormonal: Bool,
                              body: CyclePhaseEngine.Result? = nil) -> Status {
        let past = periods.filter { $0.start <= today }
        let lengths = Array(cycleLengths(past).suffix(recentCycles))
        let learned = lengths.count >= 2
        let length = learned ? Int(CyclePhaseEngine.median(lengths.map(Double.init)).rounded()) : typicalCycle
        guard let last = past.last, let sinceStart = CyclePhaseEngine.daysBetween(last.start, today) else {
            return Status(cycleDay: nil, phase: hormonal ? nil : bodyPhase(body), phaseSource: hormonal || bodyPhase(body) == nil ? nil : .body,
                          cycleLength: length, lengthLearned: learned, nextPeriod: nil, paused: hormonal ? .hormonal : nil, daysLate: nil)
        }
        let cycleDay = sinceStart + 1
        let bleeding = cycleDay <= last.length(usual: typicalPeriod)
        // The phase: a period you logged wins, then the body, then the calendar.
        let phase: Phase?
        let source: PhaseSource?
        if bleeding {
            (phase, source) = (.menstrual, .logged)
        } else if hormonal {
            (phase, source) = (nil, nil)
        } else if let read = bodyPhase(body) {
            (phase, source) = (read, .body)
        } else {
            (phase, source) = (calendarPhase(cycleDay: cycleDay, length: length, periodLength: last.length(usual: typicalPeriod)), .calendar)
        }
        if hormonal {
            return Status(cycleDay: cycleDay, phase: phase, phaseSource: source, cycleLength: length, lengthLearned: learned,
                          nextPeriod: nil, paused: .hormonal, daysLate: nil)
        }
        if lengths.count >= 3, let lo = lengths.min(), let hi = lengths.max(), hi - lo > irregularSpread {
            return Status(cycleDay: cycleDay, phase: phase, phaseSource: source, cycleLength: length, lengthLearned: learned,
                          nextPeriod: nil, paused: .irregular, daysLate: nil)
        }
        // Half the recent spread either side, 2 to 4 days; 3 while the length is only the one you gave.
        let spread = lengths.count >= 3 ? (lengths.max()! - lengths.min()!) : 6
        let half = min(4, max(2, Int((Double(spread) / 2).rounded(.up))))
        guard let earliest = CyclePhaseEngine.shiftDay(last.start, by: length - half),
              let latest = CyclePhaseEngine.shiftDay(last.start, by: length + half) else {
            return Status(cycleDay: cycleDay, phase: phase, phaseSource: source, cycleLength: length, lengthLearned: learned,
                          nextPeriod: nil, paused: nil, daysLate: nil)
        }
        if today > latest {
            return Status(cycleDay: cycleDay, phase: phase, phaseSource: source, cycleLength: length, lengthLearned: learned,
                          nextPeriod: nil, paused: .late, daysLate: CyclePhaseEngine.daysBetween(latest, today))
        }
        return Status(cycleDay: cycleDay, phase: phase, phaseSource: source, cycleLength: length, lengthLearned: learned,
                      nextPeriod: Window(earliest: earliest, latest: latest), paused: nil, daysLate: nil)
    }

    /// The phase by the calendar: the period, then follicular, three days around ovulation (about 14 days before the
    /// next period), then luteal.
    public static func calendarPhase(cycleDay: Int, length: Int, periodLength: Int) -> Phase {
        let ovulation = length - 14
        if cycleDay <= periodLength { return .menstrual }
        if cycleDay < ovulation - 1 { return .follicular }
        if cycleDay <= ovulation + 1 { return .ovulation }
        return .luteal
    }

    static func bodyPhase(_ body: CyclePhaseEngine.Result?) -> Phase? {
        guard let body, body.confidence != .learning else { return nil }
        switch body.phase {
        case .follicular: return .follicular
        case .periOvulatory: return .ovulation
        case .luteal: return .luteal
        case .unknown, .learning: return nil
        }
    }

    /// Each day's phase by the calendar, for the days of `days` that fall in a known cycle: from a period's start to
    /// the next start, or, for the cycle still running, up to the usual length and a week more.
    public static func phases(of days: [String], periods: [Period], typicalCycle: Int, typicalPeriod: Int) -> [String: Phase] {
        guard !periods.isEmpty else { return [:] }
        let lengths = cycleLengths(periods)
        let current = lengths.count >= 2 ? Int(CyclePhaseEngine.median(Array(lengths.suffix(recentCycles)).map(Double.init)).rounded()) : typicalCycle
        var out: [String: Phase] = [:]
        for day in days {
            guard let i = periods.lastIndex(where: { $0.start <= day }),
                  let since = CyclePhaseEngine.daysBetween(periods[i].start, day) else { continue }
            let length: Int
            if i + 1 < periods.count, let next = CyclePhaseEngine.daysBetween(periods[i].start, periods[i + 1].start) {
                guard plausibleCycle.contains(next) else { continue }
                length = next
            } else {
                guard since < current + 7 else { continue }
                length = current
            }
            out[day] = calendarPhase(cycleDay: since + 1, length: length, periodLength: periods[i].length(usual: typicalPeriod))
        }
        return out
    }
}

// MARK: - The body in each phase

extension CycleTracking {

    /// One night's signals: skin temperature as the deviation from your baseline (°C), resting heart rate (bpm)
    /// and HRV (ms).
    public struct Night: Sendable {
        public let day: String
        public let tempDev: Double?
        public let rhr: Double?
        public let hrv: Double?
        public init(day: String, tempDev: Double?, rhr: Double?, hrv: Double?) {
            self.day = day; self.tempDev = tempDev; self.rhr = rhr; self.hrv = hrv
        }
    }

    /// A signal in one phase against your whole-cycle average: the difference, and the nights behind it.
    public struct PhaseSignal: Equatable, Sendable {
        public let delta: Double
        public let nights: Int
    }

    public struct PhaseBody: Equatable, Sendable {
        public let phase: Phase
        public let temp: PhaseSignal?
        public let rhr: PhaseSignal?
        /// HRV as a share of the average: +0.05 is 5 % higher.
        public let hrv: PhaseSignal?
    }

    /// Nights a phase needs before its difference is shown.
    public static let minPhaseNights = 3

    /// Each phase's temperature, resting heart rate and HRV against your average over the same cycles. Only nights
    /// in a known cycle count (`phases(of:)`); a signal with fewer than `minPhaseNights` nights in a phase is nil.
    public static func bodyByPhase(nights: [Night], periods: [Period], typicalCycle: Int, typicalPeriod: Int) -> [PhaseBody] {
        let phaseOf = phases(of: nights.map(\.day), periods: periods, typicalCycle: typicalCycle, typicalPeriod: typicalPeriod)
        let placed = nights.filter { phaseOf[$0.day] != nil }
        func signal(_ value: (Night) -> Double?, relative: Bool) -> [Phase: PhaseSignal] {
            let all = placed.compactMap(value)
            guard all.count >= 2 * minPhaseNights else { return [:] }
            let mean = all.reduce(0, +) / Double(all.count)
            guard !relative || mean > 0 else { return [:] }
            var out: [Phase: PhaseSignal] = [:]
            for phase in Phase.allCases {
                let xs = placed.filter { phaseOf[$0.day] == phase }.compactMap(value)
                guard xs.count >= minPhaseNights else { continue }
                let m = xs.reduce(0, +) / Double(xs.count)
                out[phase] = PhaseSignal(delta: relative ? (m - mean) / mean : m - mean, nights: xs.count)
            }
            return out
        }
        let temp = signal({ $0.tempDev }, relative: false)
        let rhr = signal({ $0.rhr }, relative: false)
        let hrv = signal({ $0.hrv }, relative: true)
        return Phase.allCases.map { PhaseBody(phase: $0, temp: temp[$0], rhr: rhr[$0], hrv: hrv[$0]) }
    }

    /// Nights each phase needs for the luteal shift.
    public static let minShiftNights = 5
    /// The luteal rise counted as normal: a smaller one is noise, a larger one is not explained by the cycle.
    public static let lutealShiftRange = 0.1...0.6

    /// Your own luteal temperature rise: the luteal nights' mean minus the follicular nights', from your logged
    /// cycles. Nil until each phase has `minShiftNights` nights, or when the rise is outside `lutealShiftRange`.
    public static func lutealShift(nights: [Night], periods: [Period], typicalCycle: Int, typicalPeriod: Int) -> Double? {
        let phaseOf = phases(of: nights.map(\.day), periods: periods, typicalCycle: typicalCycle, typicalPeriod: typicalPeriod)
        func mean(_ phase: Phase) -> Double? {
            let xs = nights.filter { phaseOf[$0.day] == phase }.compactMap(\.tempDev)
            return xs.count >= minShiftNights ? xs.reduce(0, +) / Double(xs.count) : nil
        }
        guard let luteal = mean(.luteal), let follicular = mean(.follicular) else { return nil }
        let shift = luteal - follicular
        return lutealShiftRange.contains(shift) ? shift : nil
    }

    /// The luteal shift for each luteal day among `days` (today's included), for the recovery score. Empty when
    /// there is no shift of your own yet.
    public static func lutealShifts(for days: [String], nights: [Night], periods: [Period],
                                    typicalCycle: Int, typicalPeriod: Int) -> [String: Double] {
        guard let shift = lutealShift(nights: nights, periods: periods, typicalCycle: typicalCycle, typicalPeriod: typicalPeriod)
        else { return [:] }
        let phaseOf = phases(of: days, periods: periods, typicalCycle: typicalCycle, typicalPeriod: typicalPeriod)
        return phaseOf.filter { $0.value == .luteal }.mapValues { _ in shift }
    }

    /// The skin temperature deviation the recovery score reads on a luteal night: a rise up to your usual luteal
    /// shift is the cycle, not strain, so only the part above it counts. A drop is left as it is. Nil shift: the
    /// deviation unchanged.
    public static func recoveryTempDev(_ dev: Double?, lutealShift: Double?) -> Double? {
        guard let dev, let lutealShift, dev > 0 else { return dev }
        return max(0, dev - lutealShift)
    }
}

// MARK: - Your last six cycles

extension CycleTracking {

    public struct Cycle: Equatable, Sendable {
        public let start: String
        /// Start to next start; nil for the cycle still running.
        public let length: Int?
        /// Nil when only the period's first day is known.
        public let periodLength: Int?
    }

    public struct Summary: Equatable, Sendable {
        /// Newest first: the cycle still running, then up to six completed ones.
        public let cycles: [Cycle]
        public let averageCycle: Double?
        public let averagePeriod: Double?
        /// Longest minus shortest completed cycle; nil under three.
        public let spread: Int?
        public var regular: Bool? { spread.map { $0 <= irregularSpread } }
    }

    public static func summary(periods: [Period]) -> Summary {
        var completed: [Cycle] = []
        for (a, b) in zip(periods, periods.dropFirst()) {
            guard let n = CyclePhaseEngine.daysBetween(a.start, b.start), plausibleCycle.contains(n) else { continue }
            completed.append(Cycle(start: a.start, length: n, periodLength: a.onlyStart ? nil : a.length))
        }
        let recent = Array(completed.suffix(recentCycles))
        let running = periods.last.map { Cycle(start: $0.start, length: nil, periodLength: $0.onlyStart ? nil : $0.length) }
        let lengths = recent.compactMap(\.length)
        let periodLengths = (recent + (running.map { [$0] } ?? [])).compactMap(\.periodLength)
        return Summary(
            cycles: (running.map { [$0] } ?? []) + recent.reversed(),
            averageCycle: lengths.isEmpty ? nil : Double(lengths.reduce(0, +)) / Double(lengths.count),
            averagePeriod: periodLengths.isEmpty ? nil : Double(periodLengths.reduce(0, +)) / Double(periodLengths.count),
            spread: lengths.count >= 3 ? lengths.max()! - lengths.min()! : nil)
    }
}
