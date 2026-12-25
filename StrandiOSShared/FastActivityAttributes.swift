#if os(iOS)
import Foundation
import ActivityKit

/// Live Activity attributes for a fast: the time fasted counting up on its own from `startedAt`, and the goal.
///
/// Its own type, like the water and streak activities. It starts only in the foreground (iOS allows nothing else
/// without a server); while Aura's heart-rate banner runs, the fast rides in it instead (`AuraBannerFocus`). Words
/// are resolved app-side; the widget extension ships no catalog.
public struct FastActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        public var startedAt: Date
        /// When the fast reaches its goal.
        public var goalAt: Date
        public var goalHours: Int
        /// "Fasting · 16 h goal"
        public var title: String
        /// "Done at 12:20" / "Past your 16 h goal"
        public var detail: String
        /// A fast the wearer started, which the banner's End button can end. One read from the food log ends with food.
        public var canEnd: Bool

        public init(startedAt: Date, goalAt: Date, goalHours: Int, title: String, detail: String, canEnd: Bool = false) {
            self.startedAt = startedAt
            self.goalAt = goalAt
            self.goalHours = goalHours
            self.title = title
            self.detail = detail
            self.canEnd = canEnd
        }
    }

    public init() {}
}
#endif
