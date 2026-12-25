#if os(iOS)
import SwiftUI
import StrandFitness

// MARK: - Flame colours

/// A colour for the streak flame, won from chests. Ember is the flame everyone starts with.
struct NoopFlameSkin: Identifiable, Equatable {
    let id: String
    let name: String
    let rarity: RewardChest.Tier
    /// Top, middle and base of the flame; the glow; the bright core, top and base.
    let outer: [Color]
    let glow: Color
    let core: [Color]

    var item: RewardItem { RewardItem(id: id, rarity: rarity) }

    /// The flame's place in the legend: who keeps it and what it stands for.
    var line: String {
        switch id {
        case "sunset": String(localized: "Lit by those who train at the end of a long day. Proof the day is not over until you say so.")
        case "citrus": String(localized: "Sharp and bright, the flame of the early hour, before the excuses wake up.")
        case "ocean": String(localized: "Steady as the tide. It comes to keepers who return the same way, day after day.")
        case "jade": String(localized: "Calm, and very hard to break. The keepers said it takes root after a month without a gap.")
        case "rose": String(localized: "Soft colour, hard habit. The flame of keepers who are kind to themselves and go on anyway.")
        case "ice": String(localized: "It burns cold and never flickers. For those who no longer wait to feel like it.")
        case "gold": String(localized: "The promise kept. Carried by the ones who never miss.")
        case "aurora": String(localized: "Rare light. Those who see it were already someone new when it found them.")
        case "void": String(localized: "The last flame of the legend. It burns where nothing else does, and no two keepers agree on how it is found.")
        default: "The first fire. Every keeper's story starts here."
        }
    }

    static let ember = NoopFlameSkin(id: "ember", name: "Ember", rarity: .common,
                                     outer: [Color(hex: 0xFFD27A), NoopHTMLColor.warm, NoopHTMLColor.amber],
                                     glow: NoopHTMLColor.amber, core: [Color(hex: 0xFFF3D6), Color(hex: 0xFFD27A)])

    /// Everything a chest can hold, Ember aside.
    static let catalog: [NoopFlameSkin] = [
        NoopFlameSkin(id: "sunset", name: "Sunset", rarity: .common,
                      outer: [Color(hex: 0xFFC1A1), Color(hex: 0xFF7A59), Color(hex: 0xE0445A)],
                      glow: Color(hex: 0xFF7A59), core: [Color(hex: 0xFFF0E6), Color(hex: 0xFFC1A1)]),
        NoopFlameSkin(id: "citrus", name: "Citrus", rarity: .common,
                      outer: [Color(hex: 0xF4FF9A), Color(hex: 0xD4F04A), Color(hex: 0x8DBF2A)],
                      glow: Color(hex: 0xD4F04A), core: [Color(hex: 0xFCFFE6), Color(hex: 0xF4FF9A)]),
        NoopFlameSkin(id: "ocean", name: "Ocean", rarity: .rare,
                      outer: [Color(hex: 0x9FE7FF), Color(hex: 0x3BB4F2), Color(hex: 0x1F6FD1)],
                      glow: Color(hex: 0x3BB4F2), core: [Color(hex: 0xF0FBFF), Color(hex: 0x9FE7FF)]),
        NoopFlameSkin(id: "jade", name: "Jade", rarity: .rare,
                      outer: [Color(hex: 0xA8F5CF), Color(hex: 0x34C98A), Color(hex: 0x138A5E)],
                      glow: Color(hex: 0x34C98A), core: [Color(hex: 0xEFFFF7), Color(hex: 0xA8F5CF)]),
        NoopFlameSkin(id: "rose", name: "Rose", rarity: .rare,
                      outer: [Color(hex: 0xFFD1DC), Color(hex: 0xF07A9A), Color(hex: 0xC2456A)],
                      glow: Color(hex: 0xF07A9A), core: [Color(hex: 0xFFF2F5), Color(hex: 0xFFD1DC)]),
        NoopFlameSkin(id: "ice", name: "Ice", rarity: .epic,
                      outer: [Color.white, Color(hex: 0xBFE9FF), Color(hex: 0x7CC4F0)],
                      glow: Color(hex: 0xBFE9FF), core: [Color.white, Color(hex: 0xE6F7FF)]),
        NoopFlameSkin(id: "gold", name: "Gold", rarity: .epic,
                      outer: [Color(hex: 0xFFF1B8), Color(hex: 0xE9C15A), Color(hex: 0xB8862B)],
                      glow: Color(hex: 0xE9C15A), core: [Color(hex: 0xFFFBEA), Color(hex: 0xFFF1B8)]),
        NoopFlameSkin(id: "aurora", name: "Aurora", rarity: .legendary,
                      outer: [Color(hex: 0x7CF5D8), Color(hex: 0x5AA9F5), Color(hex: 0xB678F0)],
                      glow: Color(hex: 0x5AA9F5), core: [Color.white, Color(hex: 0xC9FFF1)]),
        NoopFlameSkin(id: "void", name: "Void", rarity: .legendary,
                      outer: [Color(hex: 0xE8E6FF), Color(hex: 0x6B6BFF), Color(hex: 0x2A2A55)],
                      glow: Color(hex: 0x6B6BFF), core: [Color.white, Color(hex: 0xE8E6FF)]),
    ]

    static func named(_ id: String?) -> NoopFlameSkin {
        catalog.first { $0.id == id } ?? .ember
    }

    /// Where the chosen colour is kept; the flame reads it directly.
    static let storageKey = "noop.flame.skin"
}

extension RewardChest.Tier {
    /// The rarity word in the app's language.
    var label: String {
        switch self {
        case .common: String(localized: "Common")
        case .rare: String(localized: "Rare")
        case .epic: String(localized: "Epic")
        case .legendary: String(localized: "Legendary")
        }
    }

    /// The stage of the keeper's road this rarity belongs to.
    var stage: String {
        switch self {
        case .common: String(localized: "Kindling")
        case .rare: String(localized: "The Road")
        case .epic: String(localized: "The Summit")
        case .legendary: String(localized: "Beyond")
        }
    }

    /// The one rarity colour set, app-wide: common white, rare blue, epic violet, legendary gold.
    /// Chest rings, labels, the opening scene, collectibles and the widget pictures all read it. Common is grey on
    /// a light field, where white would not read.
    var color: Color {
        switch self {
        case .common: Color(UIColor { $0.userInterfaceStyle == .light ? UIColor(Color(hex: 0x8C96A0)) : .white })
        case .rare: Color(hex: 0x3BB4F2)
        case .epic: Color(hex: 0xC77DFF)
        case .legendary: NoopHTMLColor.gold
        }
    }
}
#endif
