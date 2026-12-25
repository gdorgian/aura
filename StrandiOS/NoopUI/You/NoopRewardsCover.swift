#if os(iOS)
import StrandFitness
import SwiftUI

/// Opens what waits, one after another, from wherever the first was tapped. Every chest has the one opening; a chest
/// whose content is chosen then shows its choices. A gift saved for later is not brought up again behind another chest.
struct NoopRewardsCover: View {
    let done: () -> Void
    @State private var current: AuraRewards.Waiting
    @State private var seen: Set<String> = []

    init(first: AuraRewards.Waiting, done: @escaping () -> Void) {
        _current = State(initialValue: first)
        self.done = done
    }

    var body: some View {
        ZStack {
            NoopHTMLColor.canvas.ignoresSafeArea()
            Group {
                switch current {
                case let .chest(chest): NoopChestOpenView(chest: chest, done: next)
                case let .premium(look):
                    NoopChestOpenView(chest: RewardChest(id: current.id, tier: look.rarity, reason: String(localized: "Your healthy days"), earnedAt: Date()),
                                      done: next)
                case let .gift(gift): NoopGiftOpenView(gift: gift, done: next)
                }
            }
            .id(current.id)
            .transition(.opacity)
        }
    }

    private func next() {
        seen.insert(current.id)
        guard let following = Self.following(AuraRewards.shared.waiting, seen: seen) else { return done() }
        noopWithAnimation(NoopMotion.fade) { current = following }
    }

    static func following(_ waiting: [AuraRewards.Waiting], seen: Set<String>) -> AuraRewards.Waiting? {
        waiting.first {
            guard !seen.contains($0.id) else { return false }
            if case let .gift(gift) = $0 { return !gift.opened }
            return true
        }
    }
}

/// A chest with a choice in it: the opening, then the choice. One already opened goes straight to its choice.
private struct NoopGiftOpenView: View {
    let gift: AuraRoomStore.Gift
    let done: () -> Void
    @State private var options: [String]?

    var body: some View {
        if let options {
            NoopGiftChoice(gift: gift, options: options, done: done).transition(.opacity)
        } else if gift.opened {
            NoopHTMLColor.canvas.ignoresSafeArea().task {
                // Won meanwhile, or nothing left: the choices are worked out anew.
                if case let .choice(now)? = AuraRewards.shared.open(gift.id) { options = now } else { done() }
            }
        } else {
            NoopChestOpenView(chest: chest, choose: { now in noopWithAnimation(NoopMotion.fade) { options = now } }, done: done)
        }
    }

    private var chest: RewardChest {
        let (tier, reason): (RewardChest.Tier, String) = switch gift.kind {
        case .first: (.rare, String(localized: "Your first medal"))
        case .weekly: (.rare, String(localized: "Your weekly focus"))
        case .season: (.epic, String(localized: "Your first focus this season"))
        }
        return RewardChest(id: gift.id, tier: tier, reason: reason, earnedAt: Date())
    }
}

/// Keep one of these: two looks from a weekly chest, all eight backgrounds from the first, one from a season.
private struct NoopGiftChoice: View {
    let gift: AuraRoomStore.Gift
    let options: [String]
    let done: () -> Void

    @State private var picked: String
    /// Taken: the same page then asks whether to use it now.
    @State private var kept: NoopLook?

    init(gift: AuraRoomStore.Gift, options: [String], done: @escaping () -> Void) {
        self.gift = gift
        self.options = options
        self.done = done
        _picked = State(initialValue: options.first ?? "")
    }

    private var looks: [NoopLook] { options.compactMap(NoopLook.named) }

    var body: some View {
        VStack(spacing: 0) {
            NoopSheetHeader(title: title, close: done).padding(.horizontal, NoopSpace.l).padding(.vertical, NoopSpace.s)
            ScrollView {
                VStack(spacing: NoopSpace.l) {
                    if let kept { taken(kept) } else { choice }
                }
                .padding(.horizontal, NoopSpace.l).padding(.bottom, NoopSpace.l)
                .frame(maxWidth: 560).frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize)
            VStack(spacing: NoopSpace.xs) {
                if let kept {
                    NoopActionButton(title: "Use it") {
                        kept.use()
                        NoopHaptics.play(.settle)
                        done()
                    }
                    .noopGoldButton()
                    NoopActionButton(title: "Later", variant: .plain, action: done)
                } else {
                    if let look = NoopLook.named(picked) {
                        NoopActionButton(title: String(localized: "Keep \(look.name)")) { keep(look) }.noopGoldButton()
                    }
                    NoopActionButton(title: "Save for later", variant: .plain, action: done)
                }
            }
            .environment(\.noopAccent, .of(NoopHTMLColor.inkSoft))
            .padding(.horizontal, NoopSpace.l).padding(.bottom, NoopSpace.s)
            .frame(maxWidth: 560)
        }
        .background(NoopCanvasFill())
    }

    private var title: String {
        switch gift.kind {
        case .first: "Your first background"
        case .weekly: "Weekly chest"
        case .season: "Seasonal background"
        }
    }

    @ViewBuilder private var choice: some View {
        let looks = self.looks
        let backgrounds = looks.allSatisfy { $0.kind == .background }
        VStack(spacing: NoopSpace.xs) {
            NoopChestArt(tier: gift.kind == .season ? .epic : .rare, size: 132, waiting: true)
            Text(looks.count == 1 ? "This one is yours" : backgrounds ? "Choose a background" : "Choose a look")
                .font(NoopHTMLFont.outfit(NoopType.title2, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
                .accessibilityAddTraits(.isHeader)
            Text(line(looks.count, backgrounds)).font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
        }
        .multilineTextAlignment(.center)
        if looks.count > 2 {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: NoopSpace.s), GridItem(.flexible(), spacing: NoopSpace.s)], spacing: NoopSpace.s) {
                ForEach(looks) { option($0, height: 120) }
            }
        } else {
            ForEach(looks) { option($0, height: 190) }
        }
    }

    private func line(_ count: Int, _ backgrounds: Bool) -> LocalizedStringKey {
        if count == 1 { return "Keep it with your looks." }
        if !backgrounds { return "Keep one of these two looks." }
        return count == 2 ? "Keep one of these two backgrounds for Today." : "Keep one of these backgrounds for Today."
    }

    private func option(_ look: NoopLook, height: CGFloat) -> some View {
        let on = look.id == picked, shape = RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous)
        return Button {
            guard !on else { return }
            NoopHaptics.play(.tick)
            picked = look.id
        } label: {
            ZStack {
                if look.kind == .background { NoopScenePicture(scene: look.id) }
                else { NoopLookPicture(look: look, size: 92) }
            }
            .frame(maxWidth: .infinity).frame(height: height)
            .background(NoopThemeFill(part: .raised))
            .overlay(alignment: .bottom) {
                LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: .top, endPoint: .bottom).frame(height: height * 0.6)
            }
            .overlay(alignment: .bottomLeading) {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: look.name).font(NoopHTMLFont.outfit(height > 150 ? NoopType.title3 : NoopType.subhead, weight: .semibold)).foregroundStyle(.white)
                        if look.kind != .background {
                            Text(verbatim: look.kindTitle).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(.white.opacity(0.8))
                        }
                    }
                    Spacer(minLength: NoopSpace.xs)
                    if options.count > 1 {
                        Circle().strokeBorder(on ? .clear : .white.opacity(0.7), lineWidth: 1.5)
                            .background { if on { Circle().fill(Color(hex: 0x96EFD2)) } }
                            .overlay { if on { Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)).foregroundStyle(Color(hex: 0x10342B)) } }
                            .frame(width: 26, height: 26)
                    }
                }
                .padding(NoopSpace.m)
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(on && options.count > 1 ? Color(hex: 0x90E9CE) : .white.opacity(0.14), lineWidth: on && options.count > 1 ? 2 : 0.5))
            .contentShape(shape)
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(look.name), \(look.kindTitle)"))
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }

    private func taken(_ look: NoopLook) -> some View {
        VStack(spacing: NoopSpace.m) {
            NoopLookHero(look: look, owned: true)
            VStack(spacing: NoopSpace.xxs) {
                Text(verbatim: look.name).font(NoopHTMLFont.outfit(NoopType.title2, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
                Text(verbatim: look.place).font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
            }
            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, NoopSpace.l)
    }

    private func keep(_ look: NoopLook) {
        // An offer can change behind an open page, by a backup read in: then it is worked out again next time.
        guard AuraRewards.shared.claim(gift, choice: look.id, equip: false) else { return done() }
        NoopHaptics.play(.newBest)
        guard look.canUse else { return done() }
        noopWithAnimation(NoopMotion.pop) { kept = look }
    }
}

/// A sport medal seen for the first time: the medal to turn, the sport and what the tier took.
struct NoopSportMedalMoment: View {
    let key: String
    let done: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let medal = NoopProgressStore.shared.sportMedals.first { p in (1...max(1, p.tier)).contains { p.sport.key(tier: $0) == key } }
        VStack(spacing: NoopSpace.l) {
            Spacer(minLength: 0)
            if let medal {
                let subject = NoopTrophySubject.sport(medal)
                AuraMedalRenderer(key: key, title: subject.name, subtitle: subject.tierName(medal.tier), earned: medal.crossed.last ?? Date())
                    .frame(maxWidth: 310)
                Label(reduceMotion ? String(localized: "Tap to flip") : String(localized: "Drag to turn · Tap to flip"), systemImage: "rotate.3d")
                    .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy).accessibilityHidden(true)
                VStack(spacing: NoopSpace.xs) {
                    Text(verbatim: "\(subject.tierName(medal.tier)) · \(String(localized: "Sport medal"))")
                        .font(NoopHTMLFont.sans(NoopType.footnote, weight: .medium)).foregroundStyle(NoopMedalMetal.of(key).gem)
                    Text(verbatim: subject.name).font(NoopHTMLFont.serif(NoopType.title1)).foregroundStyle(NoopHTMLColor.ink)
                    Text(verbatim: subject.amount(subject.value)).font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                    if medal.tier < subject.thresholds.count {
                        Text("Next tier at \(subject.amount(subject.thresholds[medal.tier]))")
                            .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                    }
                }
                .multilineTextAlignment(.center)
                .accessibilityElement(children: .combine)
            }
            Spacer(minLength: 0)
            NoopActionButton(title: "Continue", action: done)
        }
        .padding(NoopSpace.l)
        .frame(maxWidth: 560).frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(NoopCanvasFill())
    }
}
#endif
