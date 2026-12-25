import Foundation
import WhoopStore

// TravelZones.swift — travel noticed from the phone's time zone history.
//
// Pure, DB-free. The history (`TimeZoneRow`, oldest first) holds one row per zone the phone moved into. Two
// zones are compared by their offsets at the same instant, so daylight saving never reads as travel: a row
// stored in winter is not compared with a summer offset.
public enum TravelZones {

    /// A change of at least this many hours is a trip worth a plan.
    public static let minimumHours = 3.0
    /// A setup treats a change as the flight it plans for only this long after it.
    public static let recentDays = 21.0

    public struct Change: Equatable, Sendable {
        public var from: TimeZoneRow
        public var to: TimeZoneRow
        /// Hours the new zone is ahead of the old one at the change (negative: behind).
        public var hours: Double
        public var at: Date { Date(timeIntervalSince1970: TimeInterval(to.since)) }
    }

    /// The row in effect at `t`: the newest that started at or before it, else the first.
    public static func zone(at t: Date, in history: [TimeZoneRow]) -> TimeZoneRow? {
        let s = Int64(t.timeIntervalSince1970.rounded(.down))
        return history.last { $0.since <= s } ?? history.first
    }

    /// The zone a night was slept in: the one in effect when it ended (its wake).
    public static func zone(ofNightEndingAt wake: Date, in history: [TimeZoneRow]) -> TimeZoneRow? {
        zone(at: wake, in: history)
    }

    /// A zone's offset from GMT at `t`, in seconds: from its identifier at that instant, else the stored one.
    public static func offset(_ row: TimeZoneRow, at t: Date) -> Int {
        TimeZone(identifier: row.identifier)?.secondsFromGMT(for: t) ?? row.offsetSeconds
    }

    /// Whether the history already ends in `identifier`. The store then writes nothing
    /// (`WhoopStore.recordTimeZone` appends only when its newest row has another identifier; the offset is not
    /// compared), so a caller that holds the history can skip the store. False for an empty history.
    public static func endsIn(_ history: [TimeZoneRow], identifier: String) -> Bool {
        history.last?.identifier == identifier
    }

    /// Whether two zone identifiers keep the same clock at `t`.
    public static func sameClock(_ a: String, _ b: String, at t: Date) -> Bool {
        guard let za = TimeZone(identifier: a), let zb = TimeZone(identifier: b) else { return a == b }
        return za.secondsFromGMT(for: t) == zb.secondsFromGMT(for: t)
    }

    /// The change into the newest row, when it moved the clock by `minimumHours` or more at that instant.
    public static func latestChange(_ history: [TimeZoneRow]) -> Change? {
        guard history.count >= 2 else { return nil }
        let from = history[history.count - 2], to = history[history.count - 1]
        let at = Date(timeIntervalSince1970: TimeInterval(to.since))
        let hours = Double(offset(to, at: at) - offset(from, at: at)) / 3600
        return abs(hours) >= minimumHours ? Change(from: from, to: to, hours: hours) : nil
    }

    /// Whether Today still offers a plan for `change` at `now`: as long as a setup treats it as the flight taken,
    /// so an old change (or one a backup brought) never asks about a trip long over.
    public static func offers(_ change: Change, now: Date) -> Bool {
        now.timeIntervalSince(change.at) < recentDays * 86_400
    }

    /// Whether a notification about `change` is still news at `now`: within a day of it.
    public static func announces(_ change: Change, now: Date) -> Bool {
        now.timeIntervalSince(change.at) < 86_400
    }

    /// The flight a setup started at `now` for `destZone` already took: the latest change, when it brought the
    /// phone onto the destination's clock within `recentDays`. Nil for a trip still to come.
    public static func arrived(at destZone: String, history: [TimeZoneRow], now: Date) -> Change? {
        guard let change = latestChange(history), offers(change, now: now),
              sameClock(change.to.identifier, destZone, at: now) else { return nil }
        return change
    }

    /// The baseline reads nights that ended before this: before the flight when it is known or already
    /// happened, else before now.
    public static func baselineCutoff(now: Date, departure: Date?, arrived: Change?) -> Date {
        var cut = now
        if let arrived { cut = min(cut, arrived.at) }
        if let departure, departure < now { cut = min(cut, departure) }
        return cut
    }

    /// Whether the newest row brought the phone back onto `homeZone`'s clock from somewhere else, after
    /// `after` (the trip's departure).
    public static func returnedHome(_ history: [TimeZoneRow], homeZone: String, after: Date) -> Bool {
        guard history.count >= 2 else { return false }
        let from = history[history.count - 2], to = history[history.count - 1]
        let at = Date(timeIntervalSince1970: TimeInterval(to.since))
        return at > after && sameClock(to.identifier, homeZone, at: at) && !sameClock(from.identifier, homeZone, at: at)
    }

    /// The zone the wearer lives in: the clock the phone kept longest before its newest row (the zone just
    /// entered never counts, so a long stay away does not turn into home while it lasts). Nil under two rows.
    public static func livesIn(_ history: [TimeZoneRow]) -> TimeZoneRow? {
        guard history.count >= 2, let newest = history.last else { return nil }
        let at = Date(timeIntervalSince1970: TimeInterval(newest.since))
        var groups: [(row: TimeZoneRow, seconds: Int64)] = []
        for k in 0..<(history.count - 1) {
            let row = history[k], seconds = history[k + 1].since - row.since
            if let g = groups.firstIndex(where: { sameClock($0.row.identifier, row.identifier, at: at) }) {
                groups[g].seconds += seconds; groups[g].row = row
            } else {
                groups.append((row, seconds))
            }
        }
        return groups.max { $0.seconds < $1.seconds }?.row
    }

    /// Whether `change` brought the phone back onto the clock of the zone the wearer lives in.
    public static func comesHome(_ change: Change, history: [TimeZoneRow]) -> Bool {
        livesIn(history).map { sameClock($0.identifier, change.to.identifier, at: change.at) } ?? false
    }

    /// A place name from a zone identifier: its last part, underscores as spaces ("America/New_York": New York).
    public static func city(_ identifier: String) -> String {
        (identifier.split(separator: "/").last.map(String.init) ?? identifier).replacingOccurrences(of: "_", with: " ")
    }
}

extension JetLagCoach {
    /// The plan home, started by itself when the phone comes back. It starts from where the
    /// body clock is now (the home clock moved by what the trip out achieved) and aims for the wearer's usual home
    /// sleep, from the frozen home baseline. Departure and arrival are the moment the phone came home. The body
    /// clock's Tmin sits at `bodyTminUTC`; `returnLeg(…schedule:at:)` reads it from the schedule.
    static func returnLeg(outbound: Trip, homeBaseline: Baseline, bodyTminUTC: Double, at: Date) -> (trip: Trip, baseline: Baseline) {
        var body = homeBaseline
        body.tminUTC = bodyTminUTC
        let home = TimeZone(identifier: outbound.homeZone) ?? .gmt
        let wake = wrap24(homeBaseline.tminUTC + homeBaseline.tminToWake + Double(home.secondsFromGMT(for: at)) / 3600)
        let bed = wrap24(wake - homeBaseline.usualMinutes / 60)
        func minute(_ h: Double) -> Int { (Int((h * 60 / 5).rounded()) * 5) % 1440 }
        let trip = Trip(homeZone: outbound.destZone, destZone: outbound.homeZone, destName: TravelZones.city(outbound.homeZone),
                        departure: at, arrival: at, destBedMinute: minute(bed), destWakeMinute: minute(wake),
                        pace: outbound.pace, preDays: 0, homeward: true)
        return (trip, body)
    }
}
