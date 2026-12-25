import Foundation

/// When Today's workout cards have something to say.
public enum DayCardRules {
    /// How long before a planned session its card comes, and how long after a finished one its card stays.
    public static let beforeWorkout: TimeInterval = 90 * 60
    public static let afterWorkout: TimeInterval = 90 * 60

    /// The soonest of today's planned times still ahead, and when its card opens.
    public static func nextPlan(_ times: [Date], now: Date) -> (index: Int, opens: Date)? {
        times.enumerated().filter { $0.element > now }.min { $0.element < $1.element }
            .map { ($0.offset, $0.element.addingTimeInterval(-beforeWorkout)) }
    }

    public static func justFinished(end: Date, now: Date) -> Bool {
        end <= now && now.timeIntervalSince(end) < afterWorkout
    }
}
