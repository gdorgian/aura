#if os(iOS)
import Foundation
import ActivityKit

/// Live Activity attributes for an urge under way (Sober, 23 Dec 2026): a slow ring for half an hour, "Passed" and "Open".
///
/// It says nothing about what the urge is for, and holds nothing either: only the urge's own number, for its buttons.
/// While Aura's heart-rate banner runs, it rides in it instead (`AuraBannerFocus`).
public struct SoberUrgeActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        public var urge: String
        public var startedAt: Date
        /// When it leaves by itself.
        public var until: Date

        public init(urge: String, startedAt: Date, until: Date) {
            self.urge = urge
            self.startedAt = startedAt
            self.until = until
        }
    }

    public init() {}
}
#endif
