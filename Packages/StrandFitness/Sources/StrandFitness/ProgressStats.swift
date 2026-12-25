import Foundation

/// The numbers behind "does it work" (plan §9.6), from data Aura already keeps, on the phone only: each week's
/// healthy habits from 4 weeks before trophies started to 12 weeks after, and the warning signs to watch.
public enum ProgressStats {
    /// One calendar week.
    public struct Week: Equatable, Sendable {
        public let start: Date
        public var nights = 0
        public var worn = 0
        public var sessions = 0
        /// Days with a score and no session.
        public var rest = 0
        public var green = 0
        public var bigDays = 0
        /// Sessions on a red-Charge day (a warning sign when it rises).
        public var redSessions = 0
        /// How far bedtimes sit from the week's mean, in minutes (standard deviation); nil under 2 bedtimes.
        public var bedtimeSpread: Double?
    }

    /// The 16 weeks around `start` (4 before it, 12 from it), whole weeks only: one still running is left out.
    public static func weeks(_ s: TrophySources, worn: [Date], start: Date, now: Date, calendar cal: Calendar) -> [Week] {
        guard let first = cal.dateInterval(of: .weekOfYear, for: start)?.start else { return [] }
        var out: [Week] = []
        for i in -4..<12 {
            guard let from = cal.date(byAdding: .weekOfYear, value: i, to: first),
                  let to = cal.date(byAdding: .weekOfYear, value: 1, to: from), to <= now else { continue }
            let range = from..<to
            var w = Week(start: from)
            let days = s.days.filter { range.contains($0.date) }
            let sessions = s.sessions.map(\.start).filter { range.contains($0) }
            let trained = Set(sessions.map { cal.startOfDay(for: $0) })
            let red = Set(days.filter { ($0.recovery ?? 100) < TrophySources.red }.map { cal.startOfDay(for: $0.date) })
            w.nights = days.filter { ($0.sleepMin ?? 0) >= TrophySources.fullNightMin }.count
            w.worn = Set(worn.filter { range.contains($0) }.map { cal.startOfDay(for: $0) }).count
            w.sessions = sessions.count
            w.rest = days.filter { ($0.recovery != nil || $0.strain != nil) && !trained.contains(cal.startOfDay(for: $0.date)) }.count
            w.green = days.filter { ($0.recovery ?? 0) >= TrophySources.green }.count
            w.bigDays = days.filter { ($0.strain ?? 0) >= TrophySources.bigDay }.count
            w.redSessions = sessions.filter { red.contains(cal.startOfDay(for: $0)) }.count
            w.bedtimeSpread = spread(s.sleepOnsets.filter { range.contains($0) }, calendar: cal)
            out.append(w)
        }
        return out
    }

    /// Weekly averages over a span of weeks; nil fields when no week in it has the value.
    public struct Average: Equatable, Sendable {
        public let weeks: Int
        public let nights, worn, sessions, rest, green, bigDays, redSessions: Double
        public let bedtimeSpread: Double?
    }

    /// The averages of the weeks from `from` (0 = the week trophies started; -4 = four weeks before) up to `to`.
    public static func average(_ weeks: [Week], start: Date, from: Int, to: Int, calendar cal: Calendar) -> Average? {
        guard let first = cal.dateInterval(of: .weekOfYear, for: start)?.start,
              let lo = cal.date(byAdding: .weekOfYear, value: from, to: first),
              let hi = cal.date(byAdding: .weekOfYear, value: to, to: first) else { return nil }
        let span = weeks.filter { $0.start >= lo && $0.start < hi }
        guard !span.isEmpty else { return nil }
        let n = Double(span.count)
        func mean(_ k: KeyPath<Week, Int>) -> Double { Double(span.map { $0[keyPath: k] }.reduce(0, +)) / n }
        let spreads = span.compactMap(\.bedtimeSpread)
        return Average(weeks: span.count, nights: mean(\.nights), worn: mean(\.worn), sessions: mean(\.sessions), rest: mean(\.rest),
                       green: mean(\.green), bigDays: mean(\.bigDays), redSessions: mean(\.redSessions),
                       bedtimeSpread: spreads.isEmpty ? nil : spreads.reduce(0, +) / Double(spreads.count))
    }

    /// Week `number` after trophies started, 1-based, for the retention row (worn days in weeks 1, 2, 4, 8 and 12).
    public static func week(_ weeks: [Week], start: Date, number: Int, calendar cal: Calendar) -> Week? {
        guard let first = cal.dateInterval(of: .weekOfYear, for: start)?.start,
              let at = cal.date(byAdding: .weekOfYear, value: number - 1, to: first) else { return nil }
        return weeks.first { $0.start == at }
    }

    /// Minutes from noon, so bedtimes either side of midnight stay close.
    static func spread(_ onsets: [Date], calendar cal: Calendar) -> Double? {
        guard onsets.count >= 2 else { return nil }
        let mins = onsets.map { o -> Double in
            let c = cal.dateComponents([.hour, .minute], from: o)
            return Double(((c.hour ?? 0) + 12) % 24 * 60 + (c.minute ?? 0))
        }
        let mean = mins.reduce(0, +) / Double(mins.count)
        return (mins.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(mins.count)).squareRoot()
    }
}
