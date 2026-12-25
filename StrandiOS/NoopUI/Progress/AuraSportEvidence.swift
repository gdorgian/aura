import Foundation
import WhoopStore

extension AuraSportMedals {
    /// Project only the fields needed for credit before leaving the main actor.
    struct Workout: Sendable {
        let start: Int
        let label, source: String

        init?(_ row: WorkoutRow, through now: Int) {
            guard row.startTs > 0, row.endTs > row.startTs, row.endTs <= now,
                  (row.durationS ?? 1) > 0, !row.sport.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            start = row.startTs
            label = row.sport
            source = row.source
        }
    }

    static let logItems = ["mindfulness": "Meditation", "stretching": "Stretching"]

    /// The caller supplies the app's deduplicated workouts. Prefer the phone's recorded zone at each start.
    static func evidence(_ workouts: [Workout], logs: [LogEntryRow], zones: [TimeZoneRow],
                         fallback: TimeZone, calendar: Calendar, now: Date) -> [Progress] {
        let known = zones.reversed().compactMap { row -> (Int64, TimeZone)? in
            guard let zone = TimeZone(identifier: row.identifier) ?? TimeZone(secondsFromGMT: row.offsetSeconds) else { return nil }
            return (row.since, zone)
        }
        var sessions = workouts.compactMap { row in
            let zone = known.first { $0.0 <= row.start }?.1 ?? fallback
            return Session(sport: row.label, source: row.source,
                           start: Date(timeIntervalSince1970: TimeInterval(row.start)), timeZone: zone)
        }
        // A log carries its own civil day, including an untimed check-in. Never infer one from a note.
        let cutoff = Int(now.timeIntervalSince1970)
        for log in logs {
            guard let name = logItems[log.item], !LogBook.isFilled(log), log.source != "auto",
                  log.answer != false, (log.amount ?? 1) > 0, (log.end ?? log.start ?? 0) <= cutoff,
                  (log.start ?? 0) <= cutoff,
                  let day = HistoryDateWindow.date(dayKey: log.day, timeZone: calendar.timeZone), day <= now else { continue }
            if let start = log.start, let end = log.end, end <= start { continue }
            let at = log.start.map { Date(timeIntervalSince1970: TimeInterval($0)) }
            let date = at.flatMap { calendar.isDate($0, inSameDayAs: day) ? $0 : nil } ?? day
            if let session = Session(sport: name, source: log.source, start: date) { sessions.append(session) }
        }
        return progress(sessions, calendar: calendar)
    }
}
