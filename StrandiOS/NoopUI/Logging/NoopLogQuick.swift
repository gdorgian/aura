import SwiftUI
import StrandAnalytics
import StrandTraining
import WhoopStore

// MARK: - Biscuit's sheet, the logging half
//
// Opens ready to type, with the field at the thumb and results growing up from it. Above it, your usuals:
// a tap logs now, a hold offers more. At the top, what the day holds so far and the way to the Timeline.
// Nothing here ever waits on a model.

struct NoopLogQuick<Actions: View>: View {
    var navigation: NoopNavigation
    /// Found by name like anything else, with a way to start one as well as to log one.
    var routines: [NoopFitnessSnapshot.Routine] = []
    var startRoutine: ((NoopFitnessSnapshot.Routine) -> Void)? = nil
    /// A sport found by name starts too (a walk, a run, a ride), through the same goal sheet as its tile.
    var startSport: ((String) -> Void)? = nil
    /// The routine that has waited longest, offered when there is room for it.
    var nextRoutine: NoopFitnessSnapshot.Routine? = nil
    /// A moment on the Timeline (its +): everything logged here lands at that time and on its day. Nil is now.
    var at: Date? = nil
    /// A later hour on the Timeline: what is picked or typed is planned for then, not logged (15 Nov 2026: one Add
    /// sheet for the Timeline's every +, planning included).
    var plan: ((LogItem?, String) -> Void)? = nil
    /// The row under the tiles, told how many journal questions are left.
    @ViewBuilder var actions: (Int) -> Actions
    @Environment(Repository.self) private var repo
    @Environment(AppModel.self) private var app
    @Environment(ProfileStore.self) private var profile
    @AppStorage(NoopLogPrefs.cupKey) private var cupMl = 250
    @AppStorage(NoopLogPrefs.pinnedKey) private var pinnedRaw = ""
    @AppStorage(NoopLogPrefs.hiddenKey) private var hiddenRaw = ""
    @AppStorage(NoopJournalPrefs.enabledKey) private var enabledRaw = ""
    @State private var customs = JournalCatalogStore()

    @State private var text = ""
    // Each opens with what the sheet showed last time, so nothing swaps in as it rises (5 Dec 2026).
    @State private var learned: [String]? = NoopLogSheetMemory.learned
    @State private var weighInDue = false
    @State private var todayRows: [LogEntryRow] = NoopLogSheetMemory.rows
    /// Today's sessions. A workout is part of the day, so the card counts it like anything logged.
    @State private var todayWorkouts: [WorkoutRow] = NoopLogSheetMemory.workouts
    @State private var justLogged: (id: UUID, label: String, rows: [LogEntryRow], names: [String])?
    /// What the on-device model read, for the text in `modelFor`. Only ever adds rows.
    @State private var modelRows: [(item: LogItem, parsed: LogInput.Parsed)] = []
    @State private var modelFor = ""
    /// A session with no length said: the sheet asks for it rather than making one up.
    @State private var askingLength: NoopIdentifiedSport?
    @State private var loggedWorkout: WorkoutRow?
    /// Rows already logged from what is typed, so "coffee, yoga" can be logged one tap at a time.
    @State private var doneFromText: Set<String> = []
    /// The row waiting on the length sheet.
    @State private var awaitingLength: LogItem?
    /// A meal opens the food sheet, which asks what it was and what it came to.
    @State private var addingFood = false
    /// Food tracking off: no food rows, camera or Nutrition here; a typed food logs as a plain item.
    @AppStorage(NoopFood.key) private var foodOn = true
    /// Water tracking off: no water tile, row or entry here.
    @AppStorage(NoopHydration.key) private var waterOn = true
    @AppStorage(AppModel.cycleAwarenessKey) private var cycleOn = false
    /// The cycle log, opened by "Period day".
    @State private var loggingCycle = false
    /// What was typed, carried into the food sheet's search.
    @State private var foodName = ""
    /// The typed text read as foods on the phone (`MealReader`), for the text it was read from.
    @State private var meal: MealReader.Reading?
    @State private var mealFor = ""
    @State private var checkingMeal: MealCheck?
    /// The food camera (9 Nov 2026): barcode and label for everyone, a photo of the plate with an AI that sees.
    @State private var showingCamera = false
    @State private var cameraScan: NoopCameraHandoff?
    @State private var cameraPhoto: NoopCameraHandoff?
    /// Picks and your own words, kept on the phone. `logged` adds what the history says on top.
    @State private var habits = LogHabits()
    @State private var logged: [String: Int] = NoopLogSheetMemory.logged
    /// The last pick and the words it was for, so Undo can unteach them.
    @State private var lastPick: (item: LogItem, query: String)?
    @FocusState private var typing: Bool
    /// The sheet is on its way out. What it shows holds still from then on: the keyboard leaves with it,
    /// and nothing that waits for the keyboard to be down may come in on the way.
    @State private var closing = false
    @State private var tallyEditing = false

    /// The day you are in, which after midnight is still yesterday's until you sleep (`NoopCycleDay`).
    /// A typed clock time ("at 8:00", "at 0:10") is a time on this day too.
    private var today: String { at.map { NoopCycleDay.day(for: $0) } ?? NoopCycleDay.today(repo) }
    /// The time a log here carries: the Timeline's hour, or now.
    private var moment: Date { at ?? Date() }
    private func ids(_ raw: String) -> [String] { raw.split(separator: "\n").map(String.init) }

    private var ownItems: [LogItem] {
        customs.items.filter { $0.custom && !$0.hidden }.map { LogCatalog.custom(question: $0.canonical) }
    }

    private var allItems: [LogItem] {
        LogCatalog.items.filter { !LogCatalog.automatic.contains($0.id) && (waterOn || $0.id != "water") }
            + (cycleOn ? [CycleLog.logItem] : []) + ownItems
            + NoopLogActivity.sports + routines.map(NoopLogActivity.item(routine:))
    }

    private var usuals: [LogItem] {
        let hidden = Set(ids(hiddenRaw))
        return LogTimeline.dock(pinned: ids(pinnedRaw), learned: (learned ?? LogTimeline.starterUsuals).filter { !hidden.contains($0) })
            .map(NoopLogDisplay.item)
            .filter { (waterOn || $0.id != "water") && (cycleOn || $0.id != CycleLog.periodItem) }
    }

    /// Your usuals, with the weigh-in first while it is due. It leaves once you have weighed.
    private var tiles: [LogItem] {
        var list = usuals
        // On an experiment's "on" night its item leads, so doing it is one tap (9 Nov 2026).
        if let e = ExperimentStore.shared.running(today: today), let item = LogCatalog.item(id: e.plan.itemID) {
            let night = ExperimentSchedule.night(on: today, plan: e.plan)
            let on: Bool = if case .on = night { true } else if case .washout(.on) = night { true } else { false }
            if on { list = [item] + list.filter { $0.id != item.id }.prefix(7) }
        }
        guard weighInDue, let weight = LogCatalog.item(id: "weight") else { return list }
        return [weight] + list.filter { $0.id != weight.id }.prefix(7)
    }

    /// What today holds, newest first. Rows arrive in the order they were written, so two logged in the
    /// same second keep that order and the later one leads.
    private var todayLogged: [LogEntryRow] {
        todayRows.filter { $0.answer != false && !LogCatalog.automatic.contains($0.item) && !LogBook.isFilled($0) && (waterOn || $0.item != "water") }
            .enumerated()
            .sorted { ($0.element.start ?? 0, $0.offset) > ($1.element.start ?? 0, $1.offset) }
            .map(\.element)
    }

    private var results: [(item: LogItem, parsed: LogInput.Parsed)] {
        // A routine's name is yours, so no model can know it: "did lower b today" is found here.
        let said = typed.lowercased()
        let named = RoutineNameMatch.matches(typed, names: routines.map(\.name))
            .map { (item: NoopLogActivity.item(routine: routines[$0]), parsed: LogInput.parse(typed, nowMinute: 0)) }
        var known = habits
        known.usage.merge(logged, uniquingKeysWith: +)
        // A sentence is the model's to read: matching its words one by one finds "weed" in "week". What only
        // this phone knows still counts: your own items, and the words you taught it.
        let found = readsAsSentence
            ? (ownItems.filter { said.contains($0.name.lowercased()) } + allItems.filter { habits.score(said, $0) > 0 })
                .map { (item: $0, parsed: LogInput.parse(typed, nowMinute: 0)) }
            : LogInput.results(text, items: allItems, habits: known).filter { hit in !named.contains { $0.item.id == hit.item.id } }
        // A place named outright is what was meant; the near matches for its words are noise.
        guard !namesPlace(in: typed) else { return named }
        // Sets typed with their counts ("30 push-ups 20 squats") lead, one row each with its number.
        let tallies: [(item: LogItem, parsed: LogInput.Parsed)] = Tally.parse(typed).compactMap { entry in
            LogCatalog.item(id: entry.exercise.itemID).map {
                (item: $0, parsed: LogInput.Parsed(amount: Double(entry.amount), unit: entry.exercise.unit))
            }
        }
        let rest = (named + found).filter { hit in tallies.isEmpty || !Tally.isTally(hit.item.id) }
        return (tallies + rest).filter { !doneFromText.contains($0.item.id) }
    }
    private var typed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    /// Sets typed with their counts ("30 push-ups 20 squats"): their rows say it all, so no food, guess or new entry.
    private var typedSets: Bool { !Tally.parse(typed).isEmpty }
    private var readsAsSentence: Bool { LogInput.isSentence(typed) && NoopLogModels.current?.isAvailable == true }
    /// A name of your own, without the "10 min" that belongs to the entry.
    private var ownName: String {
        let parsed = LogInput.parse(typed, nowMinute: 0)
        return parsed.query.isEmpty ? typed : parsed.query.noopCapitalizedFirst
    }
    private var isQuestion: Bool { LogInput.isQuestion(text) }
    private var journalLeft: Int {
        let answered = Set(todayRows.map(\.item))
        return NoopJournalPrefs.ids(enabledRaw).filter { !answered.contains($0) && !LogCatalog.automatic.contains($0) }.count
    }

    /// What can be picked without typing: the next routine, the tally strip, the tiles and the small row.
    @ViewBuilder private var picks: some View {
        if !typing, !closing, let nextRoutine, let startRoutine { nextLine(nextRoutine, start: startRoutine) }
        if plan == nil { NoopTallyStrip(todayRows: todayRows, editing: $tallyEditing) { item, parsed in log(item, parsed) } }
        grid
        actions(journalLeft)
    }

    var body: some View {
        VStack(spacing: NoopSpace.m) {
            todayCard
            if typed.isEmpty, foodOn, eatenToday > 0 { nutritionStrip.transition(.opacity.combined(with: .move(edge: .top))) }
            if typed.isEmpty {
                // One layout, held to the field: the picks sit at the bottom when they fit and scroll when the
                // keyboard leaves them too little room. Two layouts (fit, else scroll) swapped mid-rise as the
                // keyboard came up, and the picks jumped.
                ScrollView {
                    VStack(spacing: NoopSpace.m) { picks }
                }
                .defaultScrollAnchor(.bottom)
                .scrollBounceBehavior(.basedOnSize)
                // The picks fade out under the today card rather than end on a hard edge.
                .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.06)],
                                     startPoint: .top, endPoint: .bottom))
            } else {
                ScrollView {
                    resultRows.frame(maxWidth: .infinity)
                }
                .defaultScrollAnchor(.bottom)
                .scrollDismissesKeyboard(.interactively)
            }
            field
        }
        .background(NoopKeyboardLeavesWithSheet { closing = true })
        .animation(noopReduceMotion ? nil : NoopMotion.settle, value: typed.isEmpty)
        // Tally edit mode ends on any tap elsewhere, like the home screen.
        .contentShape(Rectangle())
        .simultaneousGesture(TapGesture().onEnded { if tallyEditing { tallyEditing = false } })
        .onChange(of: text) { doneFromText = [] }
        .sheet(isPresented: $addingFood, onDismiss: { foodName = "" }) {
            NoopFoodAISheet(day: today, startingAt: at, startingText: foodName, onDone: {
                Task { await load(); navigation.logRevision += 1 }
            })
            .environment(repo)
            .noopSheet()
        }
        .sheet(isPresented: $loggingCycle) {
            NoopCycleLogSheet(day: today) {
                Task { await load(); navigation.logRevision += 1 }
            }
            .environment(repo)
            .noopSheet()
        }
        .sheet(item: $askingLength) { sport in
            NoopManualWorkoutSheet(sport: sport.name, startingAt: at) { row, _ in
                let item = awaitingLength
                awaitingLength = nil
                saveWorkout(row, label: item?.name, from: item)
            }
                .environment(repo)
                .noopSheet()
        }
        .task {
            if navigation.opensFoodSheet {
                navigation.opensFoodSheet = false
                if foodOn { addingFood = true } else { await raiseKeyboard() }
            } else {
                await raiseKeyboard()
            }
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("--noop-food-camera") { showingCamera = true }
            #endif
            await load()
            weighInDue = await repo.weighInDue()
            await NoopLogModels.current?.prewarm()
        }
        // Its clock moved to another day: the card shows that one.
        .onChange(of: today) { Task { await load() } }
        // The rows above are already there; this can only add to them, and a newer keystroke cancels it.
        .task(id: typed) { await askModel() }
        .task(id: typed) { await readMeal() }
        .fullScreenCover(isPresented: $showingCamera) {
            NoopFoodCamera(canPhotograph: FoodAI.canPhotograph) { result in
                if case .photo = result { cameraPhoto = NoopCameraHandoff(result: result) } else { cameraScan = NoopCameraHandoff(result: result) }
            }
        }
        .sheet(item: $cameraScan) { handoff in
            NoopFoodAISheet(day: today, startingAt: at, onDone: {
                Task { await load(); navigation.logRevision += 1 }
            }, startingScan: handoff.result)
            .environment(repo)
            .noopSheet()
        }
        .sheet(item: $cameraPhoto) { handoff in
            NoopFoodAISheet(day: today, startingAt: at, onDone: {
                Task { await load(); navigation.logRevision += 1 }
            }, startingPhoto: handoff.photo)
            .environment(repo)
            .noopSheet()
        }
        .sheet(item: $checkingMeal) { check in
            NoopFoodAISheet(day: today, startingAt: at, startingText: check.text, initialItems: check.reading.items,
                            unknown: check.reading.unknown, onDone: {
                text = ""
                Task { await load(); navigation.logRevision += 1 }
            })
            .environment(repo)
            .noopSheet()
        }
    }

    // MARK: Today

    /// What today's food came to, from the day log's own rows (no extra read).
    private var eatenToday: Double {
        todayRows.filter { $0.item == FoodLog.item }.reduce(0) { $0 + ($1.amount ?? 0) }
    }

    /// The way to the Nutrition page, once there is food to show there.
    private var nutritionStrip: some View {
        Button { open(.nutrition) } label: {
            HStack(spacing: 10) {
                Image(systemName: "fork.knife")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(LogCatalog.food.tint)
                    .accessibilityHidden(true)
                Text(onAnotherDay.map { String(localized: "\(Int(eatenToday.rounded()).formatted()) kcal eaten on \($0)") }
                     ?? String(localized: "\(Int(eatenToday.rounded()).formatted()) kcal eaten today"))
                    .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.ink)
                    .monospacedDigit()
                    .contentTransition(.numericText(value: eatenToday))
                Spacer(minLength: 0)
                Text("Nutrition".noopLocalized)
                    .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.blueLight)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(NoopHTMLColor.blueLight)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, NoopSpace.cardPadding)
            .frame(height: 44)
            .background(Color.white.opacity(0.05), in: Capsule())
        }
        .buttonStyle(NoopHTMLPressStyle())
        .padding(.top, NoopSpace.xs)
    }

    private var noopReduceMotion: Bool { UIAccessibility.isReduceMotionEnabled }

    /// One card for "what did I just do" and the way to see it all: the last thing logged, its time, how
    /// many today, Undo while it can still be taken back, and the Timeline.
    private var todayCard: some View {
        let last = todayLogged.first
        let workout = todayWorkouts.max { $0.endTs < $1.endTs }
        // Whichever happened last: a session finishes at its end.
        let showsWorkout = workout.map { $0.endTs >= (last?.start ?? 0) } ?? false
        let item = last.map { NoopLogDisplay.item($0.item) }
        let count = todayLogged.count + todayWorkouts.count
        let name = showsWorkout ? workout.map { WorkoutSource.displaySport($0.sport) } : last.map(NoopLogDisplay.name)
        let at = showsWorkout ? workout?.endTs : last?.start
        return HStack(spacing: 12) {
            // A food that was just logged shows its own picture (🍌), as the timeline does.
            if !showsWorkout, last?.item == FoodLog.item, let food = justLogged?.label ?? last.map(NoopLogDisplay.name),
               NoopFoodIcon.knows(food) {
                NoopFoodIcon(id: nil, name: food, size: 40)
                    .accessibilityHidden(true)
            } else {
                NoopLogTile(symbol: showsWorkout ? NoopFitnessCardioLive.symbol(for: workout?.sport ?? "") : item?.symbol ?? "sun.max",
                            tint: showsWorkout ? NoopHTMLColor.blue : item?.tint ?? NoopHTMLColor.muted, side: 40,
                            picture: showsWorkout ? nil : item?.picture)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(justLogged?.label ?? name ?? String(localized: "Nothing logged yet"))
                    .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.ink)
                    .lineLimit(1).minimumScaleFactor(0.85)
                    .contentTransition(.opacity)
                Text(todayLine(at, count: count))
                    .font(NoopHTMLFont.sans(NoopType.caption))
                    .foregroundStyle(NoopHTMLColor.copy)
                    .monospacedDigit()
                    .lineLimit(1)
                    .contentTransition(.numericText())
            }
            Spacer(minLength: 4)
            if let justLogged {
                Button("Undo") { undo(justLogged) }
                    .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.blueLight)
                    .frame(minWidth: 44, minHeight: 44)
                    .buttonStyle(NoopPlainHitStyle())
                    .transition(.opacity)
            }
            Button {
                typing = false
                navigation.afterAddSheet { navigation.push(.journal) }
            } label: {
                Text("Timeline").lineLimit(1).minimumScaleFactor(0.8)
                    .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.ink)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 36)
                    .background(Color.white.opacity(0.08), in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(NoopHTMLPressStyle())
            .frame(minHeight: 44)
            .accessibilityHint("Opens today's timeline")
        }
        .padding(.leading, 12).padding(.trailing, 10).padding(.vertical, 10)
        .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous).strokeBorder(NoopHTMLColor.border, lineWidth: 0.5))
        .animation(noopReduceMotion ? nil : NoopMotion.settle, value: justLogged?.id)
    }

    /// "Sat, Nov 14" when Add was opened on another day's hour (the Timeline's +), so nothing says "today" of it.
    private var onAnotherDay: String? {
        guard at != nil, today != NoopCycleDay.today(repo), let date = NoopCycleDay.date(today) else { return nil }
        return date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }

    private func todayLine(_ at: Int?, count: Int) -> String {
        if justLogged != nil { return onAnotherDay.map { String(localized: "Logged · \(count) on \($0)") } ?? String(localized: "Just now · \(count) today") }
        guard count > 0 else { return String(localized: "Tap a tile or type below") }
        let time = at.map { Date(timeIntervalSince1970: TimeInterval($0)).formatted(date: .omitted, time: .shortened) }
        return [time, onAnotherDay.map { String(localized: "\(count) on \($0)") } ?? String(localized: "\(count) today")].compactMap { $0 }.joined(separator: " · ")
    }

    private func nextLine(_ routine: NoopFitnessSnapshot.Routine, start: @escaping (NoopFitnessSnapshot.Routine) -> Void) -> some View {
        HStack(spacing: 10) {
            NoopLogTile(symbol: "dumbbell", tint: NoopHTMLColor.volt)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text("Next")
                    .font(NoopHTMLFont.sans(NoopType.caption))
                    .foregroundStyle(NoopHTMLColor.copy)
                Text(routine.name.noopLocalized)
                    .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.ink)
                    .lineLimit(1).minimumScaleFactor(0.85)
            }
            Spacer(minLength: 0)
            NoopActionButton(title: "Start", size: .small, fullWidth: false) { start(routine) }
                                .environment(\.noopAccent, Self.startAccent)
        }
        .noopLogPill()
        .transition(.opacity)
    }

    private var field: some View {
        HStack(spacing: 8) {
            Image(systemName: "sparkle.magnifyingglass")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(NoopHTMLColor.blueLight)
                .accessibilityHidden(true)
            TextField(plan == nil ? "Log anything… 2 beers, 20 min sauna" : "Plan anything… a run, sauna, answer emails", text: $text)
                .font(NoopHTMLFont.sans(NoopType.subhead))
                .foregroundStyle(NoopHTMLColor.ink)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($typing)
                .submitLabel(.go)
                .onSubmit(submit)
            if text.isEmpty, foodOn {
                Button { typing = false; showingCamera = true } label: {
                    Image(systemName: "camera.viewfinder")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(NoopHTMLColor.blueLight)
                        .frame(width: 36, height: 36)
                }
                .buttonStyle(NoopPlainHitStyle())
                .accessibilityLabel(FoodAI.canPhotograph ? "Food camera: photo, barcode or label" : "Scan a barcode or label")
                .transition(.opacity)
            }
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(NoopQuietInk())
                        .frame(width: 32, height: 32)
                }
                .buttonStyle(NoopPlainHitStyle())
                .accessibilityLabel("Clear")
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 50)
        .background(Color.white.opacity(0.07), in: Capsule())
    }

    private var grid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 4), spacing: 14) {
            ForEach(tiles) { item in tile(item) }
        }
    }

    private func tile(_ item: LogItem) -> some View {
        let count = todayRows.filter { $0.item == item.id && $0.answer != false }.count
        let isWater = item.id == "water"
        return Button { log(item, LogInput.Parsed()) } label: {
            VStack(spacing: 7) {
                NoopLogTile(symbol: item.symbol, tint: item.tint, side: 44, picture: item.picture)
                    .symbolEffect(.bounce, value: count)
                    .overlay(alignment: .topTrailing) {
                        if count > 1 {
                            Text("\(count)")
                                .font(NoopHTMLFont.sans(11, weight: .bold))
                                .foregroundStyle(NoopHTMLColor.ink)
                                .monospacedDigit()
                                .padding(.horizontal, 5)
                                .frame(minWidth: 18, minHeight: 18)
                                .background(NoopThemeFill(part: .raised), in: Capsule())
                                .overlay(Capsule().strokeBorder(NoopHTMLColor.borderStrong, lineWidth: 0.5))
                                .offset(x: 6, y: -6)
                        }
                    }
                Text(isWater ? String(localized: "+\(cupMl) ml") : item.id == "weight" ? String(localized: "Weigh in") : item.name.noopLocalized)
                    .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .medium))
                    .foregroundStyle(NoopHTMLColor.inkSoft)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(NoopHTMLPressStyle())
        .contextMenu {
            if isWater {
                Section("Your usual drink") {
                    ForEach(NoopLogPrefs.cupSizes, id: \.self) { ml in
                        Button { cupMl = ml } label: { Label("\(ml) ml", systemImage: cupMl == ml ? "checkmark" : "drop") }
                    }
                }
            }
            ForEach(LogCatalog.options(for: item.id)) { option in
                Button(option.label) { log(item, LogInput.Parsed(amount: option.amount, unit: option.unit, minutes: option.minutes, note: option.note)) }
            }
            Divider()
            if ids(pinnedRaw).contains(item.id) {
                Button("Unpin", systemImage: "pin.slash") { pinnedRaw = ids(pinnedRaw).filter { $0 != item.id }.joined(separator: "\n") }
            } else {
                Button("Pin to the front", systemImage: "pin") { pinnedRaw = (ids(pinnedRaw) + [item.id]).joined(separator: "\n") }
                Button("Hide this suggestion", systemImage: "eye.slash") { hiddenRaw = (ids(hiddenRaw) + [item.id]).joined(separator: "\n") }
            }
        }
        .accessibilityLabel(isWater ? String(localized: "Log water, \(cupMl) millilitres") : String(localized: "Log \(item.name.noopLocalized)"))
        .accessibilityValue(count > 0 ? String(localized: "\(count) today") : "")
    }

    @ViewBuilder private var resultRows: some View {
        VStack(spacing: 8) {
            ForEach(places(in: typed)) { place in destinationRow(place) }
            ForEach(shownResults, id: \.item.id) { result in
                Button { log(result.item, result.parsed) } label: {
                    HStack(spacing: 10) {
                        NoopLogTile(symbol: result.item.symbol, tint: result.item.tint, picture: result.item.picture)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(result.item.name.noopLocalized)
                                .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                                .foregroundStyle(NoopHTMLColor.ink)
                            if let line = LogInput.describe(result.parsed, clock: NoopLogDisplay.minuteClock) {
                                Text(line.noopLocalized)
                                    .font(NoopHTMLFont.sans(NoopType.caption))
                                    .foregroundStyle(NoopHTMLColor.copy)
                                    .monospacedDigit()
                            }
                        }
                        Spacer(minLength: 0)
                        if let routine = routine(result.item), let startRoutine {
                            NoopActionButton(title: "Start", size: .small, fullWidth: false) { startRoutine(routine) }
                                .environment(\.noopAccent, Self.startAccent)
                        } else if NoopLogActivity.isSport(result.item), let startSport {
                            NoopActionButton(title: "Start", size: .small, fullWidth: false) { startSport(result.item.name) }
                                .environment(\.noopAccent, Self.startAccent)
                        }
                        NoopFitnessIconGlyph(glyph: .plus, compact: true)
                            .accessibilityHidden(true)
                    }
                    .noopLogPill()
                }
                .buttonStyle(NoopHTMLPressStyle())
            }
            ForEach(teachRows) { item in
                Button { log(item, LogInput.parse(typed, nowMinute: 0)) } label: {
                    HStack(spacing: 10) {
                        NoopLogTile(symbol: item.symbol, tint: item.tint, picture: item.picture)
                            .accessibilityHidden(true)
                        Text(item.name.noopLocalized)
                            .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                            .foregroundStyle(NoopHTMLColor.ink)
                        Spacer(minLength: 0)
                        NoopFitnessIconGlyph(glyph: .plus, compact: true)
                            .accessibilityHidden(true)
                    }
                    .noopLogPill()
                }
                .buttonStyle(NoopHTMLPressStyle())
                .accessibilityHint("Remembers what you typed as this")
            }
            ForEach(extraRows, id: \.item.id) { result in
                Button { log(result.item, result.parsed) } label: {
                    HStack(spacing: 10) {
                        NoopLogTile(symbol: result.item.symbol, tint: result.item.tint, picture: result.item.picture)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(result.item.name.noopLocalized)
                                .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                                .foregroundStyle(NoopHTMLColor.ink)
                            if let line = LogInput.describe(result.parsed, clock: NoopLogDisplay.minuteClock) {
                                Text(line.noopLocalized)
                                    .font(NoopHTMLFont.sans(NoopType.caption))
                                    .foregroundStyle(NoopHTMLColor.copy)
                                    .monospacedDigit()
                            }
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "sparkles")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(NoopHTMLColor.blueLight)
                            .accessibilityHidden(true)
                    }
                    .noopLogPill()
                }
                .buttonStyle(NoopHTMLPressStyle())
                .transition(.opacity.combined(with: .move(edge: .top)))
                .accessibilityHint("Suggested from what you typed")
            }
            // Whatever is typed can be a food: one row, which opens Find already searching the words (one food row,
            // not a one-tap duplicate beside it).
            if foodOn, !isQuestion, !typedSets, places(in: typed).isEmpty, typed.trimmingCharacters(in: .whitespaces).count >= 2,
               isFood || !namesNonFood {
                Button {
                    typing = false
                    let words = typed.trimmingCharacters(in: .whitespaces)
                    if let plan {
                        plan(nil, words)
                    } else {
                        foodName = words
                        addingFood = true
                    }
                } label: {
                    HStack(spacing: 10) {
                        // A dish the phone has a picture for (khinkali) shows it, though no database knows it yet.
                        NoopFoodIcon(id: nil, name: typed, size: 36)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("\u{201C}\(typed.trimmingCharacters(in: .whitespaces))\u{201D}")
                                .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                                .foregroundStyle(NoopHTMLColor.ink)
                                .lineLimit(1)
                            Text("Log as food, with what's in it".noopLocalized)
                                .font(NoopHTMLFont.sans(NoopType.caption))
                                .foregroundStyle(NoopHTMLColor.copy)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "fork.knife")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(LogCatalog.food.tint)
                            .accessibilityHidden(true)
                    }
                    .noopLogPill()
                }
                .buttonStyle(NoopHTMLPressStyle())
            }
            if !isFood, !typedSets, (results.isEmpty && extraRows.isEmpty) || LogInput.namesNothing(typed, items: allItems), !isQuestion,
               places(in: typed).isEmpty {
                Button(action: addOwn) {
                    HStack(spacing: 10) {
                        NoopLogTile(symbol: LogCatalog.symbol(forName: ownName), tint: LogItem.Group.custom.tint)
                            .accessibilityHidden(true)
                        Text("Add \u{201C}\(ownName)\u{201D}")
                            .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                            .foregroundStyle(NoopHTMLColor.blueLight)
                            .lineLimit(1).minimumScaleFactor(0.85)
                        Spacer(minLength: 0)
                    }
                    .noopLogPill()
                }
                .buttonStyle(NoopHTMLPressStyle())
            }
            // Only a question needs Svea, and only with a key; logging never does.
            if isQuestion, NoopAISwitches.companionOn, app.coach.isConfigured {
                Button {
                    // openSvea closes the add sheet itself and opens the chat once it has gone.
                    navigation.openSvea(configured: app.coach.isConfigured)
                } label: {
                    HStack(spacing: 10) {
                        NoopLogTile(symbol: "bubble.left", tint: NoopHTMLColor.blue)
                            .accessibilityHidden(true)
                        Text("Ask Svea")
                            .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                            .foregroundStyle(NoopHTMLColor.ink)
                        Spacer(minLength: 0)
                    }
                    .noopLogPill()
                }
                .buttonStyle(NoopHTMLPressStyle())
            }
        }
    }

    private func destinationRow(_ place: LogDestination) -> some View {
        let look: (name: String, symbol: String, tint: Color) = switch place {
        case .bloodwork: (String(localized: "Bloodwork"), "drop", NoopHTMLColor.red)
        case .measurements: (String(localized: "Weight and measurements"), "scalemass", NoopHTMLColor.blush)
        case .journal: ("Journal", "moon.stars", NoopHTMLColor.night)
        case .timeline: ("Timeline", "calendar.day.timeline.left", NoopHTMLColor.blue)
        case .nutrition: ("Nutrition", "fork.knife", LogCatalog.food.tint)
        }
        return Button { open(place) } label: {
            HStack(spacing: 10) {
                NoopLogTile(symbol: look.symbol, tint: look.tint)
                    .accessibilityHidden(true)
                Text(look.name.noopLocalized)
                    .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.ink)
                    .lineLimit(1).minimumScaleFactor(0.85)
                Spacer(minLength: 0)
                Text("Open")
                    .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.blueLight)
            }
            .noopLogPill()
        }
        .buttonStyle(NoopHTMLPressStyle())
    }

    /// The field takes focus once the sheet has risen. Focused in the same pass as the sheet
    /// was built, the keyboard's first load held everything back and the + tap answered 600 ms late (phone
    /// profile, 2 Dec 2026). Focused 50 ms in, the load still fell inside the rise; the first open had one frame
    /// of about 150 ms. Now the sheet rises alone and the keyboard follows. Not awaited, so the day's rows load
    /// as before; a sheet already on its way out takes no focus.
    private func raiseKeyboard() async {
        Task {
            try? await Task.sleep(for: NoopSheetCover.rise)
            if !closing { typing = true }
        }
    }

    private func open(_ place: LogDestination) {
        typing = false
        navigation.afterAddSheet {
            switch place {
            case .bloodwork: navigation.enterLabPicker()
            case .measurements: navigation.push(.fitnessBody)
            case .journal:
                navigation.journalOpensOnAnswers = true
                navigation.push(.journal)
            case .timeline: navigation.push(.journal)
            case .nutrition: navigation.push(.nutrition)
            }
        }
    }

    /// Return does the obvious thing: a place opens, a routine named on its own starts, anything else logs.
    private func submit() {
        if let place = places(in: typed).first, results.isEmpty {
            open(place)
        } else if let first = (results + extraRows).first {
            let done = ["did", "done", "finished", "had"].contains { typed.lowercased().hasPrefix($0 + " ") }
            if !done, let routine = routine(first.item), let startRoutine {
                startRoutine(routine)
            } else {
                log(first.item, first.parsed)
            }
        }
    }

    /// Words nothing here knows: your routines and usuals to choose from, and the app remembers the choice.
    private var teachRows: [LogItem] {
        // A food is not a word to teach: its row opens Find.
        guard !isFood, results.isEmpty, extraRows.isEmpty, !isQuestion, typed.count >= 3, !readsAsSentence,
              places(in: typed).isEmpty else { return [] }
        var out = routines.map(NoopLogActivity.item(routine:))
        out += usuals.filter { $0.id != "water" }
        return Array(out.prefix(3))
    }

    /// The model's rows that say something the rules' rows do not.
    private var extraRows: [(item: LogItem, parsed: LogInput.Parsed)] {
        guard modelFor == typed, !isFood, !typedSets else { return [] }
        guard !namesPlace(in: typed) else { return [] }
        let shown = results.map(\.item.id) + Array(doneFromText)
        return modelRows.filter { !shown.contains($0.item.id) && (waterOn || $0.item.id != "water") }
    }

    /// The places the words open, without Nutrition while food tracking is off.
    private func places(in text: String) -> [LogDestination] {
        LogDestination.found(in: text).filter { foodOn || $0 != .nutrition }
    }
    private func namesPlace(in text: String) -> Bool {
        !places(in: text).isEmpty && LogDestination.isNamed(in: text)
    }

    // MARK: Meals typed in words

    /// What is typed reads as food: the food row speaks for it, so your own journal entries of the same name
    /// ("pizza") are not offered beside it.
    private var isFood: Bool {
        guard foodOn else { return false }
        // A dish with a picture of its own (khinkali) is food though no table knows it yet.
        if NoopFoodIcon.knows(typed.trimmingCharacters(in: .whitespaces)) { return true }
        guard mealFor == typed, let meal else { return false }
        return !meal.items.isEmpty
    }

    /// The words are exactly one of your non-food items (Sauna, Nap): no food row beside it.
    private var namesNonFood: Bool {
        let words = typed.trimmingCharacters(in: .whitespaces)
        return results.contains { r in
            ![LogItem.Group.food, .drinks].contains(r.item.group)
                && (r.item.name.localizedCaseInsensitiveCompare(words) == .orderedSame
                    || r.item.aliases.contains { $0.localizedCaseInsensitiveCompare(words) == .orderedSame })
        }
    }

    private var shownResults: [(item: LogItem, parsed: LogInput.Parsed)] {
        guard isFood else { return results }
        return results.filter { $0.item.group != .custom }
    }

    private func readMeal() async {
        let text = typed
        guard foodOn, text.count >= 3, !isQuestion, places(in: text).isEmpty else {
            meal = nil
            return
        }
        try? await Task.sleep(for: .milliseconds(250))
        guard !Task.isCancelled else { return }
        let library = await repo.foodLibrary()
        var reading = await MealReader.read(text, library: library)
        // "the usual", "usual breakfast": the meal the log has learned, as it was logged.
        if let slot = FoodRoutine.usualMeal(in: text, now: moment) {
            guard let usual = await repo.foodSuggestions(day: today, at: moment, meal: slot).usual else {
                meal = nil
                return
            }
            reading = MealReader.Reading(items: usual.foods.map {
                FoodAI.Item(name: $0.name, serving: $0.serving ?? "1 serving", grams: $0.grams, nutrients: $0.nutrients, makeup: $0.makeup)
            }, unknown: [])
        }
        guard !Task.isCancelled, text == typed else { return }
        noopWithAnimation(NoopMotion.settle) {
            meal = reading
            mealFor = text
        }
    }


    private func askModel() async {
        let text = typed
        modelRows = []
        guard let model = NoopLogModels.current, model.isAvailable,
              LogInput.worthAsking(text, ruleResults: results.count) else { return }
        // A pause in typing, not every letter.
        try? await Task.sleep(for: .milliseconds(350))
        guard !Task.isCancelled else { return }
        let items = allItems
        let guesses = await model.read(text, knownItems: items.map(\.name))
        guard !Task.isCancelled, text == typed else { return }
        let rows = LogInput.checked(guesses, text: text, items: items)
        noopWithAnimation(NoopMotion.settle) {
            modelRows = rows
            modelFor = text
        }
    }

    // MARK: Doing

    private func load() async {
        todayRows = await repo.logEntries(day: today)
        let current = NoopCycleDay.today(repo)
        let from = NoopCycleDay.date(today) ?? Calendar.current.startOfDay(for: Date())
        let dayStart = Int(from.timeIntervalSince1970)
        // The current day runs until you sleep; another one ends with its date.
        let dayEnd = today == current ? Int.max : Int((Calendar.current.date(byAdding: .day, value: 1, to: from) ?? from).timeIntervalSince1970)
        todayWorkouts = await repo.workoutRows(days: 2 + NoopCycleDay.shift(key: today, now: Date()), reconcileHrCap: 0)
            .filter { $0.startTs >= dayStart && $0.startTs < dayEnd }
        // Fixed when the sheet opens, so it never reshuffles under a finger; the fresh order is kept for the next open.
        let usualsNow = await repo.logUsuals()
        if learned == nil { learned = usualsNow }
        logged = await repo.logUsage()
        if habits == LogHabits(), let data = UserDefaults.standard.data(forKey: NoopLogPrefs.habitsKey),
           let saved = try? JSONDecoder().decode(LogHabits.self, from: data) { habits = saved }
        // What the next open starts from is always today.
        if today == current { NoopLogSheetMemory.keep(rows: todayRows, workouts: todayWorkouts, learned: usualsNow, logged: logged) }
    }

    private func saveHabits() {
        if let data = try? JSONEncoder().encode(habits) { UserDefaults.standard.set(data, forKey: NoopLogPrefs.habitsKey) }
    }

    private func addOwn() {
        let name = ownName
        if let plan {
            plan(nil, name)
            return
        }
        let cal = Calendar.current.dateComponents([.hour, .minute], from: moment)
        let parsed = LogInput.parse(typed, nowMinute: (cal.hour ?? 0) * 60 + (cal.minute ?? 0))
        customs.addCustom(name)
        let item = LogCatalog.custom(question: name)
        if LogTimeline.fitsTile(item.id), !ids(pinnedRaw).contains(item.id) { pinnedRaw = (ids(pinnedRaw) + [item.id]).joined(separator: "\n") }
        log(item, parsed)
    }

    /// Start is the logging sheet's own blue, whichever page Add was opened from.
    static var startAccent: NoopAccent { .blue }

    private func routine(_ item: LogItem) -> NoopFitnessSnapshot.Routine? {
        guard NoopLogActivity.isRoutine(item) else { return nil }
        return routines.first { NoopLogActivity.item(routine: $0).id == item.id }
    }

    /// A session goes to Fitness. With a length said it is saved now; without one, the sheet asks.
    private func logActivity(_ item: LogItem, _ parsed: LogInput.Parsed) {
        let sport = NoopLogActivity.sport(of: item)
        guard let minutes = parsed.minutes else {
            awaitingLength = item
            askingLength = NoopIdentifiedSport(name: sport)
            return
        }
        let start = parsed.atMinute.flatMap { NoopCycleDay.moment(minute: $0, onDay: today) }
            ?? (at ?? Date().addingTimeInterval(TimeInterval(-minutes * 60)))
        guard let row = WorkoutSource.buildManualRowFromSpan(start: start, end: start.addingTimeInterval(TimeInterval(minutes * 60)),
                                                             sport: sport, avgHr: nil, energyKcal: nil) else {
            awaitingLength = item
            askingLength = NoopIdentifiedSport(name: sport)
            return
        }
        saveWorkout(row, label: item.name, from: item)
    }

    /// Clears the field once nothing typed is left to log.
    private func finished(_ item: LogItem?) {
        let left = results.count + extraRows.count
        guard let item, left > 1 else { text = ""; return }
        doneFromText.insert(item.id)
    }

    private func saveWorkout(_ row: WorkoutRow, label: String? = nil, from item: LogItem? = nil) {
        NoopHaptics.play(.add)
        finished(item)
        Task {
            var row = row
            // A routine keeps its own name, and its sets.
            if let item, NoopLogActivity.isRoutine(item) { row = await NoopLogActivity.saveRoutine(item, row: row, repo: repo) }
            await NoopLogActivity.save(row, repo: repo, app: app)
            await load()
            navigation.logRevision += 1
            let mark = UUID()
            loggedWorkout = row
            noopWithAnimation(NoopMotion.settle) { justLogged = (mark, label ?? row.sport, [], [label ?? row.sport]) }
            try? await Task.sleep(for: .seconds(8))
            if justLogged?.id == mark {
                noopWithAnimation(NoopMotion.settle) { justLogged = nil }
                loggedWorkout = nil
            }
        }
    }

    private func log(_ item: LogItem, _ parsed: LogInput.Parsed) {
        // A Tally set is one entry of reps (or seconds); named without a number, it is your usual set.
        if let e = Tally.exercise(itemID: item.id), parsed.amount == nil || parsed.unit != e.unit || parsed.count != 1 {
            log(item, LogInput.Parsed(amount: parsed.amount ?? Double(NoopTallyPrefs.usual(e)), unit: e.unit,
                                      atMinute: parsed.atMinute))
            return
        }
        if let plan {
            plan(item, item.name)
            return
        }
        let query = LogInput.lookupWords(typed)
        habits.picked(item, query: query)
        lastPick = (item, query)
        saveHabits()
        if NoopLogActivity.isActivity(item) {
            logActivity(item, parsed)
            return
        }
        // The cycle log sets the flow and symptoms.
        if item.id == CycleLog.periodItem {
            typing = false
            loggingCycle = true
            return
        }
        // Without a value these have their own screens, which ask for it.
        if item.id == "weight", parsed.unit != "kg" {
            typing = false
            navigation.bodyOpensMeasuring = true
            navigation.afterAddSheet { navigation.push(.fitnessBody) }
            return
        }
        // With food tracking off a meal is a plain entry, like any other habit.
        if foodOn, item.id == "meal" || item.id == FoodLog.item {
            typing = false
            foodName = ""
            addingFood = true
            return
        }
        if item.id == "mood", parsed.moodScore == nil {
            navigation.afterAddSheet {
                navigation.journalOpensOnAnswers = true
                navigation.push(.journal)
            }
            return
        }
        loggedWorkout = nil
        if let e = Tally.exercise(itemID: item.id), let amount = parsed.amount {
            NoopHaptics.tally()
            NoopTallyPrefs.remember(Int(amount.rounded()), for: e)
        } else {
            NoopHaptics.play(item.id == "water" ? .plop : .add)
        }
        finished(item)
        Task {
            let isWater = item.id == "water"
            let now = Int(moment.timeIntervalSince1970)
            let lasting = parsed.minutes.map { $0 * 60 }
            let said = parsed.atMinute.flatMap { NoopCycleDay.moment(minute: $0, onDay: today) }
            // A time from before this day began files under its own day, as the clock and the food sheet do.
            var day = said.map { NoopCycleDay.day(for: $0) } ?? today
            var start: Int? = said.map { Int($0.timeIntervalSince1970) } ?? now - (at == nil ? (lasting ?? 0) : 0)
            if LogCatalog.nightEvents.contains(item.id) {
                // "Noise at 23:30", told in the morning, was last night's.
                let when = said.map { $0 > Date() ? $0.addingTimeInterval(-86_400) : $0 } ?? moment
                (day, start) = NoopCycleDay.filing(item.id, at: when)
            }
            var made: [LogEntryRow] = []
            for _ in 0..<max(1, parsed.count) {
                made += await repo.addLogEntry(item: item.id, day: day, start: start, end: lasting.flatMap { length in start.map { $0 + length } },
                                               amount: parsed.moodScore.map(Double.init) ?? parsed.amount ?? (isWater ? Double(cupMl) : nil),
                                               unit: parsed.unit ?? (isWater ? "ml" : nil), note: parsed.note, source: .sheet)
            }
            await load()
            navigation.logRevision += 1
            guard !made.isEmpty else { return }
            let mark = UUID()
            let times = parsed.count > 1 ? " ×\(parsed.count)"
                : Tally.exercise(itemID: item.id).flatMap { e in parsed.amount.map { " " + Tally.amountText(Int($0.rounded()), of: e) } } ?? ""
            // Several in a row read as one line, and Undo takes them all back.
            let earlier = justLogged
            let names = (earlier?.names ?? []) + ["\(item.name)\(times)"]
            noopWithAnimation(NoopMotion.settle) {
                justLogged = (mark, names.count > 2 ? String(localized: "\(names.count) things") : names.joined(separator: ", "),
                              (earlier?.rows ?? []) + made, names)
            }
            weighInDue = item.id == "weight" ? false : weighInDue
            // A set that takes the lifetime count past 100, 1,000, 5,000…: the milestone gets its moment.
            if let e = Tally.exercise(itemID: item.id), let amount = parsed.amount {
                let total = await NoopTallyData.reps(repo: repo).filter { $0.key == e.key }.reduce(0) { $0 + $1.amount }
                if let m = Tally.milestone(crossedFrom: total - Int(amount.rounded()), to: total), justLogged?.id == mark {
                    NoopHaptics.play(.milestone)
                    noopWithAnimation(NoopMotion.pop) {
                        justLogged?.label = String(localized: "Milestone · \(e.name.noopLocalized) \(e.seconds ? Tally.holdText(m) : m.formatted())")
                    }
                }
            }
            try? await Task.sleep(for: .seconds(8))
            if justLogged?.id == mark { noopWithAnimation(NoopMotion.settle) { justLogged = nil } }
        }
    }

    private func undo(_ done: (id: UUID, label: String, rows: [LogEntryRow], names: [String])) {
        noopWithAnimation(NoopMotion.settle) { justLogged = nil }
        NoopHaptics.play(.cancel)
        if let lastPick {
            habits.undo(lastPick.item, query: lastPick.query)
            saveHabits()
        }
        lastPick = nil
        Task {
            for row in done.rows { await repo.deleteLogEntry(row) }
            if let workout = loggedWorkout {
                loggedWorkout = nil
                await NoopLogActivity.removeRoutine(row: workout, repo: repo)
                await repo.deleteWorkout(workout)
                NoopFitnessModel.markChanged()
                await repo.refresh(changedSince: Date(timeIntervalSince1970: TimeInterval(workout.startTs)))
                // The day's Effort and calories drop the session it had been scored with.
                await app.intelligence.analyzeRecent()
                NoopFitnessModel.markChanged()
            }
            await load()
            navigation.logRevision += 1
        }
    }
}

/// A typed meal opened for checking before it is logged.
/// What the food camera found, handed to the sheet that takes it from there.
struct NoopCameraHandoff: Identifiable {
    let id = UUID()
    let result: NoopFoodCameraResult
    var photo: UIImage? { if case .photo(let image) = result { image } else { nil } }
}

struct MealCheck: Identifiable {
    let id = UUID()
    let text: String
    let reading: MealReader.Reading
}

/// Sends the keyboard down with its sheet. Left alone, a sheet slides away and the keyboard stays over
/// the page beneath for half a second, then leaves by itself. Here it
/// goes the moment the sheet is certain to close: at once for the close button, and when the finger
/// lets go for a swipe, so it slides down while the sheet finishes. It stays up while the sheet is
/// under a finger, as in Apple's own sheets: dropped when the swipe began, it made the sheet lay out
/// again under the finger and a slow swipe froze for up to a second (phone profile, 2 Dec 2026).
private struct NoopKeyboardLeavesWithSheet: UIViewControllerRepresentable {
    /// Called as the sheet is certain to close, just before the keyboard is sent down.
    let closing: () -> Void

    func makeUIViewController(context: Context) -> Probe { Probe() }
    func updateUIViewController(_ probe: Probe, context: Context) { probe.closing = closing }

    final class Probe: UIViewController {
        var closing: () -> Void = {}

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            guard let coordinator = transitionCoordinator, coordinator.isInteractive else {
                leave()
                return
            }
            coordinator.notifyWhenInteractionChanges { [weak self] context in
                if !context.isCancelled { self?.leave() }
            }
        }

        private func leave() {
            closing()
            view.window?.endEditing(true)
        }
    }
}


/// What the Add sheet showed last, for this launch: the next open starts from it and `load()` only
/// corrects it, so the sheet never rises on "Nothing logged yet" and swaps a moment later.
@MainActor enum NoopLogSheetMemory {
    static var rows: [LogEntryRow] = []
    static var workouts: [WorkoutRow] = []
    /// The tiles' order is kept across launches too, so even the first open after a launch rises with them.
    static var learned: [String]? = store.stringArray(forKey: learnedKey)
    static var logged: [String: Int] = [:]
    private static let learnedKey = "noop.log.sheet.usuals"
    /// No view reads the order from settings: written to the standard store it redrew every `@AppStorage` view
    /// while the sheet was still rising, whenever the usuals had moved since the last open.
    private static let store = UserDefaults.bookkeeping(moving: [learnedKey])

    static func keep(rows: [LogEntryRow], workouts: [WorkoutRow], learned: [String]?, logged: [String: Int]) {
        self.rows = rows; self.workouts = workouts; self.logged = logged
        if learned != self.learned {
            self.learned = learned
            store.set(learned, forKey: learnedKey)
        }
    }
}
