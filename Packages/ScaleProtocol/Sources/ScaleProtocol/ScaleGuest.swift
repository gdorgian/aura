import Foundation

/// Whether a weigh-in may count as the wearer's. A scale does not know who stands on it, so a doubtful reading is
/// asked about before anything is stored. A guest of the same build who says nothing cannot be told apart.
public enum ScaleGuest {
    public enum Verdict: Equatable, Sendable {
        case wearer
        case ask(Reason)
        /// Too light to be anyone who wears a strap: a child or a bag alone on the scale.
        case tooLight
    }

    public enum Reason: Equatable, Sendable { case first, weight, resistance }

    /// A weigh-in already on record.
    public struct Earlier: Equatable, Sendable {
        public var weightKg: Double
        /// The low-band resistance of the same scale, when it read one.
        public var ohm: Double?

        public init(weightKg: Double, ohm: Double? = nil) {
            self.weightKg = weightKg; self.ohm = ohm
        }
    }

    public static let lightestKg = 20.0

    /// How far a weight may move without a question. It does not grow with the time since: a newborn in the arms adds
    /// about 3 kg after a month's pause too, and a needless question costs one tap.
    public static let limitKg = 2.5

    /// The share by which a person's own resistance may differ. One wearer's moved 11 % over ten days.
    public static let resistanceShare = 0.25

    public static func check(weightKg: Double, ohm: Double? = nil, earlier: Earlier?) -> Verdict {
        if weightKg < lightestKg { return .tooLight }
        guard let earlier, earlier.weightKg > 0 else { return .ask(.first) }
        if abs(weightKg - earlier.weightKg) > limitKg { return .ask(.weight) }
        if let ohm, let before = earlier.ohm, before > 0, abs(ohm - before) / before > resistanceShare {
            return .ask(.resistance)
        }
        return .wearer
    }
}
