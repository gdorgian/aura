import Foundation

/// A personal time-of-day activity profile. The day projection in `EnergyEngine` reads it for the activity still
/// expected, instead of stretching the morning's rate over the whole day.
public struct ActivityShape: Equatable, Sendable {
    /// Typical active kcal in each local hour, 24 entries. It keeps the size of each hour, so a quiet morning uses
    /// the person's usual remainder instead of dividing by a near-zero share.
    public let expectedActiveByHour: [Double]

    public init(expectedActiveByHour: [Double]) {
        self.expectedActiveByHour = expectedActiveByHour
    }

    public func expectedActivity(elapsedSeconds: Double, dayDurationSeconds: Double)
        -> (toNow: Double, remaining: Double)? {
        guard expectedActiveByHour.count == 24, dayDurationSeconds > 0 else { return nil }
        let position = min(24, max(0, elapsedSeconds / dayDurationSeconds * 24))
        let wholeHours = min(24, Int(position))
        let partial = position - Double(wholeHours)
        var toNow = expectedActiveByHour.prefix(wholeHours).reduce(0, +)
        if wholeHours < 24 { toNow += expectedActiveByHour[wholeHours] * partial }
        let total = expectedActiveByHour.reduce(0, +)
        return (toNow, max(0, total - toNow))
    }
}
