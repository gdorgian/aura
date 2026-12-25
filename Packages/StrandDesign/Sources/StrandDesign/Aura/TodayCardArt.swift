import SwiftUI

/// The picture on a Today stack card: drawn large behind the
/// card, cropped by its edges and faded out under the words. Each family keeps
/// its own picture and place, so the stack does not look alike. The app draws them (`NoopCardArtBand`).
public enum NoopCardArt: Equatable, Sendable {
    /// Something waiting to be seen: a pastel wash, a glossy dial and a few sparkles. With a symbol the dial
    /// shows it; without, it hides the number behind "?".
    case reveal(symbol: String?)
    /// Aura's own sky behind the title: night turning to dawn down to a horizon, stars, a moon, dark hills.
    case night
    /// Svea's note: only her colour, washed in from the top; the bold verdict is the picture.
    case svea(Color)
    /// The activity as two or three large glass tiles along the card's foot: a symbol each and a number.
    case activity([Tile])
    /// A body number on a large half gauge rising from the card's trailing foot: where it sits (0...1, nil when there
    /// is nothing to measure it against), the number already formatted, a symbol in the arc.
    case gauge(fraction: Double?, value: String?, symbol: String)
    /// A trip across the whole card, faded under the words: a dotted flight arc from a ring to a lit dot, the symbol
    /// (a plane, or a house for the way home) riding it.
    case flight(symbol: String)
    /// Today's sky across the whole card, faded under the words: the morning sky, a sun and two soft clouds.
    case weather
    /// A supplement stack: its capsules, large, leaning at the card's trailing foot in their own colours.
    case capsules([Color])
    /// Now and then for a stack with creatine: white powder in lines on a dark mirror.
    case powder
    /// Aura's themes: small pictures of Today along the card's foot.
    case themes

    /// One tile of the activity picture: a symbol and, under it, a number already formatted for the locale.
    public struct Tile: Equatable, Sendable {
        public let symbol: String
        public let text: String?

        public init(symbol: String, text: String? = nil) {
            self.symbol = symbol
            self.text = text
        }
    }
}

/// What a Today card is about, with the numbers its picture shows. The one place that says which card gets which
/// picture.
public enum NoopTodayCard: Equatable, Sendable {
    /// Backup, downloads, sign-in, pairing, updates: no picture, so it does not compete.
    case system
    case bodyAgeReady
    case planCheckIn(symbol: String)
    case dayEndsAtSleep, nightsLearned, longNight, alarmReminder
    /// An activity Aura spotted: its sport's symbol and start, and what was measured.
    case spottedActivity(symbol: String, start: String, kcal: Double?, avgHr: Int?, minutes: Int)
    case activitiesToReview(count: Int)
    case busyHour(start: String, stepsPerMin: Int, avgHr: Int?)
    /// The last weight, formatted; nil when none is known.
    case weighIn(last: String?)
    case foodLogged(kcal: Double, goal: Double?)
    case maintenanceMoved(from: Double, to: Double)
    case travelOffer(home: Bool)
    /// The jet lag step to take now; nil between steps.
    case jetLagStep(symbol: String?)
    case weatherPlace
    case supplements([Color], powder: Bool)
    /// Water so far today against the day's need, the amount already formatted.
    case waterPace(fraction: Double, drank: String)
    /// The last good time for a cup, formatted.
    case caffeineCutoff(String)
    /// A session coming up: its symbol and start.
    case workoutSoon(symbol: String, start: String)
    case eveningLog, windDown
    case themes

    public var art: NoopCardArt? {
        switch self {
        case .system: return nil
        case .bodyAgeReady: return .reveal(symbol: nil)
        case .planCheckIn(let symbol): return .reveal(symbol: symbol)
        case .dayEndsAtSleep, .nightsLearned, .longNight, .alarmReminder, .eveningLog, .windDown: return .night
        case .spottedActivity(let symbol, let start, let kcal, let avgHr, let minutes):
            // The sport and its start, then its calories, average heart rate or minutes.
            var tiles = [NoopCardArt.Tile(symbol: symbol, text: start)]
            if let kcal, kcal > 0 { tiles.append(.init(symbol: "flame.fill", text: Int(kcal.rounded()).formatted())) }
            if let avgHr, avgHr > 0 { tiles.append(.init(symbol: "heart.fill", text: avgHr.formatted())) }
            if tiles.count < 3 { tiles.append(.init(symbol: "timer", text: max(1, minutes).formatted())) }
            return .activity(tiles)
        case .activitiesToReview(let count):
            return .activity([.init(symbol: "figure.run", text: count.formatted()), .init(symbol: "heart.fill"),
                              .init(symbol: "questionmark")])
        case .busyHour(let start, let stepsPerMin, let avgHr):
            return .activity([.init(symbol: "figure.walk", text: start),
                              .init(symbol: "shoeprints.fill", text: stepsPerMin.formatted()),
                              .init(symbol: "heart.fill", text: avgHr?.formatted())])
        case .weighIn(let last):
            // The last weight in the middle of the gauge: today's weigh-in lands near it.
            return .gauge(fraction: 0.5, value: last, symbol: "scalemass.fill")
        case .foodLogged(let kcal, let goal):
            // The food so far against the day's calorie goal, full at the goal.
            return .gauge(fraction: goal.flatMap { $0 > 0 ? min(1, max(0, kcal / $0)) : nil },
                          value: Int(kcal.rounded()).formatted(), symbol: "fork.knife")
        case .maintenanceMoved(let from, let to):
            // Past or short of the middle by the move (a full side at 450 kcal).
            return .gauge(fraction: 0.5 + max(-0.45, min(0.45, (to - from).rounded() / 1000)),
                          value: Int(to.rounded()).formatted(), symbol: to > from ? "arrow.up.right" : "arrow.down.right")
        case .travelOffer(let home): return .flight(symbol: home ? "house.fill" : "airplane")
        case .jetLagStep(let symbol): return .flight(symbol: symbol ?? "airplane")
        case .weatherPlace: return .weather
        case .waterPace(let fraction, let drank):
            return .gauge(fraction: min(1, max(0, fraction)), value: drank, symbol: "drop.fill")
        case .caffeineCutoff(let time): return .gauge(fraction: nil, value: time, symbol: "cup.and.saucer.fill")
        case .workoutSoon(let symbol, let start):
            return .activity([.init(symbol: symbol, text: start), .init(symbol: "timer")])
        case .supplements(let colors, let powder): return powder ? .powder : .capsules(Array(colors.prefix(3)))
        case .themes: return .themes
        }
    }
}
