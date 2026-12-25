// BirthDateHistory.swift — the saved weekly age rows follow the date of birth.
//
// Fitness age, VO₂max, body age and vitality are saved once a week, keyed to the week's Saturday, with the
// age of the wearer at the time. When the date of birth is corrected, every saved week is computed again once.
// The state is the date of birth itself, not the age: the age ticks up on a birthday by time alone, and the
// weeks before it were right for the age the wearer had then.

import Foundation

public enum BirthDateHistory {
    /// The date of birth as a "yyyy-MM-dd" day in UTC: the state the saved weeks were computed with. A fixed
    /// zone, so travelling does not change it.
    public static func stateKey(dateOfBirth: Date) -> String {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let c = utc.dateComponents([.year, .month, .day], from: dateOfBirth)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// What a check does with the saved weeks.
    public enum Step: Equatable, Sendable {
        /// The saved weeks match the date of birth.
        case nothing
        /// No state yet: record the date of birth and rewrite nothing. Rows saved before this state existed
        /// would otherwise move for reasons other than age (today's body size, a newer regularity formula).
        case recordOnly
        /// Rewrite every saved week, then record the date of birth.
        case rewrite
    }

    /// `forced` (one launch with `--noop-redo-weekly-ages`) rewrites whatever is stored.
    public static func step(stored: String?, current: String, forced: Bool) -> Step {
        if forced { return .rewrite }
        guard let stored else { return .recordOnly }
        return stored == current ? .nothing : .rewrite
    }

    /// The seven days a weekly row keyed to `saturday` was last computed from: the days ending on the week's
    /// Friday, or ending today while the week still runs (the scoring pass reads the seven days before it).
    /// nil for an unreadable key or a week that has not started.
    public static func weekWindow(saturday: String, today: String) -> (from: String, end: String)? {
        guard saturday <= today, let friday = CorrelationEngine.shiftDay(saturday, by: 6) else { return nil }
        let end = min(friday, today)
        guard let from = CorrelationEngine.shiftDay(end, by: -6) else { return nil }
        return (from, end)
    }
}
