import Foundation
import WhoopStore
import StrandAnalytics

/// Everything the water screen shows for one day, read once and handed to `HydrationEngine`.
struct HydrationDay: Equatable {
    var entries: [HydrationEntry]
    var importedMl: Double
    var foodMl: Double
    var need: HydrationEngine.Need
    var window: HydrationEngine.Window
    var shape: [Double]
    /// The wearer's usual glass of water: the median of their water entries, else 250 ml.
    var glassMl: Int
    /// Up to three drinks the wearer often has around this time of day, besides their usual glass.
    var usuals: [Usual]
    /// Every drink in the hold picker's order: the usual in the middle, then the most logged alternating
    /// left and right of it (`arcOrder`).
    var arcOrder: [HydrationDrink] = HydrationDrink.allCases
    /// Drinks logged as food (Nutrition, Timeline). Their water is already inside `foodMl`.
    var foodDrinks: [FoodDrink] = []
    /// The apps behind `importedMl` (a LARQ bottle's app, say), the one that logged most first.
    var importedSources: [String] = []
    /// Water imported over the last 7 days, for the Apple Health hint.
    var importedWeekMl: Double = 0
    /// The drinks behind `importedMl`, each with its time, oldest first. Empty for a day known only by its sum.
    var importedDrinks: [ImportedDrink] = []
    /// Water the stored day total holds beyond the drinks listed (a restored day, whose drinks a backup does not
    /// carry), so this screen and the history count the same total. It shrinks as drinks are listed.
    var restoredMl: Double = 0

    struct FoodDrink: Equatable, Identifiable {
        var id: String
        var name: String
        var kind: HydrationDrink
        var ml: Double
        var at: Date?
    }

    /// A drink another app wrote to Health. `ml` is the water that app counted for it.
    struct ImportedDrink: Equatable, Identifiable {
        var id: String
        var kind: HydrationDrink
        var ml: Double
        var at: Date
        var app: String
        /// Hours since its day's midnight.
        var hour: Double

        init?(_ row: LogEntryRow) {
            guard row.id.hasPrefix(LogBook.importedDrinkPrefix), let start = row.start, let ml = row.amount,
                  let midnight = HistoryDateWindow.date(dayKey: row.day) else { return nil }
            let raw = row.id.dropFirst(LogBook.importedDrinkPrefix.count).prefix { $0 != "-" }
            id = row.id
            kind = HydrationDrink(rawValue: String(raw)) ?? .water
            self.ml = ml
            at = Date(timeIntervalSince1970: TimeInterval(start))
            let note = row.note ?? ""
            app = kind == .water ? note : note.components(separatedBy: " · ").dropFirst().joined(separator: " · ")
            hour = at.timeIntervalSince(midnight) / 3600
        }
    }

    /// Imported water with no drink behind it: a day kept as a sum.
    var importedRestMl: Double { max(0, importedMl - importedDrinks.reduce(0) { $0 + $1.ml }) }

    /// Water from what was eaten, without the drinks logged as food.
    var eatenMl: Double { max(0, foodMl - foodDrinks.reduce(0) { $0 + $1.ml }) }

    struct Usual: Equatable, Identifiable {
        var drink: HydrationDrink
        var ml: Int
        var id: String { "\(drink.rawValue)-\(ml)" }
    }

    var drankMl: Double { HydrationEntries.total(entries) + restoredMl + importedMl }
    /// Imported water worth a row of its own (a millilitre or more).
    var showsImported: Bool { importedMl >= 1 }
    var totalMl: Double { drankMl + foodMl }

    func status(at date: Date) -> HydrationEngine.Status {
        HydrationEngine.status(totalML: totalMl, needML: need.totalML, hour: Self.hour(date),
                               window: window, shape: shape, glassML: Double(glassMl))
    }

    /// Hours since the midnight that starts `date`'s day (`NoopCycleDay`): a drink at 00:30 before sleep is
    /// hour 24.5 of the day it belongs to, not hour 0.5 of a new one.
    static func hour(_ date: Date) -> Double {
        date.timeIntervalSince(NoopCycleDay.dayStart(for: date)) / 3600
    }

    /// The usual glass from past water entries.
    static func glass(from entries: [HydrationEntry]) -> Int {
        let sizes = entries.filter { $0.kind == .water }.map(\.amountMl).sorted()
        guard !sizes.isEmpty else { return 250 }
        return sizes[sizes.count / 2]
    }

    /// The hold picker's order: the usual drink in the middle, the 2nd most logged first
    /// left, the 3rd first right, and so on outward, so the likely drinks sit nearest the finger and both ends
    /// are in reach. Ranked by the usuals (this time of day), then how often each drink was logged at all, then
    /// the catalogue order.
    static func arcOrder(usuals: [Usual], entries: [HydrationEntry]) -> [HydrationDrink] {
        let all = HydrationDrink.allCases
        let counts = Dictionary(entries.map { ($0.kind, 1) }, uniquingKeysWith: +)
        let byCount = all.sorted { (counts[$0] ?? 0, -all.firstIndex(of: $0)!) > (counts[$1] ?? 0, -all.firstIndex(of: $1)!) }
        var ranked: [HydrationDrink] = []
        for d in usuals.map(\.drink) + byCount where !ranked.contains(d) { ranked.append(d) }
        var out = Array(repeating: HydrationDrink.water, count: ranked.count)
        let mid = ranked.count / 2
        for (k, d) in ranked.enumerated() {
            out[k == 0 ? mid : k % 2 == 1 ? mid - (k + 1) / 2 : mid + k / 2] = d
        }
        return out
    }

    /// The drinks most often logged within two hours of `hour`, then the most logged at any time; the usual glass of
    /// water is the tap, so it is left
    /// out. Only a wearer with too little history gets coffee, sparkling and tea at their usual sizes.
    static func usuals(from entries: [HydrationEntry], hour: Double, glassMl: Int) -> [Usual] {
        func ranked(_ list: [HydrationEntry]) -> [Usual] {
            var counts: [Usual: Int] = [:]
            for e in list {
                let u = Usual(drink: e.kind, ml: e.amountMl)
                if u.drink == .water && u.ml == glassMl { continue }
                counts[u, default: 0] += 1
            }
            return counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key.id < $1.key.id }.map(\.key)
        }
        var out = ranked(entries.filter { abs(Self.hour($0.loggedAt) - hour) <= 2 })
        for u in ranked(entries) where out.count < 3 && !out.contains(u) { out.append(u) }
        for d in [HydrationDrink.coffee, .sparkling, .tea] where out.count < 3 && !out.contains(where: { $0.drink == d }) {
            out.append(Usual(drink: d, ml: d.usualSize))
        }
        return Array(out.prefix(3))
    }
}

extension HydrationDay.Usual: Hashable {}

/// One past day of water, for the streak, the quest and the week row.
struct HydrationHistoryDay: Equatable {
    var date: Date
    var totalMl: Double
    var needMl: Int
    /// Anything logged or imported that day; a day with nothing says nothing about the habit.
    var logged: Bool
    var perfect: Bool

    var share: Double { needMl > 0 ? totalMl / Double(needMl) : 0 }
    var hit: Bool { HydrationEngine.dayHit(totalML: totalMl, needML: needMl) }
}

/// The wearer's own water base: nil follows the base for their sex.
enum HydrationGoal {
    static let ownBaseKey = "water.ownBaseML"

    static var ownBaseML: Int? {
        get { (UserDefaults.standard.object(forKey: ownBaseKey) as? Int).flatMap { $0 > 0 ? $0 : nil } }
        set {
            if let newValue { UserDefaults.standard.set(newValue, forKey: ownBaseKey) }
            else { UserDefaults.standard.removeObject(forKey: ownBaseKey) }
        }
    }
}

/// Water a finished workout adds to its day (24 Dec 2026).
enum HydrationWorkouts {
    /// The first Aura day it counts on. Days before keep the goal they had, so no water day already won is lost.
    static let startKey = "water.workoutExtraFrom"

    static func startDay(now: Date = Date()) -> String {
        if let kept = UserDefaults.standard.string(forKey: startKey) { return kept }
        let today = NoopCycleDay.day(for: now)
        UserDefaults.standard.set(today, forKey: startKey)
        return today
    }
}

/// The one-line Apple Health hint on the water page, for a bottle whose app writes water to Health (LARQ).
enum WaterHealthHint {
    static let dismissedKey = "water.healthHint.dismissed"
    /// A hidden hint comes back after this long, in case the wearer gets a bottle later.
    static let quietFor: TimeInterval = 90 * 86_400

    /// Shown when Health can work on this install, and either Aura has no Health access or no other app wrote
    /// water to Health in the last 7 days; never within `quietFor` of being hidden.
    static func shows(healthUsable: Bool, healthConnected: Bool, importedWeekMl: Double,
                      dismissedAt: Date?, now: Date) -> Bool {
        guard healthUsable else { return false }
        if let dismissedAt, now.timeIntervalSince(dismissedAt) < quietFor { return false }
        return !healthConnected || importedWeekMl <= 0
    }
}

extension Repository {

    /// Today's water, as the screen needs it.
    func hydrationDay(sex: String, now: Date = Date()) async -> HydrationDay {
        let cal = Calendar.current
        let day = NoopCycleDay.day(for: now)
        let todayStart = NoopCycleDay.dayStart(for: now)

        // Window: this morning's wake from the strap, tonight's bedtime by the alarm or the usual one of three weeks.
        let routine = await usualRoutine()
        let nowTs = Int(now.timeIntervalSince1970)
        let lastNight = await allSleepSessions(days: 2)
            .filter { $0.startTs >= nowTs - 20 * 3600 && $0.endTs <= nowTs && $0.endTs - $0.startTs >= 3 * 3600 }
            .max { $0.endTs < $1.endTs }
        let wake = lastNight.map { Date(timeIntervalSince1970: TimeInterval($0.endTs)) }
            .flatMap { $0 >= todayStart ? HydrationDay.hour($0) : nil }
        let bedHour = Double(TonightBed.alarmMinute(now: now) ?? routine.bedtime) / 60
        let window = HydrationEngine.window(todayWake: wake, recentWakes: [Double(routine.wake) / 60],
                                            recentBeds: [bedHour < 12 ? bedHour + 24 : bedHour])

        let need = await hydrationNeedParts(day: day, sex: sex)

        // The last four weeks of entries: the usual glass, the usual drinks and the pace shape.
        var past: [HydrationEntry] = []
        var days: [[Double]] = []
        let monthAgo = cal.date(byAdding: .day, value: -28, to: todayStart) ?? todayStart
        let others = await importedDrinks(from: Repository.localDayKey(monthAgo), to: day)
        for k in 1...28 {
            guard let d = cal.date(byAdding: .day, value: -k, to: todayStart) else { continue }
            let key = Repository.localDayKey(d)
            let list = hydrationEntries(day: key)
            past += list
            let hours = list.map { HydrationDay.hour($0.loggedAt) } + (others[key] ?? []).map(\.hour)
            days.append(hours.map { ($0 - window.start) / max(1, window.length) })
        }
        let glass = HydrationDay.glass(from: past)
        let usuals = HydrationDay.usuals(from: past, hour: HydrationDay.hour(now), glassMl: glass)
        // Food tracking off: the day counts as one with no food logged, so its water is left out, as the goal
        // leaves food its share (`hydrationNeedParts`). Until the day's food is logged in full, only drinks logged as
        // food count: the goal's food share stands for the rest.
        let logged = NoopFood.on ? await completeFoodDays(from: day, to: day) : (food: [:], complete: [])
        let foodDay = logged.food[day] ?? FoodLog.Day(foods: [])
        let food = Repository.countedFoodWater(foodDay, complete: logged.complete.contains(day))

        let entries = hydrationEntries(day: day)
        return HydrationDay(entries: entries, importedMl: await hydrationImportedTotal(day: day),
                            foodMl: food, need: need, window: window, shape: HydrationEngine.learnedShape(days: days),
                            glassMl: glass, usuals: usuals, arcOrder: HydrationDay.arcOrder(usuals: usuals, entries: past),
                            foodDrinks: Repository.foodDrinks(foodDay), importedSources: hydrationImportedSources(day: day),
                            importedWeekMl: await hydrationImportedWeek(endingOn: day),
                            importedDrinks: others[day] ?? [],
                            restoredMl: max(0, await hydrationManualTotal(day: day) - HydrationEntries.total(entries)))
    }

    /// The last `n` days of water, oldest first, today last: what each day counted, its need, whether anything
    /// was logged, and for the last week whether it was perfect (never a glass behind, goal hit). For the
    /// water streak, the water quest and the week row on the water screen.
    func hydrationHistory(days n: Int, sex: String, now: Date = Date()) async -> [HydrationHistoryDay] {
        let cal = Calendar.current
        let today = NoopCycleDay.dayStart(for: now)
        let dates = (0..<n).reversed().compactMap { cal.date(byAdding: .day, value: -$0, to: today) }
        guard let first = dates.first else { return [] }
        let from = Repository.localDayKey(first), to = Repository.localDayKey(today)
        var manual: [String: Double] = [:], imported: [String: Double] = [:]
        if let store = await storeHandle() {
            for p in (try? await store.metricSeries(deviceId: HydrationStore.sourceId, key: HydrationStore.key, from: from, to: to)) ?? [] {
                manual[p.day] = p.value
            }
            for p in (try? await store.metricSeries(deviceId: HydrationStore.sourceId, key: HydrationStore.importedKey, from: from, to: to)) ?? [] {
                imported[p.day] = p.value
            }
        }
        let food = NoopFood.on ? await completeFoodDays(from: from, to: to) : (food: [:], complete: [])
        let body = await hydrationBody(sex: sex)
        let routine = await usualRoutine()
        let bed = Double(routine.bedtime) / 60
        let window = HydrationEngine.window(todayWake: nil, recentWakes: [Double(routine.wake) / 60],
                                            recentBeds: [bed < 12 ? bed + 24 : bed])
        // Today runs to tonight's bedtime, as `hydrationDay` draws it.
        let tonight = TonightBed.alarmMinute(now: now).map { Double($0) / 60 }.map {
            HydrationEngine.window(todayWake: nil, recentWakes: [Double(routine.wake) / 60], recentBeds: [$0 < 12 ? $0 + 24 : $0])
        }
        let glass = Double(usualGlassMl(now: now))
        let worked = await creditedWorkoutKcal(from: from, to: to, now: now)
        // Only the last week is read for a perfect day.
        let others = await importedDrinks(from: Repository.localDayKey(dates[max(0, dates.count - 7)]), to: to)
        return dates.enumerated().map { i, date in
            let key = Repository.localDayKey(date)
            let entries = hydrationEntries(day: key)
            let complete = food.complete.contains(key)
            let base = (imported[key] ?? 0) + (food.food[key].map { Repository.countedFoodWater($0, complete: complete) } ?? 0)
            let total = (manual[key] ?? 0) + base
            let need = HydrationEngine.need(body: body, pal: hydrationPAL(before: key, credited: worked),
                                            weather: DayWeather.conditions(day: key),
                                            ownBaseML: HydrationGoal.ownBaseML,
                                            foodLogged: complete, workoutKcal: worked[key] ?? 0).totalML
            let isToday = i == dates.count - 1
            let timed = others[key] ?? []
            let perfect = i >= dates.count - 7 && HydrationEngine.perfectDay(
                drinks: entries.map { (hour: HydrationDay.hour($0.loggedAt), ml: $0.creditedMl) } + timed.map { (hour: $0.hour, ml: $0.ml) },
                baseML: max(0, base - timed.reduce(0) { $0 + $1.ml }), needML: need,
                window: isToday ? tonight ?? window : window, glassML: glass, untilHour: isToday ? HydrationDay.hour(now) : window.end)
            return HydrationHistoryDay(date: date, totalMl: total, needMl: need,
                                       logged: !entries.isEmpty || manual[key] != nil || imported[key] != nil,
                                       perfect: perfect)
        }
    }

    /// The wearer's usual glass of water, from the last four weeks.
    func usualGlassMl(now: Date = Date()) -> Int {
        let cal = Calendar.current
        let today = NoopCycleDay.dayStart(for: now)
        let past = (1...28).flatMap { k -> [HydrationEntry] in
            guard let d = cal.date(byAdding: .day, value: -k, to: today) else { return [] }
            return hydrationEntries(day: Repository.localDayKey(d))
        }
        return HydrationDay.glass(from: past)
    }

    /// A day's water need: the wearer's body, their activity over the week before, its finished workouts and its weather
    /// (`DayWeather`, when on), less food's share until the day's food is logged in full (`isCompleteFoodDay`).
    /// Every screen that shows a water goal reads this, so they agree.
    func hydrationNeedParts(day: String, sex: String) async -> HydrationEngine.Need {
        let complete = NoopFood.on ? (await completeFoodDays(from: day, to: day)).complete.contains(day) : false
        let worked = await creditedWorkoutKcal(from: day, to: day)
        return HydrationEngine.need(body: await hydrationBody(sex: sex), pal: hydrationPAL(before: day, credited: worked),
                                    weather: DayWeather.conditions(day: day), ownBaseML: HydrationGoal.ownBaseML,
                                    foodLogged: complete, workoutKcal: worked[day] ?? 0)
    }

    /// What the finished workouts of `from...to`, and of the week before `from`, are credited as water, by the Aura day
    /// each ended on. Read from the workouts themselves, so a corrected or deleted one corrects the goal. Empty while
    /// the wearer's own base is in use: their number stays, and the average keeps every workout.
    func creditedWorkoutKcal(from: String, to: String, now: Date = Date()) async -> [String: Double] {
        guard HydrationGoal.ownBaseML == nil, let first = HistoryDateWindow.date(dayKey: from),
              let start = Calendar.current.date(byAdding: .day, value: -7, to: first) else { return [:] }
        let earliest = max(Repository.localDayKey(start), HydrationWorkouts.startDay(now: now))
        guard earliest <= to else { return [:] }
        let span = max(1, (Calendar.current.dateComponents([.day], from: start, to: now).day ?? 0) + 2)
        // Only the calories are read, so the heart rate pass is skipped.
        let rows = await workoutRows(days: span, reconcileHrCap: 0)
        var byDay: [String: [Double]] = [:]
        for row in rows where row.endTs <= Int(now.timeIntervalSince1970) {
            guard let kcal = row.energyKcal else { continue }
            let day = NoopCycleDay.day(for: Date(timeIntervalSince1970: TimeInterval(row.endTs)))
            if day >= earliest, day <= to { byDay[day, default: []].append(kcal) }
        }
        return byDay.mapValues(HydrationEngine.creditedWorkoutKcal).filter { $0.value > 0 }
    }

    /// The body the need is worked out for: the profile's age and weight (the newest weigh-in), and fat-free
    /// mass when a scale or Apple Health measured it in the last 60 days.
    func hydrationBody(sex: String) async -> HydrationEngine.Body {
        let profile = ProfileStore.persistedUserProfile
        let lean = await NoopBodySeries.daily(.leanMass, repo: self).last
        let recent = lean.flatMap { HistoryDateWindow.date(dayKey: $0.day) }.map { Date().timeIntervalSince($0) < 60 * 86_400 } ?? false
        return HydrationEngine.Body(age: profile.age, sex: sex, weightKg: profile.weightKg,
                                    fatFreeKg: recent ? lean?.value : nil)
    }

    /// The average PAL (a day's whole burn over the resting rate) of the complete days in the week before `day`.
    /// The turnover study measured water over one to two weeks, so a week's activity is what its equation reads,
    /// and the goal does not jump during a workout. What a day's workouts were credited as water that day (`credited`)
    /// is left out. Nil with fewer than three days measured.
    func hydrationPAL(before day: String, credited: [String: Double]) -> Double? {
        let profile = ProfileStore.persistedUserProfile
        guard let bmr = Calories.bmrKcalPerDay(profile: profile), bmr > 0,
              let end = HistoryDateWindow.date(dayKey: day),
              let start = Calendar.current.date(byAdding: .day, value: -7, to: end) else { return nil }
        let from = Repository.localDayKey(start)
        let sources = energySources
        let week = days.filter { $0.day >= from && $0.day < day }.compactMap { row in
            DayEnergy.totalKcal(row, sources: sources, profile: profile).map { (totalKcal: $0, creditedKcal: credited[row.day] ?? 0) }
        }
        return HydrationEngine.averagePAL(days: week, bmr: bmr)
    }

    func hydrationNeed(day: String, sex: String) async -> Double {
        Double(await hydrationNeedParts(day: day, sex: sex).totalML)
    }

    /// What a day's water shows everywhere: drinks (credited), Apple Health water and water in food
    /// (`countedFoodWater`).
    func hydrationCountedTotal(day: String) async -> Double {
        guard NoopFood.on else { return await hydrationTotal(day: day) }
        let logged = await completeFoodDays(from: day, to: day)
        let food = logged.food[day].map { Repository.countedFoodWater($0, complete: logged.complete.contains(day)) } ?? 0
        return await hydrationTotal(day: day) + food
    }

    /// The water a day's food counts. Logged in full, all of it, and the goal keeps no food share. Until then only
    /// drinks logged as food: the goal's food share stands for what was eaten, so it is never counted twice.
    static func countedFoodWater(_ day: FoodLog.Day, complete: Bool) -> Double {
        complete ? foodWater(day) : foodDrinks(day).reduce(0) { $0 + $1.ml }
    }

    /// Water in a day's food, each food discounted for alcohol as drinks are: wine logged as food counts
    /// nothing, as it does logged as a drink.
    static func foodWater(_ day: FoodLog.Day) -> Double {
        day.foods.reduce(0) { $0 + foodWater($1.food) }
    }

    /// Water in one logged food. A drink with no water value (a black coffee from a search, 18 Nov 2026) has
    /// it worked out from its size and macros; with no size, the drink's usual cup times the servings.
    static func foodWater(_ f: FoodLogRow) -> Double {
        let n = f.nutrients
        let solids = (n[.protein] ?? 0) + (n[.carbs] ?? 0) + (n[.fat] ?? 0)
        if let water = n[.water], water > 0 {
            return HydrationEngine.creditedFoodWaterML(waterG: water, alcoholG: n[.alcohol] ?? 0, solidsG: solids)
        }
        guard let kind = drinkKind(f) else { return 0 }
        let grams = f.grams ?? Double(kind.usualSize) * max(f.servings, 1)
        let water = HydrationEngine.foodWaterML(.init(grams: grams, proteinG: n[.protein] ?? 0, carbsG: n[.carbs] ?? 0,
                                                      fatG: n[.fat] ?? 0, fiberG: n[.fiber], alcoholG: n[.alcohol],
                                                      isDrink: true)) ?? 0
        // No alcohol value: beer and wine take the water screen's discount instead.
        return n[.alcohol] == nil ? water * kind.factor : water
    }

    /// The drink a logged food is, by its name or serving; nil for food.
    static func drinkKind(_ f: FoodLogRow) -> HydrationDrink? {
        guard MealReader.isDrink(name: f.name, portions: [f.serving].compactMap { $0 }) else { return nil }
        let name = f.name.lowercased()
        let kinds: [(HydrationDrink, [String])] = [
            (.coffee, ["coffee", "latte", "cappuccino", "espresso", "freddo", "frappe"]), (.tea, ["tea"]),
            (.beer, ["beer"]), (.wine, ["wine"]), (.milk, ["milk", "kefir", "ayran"]),
            (.juice, ["juice", "smoothie", "lemonade"]), (.sparkling, ["soda", "cola", "sparkling"])]
        return kinds.first { $0.1.contains { name.contains($0) } }?.0 ?? .water
    }

    /// Drinks logged as food on a day, for the water screen's drinks list.
    static func foodDrinks(_ day: FoodLog.Day) -> [HydrationDay.FoodDrink] {
        day.foods.compactMap { f in
            guard let kind = drinkKind(f.food) else { return nil }
            let ml = foodWater(f.food)
            guard ml >= 1 else { return nil }
            return .init(id: f.food.id, name: f.food.name, kind: kind, ml: ml,
                         at: f.entry.start.map { Date(timeIntervalSince1970: TimeInterval($0)) })
        }
    }

    /// Log a drink from the water screen. Coffee, tea and alcohol also write their own log rows, as the
    /// timeline always has. Returns the water entry and those rows, which is what an undo takes back.
    /// `id`: the entry's id when the screen already shows the drink, so the stored row is the same row.
    func logDrink(_ drink: HydrationDrink, ml: Int, at: Date = Date(), id: UUID = UUID()) async -> (entry: HydrationEntry?, side: [LogEntryRow]) {
        let day = NoopCycleDay.day(for: at)
        await logHydration(amountMl: ml, day: day, at: at, drink: drink, id: id)
        let entries = hydrationEntries(day: day)
        let entry = entries.first { $0.id == id } ?? entries.last
        var side: [LogEntryRow] = []
        if let item = drink.sideItem {
            let start = Int(at.timeIntervalSince1970)
            switch drink {
            case .coffee:
                side = await addLogEntry(item: item, day: day, start: start,
                                         amount: drink.caffeineMgPerMl.map { (Double(ml) * $0).rounded() }, unit: "mg", source: .tap,
                                         creditWater: false)
            case .beer, .wine:
                side = await addLogEntry(item: item, day: day, start: start, note: drink.name, source: .tap, creditWater: false)
            default:
                side = await addLogEntry(item: item, day: day, start: start, source: .tap, creditWater: false)
            }
        }
        return (entry, side)
    }

    /// What `deleteDrink` removed: the drink, the day it was kept under and its timeline row, for Undo.
    struct RemovedDrink {
        let entry: HydrationEntry
        let day: String
        let side: LogEntryRow?
    }

    /// Remove a drink from the water screen's list. Tea, coffee, electrolytes and alcohol go with their own
    /// timeline row, which takes the water with it.
    @discardableResult
    func deleteDrink(_ e: HydrationEntry) async -> RemovedDrink {
        let day = hydrationDayHolding(e)
        if let item = e.kind.sideItem {
            let at = e.loggedAt.timeIntervalSince1970
            if let row = await logEntries(day: day).first(where: { r in
                r.item == item && r.start.map { abs(Double($0) - at) < 2 } == true
            }) {
                _ = await deleteLogEntry(row)
                return RemovedDrink(entry: e, day: day, side: row)
            }
        }
        await deleteHydrationEntry(id: e.id, day: day)
        return RemovedDrink(entry: e, day: day, side: nil)
    }

    /// Undo `deleteDrink`: the same drink (id, time, amount) and its timeline row with the mg, note and end
    /// it had. A drink that had no timeline row gets none back.
    func restoreDrink(_ removed: RemovedDrink) async {
        let e = removed.entry
        guard let old = removed.side else {
            await logHydration(amountMl: e.amountMl, day: removed.day, at: e.loggedAt, drink: e.kind, id: e.id)
            return
        }
        let logged = await logDrink(e.kind, ml: e.amountMl, at: e.loggedAt, id: e.id)
        guard let row = logged.side.first(where: { $0.item == old.item }),
              row.amount != old.amount || row.note != old.note || row.end != old.end else { return }
        await updateLogEntry(row, start: row.start, end: old.end, amount: old.amount, note: old.note)
    }

    /// Take back a drink logged with `logDrink`.
    func undoDrink(_ logged: (entry: HydrationEntry?, side: [LogEntryRow])) async {
        if let e = logged.entry { await deleteHydrationEntry(id: e.id, day: hydrationDayHolding(e)) }
        for row in logged.side { _ = await deleteLogEntry(row) }
    }

    /// The day key an entry is stored under: its day by the rule, or the calendar day for a drink filed
    /// before the rule (15 Nov 2026) or before its night was moved.
    func hydrationDayHolding(_ e: HydrationEntry) -> String {
        let ruled = NoopCycleDay.day(for: e.loggedAt)
        if hydrationEntries(day: ruled).contains(where: { $0.id == e.id }) { return ruled }
        return Repository.localDayKey(e.loggedAt)
    }
}
