import Foundation

/// The wearer's medicines at the times they set: which doses a day has, which the log has closed, and what is left to
/// remind of. It only keeps the wearer's own times; it knows nothing of doses, limits or what a missed one means.
public enum MedicineDoses {
    public struct Medicine: Equatable, Sendable {
        public var id: String
        /// Minutes of the day.
        public var times: [Int]
        /// Calendar weekdays (1 is Sunday); empty is every day.
        public var weekdays: Set<Int>

        public init(id: String, times: [Int], weekdays: Set<Int> = []) {
            self.id = id
            self.times = times
            self.weekdays = weekdays
        }
    }

    /// One time on one day. `key` stays the same across launches.
    public struct Dose: Hashable, Sendable {
        public let medicine: String
        /// "yyyy-MM-dd"
        public let day: String
        public let minute: Int
        public let at: Date

        public var key: String { "\(medicine)|\(day)|\(minute)" }
        /// Every medicine at the same time shares one notice.
        public var moment: String { "\(day).\(minute)" }
    }

    /// One log entry of a medicine.
    public struct Log: Equatable, Sendable {
        public let id: String
        public let medicine: String
        public let at: Date

        public init(id: String, medicine: String, at: Date) {
            self.id = id
            self.medicine = medicine
            self.at = at
        }
    }

    /// An entry this much before a dose's time counts for it; earlier ones do not.
    public static let earlyBy: TimeInterval = 2 * 3_600
    /// An entry this long after a dose's time still counts for it.
    public static let lateBy: TimeInterval = 20 * 3_600
    /// A strap buzz Aura could not send in time is still sent this late, and not after.
    public static let buzzLateBy: TimeInterval = 5 * 60

    /// Every dose from `back` days before today to `ahead` days after it, by time.
    public static func doses(_ medicines: [Medicine], now: Date, back: Int, ahead: Int, calendar: Calendar) -> [Dose] {
        let today = calendar.startOfDay(for: now)
        return (-back...ahead).flatMap { offset -> [Dose] in
            guard let day = calendar.date(byAdding: .day, value: offset, to: today) else { return [] }
            let c = calendar.dateComponents([.year, .month, .day, .weekday], from: day)
            let key = String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
            return medicines.filter { $0.weekdays.isEmpty || $0.weekdays.contains(c.weekday ?? 0) }.flatMap { m in
                Set(m.times).compactMap { minute in
                    // By the clock, so a day with 23 or 25 hours keeps the wearer's times.
                    calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: day)
                        .map { Dose(medicine: m.id, day: key, minute: minute, at: $0) }
                }
            }
        }
        .sorted { ($0.at, $0.medicine) < ($1.at, $1.medicine) }
    }

    /// The doses that are taken, each with its log entry. `ticked` are the ones the wearer ticked themselves, dose key
    /// to entry id; any other entry closes the open dose nearest to it.
    public static func taken(_ doses: [Dose], ticked: [String: String], logs: [Log]) -> [String: String] {
        let known = Set(logs.map(\.id)), keys = Set(doses.map(\.key))
        var out = ticked.filter { keys.contains($0.key) && known.contains($0.value) }
        let used = Set(out.values)
        for log in logs.filter({ !used.contains($0.id) }).sorted(by: { ($0.at, $0.id) < ($1.at, $1.id) }) {
            let near = doses.filter {
                $0.medicine == log.medicine && out[$0.key] == nil
                    && $0.at <= log.at.addingTimeInterval(earlyBy) && $0.at >= log.at.addingTimeInterval(-lateBy)
            }
            if let dose = near.min(by: { abs($0.at.timeIntervalSince(log.at)) < abs($1.at.timeIntervalSince(log.at)) }) {
                out[dose.key] = log.id
            }
        }
        return out
    }

    /// The open doses still to come, one group per time.
    public static func coming(_ doses: [Dose], taken: Set<String>, now: Date) -> [[Dose]] {
        Dictionary(grouping: doses.filter { $0.at > now && !taken.contains($0.key) }, by: \.moment).values
            .sorted { ($0.first?.at ?? now) < ($1.first?.at ?? now) }
    }

    /// The first dose after the `ahead` days that `doses` covers: where the reminders end if nothing plans them again.
    public static func ends(_ medicines: [Medicine], now: Date, ahead: Int, calendar: Calendar) -> Date? {
        // Weekdays come round within a week, so seven more days hold one of every medicine.
        doses(medicines, now: now, back: -(ahead + 1), ahead: ahead + 7, calendar: calendar).first?.at
    }

    /// Whether the strap should buzz now: an open dose came due since the last buzz and is not long past.
    public static func buzzes(_ doses: [Dose], taken: Set<String>, last: Date?, now: Date) -> Bool {
        doses.contains {
            $0.at <= now && now.timeIntervalSince($0.at) <= buzzLateBy && $0.at > (last ?? .distantPast) && !taken.contains($0.key)
        }
    }
}
