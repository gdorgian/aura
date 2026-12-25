#if os(iOS)
import SwiftUI
import Charts
import WhoopStore

// MARK: - Fasting sheet (11 Dec 2026)
//
// The answer first: am I fasting, how long so far, how long to go. Then how the fasts went and what Aura measured
// in the nights inside them. Hours and the goal only, never "zones": what the body does hour by
// hour varies too much between people to name it. A sheet over the page it opens from; the
// shell presents it (`NoopNavigation.fastingSheetPresented`) with its header and close disc.

struct NoopFastingSheet: View {
    @Environment(Repository.self) private var repo
    @AppStorage(NoopTheme.key) private var theme = NoopHeroFamily.noop

    @State private var fast: FastLog.State?
    @State private var summary: NoopFastSummary
    @State private var nights: DetoxLog.Comparison?
    @State private var goals: NutritionGoals
    @State private var loaded: Bool
    /// Moves on every change to food or fasts, to load the sheet again.
    @State private var seq = 0
    @State private var busy = false
    @State private var safety = false
    @State private var starting = false
    @State private var ending = false
    @State private var planning = false
    @State private var listing = false
    @State private var byCalendar = false
    /// The calendar row's line (`NoopFastCalendarText.line`), made on load.
    @State private var calendarLine: String
    /// The medallion closes once, on a perfect week or a new best.
    @State private var celebrated = false
    /// Confetti with it, on the week's first open only (`confettiDue`).
    @State private var confetti = false

    /// Neon's food pages are green, Glow's a warm orange.
    private var tone: Color { theme == .neon ? Color(hex: 0xB5E88A) : theme == .glow ? NoopGlowTopic.move.bright : NoopIntakeTone.fasting }
    private static let ring: CGFloat = 300
    private var goal: Double { Double(goals.fastGoalHours) }

    /// What the last load showed. An open starts from it, so its first frame already holds the ring and the cards,
    /// and the load that follows changes only what moved (the Stress sheet's pattern, 11 Dec 2026). Nil until the
    /// first load of a launch, which draws as the page did: the ring's room, then everything.
    private struct Kept {
        var fast: FastLog.State?
        var summary: NoopFastSummary
        var nights: DetoxLog.Comparison?
        var goals: NutritionGoals
        var calendarLine = NoopFastCalendarText.line(NutritionGoals(), now: Date())
    }
    @MainActor private static var kept: Kept?
    /// A fast started or ended, food logged or a plan saved while the sheet is closed (Today's stack card, the Fast
    /// control, the Live Activity, the goals sheet) makes what was kept stale: it is forgotten, and the next open draws
    /// as a first one does, never a fast that already ended with its End button. Under the demo nothing posts these.
    @MainActor private static let forgets: [NSObjectProtocol] = [FoodLog.didChange, .noopFastChanged].map { name in
        NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { NoopFastingSheet.kept = nil }
        }
    }

    init() {
        _ = Self.forgets
        // Under the demo the sample is made once here, then kept like a load.
        let start = Self.kept ?? NoopFastingDemo.state.map { Self.demo($0, now: Date()) }
        if let start, Self.kept == nil { Self.kept = start }
        _fast = State(initialValue: start?.fast)
        _summary = State(initialValue: start?.summary ?? NoopFastSummary())
        _nights = State(initialValue: start?.nights)
        _goals = State(initialValue: start?.goals ?? NutritionGoals.load())
        _calendarLine = State(initialValue: start?.calendarLine ?? "")
        _loaded = State(initialValue: start != nil)
    }

    private static func demo(_ state: String, now: Date) -> Kept {
        var goals = NutritionGoals.load()
        goals.fasting = .window16
        goals.fastHours = 16
        let sample = NoopFastingDemo.sample(state, now: now)
        return Kept(fast: sample.fast, summary: NoopFastSummary(history: sample.history, goalHours: goals.fastGoalHours, now: now),
                    nights: sample.nights, goals: goals)
    }

    var body: some View {
        let _ = NoopAutoScroll.logsBodies ? Self._printChanges() : ()
        NoopScreen(topInset: 56) {
            if loaded {
                content.noopThemeCards(theme, .move, neon: .food).environment(\.noopOutlineFigures, true)
            } else {
                Color.clear.frame(height: Self.ring)
            }
        }
        // The store's first load is in the key: opened before it (a deep link at launch), the sheet loads again.
        .noopFrontTask(id: "\(seq)-\(repo.loaded)") { await reload() }
        .onReceive(NotificationCenter.default.publisher(for: FoodLog.didChange)) { _ in seq += 1 }
        .onReceive(NotificationCenter.default.publisher(for: .noopFastChanged)) { _ in seq += 1 }
        .sheet(isPresented: $safety) {
            NoopFastingSafetySheet { safety = false; start() }
                .noopFloatingSheet(height: 520)
        }
        .sheet(isPresented: $starting) {
            NoopFastStartSheet { at in
                starting = false
                begin(at: at)
            }
            .noopFloatingSheet(height: 400)
        }
        .sheet(isPresented: $ending) {
            if let fast {
                NoopFastEndSheet(fast: fast, goalHours: goals.fastGoalHours) { at in
                    ending = false
                    end(at: at)
                }
                .noopFloatingSheet(height: 470)
            }
        }
        .sheet(isPresented: $planning) {
            NoopFastingPlanSheet { planning = false }
                .noopFloatingSheet(height: 470)
        }
        .sheet(isPresented: $byCalendar) {
            NoopFastCalendarSheet { byCalendar = false }.noopSheet()
        }
        .sheet(isPresented: $listing) {
            NoopFastHistorySheet(summary: summary) { listing = false }
                .noopSheet()
        }
        .sensoryFeedback(.success, trigger: celebrated) { old, new in !old && new }
    }

    @ViewBuilder private var content: some View {
        VStack(spacing: NoopSpace.cardGap) {
            Group {
                if let fast {
                    // Ticks once a minute, on the minute of the fast, and rests while the sheet is hidden.
                    NoopSectionClock(.periodic(from: Date(timeIntervalSince1970: TimeInterval(fast.start)), by: 60)) { context in
                        running(fast, now: Int(context.date.timeIntervalSince1970))
                    }
                } else {
                    idle
                }
            }
            .padding(.bottom, NoopSpace.sectionGap - NoopSpace.cardGap)
            detailsCard
            if !summary.history.isEmpty {
                weekCard
                if let nights { nightsCard(nights) }
            }
        }
    }

    // MARK: The fast now

    private func running(_ fast: FastLog.State, now: Int) -> some View {
        let hours = fast.hours(now: now)
        let elapsed = max(0, now - fast.start) / 60
        let left = fast.start + goals.fastGoalHours * 3600 - now
        let reached = left <= 0
        return VStack(spacing: NoopSpace.m) {
            if theme == .neon {
                NoopNeonPageRing(figure: NoopDurationText.short(minutes: elapsed), size: 54, value: Double(elapsed),
                                 caption: reached ? String(localized: "Goal reached") : String(localized: "Fasting"),
                                 line: reached ? String(localized: "\(NoopDurationText.short(minutes: -left / 60)) past your goal")
                                     : String(localized: "\(NoopDurationText.short(minutes: (left + 59) / 60)) to go"),
                                 ring: .page(hours / max(goal, 1), NoopNeonHues.food))
                NoopNeonPageDetails(items: [(clock(fast.start), String(localized: "Started")),
                                            (clock(fast.start + goals.fastGoalHours * 3600), String(localized: "Goal"))])
            } else if theme == .glow {
                NoopGlowPageDial(topic: .move, figure: NoopDurationText.short(minutes: elapsed),
                                 caption: reached ? String(localized: "Goal reached") : String(localized: "Fasting"),
                                 line: reached ? String(localized: "\(NoopDurationText.short(minutes: -left / 60)) past your goal")
                                     : String(localized: "\(NoopDurationText.short(minutes: (left + 59) / 60)) to go"),
                                 fill: hours / max(goal, 1), mark: NoopGlowColor.now,
                                 parts: [(String(localized: "Started"), clock(fast.start)),
                                         (String(localized: "Goal"), clock(fast.start + goals.fastGoalHours * 3600))])
            } else {
                ZStack {
                    NoopFastingDial(progress: min(1, hours / max(goal, 1)), lit: tone)
                        .equatable()
                    VStack(spacing: NoopSpace.xxs) {
                        NoopSectionLabel(reached ? "Goal reached" : "Fasting", color: tone)
                        Text(NoopDurationText.short(minutes: elapsed))
                            .noopCardFont(.outfit200(56)).tracking(-1.8).monospacedDigit()
                            .foregroundStyle(NoopOutlineInk(NoopHTMLColor.ink, NoopIntakeTone.fasting))
                            .lineLimit(1).minimumScaleFactor(0.6)
                            .contentTransition(.numericText(value: Double(elapsed)))
                            .noopAnimation(NoopMotion.reveal, value: elapsed)
                        Text(reached
                             ? String(localized: "\(NoopDurationText.short(minutes: -left / 60)) past your goal")
                             : String(localized: "\(NoopDurationText.short(minutes: (left + 59) / 60)) to go"))
                            .noopCardFont(.sans(NoopType.footnote, weight: .semibold)).monospacedDigit()
                            .foregroundStyle(tone)
                            .lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .padding(.horizontal, NoopSpace.xl)
                    .accessibilityElement(children: .combine)
                    arcLabel(clock(fast.start), x: 0)
                    arcLabel(clock(fast.start + goals.fastGoalHours * 3600), x: 1)
                }
                .frame(width: Self.ring, height: Self.ring)
                .background { NoopFastingGlow() }
            }
            VStack(spacing: NoopSpace.xs) {
                Text(fast.started ? String(localized: "Started \(clock(fast.start))")
                     : fast.app.map { String(localized: "Since your last food, \(clock(fast.start)) · from \($0)") }
                     ?? String(localized: "Since your last food, \(clock(fast.start))"))
                    .noopCardFont(.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                    .multilineTextAlignment(.center)
                if hours >= Double(FastLog.checkHours) {
                    Text(String(localized: "Over \(FastLog.checkHours) hours. If you feel dizzy, faint or unwell, eat. Ending early is fine."))
                        .noopCardFont(.sans(NoopType.caption, weight: .medium)).foregroundStyle(NoopHTMLColor.warm)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if fast.started {
                NoopActionButton(title: "End fast", enabled: !busy) {
                    NoopHaptics.play(.tick)
                    ending = true
                }
            } else {
                // A fast read from the food log ends with the next food; there is nothing to press.
                Text("Ends with your next food")
                    .noopCardFont(.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                    .frame(minHeight: 44)
            }
        }
        .frame(maxWidth: .infinity)
        .noopOutlineTop()
    }

    /// Not fasting: the plan's goal, or the last fast, in the ring's place, and Start.
    private var idle: some View {
        let last = summary.history.last
        return VStack(spacing: NoopSpace.m) {
            if theme == .neon {
                NoopNeonPageRing(figure: last.map { NoopDurationText.short(minutes: Int($0.hours * 60)) } ?? String(localized: "\(goals.fastGoalHours) h"),
                                 size: 54, caption: String(localized: "Not fasting"),
                                 line: last.map { String(localized: "Your last fast, ended \(NoopFastSummary.dayAndClock($0.end))") }
                                     ?? String(localized: "Your goal · \(24 - goals.fastGoalHours) h to eat"),
                                 ring: .page(nil, NoopNeonHues.food))
            } else if theme == .glow {
                NoopGlowPageDial(topic: .move, figure: last.map { NoopDurationText.short(minutes: Int($0.hours * 60)) } ?? String(localized: "\(goals.fastGoalHours) h"),
                                 caption: String(localized: "Not fasting"),
                                 line: last.map { String(localized: "Your last fast, ended \(NoopFastSummary.dayAndClock($0.end))") }
                                     ?? String(localized: "Your goal · \(24 - goals.fastGoalHours) h to eat"),
                                 fill: nil)
            } else {
                ZStack {
                    NoopFastingDial(progress: 0, lit: tone).equatable()
                    VStack(spacing: NoopSpace.xxs) {
                        NoopSectionLabel("Not fasting")
                        Text(last.map { NoopDurationText.short(minutes: Int($0.hours * 60)) } ?? String(localized: "\(goals.fastGoalHours) h"))
                            .noopCardFont(.outfit200(56)).tracking(-1.8).monospacedDigit()
                            .foregroundStyle(NoopCardInk(last == nil ? NoopHTMLColor.faint : NoopHTMLColor.ink))
                            .lineLimit(1).minimumScaleFactor(0.6)
                        Text(last.map { String(localized: "Your last fast, ended \(NoopFastSummary.dayAndClock($0.end))") }
                             ?? String(localized: "Your goal · \(24 - goals.fastGoalHours) h to eat"))
                            .noopCardFont(.sans(NoopType.footnote, weight: .semibold))
                            .foregroundStyle(last.map { $0.hours >= goal ? tone : NoopHTMLColor.copy } ?? NoopHTMLColor.copy)
                            .multilineTextAlignment(.center)
                            .lineLimit(2).minimumScaleFactor(0.8)
                    }
                    .padding(.horizontal, NoopSpace.xxl)
                    .accessibilityElement(children: .combine)
                }
                .frame(width: Self.ring, height: Self.ring)
                .background { NoopFastingGlow() }
            }
            Text("Log food and Aura times it from your last bite. Or start one now.".noopLocalized)
                .noopCardFont(.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            NoopActionButton(title: "Start fast", enabled: !busy) { start() }
        }
        .frame(maxWidth: .infinity)
        .noopOutlineTop()
    }

    /// A clock at one end of the ring's arc: where the fast began, and where it reaches the goal.
    private func arcLabel(_ text: String, x: Double) -> some View {
        let a = (-135 + 270 * x) * .pi / 180, r = Self.ring / 2
        return Text(text)
            .noopCardFont(.sans(NoopType.eyebrow, weight: .semibold)).monospacedDigit()
            .foregroundStyle(NoopHTMLColor.copy)
            .fixedSize()
            .position(x: r + r * sin(a), y: r - r * cos(a))
            .accessibilityHidden(true)
    }

    // MARK: Plan and every fast

    private var detailsCard: some View {
        VStack(spacing: 0) {
            detailRow("Plan", ruleLine, action: { NoopHaptics.play(.tick); planning = true }) {
                Text(planValue).noopCardFont(.outfit(NoopType.title3, weight: .regular)).monospacedDigit()
                    .foregroundStyle(tone).fixedSize()
            }
            Divider().overlay(NoopHTMLColor.border).padding(.leading, NoopSpace.cardPadding)
            detailRow("Fasts by calendar", calendarLine, action: { NoopHaptics.play(.tick); byCalendar = true }) {
                Text(goals.calendarFasts == nil ? String(localized: "Off") : "").noopCardFont(.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
            }
            if !summary.history.isEmpty {
                Divider().overlay(NoopHTMLColor.border).padding(.leading, NoopSpace.cardPadding)
                detailRow("Every fast", String(localized: "Longest \(NoopDurationText.short(minutes: Int(summary.longest * 60))) in 60 days"),
                          action: { NoopHaptics.play(.tick); listing = true }) {
                    Text(summary.history.count.formatted()).noopCardFont(.outfit(NoopType.title3, weight: .regular)).monospacedDigit()
                        .foregroundStyle(NoopOutlineInk(NoopHTMLColor.ink, NoopIntakeTone.fasting)).fixedSize()
                }
            }
        }
        .modifier(NoopStackSurface(radius: NoopRadius.panel))
    }

    private var planValue: String {
        switch goals.fastingStyle {
        case .window16: goals.windowName
        case .fiveTwo: "5:2"
        case .none: String(localized: "\(goals.fastGoalHours) h")
        }
    }

    private var ruleLine: String {
        goals.fastRule == .clean
            ? String(localized: "Clean · water, black coffee and plain tea keep it")
            : String(localized: "Strict · any calories end it")
    }

    /// A row: what it is over its line on the left, its value on the right, and a chevron, as on the Water page.
    private func detailRow<Value: View>(_ title: LocalizedStringKey, _ line: String, action: @escaping () -> Void,
                                        @ViewBuilder value: () -> Value) -> some View {
        Button(action: action) {
            HStack(spacing: NoopSpace.s) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).noopCardFont(.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                    Text(line).noopCardFont(.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: NoopSpace.xs)
                value()
                Image(systemName: "chevron.right").font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .bold)).foregroundStyle(NoopHTMLColor.chevronDim)
            }
            .padding(.horizontal, NoopSpace.cardPadding)
            .padding(.vertical, NoopSpace.xs)
            .frame(minHeight: 62)
            .contentShape(Rectangle())
        }
        .buttonStyle(NoopHTMLPressStyle())
    }

    // MARK: This week

    private var weekCard: some View {
        VStack(alignment: .leading, spacing: NoopSpace.m) {
            answer
            NoopFastingBars(summary: summary, goalHours: goals.fastGoalHours, tone: tone) {
                // Then the medallion closes.
                guard summary.celebrates, !celebrated else { return }
                noopWithAnimation(NoopMotion.grow) { celebrated = true }
                if Self.confettiDue() { confetti = true }
            }
        }
        .padding(NoopSpace.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(NoopStackSurface(radius: NoopRadius.panel))
        // A perfect week or a new best: soft confetti as the medallion closes.
        .noopConfetti(confetti)
    }

    private static let confettiWeekKey = "noop.fasting.confettiWeek"

    /// True once a calendar week: the medallion closes on every open of a celebrated week, the confetti falls on the
    /// first. Bookkeeping, so no settings view redraws.
    private static func confettiDue() -> Bool {
        let store = UserDefaults.bookkeeping(moving: [confettiWeekKey])
        let c = Calendar.current.dateComponents([.yearForWeekOfYear, .weekOfYear], from: Date())
        let week = "\(c.yearForWeekOfYear ?? 0)-\(c.weekOfYear ?? 0)"
        guard store.string(forKey: confettiWeekKey) != week else { return false }
        store.set(week, forKey: confettiWeekKey)
        return true
    }

    private var answer: some View {
        VStack(alignment: .leading, spacing: NoopSpace.xs) {
            NoopSectionLabel("This week")
            if summary.weekCount == 0 {
                Text("No fasts this week".noopLocalized)
                    .noopCardFont(.title(NoopType.title3)).foregroundStyle(NoopHTMLColor.ink)
            } else {
                HStack(alignment: .center, spacing: NoopSpace.s) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text("\(summary.weekMet)").noopCardFont(.outfit(NoopType.title1)).monospacedDigit()
                                .foregroundStyle(summary.weekMet > 0 ? tone : NoopHTMLColor.ink)
                            Text(String(localized: "of \(summary.weekCount)"))
                                .noopCardFont(.outfit(NoopType.title3)).foregroundStyle(NoopHTMLColor.copy)
                        }
                        Text(String(localized: "fasts reached \(goals.fastGoalHours) h this week"))
                            .noopCardFont(.sans(NoopType.footnote, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
                        if let praise = summary.praise {
                            Text(praise).noopCardFont(.sans(NoopType.footnote, weight: .medium)).foregroundStyle(tone)
                        }
                    }
                    Spacer(minLength: 0)
                    if summary.celebrates { medallion }
                }
            }
            Text(summary.weekCount == 0
                 ? String(localized: "Longest in 60 days: \(NoopDurationText.short(minutes: Int(summary.longest * 60)))")
                 : String(localized: "Average \(NoopDurationText.short(minutes: Int(summary.average * 60))) · longest in 60 days \(NoopDurationText.short(minutes: Int(summary.longest * 60)))"))
                .noopCardFont(.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy).monospacedDigit()
            if !summary.badges.isEmpty {
                NoopFlowLayout(spacing: NoopSpace.xs) {
                    ForEach(summary.badges, id: \.title) { b in
                        Label(b.title, systemImage: b.symbol)
                            .noopCardFont(.sans(NoopType.caption, weight: .semibold)).monospacedDigit()
                            .foregroundStyle(tone)
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(tone.opacity(0.14), in: Capsule())
                    }
                }
                .padding(.top, NoopSpace.xxs)
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// A check in a ring that closes once.
    private var medallion: some View {
        ZStack {
            Circle().stroke(tone.opacity(0.18), lineWidth: 5)
            Circle().trim(from: 0, to: celebrated ? 1 : 0)
                .stroke(tone, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Image(systemName: "checkmark")
                .font(.system(size: 20, weight: .bold)).foregroundStyle(tone)
                .scaleEffect(celebrated ? 1 : 0.92).opacity(celebrated ? 1 : 0)
        }
        .frame(width: 50, height: 50)
        .accessibilityHidden(true)
    }

    // MARK: Nights

    /// What Aura measured in the nights inside long fasts against the other nights: the one answer to "do they
    /// help me" that is the wearer's own.
    private func nightsCard(_ c: DetoxLog.Comparison) -> some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            NoopSectionLabel(String(localized: "Your nights in a \(goals.fastGoalHours) h fast"))
            if c.ready {
                NoopChangeRows(changes: c.changes)
                Text(String(localized: "\(c.duringNights) nights in a fast, against \(c.beforeNights) others"))
                    .noopCardFont(.sans(NoopType.eyebrow)).foregroundStyle(NoopHTMLColor.copy)
            } else {
                Text(String(localized: "Shows after 7 nights in a fast and 7 without. So far \(min(c.duringNights, DetoxLog.minNights)) of 7 in a fast and \(min(c.beforeNights, DetoxLog.minNights)) of 7 without."))
                    .noopCardFont(.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(NoopSpace.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(NoopStackSurface(radius: NoopRadius.panel))
    }

    // MARK: Load and actions

    private func reload() async {
        // The demo's sample was made in memory when the sheet was first built (`init`), and Start and End change it
        // there: nothing is read from or written to the store, Health or the Live Activity.
        guard NoopFastingDemo.state == nil else { return }
        let now = Date()
        let saved = NutritionGoals.load()
        if saved != goals { goals = saved }
        let history = await repo.fastHistory(days: 60, rule: goals.fastRule, now: now)
        let current = await repo.currentFast(now: now, rule: goals.fastRule)
        let nights = FastLog.nights(history: history, days: repo.days, goalHours: goals.fastGoalHours,
                                    sleeps: await repo.allSleepSessions(days: 62))
        apply(fast: current, history: history, nights: nights, now: now)
        FastLiveActivityController.shared.update(fast: current, goalHours: goals.fastGoalHours)
        // Food logged in other apps ends a fast too, asked the first time: a change posts
        // `FoodLog.didChange`, which reads again. In its own task, as Apple's sheet can stay open for minutes.
        Task {
            await OtherAppFood.askAccess()
            await OtherAppFood.refresh(repo: repo)
        }
    }

    private func apply(fast: FastLog.State?, history: [FastLog.Past], nights: DetoxLog.Comparison?, now: Date) {
        let next = NoopFastSummary(history: history, goalHours: goals.fastGoalHours, now: now)
        let line = NoopFastCalendarText.line(goals, now: now)
        noopWithAnimation(loaded ? NoopMotion.reveal : nil) {
            if fast != self.fast { self.fast = fast }
            if next != summary { summary = next }
            if nights != self.nights { self.nights = nights }
            if line != calendarLine { calendarLine = line }
        }
        Self.kept = Kept(fast: fast, summary: next, nights: nights, goals: goals, calendarLine: line)
        if !loaded { loaded = true }
    }

    private func start() {
        guard !busy else { return }
        // The demo skips the safety sheet: its "I understand" is saved.
        if NoopFastingDemo.state == nil, !UserDefaults.standard.bool(forKey: FastLog.safetySeenKey) { safety = true; return }
        NoopHaptics.play(.tick)
        starting = true
    }

    /// Start a fast from `at`: now, or when the last bite was.
    private func begin(at: Date) {
        guard !busy else { return }
        NoopHaptics.play(.save)
        if NoopFastingDemo.state != nil {
            apply(fast: FastLog.State(start: Int(at.timeIntervalSince1970), started: true, row: nil),
                  history: summary.history, nights: nights, now: Date())
            return
        }
        busy = true
        Task {
            await repo.startFast(day: NoopCycleDay.day(for: at), start: at)
            busy = false
        }
    }

    /// End the started fast at `at`. Past the goal it lands as a goal reached, never as a fast "broken".
    private func end(at: Date) {
        guard let fast, !busy else { return }
        let reached = fast.hours(now: Int(at.timeIntervalSince1970)) >= goal
        NoopHaptics.play(reached ? .goalReached : .save)
        if NoopFastingDemo.state != nil {
            let ended = FastLog.Past(start: fast.start, end: Int(at.timeIntervalSince1970), started: true)
            apply(fast: nil, history: summary.history + [ended], nights: nights, now: Date())
            return
        }
        guard let row = fast.row else { return }
        busy = true
        Task {
            await repo.endFast(row, at: at)
            busy = false
        }
    }

    private func clock(_ t: Int) -> String {
        Date(timeIntervalSince1970: TimeInterval(t)).formatted(date: .omitted, time: .shortened)
    }
}

// MARK: - The bars

/// The last 14 fasts against the goal line; a touch reads one. The chart is built once, with its final values;
/// the rise is a mask wiped up from the baseline (`NoopFastingBarsRise`), so the chart is never laid out again for
/// it (11 Dec 2026: 14 chart updates, 20 ms apart, each cost more than a frame on an iPhone 11 Pro Max).
private struct NoopFastingBars: View {
    let summary: NoopFastSummary
    let goalHours: Int
    let tone: Color
    /// Called once the bars stand.
    let onRisen: () -> Void

    private var goal: Double { Double(goalHours) }

    var body: some View {
        let _ = NoopAutoScroll.logsBodies ? Self._printChanges() : ()
        let shown = summary.shown
        let ceiling = summary.ceiling
        VStack(alignment: .leading, spacing: NoopSpace.xs) {
            Chart {
                ForEach(Array(shown.enumerated()), id: \.element.id) { i, f in
                    BarMark(x: .value("Fast", i), y: .value("Hours", min(f.hours, ceiling)), width: .fixed(shown.count > 7 ? 12 : 22))
                        .foregroundStyle(f.hours >= goal ? AnyShapeStyle(tone) : AnyShapeStyle(tone.opacity(0.32)))
                        .cornerRadius(4)
                        .annotation(position: .top, spacing: 3) {
                            // A fast taller than the chart says how long it really was: its full hours alone, which fit
                            // over 14 bars in every language. The goal line names the unit; a touch gives the minutes.
                            if f.hours > ceiling {
                                Text(Int(f.hours).formatted())
                                    .noopCardFont(.sans(NoopType.eyebrow, weight: .semibold)).foregroundStyle(tone).fixedSize()
                            }
                        }
                }
                RuleMark(y: .value("Goal", goal))
                    .foregroundStyle(NoopHTMLColor.copy.opacity(0.6))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 4]))
                    .annotation(position: .top, alignment: .trailing, spacing: 3) {
                        Text(String(localized: "\(goalHours) h")).noopCardFont(.sans(NoopType.eyebrow, weight: .semibold))
                            .foregroundStyle(NoopHTMLColor.copy)
                    }
            }
            .chartYScale(domain: 0...ceiling)
            .chartXScale(domain: -0.6...Double(max(shown.count, 7)) - 0.4)
            .chartXAxis(.hidden).chartYAxis(.hidden)
            .noopChart(x: Int.self, snap: Array(shown.indices)) { i in
                guard shown.indices.contains(i) else { return nil }
                let f = shown[i]
                return NoopChartReadout(value: NoopDurationText.short(minutes: Int(f.hours * 60)),
                                        detail: NoopFastSummary.endDay(f).formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))
            }
            .frame(height: 140)
            .noopChartVoice(shown.count == 1 ? String(localized: "Your fast") : String(localized: "Last \(shown.count) fasts")) {
                NoopChartVoice(title: String(localized: "Hours fasted"),
                               points: shown.enumerated().map { (x: Double($0.offset), y: $0.element.hours) },
                               usual: String(localized: "Goal \(goalHours) h"),
                               value: { NoopDurationText.short(minutes: Int($0 * 60)) }) { x in
                    let i = min(max(0, Int(x.rounded())), shown.count - 1)
                    return NoopFastSummary.endDay(shown[i]).formatted(date: .long, time: .omitted)
                }
            }
            .modifier(NoopFastingBarsRise(count: shown.count, onRisen: onRisen))
            // The hours stand above the chart: keep them off the line over it.
            .padding(.top, shown.contains { $0.hours > ceiling } ? NoopSpace.xs : 0)
            if let first = summary.firstShownDay, let last = summary.lastShownDay {
                HStack {
                    Text(first)
                    Spacer()
                    Text(last)
                }
                .noopCardFont(.sans(NoopType.eyebrow)).foregroundStyle(NoopHTMLColor.copy)
            }
        }
    }
}

/// The bars' rise: once the sheet itself has risen, one mask grows up from the baseline and reveals the finished
/// chart. The state lives here, in a modifier, so its one change never runs the chart's body or lays the chart
/// out; Core Animation scales the mask alone. With Reduce Motion the chart is simply shown. Then `onRisen`.
private struct NoopFastingBarsRise: ViewModifier {
    let count: Int
    let onRisen: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var risen = false

    func body(content: Content) -> some View {
        let _ = NoopAutoScroll.logsBodies ? Self._printChanges() : ()
        content
            // Once risen the mask clips nothing the chart drew before: 80 pt above, as the zoom leaves, for a fast
            // taller than the chart and the touch readout; a little below, for the zoom's position bar.
            .mask(alignment: .bottom) {
                Rectangle()
                    .padding(.top, -80)
                    .padding(.bottom, -NoopSpace.m)
                    // With no fasts only the goal line is drawn, and it stands from the start.
                    .scaleEffect(x: 1, y: risen || reduceMotion || count == 0 ? 1 : 0.001, anchor: .bottom)
            }
            .task(id: count) { await rise() }
    }

    private func rise() async {
        guard count > 0 else { return }
        if risen || reduceMotion {
            risen = true
            onRisen()
            return
        }
        try? await Task.sleep(for: NoopSheetCover.rise)
        noopWithAnimation(NoopMotion.grow) { risen = true } completion: { onRisen() }
    }
}

// MARK: - The ring

/// A 270 degree arc of ticks from the fast's start (left) to the goal (right): lit up to now, all lit at the goal,
/// with a dot where the fast stands. Drawn in one pass, no blur or shadow.
struct NoopFastingDial: View, Equatable {
    /// The fast as a share of the goal, 0…1.
    let progress: Double
    let lit: Color
    @Environment(\.noopOutline) private var outline
    @Environment(\.noopKit) private var kit

    /// The drawing alone: the theme redraws it by itself.
    static func == (a: Self, b: Self) -> Bool { a.progress == b.progress && a.lit == b.lit }

    private static let ticks = 64

    var body: some View {
        Canvas { ctx, size in
            if outline { return NoopOutlineDial.fasting(ctx, size, progress: progress, lit, kit: kit) }
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            // 22 pt in from the edge, as on the Water dial: room for the clocks at the arc's ends.
            let outer = min(size.width, size.height) / 2 - 22
            func point(_ x: Double, _ r: CGFloat) -> CGPoint {
                let a = (-135 + 270 * x) * .pi / 180
                return CGPoint(x: c.x + r * sin(a), y: c.y - r * cos(a))
            }
            for i in 0...Self.ticks {
                let x = Double(i) / Double(Self.ticks), major = i % 8 == 0
                var p = Path()
                p.move(to: point(x, outer - (major ? 16 : 12)))
                p.addLine(to: point(x, outer))
                let on = progress > 0 && x <= progress
                ctx.stroke(p, with: .color(on ? lit : NoopWaterTone.tickIdle), style: StrokeStyle(lineWidth: 2, lineCap: .round))
            }
            guard progress > 0 else { return }
            let dot = point(progress, outer - 6)
            ctx.fill(Path(ellipseIn: CGRect(x: dot.x - 5, y: dot.y - 5, width: 10, height: 10)), with: .color(NoopHTMLColor.ink))
        }
        .accessibilityHidden(true)
    }
}

// MARK: - The glow

/// A still lavender glow behind the ring. The sheet sits on the shared sheet glass, as Heart's does, so the colour
/// stays with the ring: it fades to nothing inside its own square, leaving no edge under the pinned header.
struct NoopFastingGlow: View {
    private static let side: CGFloat = 400

    var body: some View {
        let tone = NoopIntakeTone.fasting
        RadialGradient(colors: [tone.opacity(0.26), tone.opacity(0)], center: .center, startRadius: 0, endRadius: Self.side / 2)
            .frame(width: Self.side, height: Self.side)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

// MARK: - Past fasts, worked out once

/// What the sheet and the history sheet draw of past fasts, worked out once per load and never in a body.
struct NoopFastSummary: Equatable {
    struct Badge: Equatable {
        let title: String
        let symbol: String
        let celebrates: Bool
    }

    struct Week: Equatable, Identifiable {
        let start: Date
        let title: String
        /// Newest first.
        let fasts: [FastLog.Past]
        var id: Date { start }
    }

    /// Oldest first.
    var history: [FastLog.Past] = []
    var goalHours = 16
    var weekCount = 0
    var weekMet = 0
    var average = 0.0
    var longest = 0.0
    var badges: [Badge] = []
    var praise: String?
    /// The last 14 fasts, for the bars.
    var shown: [FastLog.Past] = []
    /// Tall enough for the goal and a normal long fast; a 40-hour fast runs off the top rather than flattening
    /// the rest.
    var ceiling = 22.0
    var firstShownDay: String?
    var lastShownDay: String?
    /// Every fast by week, newest week first.
    var weeks: [Week] = []
    /// The longest a row's bar stands for, at most 30 h.
    var rowScale = 16.0

    var celebrates: Bool { badges.contains(where: \.celebrates) }

    init() {}

    init(history: [FastLog.Past], goalHours: Int, now: Date) {
        let goal = Double(goalHours)
        let cal = Calendar.current
        self.history = history
        self.goalHours = goalHours
        let since = Int(now.timeIntervalSince1970) - 7 * 86_400
        let week = history.filter { $0.end >= since }
        weekCount = week.count
        weekMet = week.filter { $0.hours >= goal }.count
        average = week.isEmpty ? 0 : week.map(\.hours).reduce(0, +) / Double(week.count)
        longest = history.map(\.hours).max() ?? 0

        var streak = 0
        for f in history.reversed() { if f.hours >= goal { streak += 1 } else { break } }

        // Only what is true and earned: no badge for a week that missed.
        if week.count >= 3, weekMet == week.count {
            badges.append(Badge(title: String(localized: "Perfect week"), symbol: "star.fill", celebrates: true))
        }
        if history.count >= 3, let best = history.max(by: { $0.hours < $1.hours }), week.contains(best), best.hours >= goal {
            badges.append(Badge(title: String(localized: "Personal best · \(NoopDurationText.short(minutes: Int(best.hours * 60)))"),
                                symbol: "trophy.fill", celebrates: true))
        }
        if streak >= 3 {
            badges.append(Badge(title: String(localized: "\(streak)-fast streak"), symbol: "flame.fill", celebrates: false))
        }

        // The week against the weeks before it, said only when it reads as praise.
        let weekStart: (FastLog.Past) -> Date = { cal.dateInterval(of: .weekOfYear, for: Self.endDay($0))?.start ?? .distantPast }
        if weekMet > 0, let thisStart = cal.dateInterval(of: .weekOfYear, for: now)?.start {
            let earlier = Dictionary(grouping: history.filter { $0.hours >= goal }, by: weekStart).filter { $0.key < thisStart }
            if earlier.isEmpty {
                praise = nil
            } else if earlier.values.allSatisfy({ $0.count < weekMet }) {
                praise = String(localized: "Your best week in 60 days.")
            } else if let lastAsGood = earlier.filter({ $0.value.count >= weekMet }).keys.max(),
                      let lastWeek = cal.date(byAdding: .weekOfYear, value: -1, to: thisStart), lastAsGood < lastWeek {
                praise = String(localized: "Your best week since \(lastAsGood.formatted(.dateTime.day().month(.wide))).")
            } else if streak >= 3 {
                praise = String(localized: "\(streak) in a row at \(goalHours) h or more.")
            }
        }

        shown = Array(history.suffix(14))
        ceiling = max(goal + 6, min(shown.map(\.hours).max() ?? goal, 30))
        if shown.count > 1, let first = shown.first, let last = shown.last {
            firstShownDay = Self.endDay(first).formatted(.dateTime.day().month(.abbreviated))
            lastShownDay = Self.endDay(last).formatted(.dateTime.day().month(.abbreviated))
        }

        let groups = Dictionary(grouping: history.reversed(), by: weekStart)
        weeks = groups.keys.sorted(by: >).map { start in
            Week(start: start, title: Self.weekTitle(start, now: now), fasts: groups[start] ?? [])
        }
        rowScale = min(max(goal, longest), 30)
    }

    static func endDay(_ f: FastLog.Past) -> Date { Date(timeIntervalSince1970: TimeInterval(f.end)) }

    /// "7:40 AM" today, "Tue 7:40 AM" before.
    static func dayAndClock(_ t: Int) -> String {
        let d = Date(timeIntervalSince1970: TimeInterval(t))
        return Calendar.current.isDateInToday(d)
            ? d.formatted(date: .omitted, time: .shortened)
            : d.formatted(.dateTime.weekday(.abbreviated).hour().minute())
    }

    private static func weekTitle(_ start: Date, now: Date) -> String {
        let cal = Calendar.current
        let thisWeek = cal.dateInterval(of: .weekOfYear, for: now)?.start
        if start == thisWeek { return String(localized: "This week") }
        if let thisWeek, let last = cal.date(byAdding: .weekOfYear, value: -1, to: thisWeek), start == last {
            return String(localized: "Last week")
        }
        let end = cal.date(byAdding: .day, value: 6, to: start) ?? start
        return "\(start.formatted(.dateTime.day().month(.abbreviated))) – \(end.formatted(.dateTime.day().month(.abbreviated)))"
    }
}
// MARK: - Demo

/// `--noop-fasting-demo <idle|early|late|done|history>`, in every build (the test phone runs Release): the Fasting
/// sheet shows sample fasts held in memory, so each state can be pictured without touching the wearer's data. Not
/// fasting with no history (`idle`), 2 h into a 16 h first fast (`early`), 15 h in (`late`), past the goal
/// (`done`), not fasting with four weeks of fasts (`history`). Nothing is written: no fast reaches the store, Health,
/// settings or the Live Activity; Start and End change only what the sheet holds, and the plan sheet saves nothing.
/// Without the argument, nothing of it runs.
enum NoopFastingDemo {
    nonisolated static let state: String? = {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--noop-fasting-demo"), i + 1 < args.count else { return nil }
        return args[i + 1]
    }()

    struct Sample {
        var fast: FastLog.State?
        var history: [FastLog.Past]
        var nights: DetoxLog.Comparison?
    }

    static func sample(_ state: String, now: Date) -> Sample {
        let t = Int(now.timeIntervalSince1970)
        func running(hours: Double) -> FastLog.State {
            FastLog.State(start: t - Int(hours * 3600), started: true, row: nil)
        }
        // Nights in a fast against the others: enough of both, and a little better inside the fasts.
        let measured = DetoxLog.Comparison(duringNights: 9, beforeNights: 21, changes: [
            .init(metric: .hrv, before: 52, during: 56),
            .init(metric: .restingHR, before: 55, during: 53),
            .init(metric: .sleep, before: 431, during: 447),
            .init(metric: .recovery, before: 61, during: 64),
        ])
        let waiting = DetoxLog.Comparison(duringNights: 3, beforeNights: 20, changes: [])
        switch state {
        case "early": return Sample(fast: running(hours: 2), history: [], nights: nil)
        case "late": return Sample(fast: running(hours: 15), history: weeks(now: now, endingAgo: 20), nights: waiting)
        case "done": return Sample(fast: running(hours: 17 + 20.0 / 60), history: weeks(now: now, endingAgo: 20), nights: waiting)
        case "history": return Sample(fast: nil, history: weeks(now: now, endingAgo: 3), nights: measured)
        default: return Sample(fast: nil, history: [], nights: nil)
        }
    }

    /// Eighteen fasts over about four weeks, one every day and a half, the newest ended `endingAgo` hours ago.
    private static func weeks(now: Date, endingAgo: Int) -> [FastLog.Past] {
        let lengths: [Double] = [14.2, 17.8, 15.4, 43.4, 19.3, 18.2, 15.9, 12.1, 14.0, 15.1, 10.5, 13.6, 13.6, 14.6, 16.4, 15.8, 17.1, 16.9]
        let newest = Int(now.timeIntervalSince1970) - endingAgo * 3600
        return lengths.enumerated().map { i, h in
            let end = newest - (lengths.count - 1 - i) * 86_400 * 3 / 2
            return FastLog.Past(start: end - Int(h * 3600), end: end, started: i % 3 == 0)
        }
    }
}
#endif
