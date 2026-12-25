import Foundation

/// One premium look in the catalogue: locked until its challenge is done (`LookChallenge`). Only looks are ever
/// locked, never health data or a feature.
public struct PremiumLook: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable { case theme, landscape, card, widget, orb, flame, strap }

    /// Never changes once shipped: picks and wins are saved under it.
    public let id: String
    public let kind: Kind
    /// Sets the effort (`LookChallenge.weeks`).
    public let rarity: RewardChest.Tier
    /// The collection it belongs to; nil for a look on its own.
    public let set: String?

    public init(id: String, kind: Kind, rarity: RewardChest.Tier, set: String? = nil) {
        self.id = id; self.kind = kind; self.rarity = rarity; self.set = set
    }
}
