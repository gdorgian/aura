import Foundation
import StrandAnalytics
import SwiftUI
import WhoopStore

// MARK: - The meal planner's day (24 Dec 2026)
//
// Reads what the planner needs (the diet plan's targets, today's food, the wearer's recipes and what they leave
// out), keeps the plan in the database, and does what the page's buttons ask. The picking is `MealPlanner`'s. Only
// "Ate it" logs food.

/// A dish as the app shows it: one of Aura's recipes, or one the wearer built.
struct NoopMealDish: Identifiable {
    let dish: MealDish
    /// In the wearer's language.
    let name: String
    var recipe: MealRecipe?
    var own: FoodItemRow?

    var id: String { dish.id }
    /// What its picture is found by, in English for Aura's own.
    var pictureName: String { recipe == nil ? name : MealFoods.byId[dish.main]?.name ?? name }

    init(_ recipe: MealRecipe) {
        self.recipe = recipe
        dish = MealDish(recipe)
        name = recipe.name.noopLocalized
    }

    /// Nil for a recipe without its energy and macros: a plan counted on a guess would not hold.
    init?(own item: FoodItemRow) {
        guard item.source == Recipe.source, let list = item.ingredients, !list.isEmpty, let kcal = item.nutrients[.energy], kcal >= 50,
              item.nutrients[.protein] != nil, item.nutrients[.carbs] != nil, item.nutrients[.fat] != nil else { return nil }
        own = item
        name = item.name
        // Aura is not told which meal a recipe is for, so its size says: a light one starts the day or fills a gap.
        dish = MealDish(id: "own-" + item.id, slots: kcal < 350 ? [.breakfast, .snack] : [.lunch, .dinner],
                        makes: Recipe.makes(item), nutrients: item.nutrients, main: "own-" + item.id)
    }

    /// What `servings` take, as the shopping list adds it up.
    func shopping(servings: Double) -> [MealShopItem] {
        if let recipe { return MealShopping.items(recipe, servings: servings) }
        let share = servings / Double(dish.makes)
        return (own?.ingredients ?? []).map { item in
            MealShopItem(id: "own-" + item.name.lowercased(), name: item.name, grams: item.grams.map { $0 * share },
                         amounts: item.grams == nil ? [Recipe.amount(serving: item.serving ?? item.amount, count: (item.count ?? 1) * share)] : [])
        }
    }

    func draft(servings: Double) -> FoodDraft {
        if let own {
            let one = own.servings.first
            return FoodDraft(name: own.name, serving: one?.label, servings: servings, grams: one?.grams.map { $0 * servings },
                             nutrients: own.nutrients.scaled(by: servings), source: own.source, foodId: own.id,
                             estimate: own.estimate, makeup: own.madeOf)
        }
        let share = servings / Double(dish.makes)
        let parts = (recipe?.parts ?? []).map {
            RecipeIngredient(id: $0.food.id, name: $0.food.name, amount: "\(Int(($0.grams * share).rounded())) g", grams: $0.grams * share,
                             nutrients: $0.food.per100g.scaled(by: $0.grams * share / 100), source: "usda")
        }
        // No weight: the amounts are raw, and a cooked plate weighs something else.
        return FoodDraft(name: name, serving: String(localized: "1 serving"), servings: servings,
                         nutrients: dish.nutrients.scaled(by: servings), source: Recipe.source, makeup: FoodMakeup.of(parts))
    }
}

@MainActor
@Observable
final class NoopMealPlan {
    enum Phase { case loading, noTargets, noDiet, ready }

    private(set) var phase = Phase.loading
    private(set) var day = ""
    private(set) var plan = MealDay()
    private(set) var diet = MealDiet()
    private(set) var need = MealPlanner.Need(target: .zero, day: "")
    private(set) var targets = NutritionTargets.make(goals: NutritionGoals(), burned: [], bmr24h: nil, weightKg: 75)
    /// Every dish by its id, also those left out now, so an eaten meal keeps its name.
    private(set) var all: [String: NoopMealDish] = [:]
    /// The wearer's own recipes that can be planned, for "Your recipes".
    private(set) var own: [NoopMealDish] = []
    private(set) var logged: Set<String> = []
    /// A tap is being carried out, so a second one waits for it.
    private(set) var busy = false

    /// Rises with every change made here: a read that began before it is out of date.
    @ObservationIgnored private var changes = 0
    @ObservationIgnored private var dishes: [MealDish] = []

    // MARK: What the page shows

    var upcoming: [MealDay.Meal] { plan.upcoming(left: need.slots, logged: logged) }
    func eaten(_ meal: MealDay.Meal) -> Bool { plan.eaten(meal, logged: logged) }
    var total: MealMacros { MealPlanner.total(need, picks: upcoming.map { MealPick(slot: $0.slot, dish: $0.dish, servings: $0.servings) }, dishes: dishes) }
    var misses: MealPlanner.Misses { MealPlanner.misses(need, total: total) }
    var hasDishes: Bool { !dishes.isEmpty }

    /// What is still to buy for: yesterday's leftovers are cooked, and an eaten meal is gone.
    var shopping: [MealShopItem] { Self.shopping(upcoming, all) }
    private static func shopping(_ meals: [MealDay.Meal], _ all: [String: NoopMealDish]) -> [MealShopItem] {
        MealShopping.list(meals.filter { !$0.leftover }.compactMap { all[$0.dish]?.shopping(servings: $0.servings + ($0.rest ?? 0)) })
    }

    // MARK: Reading

    func load(repo: Repository, profile: ProfileStore) async {
        guard !busy else { return }
        let started = changes
        let goals = NutritionGoals.load()
        let day = NoopCycleDay.today(repo)
        let targets = NutritionNow.targets(repo: repo, profile: profile, day: day, goals: goals,
                                           maintenance: await NutritionNow.maintenance(repo: repo)).targets
        guard UserDefaults.standard.data(forKey: NutritionGoals.key) != nil else {
            self.targets = targets
            phase = .noTargets
            return
        }
        guard let store = await repo.storeHandle() else { return }
        let kept: String?, days: [String: String]
        do {
            kept = try await store.mealDiet(deviceId: LogBook.deviceId)
            days = try await store.mealPlans(deviceId: LogBook.deviceId, from: Self.shift(day, -3), to: day)
        } catch { return } // Not "never asked": that would ask again and lose what is left out.
        let library = await repo.foodLibrary()
        let food = await repo.foodDay(day)
        let window = await Self.window(goals, repo: repo)
        guard started == changes, !busy else { return await load(repo: repo, profile: profile) }

        self.day = day
        self.targets = targets
        own = library.compactMap { NoopMealDish(own: $0) }
        all = Dictionary((MealRecipes.all.map { NoopMealDish($0) } + own).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        // Asked again when what was kept does not read: a plan must never go past an allergy.
        guard let kept, let diet: MealDiet = Self.decoded(kept) else {
            phase = .noDiet
            return
        }
        self.diet = diet
        plan = days[day].flatMap { Self.decoded($0) } ?? MealDay()
        logged = Set(food.foods.map(\.entry.id))
        dishes = Self.offered(all, diet: diet)
        let recent = days.filter { $0.key != day }.values.compactMap { Self.decoded($0) as MealDay? }.flatMap { $0.meals.map(\.dish) }
        need = Self.need(targets: targets, goals: goals, food: food, plan: plan, day: day, recent: Set(recent), window: window)
        // A first look at the day, or a planned dish that is gone or no longer fits what is left out.
        let known = Set(dishes.map(\.id))
        if !plan.planned || upcoming.contains(where: { !known.contains($0.dish) }) {
            await act { await fit(repo: repo) }
        }
        phase = .ready
        // Last night can arrive while this plans: then it was yesterday's plan.
        if day != NoopCycleDay.today(repo) { await load(repo: repo, profile: profile) }
    }

    static func offered(_ all: [String: NoopMealDish], diet: MealDiet) -> [MealDish] {
        let foodNames = diet.foods.compactMap { MealFoods.byId[$0]?.name.noopLocalized }
        return all.values.filter { item in
            if let recipe = item.recipe {
                return diet.allows(recipe, names: diet.words.isEmpty ? [] : [item.name] + recipe.parts.map(\.food.name.noopLocalized))
            }
            return diet.allowsOwn(id: item.id, names: [item.name] + (item.own?.ingredients ?? []).map(\.name), foodNames: foodNames)
        }.map(\.dish)
    }

    static func need(targets: NutritionTargets, goals: NutritionGoals, food: FoodLog.Day, plan: MealDay, day: String,
                     recent: Set<String>, window: Range<Int>?, now: Date = Date()) -> MealPlanner.Need {
        // The wearer's own goal can be under the floor; a plan never is. A 5:2 low day is the plan's own.
        let kcal = targets.isLowDay ? targets.calories : max(NutritionTargets.floorKcal, targets.calories)
        let start = NoopCycleDay.date(day) ?? now
        let ofPlan = Set(plan.meals.compactMap(\.logId))
        var other: [MealSlot: Double] = [:]
        for item in food.foods where !ofPlan.contains(item.entry.id) {
            let at = Date(timeIntervalSince1970: TimeInterval(item.entry.start ?? item.entry.createdAt))
            other[MealPlanner.slot(atMinute: max(0, Int(at.timeIntervalSince(start) / 60))), default: 0]
                += item.food.nutrients[.energy] ?? item.food.nutrients.energyFromMacros
        }
        let logged = Set(food.foods.map(\.entry.id))
        let done = Set(plan.meals.filter { plan.eaten($0, logged: logged) }.map(\.slot))
        var eaten = MealMacros(food.total)
        eaten.kcal = food.kcal
        let limited = goals.eatingStyle == .lowCarb || goals.eatingStyle == .keto
        return MealPlanner.Need(target: MealMacros(kcal: kcal, protein: targets.protein, carbs: targets.carbs, fat: targets.fat),
                                carbLimit: limited ? targets.carbs : nil, eaten: eaten,
                                slots: MealPlanner.slotsLeft(minute: Int(now.timeIntervalSince(start) / 60), done: done, logged: other, window: window),
                                day: day, recent: recent)
    }

    /// The hours a daily fast leaves to eat in; nil without one.
    private static func window(_ goals: NutritionGoals, repo: Repository) async -> Range<Int>? {
        guard goals.fastingStyle == .window16 else { return nil }
        var end = goals.windowEndMinute ?? 0
        if goals.windowEndMinute == nil {
            let bed = await repo.routineTonight().bedtime
            end = (bed < 12 * 60 ? bed + 1440 : bed) - LogTimeline.kitchenLead / 60
        }
        // A window that ends after midnight.
        if end < goals.windowMinutes { end += 1440 }
        return (end - goals.windowMinutes)..<end
    }

    // MARK: Changing

    /// Plans the meals still to come again, around those kept in place.
    func refit(repo: Repository) async {
        await act { await fit(repo: repo) }
    }

    func swap(_ slot: MealSlot, repo: Repository) async {
        await act {
            let (before, need, dishes, logged) = (plan, self.need, self.dishes, self.logged)
            let next: MealDay? = await Task.detached(priority: .userInitiated) {
                var day = before
                return day.swap(slot, need: need, dishes: dishes, logged: logged) ? day : nil
            }.value
            if let next {
                await keep(next, repo: repo)
            } else {
                NoopToastCenter.shared.show(String(localized: "No other recipe fits here."), symbol: "fork.knife")
            }
        }
    }

    func resize(_ slot: MealSlot, by step: Double, repo: Repository) async {
        guard let meal = plan[slot] else { return }
        await edit(repo) { $0.resize(slot, to: meal.servings + step, makes: self.all[meal.dish]?.dish.makes ?? 1) }
    }

    func toggleLock(_ slot: MealSlot, repo: Repository) async {
        await edit(repo) { $0[slot]?.locked.toggle() }
    }

    func keepRest(_ slot: MealSlot, on: Bool, repo: Repository) async {
        guard let meal = plan[slot] else { return }
        await edit(repo) { $0.keepRest(slot, on: on, makes: self.all[meal.dish]?.dish.makes ?? 1) }
    }

    func tick(_ item: String, repo: Repository) async {
        await edit(repo) { day in
            if day.ticked.contains(item) { day.ticked.removeAll { $0 == item } } else { day.ticked.append(item) }
        }
    }

    /// Logs the meal on the day log, now, as any food is logged. Undo takes the food back, and with it the meal is
    /// one to eat again.
    func ate(_ slot: MealSlot, repo: Repository, profile: ProfileStore) async {
        await act {
            guard var meal = plan[slot], !eaten(meal), let dish = all[meal.dish] else { return }
            guard let entry = await repo.addFood(dish.draft(servings: meal.servings), day: day, start: NoopCycleDay.logMoment(onDay: day)) else {
                NoopToastCenter.shared.show(String(localized: "The meal could not be logged. Try again."), symbol: "exclamationmark.triangle")
                return
            }
            meal.logId = entry.id
            logged.insert(entry.id)
            var next = plan
            next[slot] = meal
            await keep(next, repo: repo)
            let undo = NoopToastCenter.Action(title: String(localized: "Undo")) { Task { await repo.deleteLogEntry(entry) } }
            NoopToastCenter.shared.show(String(localized: "\(dish.name) logged"), symbol: "checkmark", actions: [undo])
        }
        await load(repo: repo, profile: profile)
    }

    /// What the wearer leaves out, saved. The meals still to come are planned again when it changed.
    func save(_ new: MealDiet, repo: Repository, profile: ProfileStore) async {
        // It may be an allergy: it waits for a change being carried out, and is never dropped.
        while busy { try? await Task.sleep(for: .milliseconds(50)) }
        await act {
            guard let json = Self.encoded(new), let store = await repo.storeHandle(),
                  (try? await store.setMealDiet(deviceId: LogBook.deviceId, json: json)) != nil else {
                NoopToastCenter.shared.show(String(localized: "Your choices could not be saved. Try again."), symbol: "exclamationmark.triangle")
                return
            }
            guard phase == .ready, new != diet else { return }
            diet = new
            dishes = Self.offered(all, diet: new)
            await fit(repo: repo)
        }
        await load(repo: repo, profile: profile)
    }

    /// One slow change at a time.
    private func act(_ body: @MainActor () async -> Void) async {
        guard !busy else { return }
        busy = true
        changes += 1
        await body()
        busy = false
    }

    /// A change that is made at once, so ticking quickly down the list loses no tap.
    private func edit(_ repo: Repository, _ change: (inout MealDay) -> Void) async {
        guard !busy else { return }
        var next = plan
        change(&next)
        changes += 1
        await keep(next, repo: repo)
    }

    private func fit(repo: Repository) async {
        let (before, need, dishes, logged) = (plan, self.need, self.dishes, self.logged)
        // A few hundred thousand tries: off the main thread.
        let next = await Task.detached(priority: .userInitiated) {
            var day = before
            day.fit(need, dishes: dishes, logged: logged)
            return day
        }.value
        await keep(next, repo: repo)
    }

    /// Shows and stores a changed plan, with what was put aside for tomorrow.
    private func keep(_ next: MealDay, repo: Repository) async {
        let before = plan, day = self.day
        var next = next
        next.keepTicks(was: shopping, now: Self.shopping(next.upcoming(left: need.slots, logged: logged), all))
        noopWithAnimation(NoopMotion.reveal) { plan = next }
        guard let store = await repo.storeHandle() else { return }
        do {
            // The plan as it is now: of two quick taps, neither save can put the older one last.
            if let json = Self.encoded(day == self.day ? plan : next) { try await store.setMealPlan(deviceId: LogBook.deviceId, day: day, json: json) }
            func rest(_ day: MealDay) -> MealDay.Meal? { day.meals.first { $0.rest != nil } }
            let was = rest(before), now = rest(next)
            guard was?.dish != now?.dish || was?.rest != now?.rest else { return }
            let tomorrow = Self.shift(day, 1)
            let saved = try await store.mealPlans(deviceId: LogBook.deviceId, from: tomorrow, to: tomorrow)[tomorrow]
            var ahead = saved.flatMap { Self.decoded($0) } ?? MealDay()
            ahead.setLeftover(dish: now?.dish ?? "", servings: now?.rest)
            if let json = Self.encoded(ahead) { try await store.setMealPlan(deviceId: LogBook.deviceId, day: tomorrow, json: json) }
        } catch {
            NoopToastCenter.shared.show(String(localized: "Your plan could not be saved. Try again."), symbol: "exclamationmark.triangle")
        }
    }

    private static func shift(_ day: String, _ by: Int) -> String {
        NoopCycleDay.date(day).flatMap { Calendar.current.date(byAdding: .day, value: by, to: $0) }.map(Repository.localDayKey) ?? day
    }

    private static func encoded(_ value: some Encodable) -> String? {
        (try? JSONEncoder().encode(value)).map { String(decoding: $0, as: UTF8.self) }
    }

    private static func decoded<T: Decodable>(_ json: String) -> T? {
        try? JSONDecoder().decode(T.self, from: Data(json.utf8))
    }
}
