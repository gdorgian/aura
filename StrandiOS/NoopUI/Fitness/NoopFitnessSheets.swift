#if os(iOS)
import SwiftUI
import WhoopStore
import StrandTraining

// MARK: - Starting a routine

/// Starts a saved routine as a Lift session, under the one-session rule every start button keeps.
enum NoopFitnessRoutineStarter {
    /// Returns the running session that blocked the start, if one did.
    @MainActor
    static func start(routineID: String, repo: Repository, live: LiftSessionController, app: AppModel,
                      navigation: NoopNavigation) async -> NoopRunningSession? {
        if let running = NoopRunningSession.current(app: app, lift: live, navigation: navigation) { return running }
        guard let store = await repo.storeHandle(),
              let program = ((try? await store.liftPrograms(deviceId: repo.deviceId, includeArchived: true)) ?? [])
                .first(where: { $0.id == routineID }) else { return nil }
        let plan = await lines(routineID: routineID, store: store, deviceId: repo.deviceId)
        guard !plan.isEmpty else { return nil }
        if let running = NoopRunningSession.current(app: app, lift: live, navigation: navigation) { return running }
        guard live.start(plan: plan, programId: program.id, programName: program.name) else { return nil }
        live.advance()
        // The one start offer (rest, a lighter comeback, week or day) is read after the start, so the tap
        // never waits on it; it shows only while no set is done yet.
        if let started = live.engine?.startTs {
            Task {
                let offer = await LiftStartOfferLoader.offer(repo: repo, app: app, startTs: started)
                guard live.engine?.startTs == started, live.engine?.sets.isEmpty == true else { return }
                // One card at most, and never more work on a day that calls for less.
                if let offer { live.startOffer = offer } else {
                    live.skippedOffer = SkippedExercises.offer(LiftStartOfferMemory.skipped, planned: plan.map(\.exercise),
                                                               today: StartOfferDay.number(Date()))
                }
            }
        }
        navigation.liftDetailReturnRoute = .fitness
        navigation.push(.liftLive)
        return nil
    }

    /// A saved routine's lines as a session plans them.
    static func lines(routineID: String, store: WhoopStore, deviceId: String) async -> [LiftPlanItem] {
        let items = ((try? await store.liftProgramItems(programId: routineID)) ?? []).sorted { $0.ord < $1.ord }
        let vocabulary = (try? await store.liftExercises(deviceId: deviceId)) ?? []
        return items.map { row in
            let known = vocabulary.first { $0.name == row.exercise }
            return LiftPlanItem(
                exercise: row.exercise, primaryMuscle: known?.primaryMuscle,
                secondaryMuscles: known?.secondaryMuscles ?? [], targetSets: row.targetSets,
                restSec: row.restSec, targetRepsLow: row.targetRepsLow,
                targetRepsHigh: row.targetRepsHigh, targetRpe: row.targetRpe,
                targetWeightKg: row.targetWeightKg, note: row.note, programItemId: row.id,
                routinePlan: row.planJSON.flatMap { $0.data(using: .utf8) }.flatMap { try? JSONDecoder().decode(RoutineExercise.self, from: $0) })
        }
    }
}

// MARK: - Add sheet

/// The one "+" (tab bar and Fitness): opens ready to type. Strength, Cardio and the rest are one small row,
/// since typing finds them all too. `routines` is nil when opened outside Fitness; the sheet reads them itself.
struct NoopFitnessAddSheet: View {
    var navigation: NoopNavigation
    var routines: [NoopFitnessSnapshot.Routine]? = nil
    /// Opened from a Timeline hour: everything logged lands then, and nothing live starts.
    var hour: Date? = nil
    /// A later Timeline hour: picks are planned, not logged.
    var plan: ((LogItem?, String) -> Void)? = nil
    @State private var loadedRoutines: [NoopFitnessSnapshot.Routine] = []
    /// Oldest first, so the one that has waited longest leads.
    @State private var lastRun: [String: Int] = [:]
    @Environment(Repository.self) private var repo
    @Environment(LiftSessionController.self) private var live
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    /// The date and time picked with the clock; everything logged lands then.
    @State private var picked: Date?
    @State private var pickingTime = false
    @State private var logging = false
    @State private var refusal: NoopRunningSession?
    @State private var showAll = false
    @State private var choosingStrength = false
    @State private var weightliftingNext = false
    @State private var choosingCardio = false
    /// The sport whose start sheet is up, and one picked in a list waiting for that list to go.
    @State private var starting: NoopIdentifiedSport?
    @State private var pickedFromAll: String?
    @State private var everyOtherNext = false

    private static let quick: [(name: String, symbol: String)] = [
        ("Running", "figure.run"), ("Walking", "figure.walk"), ("Cycling", "figure.outdoor.cycle"),
        ("Hiking", "figure.hiking"), ("Pool swim", "figure.pool.swim"), ("Open-water swim", "figure.open.water.swim"),
        ("Rowing", "figure.rower"), ("HIIT", "figure.highintensity.intervaltraining"), ("Yoga", "figure.yoga"),
        ("Elliptical", "figure.elliptical"), ("Indoor cycle", "figure.indoor.cycle"), ("Treadmill run", "figure.run.treadmill"),
    ]

    private var at: Date? { picked ?? hour }

    /// "Add at 14:05", with the day under it when that is not today.
    private var otherDay: String? {
        guard let at, plan == nil else { return nil }
        let day = NoopCycleDay.day(for: at)
        guard day != NoopCycleDay.day() else { return nil }
        return NoopCycleDay.date(day)?.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
    }

    /// Any log can be given its date and time: a few hours ago, or a day you forgot.
    private var whenRow: some View {
        HStack(spacing: NoopSpace.xs) {
            Label("When".noopLocalized, systemImage: "clock")
                .font(NoopHTMLFont.sans(NoopType.footnote))
                .foregroundStyle(NoopHTMLColor.copy)
            Spacer(minLength: 0)
            DatePicker("When", selection: Binding(get: { at ?? Date() }, set: { picked = $0 }), in: ...Date(),
                       displayedComponents: [.date, .hourAndMinute])
                .labelsHidden()
        }
        .padding(.horizontal, NoopSpace.cardPadding)
        .frame(minHeight: 56)
        .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
    }

    /// Opens the row; tapped again it goes back to now (or to the Timeline's hour).
    private var whenButton: some View {
        Button {
            noopWithAnimation(NoopMotion.settle) {
                pickingTime.toggle()
                if !pickingTime { picked = nil }
            }
        } label: {
            Image(systemName: pickingTime ? "clock.badge.xmark" : "clock")
                .font(.system(size: NoopType.subhead, weight: .semibold))
                .foregroundStyle(pickingTime ? NoopHTMLColor.blueLight : NoopHTMLColor.ink)
                .noopHitTarget()
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityLabel("When")
        .accessibilityAddTraits(pickingTime ? .isSelected : [])
        .sensoryFeedback(.selection, trigger: pickingTime)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            if pickingTime { whenRow.transition(.opacity.combined(with: .move(edge: .top))) }
            if let refusal {
                Text("\(refusal.name) is still running. Finish it before starting another session.")
                    .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.volt)
            }
            NoopLogQuick(navigation: navigation, routines: orderedRoutines, startRoutine: start,
                         startSport: choose,
                         nextRoutine: orderedRoutines.first, at: at, plan: plan) { journalLeft in
                if at == nil {
                    actionRow(journalLeft)
                }
            }
        }
        .padding(.horizontal, 20).padding(.bottom, 12).padding(.top, 8)
        .noopSheetHeader {
            NoopSheetHeader(title: at.map { t in
                let time = t.formatted(date: .omitted, time: .shortened)
                return plan != nil ? String(localized: "Plan at \(time)") : String(localized: "Add at \(time)")
            } ?? "Add", subtitle: otherDay, close: { dismiss() }) {
                if plan == nil { whenButton }
            }
        }
        .background(NoopCanvasFill())
        .task {
            if routines == nil { loadedRoutines = await NoopLogActivity.routines(repo: repo) }
            lastRun = await NoopLogActivity.lastRuns(repo: repo)
        }
        .sheet(isPresented: $logging) {
            NoopManualWorkoutSheet { row, replacing in
                Task { await NoopLogActivity.save(row, repo: repo, app: app) }
                dismiss()
            }
            .environment(repo)
            .noopSheet()
        }
        .sheet(isPresented: $choosingStrength, onDismiss: {
            // The same start as Fitness › Every sport › Weightlifting.
            if weightliftingNext { weightliftingNext = false; starting = .init(name: "Weightlifting") }
        }) { strengthSheet.noopSheet([.medium, .large]) }
        .sheet(isPresented: $choosingCardio, onDismiss: {
            if everyOtherNext { everyOtherNext = false; showAll = true }
            else if let sport = pickedFromAll { pickedFromAll = nil; starting = .init(name: sport) }
        }) { cardioSheet.noopSheet([.medium, .large]) }
        .sheet(isPresented: $showAll, onDismiss: {
            if let sport = pickedFromAll { pickedFromAll = nil; choose(sport) }
        }) {
            NoopSportPickerSheet { sport in
                pickedFromAll = sport
                showAll = false
            }
            .noopSheet()
        }
        .sheet(item: $starting) { s in
            NoopCardioGoalSheet(sport: s.name, zone: ZoneTrainingPrefs.lastTargetZone()) { goal, zone in
                startCardio(s.name, goal: goal, zone: zone)
            }
            .noopSheet()
        }
    }

    // MARK: The small row

    private func actionRow(_ journalLeft: Int) -> some View {
        HStack(spacing: NoopSpace.xs) {
            actionLabel("Strength", symbol: "dumbbell") { choosingStrength = true }
            actionLabel("Cardio", symbol: "figure.run") { choosingCardio = true }
            actionLabel("Earlier", symbol: "clock.arrow.circlepath") { logging = true }
            Menu {
                Button("Weight and measurements", systemImage: "scalemass") {
                    navigation.afterAddSheet { navigation.push(.fitnessBody) }
                }
                Button("Bloodwork", systemImage: "drop") {
                    navigation.afterAddSheet { navigation.enterLabPicker() }
                }
                Button("Plan for jet lag", systemImage: "airplane") {
                    navigation.afterAddSheet { NotificationCenter.default.post(name: .noopOpenJetLag, object: nil) }
                }
                Button(journalLeft > 0 ? String(localized: "Journal, \(journalLeft) left") : String(localized: "Journal"), systemImage: "moon.stars") {
                    navigation.afterAddSheet {
                        navigation.journalOpensOnAnswers = true
                        navigation.push(.journal)
                    }
                }
            } label: {
                actionFace("More", symbol: "ellipsis")
                    .overlay(alignment: .topTrailing) {
                        if journalLeft > 0 {
                            Circle().fill(NoopHTMLColor.blueLight).frame(width: 7, height: 7).padding(7)
                        }
                    }
            }
            .accessibilityValue(journalLeft > 0 ? String(localized: "\(journalLeft) journal questions left") : "")
        }
    }

    private func actionLabel(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { actionFace(title, symbol: symbol) }
            .buttonStyle(NoopHTMLPressStyle())
    }

    private func actionFace(_ title: String, symbol: String) -> some View {
        VStack(spacing: 3) {
            Image(systemName: symbol).font(.system(size: 14, weight: .medium)).foregroundStyle(NoopHTMLColor.inkSoft).frame(height: 18)
            Text(title.noopLocalized).font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .medium)).foregroundStyle(NoopHTMLColor.inkSoft).lineLimit(1).minimumScaleFactor(0.85)
        }
        .frame(maxWidth: .infinity).frame(height: 52)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous))
        .contentShape(Rectangle())
    }

    // MARK: Choosing

    private var strengthSheet: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                row(symbol: "dumbbell.fill", tint: NoopHTMLColor.volt, title: "Weightlifting",
                    detail: "Start a session without a routine", trailing: "Start") {
                    weightliftingNext = true
                    choosingStrength = false
                }
                if allRoutines.isEmpty {
                    row(symbol: "plus", tint: NoopHTMLColor.volt, title: "Build your first routine",
                        detail: "Exercises, sets and rest, then start it in one tap") {
                        choosingStrength = false
                        navigation.afterAddSheet {
                            navigation.fitnessRoutineID = nil
                            if navigation.route.tab != .fitness { navigation.reset(to: .fitness) }
                            navigation.push(.fitnessRoutineEdit)
                        }
                    }
                }
                ForEach(orderedRoutines) { r in
                    row(symbol: "dumbbell.fill", tint: NoopHTMLColor.volt, title: r.name,
                        detail: "\(String(localized: "\(r.exercises) exercises")) · \(String(localized: "\(r.sets) sets"))",
                        trailing: "Start") {
                        choosingStrength = false
                        start(r)
                    }
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
        }
        .noopSheetHeader { NoopSheetHeader(title: "Strength") { choosingStrength = false } }
        .background(NoopCanvasFill())
    }

    private var cardioSheet: some View {
        ScrollView {
            VStack(spacing: 10) {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10),
                                    GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    ForEach(Self.quick, id: \.name) { s in
                        Button { pickedFromAll = s.name; choosingCardio = false } label: {
                            VStack(spacing: 8) {
                                Image(systemName: s.symbol).font(.system(size: 21, weight: .medium))
                                    .foregroundStyle(NoopHTMLColor.blueLight)
                                    .frame(height: 26)
                                Text(s.name.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                                    .lineLimit(1).minimumScaleFactor(0.75)
                            }
                            .frame(maxWidth: .infinity).frame(minHeight: 84)
                            .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(NoopHTMLColor.border, lineWidth: 0.5))
                        }
                        .buttonStyle(NoopHTMLPressStyle())
                    }
                }
                Button { everyOtherNext = true; choosingCardio = false } label: {
                    Text("Every other sport").font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.blueLight)
                        .frame(maxWidth: .infinity).frame(minHeight: 44)
                }
                .buttonStyle(NoopHTMLPressStyle())
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
        }
        .noopSheetHeader { NoopSheetHeader(title: "Cardio") { choosingCardio = false } }
        .background(NoopCanvasFill())
    }

    private var orderedRoutines: [NoopFitnessSnapshot.Routine] {
        allRoutines.sorted { (lastRun[$0.id] ?? 0) < (lastRun[$1.id] ?? 0) }
    }

    private func start(_ r: NoopFitnessSnapshot.Routine) {
        Task {
            if let blocked = await NoopFitnessRoutineStarter.start(
                routineID: r.id, repo: repo, live: live, app: app, navigation: navigation) {
                noopWithAnimation(NoopMotion.swap) { refusal = blocked }
            } else { dismiss() }
        }
    }

    private var allRoutines: [NoopFitnessSnapshot.Routine] { routines ?? loadedRoutines }

    /// A sport asks for its goal first. A plain workout starts at once: what it was is asked at the end.
    private func choose(_ sport: String) {
        if WorkoutCatalog.isUnnamed(sport) { startCardio(sport, goal: nil, zone: nil) } else { starting = .init(name: sport) }
    }

    private func startCardio(_ sport: String, goal: CardioGoal?, zone: Int?) {
        if let running = NoopRunningSession.current(app: app, lift: live, navigation: navigation) {
            noopWithAnimation(NoopMotion.swap) { refusal = running }
            return
        }
        dismiss()
        _ = NoopCardioStarter.start(sport, goal: goal, zone: zone, app: app, live: live, navigation: navigation)
    }

    private func row(symbol: String, tint: Color, title: String, detail: String, trailing: String? = nil,
                     action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 13) {
                Image(systemName: symbol).font(.system(size: 16, weight: .semibold)).foregroundStyle(tint)
                    .frame(width: 42, height: 42).background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title.noopLocalized).font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink).lineLimit(1).minimumScaleFactor(0.85)
                    Text(detail.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy).lineLimit(2)
                }
                Spacer(minLength: 6)
                if let trailing {
                    Text(trailing.noopLocalized).font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.voltInk)
                        .padding(.horizontal, 14).frame(minHeight: 32).background(NoopHTMLColor.volt, in: Capsule())
                } else {
                    NoopFixedChevron(direction: .right, color: NoopHTMLColor.chevronDim)
                }
            }
            .padding(13)
            .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(NoopHTMLColor.border, lineWidth: 0.5))
        }
        .buttonStyle(NoopHTMLPressStyle())
    }
}

// MARK: - Planning

/// When a routine happens: once on a date, or on chosen weekdays for a number of weeks.
struct NoopFitnessRepeatPlan: Equatable {
    var includesTime = true
    var weekly = true
    var weekdays: Set<Int> = []          // 1 = Monday … 7 = Sunday
    var weeks = 8
    var start = Calendar.current.startOfDay(for: Date())
    var time = Calendar.current.date(bySettingHour: 18, minute: 0, second: 0, of: Date()) ?? Date()
    var once = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: Date())) ?? Date()

    var isValid: Bool { weekly ? !weekdays.isEmpty : true }

    /// Every dated session the plan describes, from today on.
    var dates: [Date] {
        let cal = Calendar.current
        let hm = cal.dateComponents([.hour, .minute], from: time)
        func at(_ day: Date) -> Date {
            guard includesTime else { return cal.startOfDay(for: day) }
            return cal.date(bySettingHour: hm.hour ?? 18, minute: hm.minute ?? 0, second: 0, of: day) ?? day
        }
        guard weekly else { return [at(once)] }
        var out: [Date] = []
        let end = cal.date(byAdding: .weekOfYear, value: weeks, to: start) ?? start
        var d = start
        while d < end {
            let wd = (cal.component(.weekday, from: d) + 5) % 7 + 1
            if weekdays.contains(wd), at(d) >= cal.startOfDay(for: Date()), (!includesTime || at(d) > Date()) { out.append(at(d)) }
            d = cal.date(byAdding: .day, value: 1, to: d) ?? end
        }
        return out
    }

    var summary: String {
        guard weekly else {
            let date = dates.first ?? once
            return "Once, " + (includesTime ? date.formatted(.dateTime.weekday(.wide).day().month(.wide).hour().minute()) : date.formatted(.dateTime.weekday(.wide).day().month(.wide)))
        }
        guard !weekdays.isEmpty else { return "Pick the days you train" }
        let names = Calendar.current.shortWeekdaySymbols
        let days = weekdays.sorted().map { names[$0 % 7] }.joined(separator: ", ")
        let n = dates.count
        let timing = includesTime ? String(localized: " at \(time.formatted(date: .omitted, time: .shortened))") : ""
        return String(localized: "\(days)\(timing) · \(n) sessions over \(weeks) weeks")
    }
}

/// The controls for a `NoopFitnessRepeatPlan`, shared by the plan sheet and the routine editor.
struct NoopFitnessRepeatEditor: View {
    @Binding var plan: NoopFitnessRepeatPlan

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            NoopTabs(options: [("Every week", true), ("Once", false)], selection: $plan.weekly)

            if plan.weekly {
                HStack(spacing: 6) {
                    ForEach(1...7, id: \.self) { d in
                        let on = plan.weekdays.contains(d)
                        Button {
                            noopWithAnimation(NoopMotion.swap) { if on { plan.weekdays.remove(d) } else { plan.weekdays.insert(d) } }
                        } label: {
                            Text(NoopWeekdayText.initial(d % 7 + 1))
                                .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                                .foregroundStyle(on ? NoopHTMLColor.canvas : NoopHTMLColor.inkSoft)
                                .frame(maxWidth: .infinity).frame(minHeight: 42)
                                .background(on ? NoopHTMLColor.ink : Color.white.opacity(0.06), in: Circle())
                        }
                        .buttonStyle(NoopHTMLPressStyle())
                        .accessibilityLabel(Calendar.current.weekdaySymbols[d % 7])
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                .sensoryFeedback(.selection, trigger: plan.weekdays)
                HStack {
                    Text("For").font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                    Spacer()
                    ForEach([4, 8, 12, 26], id: \.self) { w in
                        Button { plan.weeks = w } label: {
                            Text("\(w) wk").font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                                .foregroundStyle(plan.weeks == w ? NoopHTMLColor.canvas : NoopHTMLColor.inkSoft)
                                .padding(.horizontal, 11).frame(minHeight: 30)
                                .background(plan.weeks == w ? NoopHTMLColor.ink : Color.white.opacity(0.06), in: Capsule())
                        }
                        .buttonStyle(NoopHTMLPressStyle())
                        .accessibilityAddTraits(plan.weeks == w ? .isSelected : [])
                    }
                }
                DatePicker("Starting", selection: $plan.start, in: Calendar.current.startOfDay(for: Date())..., displayedComponents: .date)
                    .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
            } else {
                DatePicker("Day", selection: $plan.once, in: Calendar.current.startOfDay(for: Date())..., displayedComponents: .date)
                    .datePickerStyle(.graphical)
            }
            NoopToggleRow(title: "Set a time", isOn: $plan.includesTime)
            if plan.includesTime {
                DatePicker("Time", selection: $plan.time, displayedComponents: .hourAndMinute)
                    .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
            }
            Text(plan.summary.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption, weight: .medium)).foregroundStyle(NoopHTMLColor.volt)
                .fixedSize(horizontal: false, vertical: true)
        }
        .tint(NoopHTMLColor.volt)
        .colorScheme(.dark)
    }

}

/// "Plan a routine": which one, and when.
struct NoopFitnessPlanSheet: View {
    let routines: [NoopFitnessSnapshot.Routine]
    var fixedRoutineID: String? = nil
    var day: Date? = nil
    /// The routine's upcoming sessions when changing its schedule: the sheet opens on their pattern and
    /// saving replaces them, rather than adding a second set of dates beside them.
    var replacing: [NoopFitnessSettings.Plan] = []
    @Environment(NoopFitnessSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss
    @State private var routineID: String?
    @State private var plan = NoopFitnessRepeatPlan()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if fixedRoutineID == nil {
                    VStack(alignment: .leading, spacing: 8) {
                        NoopSectionLabel("Routine")
                        if routines.isEmpty {
                            Text("Build a routine first; then it can go on the calendar.")
                                .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                        }
                        ForEach(routines) { r in
                            let on = routineID == r.id
                            Button { noopWithAnimation(NoopMotion.swap) { routineID = r.id } } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: on ? "checkmark.circle.fill" : "circle")
                                        .font(.system(size: 19)).foregroundStyle(on ? AnyShapeStyle(NoopHTMLColor.volt) : AnyShapeStyle(NoopQuietInk(.muted)))
                                        .accessibilityHidden(true)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(r.name.noopLocalized).font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                                        Text("\(String(localized: "\(r.exercises) exercises")) · \(String(localized: "\(r.sets) sets"))").font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                                    }
                                    Spacer()
                                }
                                .padding(13)
                                .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous)
                                    .strokeBorder(on ? NoopHTMLColor.volt.opacity(0.6) : NoopHTMLColor.border, lineWidth: on ? 1 : 0.5))
                            }
                            .buttonStyle(NoopHTMLPressStyle())
                            .accessibilityAddTraits(on ? .isSelected : [])
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    NoopSectionLabel("When")
                    NoopFitnessRepeatEditor(plan: $plan)
                        .padding(16)
                        .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
                }
                Button(action: save) {
                    Text("Add to calendar").font(NoopHTMLFont.sans(NoopType.body, weight: .semibold)).foregroundStyle(NoopHTMLColor.voltInk)
                        .frame(maxWidth: .infinity).frame(minHeight: 54)
                        .background(NoopHTMLColor.volt.opacity(canSave ? 1 : 0.4), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
                .buttonStyle(NoopHTMLPressStyle())
                .disabled(!canSave)
            }
            .padding(.horizontal, 20).padding(.bottom, 20).padding(.top, 12)
        }
        .noopSheetHeader {
            NoopSheetHeader(title: "Plan a routine") { dismiss() }
        }
        .background(NoopCanvasFill())
        .onAppear {
            routineID = fixedRoutineID ?? routineID ?? routines.first?.id
            if let day {
                plan.weekly = false
                plan.once = day
                let wd = (Calendar.current.component(.weekday, from: day) + 5) % 7 + 1
                plan.weekdays = [wd]
                plan.start = Calendar.current.startOfDay(for: day)
            }
            if let first = replacing.first, let last = replacing.last {
                let cal = Calendar.current
                plan.weekly = replacing.count > 1
                plan.once = first.date
                plan.weekdays = Set(replacing.map { (cal.component(.weekday, from: $0.date) + 5) % 7 + 1 })
                plan.start = cal.startOfDay(for: first.date)
                plan.includesTime = first.includesTime != false
                if plan.includesTime { plan.time = first.date }
                let weeks = (cal.dateComponents([.day], from: plan.start, to: last.date).day ?? 0) / 7 + 1
                plan.weeks = [4, 8, 12, 26].first { $0 >= weeks } ?? 26
            }
        }
    }

    private var canSave: Bool { routineID != nil && plan.isValid && !plan.dates.isEmpty }

    private func save() {
        guard let id = routineID else { return }
        let name = routines.first { $0.id == id }?.name ?? String(localized: "Routine")
        if !replacing.isEmpty { settings.removeUpcoming(routineID: id) }
        settings.schedule(routineID: id, name: name, dates: plan.dates, includesTime: plan.includesTime)
        dismiss()
    }
}
#endif
