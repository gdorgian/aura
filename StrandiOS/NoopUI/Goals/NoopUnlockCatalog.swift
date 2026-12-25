#if os(iOS)
import Foundation
import StrandFitness

/// Every look Aura has, in one list: what kind it is, how rare, and how it is won (free, from a chest, by a
/// key, or for supporters). Built from the existing catalogues, so a look added to one of them shows here too.
struct NoopUnlock: Identifiable, Equatable {
    enum Kind: CaseIterable { case icon, orb, flame, outfit, coat, widget }

    enum Source: Equatable {
        /// Everyone has it.
        case free
        case chest
        /// Earned by one named goal, said in words ("Keep a 30-day streak.").
        case key(String)
        /// Given to supporters, never in a chest.
        case supporter
    }

    let id: String
    let kind: Kind
    let name: String
    /// nil for a free look.
    let rarity: RewardChest.Tier?
    let source: Source

    static let all: [NoopUnlock] = icons + collectibles + flames + coats

    private static let icons: [NoopUnlock] = NoopAppIconChoice.allCases.filter { $0.wonWith == nil }.map {
        NoopUnlock(id: "app-icon-\($0.rawValue)", kind: .icon, name: $0.rawValue, rarity: nil, source: .free)
    }

    private static let collectibles: [NoopUnlock] = NoopCollectible.all.map { c in
        let kind: Kind = switch c.kind {
        case .orb: .orb
        case .icon: .icon
        case .face: .outfit
        case .widget: .widget
        }
        return NoopUnlock(id: c.id, kind: kind, name: c.name, rarity: c.rarity,
                          source: NoopSupportReward.ids.contains(c.id) ? .supporter : .chest)
    }

    private static let flames: [NoopUnlock] =
        [NoopUnlock(id: NoopFlameSkin.ember.id, kind: .flame, name: NoopFlameSkin.ember.name, rarity: nil, source: .free)]
        + NoopFlameSkin.catalog.map { NoopUnlock(id: $0.id, kind: .flame, name: $0.name, rarity: $0.rarity, source: .chest) }

    private static let coats: [NoopUnlock] = NoopBiscuitEarnedCoat.allCases.map {
        NoopUnlock(id: "coat-\($0.rawValue)", kind: .coat, name: $0.title, rarity: nil, source: .key($0.how))
    }

    /// Whether the wearer has it: free looks always, chest and supporter looks once won, a coat once its key is met.
    @MainActor var isOwned: Bool {
        switch source {
        case .free: true
        case .chest, .supporter: NoopGoalsStore.shared.owned.contains(id)
        case .key: NoopBiscuitEarnedCoat(rawValue: String(id.dropFirst("coat-".count)))?.unlocked ?? false
        }
    }
}
#endif
