#if os(iOS)
import Biscuit
import StrandFitness
import SwiftUI

/// One look: a background for Today, or anything `NoopUnlock` lists.
struct NoopLook: Identifiable, Equatable {
    enum Kind: CaseIterable { case background, orb, flame, icon, widget, outfit, coat, strap }

    let id: String
    let kind: Kind
    /// The short name under its picture, in the app's language.
    let name: String
    var unlock: NoopUnlock? { NoopUnlock.named(id) }

    static func background(_ id: String) -> NoopLook {
        let scene = AuraRoomStore.painting(id)
        return NoopLook(id: scene, kind: .background, name: sceneName(scene))
    }

    /// A look by the id a chest, a gift or the owned list keeps; nil for an id Aura no longer has.
    static func named(_ id: String) -> NoopLook? {
        if AuraRoomStore.isBackground(id) { return background(id) }
        if let weave = NoopStrapWeave(rawValue: id) { return NoopLook(id: id, kind: .strap, name: weave.name) }
        guard let unlock = NoopUnlock.named(id) else { return nil }
        let kind: Kind = switch unlock.kind {
        case .icon: .icon
        case .orb: .orb
        case .flame: .flame
        case .outfit: .outfit
        case .coat: .coat
        case .widget: .widget
        }
        let name: String = switch id {
        case "orb-dawn": String(localized: "Dawn")
        case "orb-lagoon": String(localized: "Lagoon")
        case "orb-orchid": String(localized: "Orchid")
        case "orb-cinder": String(localized: "Cinder")
        case "orb-gold": String(localized: "Gold")
        case "orb-void": String(localized: "Void")
        case "orb-crema": String(localized: "Crema")
        case "face-coach": String(localized: "Coach")
        case "face-glasses": String(localized: "Studious")
        case "face-nightcap": String(localized: "Sleepy")
        case "face-crown": String(localized: "Crowned")
        case "widget-fire": String(localized: "Keeper's Fire")
        case "widget-road": String(localized: "Chest Road")
        default: (NoopCollectible.named(id)?.iconChoice?.rawValue ?? unlock.name).noopLocalized
        }
        return NoopLook(id: id, kind: kind, name: name)
    }

    private static func sceneName(_ scene: String) -> String {
        switch scene {
        case "reef": String(localized: "Glass coast")
        case "ridge": String(localized: "Dawn pass")
        case "court": String(localized: "Match point")
        case "studio": String(localized: "Dusk gallery")
        case "lights": String(localized: "Floodlights")
        case "garden": String(localized: "Red maple")
        case "pines": String(localized: "Stillwater")
        case "frost": String(localized: "Winter veil")
        case "winter": String(localized: "Snowlight")
        case "spring": String(localized: "First Green")
        case "summer": String(localized: "Solstice Bay")
        case "straight": String(localized: "Home Straight")
        case "terraces": String(localized: "Warm Terraces")
        case "lanes": String(localized: "Early Lanes")
        case "dunes": String(localized: "Slow Dunes")
        case "towers": String(localized: "Red Towers")
        case "lake": String(localized: "Mirror Lake")
        case "clouds": String(localized: "Above the Clouds")
        case "moongate": String(localized: "Moon Gate")
        default: String(localized: "Copper Garden")
        }
    }

    var kindTitle: String {
        switch kind {
        case .background: String(localized: "Today background")
        case .orb: String(localized: "Orb")
        case .flame: String(localized: "Streak flame")
        case .icon: String(localized: "App icon")
        case .widget: String(localized: "Widget")
        case .outfit: String(localized: "Biscuit on your widget")
        case .coat: String(localized: "Biscuit's coat")
        case .strap: String(localized: "Strap weave")
        }
    }

    /// Where an owned look shows.
    @MainActor var place: String {
        switch kind {
        case .background:
            DaySky.enabled ? String(localized: "Your live sky and weather stay on Today.")
                : String(localized: "Your live sky and weather show with it. Using it turns the weather sky on.")
        case .orb: String(localized: "It colours the orb on Body age.")
        case .flame: String(localized: "You'll see this flame on your wear streak.")
        case .icon: String(localized: "Aura wears it on your Home Screen.")
        case .widget: String(localized: "Add it from your Home Screen: press and hold, then tap +.")
        case .outfit: String(localized: "Biscuit wears it on your widget.")
        case .coat: String(localized: "Biscuit wears it in Aura.")
        case .strap: String(localized: "Your strap wears it everywhere in Aura.")
        }
    }

    /// The backgrounds and the premium looks are kept in `AuraRoomStore`, every other look by its unlock.
    private var inRoom: Bool { kind == .background || kind == .strap }
    @MainActor var isOwned: Bool { inRoom ? AuraRoomStore.shared.owned.contains(id) : unlock?.isOwned ?? false }
    /// A widget is added from the Home Screen, so Aura cannot put it on.
    var canUse: Bool { kind != .widget }
    @MainActor var inUse: Bool { kind == .strap ? AuraRoomStore.shared.strap == id : kind == .background ? AuraRoomStore.shared.equipped == id : unlock?.inUse ?? false }

    /// Puts it on; it never takes one off.
    @MainActor func use() {
        if kind == .strap { return AuraRoomStore.shared.wear(strap: id) }
        guard kind == .background else { unlock?.equip(); return }
        AuraRoomStore.shared.equip(id)
        // A background stands under the weather sky, so with that off nothing would show.
        if AuraRoomStore.shared.equipped == id, !DaySky.enabled { DaySky.enabled = true }
    }
}

extension NoopStrapWeave {
    var name: String {
        switch self {
        case .tide: String(localized: "Tide weave")
        case .ember: String(localized: "Ember weave")
        case .aurora: String(localized: "Aurora weave")
        }
    }

    /// The one the wearer put on.
    @MainActor static var worn: NoopStrapWeave? { NoopStrapWeave(rawValue: AuraRoomStore.shared.strap) }
}

extension NoopStrapPicture.Model {
    /// The wearer's own band.
    @MainActor static var worn: Self {
        AppModel.shared.flatMap(NoopYouStrap.current)?.picture
            ?? UserDefaults.standard.string(forKey: Repository.fitbitModelKey).flatMap(fitbit(named:)) ?? .whoop5
    }
}

// MARK: - Pictures

/// A background's painting, read off the main thread; `small` is the grid's size.
struct NoopScenePicture: View {
    let scene: String
    var small = false
    @State private var image: UIImage?

    var body: some View {
        Color.clear
            .overlay {
                if let image { Image(uiImage: image).resizable().scaledToFill().transition(.opacity) }
            }
            .background(NoopThemeFill(part: .raised))
            .clipped()
            .task(id: scene) {
                let scene = self.scene, small = self.small
                let decoded = await Task.detached(priority: .userInitiated) {
                    small ? AuraMedalArt.tile(scene) : AuraMedalArt.scene(scene, pixels: 1200)
                }.value
                if !Task.isCancelled { image = decoded }
            }
            .accessibilityHidden(true)
    }
}

/// A look as its tile shows it, filling the tile.
struct NoopLookPicture: View {
    let look: NoopLook
    var size: CGFloat = 46

    var body: some View {
        if look.kind == .background { NoopScenePicture(scene: look.id, small: true) }
        else if let weave = NoopStrapWeave(rawValue: look.id) { NoopStrapPicture(model: .worn, width: size, weave: weave) }
        else if let skin = look.unlock?.skin { NoopFlameFire(skin: skin, lit: true, w: size * 0.72, h: size * 0.94) }
        else if let unlock = look.unlock { NoopUnlockArt(unlock: unlock, size: size) }
    }
}

/// "✓ Owned", "Locked" or the chest that brings it, on a look's picture.
private struct NoopLookPill: View {
    let owned: Bool
    var won = false

    var body: some View {
        HStack(spacing: NoopSpace.xxs) {
            Image(systemName: won ? "gift.fill" : owned ? "checkmark" : "lock.fill").font(.system(size: 11, weight: .bold))
                .foregroundStyle(won ? NoopYouGold.ink : owned ? NoopYouColor.good : NoopHTMLColor.copy)
            Text(won ? "A chest is waiting" : owned ? "Owned" : "Locked").font(NoopHTMLFont.sans(NoopType.caption, weight: .medium)).foregroundStyle(.white)
        }
        .padding(.horizontal, NoopSpace.s).frame(minHeight: 30)
        .background(Color.black.opacity(0.55), in: Capsule())
    }
}

/// A look at the size of a sheet: the painting itself, or the look in use.
struct NoopLookHero: View {
    let look: NoopLook
    let owned: Bool
    private var premium: Bool { AuraPremium.named(look.id) != nil }
    /// Won, and still in its chest.
    private var won: Bool { !owned && AuraRoomStore.shared.premiumWaiting.contains { $0.id == look.id } }

    var body: some View {
        Group {
            if look.kind == .background { NoopScenePicture(scene: look.id).frame(height: 190) }
            else if let weave = NoopStrapWeave(rawValue: look.id) { NoopStrapPicture(model: .worn, width: 150, weave: weave).frame(maxWidth: .infinity).frame(height: 190) }
            else if let skin = look.unlock?.skin { NoopFlameFire(skin: skin, lit: true, w: 84, h: 110).frame(maxWidth: .infinity).frame(height: 190) }
            else if let unlock = look.unlock { NoopUnlockInUse(unlock: unlock).frame(height: 190) }
        }
        // A premium look is shown as it will be: it is something to look forward to.
        .saturation(owned || premium ? 1 : 0.35).opacity(owned || premium ? 1 : 0.6)
        .background(NoopThemeFill(part: .raised))
        .clipShape(RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous))
        .overlay(alignment: .topLeading) { NoopLookPill(owned: owned, won: won).padding(NoopSpace.s) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(look.name), \(won ? String(localized: "A chest is waiting") : owned ? String(localized: "Owned") : String(localized: "Locked"))"))
    }
}

/// The gold of everything won.
extension View {
    func noopGoldButton() -> some View { environment(\.noopAccent, NoopAccent(fill: NoopYouGold.ink, ink: NoopYouGold.onGold)) }
}
#endif
