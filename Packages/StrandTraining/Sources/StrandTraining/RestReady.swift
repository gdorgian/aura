import Foundation

/// Rest between sets, read from the heart: the wearer is ready once the live heart rate has come back
/// under the top of their own zone 1.
///
/// A hint only. The rest timer keeps its planned length and ends as before; this only says that the heart
/// is down sooner.
public enum RestReady {
    /// Never ready in the first seconds of a rest: the heart rate still lags the set that just ended.
    public static let earliestSeconds = 10

    /// The ready value in bpm: where the wearer's zone 2 starts, so a reading inside zone 1 or under it
    /// counts. Nil when there is no second zone or its edge is not a heart rate.
    ///
    /// - Parameter zoneLowerBounds: the lower edge of each zone, zone 1 first.
    public static func threshold(zoneLowerBounds: [Double]) -> Int? {
        guard zoneLowerBounds.count >= 2 else { return nil }
        let edge = zoneLowerBounds[1]
        guard edge.isFinite, edge > 0 else { return nil }
        // A whole bpm is under the edge exactly when it is under the edge rounded up.
        return Int(edge.rounded(.up))
    }

    /// Whether the rest that is running counts as ready now.
    ///
    /// - Parameters:
    ///   - bpm: the live heart rate, nil when the strap sends none.
    ///   - threshold: from `threshold(zoneLowerBounds:)`.
    ///   - secondsIntoRest: how long this rest has run.
    ///   - secondsLeft: what the rest timer still has; at 0 the timer itself has ended the rest.
    public static func isReady(bpm: Int?, threshold: Int?, secondsIntoRest: Int, secondsLeft: Int) -> Bool {
        guard let bpm, bpm > 0, let threshold, secondsLeft > 0, secondsIntoRest >= earliestSeconds else {
            return false
        }
        return bpm < threshold
    }
}
