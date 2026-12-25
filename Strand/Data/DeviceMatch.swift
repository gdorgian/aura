import Foundation

/// Another device's readings of a measure brought onto the main device's scale, learned from the nights both
/// recorded (one HRV line, "matched"). Devices read HRV and resting HR differently: the
/// owner's WHOOP reads about 1.24 × the Fitbit's HRV on the same nights, so an unmatched line drops on every
/// Fitbit night. Display only: Charge keeps scoring each night against its own device's baseline.
struct DeviceMatch: Equatable {
    enum Kind: Equatable {
        /// main = other × factor (HRV, which scales).
        case ratio
        /// main = other + factor (resting HR, which shifts).
        case offset
    }

    let kind: Kind
    let factor: Double
    let sharedNights: Int

    /// Fewer shared nights than this and the other device stays unmatched.
    static let minimumNights = 14
    /// The newest shared nights the match is learned from, so it follows a device that drifts.
    static let window = 60

    /// How a measure is matched, or nil when it is not.
    static func kind(forKey key: String) -> Kind? {
        switch key {
        case "hrv": return .ratio
        case "rhr", "resting_hr": return .offset
        default: return nil
        }
    }

    /// The match learned from the nights in both `main` and `other` (day → value), or nil when they share
    /// fewer than `minimumNights`. The median, so a single odd night does not move it.
    static func fit(main: [String: Double], other: [String: Double], kind: Kind) -> DeviceMatch? {
        let shared = Set(main.keys).intersection(other.keys).sorted().suffix(window)
        let values = shared.compactMap { day -> Double? in
            guard let m = main[day], let o = other[day] else { return nil }
            switch kind {
            case .ratio: return o > 0 && m > 0 ? m / o : nil
            case .offset: return m - o
            }
        }.sorted()
        guard values.count >= minimumNights else { return nil }
        let mid = values.count / 2
        let median = values.count % 2 == 0 ? (values[mid - 1] + values[mid]) / 2 : values[mid]
        return DeviceMatch(kind: kind, factor: median, sharedNights: values.count)
    }

    func apply(_ value: Double) -> Double {
        kind == .ratio ? value * factor : value + factor
    }
}
