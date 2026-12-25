import Foundation

/// Which night something that happened in the night belongs to ("Noise in the night"). A night is kept under the
/// evening it began, the day before its wake day, as the journal's night questions and the insights read it.
public enum NightFiling {
    /// Sleep this long is a night and not a nap.
    static let nightLength: TimeInterval = 3 * 3600
    /// This long after waking, something in the night means the night now beginning, not the one before.
    static let nextNightAfter: TimeInterval = 14 * 3600

    /// When the wearer got up from the night in one day's sleeps: the end of its longest sleep, carried on by a
    /// sleep that follows within two hours. Nil when the day holds naps only.
    public static func wake(of sleeps: [(start: Date, end: Date)]) -> Date? {
        func length(_ s: (start: Date, end: Date)) -> TimeInterval { s.end.timeIntervalSince(s.start) }
        guard let main = sleeps.max(by: { length($0) < length($1) }), length(main) >= nightLength else { return nil }
        return sleeps.filter { $0.start > main.start }.sorted { $0.start < $1.start }.reduce(main.end) { wake, next in
            next.start <= wake.addingTimeInterval(2 * 3600) ? max(wake, next.end) : wake
        }
    }

    /// The evening key of the night `moment` speaks of.
    /// - `last`: the newest night woken from before `moment`, by wake day.
    /// - `usualWake`: minutes past midnight; it stands in for a night that has not landed. 07:00 when unknown.
    public static func evening(for moment: Date, last: (day: String, wake: Date)?, usualWake: Int?,
                               calendar: Calendar = .current) -> String {
        let minute = usualWake ?? 7 * 60
        func usual(_ date: Date) -> Date {
            calendar.date(bySettingHour: minute / 60 % 24, minute: minute % 60, second: 0, of: date) ?? date
        }
        var wake = usual(moment)
        if wake > moment, let before = calendar.date(byAdding: .day, value: -1, to: moment) { wake = usual(before) }
        var day = key(wake, calendar)
        // The usual wake counts only once a night could have passed since the last one on record.
        if let last, wake < last.wake.addingTimeInterval(16 * 3600) { (day, wake) = last }
        guard moment.timeIntervalSince(wake) < nextNightAfter else { return day }
        return CorrelationEngine.shiftDay(day, by: -1) ?? day
    }

    private static func key(_ date: Date, _ calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
}
