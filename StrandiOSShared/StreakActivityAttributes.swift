#if os(iOS)
import Foundation
import ActivityKit

/// Live Activity attributes for an activity streak about to end: a countdown to midnight on the Lock
/// Screen and in the Dynamic Island, from the evening while today has no session yet.
///
/// Its own type, like the sync and lift activities: a different question with a different lifetime. It
/// starts only in the foreground (iOS allows nothing else without a server), turns to "kept" when a
/// session counts, and ends at midnight either way. Words are resolved app-side; the widget extension
/// ships no catalog.
public struct StreakActivityAttributes: ActivityAttributes {
    public enum Phase: String, Codable, Hashable {
        /// Today has no session yet and the streak ends at `deadline`.
        case atRisk
        /// A session counted; shown briefly before the activity leaves.
        case kept
    }

    public struct ContentState: Codable, Hashable {
        public var phase: Phase
        /// The streak's length: the days at stake while at risk, the new length once kept.
        public var days: Int
        /// When the streak ends without a session: the next local midnight.
        public var deadline: Date
        /// "Keep your 12-day streak" / "Streak kept".
        public var title: String
        /// "A 15-minute walk keeps it." / "Day 13. See you tomorrow."
        public var detail: String

        public init(phase: Phase, days: Int, deadline: Date, title: String, detail: String) {
            self.phase = phase
            self.days = days
            self.deadline = deadline
            self.title = title
            self.detail = detail
        }
    }

    public init() {}
}
#endif
