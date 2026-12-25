import Foundation

/// The weather as Biscuit feels it.
public enum BiscuitSky: String, Codable, Sendable {
    case fair, fog, rain, snow, thunder, cold, wind, heat

    /// What falls from the sky, or hangs in it.
    public enum Falling: Sendable { case nothing, fog, rain, snow, thunder }

    public init(_ falling: Falling, tempC: Double, windKmh: Double, isDay: Bool) {
        switch falling {
        case .thunder: self = .thunder
        case .snow: self = .snow
        case .rain: self = .rain
        case .fog: self = .fog
        case .nothing:
            if tempC <= 5 { self = windKmh >= 25 ? .wind : .cold } else { self = tempC >= 30 && isDay ? .heat : .fair }
        }
    }

    public var isWet: Bool { self == .rain || self == .thunder }
    public var isCold: Bool { [.cold, .wind, .snow].contains(self) }

    /// What it does about it. `before` is the sky it last did something about, `ready` whether its umbrella was
    /// already under its arm: rain it did not see coming soaks it first, and its umbrella comes after that.
    public func moment(after before: BiscuitSky?, ready: Bool, isDay: Bool) -> BiscuitMoment? {
        switch self {
        case .rain: ready || before == .rain || before == .thunder ? .umbrella : .rain
        case .snow: .snow
        case .thunder: .thunder
        case .cold: .cold
        case .wind: .wind
        case .heat: .heat
        case .fog: .fog
        case .fair: isDay && before?.isWet == true ? .clear : nil
        }
    }

    /// The first sign of what the next hours bring: rain it is still dry for, or cold after a mild hour.
    public static func sign(now: BiscuitSky, tempC: Double, next: [(sky: BiscuitSky, tempC: Double)]) -> Sign? {
        if !now.isWet, now != .snow, next.contains(where: { $0.sky.isWet }) { return .rain }
        if !now.isCold, tempC >= 8, next.contains(where: { $0.sky.isCold }) { return .cold }
        return nil
    }

    public enum Sign: String, Sendable { case rain, cold }
}
