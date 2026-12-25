import Foundation

/// A week, month or year target: distance, time, climbing or sessions, for one sport or all of them,
/// read against where you should be by now (Strava's goal graphs: done, the pace line, what is left).
public struct PeriodGoal: Codable, Equatable, Identifiable, Sendable {
    public enum Period: String, Codable, CaseIterable, Sendable { case week, month, year }
    public enum Metric: String, Codable, CaseIterable, Sendable { case distance, time, climb, sessions }

    public var id: String
    public var period: Period
    public var metric: Metric
    /// A display sport name ("Running"), or nil for every sport.
    public var sport: String?
    /// Metres, seconds, metres climbed or a session count.
    public var target: Double
    public var createdAt: Date

    public init(id: String = UUID().uuidString, period: Period, metric: Metric, sport: String?, target: Double,
                createdAt: Date = Date()) {
        self.id = id; self.period = period; self.metric = metric; self.sport = sport
        self.target = target; self.createdAt = createdAt
    }

    /// How a sport is naturally counted: ground for those that cover it, sessions for lifting, time
    /// for everything else (nobody counts a dance in kilometres).
    public static func naturalMetric(for sport: String?) -> Metric {
        guard let name = sport?.lowercased() else { return .time }
        if ["run", "cycl", "bik", "ride", "walk", "hik", "ski", "row"].contains(where: name.contains) { return .distance }
        if ["strength", "lift", "weight"].contains(where: name.contains) { return .sessions }
        return .time
    }

    /// One session, as a goal reads it.
    public struct Session: Equatable, Sendable {
        public let start: Date
        public let durationS: Double
        public let distanceM: Double
        public let climbM: Double
        public let sport: String
        public init(start: Date, durationS: Double, distanceM: Double, climbM: Double, sport: String) {
            self.start = start; self.durationS = durationS; self.distanceM = distanceM
            self.climbM = climbM; self.sport = sport
        }
    }

    public struct Progress: Equatable, Sendable {
        public let interval: DateInterval
        public let done: Double
        public let target: Double
        /// Where an even pace would have you by now.
        public let expected: Double
        /// Share of the period gone, 0...1.
        public let elapsed: Double
        /// Whole days left including today.
        public let daysLeft: Int
        /// Cumulative total at the end of each day so far, for the graph.
        public let daily: [Double]
        public var fraction: Double { target > 0 ? done / target : 0 }
        public var complete: Bool { done >= target }
        public var ahead: Double { done - expected }
        public var remaining: Double { max(0, target - done) }
        /// What each remaining day needs, today included.
        public var perDay: Double { daysLeft > 0 ? remaining / Double(daysLeft) : remaining }
    }

    public func interval(containing date: Date, calendar cal: Calendar = .current) -> DateInterval {
        let c: Calendar.Component = period == .week ? .weekOfYear : period == .month ? .month : .year
        return cal.dateInterval(of: c, for: date) ?? DateInterval(start: date, duration: 86_400)
    }

    public func value(_ s: Session) -> Double {
        switch metric {
        case .distance: s.distanceM
        case .time: s.durationS
        case .climb: s.climbM
        case .sessions: 1
        }
    }

    public func matches(_ s: Session) -> Bool { sport == nil || s.sport == sport }

    public func progress(_ sessions: [Session], now: Date, calendar cal: Calendar = .current) -> Progress {
        progress(sessions, in: interval(containing: now, calendar: cal), now: now, calendar: cal)
    }

    /// Progress over a given period; a past one reads as finished.
    public func progress(_ sessions: [Session], in span: DateInterval, now: Date, calendar cal: Calendar = .current) -> Progress {
        let inside = sessions.filter { matches($0) && $0.start >= span.start && $0.start < span.end }
        let done = inside.reduce(0) { $0 + value($1) }
        let clock = min(max(now, span.start), span.end)
        let elapsed = span.duration > 0 ? clock.timeIntervalSince(span.start) / span.duration : 1
        let todayStart = cal.startOfDay(for: clock)
        let daysLeft = clock >= span.end ? 0
            : max(1, (cal.dateComponents([.day], from: todayStart, to: span.end).day ?? 0))
        var daily: [Double] = []
        var day = span.start, total = 0.0
        while day < min(span.end, cal.date(byAdding: .day, value: 1, to: todayStart) ?? span.end) {
            let next = cal.date(byAdding: .day, value: 1, to: day) ?? span.end
            total += inside.filter { $0.start >= day && $0.start < next }.reduce(0) { $0 + value($1) }
            daily.append(total)
            day = next
        }
        return Progress(interval: span, done: done, target: target, expected: target * elapsed,
                        elapsed: elapsed, daysLeft: daysLeft, daily: daily)
    }

    /// "Keep steady" and "Build": the average of the last few finished periods, and ten percent more,
    /// rounded the way a person would say them. Nil with no history to go on.
    public static func suggestions(period: Period, metric: Metric, sport: String?, sessions: [Session],
                                   now: Date, calendar cal: Calendar = .current) -> (steady: Double, build: Double)? {
        let probe = PeriodGoal(period: period, metric: metric, sport: sport, target: 1)
        let lookback = period == .week ? 4 : period == .month ? 3 : 1
        var totals: [Double] = []
        var cursor = probe.interval(containing: now, calendar: cal).start
        for _ in 0..<lookback {
            guard let prev = cal.date(byAdding: .day, value: -1, to: cursor) else { break }
            let span = probe.interval(containing: prev, calendar: cal)
            totals.append(sessions.filter { probe.matches($0) && $0.start >= span.start && $0.start < span.end }
                .reduce(0) { $0 + probe.value($1) })
            cursor = span.start
        }
        var avg = totals.isEmpty ? 0 : totals.reduce(0, +) / Double(totals.count)
        if avg <= 0, period == .year {
            // No full year yet: this year so far, carried to its end.
            let span = probe.interval(containing: now, calendar: cal)
            let soFar = sessions.filter { probe.matches($0) && $0.start >= span.start && $0.start < now }
                .reduce(0) { $0 + probe.value($1) }
            let gone = now.timeIntervalSince(span.start) / span.duration
            if gone > 0.05 { avg = soFar / gone }
        }
        guard avg > 0 else { return nil }
        let steady = nice(avg, metric)
        // Build is about ten percent more, and always at least one step above steady.
        return (steady, max(nice(avg * 1.1, metric), steady + step(steady, metric)))
    }

    /// The rounding step for a figure of this size: fine enough that ten percent still shows.
    public static func step(_ v: Double, _ metric: Metric) -> Double {
        switch metric {
        case .distance: v < 50_000 ? 1_000 : v < 200_000 ? 5_000 : v < 1_000_000 ? 25_000 : 100_000
        case .time: v < 3 * 3600 ? 900 : v < 20 * 3600 ? 1800 : v < 100 * 3600 ? 3600 : 3600 * 5
        case .climb: v < 1000 ? 50 : v < 10_000 ? 250 : 1000
        case .sessions: 1
        }
    }

    /// 23.4 km → 23 km, 3 h 10 m → 3 h, 4.3 sessions → 4.
    public static func nice(_ v: Double, _ metric: Metric) -> Double {
        let s = step(v, metric)
        return max(s, (v / s).rounded() * s)
    }
}
