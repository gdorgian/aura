#if os(iOS)
import Foundation
import ActivityKit

/// Live Activity attributes for a jet lag plan on the travel day and the first days after it: what to do now and
/// until when, then what comes next. Words are resolved app-side; the widget extension ships no catalog.
public struct JetLagActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        /// The step in front: "Get bright light now", its symbol, "Until 10:30", and when it ends (the stale date).
        public var now: Step
        /// The step after it, shown once `now` has ended and the app has not updated the activity yet.
        public var next: Step?
        /// "4 h to go"; nil when the plan keeps home time.
        public var meter: String?

        public init(now: Step, next: Step?, meter: String?) {
            self.now = now
            self.next = next
            self.meter = meter
        }
    }

    public struct Step: Codable, Hashable {
        public var title: String
        public var detail: String
        public var symbol: String
        public var ends: Date

        public init(title: String, detail: String, symbol: String, ends: Date) {
            self.title = title
            self.detail = detail
            self.symbol = symbol
            self.ends = ends
        }
    }

    public init() {}
}
#endif
