import Foundation

// MARK: - Which mountains Today shows

/// The four pictures behind Today in a theme with mountains. The hour chooses. The weather sky, turned on by the wearer,
/// takes their place.
enum NoopKitScene: String, CaseIterable, Sendable {
    case dawn, day, evening, night

    /// By the sun's height at a place Aura already keeps, else by the clock.
    static func at(_ date: Date, sun: (altitude: Double, azimuth: Double)? = nil, calendar: Calendar = .current) -> NoopKitScene {
        if let sun {
            // Six degrees under the horizon it is dark; the sun climbs in the eastern half of the sky.
            if sun.altitude < -6 { return .night }
            if sun.altitude > 8 { return .day }
            return sun.azimuth < 180 ? .dawn : .evening
        }
        switch calendar.component(.hour, from: date) {
        case 6..<8: return .dawn
        case 8..<18: return .day
        case 18..<21: return .evening
        default: return .night
        }
    }
}
