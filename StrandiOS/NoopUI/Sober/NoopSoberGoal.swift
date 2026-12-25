#if os(iOS)
import SwiftUI
import StrandAnalytics
import WhoopStore

// MARK: - Sober: cutting down (23 Dec 2026)
//
// The wearer's question is "How is my week?" The dial has seven parts, one a day, and says "3 of 6". Under it: one more,
// what is planned for today, and the money kept. A week over its limit is said as it is, with no colour of alarm.

enum NoopSoberGoalText {
    static func amount(_ value: Double, _ setup: SoberGoal.Setup) -> String {
        switch setup.unit {
        case .money: NoopSoberText.money(value, currency: setup.currency)
        case .hours: NoopSoberText.time(minutes: Int((value * 60).rounded()))
        case .drinks, .cigarettes, .cups, .times: value.formatted(.number.precision(.fractionLength(0...1)))
        }
    }

    /// Where the week stands, in words.
    static func left(_ goal: SoberGoal.State) -> String {
        let left = goal.setup.limit - goal.usedThisWeek
        if left > 0 { return String(localized: "\(amount(left, goal.setup)) left this week") }
        if left == 0 { return String(localized: "That is the week's limit.") }
        return String(localized: "\(amount(-left, goal.setup)) over this week. A new week follows.")
    }

    static func free(_ goal: SoberGoal.State, today: String) -> String? {
        guard goal.setup.freeDays > 0 else { return nil }
        return String(localized: "Days with none: \(goal.freeDays(today: today)) of \(goal.setup.freeDays)")
    }

    static func add(_ setup: SoberGoal.Setup) -> String {
        setup.unit == .money || setup.unit == .hours ? String(localized: "Add \(amount(setup.unit.step, setup))") : String(localized: "Add one")
    }
}

/// The week's seven parts, first day at the top. A day with none is a clear outline, a day with some is filled, more the more
/// it held; days to come are dim.
struct NoopSoberWeekFace: View {
    let goal: SoberGoal.State
    let today: String
    let tint: Color
    let size: CGFloat

    var body: some View {
        Canvas { ctx, canvas in
            let c = CGPoint(x: canvas.width / 2, y: canvas.height / 2), radius = min(canvas.width, canvas.height) / 2
            let line = max(4, radius * 0.13), ring = radius * 0.86
            // A day's fair share: a day over it is as full as a day gets.
            let share = max(goal.setup.unit.step, goal.setup.limit / Double(max(1, 7 - goal.setup.freeDays)))
            for (i, day) in goal.week.enumerated() {
                let from = Double(i) * 360 / 7 - 90 + 4, to = from + 360 / 7 - 8
                let arc = Path { $0.addArc(center: c, radius: ring, startAngle: .degrees(from), endAngle: .degrees(to), clockwise: false) }
                let used = goal.used[day] ?? 0
                let style = StrokeStyle(lineWidth: line, lineCap: .round)
                if used > 0 {
                    ctx.stroke(arc, with: .color(tint.opacity(0.45 + 0.55 * min(1, used / share))), style: style)
                } else {
                    let shape = arc.strokedPath(style)
                    ctx.fill(shape, with: .color(day > today ? .white.opacity(0.08) : tint.opacity(0.14)))
                    if day <= today { ctx.stroke(shape, with: .color(tint.opacity(0.75)), lineWidth: max(1, radius * 0.012)) }
                }
                if day == today {
                    let a = (from + to) / 2 * .pi / 180, r = radius * 0.7, dot = max(3, radius * 0.045)
                    ctx.fill(Path(ellipseIn: CGRect(x: c.x + r * cos(a) - dot / 2, y: c.y + r * sin(a) - dot / 2, width: dot, height: dot)), with: .color(.white))
                }
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

struct NoopSoberWeekDial: View {
    let goal: SoberGoal.State
    let today: String
    let tint: Color
    @ScaledMetric(relativeTo: .largeTitle) private var figure: CGFloat = 52

    var body: some View {
        ZStack {
            NoopSoberWeekFace(goal: goal, today: today, tint: tint, size: NoopSoberDial.size)
            VStack(spacing: 0) {
                Text(verbatim: NoopSoberGoalText.amount(goal.usedThisWeek, goal.setup))
                    .font(NoopHTMLFont.outfit200(min(figure, 72))).tracking(-1.4).foregroundStyle(NoopHTMLColor.ink)
                    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.4)
                Text(String(localized: "of \(NoopSoberGoalText.amount(goal.setup.limit, goal.setup)) this week"))
                    .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(tint)
                    .lineLimit(2).multilineTextAlignment(.center).minimumScaleFactor(0.6)
            }
            // Inside the ring, clear of today's dot.
            .frame(width: 132, height: 110)
        }
        .frame(width: NoopSoberDial.size, height: NoopSoberDial.size)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: goal.target.title.noopLocalized))
        .accessibilityValue(Text(verbatim: [
            NoopSoberGoalText.amount(goal.usedThisWeek, goal.setup) + " " + String(localized: "of \(NoopSoberGoalText.amount(goal.setup.limit, goal.setup)) this week"),
            NoopSoberGoalText.free(goal, today: today),
        ].compactMap { $0 }.joined(separator: ". ")))
    }
}

/// Everything under the dial of a goal.
struct NoopSoberGoalCards: View {
    let goal: SoberGoal.State
    let today: String
    let tint: Color
    @Environment(Repository.self) private var repo

    var body: some View {
        VStack(spacing: NoopSpace.cardGap) {
            VStack(alignment: .leading, spacing: NoopSpace.s) {
                Text(verbatim: NoopSoberGoalText.left(goal))
                    .font(NoopHTMLFont.outfit(NoopType.title3, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
                    .fixedSize(horizontal: false, vertical: true)
                if let free = NoopSoberGoalText.free(goal, today: today) {
                    Text(verbatim: free).font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.inkSoft)
                }
                NoopActionButton(title: NoopSoberGoalText.add(goal.setup), systemImage: "plus", variant: .secondary) {
                    Task { await repo.addSoberUse(goal, amount: goal.setup.unit.step) }
                }
            }
            .noopSoberCard()
            plan
            if let kept = goal.kept {
                NoopDiscRow(symbol: "banknote.fill", tint: tint, title: String(localized: "\(NoopSoberText.money(kept, currency: goal.setup.currency)) kept"),
                            detail: "Over the whole weeks since you began.") { EmptyView() }
                    .padding(.horizontal, NoopSpace.cardPadding)
                    .modifier(NoopStackSurface())
            }
        }
    }

    /// Asked before the day is on its way: a number said early is easier to keep to.
    private var plan: some View {
        let planned = goal.planned[today], used = goal.used[today] ?? 0, hour = goal.plannedHour[today]
        return VStack(alignment: .leading, spacing: NoopSpace.s) {
            NoopSectionLabel("How much today?", color: NoopHTMLColor.copy)
            NoopFlowLayout(spacing: NoopSpace.xs) {
                ForEach(goal.setup.dayChoices, id: \.self) { amount in
                    NoopChip(title: NoopSoberGoalText.amount(amount, goal.setup), isOn: planned == amount, size: .medium) {
                        NoopHaptics.play(.tick)
                        save(amount, hour: amount > 0 ? hour : nil)
                    }
                }
            }
            Text(verbatim: planned.map { String(localized: "Planned \(NoopSoberGoalText.amount($0, goal.setup)), so far \(NoopSoberGoalText.amount(used, goal.setup)).") }
                 ?? String(localized: "Decide now, before the day does."))
                .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.inkSoft)
                .fixedSize(horizontal: false, vertical: true)
            if let planned, planned > 0 { time(planned, hour) }
        }
        .environment(\.noopAccent, NoopAccent(fill: tint, ink: NoopHTMLColor.canvas))
        .noopSoberCard()
    }

    /// The hour it is planned for, if the wearer gives one: Aura then brings the plan back an hour before.
    @ViewBuilder private func time(_ planned: Double, _ hour: Int?) -> some View {
        if let hour {
            NoopFitnessStepper(label: "Planned for", value: NoopSoberText.hour(hour),
                               decrement: { save(planned, hour: (hour + 23) % 24) }, increment: { save(planned, hour: (hour + 1) % 24) })
                .sensoryFeedback(.selection, trigger: hour)
            NoopChip(title: "No time", isOn: false, size: .medium) {
                NoopHaptics.play(.tick)
                save(planned, hour: nil)
            }
        } else {
            NoopChip(title: "Set a time", systemImage: "clock", isOn: false, size: .medium) {
                NoopHaptics.play(.tick)
                save(planned, hour: max(19, min(23, Calendar.current.component(.hour, from: Date()) + 2)))
                // A time asks for a notice before it.
                guard SoberStore.shared.sample == nil, AuraNotices.isOn(.soberPlanned) else { return }
                Task {
                    _ = await AuraNotices.askPermission()
                    await SoberReminders.plan(repo: repo)
                }
            }
        }
    }

    private func save(_ amount: Double, hour: Int?) {
        let row = SoberGoal.planRow(goal.target, amount: amount, hour: hour, at: Date(), day: today)
        Task { await repo.saveSoberRow(row) }
    }
}

extension Repository {
    /// One more, with Undo in reach.
    func addSoberUse(_ goal: SoberGoal.State, amount: Double) async {
        let rows = await logSoberUse(goal, amount: amount, day: NoopCycleDay.day())
        guard !rows.isEmpty else { return }
        NoopToastCenter.shared.show(String(localized: "Added to this week."), symbol: "plus", tint: goal.target.tint,
                                    actions: [.init(title: String(localized: "Undo")) {
            NoopHaptics.play(.cancel)
            Task {
                for row in rows { _ = await self.deleteLogEntry(row) }
                NotificationCenter.default.post(name: .noopDetoxChanged, object: nil)
            }
        }])
    }
}

// MARK: - Setting it

/// The limit a week, what it is counted in, and days with none.
struct NoopSoberGoalFields: View {
    @Binding var setup: SoberGoal.Setup
    let pack: SoberPack

    var body: some View {
        let choices = SoberGoal.Unit.choices(for: pack), step = setup.unit.step
        VStack(spacing: NoopSpace.m) {
            if choices.count > 1 {
                NoopFlowLayout(spacing: NoopSpace.s) {
                    ForEach(choices) { unit in NoopChip(title: unit.title, isOn: setup.unit == unit, size: .medium) { setup.unit = unit } }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            NoopFitnessStepper(label: "At most a week", value: NoopSoberGoalText.amount(setup.limit, setup),
                               decrement: { setup.limit = max(step, setup.limit - step) }, increment: { setup.limit += step },
                               canDecrement: setup.limit > step)
            NoopFitnessStepper(label: "Days with none", value: String(setup.freeDays),
                               decrement: { setup.freeDays -= 1 }, increment: { setup.freeDays += 1 },
                               canDecrement: setup.freeDays > 0, canIncrement: setup.freeDays < 6)
        }
        .sensoryFeedback(.selection, trigger: setup)
    }
}

/// Change a running goal, and say what a week was before: that is all the money kept needs.
struct NoopSoberGoalSheet: View {
    let goal: SoberGoal.State
    let pack: SoberPack
    let end: () -> Void
    let save: (SoberGoal.Setup) -> Void
    @State private var setup: SoberGoal.Setup
    @State private var usual: String
    @State private var price: String

    init(goal: SoberGoal.State, pack: SoberPack, end: @escaping () -> Void, save: @escaping (SoberGoal.Setup) -> Void) {
        self.goal = goal
        self.end = end
        self.pack = pack
        self.save = save
        _setup = State(initialValue: goal.setup)
        _usual = State(initialValue: NoopSoberCostFields.text(goal.setup.usual))
        _price = State(initialValue: NoopSoberCostFields.text(goal.setup.price))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NoopSpace.l) {
                NoopSoberGoalFields(setup: $setup, pack: pack)
                VStack(alignment: .leading, spacing: NoopSpace.xs) {
                    NoopSectionLabel("Money kept")
                    if setup.unit == .money {
                        field($usual, "What a week was before", unit: NoopSoberText.symbol(setup.currency))
                    } else {
                        field($usual, "How many a week before", unit: setup.unit.title.noopLocalized)
                        field($price, "What one costs", unit: NoopSoberText.symbol(setup.currency))
                    }
                    Text("Optional. Aura counts what you did not spend, week by week.")
                        .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                        .fixedSize(horizontal: false, vertical: true)
                }
                NoopActionButton(title: "Save") {
                    NoopHaptics.play(.save)
                    // Counted in money, one is worth itself.
                    let price = setup.unit == .money ? 1 : NoopSoberCostFields.number(price)
                    save(.init(limit: setup.limit, unit: setup.unit, freeDays: setup.freeDays, usual: NoopSoberCostFields.number(usual), price: price,
                               currency: setup.currency ?? Locale.current.currency?.identifier))
                }
                NoopActionButton(title: "Delete this goal", variant: .plain, action: end)
                    .environment(\.noopAccent, NoopAccent(fill: NoopHTMLColor.copy, ink: NoopHTMLColor.canvas))
            }
            .padding(.horizontal, NoopSpace.l).padding(.bottom, NoopSpace.xl)
        }
        .environment(\.noopAccent, NoopAccent(fill: goal.target.tint, ink: NoopHTMLColor.canvas))
        .noopPageSheetHeader("Change the goal")
        .noopSheet()
    }

    private func field(_ text: Binding<String>, _ title: String, unit: String) -> some View {
        VStack(alignment: .leading, spacing: NoopSpace.xxs) {
            Text(title.noopLocalized)
                .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityHidden(true)
            NoopSoberAmountField(text: text, title: title, unit: unit)
                .modifier(NoopSoberField())
        }
    }
}

/// "Quit fully instead" with an ended counter for the same habit: the same offer as on the start page.
struct NoopSoberQuitSheet: View {
    let tint: Color
    let bringBack: () -> Void
    let fresh: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.m) {
            Text("You have counted this before. Its days and chips are kept.")
                .font(NoopHTMLFont.outfit(NoopType.title3, weight: .regular)).foregroundStyle(NoopHTMLColor.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            NoopActionButton(title: "Bring it back") {
                NoopHaptics.play(.tick)
                bringBack()
            }
            NoopActionButton(title: "Start a new count", variant: .secondary, action: fresh)
        }
        .environment(\.noopAccent, NoopAccent(fill: tint, ink: NoopHTMLColor.canvas))
        .padding(NoopSpace.l)
    }
}
#endif
