import SwiftUI
import WhoopStore
import StrandAnalytics

// MARK: - More intake slots for Edit page › Add (11 Nov 2026)
//
// Each reads only what the app tracks: logged food (with its times and label nutrients), logged water, the
// strap's nights and workouts, and weigh-ins. Where the data is too thin to say something true, the slot
// says what it needs instead.

/// Daily targets for the vitamins and minerals Aura tracks, by where the phone is set: EU and
/// EEA phones read EFSA's dietary reference values, every other phone the U.S. FDA daily values.
enum NoopDailyValue {
    enum Basis: Equatable { case efsa, fda }

    static let nutrients: [Nutrient] = [.potassium, .magnesium, .calcium, .iron, .zinc, .vitaminC, .vitaminA, .vitaminD,
                                        .vitaminE, .vitaminK, .vitaminB12, .vitaminB6, .folate, .selenium]

    /// U.S. FDA daily values for adults (21 CFR 101.9): one value for everyone.
    static let fda: [Nutrient: Double] = [
        .potassium: 4700, .magnesium: 420, .calcium: 1300, .iron: 18, .zinc: 11, .vitaminC: 90, .vitaminA: 900,
        .vitaminD: 20, .vitaminE: 15, .vitaminK: 120, .vitaminB12: 2.4, .vitaminB6: 1.7, .folate: 400, .selenium: 55]

    /// EFSA population reference intakes or adequate intakes for adults (EFSA 2017, Dietary Reference Values for
    /// nutrients, Summary report, doi:10.2903/sp.efsa.2017.e15121, Tables 5, 7, 9 and 11). Choices where EFSA gives
    /// more than one value: zinc at its 600 mg/day phytate level (a typical mixed diet); iron for women 16 mg before
    /// menopause and 11 after, with 51 years taken as after; calcium 1,000 mg at 18-24 and 950 from 25. Someone who
    /// gives neither sex gets the higher of the two. Vitamin A is EFSA's retinol equivalent; Aura counts intake as
    /// retinol activity equivalents, which count beta-carotene at half, so plant-heavy intakes read a little low.
    static func efsa(sex: String, age: Int) -> [Nutrient: Double] {
        let male: [Nutrient: Double] = [
            .potassium: 3500, .magnesium: 350, .calcium: age < 25 ? 1000 : 950, .iron: 11, .zinc: 11.7, .vitaminC: 110,
            .vitaminA: 750, .vitaminD: 15, .vitaminE: 13, .vitaminK: 70, .vitaminB12: 4.0, .vitaminB6: 1.7,
            .folate: 330, .selenium: 70]
        let female: [Nutrient: Double] = [
            .potassium: 3500, .magnesium: 300, .calcium: age < 25 ? 1000 : 950, .iron: age >= 51 ? 11 : 16, .zinc: 9.3,
            .vitaminC: 95, .vitaminA: 650, .vitaminD: 15, .vitaminE: 11, .vitaminK: 70, .vitaminB12: 4.0,
            .vitaminB6: 1.6, .folate: 330, .selenium: 70]
        switch sex.lowercased() {
        case "male": return male
        case "female": return female
        default: return male.merging(female) { max($0, $1) }
        }
    }

    /// EU member states and the rest of the EEA.
    static let europe: Set<String> = ["AT", "BE", "BG", "HR", "CY", "CZ", "DK", "EE", "FI", "FR", "DE", "GR", "HU", "IE",
                                      "IT", "LV", "LT", "LU", "MT", "NL", "PL", "PT", "RO", "SK", "SI", "ES", "SE",
                                      "IS", "LI", "NO"]

    static func basis(region: String?) -> Basis { europe.contains(region?.uppercased() ?? "") ? .efsa : .fda }

    static var basis: Basis { basis(region: Locale.current.region?.identifier) }

    /// The targets for this phone's region and the wearer's sex and age, in display order.
    static var table: [(Nutrient, Double)] {
        let values: [Nutrient: Double]
        if basis == .efsa {
            let profile = ProfileStore.persistedUserProfile
            values = efsa(sex: profile.sex, age: Int(profile.age))
        } else {
            values = fda
        }
        return nutrients.compactMap { n in values[n].map { (n, $0) } }
    }

    static func of(_ n: Nutrient) -> Double? { table.first { $0.0 == n }?.1 }

    /// Which reference the targets are, for the line under the cards.
    static var sourceNote: String {
        basis == .efsa ? String(localized: "Targets: EFSA dietary reference values (EU).")
                       : String(localized: "Targets: U.S. FDA daily values.")
    }
}

private func clock(_ ts: Int) -> String {
    Date(timeIntervalSince1970: TimeInterval(ts)).formatted(date: .omitted, time: .shortened)
}

private func clockMinute(_ minute: Int) -> String {
    var d = DateComponents(); d.hour = ((minute / 60) % 24 + 24) % 24; d.minute = (minute % 60 + 60) % 60
    return (Calendar.current.date(from: d) ?? Date()).formatted(date: .omitted, time: .shortened)
}

private func minuteOfDay(_ ts: Int) -> Int {
    let c = Calendar.current.dateComponents([.hour, .minute], from: Date(timeIntervalSince1970: TimeInterval(ts)))
    return (c.hour ?? 0) * 60 + (c.minute ?? 0)
}

/// A thin bar with a fill; shared by the slots below.
private struct NoopIntakeBar: View {
    let fraction: Double
    let tint: Color
    var height: CGFloat = 6
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.07))
                Capsule().fill(tint).frame(width: max(fraction > 0 ? height : 0, geo.size.width * min(1, max(0, fraction))))
            }
        }
        .frame(height: height)
        .animation(NoopMotion.driftLong, value: fraction)
    }
}

/// How many of `foods` carry an estimate (`NutrientEstimate`) for any of `nutrients`: values a label left out and
/// Aura filled from the closest published food.
func noopEstimatedFoodCount(_ foods: [FoodLogRow], for nutrients: Set<Nutrient>) -> Int {
    foods.filter { food in food.estimate.map { !nutrients.isDisjoint(with: $0.nutrients) } ?? false }.count
}

/// The line under a card whose numbers include such estimates; nil when none do.
func noopEstimateNote(_ count: Int) -> String? {
    guard count > 0 else { return nil }
    return count == 1
        ? String(localized: "Includes estimates for 1 food whose label leaves these out.")
        : String(localized: "Includes estimates for \(count) foods whose labels leave these out.")
}

struct NoopIntakeNote: View {
    let text: String
    var body: some View {
        Text(text).noopCardFont(.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: 1 · Eating window

struct NoopIntakeWindowSlot: View {
    /// Read again each time the page comes back into view (the shell keeps it alive beneath pushed pages).
    @Environment(\.noopVisits) private var visits
    let day: String
    let foods: [(entry: LogEntryRow, food: FoodLogRow)]
    let bedtime: Int
    let wake: Int
    @Environment(Repository.self) private var repo
    @Environment(\.noopKit) private var kit
    @State private var lastYesterday: Int?

    private var times: [Int] { foods.compactMap(\.entry.start).sorted() }

    var body: some View {
        NoopIntakeCard(tint: NoopIntakeTone.food) {
            NoopIntakeHeader(symbol: "clock.fill", tint: NoopIntakeTone.food, title: "Eating window", chevron: false)
            if let first = times.first, let last = times.last, last > first {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(hours(last - first)).noopCardFont(.outfit(NoopType.title1, weight: .medium)).foregroundStyle(NoopOutlineInk(NoopHTMLColor.ink))
                    Text("\(clock(first)) – \(clock(last))").noopCardFont(.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                }
                if kit?.dotted == true {
                    NoopKitDotAmount(from: part(minuteOfDay(first)), fill: part(minuteOfDay(last)), aim: part(bed - 180)...1,
                                     aimColor: NoopIntakeTone.nights.opacity(0.5))
                } else {
                    track(first: minuteOfDay(first), last: minuteOfDay(last)).frame(height: 30)
                }
                HStack {
                    Text(clockMinute(wake)); Spacer(); Text("Bed \(clockMinute(bedtime))")
                }
                .noopCardFont(.sans(NoopType.eyebrow)).foregroundStyle(.noopCardFaint)
                // Over 20 hours means yesterday's evening was not logged, not a real fast.
                if let y = lastYesterday, first - y < 20 * 3600 {
                    NoopIntakeNote(text: String(localized: "Overnight you went \(hours(first - y)) without food."))
                }
                let gap = bedtime - minuteOfDay(last)
                if gap > 0, gap < 180 {
                    NoopIntakeNote(text: day == NoopCycleDay.today(repo) && TonightBed.byAlarm() != nil
                        ? String(localized: "Your last food was \(hours(gap * 60)) before tonight's bedtime. Three hours or more suits most sleep.")
                        : String(localized: "Your last food was \(hours(gap * 60)) before your usual bedtime. Three hours or more suits most sleep."))
                }
            } else if let only = times.first {
                NoopIntakeNote(text: String(localized: "One meal so far, at \(clock(only)). The window opens with your next one."))
            } else {
                NoopIntakeNote(text: String(localized: "Your first and last food of the day show here once you log a meal."))
            }
        }
        .task(id: "\(day)-\(visits)") {
            guard let d = NoopCycleDay.date(day), let y = Calendar.current.date(byAdding: .day, value: -1, to: d) else { return }
            let food = await repo.foodDay(Repository.localDayKey(y))
            lastYesterday = food.foods.compactMap(\.entry.start).max()
        }
    }

    private var bed: Int { bedtime < wake ? bedtime + 1440 : bedtime }
    /// How far a minute lies from wake to bed, 0…1.
    private func part(_ minute: Int) -> Double { min(1, Double(min(max(minute, wake), bed) - wake) / Double(max(60, bed - wake))) }

    /// Wake to bed, with the eating window lit and the three hours before bed shaded.
    private func track(first: Int, last: Int) -> some View {
        GeometryReader { geo in
            let x = { (m: Int) in CGFloat(part(m)) * geo.size.width }
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.06)).frame(height: 10)
                Rectangle().fill(NoopIntakeTone.nights.opacity(0.22))
                    .frame(width: max(0, x(bed) - x(bed - 180)), height: 10).offset(x: x(bed - 180))
                Capsule().fill(LinearGradient(colors: [NoopIntakeTone.food.opacity(0.7), NoopIntakeTone.food], startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(10, x(last) - x(first)), height: 10).offset(x: x(first))
                    .shadow(color: NoopIntakeTone.food.opacity(0.5), radius: 6)
            }
            .frame(maxHeight: .infinity)
        }
    }

    private func hours(_ seconds: Int) -> String {
        let m = max(0, seconds / 60)
        return NoopDurationText.short(minutes: m)
    }
}

// MARK: 2 · Protein per meal

struct NoopIntakeProteinMealsSlot: View {
    let foods: [(entry: LogEntryRow, food: FoodLogRow)]
    @Environment(\.noopKit) private var kit

    private var meals: [(name: String, grams: Double)] {
        var order: [String] = []
        var grams: [String: Double] = [:]
        for item in foods.sorted(by: { ($0.entry.start ?? 0) < ($1.entry.start ?? 0) }) {
            let name = FoodLog.mealName(at: Date(timeIntervalSince1970: TimeInterval(item.entry.start ?? item.entry.createdAt)))
            if grams[name] == nil { order.append(name) }
            grams[name, default: 0] += item.food.nutrients[.protein] ?? 0
        }
        return order.map { ($0, grams[$0] ?? 0) }
    }

    var body: some View {
        let tone = NoopMacroTone.color(.protein)
        NoopIntakeCard(tint: tone) {
            NoopIntakeHeader(symbol: "bolt.fill", tint: tone, title: "Protein per meal", chevron: false)
            if meals.isEmpty {
                NoopIntakeNote(text: String(localized: "Each meal's protein shows here. 25 to 40 g a meal, spread through the day, builds the most muscle."))
            } else {
                ForEach(meals, id: \.name) { meal in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(meal.name.noopLocalized).noopCardFont(.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                            Spacer()
                            Text("\(Int(meal.grams.rounded())) g").noopCardFont(.sans(NoopType.footnote, weight: .semibold))
                                .foregroundStyle(meal.grams >= 25 ? tone : NoopHTMLColor.copy).monospacedDigit()
                        }
                        // The bar ends at 50 g, with the 25–40 g band marked on it.
                        if kit?.dotted == true { NoopKitDotAmount(fill: meal.grams / 50, aim: 0.5...0.8) } else {
                        ZStack(alignment: .leading) {
                            NoopIntakeBar(fraction: meal.grams / 50, tint: tone)
                            GeometryReader { geo in
                                Rectangle().fill(Color.white.opacity(0.35)).frame(width: 1, height: 10)
                                    .offset(x: geo.size.width * 0.5, y: -2)
                                Rectangle().fill(Color.white.opacity(0.35)).frame(width: 1, height: 10)
                                    .offset(x: geo.size.width * 0.8, y: -2)
                            }
                        }
                        .frame(height: 6)
                        }
                    }
                }
                let hit = meals.filter { $0.grams >= 25 }.count
                NoopIntakeNote(text: meals.count == 1 ? (hit == 1 ? String(localized: "This meal reached 25 g.") : String(localized: "Not at 25 g yet."))
                                                      : String(localized: "\(hit) of \(meals.count) meals reached 25 g."))
            }
        }
    }
}

// MARK: 3 · Electrolytes

struct NoopIntakeElectrolytesSlot: View {
    let eaten: Nutrients
    let targets: NutritionTargets
    let foods: [(entry: LogEntryRow, food: FoodLogRow)]

    var body: some View {
        let tone = NoopIntakeTone.water
        NoopIntakeCard(tint: tone) {
            NoopIntakeHeader(symbol: "bolt.heart.fill", tint: tone, title: "Electrolytes", chevron: false)
            row("Sodium", .sodium, targets.target(.sodium) ?? 2300, limit: true)
            row("Potassium", .potassium, NoopDailyValue.of(.potassium) ?? 4700, limit: false)
            row("Magnesium", .magnesium, NoopDailyValue.of(.magnesium) ?? 420, limit: false)
            let listed = foods.filter { $0.food.nutrients[.potassium] != nil }.count
            if !foods.isEmpty, listed == 0 {
                NoopIntakeNote(text: String(localized: "Today's foods don't list potassium or magnesium, so those read zero."))
            } else if !foods.isEmpty, listed < foods.count {
                NoopIntakeNote(text: String(localized: "\(listed) of \(foods.count) foods list potassium and magnesium, so these read low."))
            }
            if let note = noopEstimateNote(noopEstimatedFoodCount(foods.map(\.food), for: [.potassium, .magnesium])) {
                NoopIntakeNote(text: note)
            }
            NoopIntakeNote(text: NoopDailyValue.sourceNote)
        }
    }

    private func row(_ name: String, _ n: Nutrient, _ goal: Double, limit: Bool) -> some View {
        let v = eaten[n] ?? 0
        let tint: Color = limit ? (v > goal ? NoopHTMLColor.red : NoopHTMLColor.green) : NoopIntakeTone.water
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(name.noopLocalized).noopCardFont(.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                Spacer()
                Text("\(Int(v.rounded()).formatted()) of \(Int(goal).formatted()) mg").noopCardFont(.sans(NoopType.caption))
                    .foregroundStyle(NoopHTMLColor.copy).monospacedDigit()
            }
            NoopIntakeBar(fraction: v / goal, tint: tint)
        }
    }
}

// MARK: 4 · Fibre and limits

struct NoopIntakeLimitsSlot: View {
    let eaten: Nutrients
    let targets: NutritionTargets

    var body: some View {
        NoopIntakeCard(tint: NoopIntakeTone.supplements) {
            NoopIntakeHeader(symbol: "leaf.fill", tint: NoopIntakeTone.supplements, title: "Fibre and limits", chevron: false)
            ForEach([Nutrient.fiber, .sodium, .addedSugar], id: \.self) { n in
                if let p = targets.progress(n, eaten: eaten) {
                    let unit = NoopMacroTone.unit(n)
                    let tint: Color = p.isLimit ? (p.over ? NoopHTMLColor.red : p.fraction > 0.8 ? NoopHTMLColor.warm : NoopHTMLColor.green)
                        : p.fraction >= 1 ? NoopHTMLColor.green : NoopIntakeTone.supplements
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(NoopMacroTone.name(n).noopLocalized).noopCardFont(.sans(NoopType.footnote, weight: .semibold))
                                .foregroundStyle(NoopHTMLColor.ink)
                            Spacer()
                            Text(p.isLimit ? (p.over ? String(localized: "\(Int((-p.left).rounded()).formatted()) \(unit) over") : String(localized: "\(Int(p.left.rounded()).formatted()) \(unit) under"))
                                           : (p.left > 0 ? String(localized: "\(Int(p.left.rounded()).formatted()) \(unit) to go") : String(localized: "Reached")))
                                .noopCardFont(.sans(NoopType.caption)).foregroundStyle(NoopNeonInk(p.isLimit && p.over ? NoopHTMLColor.red : NoopHTMLColor.copy))
                                .monospacedDigit()
                        }
                        NoopIntakeBar(fraction: p.fraction, tint: tint)
                    }
                }
            }
        }
    }
}

// MARK: 5 · Micronutrient gaps

struct NoopIntakeMicrosSlot: View {
    /// Read again each time the page comes back into view (the shell keeps it alive beneath pushed pages).
    @Environment(\.noopVisits) private var visits
    let day: String
    @Environment(Repository.self) private var repo
    @State private var gaps: [(nutrient: Nutrient, share: Double)] = []
    @State private var days = 0
    @State private var loaded = false
    /// Foods behind the shown gaps whose values for them are estimates.
    @State private var estimated = 0

    var body: some View {
        let tone = Color(hex: 0xC9A2FF)
        NoopIntakeCard(tint: tone) {
            NoopIntakeHeader(symbol: "sparkles", tint: tone, title: "Vitamins and minerals", detail: days > 0 ? String(localized: "\(days) days") : nil,
                             chevron: false)
            if !loaded {
                Color.clear.frame(height: 40)
            } else if days < 3 {
                NoopIntakeNote(text: String(localized: "After three days of logged food, the vitamins and minerals you get least of show here."))
            } else if gaps.isEmpty {
                NoopIntakeNote(text: String(localized: "Nothing runs low across your last \(days) days, from the foods that list them."))
            } else {
                ForEach(gaps, id: \.nutrient) { g in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(NoopMacroTone.name(g.nutrient).noopLocalized).noopCardFont(.sans(NoopType.footnote, weight: .semibold))
                                .foregroundStyle(NoopHTMLColor.ink)
                            Spacer()
                            Text("\(Int((g.share * 100).rounded())) % of daily value").noopCardFont(.sans(NoopType.caption))
                                .foregroundStyle(NoopHTMLColor.copy).monospacedDigit()
                        }
                        NoopIntakeBar(fraction: g.share, tint: tone)
                    }
                }
                NoopIntakeNote(text: String(localized: "A daily average, counting only nutrients most of your food lists."))
                if let note = noopEstimateNote(estimated) { NoopIntakeNote(text: note) }
                NoopIntakeNote(text: NoopDailyValue.sourceNote)
            }
        }
        .task(id: "\(day)-\(visits)") { await load() }
    }

    private func load() async {
        guard let end = NoopCycleDay.date(day), let start = Calendar.current.date(byAdding: .day, value: -6, to: end) else { return }
        let food = await repo.foodDays(from: Repository.localDayKey(start), to: day).filter { $0.value.foods.count >= 2 }
        var found: [(Nutrient, Double)] = []
        let kcal = food.values.reduce(0) { $0 + $1.kcal }
        for (n, dv) in NoopDailyValue.table where kcal > 0 {
            // Only when most of the food eaten (by energy) says how much of this nutrient it has.
            let covered = food.values.flatMap(\.foods).filter { $0.food.nutrients[n] != nil }
                .reduce(0) { $0 + ($1.food.nutrients[.energy] ?? $1.food.nutrients.energyFromMacros) }
            guard covered / kcal >= 0.7 else { continue }
            let total = food.values.flatMap(\.foods).reduce(0) { $0 + ($1.food.nutrients[n] ?? 0) }
            let share = total / Double(food.count) / dv
            if share < 0.7 { found.append((n, share)) }
        }
        do {
            days = food.count
            gaps = Array(found.sorted { $0.1 < $1.1 }.prefix(3)).map { (nutrient: $0.0, share: $0.1) }
            estimated = noopEstimatedFoodCount(food.values.flatMap(\.foods).map(\.food), for: Set(gaps.map(\.nutrient)))
            loaded = true
        }
    }
}

// MARK: 6 and 11 · A habit against your nights

struct NoopIntakeHabitSlot: View {
    let habit: FoodHabit
    let report: FoodBodyReport
    let symbol: String
    let tint: Color
    let title: String
    let today: String

    var body: some View {
        NoopIntakeCard(tint: tint) {
            NoopIntakeHeader(symbol: symbol, tint: tint, title: title, chevron: false)
            Text(today).noopCardFont(.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                .fixedSize(horizontal: false, vertical: true)
            let found = report.findings.filter { $0.habit == habit }
            if report.isLearning {
                HStack(spacing: NoopSpace.s) {
                    NoopIntakeBar(fraction: Double(report.pairedDays) / Double(FoodBodyEngine.daysNeeded), tint: tint)
                    Text("\(report.pairedDays) of \(FoodBodyEngine.daysNeeded) nights").noopCardFont(.sans(NoopType.caption))
                        .foregroundStyle(.noopCardFaint).monospacedDigit().fixedSize()
                }
                NoopIntakeNote(text: String(localized: "Once there are enough nights, this shows what it does to your sleep, HRV and recovery."))
            } else if found.isEmpty, let u = report.usable(habit), !u.isReady {
                NoopIntakeNote(text: String(localized: "\(u.with) days with, \(u.without) without so far. Each side needs \(PersonalInsights.minPairs)."))
            } else if found.isEmpty {
                NoopIntakeNote(text: String(localized: "No clear effect on your nights so far."))
            } else {
                ForEach(Array(found.enumerated()), id: \.offset) { _, f in
                    HStack {
                        Text(f.outcome.title.noopLocalized).noopCardFont(.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.ink)
                        Spacer()
                        Text(f.change.noopLocalized).noopCardFont(.sans(NoopType.footnote, weight: .semibold))
                            .foregroundStyle(f.effect.delta > 0 ? NoopIntakeTone.supplements : NoopIntakeTone.caffeine)
                    }
                }
            }
        }
    }
}

// MARK: 7 · Food score breakdown

struct NoopIntakeScoreSlot: View {
    let quality: FoodQuality
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            NoopIntakeCard(tint: NoopIntakeTone.supplements) {
                NoopIntakeHeader(symbol: "chart.bar.fill", tint: NoopIntakeTone.supplements, title: "Food score",
                                 detail: quality.score.map { "\($0)" })
                if quality.score == nil {
                    NoopIntakeNote(text: String(localized: "Log \(Int(quality.toUnlock.rounded()).formatted()) kcal more to see what moves today's score."))
                } else {
                    let rows = quality.contributions.filter { $0.points != 0 }.sorted { abs($0.points) > abs($1.points) }.prefix(5)
                    ForEach(Array(rows), id: \.id) { c in
                        HStack(spacing: NoopSpace.s) {
                            Image("food-\(c.group.rawValue)").resizable().interpolation(.high).frame(width: 26, height: 26)
                            Text(c.group.name.noopLocalized).noopCardFont(.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.ink)
                            Spacer()
                            Text((c.points > 0 ? "+" : "−") + "\(Int(abs(c.points).rounded()))")
                                .noopCardFont(.sans(NoopType.footnote, weight: .semibold)).monospacedDigit()
                                .foregroundStyle(NoopNeonInk(c.points > 0 ? NoopHTMLColor.green : NoopHTMLColor.red))
                        }
                    }
                }
            }
        }
        .buttonStyle(NoopHTMLPressStyle())
    }
}

// MARK: 8 · Week of intake

struct NoopIntakeWeekSlot: View {
    /// Read again each time the page comes back into view (the shell keeps it alive beneath pushed pages).
    @Environment(\.noopVisits) private var visits
    let day: String
    let week: [(day: String, kcal: Double)]
    let kcalGoal: Double
    @Environment(Repository.self) private var repo
    @Environment(ProfileStore.self) private var profile
    /// Each day's water against that day's own goal (1 = met).
    @State private var water: [String: Double] = [:]
    /// Water tracking off: calories only.
    @AppStorage(NoopHydration.key) private var waterOn = true

    var body: some View {
        NoopIntakeCard(tint: NoopIntakeTone.food) {
            NoopIntakeHeader(symbol: "calendar", tint: NoopIntakeTone.food, title: "This week", chevron: false)
            HStack(alignment: .bottom, spacing: 8) {
                ForEach(week, id: \.day) { d in
                    VStack(spacing: 6) {
                        HStack(alignment: .bottom, spacing: 3) {
                            column(d.kcal / max(1, kcalGoal), NoopIntakeTone.food)
                            if waterOn { column(water[d.day] ?? 0, NoopIntakeTone.water) }
                        }
                        .frame(height: 84)
                        Text(NoopNutritionWeekCard.weekday(d.day)).noopCardFont(.sans(NoopType.eyebrow, weight: d.day == day ? .bold : .regular))
                            .foregroundStyle(NoopCardInk(d.day == day ? NoopHTMLColor.ink : NoopHTMLColor.muted))
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            HStack(spacing: NoopSpace.m) {
                legend("Calories", NoopIntakeTone.food)
                if waterOn { legend("Water", NoopIntakeTone.water) }
                Spacer()
                Text("Line = goal").noopCardFont(.sans(NoopType.eyebrow)).foregroundStyle(.noopCardFaint)
            }
        }
        .task(id: "\(day)-\(visits)-\(waterOn)") {
            guard waterOn else { return }
            let h = await repo.hydrationHistory(days: 7, sex: profile.sex, now: NoopCycleDay.date(day) ?? Date())
            water = Dictionary(h.map { (Repository.localDayKey($0.date), $0.share) }, uniquingKeysWith: max)
        }
    }

    private func column(_ f: Double, _ tint: Color) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .bottom) {
                RoundedRectangle(cornerRadius: 3, style: .continuous).fill(Color.white.opacity(0.05))
                RoundedRectangle(cornerRadius: 3, style: .continuous).fill(tint.opacity(f > 0 ? 1 : 0))
                    .frame(height: max(f > 0 ? 3 : 0, geo.size.height * min(1.2, f) / 1.2))
                // The goal mark, at 100 %.
                Rectangle().fill(Color.white.opacity(0.4)).frame(height: 1).offset(y: -geo.size.height / 1.2)
            }
        }
    }

    private func legend(_ name: String, _ tint: Color) -> some View {
        HStack(spacing: 5) {
            Circle().fill(tint).frame(width: 7, height: 7)
            Text(name.noopLocalized).noopCardFont(.sans(NoopType.eyebrow)).foregroundStyle(NoopHTMLColor.copy)
        }
    }
}

// MARK: 9 · Weight against intake

struct NoopIntakeWeightSlot: View {
    /// A target tile was tapped on a page that opens Your goal itself; without it Nutrition is told (`openGoal`).
    var openGoal: ((NutritionGoals.Aim) -> Void)? = nil
    @Environment(Repository.self) private var repo
    @Environment(ProfileStore.self) private var profile
    @State private var maintenance: NoopMaintenance?
    @State private var aim = NutritionGoals.load().aim

    @Environment(\.noopKit) private var kit

    private var tone: Color { kit?.dotted == true ? .white : Color(hex: 0xF5A97A) }
    /// A target tile was tapped: Nutrition opens Your goal with that aim chosen (`object` is the aim's raw value).
    static let openGoal = Notification.Name("noop.maintenance.openGoal")

    var body: some View {
        card.task(id: repo.refreshSeq) {
            maintenance = await NoopMaintenance.today(repo: repo, profile: NutritionNow.person(profile))
            aim = NutritionGoals.load().aim
        }
        .onReceive(NotificationCenter.default.publisher(for: FoodLog.didChange)) { _ in aim = NutritionGoals.load().aim }
    }

    private var card: some View {
        NoopIntakeCard(tint: tone) {
            NoopIntakeHeader(symbol: "scalemass.fill", tint: tone, title: "Maintenance", chevron: false)
            if let m = maintenance, let e = m.estimate {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text(Int(e.kcal.rounded()).formatted()).noopCardFont(.outfit(NoopType.title1, weight: .medium))
                            .foregroundStyle(NoopOutlineInk(NoopHTMLColor.ink)).monospacedDigit()
                            .contentTransition(.numericText(value: e.kcal))
                        Text("kcal/day").noopCardFont(.sans(NoopType.caption, weight: .medium)).foregroundStyle(.noopCardFaint)
                    }
                    HStack(spacing: 6) {
                        if let kit, kit.spaced {
                            NoopKitVerdict(text: stage(e).noopLocalized, color: e.stage == .measured ? Color(hex: kit.scores.high) : kit.quiet)
                        } else {
                            Text(stage(e).noopLocalized).foregroundStyle(tone).fontWeight(.semibold)
                        }
                        Text("\(tens(e.low))–\(tens(e.high))").foregroundStyle(NoopHTMLColor.copy).monospacedDigit()
                        if let ratio = e.wearableRatio, abs(ratio - 1) >= 0.03 {
                            Text(ratio > 1 ? String(localized: "· wearable \(Int(((ratio - 1) * 100).rounded()))% low")
                                           : String(localized: "· wearable \(Int(((1 - ratio) * 100).rounded()))% high"))
                                .foregroundStyle(.noopCardFaint)
                        }
                    }
                    .noopCardFont(.sans(NoopType.caption))
                }
                .accessibilityElement(children: .combine)
                if m.chart.count >= 2 { NoopMaintenanceChart(points: m.chart, tone: tone) }
                if e.stage != .measured {
                    HStack(spacing: NoopSpace.m) {
                        meter("Food days", e.intakeDays, MaintenanceModel.minIntakeDays)
                        meter("Weigh-ins", e.weighIns, MaintenanceModel.minWeighIns)
                    }
                }
                let pounds = UnitPrefs.massSystem == .imperial
                HStack(spacing: 8) {
                    tile("Lose", NoopMaintenance.target(e.kcal, kgPerWeek: -0.5, kcalPerKg: e.kcalPerKg), pounds ? "−1.1 lb/wk" : "−0.5 kg/wk", aim: .lose)
                    tile(String(localized: "aim.keep", defaultValue: "Keep", comment: "Nutrition aim: keep your weight, maintenance"), e.kcal, "steady", aim: .keep)
                    tile("Gain", NoopMaintenance.target(e.kcal, kgPerWeek: 0.25, kcalPerKg: e.kcalPerKg), pounds ? "+0.6 lb/wk" : "+0.25 kg/wk", aim: .gain)
                }
            } else {
                NoopIntakeNote(text: String(localized: "Add your age, height and weight in your profile, or wear your device for a few days, to see a first figure."))
            }
        }
    }

    /// Estimate from the start, learning from the scale, then measured.
    private func stage(_ e: MaintenanceModel.Estimate) -> String {
        switch e.stage {
        case .starting: String(localized: "maintenance.estimate", defaultValue: "Estimate", comment: "Maintenance calories still an estimate (a noun)")
        case .learning: "Learning"
        case .measured: "Measured"
        }
    }

    private func tens(_ v: Double) -> String { Int((v / 10).rounded() * 10).formatted() }

    /// What the scale still needs before it carries the figure.
    private func meter(_ title: String, _ have: Int, _ need: Int) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(title.noopLocalized).foregroundStyle(NoopHTMLColor.copy)
                Spacer(minLength: 4)
                Text("\(min(have, need))/\(need)").foregroundStyle(NoopHTMLColor.inkSoft).monospacedDigit()
            }
            .noopCardFont(.sans(NoopType.eyebrow, weight: .medium))
            if kit?.dotted == true { NoopKitDotAmount(fill: Double(have) / Double(need), rows: 2) } else {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(tone.opacity(0.15))
                    Capsule().fill(tone).frame(width: max(4, geo.size.width * min(1, Double(have) / Double(need))))
                }
            }
            .frame(height: 5)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    /// A target: lit when it is the wearer's aim; a tap opens Your goal with it chosen.
    private func tile(_ title: String, _ kcal: Double, _ pace: String, aim tileAim: NutritionGoals.Aim) -> some View {
        let lit = aim == tileAim || (tileAim == .keep && aim == .recomp), white = lit && kit?.filled == true
        return Button {
            NoopHaptics.play(.tick)
            if let openGoal { openGoal(tileAim) } else {
                NotificationCenter.default.post(name: Self.openGoal, object: tileAim.rawValue)
            }
        } label: {
        VStack(alignment: .leading, spacing: 2) {
            // One line, shrunk if it must: a long aim broke mid-word in a third of the card ("Поддержани / е").
            Text(title.noopLocalized).noopCardFont(.sans(NoopType.eyebrow, weight: .semibold))
                .foregroundStyle(white ? NoopCardInk(Color.black.opacity(0.75)) : NoopCardInk(lit ? tone : NoopHTMLColor.muted))
                .lineLimit(1).minimumScaleFactor(0.75)
            Text(tens(kcal)).noopCardFont(.sans(NoopType.subhead, weight: .semibold))
                .foregroundStyle(white ? .black : NoopHTMLColor.ink).monospacedDigit()
            Text(pace.noopLocalized).noopCardFont(.sans(NoopType.eyebrow)).foregroundStyle(white ? AnyShapeStyle(Color.black.opacity(0.75)) : AnyShapeStyle(.noopCardFaint))
                .lineLimit(1).minimumScaleFactor(0.85)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(white ? .white : lit ? tone.opacity(0.12) : kit.flatMap { $0.filled ? $0.control : nil } ?? Color.white.opacity(0.04),
                    in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
        .contentShape(Rectangle())
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(lit ? .isSelected : [])
        .accessibilityHint("Opens your goal with this aim")
    }
}

// MARK: 10 · Quick log

struct NoopIntakeQuickSlot: View {
    /// Read again each time the page comes back into view (the shell keeps it alive beneath pushed pages).
    @Environment(\.noopVisits) private var visits
    let day: String
    @Environment(Repository.self) private var repo
    @State private var rows: [FoodLogRow] = []
    @State private var logged: String?

    var body: some View {
        NoopIntakeCard(tint: NoopIntakeTone.food) {
            NoopIntakeHeader(symbol: "bolt.fill", tint: NoopIntakeTone.food, title: "Your usuals now", chevron: false)
            if rows.isEmpty {
                NoopIntakeNote(text: String(localized: "Foods you often eat at this time of day show here, one tap to log."))
            } else {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                    ForEach(rows, id: \.id) { row in
                        Button { log(row) } label: {
                            HStack(spacing: 8) {
                                NoopFoodGroupTile(name: row.name, size: 30)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(row.name).noopCardFont(.sans(NoopType.caption, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                                        .lineLimit(1)
                                    Text(logged == row.id ? String(localized: "Logged") : String(localized: "\(Int((row.nutrients[.energy] ?? row.nutrients.energyFromMacros).rounded())) kcal"))
                                        .noopCardFont(.sans(NoopType.eyebrow)).foregroundStyle(NoopCardInk(logged == row.id ? NoopIntakeTone.food : NoopHTMLColor.muted))
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(8)
                            .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
                        }
                        .buttonStyle(NoopHTMLPressStyle())
                    }
                }
            }
        }
        .task(id: "\(day)-\(visits)") { await load() }
    }

    private func load() async {
        let s = await repo.foodSuggestions(day: day, at: Date())
        guard let today = NoopCycleDay.date(day), let from = Calendar.current.date(byAdding: .day, value: -56, to: today) else { return }
        let days = await repo.foodDays(from: Repository.localDayKey(from), to: day)
        var latest: [String: (ts: Int, row: FoodLogRow)] = [:]
        for (_, food) in days {
            for (entry, row) in food.foods {
                let key = FoodRanker.key(row.name), ts = entry.start ?? entry.createdAt
                if ts > latest[key]?.ts ?? 0 { latest[key] = (ts, row) }
            }
        }
        let picked = s.ranked.filter(\.timely).prefix(4).compactMap { latest[$0.key]?.row }
        rows = Array(picked)
    }

    private func log(_ row: FoodLogRow) {
        NoopHaptics.play(.save)
        noopWithAnimation(NoopMotion.pop) { logged = row.id }
        Task {
            _ = await repo.addFood(FoodDraft(again: row), day: day, start: NoopCycleDay.logMoment(onDay: day), source: .copy)
            try? await Task.sleep(for: .seconds(1.6))
            if logged == row.id { noopWithAnimation(NoopMotion.fade) { logged = nil } }
        }
    }
}

// MARK: 12 · Before training

struct NoopIntakePreTrainingSlot: View {
    /// Read again each time the page comes back into view (the shell keeps it alive beneath pushed pages).
    @Environment(\.noopVisits) private var visits
    @Environment(Repository.self) private var repo
    @State private var usual: Int?
    @State private var sessions = 0

    var body: some View {
        let tone = NoopHTMLColor.amber
        NoopIntakeCard(tint: tone) {
            NoopIntakeHeader(symbol: "figure.run", tint: tone, title: "Before you train", chevron: false)
            if let usual {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(clockMinute(usual)).noopCardFont(.outfit(NoopType.title2, weight: .medium)).foregroundStyle(NoopOutlineInk(NoopHTMLColor.ink))
                    Text("your usual start").noopCardFont(.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                }
                step("A meal with carbs and some protein", String(localized: "by \(clockMinute(usual - 120))"))
                step("Or a small carb snack", String(localized: "by \(clockMinute(usual - 45))"))
                NoopIntakeNote(text: String(localized: "From your last \(sessions) sessions. Keep fat and fibre light in the hour before."))
            } else {
                NoopIntakeNote(text: sessions >= 4 ? String(localized: "Your sessions start at different times, so there's no usual time to plan for yet.")
                                                   : String(localized: "After four sessions at a similar time, this tells you when to eat before training."))
            }
        }
        .task(id: visits) {
            let rows = await repo.workoutRows(days: 28)
            let minutes = rows.map { minuteOfDay($0.startTs) }
            sessions = rows.count
            // Only when the sessions really cluster: the mean direction of their clock times is long (R ≥ 0.6, about ±2 h).
            let angles = minutes.map { Double($0) / 1440 * 2 * .pi }
            let r = angles.isEmpty ? 0 : hypot(angles.map(sin).reduce(0, +), angles.map(cos).reduce(0, +)) / Double(angles.count)
            usual = rows.count >= 4 && r >= 0.6 ? LogTimeline.usualMinute(minutes) : nil
        }
    }

    private func step(_ what: String, _ when: String) -> some View {
        HStack {
            Text(what.noopLocalized).noopCardFont(.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.ink)
            Spacer()
            Text(when).noopCardFont(.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.amber).monospacedDigit()
        }
    }
}
