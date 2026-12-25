import SwiftUI
import WhoopStore
import StrandAnalytics

// MARK: - Nutrition
//
// The page answers one question first: "how much more can I eat today, and of what?". The figure is what
// is left of the calorie goal; the three rings under it are protein, carbs and fat. Then eaten against
// burned (the strap measures the burn), the targets and limits, and the day's foods.

struct NoopNutritionScreen: View {
    var navigation: NoopNavigation
    @Environment(Repository.self) private var repo
    @Environment(\.noopTabRootPage) private var tabRootPage
    @Environment(ProfileStore.self) private var profile

    @AppStorage(NoopTheme.key) private var theme = NoopHeroFamily.noop
    @State private var food = FoodLog.Day(foods: [])
    /// The day step `food` was read for. After a step the old day's cards stay dimmed until the new day lands.
    @State private var foodOffset: Int?
    @State private var goals = NutritionGoals.load()
    @State private var editingGoals = false
    @State private var adding = false
    @State private var editing: NoopFoodEdit?
    @Namespace private var zoom
    @State private var showingScore = false
    @State private var showingFacts = false
    @State private var week: [(day: String, kcal: Double)] = []
    @State private var namingMeal = false
    @State private var mealName = ""
    @State private var mealSaved = false
    /// Rings draw in once the page has its numbers, not from an empty first frame.
    /// Always drawn: the page arrives finished, like every tab (one entrance for the app, 11 Nov 2026). Kept as a
    /// value so the slots' fills still animate when the food changes while you watch.
    @State private var drawn = true
    /// Read again each time the page comes back into view (the shell keeps it alive beneath pushed pages).
    @Environment(\.noopVisits) private var visits
    /// False until the first read lands: that read is shown as it is, with no fills or counts.
    @State private var loaded = false
    /// The day's own figures are in. Until then the cards stay out: their starting values are no one's numbers.
    @State private var ready = false

    /// 0 is today; −1 yesterday, back to two months. Past days read and edit the same way (9 Nov 2026).
    @State private var dayOffset = 0
    private var today: String { NoopCycleDay.today(repo) }
    private var day: String {
        guard dayOffset != 0, let start = NoopCycleDay.date(today),
              let d = Calendar.current.date(byAdding: .day, value: dayOffset, to: start) else { return today }
        return Repository.localDayKey(d)
    }

    /// Worked out on load, not on every redraw: it reads two weeks of energy, and the page draws often.
    @State private var targets = NutritionTargets.make(goals: NutritionGoals(), burned: [], bmr24h: nil, weightKg: 75)
    @State private var burnedToday: Double?
    @State private var waterMl: Double = 0
    /// The water screen's need for this day (`hydrationNeed`), so both pages show one goal.
    @State private var waterNeed: Double?
    @State private var trendDays: [NutritionTrendDay] = []
    @State private var showingMyFoods = false

    private func computeTargets() {
        let made = NutritionNow.targets(repo: repo, profile: profile, day: day, goals: goals, maintenance: maintenance)
        targets = made.targets
        if let waterNeed { targets.water = waterNeed }
        burnedToday = made.burnedToday
        #if DEBUG
        // `--noop-burned 2338` stands in for the strap's burn, so the net energy slots can be checked on a simulator.
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "--noop-burned"), i + 1 < args.count, let kcal = Double(args[i + 1]) {
            burnedToday = kcal
        }
        #endif
    }

    private var eaten: Nutrients { food.total }

    @State private var quality = FoodQuality(contributions: [], balance: 0, score: nil, toUnlock: 0)
    @State private var foodBody = FoodBodyReport.empty
    @State private var sharing = false
    /// The page is the wearer's to arrange, as Today is (9 Nov 2026): every card is a slot.
    @State private var layout = NoopPageLayout(page: "nutrition", catalog: NoopNutritionScreen.sections)
    @State private var editingPage = NoopPageEditing()
    @Environment(\.auraDayStore) private var dayStore
    @Environment(AICoachEngine.self) private var coach
    /// Logged food against the weight trend, which checks the strap's burn (read once per open).
    @State private var maintenance: MaintenanceModel.Estimate?
    /// The shown day's "logged everything" mark; nil while unmarked.
    @State private var dayComplete: Bool?
    /// The diet plan's look back at last week (`NoopCheckInSlot`); nil while keeping weight.
    @State private var checkIn: NoopCheckIn?
    /// A session that ended in the last two hours, for the protein card.
    @State private var trained: (end: Int, sport: String)?
    /// The intake slots (11 Nov 2026): today's caffeine, alcohol and the wearer's usual day.
    @State private var caffeineDoses: [(hour: Double, mg: Double)] = []
    @State private var caffeineUnknown = 0
    @State private var drinks = 0
    @State private var dryDays = 0
    @State private var routine = (bedtime: 23 * 60, wake: 7 * 60)
    private let stacks = NoopStacksStore.shared

    var body: some View {
        let _ = NoopAutoScroll.logsBodies ? Self._printChanges() : ()
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "--noop-food-mock"), i + 1 < args.count {
            Color.clear.fullScreenCover(isPresented: .constant(true)) {
                if args[i + 1] == "u" { NoopFoodFlowMock() } else if ["d", "e", "f"].contains(args[i + 1]) { NoopFoodConceptMock(option: args[i + 1]) } else { NoopFoodLayoutMock(option: args[i + 1]) }
            }
        } else if let i = args.firstIndex(of: "--noop-nutrition-concept"), i + 1 < args.count {
            NoopNutritionConceptScreen(option: args[i + 1])
        } else {
            page
        }
        #else
        page
        #endif
    }

    private var page: some View {
        NoopScreen(topInset: 58, columns: true) {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    // A tab of its own since 9 Nov 2026: the chevron unless it is the tab's own page (when another
                    // page is the fourth tab, a widget can open Nutrition alone, and it still needs a way back).
                    if !(tabRootPage || navigation.isTabRoot) {
                        Act2BackBar(label: "Nutrition") { navigation.back(or: .today) }
                    } else {
                        HStack { NoopBackTitle("Nutrition"); Spacer() }
                    }
                    // On the closed iPhone Duo the day's arrows and Share stand in the status column
                    // (`noopColumnActions`); the day's name stays here.
                    NoopNutritionColumnDay { dayLabel }
                    NoopHeaderActions(spacing: 8) { _ in
                        dayStepper
                        if canShare {
                            NoopIconButton(systemImage: "square.and.arrow.up", size: .small, label: "Share") { sharing = true }
                                .transition(.opacity)
                        }
                    }
                }
                .padding(.bottom, theme.recipe?.header == .sentence ? NoopSpace.xs : 18)
                if theme.recipe?.header == .sentence, ready {
                    NoopKitPageSay(say: NoopPageSentence.food(eaten: eaten[.energy] ?? eaten.energyFromMacros, goal: targets.calories, protein: eaten[.protein], proteinGoal: targets.target(.protein)))
                }
                NoopEditableSections(layout: layout, editing: $editingPage, isEmpty: sectionEmpty) { id in
                    section(id).noopKitFood().noopThemeCards(theme, .nutrition(id), neon: .nutrition(id)).environment(\.noopOutlineFigures, true)
                }
                .opacity(!ready ? 0 : foodOffset == nil || foodOffset == dayOffset ? 1 : 0.4)
                .noopAnimation(NoopMotion.fade, value: foodOffset == nil || foodOffset == dayOffset)
            }
            .noopKitTop()
            .noopGlowPage(theme, .move)
        }
        .noopColumnActions { _ in columnActions }
        // Premium dark: a lit canvas under the page's lit cards (11 Nov 2026).
        .noopEditBar($editingPage, layout: layout) { editingGoals = true }
        // Again when the store's days arrive: a page opened at launch can come up before the store is open.
        #if DEBUG
        .onAppear {
            // `--noop-nutrition-day -1` opens on yesterday.
            let args = ProcessInfo.processInfo.arguments
            if let i = args.firstIndex(of: "--noop-nutrition-day"), i + 1 < args.count, let n = Int(args[i + 1]) { dayOffset = max(-60, min(0, n)) }
        }
        #endif
        .task(id: "\(repo.days.count)-\(dayOffset)-\(visits)") { await reload() }
        .onReceive(NotificationCenter.default.publisher(for: FoodLog.didChange)) { _ in Task { await reload() } }
        // A drink logged anywhere moves the Water ring; nothing else on the page depends on it.
        .onChange(of: repo.hydrationSeq) { Task { await reloadWater() } }
        .onReceive(NotificationCenter.default.publisher(for: NoopIntakeWeightSlot.openGoal)) { note in
            NoopNutritionGoalsSheet.pendingAim = (note.object as? String).flatMap(NutritionGoals.Aim.init(rawValue:))
            editingGoals = true
        }
        .sheet(isPresented: $editingGoals, onDismiss: { NoopNutritionGoalsSheet.pendingAim = nil; Task { await reload() } }) {
            NoopNutritionGoalsSheet(targets: targets, weightKg: profile.weightKg)
                .environment(repo).environment(profile).noopSheet()
                .zoomDestination(id: "goals", namespace: zoom)
        }
        .sheet(isPresented: $showingMyFoods) {
            NoopMyFoodsSheet(day: day).environment(repo).noopSheet()
        }
        .sheet(isPresented: $showingFacts) {
            NoopNutritionFactsSheet(total: eaten).noopSheet()
                .zoomDestination(id: "facts", namespace: zoom)
        }
        .alert("Save as a meal", isPresented: $namingMeal) {
            TextField("Name", text: $mealName)
            Button("Cancel", role: .cancel) { mealName = "" }
            Button("Save") { saveMeal() }
        } message: {
            Text("Today's foods become one meal in your foods, to log again in one tap.")
        }
        .auraShareSheet(isPresented: $sharing) {
            var subject = AuraShareSubject.build(origin: .food, record: dayStore?.record, week: AuraShareWeek.from(repo.days),
                                                 moment: String(localized: "Today's plate"))
            subject.food = AuraShareFood(date: Date(), kcal: eaten[.energy] ?? eaten.energyFromMacros, goal: targets.calories,
                                         macros: [("Protein", eaten[.protein] ?? 0, targets.protein),
                                                  ("Carbs", eaten[.carbs] ?? 0, targets.carbs),
                                                  ("Fat", eaten[.fat] ?? 0, targets.fat)],
                                         quality: quality.score)
            return subject
        }
        .sheet(isPresented: $showingScore) {
            NoopFoodScoreSheet(quality: quality).noopSheet()
                .zoomDestination(id: "score", namespace: zoom)
        }
        .sheet(isPresented: $adding) {
            NoopFoodAISheet(day: day).environment(repo).noopSheet()
        }
        .sheet(item: $editing) { edit in
            NoopFoodAISheet(day: day, editingEntry: (edit.entry, edit.food)).environment(repo).noopSheet()
                .zoomDestination(id: "food-\(edit.entry.id)", namespace: zoom)
        }
    }

    /// A change while you watch animates; the first read on arrival does not.
    private func change(_ animation: Animation, _ body: () -> Void) {
        if loaded {
            noopWithAnimation(animation, body)
        } else {
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still, body)
        }
    }

    private func reloadWater() async {
        let water = await repo.hydrationCountedTotal(day: day)
        if water != waterMl { change(NoopMotion.glide) { waterMl = water } }
    }

    /// Marks the shown day as logged in full or not; Maintenance reads it again.
    private func markComplete(_ on: Bool) {
        let key = day
        let before = dayComplete
        // Off clears the mark: the day goes back to being judged by what it holds.
        change(NoopMotion.reveal) { dayComplete = on ? true : nil }
        Task {
            guard await repo.markFoodDay(key, complete: on) else {
                if day == key { change(NoopMotion.reveal) { dayComplete = before } }
                return
            }
            maintenance = await NutritionNow.maintenance(repo: repo)
            computeTargets()
        }
    }

    /// Svea's note for this page, from what the page shows for today: eaten against the targets, water,
    /// and the week's energy. Rounded, so a small snack does not ask for a new note. Today only.
    private func writeSveaNote() {
        guard dayOffset == 0, SveaDataGrants.load().allows(NoopSveaPage.nutrition.grant), !food.foods.isEmpty else { return }
        func step(_ value: Double, _ by: Double) -> Int { Int((value / by).rounded() * by) }
        let kcal = eaten[.energy] ?? eaten.energyFromMacros
        var lines = ["Eaten today so far: \(step(kcal, 50)) of \(step(targets.calories, 50)) kcal; "
            + "protein \(step(eaten[.protein] ?? 0, 5)) of \(step(targets.protein, 5)) g; "
            + "carbs \(step(eaten[.carbs] ?? 0, 5)) of \(step(targets.carbs, 5)) g; "
            + "fat \(step(eaten[.fat] ?? 0, 5)) of \(step(targets.fat, 5)) g; "
            + "\(food.foods.count) foods logged."]
        if NoopHydration.on { lines.append("Water today: \(step(waterMl, 250)) of \(step(targets.water, 250)) ml.") }
        if let score = quality.score { lines.append("Food quality score today: \(score) of 100.") }
        let past = week.dropLast().map { "\($0.day): \(step($0.kcal, 50)) kcal" }
        if !past.isEmpty { lines.append("The days before: " + past.joined(separator: "; ") + ".") }
        let figures = lines.joined(separator: "\n")
        Task { await coach.writePageNote(page: NoopSveaPage.nutrition.rawValue, label: NoopSveaPage.nutrition.label, figures: figures, brief: true) }
    }

    private func reload() async {
        goals = NutritionGoals.load()
        maintenance = await NutritionNow.maintenance(repo: repo)
        dayComplete = (try? await repo.storeHandle()?.foodDayMarks(deviceId: LogBook.deviceId, from: day, to: day))?[day]
        waterNeed = await repo.hydrationNeed(day: day, sex: profile.sex)
        computeTargets()
        let freshOffset = dayOffset
        let fresh = await repo.foodDay(day)
        await reloadWater()
        change(NoopMotion.reveal) {
            food = fresh
            foodOffset = freshOffset
            quality = FoodQuality.score(foods: fresh.foods.map(\.food), targets: targets)
        }
        let cal = Calendar.current
        let start = NoopCycleDay.date(day) ?? Date()
        let keys = (0..<7).reversed().compactMap { cal.date(byAdding: .day, value: -$0, to: start) }.map(Repository.localDayKey)
        if let first = keys.first, let last = keys.last {
            let byDay = await repo.foodDays(from: first, to: last)
            week = keys.map { (day: $0, kcal: byDay[$0]?.kcal ?? 0) }
        }
        let now = Int(Date().timeIntervalSince1970)
        await loadIntake(fresh)
        ready = true
        let sessions = await repo.workoutRows(days: 1, reconcileHrCap: 0).map { (start: $0.startTs, end: $0.endTs, sport: $0.sport) }
        let session = dayOffset == 0 ? AfterTraining.session(sessions, now: now) : nil
        if session?.end != trained?.end { change(NoopMotion.reveal) { trained = session } }
        if layout.order.contains("trends") {
            let trend = await NutritionTrendDay.load(repo: repo, profile: profile, targets: targets, today: day)
            if trend != trendDays { trendDays = trend }
        }
        if layout.order.contains("checkin") {
            let made = await NoopCheckIn.load(repo: repo, profile: profile, goals: goals, targets: targets, maintenance: maintenance)
            if made != checkIn { change(NoopMotion.reveal) { checkIn = made } }
        }
        if day == today {
            CalorieGoalHistory.record(day: day, kcal: targets.calories)
            // Yesterday's goal as the whole day ended, so the history does not keep the value of its last open.
            if let start = NoopCycleDay.date(day), let before = Calendar.current.date(byAdding: .day, value: -1, to: start) {
                let yesterday = Repository.localDayKey(before)
                CalorieGoalHistory.record(day: yesterday, kcal: NutritionNow.targets(repo: repo, profile: profile, day: yesterday,
                                                                                    goals: goals, maintenance: maintenance).targets.calories)
            }
        }
        let report = await repo.foodBodyReport(kcalGoal: targets.calories, weightKg: profile.weightKg, sex: profile.sex)
        if report != foodBody { change(NoopMotion.reveal) { foodBody = report } }
        writeSveaNote()
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--noop-my-foods"), !loaded { showingMyFoods = true }
        #endif
        loaded = true
        // Meals logged in other apps come in from Health, asked the first time: new ones
        // post `FoodLog.didChange`, which reads again. Last, as Apple's sheet can stay open for minutes and the page
        // held its starting values behind it (22 Dec 2026).
        await OtherAppFood.askAccess()
        await OtherAppFood.refresh(repo: repo)
    }

    /// Added sugar eaten from 18:00 today.
    private var lateSugarLine: String {
        let g = food.foods.filter { item in
            guard let ts = item.entry.start else { return false }
            return Calendar.current.component(.hour, from: Date(timeIntervalSince1970: TimeInterval(ts))) >= 18
        }.reduce(0) { $0 + ($1.food.nutrients[.addedSugar] ?? 0) }
        return g > 0 ? String(localized: "\(Int(g.rounded())) g of added sugar after 6 pm today.") : String(localized: "No added sugar after 6 pm today.")
    }

    private var scoreWord: String {
        switch quality.band {
        case .optimal: String(localized: "optimal")
        case .fair: String(localized: "fair")
        case .low: String(localized: "low")
        case nil: ""
        }
    }

    /// Today's caffeine (coffee from the caffeine log, caffeine in logged foods, tea and energy drinks
    /// without an amount), alcohol, the dry run before today, and the wearer's usual bed and wake times.
    private func loadIntake(_ fresh: FoodLog.Day) async {
        routine = dayOffset == 0 ? await repo.routineTonight() : await repo.routineWithoutAlarm()
        let start = NoopCycleDay.date(day) ?? Calendar.current.startOfDay(for: Date())
        let rows = await repo.logEntries(day: day)
        let (doses, unknown) = NoopIntakeCaffeineSlot.doses(rows: rows, food: fresh, day: day)
        let alcohol = rows.filter { $0.item == "alcohol" && $0.answer != false }
        let drinkCount = alcohol.reduce(0) { $0 + max(1, Int(($1.amount ?? 1).rounded())) }
        var dry = 0
        if drinkCount == 0, let from = Calendar.current.date(byAdding: .day, value: -30, to: start),
           let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: start) {
            let past = await repo.logEntries(from: Repository.localDayKey(from), to: Repository.localDayKey(yesterday))
            let drinkDays = Set(past.filter { $0.item == "alcohol" && $0.answer != false }.map(\.day))
            var cursor = yesterday
            while dry < 30, !drinkDays.contains(Repository.localDayKey(cursor)) {
                dry += 1
                guard let prev = Calendar.current.date(byAdding: .day, value: -1, to: cursor) else { break }
                cursor = prev
            }
            // A dry run with no drinks logged in the whole window only means nothing was logged.
            if drinkDays.isEmpty { dry = 0 }
        }
        change(NoopMotion.reveal) {
            caffeineDoses = doses
            caffeineUnknown = unknown
            drinks = drinkCount
            dryDays = dry
        }
        await stacks.reload(repo: repo)
    }

    // MARK: The answer

    // MARK: Slots

    /// Every card the page can hold, in the Add sheet's order. The header looks are alternatives: Ring is the
    /// default, the others wait in Add, as Today's ring styles do.
    static let sections: [NoopPageSection] = NoopNutritionHeaderStyle.allCases.map { style in
        NoopPageSection(id: "hero-\(style.rawValue)", title: String(localized: "Header · \(style.title)"), detail: style.detail, topic: .headers,
                        onByDefault: style == .ring)
    } + [
        NoopPageSection(id: "rings", title: String(localized: "Rings"), detail: String(localized: "Food score, calories, protein, water, caffeine and supplements"), topic: .energy),
        NoopPageSection(id: "meal-plan", title: String(localized: "Meal plan"), detail: String(localized: "Your next meal, picked to meet today's targets"), topic: .meals),
        NoopPageSection(id: "intake-food", title: String(localized: "Food"), detail: String(localized: "What is left today, your macros, and the Timeline"), topic: .meals),
        NoopPageSection(id: "intake-water", title: String(localized: "Water"), detail: String(localized: "A glass that fills, with quick amounts"), topic: .drinks, half: true),
        NoopPageSection(id: "intake-alcohol", title: String(localized: "Alcohol"), detail: String(localized: "Drinks today, and your dry days"), topic: .drinks, half: true),
        NoopPageSection(id: "intake-caffeine", title: String(localized: "Caffeine"), detail: String(localized: "What is in you through the day, and your last-coffee time"), topic: .drinks),
        NoopPageSection(id: "intake-stacks", title: String(localized: "Supplements"), detail: String(localized: "Today's stack, ticked off as you take it"), topic: .nutrients),
        NoopPageSection(id: "intake-nights", title: String(localized: "What moves your nights"), detail: String(localized: "Your habits against the night after"), topic: .trends),
        NoopPageSection(id: "intake-window", title: String(localized: "Eating window"), detail: String(localized: "Your first and last food, and the gap before bed"), topic: .timing, onByDefault: false),
        NoopPageSection(id: "intake-protein", title: String(localized: "Protein per meal"), detail: String(localized: "Each meal against 25 to 40 g"), topic: .nutrients, onByDefault: false),
        NoopPageSection(id: "intake-electrolytes", title: String(localized: "Electrolytes"), detail: String(localized: "Sodium, potassium and magnesium today"), topic: .nutrients, onByDefault: false),
        NoopPageSection(id: "intake-limits", title: String(localized: "Fibre and limits"), detail: String(localized: "Fibre to reach, salt and added sugar to stay under"), topic: .nutrients, onByDefault: false),
        NoopPageSection(id: "intake-micros", title: String(localized: "Vitamins and minerals"), detail: String(localized: "The ones you get least of this week"), topic: .nutrients, onByDefault: false),
        NoopPageSection(id: "intake-plants", title: String(localized: "Plants and processed food"), detail: String(localized: "Different plants in seven days, and how much was ultra-processed"), topic: .nutrients),
        NoopPageSection(id: "intake-water-nights", title: String(localized: "Water and your nights"), detail: String(localized: "Days at your water goal against the night after"), topic: .trends, onByDefault: false),
        NoopPageSection(id: "intake-score", title: String(localized: "Food score"), detail: String(localized: "What moved today's score, food group by group"), topic: .score, onByDefault: false),
        NoopPageSection(id: "intake-week", title: String(localized: "This week"), detail: String(localized: "Calories and water, seven days"), topic: .trends, onByDefault: false),
        NoopPageSection(id: "intake-fasting", title: String(localized: "Fasting"), detail: String(localized: "Hours since your last food, against your fasting goal"), topic: .timing, onByDefault: false),
        NoopPageSection(id: "intake-weight", title: String(localized: "Maintenance"), detail: String(localized: "The calories that keep your weight steady, from your logs"), topic: .energy),
        NoopPageSection(id: "intake-quick", title: String(localized: "Your usuals now"), detail: String(localized: "Foods you often eat at this time, one tap to log"), topic: .meals, onByDefault: false),
        NoopPageSection(id: "intake-sugar", title: String(localized: "Sugar after 6 pm"), detail: String(localized: "Sweet food late, against your nights"), topic: .nutrients, onByDefault: false),
        NoopPageSection(id: "intake-pretraining", title: String(localized: "Before you train"), detail: String(localized: "When to eat before your usual session"), topic: .timing, onByDefault: false),
        NoopPageSection(id: "checkin", title: String(localized: "Your week"), detail: String(localized: "Your diet plan's weekly check-in: pace, burn and what to change"), topic: .trends),
        NoopPageSection(id: "today", title: String(localized: "Today in one card"), detail: String(localized: "Calories, macros, water and net energy together"), topic: .energy),
        NoopPageSection(id: "goals", title: String(localized: "Goals"), detail: String(localized: "Calories left beside the week, and each macro"), topic: .energy),
        NoopPageSection(id: "dots", title: String(localized: "What you ate"), detail: String(localized: "Protein, carbs and fat as dots that fill"), topic: .nutrients),
        NoopPageSection(id: "netbar", title: String(localized: "Net energy"), detail: String(localized: "Eaten minus burned, on one bar"), topic: .energy),
        NoopPageSection(id: "trends", title: String(localized: "Trends"), detail: String(localized: "Food quality, macros and net energy over 30 days"), topic: .trends),
        NoopPageSection(id: "contributors", title: String(localized: "What moved your score"), detail: String(localized: "Each food group's points, with its own icon"), topic: .score),
        NoopPageSection(id: "meals", title: String(localized: "Meals"), detail: String(localized: "Today's food grouped by meal"), topic: .meals),
        NoopPageSection(id: "training", title: String(localized: "After training"), detail: String(localized: "Protein to eat in the two hours after a session"), topic: .timing),
        NoopPageSection(id: "score", title: String(localized: "Food quality score"), detail: String(localized: "Today's food scored for quality"), topic: .score),
        NoopPageSection(id: "water", title: String(localized: "Water · Glass"), detail: NoopWaterStyle.glass.detail, topic: .drinks, look: "water"),
        NoopPageSection(id: "water-bottle", title: String(localized: "Water · Bottle"), detail: NoopWaterStyle.bottle.detail, topic: .drinks, look: "water"),
        NoopPageSection(id: "water-drops", title: String(localized: "Water · Drops"), detail: NoopWaterStyle.drops.detail, topic: .drinks, look: "water"),
        NoopPageSection(id: "water-ring", title: String(localized: "Water · Porthole"), detail: NoopWaterStyle.ring.detail, topic: .drinks, look: "water"),
        NoopPageSection(id: "net", title: String(localized: "Eaten and burned"), detail: String(localized: "What you ate against what your device measured"), topic: .energy),
        NoopPageSection(id: "limits", title: String(localized: "Fibre and limits"), detail: String(localized: "Fibre to reach, salt and added sugar to stay under"), topic: .nutrients),
        NoopPageSection(id: "foods", title: String(localized: "Eaten today"), detail: String(localized: "Every food you logged today"), topic: .meals),
        NoopPageSection(id: "week", title: String(localized: "This week"), detail: String(localized: "Seven days of calories against your goal"), topic: .trends),
        NoopPageSection(id: "nights", title: String(localized: "Food and your nights"), detail: String(localized: "Your eating habits against the night after"), topic: .trends),
        NoopPageSection(id: "myfoods", title: String(localized: "My foods"), detail: String(localized: "Favourites, saved meals and foods you made"), topic: .meals),
        NoopPageSection(id: "history", title: String(localized: "Everything you logged"), detail: String(localized: "Sessions, sleeps and coffees in one list"), topic: .trends),
    ]

    @NoopSectionBuilder private func section(_ id: String) -> AnyView {
        if id.hasPrefix("hero-"), let style = NoopNutritionHeaderStyle(rawValue: String(id.dropFirst(5))) {
            hero(style)
        } else {
            switch id {
            case "training":
                if let trained {
                    NoopAfterTrainingCard(sport: trained.sport, end: trained.end,
                                          dose: AfterTraining.dose(weightKg: profile.weightKg),
                                          since: proteinSince(trained.end)) { adding = true }
                }
            case "rings":
                NoopIntakeRingsSlot(score: quality.score, scoreWord: scoreWord,
                                    kcalLeft: targets.calories - (eaten[.energy] ?? eaten.energyFromMacros),
                                    kcalFraction: targets.calories > 0 ? (eaten[.energy] ?? eaten.energyFromMacros) / targets.calories : 0,
                                    proteinLeft: (targets.target(.protein) ?? 0) - (eaten[.protein] ?? 0),
                                    proteinFraction: (targets.target(.protein) ?? 0) > 0 ? (eaten[.protein] ?? 0) / (targets.target(.protein) ?? 1) : 0,
                                    waterMl: waterMl, waterGoal: targets.water,
                                    caffeineMg: caffeineDoses.isEmpty ? nil : caffeineDoses.reduce(0) { $0 + $1.mg },
                                    stacks: (stacks.takenCount, stacks.items.count), drawn: drawn)
            case "meal-plan":
                if dayOffset == 0 {
                    NoopMealPlanSlot(stamp: food.foods.map(\.entry.id).hashValue ^ Int(targets.calories)) { navigation.push(.mealPlan) }
                }
            case "intake-food":
                NoopIntakeFoodSlot(eaten: eaten, targets: targets, foods: food.foods.map { (entry: $0.entry, food: $0.food) },
                                   drawn: drawn, complete: dayComplete, markComplete: { markComplete($0) },
                                   add: { adding = true }, timeline: { navigation.push(.journal) })
            case "intake-water": NoopIntakeWaterSlot(day: day, goalMl: targets.water) { navigation.push(.hydration) }
            case "intake-alcohol":
                NoopIntakeAlcoholSlot(drinks: drinks, dryDays: dryDays,
                                      finding: foodBody.findings.first { $0.habit == .alcohol }.map { String(localized: "\($0.change.noopLocalized) after drinks.") })
            case "intake-caffeine":
                NoopIntakeCaffeineSlot(doses: caffeineDoses, unknown: caffeineUnknown, wake: routine.wake, bedtime: routine.bedtime, drawn: drawn)
            case "intake-stacks": NoopIntakeStacksSlot(navigation: navigation)
            // Its count is read a moment after the day's figures.
            case "intake-nights": NoopIntakeNightsSlot(report: foodBody).opacity(loaded ? 1 : 0)
            case "intake-window":
                NoopIntakeWindowSlot(day: day, foods: food.foods.map { (entry: $0.entry, food: $0.food) },
                                     bedtime: routine.bedtime, wake: routine.wake)
            case "intake-protein": NoopIntakeProteinMealsSlot(foods: food.foods.map { (entry: $0.entry, food: $0.food) })
            case "intake-electrolytes":
                NoopIntakeElectrolytesSlot(eaten: eaten, targets: targets, foods: food.foods.map { (entry: $0.entry, food: $0.food) })
            case "intake-limits": NoopIntakeLimitsSlot(eaten: eaten, targets: targets)
            case "intake-micros": NoopIntakeMicrosSlot(day: day)
            case "intake-plants":
                NoopFoodWeekSlot(day: day, stamp: food.foods.map { "\($0.food.name)\($0.food.nutrients[.energy] ?? 0)" }.hashValue)
            case "intake-water-nights":
                NoopIntakeHabitSlot(habit: .waterGoal, report: foodBody, symbol: "drop.fill", tint: NoopIntakeTone.water,
                                    title: "Water and your nights",
                                    today: waterMl >= targets.water ? String(localized: "At your water goal today.")
                                        : String(localized: "\(Int(max(0, targets.water - waterMl)).formatted()) ml to your goal today."))
            case "intake-score": NoopIntakeScoreSlot(quality: quality) { showingScore = true }
            case "intake-week": NoopIntakeWeekSlot(day: day, week: week, kcalGoal: targets.calories)
            case "intake-weight": NoopIntakeWeightSlot()
            case "intake-fasting": NoopIntakeFastingSlot(navigation: navigation)
            case "intake-quick": NoopIntakeQuickSlot(day: day)
            case "intake-sugar":
                NoopIntakeHabitSlot(habit: .lateSugar, report: foodBody, symbol: "birthday.cake.fill", tint: NoopIntakeTone.alcohol,
                                    title: "Sugar after 6 pm", today: lateSugarLine)
            case "intake-pretraining": NoopIntakePreTrainingSlot()
            case "today": NoopNutritionTodaySlot(eaten: eaten, targets: targets, waterMl: waterMl, burned: burnedToday, drawn: drawn) { showingFacts = true }
            case "goals": NoopNutritionGoalsSlot(eaten: eaten, targets: targets, week: week, drawn: drawn) { editingGoals = true }
            case "checkin":
                if let checkIn, dayOffset == 0 {
                    NoopCheckInSlot(checkIn: checkIn, openGoal: { editingGoals = true }, addFood: { adding = true },
                                    logWeight: { navigation.push(.fitnessBody) }, applied: { Task { await reload() } })
                }
            case "dots": NoopNutritionDotsSlot(eaten: eaten, targets: targets, drawn: drawn) { showingFacts = true }
            case "netbar":
                if let burnedToday {
                    NoopNutritionNetSlot(eaten: eaten[.energy] ?? eaten.energyFromMacros, burned: burnedToday, drawn: drawn)
                }
            case "trends": NoopNutritionTrendsSlot(days: trendDays, drawn: drawn)
            case "contributors": NoopNutritionContributorsSlot(quality: quality, drawn: drawn) { showingScore = true }
            case "meals":
                NoopNutritionMealsSlot(foods: food.foods.map { (entry: $0.entry, food: $0.food) }, add: { adding = true }) { entry, f in
                    editing = NoopFoodEdit(entry: entry, food: f)
                }
            // Cards grow into the sheets they open, and the sheets shrink back into them (11 Nov 2026).
            case "score": NoopFoodScoreCard(quality: quality) { showingScore = true }.zoomSource(id: "score", namespace: zoom)
            case "water": NoopWaterCupCard(day: day, goalMl: targets.water)
            case "water-bottle": NoopWaterCupCard(day: day, goalMl: targets.water, style: .bottle)
            case "water-drops": NoopWaterCupCard(day: day, goalMl: targets.water, style: .drops)
            case "water-ring": NoopWaterCupCard(day: day, goalMl: targets.water, style: .ring)
            case "net": netEnergyCard
            case "limits": limitsCard
            case "foods": foodsCard
            case "week": NoopNutritionWeekCard(days: week, goal: targets.calories, today: day, drawn: drawn)
            case "nights": if foodBody.loggedDays > 0 { NoopFoodBodyCard(report: foodBody) }
            case "myfoods": myFoodsRow
            case "history": historyRow
            default: EmptyView()
            }
        }
    }

    /// Slots with nothing to show today stay out of the page (and show their placeholder while editing).
    private func sectionEmpty(_ id: String) -> Bool {
        switch id {
        case "training": trained == nil
        case "nights": foodBody.loggedDays == 0
        // A plan is for today.
        case "meal-plan": dayOffset != 0
        // Only for those who log food.
        case "intake-plants": food.isEmpty && !week.contains { $0.kcal > 0 }
        case "net", "netbar": burnedToday == nil
        // Locked, it is one line in the header; the card comes back once there is a score (11 Nov 2026).
        case "score": quality.score == nil
        // An empty past day says so in the header; a second empty card under it would repeat it.
        case "foods": dayOffset < 0 && food.isEmpty
        // Only with a plan to check (losing, gaining or recomposing), and only on today.
        case "checkin": checkIn == nil || dayOffset != 0
        default: false
        }
    }

    private func hero(_ style: NoopNutritionHeaderStyle) -> some View {
        let energy = targets.progress(.energy, eaten: eaten)
        // A theme draws the ring header alone; the other headers are the wearer's own choice.
        let look = style == .ring ? theme : .noop
        return VStack(spacing: NoopSpace.l) {
            if dayOffset < 0 && food.isEmpty {
                pastDayEmpty
            } else {
                switch look {
                case .neon: neonRing(energy)
                case .glow: glowDial(energy)
                case .glance: NoopKitCalories(recipe: .glance, eaten: drawn ? energy?.eaten ?? 0 : 0, goal: targets.calories, past: dayOffset < 0)
                case .outline, .kit: NoopOutlineCalories(eaten: energy?.eaten ?? 0, goal: targets.calories, drawn: drawn, past: dayOffset < 0)
                default:
                    NoopNutritionHeader(style: style, eaten: energy?.eaten ?? 0, goal: targets.calories,
                                        macros: Nutrient.macros.map { ($0, eaten[$0] ?? 0, targets.target($0) ?? 0) },
                                        drawn: drawn, past: dayOffset < 0)
                        .frame(maxWidth: .infinity)
                }
                HStack(spacing: 0) {
                    ForEach(Nutrient.macros, id: \.self) { n in macroRing(n, style: style) }
                }
                if dayOffset == 0, quality.score == nil, quality.toUnlock > 0, layout.order.contains("score") {
                    // The score's lock lives here as one line until it opens, instead of a card of its own (11 Nov 2026).
                    Text("Log \(Int(quality.toUnlock.rounded()).formatted()) kcal more to see your food score")
                        .noopCardFont(.sans(NoopType.caption))
                        .foregroundStyle(.noopCardFaint)
                        .monospacedDigit()
                        .multilineTextAlignment(.center)
                }
            }
            Button { editingGoals = true } label: {
                HStack(spacing: 6) {
                    Image(systemName: "target").font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold))
                    Text(goalLine.noopLocalized).noopCardFont(.sans(NoopType.caption, weight: .medium))
                        .monospacedDigit()
                        .contentTransition(.numericText(value: targets.calories))
                }
                .foregroundStyle(NoopHTMLColor.inkSoft)
                .padding(.horizontal, NoopSpace.s)
                .frame(height: 32)
                .background(NoopHTMLColor.border, in: Capsule())
            }
            .buttonStyle(NoopHTMLPressStyle())
            .zoomSource(id: "goals", namespace: zoom)
        }
        .padding(.vertical, NoopSpace.l)
        .padding(.horizontal, NoopSpace.cardPadding)
        .background {
            switch look {
            case .neon: EmptyView()
            case .glow: NoopGlowSurface(topic: .move, strong: true)
            case .outline, .glance, .kit: NoopOutlineSurface(topic: .move)
            default: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous).fill(NoopThemeFill())
            }
        }
        // Neon's ring stands on the page; a header of another look keeps its card, letters and greys.
        .environment(\.noopNeon, look == .neon ? .day : nil).environment(\.noopOutlineFigures, look.outlines)
        .sensoryFeedback(.success, trigger: (energy?.fraction ?? 0) >= 1 && (energy?.fraction ?? 0) < 1.05) { old, new in !old && new }
    }

    /// The day's calories as Neon's ring: what is left, or on a past day what was eaten.
    private func neonRing(_ energy: NutrientProgress?) -> some View {
        let kcal = energy?.eaten ?? 0, goal = targets.calories, left = goal - kcal, past = dayOffset < 0
        return NoopNeonPageRing(figure: Int((past ? kcal : abs(left)).rounded()).formatted(), value: kcal,
                                caption: past ? String(localized: "kcal eaten") : left >= 0 ? String(localized: "kcal left") : String(localized: "kcal over"),
                                line: past ? String(localized: "of \(Int(goal).formatted()) goal")
                                    : String(localized: "\(Int(kcal.rounded()).formatted()) of \(Int(goal).formatted())"),
                                ring: .page(goal > 0 ? kcal / goal : 0, NoopNeonHues.food))
            .sensoryFeedback(.impact(weight: .light, intensity: 0.6), trigger: kcal) { old, new in new > old + 0.5 }
    }

    /// The same as Glow's dial.
    private func glowDial(_ energy: NutrientProgress?) -> some View {
        let kcal = energy?.eaten ?? 0, goal = targets.calories, left = goal - kcal, past = dayOffset < 0
        return NoopGlowPageDial(topic: .move, figure: Int((past ? kcal : abs(left)).rounded()).formatted(),
                                caption: past ? String(localized: "kcal eaten") : left >= 0 ? String(localized: "kcal left") : String(localized: "kcal over"),
                                line: past ? String(localized: "of \(Int(goal).formatted()) goal")
                                    : String(localized: "\(Int(kcal.rounded()).formatted()) of \(Int(goal).formatted())"),
                                fill: goal > 0 ? kcal / goal : 0, over: goal > 0 ? kcal / goal - 1 : 0, card: false)
            .sensoryFeedback(.impact(weight: .light, intensity: 0.6), trigger: kcal) { old, new in new > old + 0.5 }
    }

    /// A past day with nothing on it: say so, and offer to fill it in (11 Nov 2026).
    private var pastDayEmpty: some View {
        VStack(spacing: NoopSpace.s) {
            Image(systemName: "fork.knife")
                .font(NoopHTMLFont.sans(NoopType.title2, weight: .semibold))
                .foregroundStyle(NoopHTMLColor.aqua)
                .frame(width: 56, height: 56)
                .background(NoopHTMLColor.aqua.opacity(0.14), in: Circle())
            Text("Nothing logged on \(dayTitle)")
                .noopCardFont(.title(NoopType.title3, weight: .medium))
                .foregroundStyle(NoopHTMLColor.ink)
                .multilineTextAlignment(.center)
            NoopActionButton(title: "Log for this day", systemImage: "plus", size: .medium, fullWidth: false) { adding = true }
                .padding(.top, NoopSpace.xs)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, NoopSpace.l)
    }

    /// Protein eaten since a session ended.
    private func proteinSince(_ end: Int) -> Double {
        food.foods.filter { ($0.entry.start ?? 0) >= end }.reduce(0) { $0 + ($1.food.nutrients[.protein] ?? 0) }
    }

    private var canShare: Bool { (eaten[.energy] ?? eaten.energyFromMacros) > 0 }

    /// The closed iPhone Duo's status column: the day's arrows and Share as the round header buttons every page
    /// has there, the same actions and labels as the header row's.
    @ViewBuilder private var columnActions: some View {
        NoopHeaderButton(label: "Previous day", action: { step(-1) }) {
            Image(systemName: "chevron.left").font(.system(size: NoopHeaderButton<Image>.icon, weight: .medium))
        }
        .disabled(dayOffset <= -60)
        // The row's stepper is not built here, so the step's tick sits on the arrows.
        .sensoryFeedback(.selection, trigger: dayOffset)
        NoopHeaderButton(label: "Next day", action: { step(1) }) {
            Image(systemName: "chevron.right").font(.system(size: NoopHeaderButton<Image>.icon, weight: .medium))
        }
        .disabled(dayOffset >= 0)
        .opacity(dayOffset >= 0 ? 0.3 : 1)
        if canShare {
            NoopHeaderButton(label: "Share", action: { sharing = true }) {
                Image(systemName: "square.and.arrow.up").font(.system(size: NoopHeaderButton<Image>.icon, weight: .medium))
            }
            .transition(.opacity)
        }
    }

    private var dayLabel: some View {
        Text(dayTitle)
            .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
            .foregroundStyle(NoopHTMLColor.ink)
            .monospacedDigit()
            .contentTransition(.numericText(value: Double(dayOffset)))
            .lineLimit(1)
            .fixedSize()
    }

    /// ‹ Today › : steps back through past days and forward again to today.
    private var dayStepper: some View {
        HStack(spacing: 0) {
            Button { step(-1) } label: {
                Image(systemName: "chevron.left").font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold)).frame(width: 44, height: 44)
            }
            .disabled(dayOffset <= -60)
            .accessibilityLabel("Previous day")
            dayLabel
            Button { step(1) } label: {
                Image(systemName: "chevron.right").font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold)).frame(width: 44, height: 44)
            }
            .disabled(dayOffset >= 0)
            .opacity(dayOffset >= 0 ? 0.3 : 1)
            .accessibilityLabel("Next day")
        }
        .foregroundStyle(NoopHTMLColor.inkSoft)
        .buttonStyle(NoopPlainHitStyle())
        .background(NoopHTMLColor.border, in: Capsule())
        .frame(minHeight: 44)
        .sensoryFeedback(.selection, trigger: dayOffset)
    }

    private var dayTitle: String {
        switch dayOffset {
        case 0: "Today".noopLocalized
        case -1: "Yesterday".noopLocalized
        default: (NoopCycleDay.date(day) ?? Date()).formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        }
    }

    private func step(_ by: Int) {
        noopWithAnimation(NoopMotion.swap) { dayOffset = max(-60, min(0, dayOffset + by)) }
    }

    /// Favourites, saved meals, foods the wearer made and everything used, in one sheet.
    private var myFoodsRow: some View {
        Button { showingMyFoods = true } label: {
            if theme == .neon {
                NoopNeonRow(title: String(localized: "My foods"), topic: .food, word: String(localized: "favourites, meals, foods you made"), lines: 3)
            } else {
                HStack(spacing: 12) {
                    Image(systemName: "star.fill")
                        .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                        .foregroundStyle(theme == .glance ? .white : NoopHTMLColor.warm)
                        .frame(width: 36, height: 36)
                        .background(NoopHTMLColor.warm.opacity(theme == .glance ? 0 : 0.14), in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("My foods")
                            .noopCardFont(.sans(NoopType.body, weight: .medium))
                            .foregroundStyle(NoopHTMLColor.ink)
                        Text("favourites, meals, foods you made")
                            .noopCardFont(.sans(NoopType.footnote))
                            .foregroundStyle(NoopHTMLColor.copy)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                        .foregroundStyle(.noopCardFaint)
                }
                .padding(.horizontal, NoopSpace.cardPadding)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .modifier(NoopPremiumSurface(tint: NoopHTMLColor.warm))
            }
        }
        .buttonStyle(NoopHTMLPressStyle())
    }

    /// Every session, sleep and coffee in one list; it lived on You until Nutrition took that tab (9 Nov 2026).
    private var historyRow: some View {
        Button { navigation.push(.history) } label: {
            if theme == .neon {
                NoopNeonRow(title: String(localized: "Everything you logged"), topic: .journal, word: String(localized: "sessions, sleeps, coffees"), lines: 3)
            } else {
                HStack(spacing: 12) {
                    Image(systemName: "waveform.path.ecg")
                        .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                        .foregroundStyle(theme == .glance ? .white : NoopHTMLColor.blush)
                        .frame(width: 36, height: 36)
                        .background(NoopHTMLColor.blush.opacity(theme == .glance ? 0 : 0.14), in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Everything you logged")
                            .noopCardFont(.sans(NoopType.body, weight: .medium))
                            .foregroundStyle(NoopHTMLColor.ink)
                        Text("sessions, sleeps, coffees")
                            .noopCardFont(.sans(NoopType.footnote))
                            .foregroundStyle(NoopHTMLColor.copy)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                        .foregroundStyle(.noopCardFaint)
                }
                .padding(.horizontal, NoopSpace.cardPadding)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .noopCardGround(NoopHTMLColor.card, in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
            }
        }
        .buttonStyle(NoopHTMLPressStyle())
    }

    private var goalLine: String {
        if targets.isLowDay { return String(localized: "5:2 low day · \(Int(targets.calories).formatted()) kcal goal") }
        if targets.isBreak { return String(localized: "Diet break · maintenance · \(Int(targets.calories).formatted()) kcal goal") }
        let aim: String = switch goals.aim {
        case .lose: String(localized: "Losing")
        case .keep: String(localized: "Keeping weight")
        case .gain: String(localized: "Gaining")
        case .recomp: String(localized: "Recomposition")
        }
        let toward = goals.goalWeightKg.flatMap { kg -> String? in
            guard goals.aim == .lose || goals.aim == .gain else { return nil }
            return String(localized: " to \(UnitFormatter.massFromKilograms(kg, system: UnitSystem(rawValue: UserDefaults.standard.string(forKey: UnitPrefs.systemKey) ?? "") ?? .metric))")
        } ?? ""
        let base = String(localized: "\(aim)\(toward) · \(Int(targets.calories).formatted()) kcal goal")
        if targets.training < 0 { return base + String(localized: " · \(Int(-targets.training)) kcal moved to training days") }
        return targets.training > 0 ? base + String(localized: " · +\(Int(targets.training)) training") : base
    }

    @ViewBuilder private func macroRing(_ n: Nutrient, style: NoopNutritionHeaderStyle) -> some View {
        if theme == .glance, style == .ring {
            let p = targets.progress(n, eaten: eaten), left = p?.left ?? 0
            NoopKitPin(recipe: .glance, value: Int((dayOffset < 0 ? (p?.eaten ?? 0) : abs(left)).rounded()).formatted(), word: macroLine(n, p: p, left: left).text,
                       label: NoopMacroTone.name(n), fill: p?.fraction ?? 0, small: true).padding(.trailing, NoopSpace.s)
        } else if theme == .glow, style == .ring {
            let p = targets.progress(n, eaten: eaten), left = p?.left ?? 0
            NoopGlowMacro(figure: Int((dayOffset < 0 ? (p?.eaten ?? 0) : abs(left)).rounded()).formatted(), name: NoopMacroTone.name(n).noopLocalized,
                          line: macroLine(n, p: p, left: left).text, fill: p?.fraction ?? 0, color: NoopMacroTone.color(n))
        } else { macroRingPlain(n, style: style) }
    }

    private func macroRingPlain(_ n: Nutrient, style headerStyle: NoopNutritionHeaderStyle) -> some View {
        let p = targets.progress(n, eaten: eaten)
        let left = p?.left ?? 0, ring = theme == .neon && headerStyle == .ring
        return VStack(spacing: 6) {
            ZStack {
                // The Macros header already draws these rings: here, a dot of the colour is enough.
                if headerStyle != .macros {
                    if ring {
                        NoopNeonRingView(ring: .page(p?.fraction ?? 0, NoopNeonHues.macro(n)), side: 72)
                    } else {
                        NoopProgressRing(fraction: drawn ? (p?.fraction ?? 0) : 0, tint: NoopMacroTone.color(n), width: 6)
                            .transition(.opacity.combined(with: .scale(scale: 0.8)))
                    }
                }
                HStack(spacing: 5) {
                    if headerStyle == .macros {
                        Circle().fill(NoopMacroTone.color(n)).frame(width: 7, height: 7)
                            .transition(.opacity.combined(with: .scale(scale: 0.4)))
                    }
                    // Grams left, as the figure above is kcal left; a past day shows what was eaten (11 Nov 2026).
                    Text("\(Int((dayOffset < 0 ? (p?.eaten ?? 0) : abs(left)).rounded()))")
                        .noopCardFont(.sans(headerStyle == .macros ? NoopType.body : NoopType.footnote, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.ink)
                        .monospacedDigit()
                        .contentTransition(.numericText(value: dayOffset < 0 ? (p?.eaten ?? 0) : left))
                }
            }
            .frame(width: ring ? 72 : 58, height: headerStyle == .macros ? 28 : ring ? 72 : 58)
            Text(NoopMacroTone.name(n).noopLocalized)
                .noopCardFont(.sans(NoopType.caption, weight: .semibold))
                .foregroundStyle(NoopHTMLColor.ink)
            let line = macroLine(n, p: p, left: left)
            Text(line.text)
                .noopCardFont(.sans(NoopType.caption))
                .foregroundStyle(line.color)
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    /// Under the ring: "19 of 120 g", or the verdict once it is met or over. A past day: "of 120 g".
    private func macroLine(_ n: Nutrient, p: NutrientProgress?, left: Double) -> (text: String, color: Color) {
        let goal = Int((targets.target(n) ?? 0).rounded())
        if dayOffset < 0 { return (String(localized: "of \(goal) g"), NoopHTMLColor.copy) }
        let verdict = NoopMacroTone.left(n, left)
        if left > 0.5 { return (String(localized: "\(Int((p?.eaten ?? 0).rounded())) of \(goal) g"), NoopHTMLColor.copy) }
        return verdict
    }

    // MARK: Eaten against burned

    @ViewBuilder private var netEnergyCard: some View {
        if let burned = burnedToday {
            let net = NetEnergy(eaten: eaten[.energy] ?? eaten.energyFromMacros, burned: burned)
            VStack(alignment: .leading, spacing: NoopSpace.s) {
                HStack(alignment: .firstTextBaseline) {
                    NoopSectionLabel("Eaten and burned")
                    Spacer()
                    Text(statusWord(net.status).noopLocalized)
                        .noopCardFont(.sans(NoopType.caption, weight: .semibold))
                        .foregroundStyle(statusTint(net.status))
                }
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text((net.net > 0 ? "+" : net.net < 0 ? "−" : "") + Int(abs(net.net).rounded()).formatted())
                        .noopCardFont(.outfit(NoopType.title2, weight: .medium))
                        .foregroundStyle(NoopOutlineInk(NoopHTMLColor.ink))
                        .monospacedDigit()
                        .contentTransition(.numericText(value: net.net))
                    Text("kcal so far").noopCardFont(.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                }
                NoopBalanceBar(eaten: net.eaten, burned: net.burned, drawn: drawn)
                    .frame(height: 10)
                HStack {
                    legend("Eaten", value: net.eaten, tint: NoopHTMLColor.aqua)
                    Spacer()
                    legend("Burned", value: net.burned, tint: NoopBalanceBar.burnedTint)
                }
                Text("Burned is what your device has measured today, so it grows as the day goes on.")
                    .noopCardFont(.sans(NoopType.caption))
                    .foregroundStyle(.noopCardFaint)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(NoopSpace.cardPadding)
            .noopCardGround(NoopHTMLColor.card, in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
        }
    }

    private func legend(_ label: String, value: Double, tint: Color) -> some View {
        HStack(spacing: 6) {
            Circle().fill(tint).frame(width: 7, height: 7)
            Text("\(label.noopLocalized) \(Int(value.rounded()).formatted())")
                .noopCardFont(.sans(NoopType.caption))
                .foregroundStyle(NoopHTMLColor.copy)
                .monospacedDigit()
        }
    }

    private func statusWord(_ s: NetEnergy.Status) -> String {
        switch s { case .deficit: String(localized: "Deficit"); case .balance: String(localized: "Balance"); case .surplus: String(localized: "Surplus") }
    }

    private func statusTint(_ s: NetEnergy.Status) -> Color {
        // Judged against the wearer's aim (9 Nov 2026): a surplus is the point when gaining, a deficit when losing.
        switch (goals.aim, s) {
        case (.lose, .deficit), (.keep, .balance), (.recomp, .balance), (.gain, .surplus): NoopHTMLColor.green
        case (.lose, .surplus), (.gain, .deficit), (.keep, _), (.recomp, _): NoopHTMLColor.warm
        default: NoopHTMLColor.inkSoft
        }
    }

    // MARK: Targets and limits

    private var limitsCard: some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            NoopSectionLabel("Fiber and limits")
            ForEach([Nutrient.fiber, .sodium, .addedSugar], id: \.self) { n in
                if let p = targets.progress(n, eaten: eaten) { limitRow(p) }
            }
        }
        .padding(NoopSpace.cardPadding)
        .noopCardGround(NoopHTMLColor.card, in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
    }

    private func limitRow(_ p: NutrientProgress) -> some View {
        let unit = NoopMacroTone.unit(p.nutrient)
        let tint: Color = p.isLimit ? (p.over ? NoopHTMLColor.red : p.fraction > 0.8 ? NoopHTMLColor.warm : NoopHTMLColor.green)
            : p.fraction >= 1 ? NoopHTMLColor.green : NoopHTMLColor.aqua
        let line: String = p.isLimit
            ? (p.over ? String(localized: "\(Int((-p.left).rounded()).formatted()) \(unit) over the limit")
                      : String(localized: "\(Int(p.left.rounded()).formatted()) \(unit) under the limit"))
            : (p.left > 0 ? String(localized: "\(Int(p.left.rounded()).formatted()) \(unit) to go") : String(localized: "Reached"))
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(NoopMacroTone.name(p.nutrient).noopLocalized)
                    .noopCardFont(.sans(NoopType.footnote, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.ink)
                Spacer()
                Text(line.noopLocalized)
                    .noopCardFont(.sans(NoopType.caption))
                    .foregroundStyle(NoopNeonInk(p.isLimit && p.over ? NoopHTMLColor.red : NoopHTMLColor.copy))
                    .monospacedDigit()
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.07))
                    // Nothing eaten draws nothing: a dot at zero reads as a little eaten.
                    Capsule().fill(tint)
                        .frame(width: p.eaten > 0 ? max(6, geo.size.width * min(1, drawn ? p.fraction : 0)) : 0)
                }
            }
            .frame(height: 6)
        }
        .accessibilityElement(children: .combine)
    }

    private func saveMeal() {
        let foods = food.foods.map(\.food)
        let name = mealName
        mealName = ""
        Task {
            if await repo.saveMeal(name: name, foods: foods) != nil {
                NoopHaptics.play(.save)
                noopWithAnimation(NoopMotion.quick) { mealSaved = true }
            }
        }
    }

    // MARK: The day's food

    private var foodsCard: some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            HStack(spacing: NoopSpace.xs) {
                NoopSectionLabel(dayOffset == 0 ? "Eaten today" : "Eaten")
                Spacer()
                if !food.isEmpty {
                    NoopIconButton(systemImage: "list.bullet.rectangle", size: .small, label: "Nutrition facts") { showingFacts = true }
                        .zoomSource(id: "facts", namespace: zoom)
                }
                NoopIconButton(systemImage: "plus", size: .small, label: "Add food") { adding = true }
            }
            if food.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Nothing logged yet".noopLocalized)
                        .noopCardFont(.sans(NoopType.subhead, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.ink)
                    Text("Add what you eat, or scan a barcode or label. The rings above fill as you go.".noopLocalized)
                        .noopCardFont(.sans(NoopType.caption))
                        .foregroundStyle(NoopHTMLColor.copy)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, NoopSpace.xs)
            } else {
                // Grouped by meal, in the order they were eaten (11 Nov 2026).
                ForEach(mealGroups, id: \.name) { meal in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(meal.name.noopLocalized)
                                .noopCardFont(.sans(NoopType.caption, weight: .semibold))
                                .foregroundStyle(.noopCardFaint)
                            Spacer()
                            // A meal's total only when it holds more than one food; one food already shows its own.
                            if meal.items.count > 1 {
                                Text("\(Int(meal.kcal.rounded()).formatted()) kcal")
                                    .noopCardFont(.sans(NoopType.caption, weight: .semibold))
                                    .foregroundStyle(.noopCardFaint)
                                    .monospacedDigit()
                                    .contentTransition(.numericText(value: meal.kcal))
                            }
                        }
                        ForEach(meal.items, id: \.entry.id) { item in
                            Button { editing = NoopFoodEdit(entry: item.entry, food: item.food) } label: { foodRow(item.entry, item.food) }
                                .buttonStyle(NoopPlainHitStyle())
                                // The row grows into its sheet, and the sheet shrinks back into the row.
                                .zoomSource(id: "food-\(item.entry.id)", namespace: zoom)
                                // A new food slides in from the top of the list; a removed one fades in place.
                                .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: -8)).combined(with: .scale(scale: 0.98, anchor: .top)),
                                                        removal: .opacity.combined(with: .scale(scale: 0.98))))
                        }
                    }
                }
                if food.foods.count >= 2 {
                    NoopChip(title: mealSaved ? "Saved" : "Save as a meal", systemImage: mealSaved ? "checkmark" : "square.stack",
                             isOn: mealSaved) {
                        guard !mealSaved else { return }
                        mealName = FoodLog.mealName(at: Date())
                        namingMeal = true
                    }
                    .padding(.top, NoopSpace.xs)
                }
            }
        }
        .padding(NoopSpace.cardPadding)
        .noopCardGround(NoopHTMLColor.card, in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
    }

    private struct MealGroup {
        let name: String
        var items: [(entry: LogEntryRow, food: FoodLogRow)]
        var kcal: Double { items.reduce(0) { $0 + ($1.food.nutrients[.energy] ?? $1.food.nutrients.energyFromMacros) } }
    }

    private var mealGroups: [MealGroup] {
        var groups: [MealGroup] = []
        let sorted = food.foods.sorted { ($0.entry.start ?? $0.entry.createdAt) < ($1.entry.start ?? $1.entry.createdAt) }
        for item in sorted {
            let name = FoodLog.mealName(at: Date(timeIntervalSince1970: TimeInterval(item.entry.start ?? item.entry.createdAt)))
            if let i = groups.firstIndex(where: { $0.name == name }) {
                groups[i].items.append((item.entry, item.food))
            } else {
                groups.append(MealGroup(name: name, items: [(item.entry, item.food)]))
            }
        }
        return groups
    }

    private func foodRow(_ entry: LogEntryRow, _ f: FoodLogRow) -> some View {
        HStack(spacing: NoopSpace.s) {
            NoopFoodGroupTile(name: f.name)
            VStack(alignment: .leading, spacing: 2) {
                // Same size as every other row: a long name ends in "…" rather than shrinking.
                Text(f.name)
                    .noopCardFont(.sans(NoopType.footnote, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(1)
                HStack(spacing: 8) {
                    if let start = entry.start {
                        Text(Date(timeIntervalSince1970: TimeInterval(start)).formatted(date: .omitted, time: .shortened))
                    }
                    ForEach(Nutrient.macros, id: \.self) { n in
                        HStack(spacing: 3) {
                            Circle().fill(NoopMacroTone.color(n)).frame(width: 5, height: 5)
                            Text("\(Int((f.nutrients[n] ?? 0).rounded())) g")
                        }
                    }
                }
                .noopCardFont(.sans(NoopType.caption))
                .foregroundStyle(NoopHTMLColor.copy)
                .monospacedDigit()
            }
            Spacer(minLength: 0)
            Text("\(Int((f.nutrients[.energy] ?? f.nutrients.energyFromMacros).rounded()).formatted()) kcal")
                .noopCardFont(.sans(NoopType.footnote, weight: .semibold))
                .foregroundStyle(NoopHTMLColor.inkSoft)
                .monospacedDigit()
                .fixedSize()
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
    }
}

/// A food's group as its own drawn icon on a soft tile; a plain fork and knife when the name says no group.
struct NoopFoodGroupTile: View {
    let name: String
    var size: CGFloat = 40

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous)
                .fill(NoopHTMLColor.aqua.opacity(0.10))
            if let icon = NoopFoodEmoji.icon(name) {
                Image(icon).resizable().interpolation(.high).scaledToFit().padding(size * 0.1)
            } else if let emoji = NoopFoodEmoji.of(name) {
                Text(emoji).font(.system(size: size * 0.52))
            } else {
                // No picture of its own: a generic one, never a bare symbol.
                Image(NoopFoodEmoji.generic(name)).resizable().interpolation(.high).scaledToFit().padding(size * 0.1)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// A ring that fills to `fraction`, drawn from the top. Past 100 % the overflow laps in a lighter tone.
struct NoopProgressRing: View {
    let fraction: Double
    let tint: Color
    var width: CGFloat = 8

    var body: some View {
        ZStack {
            Circle().stroke(Color.white.opacity(0.07), lineWidth: width)
            Circle()
                .trim(from: 0, to: min(1, max(0, fraction)))
                .stroke(tint, style: StrokeStyle(lineWidth: width, lineCap: .round))
                .rotationEffect(.degrees(-90))
            if fraction > 1 {
                Circle()
                    .trim(from: 0, to: min(1, fraction - 1))
                    .stroke(tint.opacity(0.55), style: StrokeStyle(lineWidth: width, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
        }
        .noopAnimation(NoopMotion.driftLong, value: fraction)
        .accessibilityHidden(true)
    }
}

/// Eaten (aqua, from the left) and burned (neutral, from the right) on one track: where they meet is the day.
/// Burned is not a verdict, so it takes no status colour; only the word above it does (11 Nov 2026).
struct NoopBalanceBar: View {
    let eaten: Double
    let burned: Double
    let drawn: Bool

    static let burnedTint = NoopHTMLColor.inkSoft.opacity(0.35)

    var body: some View {
        GeometryReader { geo in
            let total = max(1, eaten + burned)
            let gap: CGFloat = 3
            let w = geo.size.width - gap
            HStack(spacing: gap) {
                Capsule().fill(NoopHTMLColor.aqua).frame(width: max(4, w * (drawn ? eaten / total : 0.5)))
                Capsule().fill(Self.burnedTint)
            }
            .noopAnimation(NoopMotion.driftLong, value: drawn ? eaten / total : 0.5)
        }
        .accessibilityHidden(true)
    }
}

/// The day's name in Nutrition's header row while its arrows stand in the closed iPhone Duo's status column
/// (`noopColumnActions`). Elsewhere the row's stepper shows it, and this draws nothing. Read here, not in the page.
private struct NoopNutritionColumnDay<Label: View>: View {
    @ViewBuilder var label: Label
    @Environment(\.noopWindow) private var window
    @Environment(\.noopInSheet) private var inSheet

    var body: some View {
        if window.column > 0, !inSheet { label }
    }
}
