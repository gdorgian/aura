#if os(iOS)
import SwiftUI
import Biscuit
import StrandFitness

// Equipping a look (plan U13, U14 step 14): one place that knows, per kind, how a look is drawn, how it looks in
// use, whether it is in use, and how it is put on. The reveal and the Looks page both go
// through it, so a new kind plugs in here and nowhere else.

extension NoopUnlock {
    static func named(_ id: String) -> NoopUnlock? { all.first { $0.id == id } }

    private var collectible: NoopCollectible? { NoopCollectible.named(id) }
    /// A free app icon; the others are collectibles.
    var freeIcon: NoopAppIconChoice? { kind == .icon && source == .free ? NoopAppIconChoice.allCases.first { id == "app-icon-\($0.rawValue)" } : nil }
    private var coat: NoopBiscuitEarnedCoat? { kind == .coat ? NoopBiscuitEarnedCoat(rawValue: String(id.dropFirst("coat-".count))) : nil }
    var skin: NoopFlameSkin? { kind == .flame ? NoopFlameSkin.named(id) : nil }

    /// The colour its glow and its button take.
    var glow: Color {
        if let collectible { return collectible.glow }
        if let skin { return skin.glow }
        if let coat { return coat.color.swiftUI }
        return NoopHTMLColor.warm
    }

    /// Its one line ("Steady as the tide…").
    var line: String {
        if let collectible { return collectible.line.noopLocalized }
        if let skin { return skin.line.noopLocalized }
        if case let .key(how) = source { return how.noopLocalized }
        return ""
    }

    /// A widget is added from the Home Screen, so Aura cannot put it on.
    var canEquip: Bool { kind != .widget }

    @MainActor var inUse: Bool {
        if let collectible { return collectible.inUse }
        if skin != nil { return (UserDefaults.standard.string(forKey: NoopFlameSkin.storageKey) ?? NoopFlameSkin.ember.id) == id }
        if let coat { return NoopBiscuitStyle.shared.coat == .earned(coat) }
        if let freeIcon { return NoopAppIconChoice.current == freeIcon }
        return false
    }

    /// Puts it on. Never takes it off: equipping what is already in use does nothing.
    @MainActor func equip() {
        guard canEquip, !inUse else { return }
        if let collectible { collectible.use() }
        else if skin != nil { UserDefaults.standard.set(id, forKey: NoopFlameSkin.storageKey) }
        else if let coat { NoopBiscuitStyle.shared.coat = .earned(coat) }
        else if let freeIcon {
            UIApplication.shared.setAlternateIconName(freeIcon.alternateIconName)
            AppIconRecord.chose(freeIcon.alternateIconName)
        }
    }
}

/// A look as a tile picture.
struct NoopUnlockArt: View {
    let unlock: NoopUnlock
    var size: CGFloat = 56

    var body: some View {
        Group {
            if let icon = NoopCollectible.named(unlock.id)?.iconChoice ?? unlock.freeIcon {
                NoopAppIconArtwork(choice: icon)
                    .frame(width: size * 0.86, height: size * 0.86)
                    .clipShape(RoundedRectangle(cornerRadius: size * 0.2, style: .continuous))
            } else if let item = NoopCollectible.named(unlock.id) {
                NoopCollectibleArt(item: item, size: size)
            } else if let skin = unlock.skin {
                NoopStreakFlame(count: 1, size: size * 0.86, skin: skin)
            } else {
                BiscuitStillView(mood: .happy, bodyColor: coatColor, eyes: NoopBiscuitStyle.shared.eyes)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private var coatColor: BiscuitColor {
        NoopBiscuitEarnedCoat(rawValue: String(unlock.id.dropFirst("coat-".count)))?.color ?? .resting
    }
}

/// The look in use, not a picture of it: an icon on a Home Screen row under the wearer's own clock, a flame in
/// the streak ring, an orb on its tile, Biscuit wearing it, a widget at its size.
struct NoopUnlockInUse: View {
    let unlock: NoopUnlock

    var body: some View {
        content
            .frame(maxWidth: .infinity)
            .frame(height: 112)
            .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous).strokeBorder(unlock.glow.opacity(0.35), lineWidth: 0.5))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("\(unlock.name.noopLocalized), as it looks in use"))
    }

    @ViewBuilder private var content: some View {
        switch unlock.kind {
        case .icon:
            VStack(spacing: NoopSpace.xs) {
                Text(Date().formatted(.dateTime.hour().minute()))
                    .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold)).foregroundStyle(NoopHTMLColor.copy).monospacedDigit()
                HStack(spacing: NoopSpace.s) {
                    ForEach(0..<3, id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.1)).frame(width: 52, height: 52)
                    }
                    NoopUnlockArt(unlock: unlock, size: 60).shadow(color: unlock.glow.opacity(0.6), radius: 10)
                }
            }
        case .flame:
            let r = NoopProgressSnapshot.rungs(max(1, NoopProgressStore.shared.wear?.current ?? 1))
            NoopStreakRing(count: max(1, NoopProgressStore.shared.wear?.current ?? 1), lastRung: r.last, nextRung: r.next,
                           skin: unlock.skin ?? .ember, size: .small)
        case .orb, .widget:
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(NoopThemeFill(part: .raised))
                .frame(width: 88, height: 88)
                .overlay { NoopUnlockArt(unlock: unlock, size: 64) }
        case .outfit, .coat:
            NoopUnlockArt(unlock: unlock, size: 96)
        }
    }
}
#endif
