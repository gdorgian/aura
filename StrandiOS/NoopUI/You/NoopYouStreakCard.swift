#if os(iOS)
import StrandFitness
import SwiftUI

/// The streak and this week's challenge in one card. With the wear streak off only the challenge is left.
struct NoopYouStreakCard: View {
    let openMenu: () -> Void
    let openChallenge: () -> Void
    let openReward: (AuraRewards.Waiting) -> Void
    private let goals = NoopGoalsStore.shared
    private let days = WearDays.shared

    var body: some View {
        let streak = NoopStrapDemo.current != nil || goals.wearStreakOn && days.shown != nil
        let challenge = NoopYouChallengeLine.shows
        if streak || challenge {
            VStack(alignment: .leading, spacing: NoopSpace.m) {
                if streak {
                    // The at-risk state steps on the hour, so this redraws once an hour at most, not on a running clock.
                    TimelineView(.periodic(from: Calendar.current.dateInterval(of: .hour, for: .now)?.start ?? .now, by: 3_600)) { context in
                        if let streak = NoopYouStreak.now(context.date) { NoopYouStreakView(streak: streak, openMenu: openMenu) }
                    }
                }
                if streak, challenge { Rectangle().fill(NoopHTMLColor.borderStrong).frame(height: 0.5) }
                if challenge { NoopYouChallengeLine(open: openChallenge, openReward: openReward) }
            }
            .padding(NoopSpace.cardPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .modifier(NoopYouGoldLight())
            .modifier(NoopStackSurface(radius: NoopRadius.panel))
        }
    }
}

/// The streak card's warm corner. A theme with cards of its own draws them, without it.
private struct NoopYouGoldLight: ViewModifier {
    @Environment(\.noopGlow) private var glow
    @Environment(\.noopRecipe) private var recipe

    func body(content: Content) -> some View {
        content.background {
            if glow == nil, recipe == nil {
                LinearGradient(colors: [NoopYouGold.ink.opacity(0.10), .clear], startPoint: .topLeading, endPoint: .center)
                    .clipShape(RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous))
            }
        }
    }
}

/// The honey of streaks, stamps and chests.
enum NoopYouGold {
    static let ink = Color(hex: 0xFFCF87)
    static let deep = Color(hex: 0xF9AE56)
    static let light = Color(hex: 0xFFE2AC)
    static let end = Color(hex: 0xF9C378)
    static let onGold = Color(hex: 0x322412)
}

private struct NoopYouStreakView: View {
    let streak: NoopYouStreak
    let openMenu: () -> Void
    @AppStorage(NoopFlameSkin.storageKey) private var skin = NoopFlameSkin.ember.id
    /// The day whose hours are shown.
    @State private var picked: Date?

    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.m) {
            HStack(alignment: .center, spacing: NoopSpace.s) {
                NoopFlameFire(skin: NoopFlameSkin.named(skin), lit: streak.lit, w: 34, h: 43)
                    .frame(width: 40).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: streak.title)
                        .font(NoopHTMLFont.outfit(NoopType.body, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                    if let line = streak.line {
                        Text(verbatim: line).font(NoopHTMLFont.sans(NoopType.caption))
                            .foregroundStyle(streak.tone == .amber ? NoopYouColor.warm : streak.tone == .good ? NoopYouColor.good : NoopHTMLColor.copy)
                    }
                }
                .monospacedDigit().fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
                if streak.paused {
                    NoopActionButton(title: "Resume", variant: .secondary, size: .small, fullWidth: false) {
                        NoopHaptics.play(.resume)
                        noopWithAnimation(NoopMotion.swap) { NoopGoalsStore.shared.resume() }
                    }
                } else {
                    NoopIconButton(systemImage: "ellipsis", size: .small, label: "Wear streak", action: openMenu)
                }
            }
            HStack(alignment: .top, spacing: 0) {
                ForEach(streak.week) { day in
                    Button {
                        guard day.hours != nil else { return }
                        NoopHaptics.play(.tick)
                        noopWithAnimation(NoopMotion.swap) { picked = picked == day.date ? nil : day.date }
                    } label: {
                        VStack(spacing: 6) {
                            Text(verbatim: day.letter).font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .medium))
                                .foregroundStyle(day.isToday ? NoopYouGold.ink : NoopHTMLColor.copy)
                                .lineLimit(1).minimumScaleFactor(0.7)
                            NoopYouDayMark(day: day)
                                .overlay { if picked == day.date { Circle().strokeBorder(Color.white.opacity(0.7), lineWidth: 1).padding(-3) } }
                        }
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(NoopHTMLPressStyle())
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(day.spoken)
                    .accessibilityValue(day.hours ?? "")
                }
            }
            if let hours = streak.week.first(where: { $0.date == picked })?.hours {
                Text(verbatim: hours).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.ink).monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
                    .contentTransition(.opacity).transition(.opacity)
                    .accessibilityHidden(true)
            }
            if let repair = streak.repair { repairBar(repair) }
        }
        .noopAnimation(NoopMotion.swap, value: streak)
    }

    private func repairBar(_ repair: NoopYouStreak.Repair) -> some View {
        VStack(alignment: .leading, spacing: NoopSpace.xs) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(repair.worn) of \(repair.need) days worn").font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold)).foregroundStyle(NoopYouGold.ink)
                Spacer(minLength: NoopSpace.xs)
                Text(repair.daysLeft == 1 ? String(localized: "Last day") : String(localized: "\(repair.daysLeft) days left"))
                    .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
            }
            HStack(spacing: 4) {
                ForEach(0..<repair.need, id: \.self) { i in
                    Capsule().fill(i < repair.worn ? AnyShapeStyle(LinearGradient(colors: [NoopYouGold.deep, Color(hex: 0xFFD28D)], startPoint: .leading, endPoint: .trailing))
                                   : AnyShapeStyle(Color.white.opacity(0.14))).frame(height: 5)
                }
            }
            .accessibilityHidden(true)
            Text(verbatim: repair.note).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                .fixedSize(horizontal: false, vertical: true)
        }
        .monospacedDigit()
        .accessibilityElement(children: .combine)
    }
}

/// One day's round mark.
private struct NoopYouDayMark: View {
    let day: NoopYouStreak.Day
    private static let side: CGFloat = 32
    private static let ice = Color(hex: 0x9BDBFF)

    var body: some View {
        ZStack {
            switch day.mark {
            case .worn:
                Circle().fill(day.isToday ? AnyShapeStyle(LinearGradient(colors: [NoopYouGold.light, NoopYouGold.ink], startPoint: .top, endPoint: .bottom))
                              : AnyShapeStyle(NoopYouGold.ink.opacity(0.16)))
                if !day.isToday { Circle().strokeBorder(NoopYouGold.ink.opacity(0.35), lineWidth: 1) }
                symbol("checkmark", day.isToday ? NoopYouGold.onGold : NoopYouGold.ink)
            case .freeze:
                Circle().fill(Self.ice.opacity(0.16))
                Circle().strokeBorder(Self.ice.opacity(0.4), lineWidth: 1)
                symbol("snowflake", Self.ice)
            case .paused:
                Circle().fill(Self.ice.opacity(0.10))
                symbol("pause.fill", Self.ice)
            case .missed:
                Circle().fill(Color.white.opacity(0.05))
                NoopYouCrackedFlame().frame(width: 14, height: 17)
            case .notSynced:
                Circle().strokeBorder(Color.white.opacity(0.4), style: StrokeStyle(lineWidth: 1.2, dash: [3, 3]))
                Circle().fill(Color.white.opacity(0.5)).frame(width: 7, height: 7)
            case .atRisk(let share):
                Circle().stroke(NoopYouGold.ink.opacity(0.2), lineWidth: 2).padding(1)
                Circle().trim(from: 0, to: max(0.04, share)).stroke(NoopYouColor.warm, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .rotationEffect(.degrees(-90)).padding(1)
                number(NoopHTMLColor.ink)
            case .today:
                Circle().strokeBorder(NoopYouGold.ink, lineWidth: 1.5)
                number(NoopHTMLColor.ink)
            case .upcoming, .before:
                Circle().fill(Color.white.opacity(0.05))
                number(NoopHTMLColor.copy)
            }
        }
        .frame(width: Self.side, height: Self.side)
    }

    private func symbol(_ name: String, _ color: Color) -> some View {
        Image(systemName: name).font(.system(size: 13, weight: .bold)).foregroundStyle(color)
    }

    private func number(_ color: Color) -> some View {
        Text(verbatim: day.number).font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .medium)).foregroundStyle(color).monospacedDigit()
    }
}

/// A missed day: a grey flame with a crack down it.
private struct NoopYouCrackedFlame: View {
    var body: some View {
        NoopFlameShape().stroke(Color.white.opacity(0.55), lineWidth: 1.2)
            .overlay {
                Path { p in
                    p.move(to: CGPoint(x: 8, y: 5)); p.addLine(to: CGPoint(x: 6, y: 9)); p.addLine(to: CGPoint(x: 8.5, y: 11.5)); p.addLine(to: CGPoint(x: 6.5, y: 16))
                }
                .stroke(Color.white.opacity(0.55), lineWidth: 1.2)
            }
    }
}

// MARK: - Menu

/// The streak's own sheet: what holds it, its next chest, a pause and how it works.
struct NoopYouStreakMenu: View {
    let close: () -> Void
    private let progress = NoopProgressStore.shared
    private let goals = NoopGoalsStore.shared
    @State private var open: Page?

    private enum Page: String, Identifiable {
        case pause, how
        var id: String { rawValue }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            NoopSheetHeader(title: "Wear streak", close: close)
                .padding(.top, NoopSpace.l).padding(.bottom, NoopSpace.xxs)
            group {
                fact("snowflake", Color(hex: 0x9BDBFF), "Freezes held", String(localized: "\(goals.freezesHeld) of \(ChestRoll.freezeCap)"))
                if let next = progress.nextChest {
                    line
                    fact("shippingbox", NoopYouGold.ink, "Next streak chest",
                         next.days == 1 ? String(localized: "Tomorrow") : String(localized: "In \(next.days) days"))
                }
            }
            group {
                action("pause.fill", "Pause streak") { open = .pause }
                line
                action("info.circle", "How streaks work") { open = .how }
            }
            Text("Paused days hold your streak.")
                .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, NoopSpace.xxs)
        }
        .padding(.horizontal, NoopSpace.l)
        .padding(.bottom, NoopSpace.xl)
        .sheet(item: $open) { page in
            switch page {
            case .pause: NoopStreakPauseSheet().noopFloatingSheet(height: 580)
            case .how: NoopWearStreakSheet { open = nil }.noopFloatingSheet(height: NoopWearStreakSheet.height)
            }
        }
        // Paused: the card behind says so and has the way back, so this has nothing more to do.
        .onChange(of: goals.activePause) { _, pause in if pause != nil { NoopSheetExit.then(close) } }
    }

    private var line: some View { Rectangle().fill(NoopHTMLColor.border).frame(height: 0.5).padding(.leading, 34) }

    private func group(@ViewBuilder _ rows: () -> some View) -> some View {
        VStack(spacing: 0, content: rows)
            .padding(.horizontal, NoopSpace.m)
            .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
    }

    private func row(_ symbol: String, _ tint: Color, _ title: String, @ViewBuilder trailing: () -> some View) -> some View {
        HStack(spacing: NoopSpace.s) {
            Image(systemName: symbol).font(.system(size: 15, weight: .semibold)).foregroundStyle(tint).frame(width: 22).accessibilityHidden(true)
            Text(title.noopLocalized).font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.ink)
                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: NoopSpace.xs)
            trailing()
        }
        .frame(minHeight: 52)
        .contentShape(Rectangle())
    }

    private func fact(_ symbol: String, _ tint: Color, _ title: String, _ value: String) -> some View {
        row(symbol, tint, title) {
            Text(verbatim: value).font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.ink).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }

    private func action(_ symbol: String, _ title: String, _ perform: @escaping () -> Void) -> some View {
        Button(action: perform) { row(symbol, NoopYouGold.ink, title) { NoopChevron() } }.buttonStyle(NoopHTMLPressStyle())
    }
}

/// What a worn day is, what breaks a streak, and where gifts come from, in a few plain sentences.
struct NoopWearStreakSheet: View {
    let close: () -> Void

    /// The first guess at the sheet's height; `noopFloatingSheet` keeps the measured one after the first open.
    static let height: CGFloat = 400
    /// The worn-day rule's hours, from the count itself (`WearDayStreak.wornSeconds`), so the words follow it.
    private static let wornHours = Int(WearDayStreak.wornSeconds / 3_600)

    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.m) {
            NoopSheetHeader(title: "How streaks work", close: close)
                .padding(.top, NoopSpace.l).padding(.bottom, NoopSpace.xs)
            paragraph("A day counts when your band was on you for \(Self.wornHours) hours or more. A charge, a shower or a night-only day still counts.")
            paragraph("Today never breaks a streak, and neither does a day your band has not synced yet.")
            paragraph("A day your band was off uses a freeze, if you hold one. With none, wear it 3 of the next 5 days and the streak goes on as if nothing happened.")
            paragraph("Chests come at 7, 30 and 100 days, then every year. Each holds a freeze or a new look.")
            paragraph("Ill, injured or away? Pause it from the streak menu: paused days hold your streak without adding to it.")
        }
        .padding(.horizontal, NoopSpace.l)
        .padding(.bottom, NoopSpace.xl)
    }

    private func paragraph(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
            .lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
    }
}
#endif
