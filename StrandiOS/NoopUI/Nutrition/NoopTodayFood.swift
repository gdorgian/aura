#if os(iOS)
import SwiftUI
import WhoopStore
import StrandAnalytics

/// The day's food for the Nutrition cards put on Today: read once for all of them, only while one is on the page.
@MainActor
@Observable
final class NoopTodayFood {
    static let shared = NoopTodayFood()

    private(set) var ready = false
    private(set) var day = ""
    private(set) var food = FoodLog.Day(foods: [])
    private(set) var targets = NutritionTargets.make(goals: NutritionGoals(), burned: [], bmr24h: nil, weightKg: 75)
    private(set) var quality = FoodQuality(contributions: [], balance: 0, score: nil, toUnlock: 0)
    private(set) var complete: Bool?
    private(set) var caffeine: (doses: [(hour: Double, mg: Double)], unknown: Int) = ([], 0)
    private(set) var routine = (bedtime: 23 * 60, wake: 7 * 60)
    /// The weekly check-in, read only for its own card.
    private(set) var checkIn: NoopCheckIn?
    private(set) var checkInRead = false

    /// Moves on every change to the food log and the goals, so the cards on the page read the day again.
    private(set) var edits = 0

    @ObservationIgnored private var done = ""
    @ObservationIgnored private var running: (stamp: String, task: Task<Void, Never>)?

    private init() {
        NotificationCenter.default.addObserver(forName: FoodLog.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.touch() }
        }
    }

    func touch() { edits += 1 }

    /// A day's food score, for Today's food circle.
    static func score(day: String, repo: Repository, profile: ProfileStore) async -> FoodQuality {
        let maintenance = await NutritionNow.maintenance(repo: repo)
        let targets = NutritionNow.targets(repo: repo, profile: profile, day: day, goals: NutritionGoals.load(), maintenance: maintenance).targets
        return FoodQuality.score(foods: await repo.foodDay(day).foods.map(\.food), targets: targets)
    }

    /// Reads the day once per `stamp`; cards that ask while it is being read wait for the same read.
    func load(_ stamp: String, checkIn wanted: Bool, repo: Repository, profile: ProfileStore) async {
        if done != stamp {
            if running?.stamp != stamp { running = (stamp, Task { await read(repo: repo, profile: profile) }) }
            await running?.task.value
            done = stamp
        }
        guard wanted else { return }
        let goals = NutritionGoals.load()
        let made = await NoopCheckIn.load(repo: repo, profile: profile, goals: goals, targets: targets, maintenance: NoopMaintenance.kept)
        noopWithAnimation(checkInRead ? NoopMotion.reveal : nil) { checkIn = made; checkInRead = true }
    }

    private func read(repo: Repository, profile: ProfileStore) async {
        let today = NoopCycleDay.today(repo)
        let maintenance = await NutritionNow.maintenance(repo: repo)
        let made = NutritionNow.targets(repo: repo, profile: profile, day: today, goals: NutritionGoals.load(), maintenance: maintenance).targets
        let mark = (try? await repo.storeHandle()?.foodDayMarks(deviceId: LogBook.deviceId, from: today, to: today))?[today]
        let eaten = await repo.foodDay(today)
        let cups = NoopIntakeCaffeineSlot.doses(rows: await repo.logEntries(day: today), food: eaten, day: today)
        let usual = await repo.routineTonight()
        noopWithAnimation(ready ? NoopMotion.reveal : nil) {
            day = today; targets = made; complete = mark; food = eaten; caffeine = cups; routine = usual
            quality = FoodQuality.score(foods: eaten.foods.map(\.food), targets: made)
            ready = true
        }
    }

    func mark(_ on: Bool, repo: Repository) {
        let before = complete, key = day
        noopWithAnimation(NoopMotion.reveal) { complete = on ? true : nil }
        Task {
            // Maintenance changes with it, so the targets are read anew.
            if await repo.markFoodDay(key, complete: on) { touch() } else if day == key {
                noopWithAnimation(NoopMotion.reveal) { complete = before }
            }
        }
    }
}

extension Repository {
    /// Marks a day as logged in full, or takes the mark away: the day goes back to being judged by what it holds.
    /// Maintenance is worked out again after it. False when it could not be saved, which the wearer is told.
    func markFoodDay(_ day: String, complete: Bool) async -> Bool {
        do { try await storeHandle()?.setFoodDayComplete(deviceId: LogBook.deviceId, day: day, complete: complete ? true : nil) } catch {
            NoopToastCenter.shared.show(String(localized: "The day could not be marked. Try again."), symbol: "exclamationmark.triangle")
            return false
        }
        NoopMaintenance.forget()
        return true
    }
}

/// A Nutrition card on Today, with the sheets its buttons open.
struct NoopBorrowedFoodCard: View {
    let card: NoopBorrowedCard
    let navigation: NoopNavigation
    @Environment(Repository.self) private var repo
    @Environment(ProfileStore.self) private var profile
    @Environment(\.noopVisits) private var visits
    @State private var adding = false
    @State private var showingScore = false
    @State private var editingGoals = false
    private let store = NoopTodayFood.shared

    /// The same for every card, so they share one read.
    private var stamp: String { "\(repo.days.count)|\(NoopCycleDay.today(repo))|\(visits)|\(store.edits)" }
    private var foods: [(entry: LogEntryRow, food: FoodLogRow)] { store.food.foods.map { (entry: $0.entry, food: $0.food) } }

    var body: some View {
        NoopOriginCard(navigation: navigation) { open in
            if store.ready, card != .checkIn || store.checkInRead { content(open) } else { Color.clear.frame(height: card.height) }
        }
        .noopFrontTask(id: stamp) {
            await store.load(stamp, checkIn: card == .checkIn, repo: repo, profile: profile)
        }
        .sheet(isPresented: $adding) { NoopFoodAISheet(day: store.day).environment(repo).noopSheet() }
        .sheet(isPresented: $showingScore) { NoopFoodScoreSheet(quality: store.quality).noopSheet() }
        .sheet(isPresented: $editingGoals, onDismiss: { NoopNutritionGoalsSheet.pendingAim = nil; store.touch() }) {
            NoopNutritionGoalsSheet(targets: store.targets, weightKg: profile.weightKg)
                .environment(repo).environment(profile).noopSheet()
        }
    }

    @ViewBuilder private func content(_ open: @escaping (NoopRoute) -> Void) -> some View {
        switch card {
        case .mealPlan:
            NoopMealPlanSlot(stamp: store.food.foods.map(\.entry.id).hashValue ^ Int(store.targets.calories)) { open(.mealPlan) }
        case .food:
            NoopIntakeFoodSlot(eaten: store.food.total, targets: store.targets, foods: foods, drawn: true, complete: store.complete,
                               markComplete: { store.mark($0, repo: repo) }, add: { adding = true }, timeline: { open(.nutrition) }, link: "Nutrition")
        case .caffeine:
            NoopIntakeCaffeineSlot(doses: store.caffeine.doses, unknown: store.caffeine.unknown, wake: store.routine.wake,
                                   bedtime: store.routine.bedtime, drawn: true)
                .noopPressableCard { open(.nutrition) }
        case .protein:
            NoopIntakeProteinMealsSlot(foods: foods).noopPressableCard { open(.nutrition) }
        case .eatingWindow:
            NoopIntakeWindowSlot(day: store.day, foods: foods, bedtime: store.routine.bedtime, wake: store.routine.wake)
                .noopPressableCard { open(.nutrition) }
        case .foodScore:
            NoopIntakeScoreSlot(quality: store.quality) { showingScore = true }
        // These hold buttons of their own, so a tap beside them opens the page and VoiceOver still finds each one.
        case .usuals:
            NoopIntakeQuickSlot(day: store.day).onTapGesture { open(.nutrition) }
        case .maintenance:
            NoopIntakeWeightSlot(openGoal: goal).onTapGesture { open(.nutrition) }
        case .checkIn:
            if let made = store.checkIn {
                NoopCheckInSlot(checkIn: made, openGoal: { editingGoals = true }, addFood: { adding = true },
                                logWeight: { open(.fitnessBody) }, applied: { store.touch() })
                    .onTapGesture { open(.nutrition) }
            } else {
                NoopIntakeCard(tint: NoopIntakeTone.food) {
                    NoopIntakeHeader(symbol: "calendar", tint: NoopIntakeTone.food, title: "Your week")
                    NoopIntakeNote(text: String(localized: "Set a goal to lose or gain weight and your check-in shows here each week."))
                }
                .noopPressableCard { editingGoals = true }
            }
        default: EmptyView()
        }
    }

    private func goal(_ aim: NutritionGoals.Aim) {
        NoopNutritionGoalsSheet.pendingAim = aim
        editingGoals = true
    }
}
#endif
