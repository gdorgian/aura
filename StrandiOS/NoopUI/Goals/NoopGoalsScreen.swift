#if os(iOS)
import SwiftUI
import StrandFitness

// NoopGoalsScreen — the goals, on one page. The training streak it once led with is closed (12.3.0): its best is a
// record under You › Highlights, and the wear streak is the one daily streak.
//
// One daily streak (the first week matters most, a freeze keeps people going, goals you choose beat goals you are
// given), rest that counts, a pause for illness or travel, a Monday look back, and week, month and year goals with a
// pace line. The conclusion comes before the data. The body grants the rest day. Recovery in the red, or the HRV
// trend under your normal, and the day counts on its own.

struct NoopGoalsScreen: View {
    var navigation: NoopNavigation
    private let store = NoopGoalsStore.shared
    @Environment(Repository.self) private var repo

    @State private var editing: NoopGoalEditRequest?
    /// The goal shown after the fold on a split window; nil is the first.
    @State private var shownGoal: String?

    var body: some View {
        NoopFitnessPage(navigation: navigation, title: "Goals", columns: true) {
            // A split window (the iPhone Duo open): your goals before the fold, kept in view, and the one picked
            // there after it with its pace at full size, then what is next and last week. Cut where the sides came
            // out even, the lower part of one side sat empty (Duo review, 17 Dec 2026).
            NoopSplitSwitch {
                NoopSpreadStack(spacing: 26) {
                    if store.loaded {
                        if store.readings.isEmpty { firstGoalSection } else { goalPicker }
                        rewards
                        NoopBodyAgeTargetsSection { navigation.push(.ages) }
                    } else {
                        loading
                    }
                } content: {
                    if store.loaded {
                        if let shown = store.readings.first(where: { $0.id == shownGoal }) ?? store.readings.first {
                            NoopGoalCard(reading: shown, graphHeight: 220) { editing = .edit(shown.goal) }
                        }
                        NoopNextUpSection()
                        if let recap = store.recap { recapCard(recap) }
                    }
                }
            } single: {
                VStack(alignment: .leading, spacing: 26) {
                    if store.loaded {
                        NoopNextUpSection()
                        if let recap = store.recap { recapCard(recap) }
                        rewards
                        goalsSection
                        NoopBodyAgeTargetsSection { navigation.push(.ages) }
                    } else {
                        loading
                    }
                }
            }
            .padding(.top, NoopSpace.xs)
        }
        .task(id: repo.refreshSeq) { await store.refresh(repo: repo) }
        .onReceive(NotificationCenter.default.publisher(for: NoopFitnessModel.changed)) { _ in
            Task { await store.refresh(repo: repo) }
        }
        .sheet(item: $editing) { request in
            NoopPeriodGoalSheet(request: request).environment(repo).noopSheet()
        }
    }

    private var rewards: some View {
        NoopYouLinkCard(title: "Looks", symbol: "square.grid.2x2.fill") { navigation.push(.youLooks) }
    }

    // MARK: Goals

    private var goalsSection: some View {
        VStack(alignment: .leading, spacing: NoopSpace.xs) {
            goalsHeader
            if store.readings.isEmpty {
                firstGoal
            } else {
                VStack(spacing: NoopSpace.s) {
                    ForEach(store.readings) { r in
                        NoopGoalCard(reading: r) { editing = .edit(r.goal) }
                    }
                }
            }
        }
    }

    private var goalsHeader: some View {
        NoopSectionHeader(title: "Your goals") {
            if !store.goals.isEmpty {
                NoopIconButton(systemImage: "plus", size: .small, label: "New goal") { editing = .new }
            }
        }
    }

    private var firstGoalSection: some View {
        VStack(alignment: .leading, spacing: NoopSpace.xs) {
            goalsHeader
            firstGoal
        }
    }

    /// Split: each goal as one short row; the one picked shows in full after the fold.
    private var goalPicker: some View {
        let shown = store.readings.first { $0.id == shownGoal }?.id ?? store.readings.first?.id
        return VStack(alignment: .leading, spacing: NoopSpace.xs) {
            goalsHeader
            VStack(spacing: NoopSpace.xs) {
                ForEach(store.readings) { r in
                    let on = r.id == shown
                    Button { noopWithAnimation(NoopMotion.swap) { shownGoal = r.id } } label: {
                        NoopGoalBar(reading: r)
                            .padding(.horizontal, NoopSpace.m).frame(minHeight: 60)
                            .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous)
                                .strokeBorder(on ? NoopHTMLColor.inkSoft.opacity(0.6) : NoopHTMLColor.border, lineWidth: on ? 1.5 : 0.5))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(NoopHTMLPressStyle())
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
        .sensoryFeedback(.selection, trigger: shownGoal)
    }

    /// No goal yet: three to pick from, read from your own last weeks, and one of your own.
    private var firstGoal: some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            Text("Set your first goal")
                .font(NoopHTMLFont.outfit(NoopType.title3)).tracking(-0.4).foregroundStyle(NoopHTMLColor.ink)
            Text(store.sessions.isEmpty
                 ? "Pick one you will actually keep. Start small: you can raise it any time."
                 : "Pick one you will actually keep. These come from your last few weeks, and you can change them any time.")
                .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                .lineSpacing(3).fixedSize(horizontal: false, vertical: true)
            VStack(spacing: NoopSpace.xs) {
                ForEach(templates, id: \.id) { g in
                    Button {
                        noopWithAnimation(NoopMotion.swap) { store.upsert(g) }
                    } label: {
                        HStack(spacing: NoopSpace.s) {
                            NoopGoalSportDisc(sport: g.sport, tone: NoopHTMLColor.warm, size: 32)
                            Text(NoopGoalsText.title(g))
                                .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                            Spacer(minLength: 0)
                            Image(systemName: "plus").font(.system(size: 13, weight: .bold)).foregroundStyle(NoopHTMLColor.warm)
                        }
                        .padding(.horizontal, NoopSpace.s).frame(minHeight: 52)
                        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
                    }
                    .buttonStyle(NoopHTMLPressStyle())
                    .accessibilityLabel("Add goal: \(NoopGoalsText.title(g))")
                }
            }
            NoopActionButton(title: "Make your own", variant: .secondary, size: .medium) { editing = .new }
        }
        .padding(NoopSpace.m)
        .noopPageCard(NoopRadius.card)
    }

    private var templates: [PeriodGoal] {
        let s = store.sessions, now = Date(), cal = NoopGoalsStore.cal
        let distanceSport = store.sports.first { sport in
            PeriodGoal.naturalMetric(for: sport) == .distance && s.contains { $0.sport == sport && $0.distanceM > 0 }
        }
        var out: [PeriodGoal] = []
        let sport = distanceSport ?? "Running"
        let km = PeriodGoal.suggestions(period: .week, metric: .distance, sport: sport, sessions: s, now: now, calendar: cal)?.steady ?? 10_000
        out.append(PeriodGoal(period: .week, metric: .distance, sport: sport, target: km))
        let n = PeriodGoal.suggestions(period: .week, metric: .sessions, sport: nil, sessions: s, now: now, calendar: cal)?.steady ?? 3
        out.append(PeriodGoal(period: .week, metric: .sessions, sport: nil, target: max(2, n)))
        let t = PeriodGoal.suggestions(period: .month, metric: .time, sport: nil, sessions: s, now: now, calendar: cal)?.steady ?? 12 * 3600
        out.append(PeriodGoal(period: .month, metric: .time, sport: nil, target: t))
        return out
    }

    // MARK: Last week

    private func recapCard(_ r: NoopGoalsStore.WeekRecap) -> some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            NoopSectionLabel("Last week")
            if !r.goals.isEmpty {
                VStack(spacing: NoopSpace.xs) {
                    ForEach(r.goals) { g in
                        HStack(spacing: 10) {
                            Image(systemName: g.progress.complete ? "checkmark.circle.fill" : "circle.dashed")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(g.progress.complete ? AnyShapeStyle(NoopHTMLColor.green) : AnyShapeStyle(NoopQuietInk()))
                            Text(NoopGoalsText.title(g.goal)).font(NoopHTMLFont.sans(NoopType.footnote, weight: .medium)).foregroundStyle(NoopHTMLColor.inkSoft)
                            Spacer(minLength: 0)
                            Text(g.progress.complete ? "Done" : "\(Int((g.progress.fraction * 100).rounded()))%")
                                .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold)).monospacedDigit()
                                .foregroundStyle(g.progress.complete ? NoopHTMLColor.green : NoopHTMLColor.copy)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                if let first = r.goals.first?.goal {
                    NoopActionButton(title: "Adjust this week", variant: .secondary, size: .medium) { editing = .edit(first) }
                }
            }
        }
        .padding(NoopSpace.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            NoopThemeFade([NoopHTMLColor.warm.opacity(0.05)], from: .topLeading, to: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous).strokeBorder(NoopHTMLColor.border, lineWidth: 0.5))
    }

    private var loading: some View {
        VStack(alignment: .leading, spacing: NoopSpace.m) {
            RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous).fill(NoopThemeFill()).frame(height: 150)
            RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous).fill(NoopThemeFill()).frame(height: 190)
        }
        .redacted(reason: .placeholder)
        .accessibilityLabel("Loading goals")
    }
}

enum NoopGoalEditRequest: Identifiable {
    case new
    case edit(PeriodGoal)
    var id: String {
        switch self {
        case .new: "new"
        case .edit(let g): g.id
        }
    }
}

// MARK: - Goal sheet

/// New or edit: how often, what, which sport, then the target — your last weeks held steady, ten percent
/// more, or your own. You choose; the app only suggests.
struct NoopPeriodGoalSheet: View {
    let request: NoopGoalEditRequest
    private let store = NoopGoalsStore.shared
    @Environment(Repository.self) private var repo
    @Environment(\.dismiss) private var dismiss
    @Environment(\.noopAccent) private var accent

    @State private var period: PeriodGoal.Period = .week
    @State private var metric: PeriodGoal.Metric = .distance
    @State private var sport: String? = "Running"
    @State private var choice: Choice = .steady
    @State private var own: Double = 10_000
    @State private var started = false
    /// Once the measure is picked by hand, the sport no longer changes it.
    @State private var metricPicked = false

    enum Choice { case steady, build, own }

    private var existing: PeriodGoal? {
        if case .edit(let g) = request { return g }
        return nil
    }

    private var suggestion: (steady: Double, build: Double)? {
        PeriodGoal.suggestions(period: period, metric: metric, sport: sport, sessions: store.sessions,
                               now: Date(), calendar: NoopGoalsStore.cal)
    }

    private var target: Double {
        switch (choice, suggestion) {
        case (.steady, let s?): s.steady
        case (.build, let s?): s.build
        default: own
        }
    }

    private var draft: PeriodGoal {
        PeriodGoal(id: existing?.id ?? UUID().uuidString, period: period, metric: metric, sport: sport,
                   target: target, createdAt: existing?.createdAt ?? Date())
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NoopSpace.l) {
                field("How often") {
                    NoopTabs(options: [("Week", PeriodGoal.Period.week), ("Month", .month), ("Year", .year)], selection: $period)
                }
                field("Measure") {
                    chips(PeriodGoal.Metric.allCases.map { (NoopGoalsText.metric($0), $0) }, selected: metric) { metricPicked = true; metric = $0 }
                }
                field("Sport") {
                    ScrollView(.horizontal) {
                        HStack(spacing: NoopSpace.xs) {
                            NoopChip(title: "All sports", isOn: sport == nil) { sport = nil }
                            ForEach(sportChoices, id: \.self) { s in
                                NoopChip(title: s, isOn: sport == s) { sport = s }
                            }
                        }
                    }
                    .scrollIndicators(.hidden)
                    .scrollClipDisabled()
                }
                field("Target") {
                    VStack(spacing: NoopSpace.xs) {
                        if let s = suggestion {
                            option(.steady, "Keep steady", NoopGoalsText.amount(s.steady, metric), steadyDetail)
                            option(.build, "Build", NoopGoalsText.amount(s.build, metric), "About ten percent more")
                        }
                        ownOption
                    }
                }
                preview
                VStack(spacing: NoopSpace.xs) {
                    NoopActionButton(title: existing == nil ? "Set goal" : "Save") { save() }
                    if let existing {
                        NoopActionButton(title: "Delete goal", variant: .destructive, size: .medium) {
                            // The stored goal and its place, so Undo puts back exactly what went.
                            let index = store.goals.firstIndex { $0.id == existing.id }
                            let goal = index.map { store.goals[$0] } ?? existing
                            store.remove(existing.id)
                            dismiss()
                            let undo = NoopToastCenter.Action(title: String(localized: "Undo")) {
                                store.restore(goal, at: index ?? store.goals.count)
                            }
                            NoopToastCenter.shared.show(String(localized: "Goal deleted"), symbol: "trash", actions: [undo])
                        }
                    }
                }
            }
            .padding(.horizontal, NoopSpace.l)
            .padding(.top, NoopSpace.s)
            .padding(.bottom, NoopSpace.xxl)
        }
        .scrollIndicators(.hidden)
        .noopSheetHeader { NoopSheetHeader(title: existing == nil ? "New goal" : "Edit goal") { dismiss() } }
        .background(NoopCanvasFill())
        .onAppear(perform: start)
        .onChange(of: period) { _, _ in reset() }
        .onChange(of: metric) { _, _ in
            if movesOnly, sport == NoopSportIcon.strength { sport = firstMovingSport }
            reset()
        }
        .onChange(of: sport) { _, now in
            if existing == nil, !metricPicked { metric = PeriodGoal.naturalMetric(for: now) }
            reset()
        }
        .sensoryFeedback(.selection, trigger: choice)
    }

    /// Distance and climb have no meaning for a lift, so they offer only sports that move.
    private var sportChoices: [String] {
        var list = store.sports
        for s in ["Running", "Cycling", "Walking"] where !list.contains(s) { list.append(s) }
        if movesOnly { list.removeAll { $0 == NoopSportIcon.strength } }
        if let sport, !list.contains(sport), !(movesOnly && sport == NoopSportIcon.strength) { list.insert(sport, at: 0) }
        return list
    }

    private var movesOnly: Bool { metric == .distance || metric == .climb }

    /// The sport a new goal starts on: the one you do most that covers ground.
    private var firstMovingSport: String {
        store.sports.first { s in s != NoopSportIcon.strength && store.sessions.contains { $0.sport == s && $0.distanceM > 0 } } ?? "Running"
    }

    private var steadyDetail: String {
        switch period {
        case .week: "Your average over the last 4 weeks"
        case .month: "Your average over the last 3 months"
        case .year: "Your last year"
        }
    }

    private func start() {
        guard !started else { return }
        started = true
        if let g = existing {
            period = g.period; metric = g.metric; sport = g.sport
            own = g.target; choice = .own
        } else {
            sport = firstMovingSport
            metric = PeriodGoal.naturalMetric(for: sport)
            reset()
        }
    }

    /// A new combination: start on the steady suggestion, or a sensible figure with no history.
    private func reset() {
        guard started else { return }
        if let g = existing, g.period == period, g.metric == metric, g.sport == sport {
            own = g.target; choice = .own; return
        }
        if let s = suggestion { own = s.steady; choice = .steady } else { own = Self.fallback(period, metric); choice = .own }
    }

    static func fallback(_ p: PeriodGoal.Period, _ m: PeriodGoal.Metric) -> Double {
        let scale: Double = p == .week ? 1 : p == .month ? 4 : 45
        switch m {
        case .distance: return PeriodGoal.nice(10_000 * scale, .distance)
        case .time: return PeriodGoal.nice(3 * 3600 * scale, .time)
        case .climb: return PeriodGoal.nice(500 * scale, .climb)
        case .sessions: return (3 * scale).rounded()
        }
    }

    private var stepSize: Double {
        switch (metric, period) {
        case (.distance, .week): NoopDistance.metres
        case (.distance, .month): 5 * NoopDistance.metres
        case (.distance, .year): 50 * NoopDistance.metres
        case (.time, .week): 900
        case (.time, .month): 3600
        case (.time, .year): 10 * 3600
        case (.climb, .week): 50
        case (.climb, .month): 250
        case (.climb, .year): 1_000
        case (.sessions, .year): 5
        case (.sessions, _): 1
        }
    }

    private func field<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: NoopSpace.xs) {
            NoopSectionLabel(title)
            content()
        }
    }

    private func chips<V: Equatable>(_ options: [(String, V)], selected: V, pick: @escaping (V) -> Void) -> some View {
        HStack(spacing: NoopSpace.xs) {
            ForEach(options.indices, id: \.self) { i in
                NoopChip(title: options[i].0, isOn: options[i].1 == selected) { pick(options[i].1) }
            }
        }
    }

    private func option(_ c: Choice, _ title: String, _ value: String, _ detail: String) -> some View {
        let on = choice == c
        return Button { noopWithAnimation(NoopMotion.swap) { choice = c } } label: {
            HStack(spacing: NoopSpace.s) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title.noopLocalized).font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                    Text(detail.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                }
                Spacer(minLength: 0)
                Text(value.noopLocalized).font(NoopHTMLFont.outfit(NoopType.title3)).monospacedDigit()
                    .foregroundStyle(on ? accent.words : NoopHTMLColor.inkSoft)
            }
            .padding(.horizontal, NoopSpace.m).frame(minHeight: 64)
            .background(on ? AnyShapeStyle(accent.fill.opacity(0.10)) : AnyShapeStyle(NoopThemeFill()), in: RoundedRectangle(cornerRadius: NoopRadius.control + 4, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: NoopRadius.control + 4, style: .continuous)
                .strokeBorder(on ? accent.fill.opacity(0.8) : NoopHTMLColor.border, lineWidth: on ? 1.5 : 0.5))
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityLabel("\(title), \(value). \(detail)")
    }

    private var ownOption: some View {
        let on = choice == .own
        return HStack(spacing: NoopSpace.s) {
            // The words are the button, so the steps beside them stay controls of their own.
            VStack(alignment: .leading, spacing: 2) {
                Text("Your own").font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                Text("Any target you like").font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .noopPressableCard { noopWithAnimation(NoopMotion.swap) { choice = .own } }
            .accessibilityAddTraits(on ? .isSelected : [])
            stepButton("minus", "Less") { own = max(stepSize, own - stepSize) }
            Text(NoopGoalsText.amount(own, metric))
                .font(NoopHTMLFont.outfit(NoopType.subhead + 1)).monospacedDigit()
                .foregroundStyle(on ? accent.words : NoopHTMLColor.inkSoft)
                .contentTransition(.numericText(value: own))
                .frame(minWidth: 74)
            stepButton("plus", "More") { own += stepSize }
        }
        .padding(.horizontal, NoopSpace.m).frame(minHeight: 64)
        .background(on ? AnyShapeStyle(accent.fill.opacity(0.10)) : AnyShapeStyle(NoopThemeFill()), in: RoundedRectangle(cornerRadius: NoopRadius.control + 4, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: NoopRadius.control + 4, style: .continuous)
            .strokeBorder(on ? accent.fill.opacity(0.8) : NoopHTMLColor.border, lineWidth: on ? 1.5 : 0.5))
        .contentShape(Rectangle())
        .onTapGesture { noopWithAnimation(NoopMotion.swap) { choice = .own } }
        .sensoryFeedback(.selection, trigger: own)
    }

    private func stepButton(_ symbol: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button {
            noopWithAnimation(NoopMotion.swap) {
                if choice != .own { own = target; choice = .own }
                action()
            }
        } label: {
            Image(systemName: symbol).font(.system(size: 13, weight: .bold)).foregroundStyle(NoopHTMLColor.ink)
                .frame(width: 34, height: 34).background(Color.white.opacity(0.07), in: Circle()).noopHitTarget()
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityLabel(label.noopLocalized)
    }

    private var preview: some View {
        let g = draft
        let days: Double = period == .week ? 7 : period == .month ? 30.4 : 365
        let perDay = g.metric == .sessions ? nil : NoopGoalsText.amount(g.target / days, g.metric)
        return VStack(alignment: .leading, spacing: 4) {
            Text(NoopGoalsText.title(g))
                .font(NoopHTMLFont.outfit(NoopType.title3)).tracking(-0.4).foregroundStyle(NoopHTMLColor.ink)
                .contentTransition(.opacity)
            if let perDay {
                Text("About \(perDay) a day").font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
            }
        }
        .padding(.top, NoopSpace.xs)
        .accessibilityElement(children: .combine)
    }

    private func save() {
        let g = draft
        store.upsert(g)
        if g.metric == .climb { Task { await store.refreshForClimb(repo: repo) } }
        dismiss()
    }
}

// MARK: - Pause

struct NoopStreakPauseSheet: View {
    private let store = NoopGoalsStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var until = Calendar.current.startOfDay(for: Date())
    @State private var from = Calendar.current.startOfDay(for: Date())

    private var cal: Calendar { NoopGoalsStore.cal }

    private var buttonTitle: String {
        let today = cal.startOfDay(for: Date())
        let start = cal.isDate(from, inSameDayAs: today) ? nil
            : cal.isDateInYesterday(from) ? "yesterday" : from.formatted(.dateTime.weekday(.abbreviated))
        let end = until == today ? "today" : until.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        guard let start else { return until == today ? String(localized: "Pause today") : String(localized: "Pause through \(end)") }
        return String(localized: "Pause from \(start) through \(end)")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.m) {
            Text("Pause your streak")
                .font(NoopHTMLFont.outfit(NoopType.title3)).tracking(-0.4).foregroundStyle(NoopHTMLColor.ink)
            Text("Ill, injured or away? Paused days hold your streak without adding to it. Up to 90 days, and you can resume any time.")
                .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                .lineSpacing(3).fixedSize(horizontal: false, vertical: true)
            let today = cal.startOfDay(for: Date())
            // Away before you thought to pause: start it up to two days back.
            let starts: [(String, Date)] = (0...NoopGoalsStore.pauseBackDays).map { back in
                let d = cal.date(byAdding: .day, value: -back, to: today) ?? today
                return (back == 0 ? "Today" : back == 1 ? "Yesterday" : d.formatted(.dateTime.weekday(.wide)), d)
            }
            VStack(alignment: .leading, spacing: NoopSpace.xs) {
                label("Starts")
                HStack(spacing: NoopSpace.xs) {
                    ForEach(starts, id: \.0) { s in
                        NoopChip(title: s.0, isOn: cal.isDate(from, inSameDayAs: s.1), size: .medium) { from = s.1 }
                    }
                }
            }
            let sunday = cal.dateInterval(of: .weekOfYear, for: today).flatMap { cal.date(byAdding: .day, value: -1, to: $0.end) } ?? today
            let options: [(String, Date)] = [
                ("Today", today),
                ("Until Sunday", sunday),
                ("A week", cal.date(byAdding: .day, value: 6, to: today) ?? today),
                ("Two weeks", cal.date(byAdding: .day, value: 13, to: today) ?? today),
            ]
            VStack(alignment: .leading, spacing: NoopSpace.xs) {
                label("Ends")
                LazyVGrid(columns: [GridItem(.flexible(), spacing: NoopSpace.xs), GridItem(.flexible())], spacing: NoopSpace.xs) {
                    ForEach(options, id: \.0) { o in
                        NoopChip(title: o.0, isOn: cal.isDate(until, inSameDayAs: o.1), size: .medium) { until = o.1 }
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            DatePicker("Through", selection: $until, in: today...(cal.date(byAdding: .day, value: 89, to: today) ?? today), displayedComponents: .date)
                .font(NoopHTMLFont.sans(NoopType.subhead, weight: .medium))
                .foregroundStyle(NoopHTMLColor.ink)
                .tint(NoopHTMLColor.warm)
            Spacer(minLength: 0)
            NoopActionButton(title: buttonTitle) {
                NoopHaptics.play(.pause)
                store.pause(from: from, through: until)
                dismiss()
            }
        }
        .padding(NoopSpace.l)
        .sensoryFeedback(.selection, trigger: until)
        .sensoryFeedback(.selection, trigger: from)
    }

    private func label(_ text: String) -> some View {
        Text(text.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold)).foregroundStyle(NoopHTMLColor.inkSoft)
    }
}

// MARK: - Fitness card

/// On Fitness, under the week: up to two goals, the whole card opening Goals.
struct NoopFitnessGoalsCard: View {
    var navigation: NoopNavigation
    private let store = NoopGoalsStore.shared
    @Environment(Repository.self) private var repo

    var body: some View {
        if store.goalsOn { card }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            if store.loaded {
                HStack(spacing: 12) {
                    Text("Goals")
                        .noopCardFont(.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                    Spacer(minLength: 6)
                    NoopChevron()
                }
                // A chest waiting to be opened, from Next up.
                if let next = NoopNextUp.items(store).first, next.showsOnFitness {
                    Text(NoopNextUp.line(next))
                        .noopCardFont(.sans(NoopType.caption, weight: .semibold)).foregroundStyle(NoopHTMLColor.warm)
                        .padding(.top, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                let shown = Array(store.readings.prefix(2))
                if !shown.isEmpty {
                    Divider().overlay(NoopHTMLColor.border).padding(.vertical, 12)
                    VStack(spacing: 12) {
                        ForEach(shown) { NoopGoalBar(reading: $0) }
                    }
                } else if store.loaded {
                    Divider().overlay(NoopHTMLColor.border).padding(.vertical, 12)
                    HStack(spacing: 8) {
                        Image(systemName: "target").font(.system(size: 13, weight: .semibold)).foregroundStyle(NoopHTMLColor.warm)
                        Text("Set a week, month or year goal").noopCardFont(.sans(NoopType.caption, weight: .semibold))
                            .foregroundStyle(NoopHTMLColor.inkSoft)
                    }
                }
            } else {
                HStack(spacing: 12) {
                    Circle().fill(Color.white.opacity(0.05)).frame(width: 40, height: 40)
                    RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color.white.opacity(0.05)).frame(width: 140, height: 14)
                    Spacer()
                }
                .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .noopCardGround(NoopHTMLColor.card, in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous), inset: 14)
        .noopCardRim(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous).strokeBorder(NoopHTMLColor.border, lineWidth: 0.5))
        .noopPressableCard { navigation.push(.fitnessGoals) }
        .accessibilityHint("Opens Goals")
        .task(id: repo.refreshSeq) { await refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NoopFitnessModel.changed)) { _ in Task { await refresh() } }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in Task { await refresh() } }
    }

    private func refresh() async {
        await store.refresh(repo: repo)
    }
}
#endif
