#if os(iOS)
import Foundation
import ActivityKit

/// Live Activity attributes for the day's water: the glass on the Lock Screen and in the Dynamic Island, with
/// a button for the usual glass (`LogDrinkIntent`).
///
/// It cannot be pushed to, so it changes on its own at one moment: `ActivityContent.staleDate` is set to
/// `behindAt`, when the wearer falls a glass behind if they drink nothing more, and the views turn murky
/// when the system marks it stale. Every drink logged sends a fresh state and moves that moment.
public struct WaterActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        public var drankMl: Int
        public var goalMl: Int
        /// The button's size: the wearer's usual glass.
        public var glassMl: Int
        /// When the wearer falls a glass behind if they drink nothing more. At or before the update: already behind.
        public var behindAt: Date
        /// Behind by this much at the moment of the update; 0 when on pace.
        public var behindMl: Int

        public init(drankMl: Int, goalMl: Int, glassMl: Int, behindAt: Date, behindMl: Int) {
            self.drankMl = drankMl
            self.goalMl = goalMl
            self.glassMl = glassMl
            self.behindAt = behindAt
            self.behindMl = behindMl
        }

        public var goalMet: Bool { drankMl >= goalMl }
        public var fraction: Double { goalMl > 0 ? min(1, Double(drankMl) / Double(goalMl)) : 0 }
    }

    public init() {}
}
#endif
