import Foundation
import WhoopStore

// MARK: - What to eat today
//
// Picks the day's remaining meals from the recipes a person may eat so that what they have eaten plus the plan is
// within 5 % of the day's calories and at or above its protein, with carbohydrate and fat as near as the recipes
// allow. Pure: the same inputs give the same plan. It never logs anything.

/// One meal the planner can pick: one of Aura's recipes, or one the wearer built.
public struct MealDish: Equatable, Sendable, Identifiable {
    public let id: String
    public let slots: [MealSlot]
    /// Servings the whole recipe makes.
    public let makes: Int
    /// For one serving.
    public let nutrients: Nutrients
    /// What it is mostly made of, so lunch and dinner differ.
    public let main: String

    public init(id: String, slots: [MealSlot], makes: Int, nutrients: Nutrients, main: String) {
        self.id = id; self.slots = slots; self.makes = max(1, makes); self.nutrients = nutrients; self.main = main
    }

    public init(_ recipe: MealRecipe) {
        let main = recipe.parts.max {
            let (a, b) = (($0.food.per100g[.protein] ?? 0) * $0.grams, ($1.food.per100g[.protein] ?? 0) * $1.grams)
            return a != b ? a < b : $0.food.id > $1.food.id
        }
        self.init(id: recipe.id, slots: recipe.slots, makes: recipe.makes, nutrients: recipe.nutrients, main: main?.food.id ?? recipe.id)
    }

    var macros: MealMacros { MealMacros(nutrients) }
}

/// Energy and the three macros of something eaten or planned.
public struct MealMacros: Equatable, Sendable {
    public var kcal: Double
    public var protein: Double
    public var carbs: Double
    public var fat: Double

    public init(kcal: Double, protein: Double, carbs: Double, fat: Double) {
        self.kcal = kcal; self.protein = protein; self.carbs = carbs; self.fat = fat
    }

    public init(_ n: Nutrients) {
        self.init(kcal: n[.energy] ?? n.energyFromMacros, protein: n[.protein] ?? 0, carbs: n[.carbs] ?? 0, fat: n[.fat] ?? 0)
    }

    public static let zero = MealMacros(kcal: 0, protein: 0, carbs: 0, fat: 0)

    public static func + (a: MealMacros, b: MealMacros) -> MealMacros {
        MealMacros(kcal: a.kcal + b.kcal, protein: a.protein + b.protein, carbs: a.carbs + b.carbs, fat: a.fat + b.fat)
    }

    public static func * (a: MealMacros, f: Double) -> MealMacros {
        MealMacros(kcal: a.kcal * f, protein: a.protein * f, carbs: a.carbs * f, fat: a.fat * f)
    }
}

/// A meal on the plan.
public struct MealPick: Equatable, Sendable {
    public var slot: MealSlot
    public var dish: String
    public var servings: Double
    public init(slot: MealSlot, dish: String, servings: Double) {
        self.slot = slot; self.dish = dish; self.servings = servings
    }
}

public enum MealPlanner {
    /// What a plan has to come to.
    public struct Need: Equatable, Sendable {
        /// The day's targets, whole.
        public var target: MealMacros
        /// Set for a low-carbohydrate way of eating, where carbohydrate is a limit and not only a share.
        public var carbLimit: Double?
        /// What has been eaten today, from the food log.
        public var eaten: MealMacros
        /// The meals still to come.
        public var slots: [MealSlot]
        /// The day's key. It turns the order of equally good recipes, so days differ.
        public var day: String
        /// Dishes of the last days, put behind the others.
        public var recent: Set<String>

        public init(target: MealMacros, carbLimit: Double? = nil, eaten: MealMacros = .zero, slots: [MealSlot] = MealSlot.allCases,
                    day: String, recent: Set<String> = []) {
            self.target = target; self.carbLimit = carbLimit; self.eaten = eaten; self.slots = slots
            self.day = day; self.recent = recent
        }
    }

    /// How far a day is from its target, each only where it is outside what the plan promises.
    public struct Misses: Equatable, Sendable {
        /// kcal over (positive) or under (negative).
        public var kcal: Double?
        /// Grams of protein missing.
        public var protein: Double?
        /// Grams of carbohydrate over the limit.
        public var carbs: Double?
        public var isEmpty: Bool { kcal == nil && protein == nil && carbs == nil }
    }

    /// A day's calories may be this share away from the target.
    public static let tolerance = 0.05
    public static let servingStep = 0.25
    public static let servingRange = 0.5...2.5

    // MARK: The plan

    /// The meals for `need.slots`, around the ones in `kept`. Fewer than asked when there is too little left to eat
    /// for all of them, and none when nothing is left or no recipe fits what is avoided.
    /// `passed`: dishes the wearer swapped away from today, by meal.
    public static func plan(_ need: Need, dishes: [MealDish], kept: [MealPick] = [], passed: [MealSlot: Set<String>] = [:]) -> [MealPick] {
        let search = Search(need, dishes: dishes, kept: kept)
        let taken = Set(kept.map(\.slot))
        let slots = fitting(MealSlot.allCases.filter { need.slots.contains($0) && !taken.contains($0) }, kcal: search.left.kcal)
        guard !slots.isEmpty else { return [] }
        let shares = slots.reduce(0) { $0 + share($1) }
        var open: [(slot: MealSlot, options: [Option])] = []
        for slot in slots {
            let options = search.options(slot, kcal: search.left.kcal * share(slot) / shares, without: passed[slot] ?? [])
            if !options.isEmpty { open.append((slot, options)) }
        }
        guard !open.isEmpty else { return [] }
        return search.best(open.map(\.options)).enumerated().map { i, option in
            MealPick(slot: open[i].slot, dish: search.dishes[option.dish].id, servings: option.servings)
        }
    }

    /// The best meals for `slot` with the other meals (`others`) as they are, best first, one per dish.
    public static func alternatives(for slot: MealSlot, need: Need, others: [MealPick], dishes: [MealDish],
                                    without: Set<String>) -> [MealPick] {
        let search = Search(need, dishes: dishes, kept: others)
        var seen = Set<Int>()
        return search.options(slot, kcal: max(least(slot), search.left.kcal), without: without)
            .map { (option: $0, cost: search.cost([$0])) }
            .sorted { $0.cost != $1.cost ? $0.cost < $1.cost : ($0.option.dish, $0.option.servings) < ($1.option.dish, $1.option.servings) }
            .filter { seen.insert($0.option.dish).inserted }
            .map { MealPick(slot: slot, dish: search.dishes[$0.option.dish].id, servings: $0.option.servings) }
    }

    /// What the day comes to with these meals still to eat.
    public static func total(_ need: Need, picks: [MealPick], dishes: [MealDish]) -> MealMacros {
        let byId = Dictionary(dishes.map { ($0.id, $0.macros) }, uniquingKeysWith: { a, _ in a })
        return picks.reduce(need.eaten) { sum, pick in sum + (byId[pick.dish] ?? .zero) * pick.servings }
    }

    public static func misses(_ need: Need, total: MealMacros) -> Misses {
        var out = Misses()
        let off = total.kcal - need.target.kcal
        if abs(off) > need.target.kcal * tolerance { out.kcal = off }
        if total.protein < need.target.protein - 0.5 { out.protein = need.target.protein - total.protein }
        if let limit = need.carbLimit, total.carbs > limit * 1.1 { out.carbs = total.carbs - limit }
        return out
    }

    // MARK: The meals still to come

    /// When each meal's time is over, minutes past the day's midnight. Lunch and dinner end where the food log's own
    /// names for them do, with an hour's grace for a late lunch.
    static func ends(_ slot: MealSlot) -> Int {
        switch slot {
        case .breakfast: 11 * 60
        case .lunch: 16 * 60
        case .dinner: 22 * 60
        case .snack: 22 * 60 + 30
        }
    }

    /// The meal a food eaten at `minute` belongs to, by the food log's hours.
    public static func slot(atMinute minute: Int) -> MealSlot {
        switch (minute / 60) % 24 {
        case 4..<11: .breakfast
        case 11..<15: .lunch
        case 17..<22: .dinner
        default: .snack
        }
    }

    /// Food logged outside the plan covers a meal from this much: a coffee does not.
    static func covers(_ slot: MealSlot) -> Double { slot == .snack ? 80 : 150 }

    /// The meals still to eat at `minute` of the day (over 1,440 after midnight, before the night's sleep).
    /// `done`: planned meals already eaten. `logged`: kcal of other food, by the meal it belongs to.
    /// `window`: when a daily fast lets the wearer eat, minutes past the same midnight. No meal is planned in the fast.
    public static func slotsLeft(minute: Int, done: Set<MealSlot>, logged: [MealSlot: Double], window: Range<Int>? = nil) -> [MealSlot] {
        MealSlot.allCases.filter { slot in
            guard minute < ends(slot), !done.contains(slot), (logged[slot] ?? 0) < covers(slot) else { return false }
            guard let window else { return true }
            // Half an hour is enough to eat in.
            return window.lowerBound <= ends(slot) - 30 && window.upperBound >= starts(slot) + 30 && minute < window.upperBound
        }
    }

    static func starts(_ slot: MealSlot) -> Int {
        switch slot {
        case .breakfast: 4 * 60
        case .lunch: 11 * 60
        case .dinner: 17 * 60
        // A snack fits anywhere in the day.
        case .snack: 0
        }
    }

    // MARK: Leftovers

    /// Servings of a dish left for tomorrow's lunch: as much as today's, when the recipe makes enough. Nil when it
    /// makes less than three quarters of a serving more than today needs.
    public static func leftover(makes: Int, servings: Double) -> Double? {
        let left = min(servings, Double(makes) - servings)
        return makes > 1 && left >= 0.75 ? (left / servingStep).rounded(.down) * servingStep : nil
    }

    // MARK: Search

    static func share(_ slot: MealSlot) -> Double {
        switch slot { case .breakfast: 0.25; case .lunch: 0.30; case .dinner: 0.33; case .snack: 0.12 }
    }

    /// The least a meal is planned at, kcal.
    static func least(_ slot: MealSlot) -> Double { slot == .snack ? 80 : 200 }

    /// The meals there is enough left for: the snack goes first, dinner stays longest.
    static func fitting(_ slots: [MealSlot], kcal: Double) -> [MealSlot] {
        guard kcal >= least(.snack) else { return [] }
        var out = slots
        for drop in [MealSlot.snack, .breakfast, .lunch] where out.count > 1 && out.reduce(0, { $0 + least($1) }) > kcal {
            out.removeAll { $0 == drop }
        }
        return out
    }

    /// One dish at one size.
    struct Option {
        var dish: Int
        var servings: Double
        var macros: MealMacros
        /// Its own cost: far from the meal's share, an odd size, eaten lately.
        var cost: Double
    }

    /// The search over one day's options: every pair of meals is tried in turn until none gets better. A full search
    /// of four meals is about ten million days; this finds the same promises in a few hundred thousand.
    struct Search {
        let need: Need
        /// Sorted by id, so nothing depends on the order they came in.
        let dishes: [MealDish]
        let macros: [MealMacros]
        let mains: [Int]
        /// What the open meals should add up to. Protein, carbohydrate and fat stop at zero.
        let left: MealMacros
        private let keptDishes: Set<Int>
        private let keptMains: Set<Int>

        init(_ need: Need, dishes: [MealDish], kept: [MealPick]) {
            self.need = need
            let sorted = dishes.sorted { $0.id < $1.id }
            self.dishes = sorted
            macros = sorted.map(\.macros)
            let names = Array(Set(sorted.map(\.main))).sorted()
            let mainIndex = Dictionary(uniqueKeysWithValues: names.enumerated().map { ($1, $0) })
            mains = sorted.map { mainIndex[$0.main] ?? 0 }
            let index = Dictionary(sorted.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
            let had = MealPlanner.total(need, picks: kept, dishes: dishes)
            left = MealMacros(kcal: need.target.kcal - had.kcal, protein: max(0, need.target.protein - had.protein),
                              carbs: max(0, need.target.carbs - had.carbs), fat: max(0, need.target.fat - had.fat))
            keptDishes = Set(kept.compactMap { index[$0.dish] })
            keptMains = Set(keptDishes.map { [mains] in mains[$0] })
        }

        /// The dishes for a meal at each size near its share of the calories, cheapest first.
        func options(_ slot: MealSlot, kcal share: Double, without: Set<String>) -> [Option] {
            // A large gap late in the day is said, not put on one plate.
            let most = slot == .snack ? max(350, need.target.kcal * 0.15) : max(900, need.target.kcal * 0.4)
            var out: [Option] = []
            for (i, dish) in dishes.enumerated() where dish.slots.contains(slot) && !without.contains(dish.id) && !keptDishes.contains(i) {
                let turn = 0.3 * Double(Self.hash(need.day + dish.id) % 1000) / 1000
                for servings in stride(from: servingRange.lowerBound, through: servingRange.upperBound, by: servingStep) {
                    let made = macros[i] * servings
                    guard made.kcal > 0, made.kcal <= most else { continue }
                    let off = (made.kcal - share) / max(share, 1)
                    let cost = off * off * 0.8 + abs(servings - 1) * 0.12 + turn + (need.recent.contains(dish.id) ? 0.6 : 0)
                    out.append(Option(dish: i, servings: servings, macros: made, cost: cost))
                }
            }
            let near = out.filter { $0.macros.kcal >= share * 0.55 && $0.macros.kcal <= share * 1.6 }
            return (near.count >= 8 ? near : out).sorted {
                $0.cost != $1.cost ? $0.cost < $1.cost : ($0.dish, $0.servings) < ($1.dish, $1.servings)
            }
        }

        /// One option for each meal, the cheapest day found.
        func best(_ options: [[Option]]) -> [Option] {
            // Three beginnings: each meal's own best, the most protein, the least carbohydrate.
            let starts: [[Option]] = [
                options.map { $0[0] },
                options.map { meal in meal.max { $0.macros.protein / $0.macros.kcal < $1.macros.protein / $1.macros.kcal } ?? meal[0] },
                options.map { meal in meal.min { $0.macros.carbs / $0.macros.kcal < $1.macros.carbs / $1.macros.kcal } ?? meal[0] },
            ]
            var winner = starts[0], winning = Double.infinity
            for start in starts {
                let (found, cost) = improve(start, options)
                if cost < winning - 1e-9 { winner = found; winning = cost }
            }
            return winner
        }

        private func improve(_ start: [Option], _ options: [[Option]]) -> ([Option], Double) {
            var day = start, least = cost(start), better = true, rounds = 0
            while better && rounds < 12 {
                better = false
                rounds += 1
                for i in day.indices {
                    guard i + 1 < day.count else {
                        // The last meal alone: with one meal to plan there is no pair.
                        for a in options[i] {
                            var tried = day
                            tried[i] = a
                            let c = cost(tried)
                            if c < least - 1e-9 { least = c; day = tried; better = true }
                        }
                        continue
                    }
                    for j in (i + 1)..<day.count {
                        for a in options[i] {
                            var tried = day
                            tried[i] = a
                            for b in options[j] {
                                tried[j] = b
                                let c = cost(tried)
                                if c < least - 1e-9 { least = c; day = tried; better = true }
                            }
                        }
                    }
                }
            }
            return (day, least)
        }

        /// What is wrong with a day, in this order of weight: the same dish twice, calories outside the promise,
        /// carbohydrate over a limit, protein short; then the distance of carbohydrate and fat, and each meal's own.
        func cost(_ day: [Option]) -> Double {
            var kcal = 0.0, protein = 0.0, carbs = 0.0, fat = 0.0, cost = 0.0
            for i in day.indices {
                let o = day[i]
                kcal += o.macros.kcal; protein += o.macros.protein; carbs += o.macros.carbs; fat += o.macros.fat
                cost += o.cost
                if keptMains.contains(mains[o.dish]) { cost += 0.5 }
                for j in day.indices where j < i {
                    if day[j].dish == o.dish { cost += 100_000 }
                    if mains[day[j].dish] == mains[o.dish] { cost += 0.5 }
                }
            }
            let off = abs(kcal - left.kcal) / max(need.target.kcal, 1)
            cost += max(0, off - 0.02) * 5
            // A little inside the promise, so rounding never breaks it.
            let edge = MealPlanner.tolerance - 0.005
            if off > edge { cost += 50 + 1000 * (off - edge) }
            let wanted = max(need.target.protein, 1)
            if left.protein > protein { cost += 40 + 600 * (left.protein - protein) / wanted }
            cost += max(0, (protein - left.protein) / wanted - 0.25) * 2
            cost += 0.8 * abs(carbs - left.carbs) / max(need.target.carbs, 40)
            cost += 0.8 * abs(fat - left.fat) / max(need.target.fat, 30)
            if need.carbLimit != nil, carbs > left.carbs * 1.1 {
                cost += 20 + 100 * (carbs - left.carbs) / max(need.target.carbs, 30)
            }
            return cost
        }

        /// FNV-1a: Swift's own hash changes at every launch.
        private static func hash(_ text: String) -> UInt64 {
            text.utf8.reduce(0xcbf2_9ce4_8422_2325) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 }
        }
    }
}
