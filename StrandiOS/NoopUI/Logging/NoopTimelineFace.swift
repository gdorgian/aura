import SwiftUI
import WhoopStore
import StrandAnalytics

// MARK: - Timeline
//
// The day as it happened: a shelf for what has no time, then a rail of what does. Close entries
// gather into a cluster with their totals, empty stretches fold into one quiet row, and every entry
// edits where it sits.

/// An item's name and icon for a log row, known or the wearer's own.
enum NoopLogDisplay {
    static func item(_ id: String) -> LogItem {
        if DetoxLog.items.contains(id) {
            let slip = id == DetoxLog.slipItem
            return LogItem(id: id, name: slip ? "Slip" : "Sober", symbol: slip ? "arrow.counterclockwise" : "leaf", group: .supplements,
                           when: .day, kind: .yesNo, aliases: [], questions: [])
        }
        return LogCatalog.item(id: id) ?? LogCatalog.custom(question: String(id.dropFirst(id.hasPrefix("q:") ? 2 : 0)))
    }

    @MainActor static func value(_ row: LogEntryRow) -> String? {
        // What a Sober counter or slip is about, unless Sober is locked; the row's own figures are the counter's cost.
        if DetoxLog.items.contains(row.item) { return SoberLock.shared.hides ? nil : DetoxLog.Target(key: row.note ?? "")?.title }
        if CycleLog.isCycleItem(row.item) { return CycleLog.value(row) }
        if row.item == "mood", let a = row.amount { return MoodStore.label(for: Int(a.rounded())) }
        if row.item == FeltEnergy.item, let a = row.amount { return FeltEnergy.label(Int(a.rounded())) }
        if let start = row.start, let end = row.end, end > start { return LogTimeline.hoursMinutes(end - start) }
        guard let a = row.amount else { return nil }
        if row.unit == "kg" {
            if UnitPrefs.massSystem == .imperial {
                return String(localized: "\(UnitFormatter.kgToPounds(a).formatted(.number.precision(.fractionLength(0...1)))) lb")
            }
            return String(localized: "\(a.formatted(.number.precision(.fractionLength(0...1)))) kg")
        }
        if let unit = row.unit, unit == "ml" || unit == "mg" { return "\(Int(a.rounded())) \(unit)" }
        if row.unit == "kcal" { return "\(Int(a.rounded()).formatted()) kcal" }
        if row.unit == "reps" { return String(localized: "\(Int(a.rounded())) reps") }
        if row.unit == "s" { return Tally.holdText(Int(a.rounded())) }
        return a > 1 ? "×\(Int(a.rounded()))" : nil
    }

    /// The wearer's own note. A Sober row keeps its counter's key there.
    static func note(_ row: LogEntryRow) -> String? { DetoxLog.items.contains(row.item) ? nil : row.note }

    static func isStrength(_ w: WorkoutRow) -> Bool { CardioModality.of(sport: w.sport) == .strength }

    /// Sleep is night; training keeps the colours it has across Fitness: weights volt, every other sport Aura blue.
    static func tint(_ span: LogTimeline.Span) -> Color {
        span.kind == .sleep ? NoopHTMLColor.night : span.strength ? NoopHTMLColor.volt : NoopHTMLColor.blueLight
    }

    /// Sleep and training on a day, as the rail and the ribbon draw them.
    /// `through`: today's open end, when the day you are in runs past its midnight (`NoopCycleDay`).
    @MainActor static func spans(repo: Repository, dayStart: Int, through: Int? = nil) async -> [LogTimeline.Span] {
        let end = max(dayStart + 86_400, through ?? 0)
        let workouts = await repo.workoutRows(days: max(2, Int((Date().timeIntervalSince1970 - Double(dayStart)) / 86_400) + 2), reconcileHrCap: 0)
            .filter { $0.startTs >= dayStart && $0.startTs < end }
        // Every night the Sleep page shows, strap-computed and imported alike: `sleepSessions(from:to:)` reads the
        // imported source only, so a strap-only night never reached the day.
        let daysBack = max(2, Int((Date().timeIntervalSince1970 - Double(dayStart)) / 86_400) + 2)
        let sleeps = await repo.allSleepSessions(days: daysBack)
            .filter { $0.endTs >= dayStart && $0.endTs < end }
        return sleeps.map {
            LogTimeline.Span(id: "sleep-\($0.startTs)", kind: .sleep, title: "Sleep", symbol: "moon.zzz",
                             start: max($0.effectiveStartTs, dayStart), end: $0.endTs, began: $0.startTs,
                             stages: LogTimeline.stages(json: $0.stagesJSON))
        } + workouts.map {
            LogTimeline.Span(id: "workout-\($0.startTs)", kind: .workout, title: $0.sport.capitalized,
                             symbol: NoopFitnessCardioLive.symbol(for: $0.sport), start: $0.startTs, end: max($0.endTs, $0.startTs + 60),
                             detail: [$0.energyKcal.map { "\(Int($0)) kcal" }, $0.avgHr.map { "\($0) bpm" }]
                                .compactMap { $0 }.joined(separator: " · ").nonEmpty,
                             sport: $0.sport, strength: NoopLogDisplay.isStrength($0), strain: $0.strain)
        }
    }

    /// A time of day given in minutes past midnight.
    static func minuteClock(_ minute: Int) -> String {
        var parts = DateComponents()
        parts.hour = minute / 60
        parts.minute = minute % 60
        return (Calendar.current.date(from: parts) ?? Date()).formatted(date: .omitted, time: .shortened)
    }

    static func clock(_ ts: Int) -> String {
        Date(timeIntervalSince1970: TimeInterval(ts)).formatted(date: .omitted, time: .shortened)
    }

    @MainActor static func spoken(_ row: LogEntryRow) -> String {
        [name(row), row.start.map(clock), value(row)].compactMap { $0 }.joined(separator: ", ")
    }

    /// What a row is called: a food by its own name, anything else by its item.
    static func name(_ row: LogEntryRow) -> String {
        row.item == FoodLog.item ? (row.note ?? item(row.item).name) : item(row.item).name
    }
}

struct NoopTimelineFace: View {
    let day: String
    let isToday: Bool
    /// Tell the screen the log changed.
    let changed: () -> Void
    let showToast: (String, @escaping () async -> Void) -> Void

    @Environment(Repository.self) private var repo
    @Environment(ProfileStore.self) private var profile
    @Environment(AppModel.self) private var app
    @State private var editingNight: NoopRestRecord.EditTarget?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.noopRecipe) private var recipe
    var navigation: NoopNavigation
    /// 0 with the day open, 1 resting as one line over the week (`NoopDayBoard`).
    var peek: CGFloat = 0
    /// Brings the day up from its resting line.
    var openDay: () -> Void = {}
    private let planner = NoopPlanStore.shared
    @State private var rows: [LogEntryRow] = []
    @State private var spans: [LogTimeline.Span] = []
    @State private var loaded = false
    @State private var editing: String?
    /// A food opens its own sheet, with everything it held.
    @State private var editingFood: NoopFoodEdit?
    /// A period day or cycle symptom opens the cycle log for its day.
    @State private var cycleLogOpen = false
    /// The plan open in its sheet.
    @State private var planOpen: NoopPlan?
    /// Bumped to bring now into view.
    @State private var showNow = 0
    @State private var selecting = false
    @State private var selected: Set<String> = []
    @State private var copying: [LogEntryRow] = []
    @State private var logAt: NoopLogMoment?
    /// The item whose stats are open.
    @State private var habit: LogItem?
    /// A finger on the ribbon.
    /// What the rings over the day read.
    @State private var pins = NoopDayPinValues()
    /// Each logged food's nutrients, by its row id, for the meal cards.
    @State private var foods: [String: FoodLogRow] = [:]
    /// Logged food in the last week: only then does the day offer meals and the kitchen mark.
    @State private var eats = false
    /// Food tracking off: no food rows, meals, meal offer or food rings on the day.
    @AppStorage(NoopFood.key) private var foodOn = true
    /// Water tracking off: no water rows on the day. They stay stored.
    @AppStorage(NoopHydration.key) private var waterOn = true
    @State private var usualRoutine: (bedtime: Int, wake: Int)?
    /// The usual one, with tonight's bedtime when an alarm sets it.
    @State private var routine: (bedtime: Int, wake: Int)?
    /// The alarm that sets it.
    @State private var bedAlarm: Date?
    @State private var kcalLeft: Double?
    @State private var addingFood = false
    @State private var sleepScores: [String: Double]?

    private var dayStart: Int { Int((Repository.dayKeyDate(day) ?? Date()).timeIntervalSince1970) }
    /// Today runs to now when the day you are in has passed its midnight (`NoopCycleDay`).
    private var shelf: [LogEntryRow] { LogTimeline.shelf(rows) }
    /// Plans on this day; one ticked into an entry shows as that entry.
    private var dayPlans: [NoopPlan] {
        planner.plans(on: day).filter { !($0.isDone(on: day) && $0.logged[day].map { id in rows.contains { $0.id == id } } == true) }
    }
    private var shelfPlans: [NoopPlan] { dayPlans.filter { $0.minute == nil } }
    /// Now, for the rail. DEBUG `--noop-timeline-now 1050` pins it to that minute of the day (17:30), for previews.
    private var nowTs: Int {
        #if DEBUG
        if let i = CommandLine.arguments.firstIndex(of: "--noop-timeline-now"), i + 1 < CommandLine.arguments.count,
           let minute = Int(CommandLine.arguments[i + 1]) { return dayStart + minute * 60 }
        #endif
        return Int(Date().timeIntervalSince1970)
    }
    private var nodes: [LogTimeline.Node] {
        LogTimeline.nodes(rows: rows, spans: spans, now: isToday ? nowTs : nil, dayStart: dayStart,
                          plans: dayPlans.compactMap { p in p.start(on: day).map { (id: p.id.uuidString, start: $0, end: p.end(on: day) ?? $0) } },
                          ahead: isToday ? routine.map { LogTimeline.ahead(bedtime: $0.bedtime, dayStart: dayStart,
                                                                             now: nowTs, eats: eats, windowEnd: windowEnd($0.bedtime),
                                                                             windowMinutes: NutritionGoals.load().windowMinutes) } ?? [] : [])
    }
    /// Later today, or any day ahead: a tap plans instead of logging.
    private func plans(at start: Int?) -> Bool {
        if day > NoopCycleDay.today(repo) { return true }
        guard isToday, let start else { return false }
        return start > Int(Date().timeIntervalSince1970) + 60
    }

    var body: some View {
        VStack(spacing: 0) {
            // Open, the wearer's rings; resting, the one line that matters now. They trade places as it moves.
            ZStack(alignment: .top) {
                NoopDayPinsRow(values: pins, open: openPin)
                    .opacity(Double(max(0, 1 - peek * 2)))
                    .allowsHitTesting(peek < 0.5)
                peekLine
                    .padding(.horizontal, NoopSpace.l)
                    .opacity(Double(max(0, peek * 2 - 1)))
                    .allowsHitTesting(peek > 0.5)
            }
            .padding(.bottom, NoopSpace.xs)
            // A split window (the iPhone Duo open): over the timeline after the fold, not centred on the crease.
            .modifier(NoopSecondPaneColumn(on: true))
            NoopScreen(bottomInset: selecting ? 190 : 120, topInset: 8) {
                ScrollViewReader { proxy in
                    rail
                        .onChange(of: editing) { _, id in
                            // The card opens under its row; bring it up where the thumb can reach it.
                            guard let id else { return }
                            Task {
                                try? await Task.sleep(for: .milliseconds(60))
                                noopWithAnimation(NoopMotion.settle) { proxy.scrollTo("row-\(id)", anchor: .top) }
                            }
                        }
                        .onChange(of: showNow) { _, _ in
                            Task {
                                try? await Task.sleep(for: .milliseconds(80))
                                noopWithAnimation(NoopMotion.settle) { proxy.scrollTo("now", anchor: .center) }
                            }
                        }
                }
            }
            // Resting, the day is one line; the rest of it waits under the fold.
            .opacity(Double(max(0, 1 - peek * 2.2)))
            .allowsHitTesting(peek < 0.5)
        }
        .preference(key: NoopTimelineBarKey.self, value: selecting ? selectionBar : nil)
        .task(id: "\(day)|\(foodOn)|\(waterOn)") {
            await reload()
            if isToday { showNow += 1 }
        }
        // Logged anywhere else (Biscuit's sheet, a tile, a workout, a sync): the day shows it at once.
        .onChange(of: "\(repo.refreshSeq)|\(repo.hydrationSeq)|\(navigation.logRevision)|\(navigation.journalRevision)|\(navigation.workoutRevision)") { _, _ in
            Task { await reload() }
        }
        .sheet(item: $logAt) { moment in
            // Every hour's + opens the one Add sheet: now or earlier it logs at that hour, a later
            // hour plans what is picked.
            NoopFitnessAddSheet(navigation: navigation, hour: moment.start.map { Date(timeIntervalSince1970: TimeInterval($0)) },
                                plan: moment.plan ? { item, title in plan(item, title: title, at: moment.start) } : nil)
                .onDisappear { Task { await reload() } }
                .noopSheet()
        }
        .sheet(item: $planOpen) { plan in
            NoopPlanSheet(plan: plan, day: day) { next in
                planner.upsert(next)
                NoopHaptics.play(.save)
                if plan.repeats == .once, next.day != plan.day {
                    showToast(movedText(plan.title.noopLocalized, to: next.day)) { planner.upsert(plan) }
                }
            } saveDay: { next in
                guard let changed = planner.change(plan.id, on: day, to: next) else { return }
                NoopHaptics.play(.save)
                showToast(String(localized: "Changed this day only")) {
                    planner.remove(changed.id)
                    planner.upsert(plan)
                }
            } skip: {
                planner.skip(plan.id, on: day)
                NoopHaptics.play(.remove)
            } delete: {
                planner.remove(plan.id)
                NoopHaptics.play(.remove)
                showToast(String(localized: "\(plan.title) removed")) { planner.upsert(plan) }
            }
            .noopSheet()
        }
        .sheet(isPresented: $addingFood) {
            NoopFoodAISheet(day: day, onDone: { Task { await after() } })
                .environment(repo)
                .noopSheet()
        }
        .sheet(item: $editingFood) { edit in
            NoopFoodAISheet(day: day, onDone: { Task { await after() } }, editingEntry: (edit.entry, edit.food))
                .environment(repo)
                .noopSheet()
        }
        .sheet(isPresented: $cycleLogOpen) {
            NoopCycleLogSheet(day: day) { Task { await after() } }
                .environment(repo)
                .noopSheet()
        }
        .sheet(item: $editingNight, onDismiss: { Task { await reload() } }) { edit in
            NoopSleepEditSheet(edit: edit).noopSheet()
        }
        .sheet(isPresented: Binding(get: { !copying.isEmpty }, set: { if !$0 { copying = [] } })) {
            NoopCopyToDaysSheet(count: copying.count) { days in
                let rows = copying
                Task {
                    for d in days { for r in rows { await repo.copyLogEntry(r, to: d, start: moved(r, to: d)) } }
                    NoopHaptics.play(.save)
                    endSelecting()
                    await after()
                }
            }
            .noopSheet()
        }
    }

    // MARK: Data

    private func reload() async {
        await planner.logTicked(on: day, repo: repo)
        let fresh = await repo.logEntries(day: day).filter { (foodOn || $0.item != FoodLog.item) && (waterOn || $0.item != "water") }
        noopWithAnimation(NoopMotion.settle) { rows = fresh }
        spans = await NoopLogDisplay.spans(repo: repo, dayStart: dayStart,
                                           through: isToday ? Int(Date().timeIntervalSince1970) : nil)
        var food = await repo.foodDay(day)
        #if DEBUG
        // `--noop-timeline-sample`: a morning run and three meals, in memory only (meal-card previews).
        if CommandLine.arguments.contains("--noop-timeline-sample") {
            func add(_ id: String, _ name: String, _ minute: Int, _ kcal: Double, _ p: Double, _ c: Double, _ f: Double) {
                let entry = LogEntryRow(id: "sample-\(id)", deviceId: LogBook.deviceId, item: FoodLog.item, day: day,
                                        start: dayStart + minute * 60, amount: kcal, unit: "kcal", source: "sheet", note: name, createdAt: 0)
                food.foods.append((entry, FoodLogRow(id: entry.id, deviceId: LogBook.deviceId, name: name, brand: nil, serving: nil,
                                                     servings: 1, grams: nil, source: "manual", barcode: nil, foodId: nil,
                                                     nutrients: Nutrients([.energy: kcal, .protein: p, .carbs: c, .fat: f]), createdAt: 0)))
                rows.append(entry)
            }
            add("1", "Greek yogurt", 8 * 60 + 10, 180, 17, 8, 5)
            add("2", "Oats", 8 * 60 + 12, 150, 5, 27, 3)
            add("3", "Blueberries", 8 * 60 + 14, 40, 1, 10, 0)
            add("4", "Salmon rice bowl", 13 * 60 + 5, 610, 38, 62, 21)
            add("5", "Apple", 16 * 60 + 20, 95, 0, 25, 0)
            add("6", "Almonds", 16 * 60 + 22, 170, 6, 6, 15)
            spans.append(LogTimeline.Span(id: "sample-run", kind: .workout, title: "Running", symbol: "figure.run",
                                          start: dayStart + 7 * 3600, end: dayStart + 7 * 3600 + 40 * 60,
                                          detail: "412 kcal", sport: "running"))
            spans.sort { $0.start < $1.start }
        }
        #endif
        foods = Dictionary(food.foods.map { ($0.entry.id, $0.food) }, uniquingKeysWith: { a, _ in a })
        let weekAgo = Repository.localDayKey((Repository.dayKeyDate(day) ?? Date()).addingTimeInterval(-6 * 86_400))
        let week = food.isEmpty ? await repo.foodDays(from: weekAgo, to: day) : [:]
        eats = foodOn && (!food.isEmpty || !week.isEmpty)
        var targets = NutritionNow.targets(repo: repo, profile: profile, day: day, goals: NutritionGoals.load(),
                                           maintenance: await NutritionNow.maintenance(repo: repo)).targets
        targets.water = await repo.hydrationNeed(day: day, sex: profile.sex)
        if isToday {
            if usualRoutine == nil { usualRoutine = await repo.usualRoutine() }
            bedAlarm = TonightBed.byAlarm()?.alarm
            routine = usualRoutine.map { (TonightBed.alarmMinute() ?? $0.bedtime, $0.wake) }
            kcalLeft = eats ? targets.calories - food.kcal : nil
        }
        if sleepScores == nil { sleepScores = await NoopRestRecord.sleepScores(repo) }
        let quality = FoodQuality.score(foods: food.foods.map(\.food), targets: targets)
        pins = NoopDayPinValues(metric: repo.days.first { $0.day == day }, sleepScore: sleepScores?[day],
                                eaten: food.total, targets: targets, score: quality.score,
                                scoreWord: quality.band.map { band in
                                    switch band {
                                    case .optimal: String(localized: "optimal")
                                    case .fair: String(localized: "fair")
                                    case .low: String(localized: "low")
                                    }
                                } ?? "",
                                waterMl: await repo.hydrationCountedTotal(day: day))
        loaded = true
    }

    private func after() async {
        await reload()
        changed()
    }

    private func movedText(_ name: String, to day: String) -> String {
        let date = NoopCycleDay.date(day)?.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()) ?? day
        return String(localized: "\(name) moved to \(date)")
    }

    /// A copy keeps its time of day on the day it lands.
    private func moved(_ row: LogEntryRow, to target: String) -> Int? {
        guard let start = row.start, let date = Repository.dayKeyDate(target) else { return nil }
        return Int(date.timeIntervalSince1970) + (start - dayStart)
    }

    private func copy(_ row: LogEntryRow, to target: String, now: Bool = false) {
        // Whatever the card holds is about to be out of date.
        noopWithAnimation(NoopMotion.settle) { editing = nil }
        Task {
            await repo.copyLogEntry(row, to: target, start: now ? Int(Date().timeIntervalSince1970) : moved(row, to: target))
            NoopHaptics.play(.save)
            await after()
        }
    }

    private func delete(_ rows: [LogEntryRow]) {
        // The rows leave at once; the store write follows.
        let shown = self.rows
        let ids = Set(rows.map(\.id))
        noopWithAnimation(NoopMotion.settle) { editing = nil; self.rows.removeAll { ids.contains($0.id) } }
        Task {
            // A food's details go with its row: kept here, so Undo returns the food with its nutrients and the
            // water in them, not a bare row.
            var foods: [String: FoodLogRow] = [:]
            for r in rows where r.item == FoodLog.item { foods[r.id] = await repo.food(for: r) }
            // Every other row is kept as it was, with its water or intake, so Undo returns the same record.
            let kept = Dictionary(rows.map { ($0.id, repo.deletedLogEntry($0)) }, uniquingKeysWith: { a, _ in a })
            var gone: [LogEntryRow] = []
            for r in rows where await repo.deleteLogEntry(r) { gone.append(r) }
            // A row the store did not delete (one from Apple Health, say) comes back where it was.
            if gone.count < rows.count {
                let removed = Set(gone.map(\.id))
                noopWithAnimation(NoopMotion.settle) { self.rows = shown.filter { !removed.contains($0.id) } }
            }
            guard !gone.isEmpty else { return }
            NoopHaptics.play(.remove)
            endSelecting()
            await after()
            showToast(gone.count == 1 ? String(localized: "\(gone[0].item == FoodLog.item ? (gone[0].note ?? String(localized: "Food")) : NoopLogDisplay.item(gone[0].item).name) removed") : String(localized: "\(gone.count) removed")) {
                for r in gone {
                    if let food = foods[r.id] { await repo.updateFood(r, food: food); continue }
                    if let row = kept[r.id] { await repo.restoreLogEntry(row) }
                }
                await after()
            }
        }
    }

    private func endSelecting() {
        noopWithAnimation(NoopMotion.swap) { selecting = false; selected = [] }
    }

    // MARK: The resting line

    /// One thing, the one that matters now: what is running, else what is next, else what was last, else
    /// how the day went. Ticking a plan works from here too.
    private enum Glance {
        case entry(LogEntryRow, label: String)
        case plan(NoopPlan, label: String)
        case summary(String)
    }

    private var glance: Glance {
        let now = Int(Date().timeIntervalSince1970)
        let timed = rows.filter { $0.start != nil && $0.answer != false && !LogCatalog.automatic.contains($0.item) }
        let open = dayPlans.filter { !$0.isDone(on: day) && $0.start(on: day) != nil }
        if isToday {
            if let running = timed.first(where: { ($0.start ?? 0) <= now && ($0.end ?? 0) > now }), let end = running.end {
                return .entry(running, label: String(localized: "Now · \(LogTimeline.hoursMinutes(end - now)) left"))
            }
            if let running = open.first(where: { ($0.start(on: day) ?? 0) <= now && ($0.end(on: day) ?? 0) > now }) {
                return .plan(running, label: String(localized: "Now"))
            }
            if let next = open.filter({ ($0.start(on: day) ?? 0) > now }).min(by: { ($0.start(on: day) ?? 0) < ($1.start(on: day) ?? 0) }),
               let at = next.start(on: day) {
                return .plan(next, label: String(localized: "Next · \(NoopLogDisplay.clock(at))"))
            }
            if let last = timed.filter({ ($0.start ?? 0) <= now }).max(by: { ($0.start ?? 0) < ($1.start ?? 0) }), let at = last.start {
                return .entry(last, label: String(localized: "Last · \(NoopLogDisplay.clock(at))"))
            }
            return .summary(String(localized: "Nothing yet today"))
        }
        if day > NoopCycleDay.today(repo) {
            if let first = open.first, let at = first.start(on: day) {
                return .plan(first, label: open.count > 1 ? String(localized: "First of \(open.count) · \(NoopLogDisplay.clock(at))")
                                                          : NoopLogDisplay.clock(at))
            }
            return .summary(String(localized: "Nothing planned"))
        }
        let line = LogTimeline.headline(rows: rows, spans: spans)
        return .summary(line.isEmpty ? String(localized: "Nothing logged") : line)
    }

    private var peekLine: some View {
        HStack(spacing: 12) {
            switch glance {
            case .entry(let row, let label):
                let item = NoopLogDisplay.item(row.item)
                NoopTimelineIcon(kind: item.timelineIcon, source: row.source, side: 36)
                glanceText(label, item.name, tint: item.tint)
            case .plan(let plan, let label):
                let item = plan.display
                NoopTimelineIcon(kind: item.timelineIcon, side: 36, dimmed: true)
                glanceText(label, plan.title, tint: item.tint)
                Spacer(minLength: 0)
                NoopPlanCheck(done: plan.isDone(on: day), tint: item.tint) { toggleDone(plan) }
            case .summary(let line):
                Image(systemName: "calendar.day.timeline.left")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.copy)
                    .frame(width: 36, height: 36)
                    .background(Color.white.opacity(0.07), in: Circle())
                Text(line.noopLocalized)
                    .font(NoopHTMLFont.sans(NoopType.subhead, weight: .medium))
                    .foregroundStyle(NoopHTMLColor.inkSoft)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    // Before the first read every summary is an empty one, so it waits for the read.
                    .opacity(loaded ? 1 : 0)
                    .accessibilityHidden(!loaded)
            }
            if case .plan = glance {} else {
                Spacer(minLength: 0)
                Image(systemName: "chevron.up")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(NoopQuietInk())
            }
        }
        .frame(height: 56)
        .contentShape(Rectangle())
        .onTapGesture(perform: openDay)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Shows the whole day")
    }

    private func glanceText(_ label: String, _ title: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label)
                .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold))
                .foregroundStyle(tint)
                .monospacedDigit()
            Text(title.noopLocalized)
                .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                .foregroundStyle(NoopHTMLColor.ink)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }

    // MARK: Plans

    private func plan(_ item: LogItem?, title: String, at start: Int?) {
        let minute = start.map { max(0, min(1439, ($0 - dayStart) / 60)) }
        let lasting = item.flatMap { LogCatalog.options(for: $0.id).compactMap(\.minutes).first }
        let fresh = NoopPlan(title: title, item: item?.id, symbol: item?.symbol, day: day, minute: minute,
                             length: lasting ?? (item == nil || item.map(NoopLogActivity.isActivity) == true ? 30 : nil),
                             alerts: minute == nil ? [] : [0])
        planner.upsert(fresh)
        NoopPlanAlerts.askIfNeeded()
        NoopHaptics.play(.add)
        logAt = nil
        // Its sheet follows the picker's, once that one has gone.
        NoopSheetExit.then { planOpen = fresh }
    }

    private func planRow(_ plan: NoopPlan) -> some View {
        NoopPlanRow(plan: plan, day: day, editing: planOpen?.id == plan.id, toggle: { toggleDone(plan) }) { planOpen = plan }
    }

    /// Ticked: the ring fills, and a plan that names something to log becomes that entry. Unticked, it goes back.
    private func toggleDone(_ plan: NoopPlan) {
        if plan.isDone(on: day) {
            let entry = plan.logged[day].flatMap { id in rows.first { $0.id == id } }
            planner.setDone(plan.id, on: day, false)
            Task {
                if let entry { await repo.deleteLogEntry(entry) }
                await after()
            }
            return
        }
        // The ring fills at once. The reload writes the entry (`NoopPlanStore.logTicked`), as for a plan ticked from a notice,
        // and keeps trying on later reloads if that write fails.
        noopWithAnimation(NoopMotion.settle) { planner.setDone(plan.id, on: day, true) }
        Task {
            await after()
            showToast(String(localized: "\(plan.title) done")) {
                let current = planner.plans.first { $0.id == plan.id }
                if let id = current?.logged[day], let row = await repo.logEntries(day: day).first(where: { $0.id == id }) {
                    await repo.deleteLogEntry(row)
                }
                planner.setDone(plan.id, on: day, false)
                await after()
            }
        }
    }

    // MARK: Rail

    private var rail: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !shelf.isEmpty || !shelfPlans.isEmpty { shelfRow }
            if let id = editing, let row = shelf.first(where: { $0.id == id }) {
                editCard(row).padding(.bottom, NoopSpace.s)
            }

            if isToday, loaded, NoopWaking.night(spans) == nil { wakingRow(nil, at: nil) }

            ForEach(nodes) { node in
                nodeView(node)
                    .id(node.id)
                    .transition(.opacity)
            }
        }
        // Ticked from its notice while the day is open: the entry it wrote shows.
        .onChange(of: planner.plans.map { $0.logged[day] }) { _, _ in Task { await reload() } }
        .sheet(item: $habit) { NoopHabitSheet(item: $0).noopSheet() }
    }

    private var shelfRow: some View {
        timed("Any") {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(shelfPlans) { plan in
                        NoopPlanChip(plan: plan, day: day, toggle: { toggleDone(plan) }) { planOpen = plan }
                    }
                    ForEach(shelf) { row in
                        let item = NoopLogDisplay.item(row.item)
                        Button { noopWithAnimation(NoopMotion.settle) { editing = editing == row.id ? nil : row.id } } label: {
                            HStack(spacing: 5) {
                                NoopLogIcon(item: item, lit: true, size: 12).frame(width: 16, height: 16)
                                Text(NoopLogDisplay.value(row).map { "\(item.name) \($0)" } ?? item.name)
                                    .font(NoopHTMLFont.sans(NoopType.caption, weight: .medium))
                                    .foregroundStyle(NoopHTMLColor.ink)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 11)
                            .frame(height: 36)
                            .background(editing == row.id ? AnyShapeStyle(item.tint.opacity(0.26)) : AnyShapeStyle(NoopThemeFill()), in: Capsule())
                        }
                        .buttonStyle(NoopPlainHitStyle())
                        .contextMenu { menu(for: row) }
                        .accessibilityLabel(NoopLogDisplay.spoken(row))
                    }
                }
            }
            .scrollClipDisabled()
            .padding(.bottom, NoopSpace.s)
        }
    }

    @ViewBuilder private func nodeView(_ node: LogTimeline.Node) -> some View {
        switch node {
        case .entry(let row):
            entryRow(row)
        case .cluster(let group):
            clusterRow(group)
        case .meal(let group):
            mealRow(group)
        case .span(let span):
            spanRow(span)
            if span.kind == .workout { recoveryRow(span) }
            if span == NoopWaking.night(spans), let night = NoopWaking(span) { wakingRow(night, at: span.end) }
        case .plan(let id, _, _):
            if let plan = dayPlans.first(where: { $0.id.uuidString == id }) { planRow(plan) }
        case .hour(let ts):
            hourRow(ts)
        case .now(let t):
            nowRow(t)
        case .ahead(let kind, let t):
            aheadRow(kind, t)
        }
    }

    /// The theme's card for the morning, under its night; before there is one, at the head of today.
    @ViewBuilder private func wakingRow(_ night: NoopWaking?, at end: Int?) -> some View {
        if let recipe = NoopHeroFamily.current.recipe, NoopThemeCards.shows(NoopWakingCard.section) {
            let row = repo.days.last { $0.day == day }, recovery = row?.recovery, learned = repo.chargeBaselines?.hrv.nValid
            let gap = isToday ? RecoveryScorer.gap(hasRecovery: recovery != nil, nightRecorded: row?.totalSleepMin != nil, nightHasHrv: row?.avgHrv != nil,
                                                   calibrationNights: learned.flatMap { $0 < Baselines.minNightsSeed ? $0 : nil }) : nil
            timed(end.map(Self.shortClock) ?? "") {
                NoopScoreReasonsReader(day: day, recovery: recovery, gap: gap) { reasons in
                    NoopWakingCard(night: night, recovery: recovery, reasons: reasons) {
                        NoopHaptics.play(.tick)
                        let date = Date(timeIntervalSince1970: TimeInterval(dayStart))
                        navigation.scoreDayOffset = isToday ? 0 : max(0, Calendar.current.dateComponents([.day], from: date, to: Calendar.current.startOfDay(for: Date())).day ?? 0)
                        navigation.push(.recovery)
                    }
                }
                .noopKit(recipe, .night)
                .padding(.bottom, 8)
            }
        }
    }

    /// The left column says when, and a hairline runs on to the next thing.
    private func timed<Content: View>(_ time: String, tint: Color = NoopHTMLColor.faint, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(spacing: 5) {
                Text(time.noopLocalized)
                    .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .medium))
                    .foregroundStyle(tint)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .padding(.top, 2)
                Rectangle().fill(Color.white.opacity(0.09)).frame(width: 1).frame(maxHeight: .infinity)
            }
            .frame(width: 44)
            content().frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private static func shortClock(_ ts: Int) -> String {
        Date(timeIntervalSince1970: TimeInterval(ts)).formatted(.dateTime.hour(.defaultDigits(amPM: .abbreviated)).minute())
    }

    private static func hourLabel(_ ts: Int) -> String {
        Date(timeIntervalSince1970: TimeInterval(ts)).formatted(.dateTime.hour(.defaultDigits(amPM: .abbreviated)))
    }

    @ViewBuilder private func entryRow(_ row: LogEntryRow, repeats: Int = 1) -> some View {
        // A stopped Sober counter lasts weeks: it is one moment here, the day it began.
        if let start = row.start, let end = row.end, end > start, row.item != DetoxLog.item {
            lastingRow(row, start: start, end: end)
        } else {
            momentRow(row, repeats: repeats)
        }
    }

    /// Something that lasts: as tall as the time it took, its clock from start to end down the side.
    @ViewBuilder private func lastingRow(_ row: LogEntryRow, start: Int, end: Int) -> some View {
        let item = NoopLogDisplay.item(row.item)
        let isEditing = editing == row.id
        let on = selected.contains(row.id)
        let height = NoopLasting.height(seconds: end - start)
        HStack(alignment: .top, spacing: 10) {
            VStack(spacing: 5) {
                Text(Self.shortClock(start))
                    .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .medium))
                    .foregroundStyle(NoopQuietInk())
                    .padding(.top, 2)
                Rectangle().fill(Color.white.opacity(0.09)).frame(width: 1).frame(maxHeight: .infinity)
                Text(Self.shortClock(end))
                    .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .medium))
                    .foregroundStyle(NoopQuietInk())
                    .padding(.bottom, 10)
            }
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(width: 44, height: height + 8)
            HStack(alignment: .top, spacing: 12) {
                if selecting {
                    Image(systemName: on ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 20))
                        .foregroundStyle(on ? AnyShapeStyle(NoopHTMLColor.blue) : AnyShapeStyle(NoopQuietInk(.muted)))
                        .frame(height: 36)
                }
                NoopLastingStem(item: item, source: row.source, start: start, end: end, live: isToday)
                VStack(alignment: .leading, spacing: 1) {
                    Text(LogTimeline.hoursMinutes(end - start))
                        .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.ink)
                        .monospacedDigit()
                    Text(([item.name] + [row.note].compactMap { $0 }).joined(separator: " · ").noopLocalized)
                        .font(NoopHTMLFont.sans(NoopType.caption))
                        .foregroundStyle(NoopHTMLColor.copy)
                    if height > NoopSlotPill.height + 20 {
                        Text("\(NoopLogDisplay.clock(start)) – \(NoopLogDisplay.clock(end))")
                            .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .medium))
                            .foregroundStyle(NoopQuietInk())
                            .monospacedDigit()
                            .padding(.top, 3)
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.top, 2)
                Spacer(minLength: 0)
                if isToday { NoopLastingLeft(start: start, end: end, tint: item.tint) }
            }
            .padding(.leading, 9).padding(.trailing, 14).padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: height, maxHeight: height, alignment: .topLeading)
            .background {
                RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous)
                    .fill(NoopThemeFill())
                    .overlay(RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous)
                        .fill(Color.white.opacity(isEditing ? 0.05 : 0)))
            }
            .contentShape(RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous))
            .onTapGesture {
                if selecting {
                    if on { selected.remove(row.id) } else { selected.insert(row.id) }
                } else {
                    noopWithAnimation(NoopMotion.settle) { editing = isEditing ? nil : row.id }
                }
            }
            .contextMenu { menu(for: row) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(item.name), \(NoopLogDisplay.clock(start)) to \(NoopLogDisplay.clock(end)), \(LogTimeline.hoursMinutes(end - start))")
            .accessibilityAddTraits(.isButton)
            .accessibilityAddTraits(on ? .isSelected : [])
            .modifier(NoopTimelineSwipeDelete(enabled: !selecting && row.source != LogBook.Source.health.rawValue) { delete([row]) })
            .padding(.bottom, 8)
        }
        .id("row-\(row.id)")
        if isEditing { editCard(row).padding(.bottom, NoopSpace.s) }
    }

    /// `showsTime` is off for a food under its meal's totals line, which carries the time.
    @ViewBuilder private func momentRow(_ row: LogEntryRow, repeats: Int, showsTime: Bool = true) -> some View {
        let item = NoopLogDisplay.item(row.item)
        let isEditing = editing == row.id
        let on = selected.contains(row.id)
        timed(showsTime ? (row.start.map(Self.shortClock) ?? "") : "") {
            HStack(spacing: 12) {
                if selecting {
                    Image(systemName: on ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 20))
                        .foregroundStyle(on ? AnyShapeStyle(NoopHTMLColor.blue) : AnyShapeStyle(NoopQuietInk(.muted)))
                }
                NoopTimelineIcon(kind: row.item == FoodLog.item ? .food(row.note ?? "")
                                    : item.timelineIcon,
                                 source: row.source, photoID: foods[row.id]?.foodId)
                // As on the Today pills: the figure first when there is one, its name under it.
                let value = NoopLogDisplay.value(row)
                VStack(alignment: .leading, spacing: 1) {
                    // A food reads by its own name, what it came to under it.
                    let isFood = row.item == FoodLog.item
                    Text(isFood ? (row.note ?? item.name) : (value ?? item.name).noopLocalized)
                        .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.ink)
                        .monospacedDigit()
                    let under = isFood ? ""
                        : [value == nil ? nil : item.name, NoopLogDisplay.note(row)].compactMap { $0 }.joined(separator: " · ")
                    if isFood {
                        NoopMacroLine(kcal: row.amount ?? 0, nutrients: foods[row.id]?.nutrients)
                    } else if !under.isEmpty {
                        Text(under.noopLocalized)
                            .font(NoopHTMLFont.sans(NoopType.caption))
                            .foregroundStyle(NoopHTMLColor.copy)
                    }
                }
                .lineLimit(1).minimumScaleFactor(0.85)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, alignment: .leading)
                if repeats > 1 {
                    Text("×\(repeats)")
                        .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.inkSoft)
                        .monospacedDigit()
                        .contentTransition(.numericText(value: Double(repeats)))
                }
                if !selecting { NoopRowChevron() }
            }
            .noopTimelineCard(raised: isEditing)
            .contentShape(Rectangle())
            .onTapGesture {
                if row.item == DetoxLog.item {
                    // A counter is changed, ended and deleted on its own page.
                    if !selecting { navigation.openSober(row.id) }
                } else if selecting {
                    if on { selected.remove(row.id) } else { selected.insert(row.id) }
                } else if row.item == FoodLog.item {
                    Task { if let food = await repo.food(for: row) { editingFood = NoopFoodEdit(entry: row, food: food) } }
                } else if CycleLog.isCycleItem(row.item), row.source != LogBook.Source.health.rawValue {
                    cycleLogOpen = true
                } else {
                    noopWithAnimation(NoopMotion.settle) { editing = isEditing ? nil : row.id }
                }
            }
            .contextMenu { menu(for: row) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(NoopLogDisplay.spoken(row) + (repeats > 1 ? String(localized: ", \(repeats) times") : ""))
            .accessibilityAddTraits(.isButton)
            .accessibilityAddTraits(on ? .isSelected : [])
            .modifier(NoopTimelineSwipeDelete(enabled: !selecting && row.item != DetoxLog.item && row.source != LogBook.Source.health.rawValue) { delete([row]) })
            .padding(.bottom, 8)
        }
        .id("row-\(row.id)")
        // Full width: the time wheel needs more room than the column gives.
        if isEditing { editCard(row).padding(.bottom, NoopSpace.s) }
    }

    /// Close entries stay separate cards, with what they came to on top. Nothing to open.
    @ViewBuilder private func clusterRow(_ group: [LogEntryRow]) -> some View {
        let totals = LogTimeline.totals(group)
        let stacks = LogTimeline.stacks(group)
        // One stack already says it all on its card.
        if stacks.count > 1 { clusterTotals(group, totals) }
        ForEach(stacks, id: \.last?.id) { stack in
            if let latest = stack.last { entryRow(latest, repeats: stack.count) }
        }
    }

    private func clusterTotals(_ group: [LogEntryRow], _ totals: [LogTimeline.Total]) -> some View {
        timed("") {
            HStack(spacing: 12) {
                Spacer(minLength: 0)
                ForEach(totals.prefix(4), id: \.item) { total in
                    let item = NoopLogDisplay.item(total.item)
                    HStack(spacing: 4) {
                        Image(systemName: item.symbol).symbolVariant(.fill)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(item.tint)
                        Text((total.value ?? item.name).noopLocalized)
                            .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .medium))
                            .foregroundStyle(NoopHTMLColor.copy)
                            .monospacedDigit()
                            .lineLimit(1).minimumScaleFactor(0.85)
                    }
                }
            }
            .frame(height: 22)
            .padding(.bottom, 6)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(LogTimeline.summary(group) { NoopLogDisplay.item($0).name })
        }
    }

    private static func stageColor(_ stage: String) -> Color {
        // A theme's stages have one colour on every page.
        if let stages = NoopHeroFamily.current.recipe?.stages {
            return Color(hex: stage == "deep" ? stages.deep : stage == "rem" ? stages.rem : stage == "light" ? stages.light : stages.awake)
        }
        return switch stage {
        case "deep": Color(hex: 0x4F5FD0)
        case "rem": Color(hex: 0xB28DF0)
        case "light": Color(hex: 0x8B99D6)
        default: NoopHTMLColor.warm
        }
    }

    private func spanRow(_ span: LogTimeline.Span) -> some View {
        let tint = NoopLogDisplay.tint(span)
        let ground = recipe?.style.pill, pill = ground == nil ? nil : NoopTimelinePill.Value.of(span, scale: noopEffortScale)
        return timed(Self.shortClock(span.began ?? span.start)) {
            HStack(spacing: 10) {
                NoopTimelineIcon(kind: .symbol(span.sport.map { NoopFitnessCardioLive.symbol(for: span.strength ? NoopSportIcon.strength : $0) }
                                               ?? span.symbol, tint))
                VStack(alignment: .leading, spacing: 1) {
                    Text(LogTimeline.hoursMinutes(span.duration))
                        .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.ink)
                        .monospacedDigit()
                    Text(([span.title.noopLocalized] + (pill == nil ? [] : [span.detail?.noopLocalized])).compactMap { $0 }.joined(separator: " · "))
                        .font(NoopHTMLFont.sans(NoopType.caption))
                        .foregroundStyle(NoopHTMLColor.copy)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .layoutPriority(1)
                Spacer(minLength: 0)
                if let pill, let ground {
                    NoopTimelinePill(value: pill, ground: ground)
                } else if span.stages.count > 1, let first = span.stages.first?.start, let last = span.stages.last?.end, last > first {
                    GeometryReader { proxy in
                        HStack(spacing: 1) {
                            ForEach(span.stages, id: \.start) { stage in
                                Self.stageColor(stage.stage)
                                    .frame(width: max(1, (proxy.size.width - CGFloat(span.stages.count)) * CGFloat(stage.end - stage.start) / CGFloat(last - first)))
                            }
                        }
                    }
                    .frame(width: 96, height: 6)
                    .clipShape(Capsule())
                    .accessibilityHidden(true)
                } else if let detail = span.detail {
                    Text(detail.noopLocalized)
                        .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .medium))
                        .foregroundStyle(NoopHTMLColor.copy)
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
                NoopRowChevron()
            }
            .noopTimelineCard()
            .noopShellZoomSource("\(span.kind == .workout ? "session" : "span")-\(span.start)")
            // Training opens its session over the day, as it opens from Fitness; a night opens Sleep on it.
            .noopPressableCard { if !selecting { open(span) } }
            .contextMenu {
                if span.kind == .sleep, span.began != nil {
                    Button("Edit sleep", systemImage: "pencil") { editSleep(span) }
                    Button("This wasn't sleep", systemImage: "sofa") { markNotSleep(span) }
                }
            }
            .padding(.bottom, 8)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    private func open(_ span: LogTimeline.Span) {
        NoopHaptics.play(.tick)
        switch span.kind {
        case .workout:
            navigation.openSession(startTs: span.start)
        case .sleep:
            // Sleep counts back in nights from today, each under the day it ended on.
            let ended = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: TimeInterval(span.end)))
            navigation.selectedRestDay = max(0, Calendar.current.dateComponents([.day], from: ended, to: Calendar.current.startOfDay(for: Date())).day ?? 0)
            navigation.push(.rest)
        }
    }

    /// "This wasn't sleep" from the day: marks the block awake (nothing deleted), re-scores, and offers Undo.
    private func markNotSleep(_ span: LogTimeline.Span) {
        guard let began = span.began else { return }
        NoopHaptics.play(.tick)
        Task {
            await repo.markNotSleep(start: began, end: span.end, source: "timeline")
            await reload()
            showToast("Marked as awake") {
                await repo.unmarkNotSleep(start: began, end: span.end)
                await app.intelligence.analyzeRecent()
                await reload()
            }
            await app.intelligence.analyzeRecent()
            await reload()
        }
    }

    /// The stored block the night was drawn from, so the edit writes against its detected key.
    private func editSleep(_ span: LogTimeline.Span) {
        guard let began = span.began else { return }
        Task {
            let daysBack = max(2, Int((Date().timeIntervalSince1970 - Double(began)) / 86_400) + 2)
            guard let night = await repo.allSleepSessions(days: daysBack)
                .first(where: { $0.startTs == began }) else { return }
            editingNight = NoopRestRecord.EditTarget(detectedStartTs: night.startTs, bedTs: night.effectiveStartTs,
                                                     wakeTs: night.endTs, stagesJSON: night.stagesJSON,
                                                     userEdited: night.userEdited)
        }
    }

    /// An empty hour: its name, a plus, a hairline. Tap to log there.
    private func hourRow(_ ts: Int) -> some View {
        Button { logAt = NoopLogMoment(start: ts, plan: plans(at: ts)) } label: {
            HStack(spacing: 10) {
                Text(Self.hourLabel(ts))
                    .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .medium))
                    .foregroundStyle(NoopQuietInk())
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(width: 44)
                Image(systemName: "plus")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(NoopQuietInk())
                    .frame(width: 26, height: 26)
                    .background(Color.white.opacity(0.06), in: Circle())
                Rectangle().fill(Color.white.opacity(0.06)).frame(height: 1)
            }
            .frame(height: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(NoopPlainHitStyle())
        .accessibilityLabel("Log something at \(Self.hourLabel(ts))")
    }

    private func nowRow(_ t: Int) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Text(Self.shortClock(t))
                    .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.blueLight)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(width: 44)
                Circle().fill(NoopHTMLColor.blue).frame(width: 9, height: 9)
                Rectangle().fill(NoopHTMLColor.blue.opacity(0.7)).frame(height: 1.5)
            }
            .frame(height: 36)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Now, \(NoopLogDisplay.clock(t))")
            // Someone who logs food is offered the next meal here, with what the day has left for it.
            // Once the kitchen has closed, it is no longer offered.
            if eats, routine.map({ LogTimeline.ahead(bedtime: $0.bedtime, dayStart: dayStart, now: t, eats: true, windowEnd: windowEnd($0.bedtime),
                                                   windowMinutes: NutritionGoals.load().windowMinutes)
                                    .contains { $0.kind == "kitchen" } }) ?? true {
                timed("") { logMealButton(at: t) }
            }
        }
    }

    /// A ring opens the page it summarises.
    private func openPin(_ id: String) {
        NoopHaptics.play(.tick)
        switch id {
        case "recovery": navigation.push(.recovery)
        case "sleep": navigation.push(.rest)
        case "strain": navigation.push(.strain)
        case "steps": break
        case "water" where !foodOn: navigation.push(.hydration)
        default: navigation.push(.nutrition)
        }
    }

    private func logMealButton(at t: Int) -> some View {
        let meal = FoodLog.mealName(at: Date(timeIntervalSince1970: TimeInterval(t)))
        return Button { addingFood = true } label: {
            HStack(spacing: 8) {
                Image(systemName: "plus")
                Text("Log \(meal.lowercased())")
                Spacer(minLength: 0)
                if let left = kcalLeft {
                    Text(left >= 0 ? "\(Int(left.rounded()).formatted()) kcal left" : "\(Int((-left).rounded()).formatted()) kcal over")
                        .foregroundStyle(NoopQuietInk())
                        .monospacedDigit()
                }
            }
            .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
            .foregroundStyle(NoopHTMLColor.aqua)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, 14)
            .frame(height: NoopSlotPill.height)
            .overlay(Capsule().strokeBorder(NoopHTMLColor.aqua.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
            .contentShape(Capsule())
        }
        .buttonStyle(NoopPlainHitStyle())
        .padding(.bottom, 8)
    }

    // MARK: Meals

    /// Foods eaten together: each food its own row, and over two or more
    /// one slim line with the time and what they came to. Held, the line selects or deletes the meal.
    @ViewBuilder private func mealRow(_ group: [LogEntryRow]) -> some View {
        if group.count > 1 { mealTotals(group) }
        ForEach(group) { row in momentRow(row, repeats: 1, showsTime: group.count == 1) }
    }

    private func mealTotals(_ group: [LogEntryRow]) -> some View {
        let start = group.first?.start ?? dayStart
        let kcal = group.reduce(0) { $0 + ($1.amount ?? 0) }
        let rows = group.compactMap { foods[$0.id] }
        var sum: [Nutrient: Double] = [:]
        for n in Nutrient.macros { sum[n] = rows.reduce(0) { $0 + ($1.nutrients[n] ?? 0) } }
        return timed(Self.shortClock(start), tint: NoopHTMLColor.aqua) {
            HStack {
                Spacer(minLength: 0)
                NoopMacroLine(kcal: kcal, nutrients: rows.isEmpty ? nil : Nutrients(sum))
                    .opacity(0.8)
            }
            .frame(height: 22)
            .padding(.bottom, 6)
            .contentShape(Rectangle())
            .contextMenu {
                Button("Select", systemImage: "checkmark.circle") {
                    noopWithAnimation(NoopMotion.swap) { selecting = true; selected = Set(group.map(\.id)); editing = nil }
                }
                Button("Delete meal", systemImage: "trash", role: .destructive) { delete(group) }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(FoodLog.mealName(at: Date(timeIntervalSince1970: TimeInterval(start)))), \(NoopLogDisplay.clock(start)), \(Int(kcal.rounded())) kilocalories")
        }
        .id("row-meal-\(group.first?.id ?? "")")
    }

    /// Two hours after a session of 20 minutes or more: the protein that landed in it (`AfterTraining`).
    @ViewBuilder private func recoveryRow(_ span: LogTimeline.Span) -> some View {
        let now = Int(Date().timeIntervalSince1970)
        let closes = span.end + AfterTraining.window
        let dose = AfterTraining.dose(weightKg: profile.weightKg)
        let protein = rows.filter { $0.item == FoodLog.item && ($0.start ?? 0) >= span.end && ($0.start ?? 0) <= closes }
            .reduce(0) { $0 + (foods[$1.id]?.nutrients[.protein] ?? 0) }
        let tint = NoopMacroTone.color(.protein)
        if eats, span.duration >= AfterTraining.minSession, span.end <= now {
            timed("") {
                HStack(spacing: 10) {
                    Image(systemName: protein >= dose ? "checkmark" : "bolt.heart.fill")
                        .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                        .foregroundStyle(protein >= dose ? NoopHTMLColor.green : tint)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(now < closes ? "Recovery window · until \(NoopLogDisplay.clock(closes))" : "Recovery window")
                            .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                            .foregroundStyle(NoopHTMLColor.ink)
                        HStack(spacing: 6) {
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(Color.white.opacity(0.08))
                                    Capsule().fill(tint).frame(width: geo.size.width * min(1, protein / dose))
                                }
                            }
                            .frame(height: 5)
                            Text("\(Int(protein.rounded())) of \(Int(dose)) g protein")
                                .font(NoopHTMLFont.sans(NoopType.eyebrow))
                                .foregroundStyle(NoopHTMLColor.copy)
                                .monospacedDigit()
                                .fixedSize()
                        }
                    }
                }
                .padding(10)
                .background(tint.opacity(0.08), in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous).strokeBorder(tint.opacity(0.25), lineWidth: 0.5))
                .noopAnimation(NoopMotion.reveal, value: protein)
                .accessibilityElement(children: .combine)
                .padding(.bottom, 8)
            }
        }
    }

    /// Where today's eating window ends, minutes past midnight, when the diet plan fasts by the clock: the wearer's
    /// own end, else when the kitchen closes (3 h before the usual bedtime). Nil without a clock plan.
    private func windowEnd(_ bedtime: Int) -> Int? {
        let goals = NutritionGoals.load()
        guard goals.fastingStyle == .window16 else { return nil }
        return goals.windowEndMinute ?? (bedtime < 12 * 60 ? bedtime + 1440 : bedtime) - LogTimeline.kitchenLead / 60
    }

    /// Later tonight, from the wearer's own nights: when to stop eating, and bed. Under 16:8, when the eating
    /// window opens and closes.
    private func aheadRow(_ kind: String, _ t: Int) -> some View {
        let window = kind == "window"
        let kitchen = kind == "kitchen" || window
        let goals = NutritionGoals.load()
        let fasting = goals.fastingStyle == .window16
        let tint = kitchen ? NoopHTMLColor.muted : NoopHTMLColor.night
        return timed(Self.shortClock(t), tint: NoopHTMLColor.muted) {
            HStack(spacing: 12) {
                Image(systemName: window ? "fork.knife.circle" : kitchen ? "fork.knife" : "bed.double.fill")
                    .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 36, height: 36)
                    .background(tint.opacity(0.14), in: Circle())
                VStack(alignment: .leading, spacing: 1) {
                    Text(window ? "Eating window opens" : kitchen ? (fasting ? "Eating window closes" : "Kitchen closes") : bedAlarm != nil ? "Bedtime" : "Usual bedtime")
                        .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.inkSoft)
                    Text(bedMarkCaption(window: window, kitchen: kitchen, fasting: fasting, goals: goals))
                        .font(NoopHTMLFont.sans(NoopType.caption))
                        .foregroundStyle(NoopQuietInk())
                }
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 4)
            .padding(.bottom, 8)
            .accessibilityElement(children: .combine)
        }
    }

    private func bedMarkCaption(window: Bool, kitchen: Bool, fasting: Bool, goals: NutritionGoals) -> LocalizedStringKey {
        if window { return "\(goals.windowName) · \(24 - goals.fastGoalHours) hours to eat" }
        if kitchen {
            if fasting { return "\(goals.windowName) · fasting until tomorrow" }
            return bedAlarm != nil ? "3 h before tonight's bedtime" : "3 h before your usual bedtime"
        }
        if let bedAlarm { return "Alarm at \(AppClock.hourMinute(bedAlarm))" }
        return routine.map { "Up at your usual \(NoopLogDisplay.clock(dayStart + $0.wake * 60))" } ?? ""
    }

    // MARK: Menu, editing, selection

    @ViewBuilder private func menu(for row: LogEntryRow) -> some View {
        // The day you are in, which after midnight is still yesterday's until you sleep (`NoopCycleDay`).
        let today = NoopCycleDay.today(repo)
        let tomorrow = Repository.localDayKey((Repository.dayKeyDate(today) ?? Date()).addingTimeInterval(86_400))
        if DetoxLog.items.contains(row.item) {
            Button("Open Sober", systemImage: "leaf") { navigation.openSober(row.item == DetoxLog.item ? row.id : row.note) }
        } else {
            Button("Copy to now", systemImage: "clock") { copy(row, to: today, now: true) }
            Button("Copy to today", systemImage: "doc.on.doc") { copy(row, to: today) }
            Button("Copy to tomorrow", systemImage: "arrow.right") { copy(row, to: tomorrow) }
            Button("Copy to days…", systemImage: "calendar") {
                editing = nil
                copying = [row]
            }
        }
        Divider()
        if NoopHabitSheet.covers(row.item) {
            Button("How often and when", systemImage: "chart.bar") { habit = NoopLogDisplay.item(row.item) }
        }
        if row.item != DetoxLog.item {
            Button("Select", systemImage: "checkmark.circle") {
                noopWithAnimation(NoopMotion.swap) { selecting = true; selected = [row.id]; editing = nil }
            }
        }
        if row.item == DetoxLog.item {
            // The page asks what is going on first; an ended one opens there with its own Delete.
            Button("End or delete…", systemImage: "trash") { navigation.openSober(row.id, leaving: true) }
        } else if row.source != LogBook.Source.health.rawValue {
            Button("Delete", systemImage: "trash", role: .destructive) { delete([row]) }
        }
    }

    private func editCard(_ row: LogEntryRow) -> some View {
        NoopLogEditCard(row: row, tint: NoopLogDisplay.item(row.item).tint, more: { menu(for: row) }) { start, end, amount, note in
            Task {
                // Another date, or a time past the night, files it under that moment's day. Within the same day it stays
                // where it was filed.
                let filed = { (ts: Int) in NoopCycleDay.day(for: Date(timeIntervalSince1970: TimeInterval(ts))) }
                let before = filed(row.start ?? NoopCycleDay.logMoment(onDay: row.day))
                let target = start.map(filed).flatMap { $0 == before ? nil : $0 } ?? row.day
                let moved = await target == row.day ? nil
                    : repo.moveLogEntry(row, to: target, start: start, end: end, amount: amount, note: note)
                if moved == nil { await repo.updateLogEntry(row, start: start, end: end, amount: amount, note: note) }
                noopWithAnimation(NoopMotion.settle) { editing = nil }
                NoopHaptics.play(.save)
                await after()
                guard let moved else { return }
                showToast(movedText(NoopLogDisplay.item(row.item).name, to: target)) {
                    await repo.moveLogEntry(moved, to: row.day, start: row.start, end: row.end, amount: row.amount, note: row.note)
                    await after()
                }
            }
        }
        .transition(.opacity)
    }

    private var selectionBar: NoopTimelineSelectionBar {
        // A Sober counter is deleted on its own page, and neither it nor a slip is copied to another day.
        let chosen = rows.filter { selected.contains($0.id) && $0.item != DetoxLog.item }
        return NoopTimelineSelectionBar(count: chosen.count, cancel: endSelecting,
                                        copy: { copying = chosen.filter { !DetoxLog.items.contains($0.item) } }, delete: { delete(chosen) })
    }
}

/// Stays above the tab bar while selecting, however long the day is. The screen draws it, over the scroll.
struct NoopTimelineBarKey: PreferenceKey {
    static let defaultValue: NoopTimelineSelectionBar? = nil
    static func reduce(value: inout NoopTimelineSelectionBar?, nextValue: () -> NoopTimelineSelectionBar?) {
        value = value ?? nextValue()
    }
}

struct NoopTimelineSelectionBar: View {
    let count: Int
    let cancel: () -> Void
    let copy: () -> Void
    let delete: () -> Void

    var body: some View {
        HStack(spacing: NoopSpace.xs) {
            Button("Cancel", action: cancel)
                .foregroundStyle(NoopHTMLColor.copy)
                .frame(minHeight: 48)
                .padding(.horizontal, NoopSpace.s)
            Spacer()
            Button("Copy to…", action: copy)
                .foregroundStyle(NoopHTMLColor.blueLight)
                .frame(minHeight: 48)
                .padding(.horizontal, NoopSpace.s)
                .disabled(count == 0)
            Button("Delete \(count)", action: delete)
                .foregroundStyle(NoopHTMLColor.red)
                .frame(minHeight: 48)
                .padding(.horizontal, NoopSpace.s)
                .disabled(count == 0)
        }
        .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
        .buttonStyle(NoopPlainHitStyle())
        .background(NoopThemeFill(part: .raised), in: Capsule())
        .overlay(Capsule().stroke(Color.white.opacity(0.08), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.4), radius: 18, y: 8)
    }
}

// MARK: - The Today pills' look

/// `NoopGlossTile` in one colour: the light and deep ends are worked out from it, and symbols are filled.
struct NoopLogTile: View {
    let symbol: String
    let tint: Color
    var side: CGFloat = 36
    var dimmed = false
    /// The item's photoreal picture (`LogItem.picture`), drawn in place of the symbol.
    var picture: String? = nil

    var body: some View {
        NoopGlossTile(symbol: symbol, tint: Self.ends(tint), side: side, dimmed: dimmed, picture: picture)
            .symbolVariant(.fill)
    }

    private static func ends(_ color: Color) -> (Color, Color) {
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(color).getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        return (Color(hue: h, saturation: s * 0.62, brightness: min(1, b * 1.04)),
                Color(hue: h, saturation: min(1, s * 0.92), brightness: b * 0.78))
    }
}

extension LogItem {
    /// How it shows in the Timeline's one icon.
    var timelineIcon: NoopTimelineIcon.Kind { picture.map { .picture($0) } ?? .symbol(symbol, tint) }

    /// Its photoreal picture, or nil to keep the symbol. Items with no object that reads at
    /// 36 pt keep their glyph: late meal, low carb, gluten-free, breathing, talk therapy, mood, stress, PMS, pregnant,
    /// anti-anxiety, ADHD medicine, the three light items and intimacy. A custom entry keeps its symbol unless its
    /// name is a food with a picture.
    var picture: String? {
        if id.hasPrefix("q:") {
            if let pick = JournalCatalogStore.picked(for: name)?.symbol {
                return LogCatalog.isPicture(pick) ? pick : nil
            }
            // Nothing picked: the picture the name earns, from the built-in item it mentions or the food it names.
            return LogCatalog.match(forName: name)?.picture ?? NoopFoodEmoji.icon(name)
        }
        // Tally moves: a mannequin doing the move (`log3d-tally-<key>`).
        return Self.pictures[id] ?? (Tally.isTally(id) ? "log3d-" + id.replacingOccurrences(of: ".", with: "-") : nil)
    }

    private static let pictures: [String: String] = [
        // Drinks
        "water": "food3d-water", "coffee": "food3d-coffee", "lateCaffeine": "food3d-espresso", "tea": "food3d-tea",
        "energyDrink": "food3d-energy-drink", "alcohol": "food3d-wine", "electrolytes": "food3d-electrolyte",
        "addedSugar": "log3d-sugar-cubes", "dairy": "food3d-milk",
        // Food
        "meal": "log3d-meal-plate", "vegetarian": "food3d-carrot", "vegan": "food3d-lettuce", "keto": "food3d-avocado",
        "dairyFree": "food3d-oat-milk",
        // Supplements
        "magnesium": "food3d-tablet", "melatonin": "food3d-melatonin", "creatine": "food3d-creatine",
        "fishOil": "food3d-capsule", "zinc": "food3d-zinc", "calcium": "food3d-calcium", "ashwagandha": "food3d-ashwagandha",
        "turmeric": "food3d-turmeric", "probiotics": "food3d-probiotic", "vitaminA": "log3d-vitamin-a",
        "vitaminB6": "log3d-vitamin-b6", "vitaminB12": "food3d-vitamin-b12", "vitaminC": "food3d-vitamin-c",
        "vitaminD": "food3d-vitamin-d", "vitaminE": "log3d-vitamin-e", "vitaminK": "log3d-vitamin-k",
        "multivitamin": "food3d-multivitamin", "iron": "food3d-iron", "collagen": "food3d-collagen",
        "protein": "food3d-protein-shake",
        // Recovery
        "sauna": "log3d-sauna", "iceBath": "log3d-ice-bath", "coldShower": "log3d-cold-shower", "hotTub": "log3d-hot-tub",
        "massage": "log3d-massage", "percussion": "log3d-massage-gun", "compression": "log3d-compression-boots",
        "redLight": "log3d-red-light", "acupuncture": "log3d-acupuncture", "cupping": "log3d-cupping",
        "physio": "log3d-resistance-band", "stretching": "log3d-yoga-mat", "mindfulness": "log3d-meditation-cushion",
        "footBath": "log3d-foot-bath",
        // Sleep setup
        "mouthTape": "log3d-mouth-tape", "eyeMask": "log3d-eye-mask", "earPlugs": "log3d-ear-plugs",
        "whiteNoise": "log3d-white-noise", "nasalStrip": "log3d-nasal-strip", "coolingMattress": "log3d-cooling-pad",
        "weightedBlanket": "log3d-weighted-blanket", "humidifier": "log3d-humidifier", "petInBedroom": "log3d-sleeping-cat",
        "sharedBed": "log3d-two-pillows", "deviceInBed": "log3d-phone-in-bed", "readingInBed": "log3d-open-book",
        "cpap": "log3d-cpap", "blueLightGlasses": "log3d-blue-light-glasses",
        // Health
        "sick": "log3d-tissues", "weight": "log3d-bathroom-scale", "fever": "log3d-thermometer", "injury": "log3d-bandage",
        "allergies": "log3d-dandelion", "sleepInterruption": "log3d-alarm-clock", "cramps": "log3d-hot-water-bottle",
        "travelling": "log3d-suitcase",
        // Medicines
        "painMeds": "log3d-blister-pack", "sleepMeds": "log3d-sleep-medicine", "birthControl": "log3d-pill-dial",
        "weightLossMeds": "log3d-injection-pen",
        // Substances
        "tobacco": "log3d-cigarette", "cannabis": "log3d-cannabis-leaf", "cbd": "log3d-cbd-oil",
        // Light & body
        "artificialWake": "log3d-desk-lamp", "nap": "log3d-pillow",
    ]
}

/// The Timeline's one icon: the same dark well for every row, a food's
/// photoreal picture or an item's own symbol in its colour, and a small mark on what came from Apple Health or the strap.
struct NoopTimelineIcon: View {
    enum Kind { case food(String), symbol(String, Color), picture(String) }
    let kind: Kind
    var source: String? = nil
    var side: CGFloat = 44
    /// Planned, not done yet: the colour drains and the icon steps back.
    var dimmed = false
    /// A food logged from a plate photo shows that photo (15 Nov 2026), the meal as it was.
    var photoID: String? = nil
    @State private var photo: UIImage?

    var body: some View {
        ZStack {
            Circle().fill(Color.white.opacity(0.1))
            if let photo {
                Image(uiImage: photo).resizable().scaledToFill()
                    .frame(width: side, height: side)
                    .clipShape(Circle())
            } else {
            switch kind {
            case .food(let name):
                if let icon = NoopFoodEmoji.icon(name) {
                    Image(icon).resizable().interpolation(.high).scaledToFit().padding(side * 0.1)
                } else if let emoji = NoopFoodEmoji.of(name) {
                    Text(emoji).font(.system(size: side * 0.5))
                } else {
                    Image(NoopFoodEmoji.generic(name)).resizable().interpolation(.high).scaledToFit().padding(side * 0.1)
                }
            case .picture(let picture):
                Image(picture).resizable().interpolation(.high).scaledToFit().padding(side * 0.1)
            case .symbol(let symbol, let tint):
                Image(systemName: symbol).symbolVariant(.fill)
                    .font(.system(size: side * 0.4, weight: .semibold))
                    .foregroundStyle(tint)
            }
            }
        }
        .frame(width: side, height: side)
        .saturation(dimmed ? 0 : 1)
        .opacity(dimmed ? 0.5 : 1)
        .task(id: photoID) {
            guard let photoID else { photo = nil; return }
            photo = await NoopFoodPhotos.image(for: photoID)
        }
        .overlay(alignment: .bottomTrailing) {
            if let mark = Self.mark(source) {
                Image(systemName: mark.symbol)
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 17, height: 17)
                    .background(mark.tint, in: Circle())
                    .overlay(Circle().strokeBorder(NoopThemeFill(), lineWidth: 2))
                    .offset(x: 3, y: 3)
            }
        }
        .accessibilityHidden(true)
    }

    /// Apple Health and the strap get a mark; what you logged yourself needs none.
    static func mark(_ source: String?) -> (symbol: String, tint: Color)? {
        switch source {
        case LogBook.Source.health.rawValue: ("heart.fill", Color(hex: 0xFF375F))
        case LogBook.Source.strap.rawValue, LogBook.Source.auto.rawValue: ("waveform.path.ecg", NoopHTMLColor.green)
        default: nil
        }
    }
}

/// A food's kcal and macros on one line, each with its own glossy mark (`Assets › MacroIcons`: flame, drumstick, wheat,
/// drop). Each figure keeps one size and is never cut short: where the line does not fit, it tightens, then keeps the
/// kcal alone.
struct NoopMacroLine: View {
    let kcal: Double
    var nutrients: Nutrients?

    var body: some View {
        ViewThatFits(in: .horizontal) {
            line(spacing: 10, macros: true)
            line(spacing: 6, macros: true)
            line(spacing: 6, macros: false)
        }
        // A quiet second line under the name: small, grey, the marks carrying the colour.
        .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .medium))
        .foregroundStyle(NoopHTMLColor.copy)
        .monospacedDigit()
    }

    private func line(spacing: CGFloat, macros: Bool) -> some View {
        HStack(spacing: spacing) {
            HStack(spacing: 3) {
                Image("macro-energy").resizable().scaledToFit().frame(width: 11, height: 11)
                Text("\(Int(kcal.rounded()).formatted()) kcal")
            }
            if macros, let nutrients {
                // Bare numbers: the mark says which macro; grams go unsaid, as kcal is said once.
                ForEach(Nutrient.macros, id: \.self) { n in
                    HStack(spacing: 3) {
                        Image("macro-\(n.rawValue)").resizable().scaledToFit()
                            .frame(width: 11, height: 11)
                        Text(NoopFoodMacroUse.grams(nutrients[n] ?? 0))
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(NoopMacroTone.name(n)) \(NoopFoodMacroUse.grams(nutrients[n] ?? 0)) g")
                }
            }
        }
        .lineLimit(1)
        .fixedSize()
    }
}

/// The Timeline rows' trailing arrow: every row opens something.
struct NoopRowChevron: View {
    var body: some View {
        Image(systemName: "arrow.right")
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(NoopQuietInk())
            .accessibilityHidden(true)
    }
}

extension View {
    /// A Timeline row's card: the meal card's own surface and corner, so every row and meal read as one family.
    func noopTimelineCard(raised: Bool = false) -> some View {
        padding(.leading, 10).padding(.trailing, 14).padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 64)
            .background {
                // The darker card (liked over a lighter lift).
                RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous)
                    .fill(NoopThemeFill())
                    .overlay(RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous)
                        .fill(Color.white.opacity(raised ? 0.05 : 0)))
            }
            .contentShape(RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous))
    }
}

extension View {
    /// A slot pill's chrome: a faint lit capsule with a fine edge.
    func noopLogPill(raised: Bool = false) -> some View {
        // A one-line row is a capsule; a taller one (a food with its kinds under it) keeps the capsule's end radius,
        // so its corners never cut into the picture.
        let shape = RoundedRectangle(cornerRadius: NoopSlotPill.height / 2, style: .continuous)
        return padding(.leading, 9).padding(.trailing, 14).padding(.vertical, 4)
            .frame(maxWidth: .infinity, minHeight: NoopSlotPill.height)
            .background {
                shape.fill(LinearGradient(colors: [Color.white.opacity(raised ? 0.12 : 0.075), Color.white.opacity(raised ? 0.08 : 0.045)],
                                          startPoint: .top, endPoint: .bottom))
            }
            .overlay(shape.strokeBorder(NoopHTMLColor.borderStrong, lineWidth: 0.5))
            .contentShape(shape)
    }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}

// MARK: - Swipe left to delete

/// The row follows the finger left; past the mark it goes, with an undo. Vertical drags stay the scroll's.
private struct NoopTimelineSwipeDelete: ViewModifier {
    let enabled: Bool
    let action: () -> Void
    @State private var drag: CGFloat = 0
    @State private var horizontal: Bool?
    @State private var armed = false
    private let mark: CGFloat = 96

    func body(content: Content) -> some View {
        content
            .offset(x: drag)
            .background(alignment: .trailing) {
                Image(systemName: "trash.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(armed ? NoopHTMLColor.canvas : NoopHTMLColor.red)
                    .frame(width: 44, height: 44)
                    .background(armed ? NoopHTMLColor.red : NoopHTMLColor.red.opacity(0.16), in: Circle())
                    .scaleEffect(armed ? 1.1 : 0.9)
                    .opacity(drag < -12 ? 1 : 0)
                    .animation(NoopMotion.overshoot, value: armed)
            }
            .simultaneousGesture(enabled ? gesture : nil)
    }

    private var gesture: some Gesture {
        DragGesture(minimumDistance: 14)
            .onChanged { value in
                if horizontal == nil {
                    horizontal = value.translation.width < 0 && abs(value.translation.width) > abs(value.translation.height) * 1.4
                }
                guard horizontal == true else { return }
                let w = min(0, value.translation.width)
                drag = -w < mark ? w : -(mark + (-w - mark) * 0.3)
                if (-w >= mark) != armed {
                    armed = -w >= mark
                    NoopHaptics.play(.tick)
                }
            }
            .onEnded { _ in
                let commit = armed && horizontal == true
                horizontal = nil
                armed = false
                noopWithAnimation(NoopMotion.snap) { drag = 0 }
                if commit { action() }
            }
    }
}

// MARK: - Edit card

private struct NoopLogEditCard<More: View>: View {
    let row: LogEntryRow
    /// The start the card opened with.
    private let opened: Int
    private let openedDay: Date
    let tint: Color
    @ViewBuilder let more: () -> More
    /// Start, end, amount, note.
    let save: (Int?, Int?, Double?, String?) -> Void

    @State private var start: Date
    /// The day it is filed under.
    @State private var date: Date
    /// Seconds from start to end; nil when it has no end.
    @State private var length: Int?
    @State private var amount: Double?
    @State private var note: String

    init(row: LogEntryRow, tint: Color, @ViewBuilder more: @escaping () -> More,
         save: @escaping (Int?, Int?, Double?, String?) -> Void) {
        self.row = row
        self.tint = tint
        self.more = more
        self.save = save
        let from = row.start ?? NoopCycleDay.logMoment(onDay: row.day)
        opened = from
        openedDay = NoopCycleDay.date(row.day) ?? Calendar.current.startOfDay(for: Date())
        _date = State(initialValue: openedDay)
        _start = State(initialValue: Date(timeIntervalSince1970: TimeInterval(from)))
        _length = State(initialValue: row.end.flatMap { $0 > from ? $0 - from : nil })
        _amount = State(initialValue: row.amount)
        _note = State(initialValue: row.note ?? "")
    }

    private var readOnly: Bool { row.source == LogBook.Source.health.rawValue }
    /// Water and caffeine live in their own logs, which keep one moment each.
    private var canLast: Bool { !row.id.hasPrefix("water-") && !row.id.hasPrefix("caffeine-") && row.item != "mood" && row.item != FeltEnergy.item && row.item != DetoxLog.slipItem }
    /// Mood is one a day.
    private var canMove: Bool { row.item != "mood" }
    private var step: Double {
        switch row.unit {
        case "ml": 50
        case "mg": 25
        default: 1
        }
    }
    private var hasAmount: Bool { row.amount != nil && row.item != "mood" && row.item != FeltEnergy.item && row.unit != "min" }

    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            if readOnly {
                HStack {
                    Text("From Apple Health. Change it there.")
                        .font(NoopHTMLFont.sans(NoopType.footnote))
                        .foregroundStyle(NoopHTMLColor.copy)
                    Spacer()
                    moreButton
                }
            } else {
                NoopTimesEditor(start: $start, length: $length, tint: tint, canLast: canLast,
                                firstLength: (LogCatalog.options(for: row.item).compactMap(\.minutes).first ?? 30) * 60)
                if canMove {
                    NoopDateRow(title: "Day", date: $date, last: max(openedDay, NoopCycleDay.date(NoopCycleDay.day()) ?? Date()))
                }
                if hasAmount, let current = amount {
                    HStack {
                        stepper("minus", label: "Less") { amount = max(step, current - step) }
                        Spacer()
                        Text(row.unit.map { "\(Int(current.rounded())) \($0)" } ?? "\(Int(current.rounded()))")
                            .font(NoopHTMLFont.outfit(NoopType.title3, weight: .light))
                            .foregroundStyle(NoopHTMLColor.ink)
                            .monospacedDigit()
                            .contentTransition(.numericText(value: current))
                        Spacer()
                        stepper("plus", label: "More") { amount = current + step }
                    }
                    .sensoryFeedback(.selection, trigger: amount)
                }
                // A slip keeps its counter's key in the note.
                if row.item != DetoxLog.slipItem {
                    TextField("Add a note", text: $note)
                        .font(NoopHTMLFont.sans(NoopType.footnote))
                        .foregroundStyle(NoopHTMLColor.ink)
                        .padding(.horizontal, 12)
                        .frame(height: 44)
                        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
                }
                HStack(spacing: NoopSpace.xs) {
                    moreButton
                    Spacer()
                    Button {
                        let from = clamped
                        save(from, length.map { from + $0 }, amount, note.isEmpty ? nil : note)
                    } label: {
                        Text("Done").lineLimit(1).minimumScaleFactor(0.8)
                            .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                            .foregroundStyle(NoopHTMLColor.canvas)
                            .padding(.horizontal, 24)
                            .frame(minHeight: 44)
                            .background(tint, in: Capsule())
                    }
                }
                .buttonStyle(NoopHTMLPressStyle())
            }
        }
        .padding(NoopSpace.s)
        .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
        .environment(\.noopAccent, NoopAccent.of(tint))
    }

    private var moreButton: some View {
        Menu { more() } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(NoopHTMLColor.ink)
                .frame(width: 44, height: 44)
                .background(Color.white.opacity(0.07), in: Circle())
        }
        .accessibilityLabel("Copy, select or delete")
    }

    /// The wheel picks a time of day on the day chosen, which can run past midnight.
    private var clamped: Int {
        let at = Int(start.timeIntervalSince1970)
        guard at != opened || date != openedDay else { return at }
        let parts = Calendar.current.dateComponents([.hour, .minute], from: start)
        return NoopCycleDay.moment(minute: (parts.hour ?? 0) * 60 + (parts.minute ?? 0), onDay: Repository.localDayKey(date))
            .map { Int($0.timeIntervalSince1970) } ?? at
    }

    private func stepper(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(NoopHTMLColor.ink)
                .frame(width: 44, height: 44)
                .background(Color.white.opacity(0.07), in: Circle())
        }
        .buttonStyle(NoopPlainHitStyle())
        .accessibilityLabel(label.noopLocalized)
    }
}

/// Start, the time between, End (or the offer of one), the wheel for whichever is picked, and the usual lengths.
/// Moving the start carries the end with it; the end only changes the length.
struct NoopTimesEditor: View {
    @Binding var start: Date
    /// Seconds from start to end; nil for a moment.
    @Binding var length: Int?
    let tint: Color
    var canLast = true
    /// What "Add end" starts from, in seconds.
    var firstLength = 30 * 60

    private enum Field { case start, end }
    @State private var field = Field.start

    private var end: Date? { length.map { start.addingTimeInterval(TimeInterval($0)) } }

    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            times
            DatePicker(field == .start ? "Start" : "End", selection: wheel, displayedComponents: .hourAndMinute)
                .datePickerStyle(.wheel)
                .labelsHidden()
                .frame(height: 110)
                .clipped()
                .frame(maxWidth: .infinity)
                .id(field)
                .transition(.opacity)
            if length != nil { lengths }
        }
        .sensoryFeedback(.selection, trigger: length)
    }


    /// Start, the time between, and End (or the offer of one). The one picked is what the wheel turns.
    private var times: some View {
        HStack(spacing: NoopSpace.xs) {
            timeCell(String(localized: "point.start", defaultValue: "Start", comment: "Noun: when or where something starts, beside its end"), start, picked: field == .start) { field = .start }
            if let end, let length {
                VStack(spacing: 3) {
                    Text(LogTimeline.hoursMinutes(length))
                        .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold))
                        .foregroundStyle(tint)
                        .monospacedDigit()
                        .contentTransition(.numericText(value: Double(length)))
                    Capsule().fill(tint.opacity(0.5)).frame(width: 22, height: 2)
                }
                .fixedSize()
                timeCell("End", end, picked: field == .end) { field = .end }
            } else if canLast {
                Button {
                    noopWithAnimation(NoopMotion.settle) {
                        length = firstLength
                        field = .end
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "plus").font(.system(size: 12, weight: .bold))
                        Text("Add end").font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                    }
                    .foregroundStyle(NoopHTMLColor.inkSoft)
                    .frame(maxWidth: .infinity, minHeight: 60)
                    .background {
                        RoundedRectangle(cornerRadius: NoopRadius.card - NoopSpace.s / 2, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.14), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(NoopHTMLPressStyle())
                .accessibilityHint("Set when it finished")
            }
        }
    }

    private func timeCell(_ label: String, _ date: Date, picked: Bool, action: @escaping () -> Void) -> some View {
        Button { noopWithAnimation(NoopMotion.swap) { action() } } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(label.noopLocalized.uppercased())
                    .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold))
                    .tracking(0.6)
                    .foregroundStyle(picked ? AnyShapeStyle(tint) : AnyShapeStyle(NoopQuietInk(.muted)))
                Text(date.formatted(date: .omitted, time: .shortened))
                    .font(NoopHTMLFont.outfit(NoopType.title3, weight: .light))
                    .foregroundStyle(NoopHTMLColor.ink)
                    .monospacedDigit()
                    .contentTransition(.numericText(value: date.timeIntervalSince1970))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
            .background(picked ? tint.opacity(0.14) : Color.white.opacity(0.05),
                        in: RoundedRectangle(cornerRadius: NoopRadius.card - NoopSpace.s / 2, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: NoopRadius.card - NoopSpace.s / 2, style: .continuous)
                    .strokeBorder(picked ? tint.opacity(0.4) : Color.white.opacity(0.06), lineWidth: picked ? 1 : 0.5)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityLabel("\(label.noopLocalized), \(date.formatted(date: .omitted, time: .shortened))")
        .accessibilityAddTraits(picked ? .isSelected : [])
    }

    /// The wheel turns the picked time. Moving the start carries the end with it; the end only changes the length.
    private var wheel: Binding<Date> {
        Binding {
            field == .end ? (end ?? start) : start
        } set: { picked in
            guard field == .end else { start = picked; return }
            let cal = Calendar.current
            let from = cal.component(.hour, from: start) * 60 + cal.component(.minute, from: start)
            let to = cal.component(.hour, from: picked) * 60 + cal.component(.minute, from: picked)
            let minutes = ((to - from) % 1440 + 1440) % 1440
            if minutes > 0 { length = minutes * 60 }
        }
    }

    /// The usual lengths, one tap each, and a way back to a single moment.
    private var lengths: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: NoopSpace.xxs + 2) {
                ForEach(NoopLasting.choices, id: \.self) { minutes in
                    NoopChip(title: NoopLasting.label(minutes), isOn: length == minutes * 60) {
                        length = minutes * 60
                    }
                }
                NoopChip(title: "No end", systemImage: "xmark", isOn: false) {
                    length = nil
                    field = .start
                }
            }
        }
        .scrollClipDisabled()
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

}

// MARK: - Things that last

enum NoopLasting {
    /// The lengths offered in one tap, in minutes.
    static let choices = [15, 30, 45, 60, 90, 120]

    /// "15m", "1h", "1h 30m".
    static func label(_ minutes: Int) -> String {
        minutes < 60 ? String(localized: "\(minutes)m") : minutes % 60 == 0 ? String(localized: "\(minutes / 60)h") : String(localized: "\(minutes / 60)h \(minutes % 60)m")
    }

    /// A pill grows with its time: an empty hour on the rail is 52 points, and nothing outgrows four of them.
    static func height(seconds: Int) -> CGFloat {
        let grown = CGFloat(seconds) / 3600 * 52 + 26
        return min(NoopSlotPill.height + 52 * 3, max(NoopSlotPill.height, grown))
    }
}

/// The item's icon on a stem as long as the pill. Under way, the stem fills with the time already spent.
private struct NoopLastingStem: View {
    let item: LogItem
    let source: String
    let start: Int
    let end: Int
    let live: Bool

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let now = Int(context.date.timeIntervalSince1970)
            let done = live && now > start ? min(1, CGFloat(now - start) / CGFloat(max(1, end - start))) : (live ? 0 : 1)
            VStack(spacing: 6) {
                NoopTimelineIcon(kind: item.timelineIcon, source: source, side: 36)
                // A fine thread down the pill, filling as the time passes.
                GeometryReader { proxy in
                    ZStack(alignment: .top) {
                        Capsule().fill(item.tint.opacity(0.22))
                        Capsule().fill(item.tint)
                            .frame(height: proxy.size.height * done)
                    }
                }
                .frame(width: 3)
                .padding(.bottom, 4)
            }
            .frame(width: 36)
            .animation(NoopMotion.settle, value: done)
        }
        .accessibilityHidden(true)
    }
}

/// "34m left" while it runs; nothing before or after.
private struct NoopLastingLeft: View {
    let start: Int
    let end: Int
    let tint: Color

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let now = Int(context.date.timeIntervalSince1970)
            if now >= start, now < end {
                Text("\(LogTimeline.hoursMinutes(end - now)) left")
                    .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold))
                    .foregroundStyle(tint)
                    .monospacedDigit()
                    .padding(.horizontal, 8)
                    .frame(height: 22)
                    .background(tint.opacity(0.14), in: Capsule())
                    .padding(.top, 6)
            }
        }
    }
}

// MARK: - Sheets

enum NoopLogPrefs {
    static let cupKey = "noop.log.cupMl"
    static let pinnedKey = "noop.log.pinned"
    static let hiddenKey = "noop.log.hidden"
    static let habitsKey = "noop.log.habits"
    static let cupSizes = [150, 250, 330, 500, 750]
}

/// A sport picked at a moment on the Timeline, waiting for its length.

struct NoopLogMoment: Identifiable {
    let id = UUID()
    /// Nil logs onto the day's shelf.
    let start: Int?
    /// Later today or a day ahead: what is picked is planned, not logged.
    var plan = false
}

private struct NoopCopyToDaysSheet: View {
    let count: Int
    let copy: ([String]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var dates: Set<DateComponents> = []

    var body: some View {
        ScrollView {
            MultiDatePicker("Days", selection: $dates)
                .labelsHidden()
                .tint(NoopHTMLColor.blue)
                .padding(.horizontal, NoopSpace.m)
        }
        .noopSheetHeader {
            NoopSheetHeader(title: count == 1 ? String(localized: "Copy to days") : String(localized: "Copy \(count) to days"), closeLabel: String(localized: "Cancel"), close: { dismiss() }) {
                NoopSheetAction(title: "Copy", enabled: !dates.isEmpty) {
                    let days = dates.compactMap { Calendar.current.date(from: $0) }.map(Repository.localDayKey).sorted()
                    copy(days)
                    dismiss()
                }
            }
        }
        .background(NoopCanvasFill())
    }
}

/// A logged food being edited from the Timeline.
struct NoopFoodEdit: Identifiable {
    let entry: LogEntryRow
    let food: FoodLogRow
    var id: String { entry.id }
}
