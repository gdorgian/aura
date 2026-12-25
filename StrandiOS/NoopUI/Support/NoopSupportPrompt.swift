#if os(iOS)
import SwiftUI
import StrandDesign

/// Aura asks for a coffee three times in its life: on the 50th, 250th and 500th open (the
/// first moved from the 100th the same night).
/// Each ask is a sale, not a plea: what the wearer kept by not paying for a WHOOP membership, and a drink worth
/// a tenth of it. An open is Aura coming to the front after 30 minutes away, so quick app switches do not count.
@MainActor
@Observable
final class NoopSupportPrompt {
    static let shared = NoopSupportPrompt()

    static let milestones = [50, 250, 500]
    /// WHOOP One, the cheapest US plan, in dollars a year (checked 30 Nov 2026).
    static let whoopYearly = 199.0
    private static let opensKey = "noop.support.opens"
    private static let awayKey = "noop.support.awayAt"
    private static let shownKey = "noop.support.shown"
    private static let pendingKey = "noop.support.pendingThanks"
    /// The day Aura first counted an open, for a wearer with no night of Aura's own yet.
    static let sinceKey = "noop.support.since"
    static let supporterKey = "noop.support.supporter"
    private static let awayGap: TimeInterval = 30 * 60

    /// Its own store for the open count and the time Aura left the screen: they are written on every open and
    /// every trip to the background, and a write to `UserDefaults.standard` redraws every view holding
    /// `@AppStorage` (8 Dec 2026).
    nonisolated static let store = UserDefaults.bookkeeping(moving: storeKeys)
    nonisolated static let storeKeys = [opensKey, awayKey]

    /// The ask to show now, or the thank-you after a purchase.
    var showing: Ask?

    enum Ask: Identifiable, Equatable {
        case milestone(Int)
        case thanks
        var id: String {
            switch self {
            case .milestone(let m): "m\(m)"
            case .thanks: "thanks"
            }
        }
    }

    static var isSupporter: Bool { UserDefaults.standard.bool(forKey: supporterKey) }

    /// Aura came to the front. Counts an open after 30 minutes away, and brings up an ask or a thank-you.
    func noteActive(now: Date = Date()) {
        let d = UserDefaults.standard
        if d.bool(forKey: Self.pendingKey) {
            d.setIfChanged(false, forKey: Self.pendingKey)
            grantSupporter()
            showing = .thanks
            return
        }
        if d.string(forKey: Self.sinceKey) == nil { d.set(Repository.localDayKey(now), forKey: Self.sinceKey) }
        let away = Self.store.object(forKey: Self.awayKey) as? Date
        guard Self.counts(away: away, now: now) else { return }
        let opens = Self.store.integer(forKey: Self.opensKey) + 1
        Self.store.set(opens, forKey: Self.opensKey)
        if let due = Self.due(opens: opens, shown: Set(d.array(forKey: Self.shownKey) as? [Int] ?? [])) {
            showing = .milestone(due)
        }
    }

    /// Aura left the screen.
    func noteBackground(now: Date = Date()) {
        Self.store.set(now, forKey: Self.awayKey)
    }

    /// The first launch counts; after that only a return after 30 minutes away.
    nonisolated static func counts(away: Date?, now: Date) -> Bool {
        guard let away else { return true }
        return now.timeIntervalSince(away) >= awayGap
    }

    /// The milestone reached and not yet shown, if any.
    nonisolated static func due(opens: Int, shown: Set<Int>) -> Int? {
        milestones.last { opens >= $0 && !shown.contains($0) }
    }

    /// Days with Aura (time, as a membership is billed): from the first night Aura recorded
    /// itself to today, both counted. Days a WHOOP export brought in are left out: they were already paid for.
    /// With no night of its own, the day Aura first counted an open (`since`) starts it.
    nonisolated static func days(wakeDays: [String], importedDays: Set<String>, since: String? = nil, today: String) -> Int {
        guard let first = Set(wakeDays).subtracting(importedDays).min() ?? since,
              let start = NoopCycleDay.date(first), let end = NoopCycleDay.date(today), end >= start else { return 0 }
        return (Calendar.current.dateComponents([.day], from: start, to: end).day ?? 0) + 1
    }

    func markShown(_ milestone: Int) {
        let d = UserDefaults.standard
        let shown = Set(d.array(forKey: Self.shownKey) as? [Int] ?? []).union([milestone])
        d.setIfChanged(shown.sorted(), forKey: Self.shownKey)
    }

    /// The buy button: the thank-you comes when Aura is back in front.
    func willBuy() { UserDefaults.standard.set(true, forKey: Self.pendingKey) }

    /// Aura has no server to confirm the payment, so the reward is given on trust.
    func grantSupporter() {
        UserDefaults.standard.set(true, forKey: Self.supporterKey)
        NoopGoalsStore.shared.grant(NoopSupportReward.ids)
    }
}

/// The two things only a supporter has: the Crema orb and the Crema app icon.
enum NoopSupportReward {
    static let orb = "orb-crema"
    static let icon = "icon-crema"
    static let ids = [orb, icon]
}

/// What one ask says, worked out from the wearer's own days with Aura.
struct NoopSupportCopy: Equatable {
    let drink: NoopAuraLinks.Drink
    /// The whole ask in one line, for VoiceOver and the few-days ask.
    let title: String
    /// One sentence under the hero number.
    let story: String
    let button: String
    /// A smaller second offer (the 500th ask), and the footnote with the price the savings use.
    let small: NoopAuraLinks.Drink?
    let footnote: String?
    /// The personal number on top: days with Aura, nil when there is none yet (opens show instead).
    let days: Int?
    let saved: Double
    let tenth: Double

    /// The drink whose price is nearest a tenth of what was kept, never under the cheapest.
    static func drink(tenth: Double) -> NoopAuraLinks.Drink {
        let menu = NoopAuraLinks.drinks.filter { $0.url != nil && price($0) != nil }
        return menu.min { abs(price($0)! - tenth) < abs(price($1)! - tenth) } ?? NoopAuraLinks.drinks[0]
    }

    static func price(_ d: NoopAuraLinks.Drink) -> Double? { Double(d.price.replacingOccurrences(of: "$", with: "")) }

    static func phrase(_ d: NoopAuraLinks.Drink) -> String {
        switch d.id {
        case "black": String(localized: "a black coffee")
        case "cappuccino": String(localized: "a cappuccino")
        case "double": String(localized: "a double cappuccino")
        case "matcha": String(localized: "a large matcha")
        case "cafe": String(localized: "coffee for the whole café")
        default: String(localized: "a coffee")
        }
    }

    static func dollars(_ v: Double) -> String {
        v.formatted(.currency(code: "USD").precision(.fractionLength(v < 10 && v != v.rounded() ? 2 : 0))
            .locale(AppLanguage.activeLocale))
    }

    /// The ask for `milestone`. The saving is a year of WHOOP's cheapest plan and the ask is a tenth of it; `days` is
    /// only the personal number on top, opens when there is no day yet.
    static func make(milestone: Int, days: Int, opens: Int) -> NoopSupportCopy {
        let saved = NoopSupportPrompt.whoopYearly
        let tenth = saved / 10
        let note = String(localized: "Based on WHOOP One at $199 a year (US).")
        let black = NoopAuraLinks.drinks.first { $0.id == "black" } ?? NoopAuraLinks.drinks[0]
        let drink = drink(tenth: tenth)
        let small = drink.id == black.id ? nil : black
        let lead = days == 1 ? String(localized: "1 day with Aura.") : days > 1 ? String(localized: "\(days) days with Aura.") : String(localized: "You've opened Aura \(opens) times.")
        let title = lead + " " + String(localized: "\(dollars(saved)) a year you don't pay.")
        let list = AppChangelog.latestHighlights.map(\.noopLocalized).formatted(.list(type: .and))
        let latest = list.noopCapitalizedFirst
        let shown = days >= 1 ? days : nil
        switch milestone {
        case 250:
            return .init(drink: drink, title: title,
                         story: String(localized: "\(latest). Built by one person, free."),
                         button: String(localized: "Support the next update · \(drink.shownPrice)"), small: small, footnote: note,
                         days: shown, saved: saved, tenth: tenth)
        case 500:
            return .init(drink: drink, title: title,
                         story: String(localized: "Your nights are stored on your phone, and Aura never asked for a monthly fee."),
                         button: String(localized: "Buy \(phrase(drink)) · \(drink.shownPrice)"), small: small, footnote: note,
                         days: shown, saved: saved, tenth: tenth)
        default:
            return .init(drink: drink, title: title,
                         story: String(localized: "Every night is stored on your phone. One person keeps Aura updated, free."),
                         button: String(localized: "Keep Aura alive · \(drink.shownPrice)"), small: small, footnote: note,
                         days: shown, saved: saved, tenth: tenth)
        }
    }
}

/// The ask's motion, in one place (`ios-polish`: tokens, never values in views).
private enum SupportMotion {
    /// The drink and the room arrive.
    static let arrive = NoopMotion.grow
    /// Each step of the count-up and the lines that follow it.
    static let reveal = NoopMotion.settle
    /// The thank-you icon lifting into place: a rare moment, so it may carry a little spring.
    static let lift = Animation.spring(duration: 0.6, bounce: 0.2)
    /// The one slow light that crosses the buy button.
    static let sweep = Animation.easeInOut(duration: 1.4)
    /// How long the hero number takes to count up.
    static let countUp: Double = 0.9
}

/// The ask and the thank-you, as one sheet: a warm room, the wearer's own numbers, one button.
/// A rare moment counted up into place, the conclusion as a receipt, and a reward that lifts into your hand.
struct NoopSupportSheet: View {
    let ask: NoopSupportPrompt.Ask
    /// The wearer's days with Aura, read from the whole record before the ask draws.
    let loadDays: () async -> Int
    let close: () -> Void
    @State private var days: Int?
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The glow's breath rests with the app's motion gate (heat, Low Power, Reduce Motion).
    @ObservedObject private var motion = NoopMotionState.shared
    @AppStorage(NoopOrbSkin.storageKey) private var orbSkin = ""
    @State private var arrived = false
    @State private var counted = 0
    @State private var landed = false
    @State private var sweepAt: CGFloat = -1
    @State private var iconSet = false

    private static let crema = Color(hex: 0xE3A867)
    private static let espresso = Color(hex: 0x2B1A0F)

    var body: some View {
        ZStack {
            room
            ScrollView {
                VStack(spacing: NoopSpace.l) {
                    switch ask {
                    case .milestone(let m): if let days { askView(m, days: days) }
                    case .thanks: thanksView
                    }
                }
                .padding(.horizontal, NoopSpace.l)
                .padding(.top, NoopSpace.xl)
                .padding(.bottom, NoopSpace.l)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .task {
            if case .milestone = ask { days = await loadDays() }
            withAnimation(reduceMotion ? NoopMotion.swap : SupportMotion.arrive) { arrived = true }
        }
    }

    // MARK: The room

    /// One warm room from edge to edge: espresso at the top, the app's canvas below, a crema light above.
    private var room: some View {
        ZStack {
            LinearGradient(colors: [Self.espresso, Color(hex: 0x140D08), NoopHTMLColor.canvas],
                           startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [Self.crema.opacity(0.32), .clear], center: UnitPoint(x: 0.5, y: 0.08),
                           startRadius: 0, endRadius: 360)
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    // MARK: The ask

    private func askView(_ milestone: Int, days: Int) -> some View {
        let opens = NoopSupportPrompt.store.integer(forKey: "noop.support.opens")
        let copy = NoopSupportCopy.make(milestone: milestone, days: days, opens: max(opens, milestone))
        let target = copy.days ?? max(opens, milestone)
        return VStack(spacing: NoopSpace.l) {
            drinkArt(copy.drink)
            hero(target: target, label: copy.days == nil ? String(localized: "times you opened Aura")
                                                         : copy.days == 1 ? String(localized: "day with Aura") : String(localized: "days with Aura"),
                 kept: copy.saved)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(copy.title)
            Text(copy.story)
                .font(NoopHTMLFont.sans(NoopType.subhead))
                .foregroundStyle(NoopHTMLColor.inkSoft)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .opacity(landed ? 1 : 0)
            Group {
                receipt(saved: copy.saved, tenth: copy.tenth, drink: copy.drink)
                    .opacity(landed ? 1 : 0)
                    .offset(y: landed || reduceMotion ? 0 : 12)
            }
            rewardRow
                .opacity(landed ? 1 : 0)
            VStack(spacing: NoopSpace.s) {
                buyButton(copy.button) { buy(copy.drink) }
                if let small = copy.small {
                    Button(String(localized: "or \(NoopSupportCopy.phrase(small)), \(small.shownPrice)")) { buy(small) }
                        .font(NoopHTMLFont.sans(NoopType.footnote, weight: .medium))
                        .foregroundStyle(Self.crema)
                        .frame(minHeight: NoopControlSize.small.height)
                }
                Button("Not now") {
                    NoopHaptics.play(.tick)
                    close()
                }
                .font(NoopHTMLFont.sans(NoopType.footnote))
                .foregroundStyle(NoopHTMLColor.copy)
                .frame(minHeight: NoopControlSize.small.height)
            }
            .opacity(landed ? 1 : 0)
            if let note = copy.footnote {
                Text(note)
                    .font(NoopHTMLFont.sans(NoopType.eyebrow))
                    .foregroundStyle(NoopQuietInk())
                    .multilineTextAlignment(.center)
                    .opacity(landed ? 1 : 0)
            }
        }
        .onAppear { NoopSupportPrompt.shared.markShown(milestone) }
        .task { await countUp(to: target) }
        .sensoryFeedback(.impact(weight: .light), trigger: landed)
    }

    /// The drink floats in from a little small and soft, its steam rising.
    private func drinkArt(_ drink: NoopAuraLinks.Drink) -> some View {
        ZStack(alignment: .top) {
            Image(drink.art)
                .resizable()
                .scaledToFit()
                .frame(height: 150)
                .clipShape(RoundedRectangle(cornerRadius: NoopRadius.card + 8, style: .continuous))
                .shadow(color: Self.crema.opacity(0.4), radius: 30, y: 12)
            if !reduceMotion { NoopSupportSteam().frame(width: 90, height: 70).offset(y: -44) }
        }
        .scaleEffect(arrived || reduceMotion ? 1 : 0.94)
        .blur(radius: arrived || reduceMotion ? 0 : 6)
        .opacity(arrived ? 1 : 0)
        .accessibilityHidden(true)
    }

    /// The number, counted up into place; then what it saved, under it.
    private func hero(target: Int, label: String, kept: Double?) -> some View {
        VStack(spacing: NoopSpace.xxs) {
            Text("\(counted)")
                .font(NoopHTMLFont.outfit(64, weight: .medium))
                .tracking(-1.5)
                .monospacedDigit()
                .contentTransition(.numericText(value: Double(counted)))
                .foregroundStyle(LinearGradient(colors: [Color(hex: 0xFBEBD3), Self.crema], startPoint: .top, endPoint: .bottom))
            Text(label)
                .font(NoopHTMLFont.sans(NoopType.footnote, weight: .medium))
                .foregroundStyle(NoopHTMLColor.copy)
            if let kept {
                Text("\(NoopSupportCopy.dollars(kept)) a year you don't pay")
                    .font(NoopHTMLFont.outfit(NoopType.title3, weight: .medium))
                    .foregroundStyle(NoopHTMLColor.ink)
                    .padding(.top, NoopSpace.xs)
                    .opacity(landed ? 1 : 0)
                    .scaleEffect(landed || reduceMotion ? 1 : 0.96)
            }
        }
    }

    /// The saving as a receipt: what WHOOP's cheapest plan would have cost, what Aura cost, and a tenth of it.
    private func receipt(saved: Double, tenth: Double, drink: NoopAuraLinks.Drink) -> some View {
        VStack(spacing: NoopSpace.s) {
            receiptRow(String(localized: "WHOOP One · a year"), saved.formatted(.currency(code: "USD").locale(AppLanguage.activeLocale)), struck: true)
            receiptRow(String(localized: "Aura · a year"), 0.0.formatted(.currency(code: "USD").locale(AppLanguage.activeLocale)), strong: true)
            Rectangle().fill(NoopHTMLColor.border).frame(height: 0.5)
            HStack(alignment: .firstTextBaseline) {
                Text("10% of a year")
                    .font(NoopHTMLFont.sans(NoopType.caption))
                    .foregroundStyle(NoopHTMLColor.copy)
                Spacer(minLength: NoopSpace.s)
                Text("\(drinkName(drink)) · \(drink.shownPrice)")
                    .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                    .foregroundStyle(Self.crema)
                    .multilineTextAlignment(.trailing)
            }
        }
        .padding(NoopSpace.cardPadding)
        .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous).strokeBorder(Color.white.opacity(0.08), lineWidth: 0.5))
        .accessibilityElement(children: .combine)
    }

    private func receiptRow(_ label: String, _ value: String, struck: Bool = false, strong: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
                .font(NoopHTMLFont.sans(NoopType.caption))
                .foregroundStyle(NoopHTMLColor.copy)
            Spacer(minLength: NoopSpace.s)
            Text(value)
                .font(NoopHTMLFont.sans(NoopType.footnote, weight: strong ? .semibold : .regular))
                .monospacedDigit()
                .strikethrough(struck, color: NoopHTMLColor.faint)
                .foregroundStyle(strong ? NoopHTMLColor.ink : NoopHTMLColor.faint)
        }
    }

    /// The drink's short name for the receipt (the menu's names are jokes that wrap: "Matcha, Extra Large, …").
    private func drinkName(_ d: NoopAuraLinks.Drink) -> String {
        switch d.id {
        case "black": String(localized: "Black coffee")
        case "cappuccino": String(localized: "Cappuccino")
        case "double": String(localized: "Double cappuccino")
        case "matcha": String(localized: "Large matcha")
        case "cafe": String(localized: "The whole café")
        default: d.name
        }
    }

    /// What buying brings: the real Crema icon and a swatch of the Crema orb.
    private var rewardRow: some View {
        HStack(spacing: NoopSpace.s) {
            NoopAppIconArtwork(choice: .crema)
                .frame(width: 34, height: 34)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            Circle()
                .fill(LinearGradient(colors: [Color(hex: 0xF7E4C8), Color(hex: 0xB97A45)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: 26, height: 26)
                .shadow(color: Self.crema.opacity(0.5), radius: 8)
            Text("Comes with the Crema icon and orb. Supporters only.")
                .font(NoopHTMLFont.sans(NoopType.caption, weight: .medium))
                .foregroundStyle(Self.crema)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    /// The warm button: pressed on touch-down, crossed once by a slow light when the ask opens.
    private func buyButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                .foregroundStyle(NoopHTMLColor.warmInk)
                .frame(maxWidth: .infinity)
                .frame(minHeight: NoopControlSize.large.height)
                .background(LinearGradient(colors: [Color(hex: 0xF6C887), Self.crema], startPoint: .top, endPoint: .bottom), in: Capsule())
                .overlay {
                    GeometryReader { geo in
                        LinearGradient(colors: [.clear, .white.opacity(0.45), .clear], startPoint: .leading, endPoint: .trailing)
                            .frame(width: geo.size.width * 0.35)
                            .offset(x: geo.size.width * sweepAt)
                    }
                    .clipShape(Capsule())
                    .allowsHitTesting(false)
                }
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.25), lineWidth: 0.5))
                .shadow(color: Self.crema.opacity(0.35), radius: 18, y: 8)
        }
        .buttonStyle(NoopHTMLPressStyle())
    }

    private func countUp(to target: Int) async {
        if reduceMotion {
            counted = target
            withAnimation(NoopMotion.swap) { landed = true }
            sweepAt = -1
            return
        }
        try? await Task.sleep(for: .milliseconds(350))
        let steps = 18
        for i in 1...steps {
            let t = Double(i) / Double(steps)
            let eased = 1 - pow(1 - t, 3)
            withAnimation(SupportMotion.reveal) { counted = Int((Double(target) * eased).rounded()) }
            try? await Task.sleep(for: .seconds(SupportMotion.countUp / Double(steps)))
        }
        withAnimation(SupportMotion.reveal) { counted = target; landed = true }
        try? await Task.sleep(for: .milliseconds(450))
        withAnimation(SupportMotion.sweep) { sweepAt = 1.1 }
    }

    private func buy(_ drink: NoopAuraLinks.Drink) {
        guard let url = drink.url else { return }
        NoopHaptics.play(.tick)
        NoopSupportPrompt.shared.willBuy()
        openURL(url)
        close()
    }

    // MARK: The thank-you

    /// The Crema icon lifts into place like a card in Wallet, its glow breathing behind it.
    private var thanksView: some View {
        VStack(spacing: NoopSpace.l) {
            ZStack {
                Circle()
                    .fill(RadialGradient(colors: [Self.crema.opacity(0.45), .clear], center: .center, startRadius: 0, endRadius: 120))
                    .frame(width: 240, height: 240)
                    .noopEndless(landed && !motion.poseStill(reduceMotion)) { t in
                        let size = 0.94 + 0.12 * NoopSwing.at(t, up: 2.4)
                        return NoopPose(scale: CGSize(width: size, height: size))
                    }
                NoopAppIconArtwork(choice: .crema)
                    .frame(width: 132, height: 132)
                    .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 30, style: .continuous).strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5))
                    .shadow(color: .black.opacity(0.45), radius: 24, y: 14)
                    .rotation3DEffect(.degrees(arrived || reduceMotion ? 0 : 18), axis: (x: 1, y: 0, z: 0))
                    .offset(y: arrived || reduceMotion ? 0 : 60)
                    .scaleEffect(arrived || reduceMotion ? 1 : 0.9)
                    .opacity(arrived ? 1 : 0)
                    .animation(reduceMotion ? NoopMotion.swap : SupportMotion.lift, value: arrived)
            }
            .accessibilityHidden(true)
            VStack(spacing: NoopSpace.s) {
                Text("Thank you.")
                    .font(NoopHTMLFont.outfit(NoopType.title2, weight: .medium))
                    .foregroundStyle(NoopHTMLColor.ink)
                Text("You keep Aura alive. The Crema icon and orb are yours, and nobody gets them any other way.")
                    .font(NoopHTMLFont.sans(NoopType.subhead))
                    .foregroundStyle(NoopHTMLColor.inkSoft)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(spacing: NoopSpace.s) {
                buyButton(iconSet ? String(localized: "Crema icon is on") : String(localized: "Use the Crema icon")) {
                    guard !iconSet else { return }
                    NoopHaptics.play(.tick)
                    UIApplication.shared.setAlternateIconName(NoopAppIconChoice.crema.alternateIconName) { error in
                        if error == nil {
                            AppIconRecord.chose(NoopAppIconChoice.crema.alternateIconName)
                            withAnimation(NoopMotion.swap) { iconSet = true }
                        }
                    }
                }
                NoopActionButton(title: orbSkin == NoopSupportReward.orb ? "Crema orb is on" : "Use the Crema orb",
                                 variant: .secondary) {
                    NoopHaptics.play(.tick)
                    withAnimation(NoopMotion.swap) { orbSkin = NoopSupportReward.orb }
                }
                Button("Done") { close() }
                    .font(NoopHTMLFont.sans(NoopType.footnote))
                    .foregroundStyle(NoopHTMLColor.copy)
                    .frame(minHeight: NoopControlSize.small.height)
            }
        }
        .onAppear { landed = true }
        .sensoryFeedback(.success, trigger: arrived)
    }
}

/// Three soft wisps rising off the cup, on a loop that stops with Reduce Motion (the caller leaves it out).
private struct NoopSupportSteam: View {
    var body: some View {
        NoopAnimatedTimeline(minimumInterval: 1 / 30) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            Canvas { gc, size in
                for i in 0..<3 {
                    let phase = (t / 3.2 + Double(i) / 3).truncatingRemainder(dividingBy: 1)
                    let x = size.width * (0.3 + 0.2 * Double(i)) + sin(t * 1.3 + Double(i)) * 6
                    let y = size.height * (1 - phase)
                    let rect = CGRect(x: x - 5, y: y - 14, width: 10, height: 28)
                    gc.opacity = (1 - phase) * phase * 1.6 * 0.5
                    gc.fill(Path(roundedRect: rect, cornerRadius: 5), with: .color(.white))
                }
            }
            .blur(radius: 6)
        }
        .allowsHitTesting(false)
    }
}
#endif
