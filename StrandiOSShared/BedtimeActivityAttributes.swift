#if os(iOS)
import Foundation
import ActivityKit

/// Live Activity attributes for the evening's countdown to lights out. The system counts down from `at` by itself;
/// words are resolved app-side, as the widget extension ships no catalog.
public struct BedtimeActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        /// Lights out: the countdown's end and the stale date.
        public var at: Date
        /// "Lights out by 23:10".
        public var title: String
        /// "Alarm at 07:00"; nil without an alarm.
        public var detail: String?
        /// Said in place of the countdown once `at` has come: "Time for bed".
        public var after: String

        public init(at: Date, title: String, detail: String?, after: String) {
            self.at = at
            self.title = title
            self.detail = detail
            self.after = after
        }
    }

    public init() {}
}
#endif
