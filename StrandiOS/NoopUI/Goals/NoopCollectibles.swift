#if os(iOS)
import SwiftUI
import Biscuit
import StrandFitness

// MARK: - Orb colours

/// A colour for the Aura orb. Chests gave them until 12.5; one already won stays and can be used. It replaces the wash that follows your age difference;
/// the number beside the orb still says it.
struct NoopOrbSkin {
    let id: String
    let top: UInt32
    let bottom: UInt32

    var palette: (top: Color, bottom: Color) { (Color(hex: top), Color(hex: bottom)) }

    static let storageKey = "noop.orb.skin"
    static let all = [
        NoopOrbSkin(id: "orb-dawn", top: 0xFFB199, bottom: 0xFF6FA3),
        NoopOrbSkin(id: "orb-lagoon", top: 0x2DE2E6, bottom: 0x6AA9FF),
        NoopOrbSkin(id: "orb-orchid", top: 0xC77DFF, bottom: 0xFF8FD8),
        NoopOrbSkin(id: "orb-cinder", top: 0xFF7A45, bottom: 0xFFC56B),
        NoopOrbSkin(id: "orb-gold", top: 0xE9C15A, bottom: 0xFFF1B8),
        NoopOrbSkin(id: "orb-void", top: 0x6B6BFF, bottom: 0xE8E6FF),
        // Only for supporters (`NoopSupportPrompt`).
        NoopOrbSkin(id: "orb-crema", top: 0xF7E4C8, bottom: 0xB97A45),
    ]

    static func named(_ id: String) -> NoopOrbSkin? { all.first { $0.id == id } }
}

// MARK: - The catalogue

/// Every look besides a flame, a coat or a background. None can be bought and none is on offer until it is won.
struct NoopCollectible: Identifiable, Equatable {
    enum Kind: CaseIterable {
        case orb, icon, face, widget

        var title: String {
            switch self {
            case .orb: "Orb colours"
            case .icon: "App icons"
            case .face: "Biscuit on your widget"
            case .widget: "Widgets"
            }
        }
    }

    let id: String
    let kind: Kind
    let name: String
    let rarity: RewardChest.Tier
    let line: String
    let glow: Color

    var item: RewardItem { RewardItem(id: id, rarity: rarity) }

    static let faceKey = "noop.widget.face"

    static let all: [NoopCollectible] = [
        .init(id: "orb-dawn", kind: .orb, name: "Dawn orb", rarity: .common, line: "The first light on the orb.", glow: Color(hex: 0xFF6FA3)),
        .init(id: "orb-lagoon", kind: .orb, name: "Lagoon orb", rarity: .common, line: "Still water, all the way down.", glow: Color(hex: 0x2DE2E6)),
        .init(id: "orb-orchid", kind: .orb, name: "Orchid orb", rarity: .rare, line: "Grown slowly, in the dark.", glow: Color(hex: 0xC77DFF)),
        .init(id: "orb-cinder", kind: .orb, name: "Cinder orb", rarity: .rare, line: "What stays warm after the fire.", glow: Color(hex: 0xFF7A45)),
        .init(id: "orb-gold", kind: .orb, name: "Gold orb", rarity: .epic, line: "For the ones who never miss.", glow: Color(hex: 0xE9C15A)),
        .init(id: "orb-void", kind: .orb, name: "Void orb", rarity: .legendary, line: "Few have seen it. Fewer can say how.", glow: Color(hex: 0x6B6BFF)),
        .init(id: "icon-ember", kind: .icon, name: "Ember icon", rarity: .rare, line: "Your fire, on your Home Screen.", glow: NoopHTMLColor.warm),
        .init(id: "icon-frost", kind: .icon, name: "Frost icon", rarity: .epic, line: "It burns cold, and everyone can see it.", glow: Color(hex: 0xBFE9FF)),
        .init(id: "orb-crema", kind: .orb, name: "Crema orb", rarity: .legendary, line: "For the people who keep Aura going.", glow: Color(hex: 0xE3A867)),
        .init(id: "icon-crema", kind: .icon, name: "Crema icon", rarity: .legendary, line: "Only supporters have this one.", glow: Color(hex: 0xE3A867)),
        .init(id: "icon-aurora", kind: .icon, name: "Aurora icon", rarity: .legendary, line: "The rarest light, one tap away.", glow: Color(hex: 0x7CF5D8)),
        .init(id: "face-coach", kind: .face, name: "Coach Biscuit", rarity: .common, line: "Whistle ready, on your widget.", glow: NoopHTMLColor.warm),
        .init(id: "face-glasses", kind: .face, name: "Studious Biscuit", rarity: .rare, line: "Has read all your data. Twice.", glow: Color(hex: 0x8FC3EA)),
        .init(id: "face-nightcap", kind: .face, name: "Sleepy Biscuit", rarity: .rare, line: "Wants you in bed by eleven.", glow: Color(hex: 0xC77DFF)),
        .init(id: "face-crown", kind: .face, name: "Crowned Biscuit", rarity: .legendary, line: "Bow. Or at least train.", glow: NoopHTMLColor.gold),
        .init(id: "widget-fire", kind: .widget, name: "Keeper's Fire widget", rarity: .rare, line: "Your flame and your count, burning on your Home Screen.", glow: NoopHTMLColor.warm),
        .init(id: "widget-road", kind: .widget, name: "Chest Road widget", rarity: .epic, line: "The next chest, always in sight.", glow: NoopHTMLColor.gold),
    ]

    /// What a chest may hold and the collection shows now: outfits only while Biscuit is on. Anything
    /// already won stays owned and comes back when it does.
    /// Supporter items are never in a chest; they show in the collection once a supporter has them. Orbs show only
    /// once owned: no chest gives them any more.
    @MainActor static var offered: [NoopCollectible] {
        let owned = NoopGoalsStore.shared.owned
        let base = all.filter {
            $0.kind == .orb ? owned.contains($0.id) : !NoopSupportReward.ids.contains($0.id) || NoopSupportPrompt.isSupporter
        }
        return NoopAISwitches.biscuitOn ? base : base.filter { $0.kind != .face }
    }
    /// What a chest may give: never a supporter item, and no orb.
    @MainActor static var inChests: [NoopCollectible] { offered.filter { $0.kind != .orb && !NoopSupportReward.ids.contains($0.id) } }

    static func named(_ id: String) -> NoopCollectible? { all.first { $0.id == id } }

    static func outfit(forFace id: String) -> BiscuitOutfit? {
        switch id {
        case "face-coach": .coach
        case "face-glasses": .glasses
        case "face-nightcap": .nightcap
        case "face-crown": .crown
        default: nil
        }
    }

    var iconChoice: NoopAppIconChoice? { NoopAppIconChoice.allCases.first { $0.wonWith == id } }

    @MainActor var inUse: Bool {
        switch kind {
        case .orb: UserDefaults.standard.string(forKey: NoopOrbSkin.storageKey) == id
        case .icon: NoopAppIconChoice.current == iconChoice
        case .face: UserDefaults.standard.string(forKey: Self.faceKey) == id
        case .widget: false
        }
    }

    /// Puts it to use, or takes it off again if already in use.
    @MainActor func use() {
        switch kind {
        case .orb: UserDefaults.standard.set(inUse ? "" : id, forKey: NoopOrbSkin.storageKey)
        case .icon:
            let name = inUse ? nil : iconChoice?.alternateIconName
            UIApplication.shared.setAlternateIconName(name)
            AppIconRecord.chose(name)
        case .face:
            UserDefaults.standard.set(inUse ? "" : id, forKey: Self.faceKey)
            NoopCompanionPublish.publish(trainedToday: false)
        case .widget: break
        }
    }
}

// MARK: - Art

/// A collectible as drawn on its reward card and its tile.
struct NoopCollectibleArt: View {
    let item: NoopCollectible
    var size: CGFloat = 56

    var body: some View {
        Group {
            switch item.kind {
            case .orb:
                let p = NoopOrbSkin.named(item.id)?.palette
                Circle()
                    .fill(LinearGradient(colors: [p?.top ?? .white, p?.bottom ?? .white], startPoint: .top, endPoint: .bottom))
                    .frame(width: size * 0.8, height: size * 0.8)
                    .shadow(color: item.glow.opacity(0.7), radius: size * 0.16)
            case .icon:
                RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
                    .fill(Color(hex: 0x0F1312))
                    .overlay {
                        NoopTierFlame(skin: item.iconChoice?.flame ?? .ember, size: size * 0.6)
                    }
                    .overlay(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous).strokeBorder(NoopHTMLColor.border, lineWidth: 0.5))
                    .frame(width: size * 0.86, height: size * 0.86)
            case .face:
                BiscuitStillView(mood: .happy, outfits: NoopCollectible.outfit(forFace: item.id).map { [$0] } ?? [], eyes: NoopBiscuitStyle.shared.eyes)
                    .frame(width: size, height: size)
            case .widget:
                RoundedRectangle(cornerRadius: size * 0.2, style: .continuous)
                    .fill(NoopThemeFill(part: .raised))
                    .overlay {
                        if item.id == "widget-road" {
                            NoopChestArt(tier: .epic, size: size * 0.56).frame(width: size * 0.56, height: size * 0.5)
                        } else {
                            NoopStreakFlame(count: 1, size: size * 0.5)
                        }
                    }
                    .frame(width: size * 0.86, height: size * 0.86)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
#endif
