import Foundation

// JetLagCoach.swift — the jet lag plan's inputs and clock rules: the trip, the usual sleep, the pace, the way round
// and how far one night may move the clock.
//
// Pure, deterministic, DB-free. The body clock is followed through one marker, Tmin (the low point of core
// body temperature, about 2.5 h before habitual wake), as a clock hour in UTC. Light after Tmin moves the
// clock earlier, light before it later (the phase response curve). The day-by-day plan is
// `JetLagSchedule.swift`; it is re-planned every morning from the nights slept (`JetLagReading.swift`).
//
// Published science, prototype implementation: not clinically validated. Light, sleep, nap and caffeine timing;
// never a dose or a product. A melatonin time window only when the wearer turned it on.
public enum JetLagCoach {

    // MARK: Inputs

    public enum Pace: String, Codable, CaseIterable, Sendable {
        case light, balanced, aggressive
    }

    /// One trip: where from and to, the flight, and the wearer's three choices.
    public struct Trip: Codable, Equatable, Sendable {
        public var homeZone: String
        public var destZone: String
        public var destName: String
        public var departure: Date
        public var arrival: Date
        /// The sleep wanted at the destination, minutes after local midnight.
        public var destBedMinute: Int
        public var destWakeMinute: Int
        public var pace: Pace
        /// Days of shifting before the flight (0: start on landing).
        public var preDays: Int
        /// Days added to the plan after it was built ("Add a day").
        public var extraDays: Int = 0
        /// The plan home Aura started by itself when the phone came back (`returnLeg`). Optional, so a trip stored
        /// before it existed still loads.
        public var homeward: Bool?
        /// Where home and the destination are, for daylight. Optional, like every field added later.
        public var homePlace: Place?
        public var destPlace: Place?
        /// Stops on the way, in order. A stop of `longStopHours` or more is a leg of its own.
        public var stops: [Stop]?
        /// When the wearer flies home, when known: a short stay keeps home time (`shortStayHours`).
        public var returnAt: Date?
        /// The wearer asked for melatonin timing (off by default): the plan then shows a time window only.
        public var melatonin: Bool?

        public init(homeZone: String, destZone: String, destName: String, departure: Date, arrival: Date,
                    destBedMinute: Int, destWakeMinute: Int, pace: Pace, preDays: Int, extraDays: Int = 0,
                    homeward: Bool? = nil, homePlace: Place? = nil, destPlace: Place? = nil, stops: [Stop]? = nil,
                    returnAt: Date? = nil, melatonin: Bool? = nil) {
            self.homeZone = homeZone; self.destZone = destZone; self.destName = destName
            self.departure = departure; self.arrival = arrival
            self.destBedMinute = destBedMinute; self.destWakeMinute = destWakeMinute
            self.pace = pace; self.preDays = preDays; self.extraDays = extraDays; self.homeward = homeward
            self.homePlace = homePlace; self.destPlace = destPlace; self.stops = stops
            self.returnAt = returnAt; self.melatonin = melatonin
        }
    }

    /// One main sleep.
    public struct Night: Codable, Equatable, Sendable {
        public var start: Date
        public var end: Date
        /// 0...1, when known.
        public var efficiency: Double?
        public init(start: Date, end: Date, efficiency: Double? = nil) {
            self.start = start; self.end = end; self.efficiency = efficiency
        }
        public var minutes: Double { end.timeIntervalSince(start) / 60 }
    }

    /// What one plan night brought: the sleep (nil when the strap saw none), whether something other than the
    /// clock explains a bad night, whether recovery was low the next morning, and the light tasks logged.
    public struct NightReport: Codable, Equatable, Sendable {
        public var night: Night?
        public var confounded: Bool
        public var recoveryLow: Bool
        public var tasksDone: Int
        public init(night: Night?, confounded: Bool = false, recoveryLow: Bool = false, tasksDone: Int = 0) {
            self.night = night; self.confounded = confounded; self.recoveryLow = recoveryLow; self.tasksDone = tasksDone
        }
    }

    /// The wearer's usual sleep, from the nights before the trip.
    public struct Baseline: Codable, Equatable, Sendable {
        /// Tmin, as a clock hour in UTC.
        public var tminUTC: Double
        /// Hours from Tmin to waking, and from going to sleep to Tmin.
        public var tminToWake: Double
        public var sleepToTmin: Double
        public var usualMinutes: Double
        public var usualEfficiency: Double?
        /// How much the middle of sleep wanders, hours (standard deviation).
        public var spread: Double
        public var nights: Int
        /// Early, balanced, late or irregular.
        public var chronotype: Chronotype
    }

    public enum Chronotype: String, Codable, Sendable { case early, balanced, late, irregular }

    /// Nights needed before a plan is built, and the nights read.
    public static let minNights = 7
    public static let baselineNights = 14
    /// Tmin sits about this long before habitual wake.
    public static let tminBeforeWake = 2.5

    /// The usual sleep from recent nights (the newest `baselineNights`), in the home time zone. Nil below
    /// `minNights`.
    public static func baseline(nights: [Night], home: TimeZone) -> Baseline? {
        let recent = Array(nights.sorted { $0.end < $1.end }.suffix(baselineNights))
            .filter { $0.minutes >= 180 && $0.minutes <= 960 }
        guard recent.count >= minNights else { return nil }
        let mids = recent.map { utcHour($0.start.addingTimeInterval($0.end.timeIntervalSince($0.start) / 2)) }
        let wakes = recent.map { utcHour($0.end) }
        let mid = circularMean(mids), wake = circularMean(wakes)
        let spread = circularSD(mids, around: mid)
        let minutes = recent.map(\.minutes).reduce(0, +) / Double(recent.count)
        let effs = recent.compactMap(\.efficiency)
        let tmin = wrap24(wake - tminBeforeWake)
        let localMid = wrap24(mid + Double(home.secondsFromGMT(for: recent.last!.end)) / 3600)
        let chronotype: Chronotype = spread > 1.5 ? .irregular : localMid < 3 ? .early : localMid > 4.5 ? .late : .balanced
        return Baseline(tminUTC: tmin, tminToWake: tminBeforeWake, sleepToTmin: minutes / 60 - tminBeforeWake,
                        usualMinutes: minutes, usualEfficiency: effs.isEmpty ? nil : effs.reduce(0, +) / Double(effs.count),
                        spread: spread, nights: recent.count, chronotype: chronotype)
    }

    // MARK: The plan

    public enum Direction: String, Codable, Sendable { case advance, delay, none }

    /// Hours a day the clock is moved at each pace. Earlier (eastward) is harder than later.
    public static func rate(_ pace: Pace, _ direction: Direction) -> Double {
        switch (direction, pace) {
        case (.advance, .light): 0.75
        case (.advance, .balanced): 1.0
        case (.advance, .aggressive): 1.4
        case (.delay, .light): 1.0
        case (.delay, .balanced): 1.5
        case (.delay, .aggressive): 2.0
        case (.none, _): 1
        }
    }

    /// The most the body clock moves in one day. Field rates after real flights are about 57 min a day
    /// eastward and 92 min a day westward (cited in Eastman et al. 2005); CDC Yellow Book 2026 gives 1 h and
    /// 1.5 h as the rule of thumb.
    public static let advanceLimit = 1.0
    public static let delayLimit = 1.5

    /// The planned move per day: the pace's rate for this wearer, never above the daily limit.
    public static func step(_ pace: Pace, _ direction: Direction, _ baseline: Baseline) -> Double {
        switch direction {
        case .none: 0
        case .advance: min(advanceLimit, rate(pace, .advance) * personal(baseline))
        case .delay: min(delayLimit, rate(pace, .delay) * personal(baseline))
        }
    }

    /// The way round from the clock hour `from` to `to` (UTC hours): the one with fewer days at the planned
    /// step, a tie going to delaying, which is the easier direction for a clock longer than 24 h (Eastman et
    /// al. 2005). At 1 h and 1.5 h a day the long way west wins from about 9.6 h east. Under half an hour: none.
    public static func way(from: Double, to: Double, pace: Pace, baseline: Baseline) -> (direction: Direction, hours: Double) {
        let d = signedDiff(to, from)
        if abs(d) < 0.5 { return (.none, 0) }
        let advance = d < 0 ? -d : 24 - d, delay = 24 - advance
        let advanceDays = ceil(advance / step(pace, .advance, baseline) - 1e-9)
        let delayDays = ceil(delay / step(pace, .delay, baseline) - 1e-9)
        return advanceDays < delayDays ? (.advance, advance) : (.delay, delay)
    }

    /// The Tmin hour (UTC) that `wakeMinute` local time in `zone` asks for at `at`.
    static func targetHour(wakeMinute: Int, zone: TimeZone, at: Date, baseline: Baseline) -> Double {
        wrap24(Double(wakeMinute) / 60 - baseline.tminToWake - Double(zone.secondsFromGMT(for: at)) / 3600)
    }

    /// The direction and size of the shift from the usual clock to the one the destination schedule needs.
    public static func shift(trip: Trip, baseline: Baseline) -> (direction: Direction, hours: Double) {
        let dest = TimeZone(identifier: trip.destZone) ?? .gmt
        let target = targetHour(wakeMinute: trip.destWakeMinute, zone: dest, at: trip.arrival, baseline: baseline)
        return way(from: baseline.tminUTC, to: target, pace: trip.pace, baseline: baseline)
    }

    /// How much one measured night counts. Clock estimates from sleep and activity err by 2.5 to 2.8 h on
    /// disrupted schedules (Huang et al. 2021), so a night moves the estimate by half its error and by at most an
    /// hour. Both figures are product choices.
    public static let nightWeight = 0.5
    public static let maxNightCorrection = 1.0

    /// The clock's move over one night, hours later (negative: earlier): the planned move plus the weighted
    /// error of the measured wake (`error`, measured Tmin minus planned, hours), never past the daily limits
    /// either way. So one odd night cannot move the clock more than the body can move in a day.
    public static func nightMove(planned: Double, error: Double) -> Double {
        let correction = max(-maxNightCorrection, min(maxNightCorrection, nightWeight * error))
        return max(-advanceLimit, min(delayLimit, planned + correction))
    }

    /// Real trips keep about this share of the planned pace (a missed light window, a late dinner).
    public static let realistic = 0.9

    /// Nights a plan runs: enough to move `hours` at the realistic pace, and one more to confirm the second
    /// night on the new schedule.
    public static func nights(hours: Double, rate: Double) -> Int {
        rate > 0 && hours >= 0.5 ? Int(ceil(hours / (rate * realistic) - 0.001)) + 1 : 1
    }

    /// Each pace and the days it takes, slowed when the usual sleep is irregular or short of nights.
    public static func options(trip: Trip, baseline: Baseline) -> [(pace: Pace, days: Int)] {
        let s = shift(trip: trip, baseline: baseline)
        return Pace.allCases.map { p in
            (p, s.direction == .none ? 0 : max(trip.preDays + 2, nights(hours: s.hours, rate: step(p, s.direction, baseline))))
        }
    }

    /// Less data or a wandering sleep means a slower, safer pace.
    static func personal(_ b: Baseline) -> Double {
        (b.nights < baselineNights ? 0.9 : 1) * (b.spread > 1.5 ? 0.85 : 1)
    }

    // MARK: Clock maths

    static func utcHour(_ d: Date) -> Double {
        let s = d.timeIntervalSince1970.truncatingRemainder(dividingBy: 86_400)
        return wrap24((s < 0 ? s + 86_400 : s) / 3600)
    }

    static func wrap24(_ h: Double) -> Double {
        var x = h.truncatingRemainder(dividingBy: 24); if x < 0 { x += 24 }; return x
    }

    /// `a - b` on the 24-hour circle, in (-12, 12].
    static func signedDiff(_ a: Double, _ b: Double) -> Double {
        var d = wrap24(a - b); if d > 12 { d -= 24 }; return d
    }

    /// The first moment after `after` whose UTC clock hour is `hour`.
    static func occurrence(ofUTCHour hour: Double, after: Date) -> Date {
        let base = after.timeIntervalSince1970
        let day = (base / 86_400).rounded(.down) * 86_400
        var t = day + hour * 3600
        while t < base { t += 86_400 }
        return Date(timeIntervalSince1970: t)
    }

    static func circularMean(_ hours: [Double]) -> Double {
        let a = hours.map { $0 / 24 * 2 * .pi }
        return wrap24(atan2(a.map(sin).reduce(0, +), a.map(cos).reduce(0, +)) / (2 * .pi) * 24)
    }

    static func circularSD(_ hours: [Double], around mean: Double) -> Double {
        guard hours.count > 1 else { return 0 }
        let v = hours.map { pow(signedDiff($0, mean), 2) }.reduce(0, +) / Double(hours.count - 1)
        return sqrt(v)
    }
}
