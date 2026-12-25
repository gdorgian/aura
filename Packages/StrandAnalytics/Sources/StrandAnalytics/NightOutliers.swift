import Foundation

// NightOutliers.swift — an unusual night on a measure sheet's chart, and what likely went with it.
//
// A night is unusual when its value sits outside the wearer's own normal (`PersonalNormal`, the band the chart
// draws). Only the most unusual few in view get a label (`pick`). For each, `happened` lists what Aura knows took
// place that night, and `rank` orders it: the wearer's own answer first, then a habit their own days link to the
// measure in that direction (`PersonalInsights`), then what usually moves the measure that way.
//
// Nights are keyed by the day they end (the wake day W). What shaped the night came the evening before, so events
// count from noon of W − 1 to that night's sleep onset, the window the Recovery and Sleep timelines read. An event
// on the evening of W belongs to the next night.
//
// Nothing here says "because". Every line it feeds says "likely".

/// The overnight measures a sheet can mark.
public enum NightMeasure: String, Sendable, CaseIterable {
    case hrv, restingPulse, breathing, skinTemp, bloodOxygen, asleep, deep, rem, efficiency, wakes
}

/// Something that took place around one night, which can move its numbers.
public enum NightCause: String, Codable, Sendable, CaseIterable {
    // In the order a tie is broken: the stronger, more common movers first.
    case illness, alcohol, lateBedtime, hardDay, lateMeal, lateCaffeine, travel, warmSkin

    /// Which way the cause usually moves a measure (+1 up, −1 down), or nil when it has no known pull on it.
    public func push(_ m: NightMeasure) -> Int? {
        switch m {
        case .hrv: return -1
        case .restingPulse: return 1
        case .breathing: return [.illness, .alcohol, .travel, .warmSkin].contains(self) ? 1 : nil
        case .skinTemp: return [.illness, .alcohol, .hardDay, .lateMeal, .travel].contains(self) ? 1 : nil
        case .bloodOxygen: return [.illness, .alcohol, .travel].contains(self) ? -1 : nil
        case .asleep: return [.illness, .lateBedtime, .lateCaffeine, .travel].contains(self) ? -1 : nil
        case .deep:
            if self == .hardDay { return 1 }
            return [.illness, .alcohol, .lateMeal, .lateCaffeine, .warmSkin].contains(self) ? -1 : nil
        case .rem: return [.alcohol, .lateBedtime, .lateCaffeine, .travel].contains(self) ? -1 : nil
        case .efficiency: return [.illness, .alcohol, .lateMeal, .lateCaffeine, .travel, .warmSkin].contains(self) ? -1 : nil
        case .wakes: return [.illness, .alcohol, .lateMeal, .lateCaffeine, .travel, .warmSkin].contains(self) ? 1 : nil
        }
    }
}

/// What Aura knows about the wearer's evenings and nights, gathered once per sheet.
public struct NightEvidence: Sendable {
    /// A logged event: an answer or a timed entry.
    public struct Event: Equatable, Sendable {
        public let cause: NightCause
        /// The day it was logged on (`yyyy-MM-dd`).
        public let day: String
        /// When it happened (unix seconds), when the log carries a time.
        public let time: Int?
        public init(cause: NightCause, day: String, time: Int? = nil) {
            self.cause = cause; self.day = day; self.time = time
        }
    }

    public var events: [Event]
    /// Evening day → sleep onset of the main night that started that evening (unix seconds).
    public var bedtimes: [String: Int]
    /// Evening day → minutes that bedtime sat after the usual one (`PersonalInsights.bedtimeLateness`).
    public var bedLateMin: [String: Double]
    /// Days in the top third of the wearer's own Effort, keyed by the day it was spent.
    public var hardDays: Set<String>
    /// Wake days whose skin temperature sat above its own normal.
    public var warmNights: Set<String>
    /// Days on a trip (the jet lag plan).
    public var travelDays: Set<String>

    public init(events: [Event] = [], bedtimes: [String: Int] = [:], bedLateMin: [String: Double] = [:],
                hardDays: Set<String> = [], warmNights: Set<String> = [], travelDays: Set<String> = []) {
        self.events = events; self.bedtimes = bedtimes; self.bedLateMin = bedLateMin
        self.hardDays = hardDays; self.warmNights = warmNights; self.travelDays = travelDays
    }
}

/// One thing that took place around a night.
public struct NightFinding: Equatable, Sendable {
    public let cause: NightCause
    /// When it happened (unix seconds): the bedtime for a late bedtime, the last entry for a log.
    public let time: Int?
    /// For a late bedtime: minutes after the usual one.
    public let lateMin: Double?
    public init(cause: NightCause, time: Int? = nil, lateMin: Double? = nil) {
        self.cause = cause; self.time = time; self.lateMin = lateMin
    }
}

/// The wearer's own answer about one night, kept for good.
public struct NightAnswer: Codable, Equatable, Sendable {
    /// "That fits": the cause the wearer agreed with.
    public var confirmed: NightCause?
    /// "Not that": causes the wearer turned down for this night.
    public var rejected: Set<NightCause>
    public init(confirmed: NightCause? = nil, rejected: Set<NightCause> = []) {
        self.confirmed = confirmed; self.rejected = rejected
    }
}

public enum NightOutliers {
    /// A bedtime this many minutes after the usual one counts as late.
    public static let lateBedtimeMin = 60.0
    /// Labels on one chart at most, so it stays readable.
    public static let labelCap = 3
    /// Without a known sleep onset, the evening window closes at 04:00 of the wake day.
    static let fallbackCloseHour = 4

    /// The most unusual readings, most unusual first, at most `cap`: those outside their own normal, by how far
    /// past its edge they sit in standard deviations. Returns indices into `points`.
    public static func pick(_ points: [(value: Double, normal: PersonalNormal?)], cap: Int = labelCap) -> [Int] {
        let scored: [(index: Int, beyond: Double)] = points.indices.compactMap { i in
            guard let n = points[i].normal else { return nil }
            let v = points[i].value
            let sd = max((n.high - n.low) / 2, .ulpOfOne)
            if v > n.high { return (i, (v - n.high) / sd) }
            if v < n.low { return (i, (n.low - v) / sd) }
            return nil
        }
        // Ties go to the later night.
        return scored.sorted { $0.beyond != $1.beyond ? $0.beyond > $1.beyond : $0.index > $1.index }
            .prefix(cap).map(\.index)
    }

    /// What Aura knows took place around the night that ended on `wakeDay`, one finding per cause.
    /// Logged events count from noon of the day before to that night's sleep onset; an answer with no time
    /// counts when it was given for that evening. Feeling ill counts on the evening or the wake day; a trip on
    /// either; Effort on the evening's day; skin temperature on the night itself.
    public static func happened(wakeDay: String, evidence e: NightEvidence, calendar: Calendar = .current) -> [NightFinding] {
        guard let evening = CorrelationEngine.shiftDay(wakeDay, by: -1),
              let wakeStart = dayStart(wakeDay, calendar: calendar),
              let eveningStart = dayStart(evening, calendar: calendar) else { return [] }
        let open = Int(eveningStart.timeIntervalSince1970) + 12 * 3600
        let close = e.bedtimes[evening] ?? Int(wakeStart.timeIntervalSince1970) + fallbackCloseHour * 3600
        var logged = Set<NightCause>(), times: [NightCause: Int] = [:]
        for event in e.events {
            let counts: Bool
            if event.cause == .illness || event.cause == .travel {
                counts = event.day == evening || event.day == wakeDay
            } else if let t = event.time {
                counts = t >= open && t < close
            } else {
                counts = event.day == evening
            }
            guard counts else { continue }
            logged.insert(event.cause)
            if let t = event.time { times[event.cause] = max(times[event.cause] ?? t, t) }
        }
        if e.travelDays.contains(evening) || e.travelDays.contains(wakeDay) { logged.insert(.travel) }
        var out = logged.map { NightFinding(cause: $0, time: times[$0]) }
        if let late = e.bedLateMin[evening], late >= lateBedtimeMin {
            out.append(NightFinding(cause: .lateBedtime, time: e.bedtimes[evening], lateMin: late))
        }
        if e.hardDays.contains(evening) { out.append(NightFinding(cause: .hardDay)) }
        if e.warmNights.contains(wakeDay) { out.append(NightFinding(cause: .warmSkin)) }
        return out.sorted { order($0.cause) < order($1.cause) }
    }

    /// The findings split into the likely ones, most likely first, and the rest of the night.
    /// - Parameters:
    ///   - above: the reading sat above its normal (false: below).
    ///   - links: the wearer's own links for this measure, by cause: the signed size of the change on days with
    ///     it (`PersonalInsight.cohensD` with the sign of its `delta`). Only a link in the reading's direction counts.
    ///   - answer: the wearer's answer for this night, which wins.
    public static func rank(_ found: [NightFinding], measure: NightMeasure, above: Bool,
                            links: [NightCause: Double] = [:], answer: NightAnswer? = nil)
        -> (likely: [NightFinding], also: [NightFinding]) {
        let way = above ? 1 : -1
        // Warm skin is the skin temperature sheet's own reading, not a cause of it.
        let found = measure == .skinTemp ? found.filter { $0.cause != .warmSkin } : found
        func score(_ f: NightFinding) -> Double? {
            if answer?.rejected.contains(f.cause) == true { return nil }
            if answer?.confirmed == f.cause { return 1_000 }
            if let link = links[f.cause], (link > 0 ? 1 : -1) == way { return 100 + abs(link) }
            if f.cause.push(measure) == way { return 10 - Double(order(f.cause)) / 10 }
            return nil
        }
        let likely = found.compactMap { f in score(f).map { (f, $0) } }.sorted { $0.1 > $1.1 }.map(\.0)
        let causes = Set(likely.map(\.cause))
        return (likely, found.filter { !causes.contains($0.cause) })
    }

    private static func order(_ c: NightCause) -> Int { NightCause.allCases.firstIndex(of: c) ?? 0 }

    private static func dayStart(_ key: String, calendar: Calendar) -> Date? {
        let p = key.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: p[0], month: p[1], day: p[2]))
    }
}
