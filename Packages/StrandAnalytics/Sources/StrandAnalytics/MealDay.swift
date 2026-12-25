import Foundation

// MARK: - One day's plan, as it is kept
//
// What the planner picked and what the wearer did with it: a meal kept in place, swapped, resized, eaten, its rest
// saved for tomorrow, and the shopping list's ticks. Eaten means its food is on the day log: taking the food back
// there, or by Undo, makes the meal one to eat again. Pure; the app reads and writes it.

public struct MealDay: Codable, Equatable, Sendable {
    public struct Meal: Codable, Equatable, Sendable, Identifiable {
        public var slot: MealSlot
        public var dish: String
        public var servings: Double
        /// Kept as it is when the rest of the day is fitted again.
        public var locked: Bool
        /// Yesterday's leftovers: cooked already, so nothing to buy.
        public var leftover: Bool
        /// Servings put aside for tomorrow's lunch.
        public var rest: Double?
        /// The food "Ate it" logged.
        public var logId: String?

        public var id: MealSlot { slot }

        public init(slot: MealSlot, dish: String, servings: Double, locked: Bool = false, leftover: Bool = false,
                    rest: Double? = nil, logId: String? = nil) {
            self.slot = slot; self.dish = dish; self.servings = servings; self.locked = locked
            self.leftover = leftover; self.rest = rest; self.logId = logId
        }

        var pick: MealPick { MealPick(slot: slot, dish: dish, servings: servings) }
    }

    public var meals: [Meal]
    /// False for a day that so far only holds yesterday's leftovers.
    public var planned: Bool
    /// Foods bought, by `MealShopItem.id`.
    public var ticked: [String]
    /// Dishes swapped away from, by meal.
    public var passed: [String: [String]]

    public init(meals: [Meal] = [], planned: Bool = false, ticked: [String] = [], passed: [String: [String]] = [:]) {
        self.meals = meals; self.planned = planned; self.ticked = ticked; self.passed = passed
    }

    public subscript(_ slot: MealSlot) -> Meal? {
        get { meals.first { $0.slot == slot } }
        set {
            meals.removeAll { $0.slot == slot }
            if let newValue { meals.append(newValue) }
            meals.sort { MealSlot.allCases.firstIndex(of: $0.slot) ?? 0 < MealSlot.allCases.firstIndex(of: $1.slot) ?? 0 }
        }
    }

    /// `logged`: ids of the day's foods.
    public func eaten(_ meal: Meal, logged: Set<String>) -> Bool { meal.logId.map(logged.contains) ?? false }

    /// The meals still to eat, of those whose time has not passed (`left`, from `MealPlanner.slotsLeft`).
    public func upcoming(left: [MealSlot], logged: Set<String>) -> [Meal] {
        meals.filter { left.contains($0.slot) && !eaten($0, logged: logged) }
    }

    /// Plans the meals of `need.slots` that are not kept in place. Meals eaten or gone by stay as they were; a meal
    /// whose dish is no longer on offer (`dishes`) goes.
    public mutating func fit(_ need: MealPlanner.Need, dishes: [MealDish], logged: Set<String>) {
        let known = Set(dishes.map(\.id))
        let open = Set(upcoming(left: need.slots, logged: logged).map(\.slot))
        meals = meals.filter { eaten($0, logged: logged) || (known.contains($0.dish) && (!open.contains($0.slot) || $0.locked)) }
        let kept = meals.filter { open.contains($0.slot) }.map(\.pick)
        for pick in MealPlanner.plan(need, dishes: notEaten(dishes, logged: logged), kept: kept, passed: passedSets) {
            self[pick.slot] = Meal(slot: pick.slot, dish: pick.dish, servings: pick.servings)
        }
        planned = true
    }

    /// The next best dish for a meal, the others as they are. When every dish has been passed, it starts again.
    /// False when there is no other dish.
    public mutating func swap(_ slot: MealSlot, need: MealPlanner.Need, dishes: [MealDish], logged: Set<String>) -> Bool {
        guard let now = self[slot] else { return false }
        let others = upcoming(left: need.slots, logged: logged).filter { $0.slot != slot }.map(\.pick)
        let offered = notEaten(dishes, logged: logged)
        func next(without: Set<String>) -> MealPick? {
            MealPlanner.alternatives(for: slot, need: need, others: others, dishes: offered, without: without).first
        }
        var gone = passed[slot.rawValue] ?? []
        if !gone.contains(now.dish) { gone.append(now.dish) }
        var pick = next(without: Set(gone))
        if pick == nil {
            gone = [now.dish]
            pick = next(without: [now.dish])
        }
        guard let pick else { return false }
        passed[slot.rawValue] = gone
        self[slot] = Meal(slot: slot, dish: pick.dish, servings: pick.servings)
        return true
    }

    /// A meal at another size. What is put aside for tomorrow follows it.
    public mutating func resize(_ slot: MealSlot, to servings: Double, makes: Int) {
        guard var meal = self[slot] else { return }
        meal.servings = min(MealPlanner.servingRange.upperBound, max(MealPlanner.servingRange.lowerBound, servings))
        if meal.rest != nil { meal.rest = MealPlanner.leftover(makes: makes, servings: meal.servings) }
        self[slot] = meal
    }

    /// Puts the rest of a meal aside for tomorrow's lunch, or takes that back. One meal a day: there is one lunch.
    public mutating func keepRest(_ slot: MealSlot, on: Bool, makes: Int) {
        for i in meals.indices { meals[i].rest = nil }
        guard on, var meal = self[slot] else { return }
        meal.rest = MealPlanner.leftover(makes: makes, servings: meal.servings)
        self[slot] = meal
    }

    /// Yesterday's leftovers as this day's lunch, kept in place; nil takes them off. A lunch the day already has of
    /// its own, or one eaten, is left alone.
    public mutating func setLeftover(dish: String, servings: Double?) {
        if let lunch = self[.lunch], !lunch.leftover || lunch.logId != nil { return }
        self[.lunch] = servings.map { Meal(slot: .lunch, dish: dish, servings: $0, locked: true, leftover: true) }
    }

    /// Ticks stay only while they are still true: a food the changed plan needs more of is one to buy again.
    public mutating func keepTicks(was: [MealShopItem], now: [MealShopItem]) {
        let had = Dictionary(was.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let more = Set(now.filter { item in
            guard let old = had[item.id] else { return false }
            return (item.grams ?? 0) > (old.grams ?? 0) + 0.5 || item.amounts.count > old.amounts.count
        }.map(\.id))
        ticked.removeAll { more.contains($0) }
    }

    private var passedSets: [MealSlot: Set<String>] {
        Dictionary(uniqueKeysWithValues: MealSlot.allCases.map { ($0, Set(passed[$0.rawValue] ?? [])) })
    }

    /// A dish eaten today is not offered twice.
    private func notEaten(_ dishes: [MealDish], logged: Set<String>) -> [MealDish] {
        let had = Set(meals.filter { eaten($0, logged: logged) }.map(\.dish))
        return dishes.filter { !had.contains($0.id) }
    }
}
