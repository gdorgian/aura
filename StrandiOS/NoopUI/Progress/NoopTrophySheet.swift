#if os(iOS)
import SwiftUI
import StrandFitness

/// What the one trophy page can show: a trophy, or a sport's medal.
enum NoopTrophySubject: Identifiable, Equatable {
    case trophy(TrophyProgress)
    case sport(AuraSportMedals.Progress)

    var id: String {
        switch self {
        case let .trophy(p): p.id
        case let .sport(p): "sport-\(p.sport.slug)"
        }
    }

    var name: String {
        switch self {
        case let .trophy(p): NoopTrophyLook.name(p.trophy)
        case let .sport(p): p.sport.name.noopLocalized
        }
    }

    /// The area it belongs to, as the chips over All trophies name it.
    var area: String {
        switch self {
        case let .trophy(p): NoopTrophyLook.area(p.trophy.family)
        case .sport: String(localized: "Sports")
        }
    }

    var isPrivate: Bool {
        switch self {
        case let .trophy(p): p.trophy.isPrivate
        case let .sport(p): p.sport.isPrivate
        }
    }

    var thresholds: [Double] {
        switch self {
        case let .trophy(p): p.trophy.thresholds
        case .sport: AuraSportMedals.thresholds.map(Double.init)
        }
    }

    var value: Double {
        switch self {
        case let .trophy(p): p.value
        case let .sport(p): Double(p.activeDays)
        }
    }

    /// The day each tier held was earned, Tier I first. A trophy's saved award counts first: a tier is never lost, even
    /// when the data that earned it is gone.
    @MainActor var earned: [Date] {
        switch self {
        case let .trophy(p):
            let saved = NoopProgressStore.shared.awarded
            return p.trophy.thresholds.indices.compactMap { i in
                saved[p.trophy.awardId(tier: i + 1)] ?? (i < p.crossed.count ? p.crossed[i] : nil)
            }
        case let .sport(p): return p.crossed
        }
    }

    /// The award id of a tier, 1-based; its artwork has the same one.
    func key(tier: Int) -> String? {
        switch self {
        case let .trophy(p): p.trophy.awardId(tier: tier)
        case let .sport(p): p.sport.key(tier: tier)
        }
    }

    /// "Tier III"; "Earned" for a trophy with one tier.
    func tierName(_ tier: Int) -> String {
        guard thresholds.count > 1 else { return String(localized: "Earned") }
        return NoopMedal.Tier(rawValue: tier)?.name ?? ""
    }

    /// "500 nights of 7 h", "15 active days".
    func amount(_ v: Double) -> String {
        switch self {
        case let .trophy(p): NoopTrophyLook.amount(v, p.trophy)
        case .sport: String(localized: "\(Int(v)) active days")
        }
    }

    /// "21 of 30" toward a tier.
    func count(toward tier: Int) -> String {
        switch self {
        case let .trophy(p): NoopTrophyLook.count(p.value, of: p.trophy.thresholds[tier - 1], p.trophy)
        case let .sport(p): String(localized: "\(p.activeDays) of \(AuraSportMedals.thresholds[tier - 1])")
        }
    }

    /// The family colour of a trophy; a sport medal takes its artwork's.
    var enamel: Color {
        switch self {
        case let .trophy(p): NoopTrophyLook.enamel(p.trophy)
        case .sport: NoopMedalMetal.of(key(tier: 1)).gem
        }
    }
}

/// One trophy or one sport's medal, the same page from You, Today and every strip: the medal to turn and flip, one line
/// to the next tier, and the tiers folded under it, each with its day and what it paid. A held tier's row puts that
/// tier's medal on top.
struct NoopTrophySheet: View {
    let subject: NoopTrophySubject
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var picked: Int?
    /// The tiers are open: the medal steps up beside the name.
    @State private var open = false

    private let store = NoopProgressStore.shared
    private var trophy: Trophy? { if case let .trophy(p) = subject { p.trophy } else { nil } }
    private var tiered: Bool { subject.thresholds.count > 1 }

    var body: some View {
        let earned = subject.earned
        let shown = min(picked ?? earned.count, earned.count)
        let tint = shown > 0 && !subject.isPrivate ? NoopMedalMetal.of(subject.key(tier: shown)).gem : subject.enamel
        ScrollView {
            VStack(spacing: NoopSpace.l) {
                if !open { hero(earned, shown) }
                next(earned, tint)
                if tiered { tiers(earned, shown) } else { single(earned) }
                if case let .trophy(p) = subject, tiered, p.next != nil, earned.count < subject.thresholds.count {
                    chase(p, tier: earned.count + 1, tint)
                }
            }
            .padding(.horizontal, NoopSpace.l).padding(.top, NoopSpace.xs).padding(.bottom, NoopSpace.xl)
        }
        .scrollIndicators(.hidden)
        .noopSheetHeader { header(shown) }
        .background {
            ZStack {
                Rectangle().fill(NoopCanvasFill()).ignoresSafeArea()
                LinearGradient(colors: [tint.opacity(0.20), tint.opacity(0.04), .clear], startPoint: .top, endPoint: .center).ignoresSafeArea()
            }
        }
    }

    private func header(_ shown: Int) -> some View {
        HStack(spacing: NoopSpace.s) {
            if open {
                rowMedal(max(1, shown), held: shown > 0).frame(width: 48, height: 48).accessibilityHidden(true)
                Text(verbatim: subject.name).font(NoopHTMLFont.outfit(NoopType.title3, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
                    .lineLimit(2).minimumScaleFactor(0.8).accessibilityAddTraits(.isHeader)
            } else {
                Text(verbatim: subject.area).font(NoopHTMLFont.sans(NoopType.subhead, weight: .medium)).foregroundStyle(NoopHTMLColor.copy)
            }
            Spacer(minLength: NoopSpace.xs)
            NoopCloseButton(label: "Close") { dismiss() }
        }
        // Clear of the closed Duo's status items, where its close button sits.
        .noopSheetShoulder()
    }

    /// The tier's own medal in 3D. A trophy not earned yet, and Clear Run with its Sober chip, keep their still one.
    @ViewBuilder private func hero(_ earned: [Date], _ shown: Int) -> some View {
        VStack(spacing: NoopSpace.s) {
            if !subject.isPrivate, shown > 0, let key = subject.key(tier: shown), AuraMedalArt.item(key) != nil {
                AuraMedalRenderer(key: key, title: subject.name, subtitle: subject.tierName(shown), earned: earned[shown - 1])
                    .frame(maxWidth: 260)
                Label(reduceMotion ? String(localized: "Tap to flip") : String(localized: "Drag to turn · Tap to flip"),
                      systemImage: "rotate.3d")
                    .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                    .accessibilityHidden(true)
            } else if case let .trophy(p) = subject {
                NoopTrophyLook.medal(p, size: .hero).scaleEffect(0.78).frame(height: 230)
            }
            Text(verbatim: subject.name)
                .font(NoopHTMLFont.serif(NoopType.title1)).foregroundStyle(NoopHTMLColor.ink)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
        }
        .frame(maxWidth: .infinity)
    }

    /// "76 weigh-ins to Tier IV" and its bar; nothing once every tier is held.
    @ViewBuilder private func next(_ earned: [Date], _ tint: Color) -> some View {
        if earned.count < subject.thresholds.count {
            let target = subject.thresholds[earned.count]
            let share = min(1, max(0, subject.value / target))
            let left = subject.amount(max(0, target - subject.value))
            VStack(spacing: NoopSpace.s) {
                Text(verbatim: tiered ? String(localized: "trophy.to-tier", defaultValue: "\(left) to \(subject.tierName(earned.count + 1))", comment: "Amount left to the next tier: 76 weigh-ins to Tier IV") : String(localized: "\(left) to go"))
                    .font(NoopHTMLFont.outfit(NoopType.subhead)).foregroundStyle(NoopHTMLColor.ink).monospacedDigit()
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                NoopProgressBar(progress: share, color: tint, height: 6)
                    .noopAnimation(NoopMotion.driftLonger, value: share).frame(maxWidth: 260)
            }
            .accessibilityElement(children: .combine)
        }
    }

    // MARK: Tiers

    private func tiers(_ earned: [Date], _ shown: Int) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { noopWithAnimation(NoopMotion.swap) { open.toggle() } } label: {
                HStack {
                    Text("Tiers I to V").font(NoopHTMLFont.outfit(NoopType.body, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
                    Spacer(minLength: NoopSpace.xs)
                    Image(systemName: "chevron.down").font(.system(size: 14, weight: .semibold)).foregroundStyle(NoopHTMLColor.copy)
                        .rotationEffect(.degrees(open ? 180 : 0)).accessibilityHidden(true)
                }
                .frame(minHeight: 56).contentShape(Rectangle())
            }
            .buttonStyle(NoopHTMLPressStyle())
            .accessibilityValue(open ? Text("Expanded") : Text("Collapsed"))
            if open {
                Text(verbatim: rule).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                    .fixedSize(horizontal: false, vertical: true).padding(.bottom, NoopSpace.s)
                ForEach(subject.thresholds.indices, id: \.self) { i in
                    let tier = i + 1
                    Rectangle().fill(NoopHTMLColor.borderStrong).frame(height: 0.5)
                    if tier <= earned.count, earned.count > 1, !subject.isPrivate {
                        Button { NoopHaptics.play(.tick); picked = tier } label: { row(tier, earned, marked: tier == shown) }
                            .buttonStyle(NoopHTMLPressStyle())
                            .accessibilityAddTraits(tier == shown ? .isSelected : [])
                            .accessibilityHint("Shows this tier's medal")
                    } else {
                        row(tier, earned, marked: false)
                    }
                }
            }
        }
        .padding(.horizontal, NoopSpace.cardPadding)
        .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous).strokeBorder(NoopHTMLColor.border, lineWidth: 0.5))
    }

    /// `marked`: this tier's medal is the one on top.
    private func row(_ tier: Int, _ earned: [Date], marked: Bool) -> some View {
        let held = tier <= earned.count
        let target = subject.thresholds[tier - 1]
        return HStack(alignment: .center, spacing: NoopSpace.s) {
            rowMedal(tier, held: held).frame(width: 44, height: 44)
                .padding(NoopSpace.xxs)
                .overlay { if marked { Circle().strokeBorder(NoopMedalMetal.of(subject.key(tier: tier)).gem, lineWidth: 1.5) } }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: NoopSpace.xxs) {
                    // A tier's name stays whole, never broken mid-word beside the date (Duo review, 18 Dec 2026).
                    Text(verbatim: subject.tierName(tier)).font(NoopHTMLFont.sans(NoopType.subhead, weight: .medium))
                        .foregroundStyle(NoopHTMLColor.ink).fixedSize()
                    if held {
                        Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)).foregroundStyle(NoopYouColor.good)
                            .accessibilityLabel("Earned")
                    }
                }
                Text(verbatim: subject.amount(target))
                    .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: NoopSpace.xs)
            VStack(alignment: .trailing, spacing: 2) {
                Text(verbatim: held ? Self.day(earned[tier - 1]) : subject.count(toward: tier))
                    .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.ink).monospacedDigit()
                // A sport's medal pays no chest at any tier, so nothing is said.
                if let trophy { pay(trophy, tier, held: held) }
            }
            .multilineTextAlignment(.trailing)
        }
        .multilineTextAlignment(.leading)
        .padding(.vertical, NoopSpace.s)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    /// What a tier pays, or paid. Tiers found in history when trophies began paid none, so a held one is looked up.
    @ViewBuilder private func pay(_ trophy: Trophy, _ tier: Int, held: Bool) -> some View {
        let chest = held ? NoopGoalsStore.shared.chests.first { $0.id == "tr-\(trophy.awardId(tier: tier))" }?.tier
            : ProgressRules.chest(forTier: tier, of: trophy)
        if let chest {
            HStack(spacing: NoopSpace.xxs) {
                Image(systemName: "shippingbox").font(.system(size: 11, weight: .semibold)).accessibilityHidden(true)
                Text("\(chest.label) chest").font(NoopHTMLFont.sans(NoopType.caption))
            }
            .foregroundStyle(chest.color)
        } else {
            Text("Medal only").font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
        }
    }

    /// A trophy with one tier: what earns it, the day it was earned and what it paid.
    private func single(_ earned: [Date]) -> some View {
        VStack(spacing: NoopSpace.s) {
            Text(verbatim: rule).font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                .fixedSize(horizontal: false, vertical: true)
            if let date = earned.first {
                Text("Earned \(Self.day(date))").font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
            }
            if let trophy { pay(trophy, 1, held: !earned.isEmpty) }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
    }

    private static func day(_ date: Date) -> String { date.formatted(.dateTime.day().month(.abbreviated).year()) }

    @ViewBuilder private func rowMedal(_ tier: Int, held: Bool) -> some View {
        if case let .trophy(p) = subject, p.trophy.isPrivate || p.trophy.family == .rare && !held {
            // A rare trophy stays "?" until it is earned; Clear Run shows its Sober chip.
            NoopTrophyLook.medal(p, size: .chip).saturation(held ? 1 : 0).opacity(held ? 1 : 0.45)
        } else if let key = subject.key(tier: tier) {
            NoopMedalPicture(key: key, held: held)
        }
    }

    /// What counts, and the cap where there is one.
    private var rule: String {
        guard let trophy else { return String(localized: "Counts each day you do this activity, for life.") }
        if SeasonMedal.parse(trophy.id) != nil {
            return String(localized: "8 balanced weeks in one season. A balanced week has 5 nights of 7 h, and 3 sessions or 2 rest days when recovery is low.")
        }
        if trophy.id == TrophyCatalog.backAtIt.id {
            return String(localized: "3 days in a row with your band on, when a streak starts again. Earned once.")
        }
        let what = String(localized: "Counts \(trophy.localizedUnit), for life.")
        switch trophy.cap {
        case let .perWeek(n): return what + " " + String(localized: "Up to \(Int(n)) a week count.")
        case let .perDay(n): return what + " " + String(localized: "Up to \(Int(n).formatted()) a day count.")
        case let .perGroup(n): return what + " " + String(localized: "Up to \(Int(n)) a session count.")
        case .none: return what
        }
    }

    private func chase(_ progress: TrophyProgress, tier: Int, _ tint: Color) -> some View {
        let pinned = store.pinned == progress.id
        return VStack(spacing: NoopSpace.xs) {
            NoopActionButton(title: pinned ? String(localized: "Stop chasing") : String(localized: "Chase \(subject.tierName(tier))"),
                             variant: pinned ? .secondary : .primary) {
                store.pin(pinned ? nil : progress.id)
                NoopHaptics.play(.settle)
            }
            .environment(\.noopAccent, NoopAccent(fill: tint, ink: NoopHTMLColor.canvas))
            Text(pinned ? "Next up on Today follows this trophy." : "Next up on Today follows the trophy you pick.")
                .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                .multilineTextAlignment(.center)
        }
    }
}

/// A medal's small picture, read off the main thread. Not earned yet it is grey.
struct NoopMedalPicture: View {
    let key: String
    var held = true
    @State private var image: UIImage?

    var body: some View {
        Color.clear.aspectRatio(1, contentMode: .fit).overlay {
            if let image { Image(uiImage: image).resizable().scaledToFit() }
            else { Image(systemName: "medal").foregroundStyle(NoopQuietInk()) }
        }
        .saturation(held ? 1 : 0).brightness(held ? 0 : -0.12).opacity(held ? 1 : 0.55)
        .task(id: key) {
            image = nil
            let key = self.key
            let decoded = await Task.detached(priority: .userInitiated) { AuraMedalArt.thumbnail(key) }.value
            if !Task.isCancelled { image = decoded }
        }
        .accessibilityHidden(true)
    }
}

/// A trophy on a card that is shared: the small picture until the large one is struck. The export finds the large one made.
struct NoopMedalPortrait: View {
    let key: String
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let picture = AuraMedalArt.portraitMade(key) ?? image ?? AuraMedalArt.thumbnailMade(key) {
                Image(uiImage: picture).resizable().scaledToFit()
            }
        }
        .task(id: key) {
            image = nil
            let key = self.key
            image = await NoopDrawing.done { AuraMedalArt.portrait(key) }
        }
    }
}
#endif
