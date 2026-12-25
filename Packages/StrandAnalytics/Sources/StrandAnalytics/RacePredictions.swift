import Foundation

/// Likely race times today, from the wearer's own best efforts: Peter Riegel's endurance model,
/// T₂ = T₁ × (D₂ / D₁)^1.06, applied to every effort of the last 90 days, keeping the fastest result per
/// race. Pure and database-free; the app hands it the efforts it already ranks.
///
/// Riegel stretches well over a few times the distance and badly beyond that, so a race is predicted only
/// from efforts at least ``minimumFraction`` of its length: no marathon from a fast kilometre. Without such
/// an effort the race says what it needs instead of guessing.
public enum RacePredictions {
    public struct Effort: Sendable, Equatable {
        public let meters: Double
        public let seconds: Double
        /// When the session started, seconds since the epoch.
        public let ts: Int
        public init(meters: Double, seconds: Double, ts: Int) {
            self.meters = meters
            self.seconds = seconds
            self.ts = ts
        }
    }

    public struct Race: Sendable, Equatable, Hashable {
        public let name: String
        public let meters: Double
    }

    public struct Prediction: Sendable, Equatable {
        public let race: Race
        /// Nil when no effort in the window is long enough.
        public let seconds: Double?
        /// The effort it came from.
        public let from: Effort?
        /// The shortest effort that would allow a prediction.
        public var neededMeters: Double { race.meters * RacePredictions.minimumFraction }
    }

    public static let races = [Race(name: "5K", meters: 5_000), Race(name: "10K", meters: 10_000),
                               Race(name: "Half", meters: 21_097.5), Race(name: "Marathon", meters: 42_195)]
    public static let exponent = 1.06
    public static let windowDays = 90
    public static let minimumFraction = 1.0 / 8
    /// Days back for the trend: "38 s faster than a month ago".
    public static let trendDays = 30

    public static func predict(_ efforts: [Effort], asOf now: Int) -> [Prediction] {
        let from = now - windowDays * 86_400
        let recent = efforts.filter { $0.ts > from && $0.ts <= now && $0.meters > 0 && $0.seconds > 0 }
        return races.map { race in
            let best = recent.filter { $0.meters >= race.meters * minimumFraction }
                .map { (effort: $0, seconds: $0.seconds * pow(race.meters / $0.meters, exponent)) }
                .min { $0.seconds < $1.seconds }
            return Prediction(race: race, seconds: best?.seconds, from: best?.effort)
        }
    }

    /// Seconds faster (negative) or slower (positive) than ``trendDays`` ago, per race; nil when either side
    /// has no prediction.
    public static func trend(_ efforts: [Effort], asOf now: Int) -> [Race: Double] {
        let today = predict(efforts, asOf: now)
        let before = predict(efforts, asOf: now - trendDays * 86_400)
        var out: [Race: Double] = [:]
        for (a, b) in zip(today, before) {
            if let s = a.seconds, let t = b.seconds { out[a.race] = s - t }
        }
        return out
    }
}
