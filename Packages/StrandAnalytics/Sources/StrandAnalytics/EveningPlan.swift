import Foundation

/// Tonight's bedtime and how long until it, for every place that says one (`Night.tonight`): the alarm row, the
/// Bedtime tile, Energy, Nutrition, the wind-down card, the Live Activity and the bedtime notice, so none disagree.
/// The time comes from what Aura already says: the night counted back from the alarm when one is
/// set, otherwise the advice of the bedtime tile (`NoopTodayTileSheet.advice`).
public enum EveningPlan {
    public struct LightsOut: Equatable, Sendable {
        public let at: Date
        /// The night's sleep need it is counted back with.
        public let needMin: Double
        /// True when the time to fall asleep is counted in, so it is lights out; false, it is the time to be asleep.
        public let lights: Bool
        /// The alarm it is counted back from; nil when it comes from the bedtime advice.
        public let alarm: Date?

        public init(at: Date, needMin: Double, lights: Bool, alarm: Date?) {
            self.at = at
            self.needMin = needMin
            self.lights = lights
            self.alarm = alarm
        }
    }

    /// What tonight's bedtime is counted from.
    public struct Night: Equatable, Sendable {
        public let needMin: Double
        public let latencyMin: Double?
        /// The advice's minute of the day, for a night without an alarm; nil before the first night.
        public let adviceMinute: Int?
        /// When the last night ended: an alarm soon after it is not tonight's.
        public let wokeAt: Date?
        /// The jet lag plan's next sleep. An alarm at its end is the plan's own, and its bedtime is the plan's.
        public let planned: DateInterval?

        public init(needMin: Double, latencyMin: Double? = nil, adviceMinute: Int?, wokeAt: Date?, planned: DateInterval? = nil) {
            self.needMin = needMin
            self.latencyMin = latencyMin
            self.adviceMinute = adviceMinute
            self.wokeAt = wokeAt
            self.planned = planned
        }

        public func tonight(alarm: Date?, now: Date = Date(), calendar: Calendar = .current) -> LightsOut? {
            if let alarm, let planned, alarm > now, abs(alarm.timeIntervalSince(planned.end)) < 60 {
                return LightsOut(at: planned.start, needMin: planned.duration / 60, lights: false, alarm: alarm)
            }
            // Counted back to before this day had even begun: a short daytime alarm, not the coming night's.
            let ends = alarm.flatMap { alarm in
                wokeAt.map { alarm.addingTimeInterval(-(needMin + (latencyMin ?? 0)) * 60).timeIntervalSince($0) < shortestDay } == true
                    ? nil : alarm
            }
            return lightsOut(alarm: ends, needMin: needMin, latencyMin: latencyMin, adviceMinute: adviceMinute, now: now,
                             calendar: calendar)
        }

        /// The sleep an alarm takes from the coming night.
        public struct Cost: Equatable, Sendable {
            /// Whole five minutes of the need missed.
            public let minutes: Int
            /// The advised bedtime this counts from; nil once it has passed and the count runs from now.
            public let bed: Date?
            /// Asleep by then, the alarm costs nothing.
            public let free: Date
        }

        /// What `alarm` costs asleep at the advised bedtime, or from now when that has passed. Nil when it costs under ten
        /// minutes, when it is not the coming night's, on the jet lag plan's own alarm and before the first night.
        public func cost(alarm: Date, now: Date = Date(), calendar: Calendar = .current) -> Cost? {
            guard let adviceMinute, let night = tonight(alarm: alarm, now: now, calendar: calendar), night.alarm != nil,
                  night.at != planned?.start,
                  let advised = lightsOut(alarm: nil, needMin: needMin, latencyMin: nil, adviceMinute: adviceMinute, now: now, calendar: calendar)?.at
            else { return nil }
            let bed = advised > now && advised < alarm ? advised : nil
            let missed = needMin - alarm.timeIntervalSince(bed ?? now) / 60
            guard missed >= 10 else { return nil }
            return Cost(minutes: Int((min(missed, needMin) / 5).rounded()) * 5, bed: bed, free: night.at)
        }
    }

    /// A bedtime closer than this to the last wake belongs to a nap or an errand, not to the next night.
    static let shortestDay: TimeInterval = 6 * 3600

    public enum Countdown: Equatable, Sendable {
        /// Whole minutes left, at least one.
        case left(minutes: Int)
        /// The time has come or gone by a little: it is simply time for bed.
        case now
    }

    /// The evening starts this long before lights out: nothing counts down at lunch.
    public static let evening: TimeInterval = 3 * 3600
    /// How long after it "time for bed" is still said, then nothing.
    public static let after: TimeInterval = 2 * 3600

    /// The alarm's bedtime when it rings within a day and the need is known, else the advice's minute of the day.
    public static func lightsOut(alarm: Date?, needMin: Double, latencyMin: Double?, adviceMinute: Int?, now: Date,
                                 calendar: Calendar = .current) -> LightsOut? {
        guard needMin > 0 else { return nil }
        if let alarm, alarm > now, alarm.timeIntervalSince(now) < 24 * 3600 {
            return LightsOut(at: alarm.addingTimeInterval(-(needMin + (latencyMin ?? 0)) * 60), needMin: needMin,
                             lights: latencyMin != nil, alarm: alarm)
        }
        guard let adviceMinute else { return nil }
        // The next one, or the one just passed: a 00:30 bedtime belongs to the evening before it.
        let midnight = calendar.startOfDay(for: now)
        let next = (-1...1).compactMap { day in
            calendar.date(byAdding: .day, value: day, to: midnight).flatMap {
                calendar.date(bySettingHour: adviceMinute / 60, minute: adviceMinute % 60, second: 0, of: $0)
            }
        }.first { $0.addingTimeInterval(after) > now }
        return next.map { LightsOut(at: $0, needMin: needMin, lights: false, alarm: nil) }
    }

    /// Nil outside the evening; never a negative number.
    public static func countdown(to at: Date, now: Date) -> Countdown? {
        let left = at.timeIntervalSince(now)
        if left > evening || left <= -after { return nil }
        return left > 0 ? .left(minutes: Int((left / 60).rounded(.up))) : .now
    }
}
