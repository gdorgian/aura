#if os(iOS)
import SwiftUI
import WhoopStore

// MARK: - Fasting card
//
// Hours and the goal, never "zones": what happens hour by hour varies too much between people to name it. A fast
// read from the food log needs no button; a started one ends with End fast, or with the next food.

struct NoopIntakeFastingSlot: View {
    let navigation: NoopNavigation
    @Environment(\.noopVisits) private var visits
    @Environment(Repository.self) private var repo
    @State private var fast: FastLog.State?
    @State private var loaded = false
    @State private var busy = false
    @State private var showSafetyThenStart = false
    @State private var planning = false
    @State private var choosingStart = false
    @State private var history: [FastLog.Past] = []

    @State private var goals = NutritionGoals.load()
    private let tone = NoopIntakeTone.fasting

    var body: some View {
        NoopIntakeCard(tint: tone) {
            // The header opens the Fasting sheet; the Start and End buttons below stay buttons of their own.
            Button(action: open) {
                NoopIntakeHeader(symbol: "timer", tint: tone, title: "Fasting").contentShape(Rectangle())
            }
            .buttonStyle(NoopHTMLPressStyle())
            .accessibilityHint("Opens Fasting")
            if let fast {
                NoopSectionClock(.periodic(from: .now, by: 30)) { context in
                    running(fast, now: Int(context.date.timeIntervalSince1970))
                }
            } else if loaded {
                Text("Log food and Aura times it from your last bite. Or start one now.".noopLocalized)
                    .noopCardFont(.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                    .fixedSize(horizontal: false, vertical: true)
                actions {
                    NoopCapsuleAction(title: "Start fast", tint: tone) { start() }
                        .disabled(busy)
                }
            }
            if loaded, !history.isEmpty { week }
        }
        .task(id: visits) { await reload() }
        .onReceive(NotificationCenter.default.publisher(for: FoodLog.didChange)) { _ in Task { await reload() } }
        .onReceive(NotificationCenter.default.publisher(for: .noopFastChanged)) { _ in Task { await reload() } }
        .sheet(isPresented: $showSafetyThenStart) {
            NoopFastingSafetySheet { showSafetyThenStart = false; start() }
                .noopFloatingSheet(height: 520)
        }
        .sheet(isPresented: $choosingStart) {
            NoopFastStartSheet { at in
                choosingStart = false
                begin(at: at)
            }
            .noopFloatingSheet(height: 400)
        }
        .sheet(isPresented: $planning) {
            NoopFastingPlanSheet { planning = false }
                .noopFloatingSheet(height: 470)
        }
    }

    /// The card's foot: its main action, and the plan on the right.
    private func actions<Primary: View>(@ViewBuilder _ primary: () -> Primary) -> some View {
        HStack {
            primary()
            Spacer(minLength: 8)
            Button {
                NoopHaptics.play(.tick)
                planning = true
            } label: {
                HStack(spacing: 4) {
                    Text(goals.fastingStyle == .window16 ? goals.windowName : String(localized: "Plan"))
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold))
                }
                .noopCardFont(.sans(NoopType.caption, weight: .semibold))
                .foregroundStyle(NoopHTMLColor.copy)
                .noopHitTarget()
            }
            .buttonStyle(NoopHTMLPressStyle())
            .accessibilityLabel("Fasting plan")
        }
    }

    private func running(_ fast: FastLog.State, now: Int) -> some View {
        let goal = Double(goals.fastGoalHours)
        let hours = fast.hours(now: now)
        let progress = min(1, hours / goal)
        let done = fast.start + Int(goal * 3600)
        return VStack(alignment: .leading, spacing: NoopSpace.s) {
            HStack(spacing: NoopSpace.m) {
                ZStack {
                    Circle().stroke(tone.opacity(0.16), lineWidth: 9)
                    Circle().trim(from: 0, to: progress)
                        .stroke(tone, style: StrokeStyle(lineWidth: 9, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .shadow(color: tone.opacity(0.5), radius: 6)
                    Image(systemName: hours >= goal ? "checkmark" : "timer")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(tone)
                        .contentTransition(.symbolEffect(.replace))
                }
                .frame(width: 74, height: 74)
                .noopAnimation(NoopMotion.reveal, value: progress)
                VStack(alignment: .leading, spacing: 3) {
                    Text(NoopDurationText.short(minutes: (now - fast.start) / 60))
                        .noopCardFont(.outfit(NoopType.title1, weight: .medium))
                        .foregroundStyle(NoopOutlineInk(NoopHTMLColor.ink))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                    Text(hours >= goal
                         ? String(localized: "Past your \(Int(goal)) h goal at \(clock(done))")
                         : String(localized: "Of \(Int(goal)) h · done at \(clock(done))"))
                        .noopCardFont(.sans(NoopType.footnote))
                        .foregroundStyle(hours >= goal ? tone : NoopHTMLColor.copy)
                }
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            Text(fast.started ? String(localized: "Started \(clock(fast.start))")
                 : fast.app.map { String(localized: "Since your last food, \(clock(fast.start)) · from \($0)") }
                 ?? String(localized: "Since your last food, \(clock(fast.start))"))
                .noopCardFont(.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
            if hours >= Double(FastLog.checkHours) {
                Text(String(localized: "Over \(FastLog.checkHours) hours. If you feel dizzy, faint or unwell, eat. Ending early is fine."))
                    .noopCardFont(.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                    .fixedSize(horizontal: false, vertical: true)
            }
            actions {
                if let row = fast.row {
                    NoopCapsuleAction(title: "End fast", tint: tone) { end(row) }
                        .disabled(busy)
                }
            }
        }
    }

    /// The last seven days, a bar each: the longest fast that ended that day against the goal. A tap opens the sheet.
    private var week: some View {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let goal = Double(goals.fastGoalHours)
        let days: [(key: Date, hours: Double)] = (0..<7).reversed().map { back in
            let day = cal.date(byAdding: .day, value: -back, to: today) ?? today
            let next = cal.date(byAdding: .day, value: 1, to: day) ?? day
            let longest = history.filter { $0.end >= Int(day.timeIntervalSince1970) && $0.end < Int(next.timeIntervalSince1970) }
                .map(\.hours).max() ?? 0
            return (day, longest)
        }
        return Button(action: open) {
            HStack(alignment: .bottom, spacing: 6) {
                ForEach(days, id: \.key) { d in
                    VStack(spacing: 4) {
                        ZStack(alignment: .bottom) {
                            Capsule().fill(tone.opacity(0.1))
                            Capsule().fill(d.hours >= goal ? tone : tone.opacity(0.45))
                                .frame(height: max(d.hours > 0 ? 4 : 0, 34 * min(1, d.hours / max(goal, 1))))
                        }
                        .frame(width: 8, height: 34)
                        Text(NoopWeekdayText.initial(of: d.key))
                            .noopCardFont(.sans(NoopType.eyebrow)).foregroundStyle(.noopCardFaint)
                    }
                    .frame(maxWidth: .infinity)
                }
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.noopCardFaint).padding(.bottom, 20)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityLabel(String(localized: "Fasts this week. \(days.filter { $0.hours >= goal }.count) of 7 days at your goal."))
        .accessibilityHint("Opens Fasting")
    }

    private func open() {
        NoopHaptics.play(.tick)
        navigation.push(.fasting)
    }

    private func reload() async {
        goals = NutritionGoals.load()
        history = await repo.fastHistory(days: 7, rule: goals.fastRule)
        fast = await repo.currentFast(rule: goals.fastRule)
        loaded = true
        FastLiveActivityController.shared.update(fast: fast, goalHours: goals.fastGoalHours)
        // Food logged in other apps ends a fast too: a change posts `FoodLog.didChange`, which reads again. The Fasting
        // sheet and Nutrition ask for it; this card can sit on Today, where launch must not bring Apple's sheet up.
        await OtherAppFood.refresh(repo: repo)
    }

    private func start() {
        guard !busy else { return }
        if !UserDefaults.standard.bool(forKey: FastLog.safetySeenKey) { showSafetyThenStart = true; return }
        NoopHaptics.play(.tick)
        choosingStart = true
    }

    /// Start a fast from `at`: now, or when the last bite was.
    private func begin(at: Date) {
        guard !busy else { return }
        busy = true
        NoopHaptics.play(.save)
        Task {
            await repo.startFast(day: NoopCycleDay.day(for: at), start: at)
            await reload()
            busy = false
        }
    }

    private func end(_ row: LogEntryRow) {
        guard !busy else { return }
        busy = true
        NoopHaptics.play(.save)
        Task {
            await repo.endFast(row)
            await reload()
            busy = false
        }
    }

    private func clock(_ t: Int) -> String {
        Date(timeIntervalSince1970: TimeInterval(t)).formatted(date: .omitted, time: .shortened)
    }
}

/// Today's stack while a fast runs: how long, how far to the goal, and End fast for a started one. A fast read
/// from the food log shows once it is four hours old, so a meal just eaten does not put a card on Today.
struct NoopFastingStackCard: View {
    let fast: FastLog.State
    let goalHours: Int
    let onEnd: () -> Void
    let onOpen: () -> Void
    let onHide: () -> Void
    /// A tap on a started fast opens the End fast sheet (`NoopFastEndSheet`); a fast read from the log opens its page.
    let onAskEnd: () -> Void

    /// Hours a fast read from the food log runs before Today shows it.
    static let autoShowHours = 4.0
    static let hiddenKey = "noop.fasting.hiddenStart"

    /// Whether Today shows `fast`: a started one always, one from the log after four hours, never one put away.
    static func shows(_ fast: FastLog.State?, now: Date = Date()) -> Bool {
        guard let fast, UserDefaults.standard.integer(forKey: hiddenKey) != fast.start else { return false }
        return fast.started || fast.hours(now: Int(now.timeIntervalSince1970)) >= autoShowHours
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let now = Int(context.date.timeIntervalSince1970)
            let left = fast.start + goalHours * 3600 - now
            let fasted = NoopDurationText.short(minutes: (now - fast.start) / 60)
            NoopNoticeCard(tint: NoopIntakeTone.fasting, eyebrow: "Fasting",
                           title: left > 0 ? String(localized: "\(fasted) · \(NoopDurationText.short(minutes: left / 60)) to go")
                                           : String(localized: "\(fasted) · past your \(goalHours) h goal"),
                           message: fast.started ? String(localized: "Started at \(clock(fast.start)). Your goal is \(goalHours) hours.")
                                                 : String(localized: "Since your last food at \(clock(fast.start)). Your goal is \(goalHours) hours."),
                           decline: "Hide", accept: fast.started ? "End fast" : "Open",
                           onDecline: {
                               NoopHaptics.play(.cancel)
                               UserDefaults.standard.set(fast.start, forKey: Self.hiddenKey)
                               onHide()
                           },
                           onAccept: {
                               NoopHaptics.play(.save)
                               fast.started ? onEnd() : onOpen()
                           },
                           onOpen: fast.started ? onAskEnd : onOpen) {
                Image(systemName: "timer")
            }
        }
    }

    private func clock(_ t: Int) -> String {
        Date(timeIntervalSince1970: TimeInterval(t)).formatted(date: .omitted, time: .shortened)
    }
}

/// When the fast began: now, or the last bite an hour or more ago (people press Start late).
struct NoopFastStartSheet: View {
    let start: (Date) -> Void
    @State private var at = Date()
    @State private var picked = 0

    private static let presets = [0, 1, 2, 3]

    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.m) {
            Text("Start your fast".noopLocalized)
                .font(NoopHTMLFont.outfit(NoopType.title3, weight: .regular))
                .foregroundStyle(NoopHTMLColor.ink)
            NoopSectionLabel("Last bite")
            HStack(spacing: NoopSpace.xs) {
                ForEach(Self.presets, id: \.self) { h in
                    NoopChip(title: h == 0 ? String(localized: "Now") : String(localized: "\(h) h ago"), isOn: picked == h) {
                        picked = h
                        at = Date().addingTimeInterval(-Double(h) * 3600)
                    }
                }
            }
            DatePicker("At", selection: Binding(get: { at }, set: { at = $0; picked = -1 }),
                       in: Date().addingTimeInterval(-Double(FastLog.startBackHours) * 3600)...Date(),
                       displayedComponents: [.date, .hourAndMinute])
                .font(NoopHTMLFont.sans(NoopType.footnote))
                .foregroundStyle(NoopHTMLColor.copy)
                .tint(NoopIntakeTone.fasting)
            Spacer(minLength: 0)
            NoopActionButton(title: "Start") { start(min(at, Date())) }
        }
        .padding(NoopSpace.l)
        .sensoryFeedback(.selection, trigger: picked)
    }
}

/// Ending a started fast: how long it ran and whether it reached the goal, and when it ended (now, or a little
/// earlier for those who press End late). Ending early is said plainly, never as a fast "broken".
struct NoopFastEndSheet: View {
    let fast: FastLog.State
    let goalHours: Int
    let end: (Date) -> Void
    @State private var at = Date()
    @State private var picked = 0

    /// Minutes ago.
    private static let presets = [0, 30, 60]
    private let tone = NoopIntakeTone.fasting

    var body: some View {
        let start = Date(timeIntervalSince1970: TimeInterval(fast.start))
        let minutes = max(0, Int(at.timeIntervalSince(start)) / 60)
        let reached = minutes >= goalHours * 60
        return VStack(alignment: .leading, spacing: NoopSpace.m) {
            Text("End your fast".noopLocalized)
                .font(NoopHTMLFont.outfit(NoopType.title3, weight: .regular))
                .foregroundStyle(NoopHTMLColor.ink)
            HStack(alignment: .firstTextBaseline, spacing: NoopSpace.xs) {
                Text(NoopDurationText.short(minutes: minutes))
                    .font(NoopHTMLFont.outfit(NoopType.title1, weight: .medium)).monospacedDigit()
                    .foregroundStyle(NoopHTMLColor.ink)
                    .contentTransition(.numericText(value: Double(minutes)))
                Spacer(minLength: NoopSpace.xs)
                Label(reached ? String(localized: "Goal reached") : String(localized: "\(goalHours) h goal"),
                      systemImage: reached ? "checkmark.circle.fill" : "flag")
                    .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                    .foregroundStyle(reached ? tone : NoopHTMLColor.copy)
                    .contentTransition(.symbolEffect(.replace))
            }
            .accessibilityElement(children: .combine)
            Text(reached
                 ? String(localized: "Past your \(goalHours) h goal.")
                 : String(localized: "\(NoopDurationText.short(minutes: goalHours * 60 - minutes)) short of your goal. Ending early is fine."))
                .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                .fixedSize(horizontal: false, vertical: true)
            NoopSectionLabel("Ended")
            HStack(spacing: NoopSpace.xs) {
                ForEach(Self.presets.filter { Date().addingTimeInterval(-Double($0) * 60) > start }, id: \.self) { m in
                    NoopChip(title: m == 0 ? String(localized: "Now") : String(localized: "\(m) min ago"), isOn: picked == m) {
                        picked = m
                        at = Date().addingTimeInterval(-Double(m) * 60)
                    }
                }
            }
            DatePicker("At", selection: Binding(get: { at }, set: { at = $0; picked = -1 }),
                       in: start...Date(), displayedComponents: [.date, .hourAndMinute])
                .font(NoopHTMLFont.sans(NoopType.footnote))
                .foregroundStyle(NoopHTMLColor.copy)
                .tint(tone)
            Spacer(minLength: 0)
            NoopActionButton(title: "End fast") { end(min(max(at, start), Date())) }
        }
        .padding(NoopSpace.l)
        .noopAnimation(NoopMotion.reveal, value: reached)
        .sensoryFeedback(.selection, trigger: picked)
    }
}

/// Every fast of the last 60 days, by week, newest first: the archive behind the Fasting sheet's "Every fast" row.
/// The Fasting sheet answers how the fasts went; this lists them.
struct NoopFastHistorySheet: View {
    let summary: NoopFastSummary
    let done: () -> Void
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: NoopSpace.l) {
                ForEach(summary.weeks) { week in
                    VStack(alignment: .leading, spacing: NoopSpace.xs) {
                        NoopSectionLabel(week.title)
                        VStack(spacing: 0) {
                            ForEach(Array(week.fasts.enumerated()), id: \.element.id) { i, f in
                                if i > 0 { Divider().overlay(NoopHTMLColor.border) }
                                NoopFastRow(fast: f, goal: Double(summary.goalHours), scale: summary.rowScale).equatable()
                            }
                        }
                        .padding(.horizontal, NoopSpace.cardPadding)
                        .background(NoopHTMLColor.card(sky: !reduceTransparency),
                                    in: RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous))
                    }
                }
            }
            .padding(.horizontal, NoopSpace.l)
            .padding(.bottom, NoopSpace.xxl)
        }
        .scrollBounceBehavior(.basedOnSize)
        .noopSheetHeader {
            NoopSheetHeader(title: "Your fasts", subtitle: String(localized: "\(summary.history.count) in 60 days")) { done() }
        }
    }
}

/// One past fast: its day and hours, a bar of its length against the longest with the goal marked, and its length.
struct NoopFastRow: View, Equatable {
    let fast: FastLog.Past
    let goal: Double
    /// The hours the full bar stands for.
    let scale: Double

    var body: some View {
        let start = Date(timeIntervalSince1970: TimeInterval(fast.start))
        let end = NoopFastSummary.endDay(fast)
        let atGoal = fast.hours >= goal
        let tone = NoopIntakeTone.fasting
        HStack(spacing: NoopSpace.s) {
            VStack(alignment: .leading, spacing: 2) {
                Text(end.formatted(.dateTime.weekday(.wide)))
                    .font(NoopHTMLFont.sans(NoopType.footnote, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
                Text("\(start.formatted(date: .omitted, time: .shortened)) – \(end.formatted(date: .omitted, time: .shortened))")
                    .font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopHTMLColor.copy)
                    .lineLimit(1).minimumScaleFactor(0.85).monospacedDigit()
            }
            .frame(width: 118, alignment: .leading)
            // Drawn to its own width: no size held in state.
            Canvas { ctx, size in
                let h: CGFloat = 6, y = (size.height - h) / 2
                ctx.fill(Path(roundedRect: CGRect(x: 0, y: y, width: size.width, height: h), cornerRadius: h / 2),
                         with: .color(NoopWaterTone.tickIdle))
                let w = max(h, size.width * min(1, fast.hours / max(scale, 1)))
                ctx.fill(Path(roundedRect: CGRect(x: 0, y: y, width: w, height: h), cornerRadius: h / 2),
                         with: .color(atGoal ? tone : tone.opacity(0.4)))
                let gx = size.width * min(1, goal / max(scale, 1))
                ctx.fill(Path(CGRect(x: gx - 0.5, y: y - 2, width: 1, height: h + 4)), with: .color(NoopHTMLColor.copy))
            }
            .frame(height: 20)
            .accessibilityHidden(true)
            Text(NoopDurationText.short(minutes: Int(fast.hours * 60)))
                .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).monospacedDigit()
                .foregroundStyle(atGoal ? tone : NoopHTMLColor.copy)
                .frame(minWidth: 62, alignment: .trailing)
        }
        .frame(minHeight: 52)
        .accessibilityElement(children: .combine)
        .accessibilityValue(atGoal ? String(localized: "Reached your goal") : "")
    }
}

/// The fasting plan and what breaks a fast, from the Fasting card: no trip through Nutrition's goal sheet, for
/// those whose fourth tab is not Nutrition (4 Dec 2026).
struct NoopFastingPlanSheet: View {
    let done: () -> Void
    @State private var goals = NutritionGoals.load()
    @State private var safety = false

    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.m) {
            Text("Your fast".noopLocalized)
                .font(NoopHTMLFont.outfit(NoopType.title3, weight: .regular))
                .foregroundStyle(NoopHTMLColor.ink)
            NoopSectionLabel("Plan")
            NoopFlowLayout(spacing: NoopSpace.xs) {
                ForEach(NutritionGoals.fastingPlans, id: \.title) { plan in
                    NoopChip(title: plan.title,
                             isOn: goals.fastingStyle == plan.style && (plan.hours == nil || goals.fastGoalHours == plan.hours)) {
                        goals.fasting = plan.style
                        if let hours = plan.hours { goals.fastHours = hours }
                        if plan.style == .fiveTwo, Set(goals.lowDays ?? []).count != 2 { goals.lowDays = [2, 5] }
                        if plan.style != .none, NoopFastingDemo.state == nil,
                           !UserDefaults.standard.bool(forKey: FastLog.safetySeenKey) { safety = true }
                    }
                }
            }
            // The window and the low days live here too, so this is the one fasting sheet: the Fasting card and
            // the goal sheet both open it.
            switch goals.fastingStyle {
            case .window16: windowRow
            case .fiveTwo: lowDaysRow
            case .none: EmptyView()
            }
            NoopSectionLabel("What breaks it")
            HStack(spacing: NoopSpace.xs) {
                NoopChip(title: "Clean", isOn: goals.fastRule == .clean) { goals.fastBreak = .clean }
                NoopChip(title: "Strict", isOn: goals.fastRule == .strict) { goals.fastBreak = .strict }
            }
            Text(goals.fastRule == .clean
                 ? String(localized: "Water, black coffee, plain tea and supplements keep it. Food over \(Int(FastLog.cleanKcal)) kcal and alcohol end it.")
                 : String(localized: "Any calories end it."))
                .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            NoopActionButton(title: "Save") {
                // Under `--noop-fasting-demo` nothing is saved.
                guard NoopFastingDemo.state == nil else { done(); return }
                // Choosing a plan puts the Fasting card on Nutrition, under Food.
                if goals.fastingStyle != .none, NutritionGoals.load().fastingStyle == .none {
                    NoopPageLayout.place("intake-fasting", page: "nutrition", catalog: NoopNutritionScreen.sections, after: ["intake-food"])
                }
                goals.save()
                NoopHaptics.play(.save)
                FoodLog.changed()
                NotificationCenter.default.post(name: .noopFastChanged, object: nil)
                done()
            }
        }
        .padding(NoopSpace.l)
        .sensoryFeedback(.selection, trigger: goals.fasting)
        .sensoryFeedback(.selection, trigger: goals.fastHours)
        .sensoryFeedback(.selection, trigger: goals.fastBreak)
        .noopAnimation(NoopMotion.reveal, value: goals.fasting)
        .sheet(isPresented: $safety) {
            NoopFastingSafetySheet { safety = false }.noopFloatingSheet(height: 520)
        }
    }

    /// The eating window: when it ends, moved in half hours; by default when the kitchen closes.
    private var windowRow: some View {
        let end = goals.windowEndMinute
        return HStack(spacing: NoopSpace.s) {
            NoopIconButton(systemImage: "minus", size: .small, label: "Earlier") {
                goals.windowEndMinute = ((end ?? 20 * 60) - 30 + 1440) % 1440
            }
            Text(end.map { String(localized: "Eat \(Self.clock($0 - goals.windowMinutes)) to \(Self.clock($0))") }
                 ?? String(localized: "\(24 - goals.fastGoalHours) hours, ending when your kitchen closes"))
                .font(NoopHTMLFont.sans(NoopType.footnote, weight: .medium))
                .foregroundStyle(NoopHTMLColor.ink)
                .monospacedDigit()
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
            NoopIconButton(systemImage: "plus", size: .small, label: "Later") {
                goals.windowEndMinute = ((end ?? 20 * 60) + 30) % 1440
            }
        }
    }

    /// The 5:2 low days: two of the week, at 650 kcal.
    private var lowDaysRow: some View {
        let low = Set(goals.lowDays ?? [])
        let order = (0..<7).map { (Calendar.current.firstWeekday - 1 + $0) % 7 + 1 }
        return VStack(alignment: .leading, spacing: NoopSpace.xs) {
            HStack(spacing: 6) {
                ForEach(order, id: \.self) { weekday in
                    NoopChip(title: NoopWeekdayText.initial(weekday), isOn: low.contains(weekday)) {
                        var days = goals.lowDays ?? []
                        if let i = days.firstIndex(of: weekday) { days.remove(at: i) }
                        else { days.append(weekday); if days.count > 2 { days.removeFirst() } }
                        goals.lowDays = days
                    }
                }
            }
            Text(low.count == 2
                 ? String(localized: "Low days \(Int(NutritionGoals.lowDayKcal)) kcal; the other five make up the week.")
                 : String(localized: "Pick two low days."))
                .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
        }
    }

    private static func clock(_ minute: Int) -> String {
        let m = ((minute % 1440) + 1440) % 1440
        let date = Calendar.current.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: Date()) ?? Date()
        return date.formatted(date: .omitted, time: .shortened)
    }
}

/// Shown once, the first time fasting is turned on or started: who it is not for.
struct NoopFastingSafetySheet: View {
    let done: () -> Void

    private static let lines: [(symbol: String, text: String)] = [
        ("person.fill.questionmark", "Not for anyone under 18, pregnant or breastfeeding."),
        ("heart.text.square.fill", "Not with a past eating disorder."),
        ("cross.case.fill", "On insulin or diabetes pills that lower blood sugar? Talk to your doctor first."),
        ("fork.knife", "Feel dizzy, faint or unwell? Eat. Ending early is fine."),
        ("timer", "Aura times fasts up to 72 hours. It is not medical advice."),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.m) {
            Text("Before you fast".noopLocalized)
                .font(NoopHTMLFont.outfit(NoopType.title3, weight: .regular))
                .foregroundStyle(NoopHTMLColor.ink)
            ForEach(Self.lines, id: \.text) { line in
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: line.symbol)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(NoopIntakeTone.fasting)
                        .frame(width: 24)
                    Text(line.text.noopLocalized)
                        .font(NoopHTMLFont.sans(NoopType.footnote))
                        .foregroundStyle(NoopHTMLColor.copy)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            NoopActionButton(title: "I understand") {
                UserDefaults.standard.set(true, forKey: FastLog.safetySeenKey)
                done()
            }
        }
        .padding(NoopSpace.l)
    }
}
#endif
