#if os(iOS)
import SwiftUI
import StrandAnalytics

// MARK: - Sober: what now (23 Dec 2026)
//
// One card that follows the clock (`SoberNow`): the morning's promise, the plan before and during the hard hours, the
// evening's question. At any other time the page shows the next chip there. Under it, in the first days, one note a day.
// "Not today" closes the morning with no comment, and no promise is ever counted as a run.

extension NoopSoberText {
    /// "18:00", in the phone's own way of writing time.
    static func hour(_ h: Int) -> String {
        (Calendar.current.date(bySettingHour: h, minute: 0, second: 0, of: Date()) ?? Date()).formatted(.dateTime.hour().minute())
    }

    /// Where the hard hours come from, in words.
    static func hours(_ hard: SoberHard) -> String {
        let from = hour(hard.start), to = hour(hard.end)
        switch hard.source {
        case .learned(let w): return String(localized: "\(w.inside) of your last \(w.of) urges came between \(from) and \(to).")
        case .chosen: return String(localized: "The hours you set: \(from) to \(to).")
        case .guess: return String(localized: "A guess: \(from) to \(to). Set your own, or let Aura learn them.")
        }
    }

    /// The treat and how far the money kept goes; nil until there is a treat and a cost.
    static func treat(_ counter: DetoxLog.State, _ plan: SoberPlan?, now: Int) -> String? {
        guard let treat = plan?.treat, let perDay = counter.setup.moneyPerDay else { return nil }
        let saved = SoberMath.saved(perDay: perDay, seconds: counter.seconds(now: now))
        let price = money(treat.price, currency: treat.currency)
        return saved >= treat.price ? String(localized: "\(treat.name): you have the \(price) for it.")
            : String(localized: "\(treat.name): \(money(saved, currency: treat.currency)) of \(price)")
    }
}

/// What the clock card needs to know about this minute.
struct NoopSoberMinute: Equatable {
    var card: SoberNow
    var hard: SoberHard?
    var today: SoberDay?
    var slippedToday = false
    var slippedYesterday = false
    /// Minutes slept last night, if a night was measured.
    var asleep: Int?
}

struct NoopSoberNowCard: View {
    let moment: NoopSoberMinute
    let pack: SoberPack
    let plan: SoberPlan
    let tint: Color
    let setHours: () -> Void
    let promise: (Bool) -> Void
    let evening: (SoberDay.Felt, String?) -> Void
    @State private var felt: SoberDay.Felt?
    @State private var line = ""

    var body: some View {
        Group {
            switch moment.card {
            case .morning: morning
            case .hard: hard
            case .evening: night
            case .next: EmptyView()
            }
        }
        .environment(\.noopAccent, NoopAccent(fill: tint, ink: NoopHTMLColor.canvas))
    }

    private var morning: some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            NoopSectionLabel("This morning", color: NoopHTMLColor.copy)
            if moment.slippedYesterday { detail(pack.dayAfter) }
            title(pack.promise)
            if let hard = moment.hard {
                fact(String(localized: "Today's hard hours: \(NoopSoberText.hour(hard.start)) to \(NoopSoberText.hour(hard.end))"), symbol: "clock.fill")
            }
            if let asleep = moment.asleep {
                fact(String(localized: "Last night: \(NoopSoberText.time(minutes: asleep)) of sleep"), symbol: "moon.stars.fill")
            }
            NoopActionButton(title: "I'm in for today") {
                NoopHaptics.play(.save)
                promise(true)
            }
            NoopActionButton(title: "Not today", variant: .plain) {
                NoopHaptics.play(.tick)
                promise(false)
            }
            .environment(\.noopAccent, NoopAccent(fill: NoopHTMLColor.copy, ink: NoopHTMLColor.canvas))
        }
        .noopSoberCard()
    }

    private var hard: some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            NoopSectionLabel("Your hard hours", color: NoopHTMLColor.copy)
            // The general line speaks of a plan, so it needs one.
            title(pack == .general && plan.plan == nil ? String(localized: "Your usual hour is close. What will you do instead?") : pack.beforeHardHour)
            if let own = plan.plan { fact(own, symbol: "star.fill") }
            if let hard = moment.hard {
                Button(action: setHours) {
                    HStack(alignment: .firstTextBaseline, spacing: NoopSpace.xs) {
                        detail(NoopSoberText.hours(hard))
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .bold)).foregroundStyle(NoopHTMLColor.copy)
                    }
                    .noopHitTarget()
                }
                .buttonStyle(NoopHTMLPressStyle())
                .accessibilityHint("Changes your hard hours")
            }
        }
        .noopSoberCard()
    }

    private var night: some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            NoopSectionLabel("This evening", color: NoopHTMLColor.copy)
            // A pack's question speaks of an evening without; after a slip it only asks.
            title(moment.slippedToday ? String(localized: "How was today?") : pack.eveningQuestion)
            NoopFlowLayout(spacing: NoopSpace.s) {
                ForEach(SoberDay.Felt.allCases) { f in
                    NoopChip(title: f.title, isOn: felt == f, size: .medium) { felt = f }
                }
            }
            .sensoryFeedback(.selection, trigger: felt)
            if let felt {
                TextField("", text: $line, prompt: Text("One line, if you like").foregroundStyle(NoopHTMLColor.copy), axis: .vertical)
                    .lineLimit(1...4)
                    .modifier(NoopSoberField())
                    .accessibilityLabel("One line, if you like")
                NoopActionButton(title: "Save") {
                    NoopHaptics.play(.save)
                    let written = line.trimmingCharacters(in: .whitespacesAndNewlines)
                    evening(felt, written.isEmpty ? nil : written)
                }
            }
        }
        .noopAnimation(NoopMotion.reveal, value: felt == nil)
        .noopSoberCard()
    }

    private func title(_ text: String) -> some View {
        Text(verbatim: text)
            .font(NoopHTMLFont.outfit(NoopType.title3, weight: .light)).tracking(-0.3).foregroundStyle(NoopHTMLColor.ink)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func detail(_ text: String) -> some View {
        Text(verbatim: text)
            .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.inkSoft)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func fact(_ text: String, symbol: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: NoopSpace.s) {
            Image(systemName: symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(tint).frame(width: 22).accessibilityHidden(true)
            Text(verbatim: text).font(NoopHTMLFont.sans(NoopType.footnote, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// One line on its own card: the note of a first day, and what the evening says back.
struct NoopSoberLineCard: View {
    let label: String
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.xs) {
            NoopSectionLabel(label, color: NoopHTMLColor.copy)
            Text(verbatim: text)
                .font(NoopHTMLFont.sans(NoopType.subhead)).foregroundStyle(NoopHTMLColor.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
        .noopSoberCard()
        .accessibilityElement(children: .combine)
    }
}

/// A question an older counter gets once: which drug it is about, or whether vaping wants its own count.
struct NoopSoberAskCard<Answers: View>: View {
    let text: String
    @ViewBuilder let answers: () -> Answers

    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            NoopSectionLabel("One question", color: NoopHTMLColor.copy)
            Text(text.noopLocalized)
                .font(NoopHTMLFont.sans(NoopType.subhead, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
                .fixedSize(horizontal: false, vertical: true)
            answers()
        }
        .noopSoberCard()
    }
}

// MARK: - Sheets

/// When it is hardest. Learned hours are shown with what they rest on; until there are some, the wearer sets them.
struct NoopSoberHoursSheet: View {
    let hard: SoberHard?
    let urges: Int
    let tint: Color
    @State private var plan: SoberPlan
    @State private var hour: Int
    let save: (SoberPlan) -> Void

    init(hard: SoberHard?, urges: Int, plan: SoberPlan, tint: Color, save: @escaping (SoberPlan) -> Void) {
        self.hard = hard
        self.urges = urges
        self.tint = tint
        self.save = save
        _plan = State(initialValue: plan)
        _hour = State(initialValue: plan.hour ?? hard?.start ?? 20)
    }

    private var learned: Bool { if case .learned? = hard?.source { true } else { false } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NoopSpace.m) {
                if learned, let hard {
                    text(NoopSoberText.hours(hard))
                    text(String(localized: "Aura learned these from your own urges, and looks again once a week."))
                } else {
                    text(String(localized: "Aura shows your plan an hour before, and for three hours."))
                    NoopFitnessStepper(label: "Starts at", value: NoopSoberText.hour(hour),
                                       decrement: { hour = (hour + 23) % 24 }, increment: { hour = (hour + 1) % 24 })
                        .sensoryFeedback(.selection, trigger: hour)
                    text(String(localized: "After \(SoberHours.needed) urges Aura can learn the hours itself. So far: \(urges)."))
                    NoopActionButton(title: "Save") { finish(hour) }
                    if plan.hour != nil {
                        NoopActionButton(title: "No hard hour", variant: .plain) { finish(nil) }
                    }
                }
            }
            .padding(.horizontal, NoopSpace.l).padding(.bottom, NoopSpace.l)
        }
        .scrollBounceBehavior(.basedOnSize)
        .environment(\.noopAccent, NoopAccent(fill: tint, ink: NoopHTMLColor.canvas))
        .noopPageSheetHeader("When is it hardest?")
    }

    private func finish(_ hour: Int?) {
        NoopHaptics.play(.save)
        plan.hour = hour
        save(plan)
    }

    private func text(_ s: String) -> some View {
        Text(verbatim: s).font(NoopHTMLFont.sans(NoopType.subhead)).foregroundStyle(NoopHTMLColor.inkSoft)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Something to buy with the money kept.
struct NoopSoberTreatSheet: View {
    let tint: Color
    let save: (SoberPlan) -> Void
    @State private var plan: SoberPlan
    @State private var name: String
    @State private var price: String

    init(plan: SoberPlan, tint: Color, save: @escaping (SoberPlan) -> Void) {
        self.tint = tint
        self.save = save
        _plan = State(initialValue: plan)
        _name = State(initialValue: plan.treat?.name ?? "")
        _price = State(initialValue: NoopSoberCostFields.text(plan.treat?.price))
    }

    private var written: SoberPlan.Treat? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let price = NoopSoberCostFields.number(price), price > 0 else { return nil }
        return .init(name: name, price: price, currency: plan.treat?.currency ?? Locale.current.currency?.identifier)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.m) {
            VStack(alignment: .leading, spacing: NoopSpace.xxs) {
                Text("Your treat")
                    .font(NoopHTMLFont.outfit(NoopType.title3, weight: .regular)).foregroundStyle(NoopHTMLColor.ink)
                    .accessibilityAddTraits(.isHeader)
                Text("What the money you keep is for. Aura shows how far it goes.")
                    .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                    .fixedSize(horizontal: false, vertical: true)
            }
            TextField("", text: $name, prompt: Text("New running shoes").foregroundStyle(NoopHTMLColor.copy))
                .modifier(NoopSoberField())
                .accessibilityLabel("Your treat")
            VStack(alignment: .leading, spacing: NoopSpace.xxs) {
                Text("What it costs")
                    .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                    .accessibilityHidden(true)
                NoopSoberAmountField(text: $price, title: "What it costs", unit: NoopSoberText.symbol(plan.treat?.currency))
                    .modifier(NoopSoberField())
            }
            // Both filled saves it; both empty takes it away.
            NoopActionButton(title: "Save", enabled: written != nil || (name.isEmpty && price.isEmpty)) {
                NoopHaptics.play(.save)
                plan.treat = written
                save(plan)
            }
            .environment(\.noopAccent, NoopAccent(fill: tint, ink: NoopHTMLColor.canvas))
        }
        .padding(NoopSpace.l)
    }
}

/// The pack for a counter named in the wearer's own words. Its name and count stay as they are.
struct NoopSoberPackSheet: View {
    let picked: SoberPack
    let tint: Color
    let save: (SoberPack) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NoopSpace.s) {
                Text("Aura then uses its words and help. The name and the count stay as they are.")
                    .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                    .fixedSize(horizontal: false, vertical: true)
                VStack(spacing: 0) {
                    ForEach(SoberPack.allCases) { pack in
                        Button {
                            NoopHaptics.play(.save)
                            save(pack)
                        } label: {
                            NoopDiscRow(symbol: pack.symbol, tint: pack.tint, title: pack.title) {
                                if pack == picked { Image(systemName: "checkmark").font(.system(size: 15, weight: .semibold)).foregroundStyle(tint) }
                            }
                        }
                        .buttonStyle(NoopHTMLPressStyle())
                        .accessibilityAddTraits(pack == picked ? .isSelected : [])
                        if pack != SoberPack.allCases.last { Divider().overlay(NoopHTMLColor.border) }
                    }
                }
                .padding(.horizontal, NoopSpace.cardPadding)
                .modifier(NoopStackSurface())
            }
            .padding(.horizontal, NoopSpace.l).padding(.bottom, NoopSpace.xl)
        }
        .noopPageSheetHeader("Which habit is it?")
        .noopSheet()
    }
}
#endif
