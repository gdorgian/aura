import Foundation

// HydrationEngine.swift — the math behind Aura's water screen (13 Nov 2026). Pure, local, unit-tested.
//
// Five pieces, each a plain function so the screen, widgets, reminders and Live Activity read the same answer:
//   window      when you drink today: wake → habitual bedtime − 2 h
//   need        how much: body + activity + weather, each part kept so the screen can show the sums
//   foodWater   how much water a logged food or drink brings
//   paceShare   what share of the need should be in you by a given hour (learned from your own logging)
//   status      pace, deficit and how fresh the glass looks
//
// Sources and assumptions:
// - Need (14 Nov 2026): Yamada et al., Science 378:909 (2022), water turnover measured with deuterium in 5,604
//   people from 26 countries. Eq. 1 (weight and sex) and eq. 2 (fat-free mass, when a scale gives it) predict
//   turnover from activity (PAL), body, age, temperature, humidity and altitude; they explain about 47% of the
//   spread between people. Food plus drinks is about 85% of turnover (metabolic water ~10%, breath and skin
//   uptake 2–3% each). Replaces the National Academies' 3.7 / 2.7 L, which is median US intake, not a need.
// - Food's share of intake is unmeasured (surveys say 20–50%); 20% is credited when no food is logged.
// - Food water: measured (USDA nutrient 255) when present; else mass balance, grams − protein − carbs − fat
//   − fibre − alcohol − ash. Alcohol: see `alcoholFactor(share:)`.
public enum HydrationEngine {

    // MARK: - Window

    /// The drinking day in hours after local midnight. `end` may pass 24 for a late night.
    public struct Window: Equatable, Sendable {
        public var start: Double
        public var end: Double
        public init(start: Double, end: Double) { self.start = start; self.end = end }
        public var length: Double { end - start }
    }

    public static let defaultWakeHour = 7.0
    public static let defaultBedHour = 23.0
    /// Drinking stops this long before bed, so nights aren't broken.
    public static let stopBeforeBedHours = 2.0
    /// A day shorter than this is a data error; the window is stretched to it.
    public static let minimumWindowHours = 8.0

    /// Today's window. `todayWake` is the strap's wake time this morning; `recentBeds` are recent bedtimes in
    /// hours after midnight (a bedtime of 00:30 is 24.5). Missing data falls back to the median, then the default.
    public static func window(todayWake: Double?, recentWakes: [Double], recentBeds: [Double]) -> Window {
        let wake = todayWake ?? median(recentWakes) ?? defaultWakeHour
        let bed = median(recentBeds) ?? defaultBedHour
        let end = max(bed - stopBeforeBedHours, wake + minimumWindowHours)
        return Window(start: wake, end: end)
    }

    // MARK: - Need

    /// The wearer, as the turnover equations read them.
    public struct Body: Equatable, Sendable {
        public var age: Double
        /// 1 male, 0 female, 0.5 anyone else or not given (eq. 1's sex term).
        public var maleShare: Double
        public var weightKg: Double
        /// From a scale or Apple Health; eq. 2 is used when it is known.
        public var fatFreeKg: Double?
        public init(age: Double, sex: String, weightKg: Double, fatFreeKg: Double? = nil) {
            switch sex.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "male", "m": maleShare = 1
            case "female", "f": maleShare = 0
            default: maleShare = 0.5
            }
            self.age = age; self.weightKg = weightKg; self.fatFreeKg = fatFreeKg
        }
    }

    /// The day's weather where the wearer is: mean air temperature, mean relative humidity, altitude.
    public struct Weather: Equatable, Sendable {
        public var meanC: Double
        public var humidity: Double
        public var altitudeM: Double
        public init(meanC: Double, humidity: Double, altitudeM: Double) {
            self.meanC = meanC; self.humidity = humidity; self.altitudeM = altitudeM
        }
    }

    /// The day's need, in ml, with its parts. Activity and weather are measured from a light day (PAL 1.5)
    /// in mild weather (15 °C, 60% humidity, sea level), so either can be below zero.
    public struct Need: Equatable, Sendable {
        public var baseML: Int
        public var activityML: Int
        public var weatherML: Int
        /// Water food is assumed to bring when the wearer logs no food, taken off the base (see `need`).
        public var foodCreditML: Int = 0
        /// The base is the wearer's own figure, not the worked-out one.
        public var ownBase = false
        /// The worked-out base, shown as the suggestion while the wearer's own is in use.
        public var workedBaseML = 0
        /// What a workout finished today adds (`workoutML(credited:)`).
        public var workoutML = 0
        /// To the nearest 50 ml, half up.
        public var totalML: Int { max(0, baseML - foodCreditML + activityML + weatherML + workoutML + 25) / 50 * 50 }
    }

    /// The share of intake that food brings, credited when no food is logged (surveys: 20–50%).
    public static let foodShareOfTotal = 0.2
    /// Food plus drinks as a share of turnover (Yamada et al. 2022).
    public static let intakeShareOfTurnover = 0.85
    /// The range a wearer's own base can take, in ml.
    public static let ownBaseRange = 1000...6000
    public static let referencePAL = 1.5
    public static let referenceWeather = Weather(meanC: 15, humidity: 60, altitudeM: 0)
    /// The PAL range the equations are read in; outside it a day's energy is more likely wrong than real.
    public static let palRange = 1.2...2.5

    /// Water turnover in ml/day: eq. 2 with fat-free mass, else eq. 1. High-HDI country, not an athlete
    /// (a training load shows in PAL).
    public static func turnoverML(body b: Body, pal: Double, weather w: Weather) -> Double {
        if let ffm = b.fatFreeKg, ffm > 0 {
            return 861.9 * pal + 37.34 * ffm + 4.288 * w.humidity + 0.5140 * w.altitudeM
                - 0.3625 * b.age * b.age + 29.42 * b.age + 1.937 * w.meanC * w.meanC - 23.15 * w.meanC - 984.8
        }
        return 1076 * pal + 14.34 * b.weightKg + 374.9 * b.maleShare + 5.823 * w.humidity + 0.4726 * w.altitudeM
            - 0.3529 * b.age * b.age + 24.78 * b.age + 1.865 * w.meanC * w.meanC - 19.66 * w.meanC - 713.1
    }

    /// The day's need: food and drinks for the wearer's body on a light day in mild weather, plus what their
    /// activity and the weather add (or take off). `pal` nil or `weather` nil read as the reference.
    /// - The base is food and drinks together, so food water counts toward it. A wearer who logs no food
    ///   (`foodLogged` false) gets 20% of the base credited to food instead.
    /// - `ownBaseML` replaces the base and is what the wearer wants to drink: no food credit. Activity and
    ///   weather still add.
    /// - `workoutKcal` is what the day's finished workouts are credited (`creditedWorkoutKcal`). It adds nothing to
    ///   a base the wearer set.
    public static func need(body: Body, pal: Double?, weather: Weather?, ownBaseML: Int? = nil,
                            foodLogged: Bool = true, workoutKcal: Double = 0) -> Need {
        let p = min(palRange.upperBound, max(palRange.lowerBound, pal ?? referencePAL))
        let w = weather ?? referenceWeather
        let ref = turnoverML(body: body, pal: referencePAL, weather: referenceWeather)
        let k = intakeShareOfTurnover
        let worked = Int((ref * k).rounded())
        let own = ownBaseML.map { min(ownBaseRange.upperBound, max(ownBaseRange.lowerBound, $0)) }
        let base = own ?? worked
        return Need(baseML: base,
                    activityML: Int(((turnoverML(body: body, pal: p, weather: referenceWeather) - ref) * k).rounded()),
                    weatherML: Int(((turnoverML(body: body, pal: referencePAL, weather: w) - ref) * k).rounded()),
                    foodCreditML: own == nil && !foodLogged ? Int((Double(base) * foodShareOfTotal).rounded()) : 0,
                    ownBase: own != nil, workedBaseML: worked,
                    workoutML: own == nil ? workoutML(credited: workoutKcal) : 0)
    }

    // MARK: - Water after a hard workout

    /// A day's first workout calories are an ordinary active day's: they stay in the week's average (`averagePAL`).
    public static let workoutFreeKcal = 200.0
    /// The most a day's workouts add, in ml.
    public static let workoutCeilingML = 1000.0
    /// Water per kcal burned: 1 ml, the low end of the National Research Council's 1 to 1.5 ml per kcal
    /// (Recommended Dietary Allowances, 10th ed., 1989).
    public static let workoutMLPerKcal = 1.0

    /// The part of a day's finished workouts that is given back as water that same day. The goal of that day adds
    /// it and the average of the days after leaves it out (`averagePAL`), both from this one number, so a workout
    /// never counts twice. What is under the free part or over the ceiling stays in the average.
    public static func creditedWorkoutKcal(_ workouts: [Double]) -> Double {
        let sum = workouts.filter { $0.isFinite && $0 > 0 }.reduce(0, +)
        return min(workoutCeilingML / workoutMLPerKcal, max(0, sum - workoutFreeKcal))
    }

    /// The credited part in ml, to the nearest 50.
    public static func workoutML(credited kcal: Double) -> Int {
        Int((max(0, kcal) * workoutMLPerKcal / 50).rounded()) * 50
    }

    /// The average PAL of the days before a goal: each day's whole burn less what its workouts were already credited,
    /// over the resting rate. A day never reads under rest. Nil with fewer than three days.
    public static func averagePAL(days: [(totalKcal: Double, creditedKcal: Double)], bmr: Double) -> Double? {
        guard bmr > 0, days.count >= 3 else { return nil }
        return days.map { max(bmr, $0.totalKcal - $0.creditedKcal) / bmr }.reduce(0, +) / Double(days.count)
    }

    /// Non-sweat mass lost per kcal (breath water and gas exchange), in g.
    static let nonSweatGramsPerKcal = 0.2

    /// One weighed workout's sweat rate in ml/kcal: mass lost plus what was drunk during, minus non-sweat loss.
    /// Nil when the numbers can't be a real session (no energy, implausible result).
    public static func measuredSweatRate(kgBefore: Double, kgAfter: Double, drankML: Double, kcal: Double) -> Double? {
        guard kcal > 50 else { return nil }
        let sweatML = (kgBefore - kgAfter) * 1000 + drankML - nonSweatGramsPerKcal * kcal
        let rate = sweatML / kcal
        return (0.2...4).contains(rate) ? rate : nil
    }

    /// The wearer's sweat rate after a new measurement: a running average that trusts each new session a quarter.
    public static func learnSweatRate(previous: Double?, measured: Double) -> Double {
        guard let previous else { return measured }
        return previous * 0.75 + measured * 0.25
    }

    // MARK: - Water in food

    /// A logged food or drink, totals for the portion eaten (grams), nil when the source doesn't say.
    public struct Portion: Sendable {
        public var grams: Double
        public var waterG: Double?
        public var proteinG: Double?
        public var carbsG: Double?
        public var fatG: Double?
        public var fiberG: Double?
        public var alcoholG: Double?
        public var isDrink: Bool
        /// US labels and USDA count fibre inside carbs; EU labels (most Open Food Facts rows) list it apart.
        public var carbsIncludeFiber: Bool
        public init(grams: Double, waterG: Double? = nil, proteinG: Double? = nil, carbsG: Double? = nil, fatG: Double? = nil,
                    fiberG: Double? = nil, alcoholG: Double? = nil, isDrink: Bool, carbsIncludeFiber: Bool = false) {
            self.grams = grams; self.waterG = waterG; self.proteinG = proteinG; self.carbsG = carbsG
            self.fatG = fatG; self.fiberG = fiberG; self.alcoholG = alcoholG; self.isDrink = isDrink
            self.carbsIncludeFiber = carbsIncludeFiber
        }
    }

    /// Water (ml) a portion counts toward the need. Nil when there isn't enough data to say: no credit then,
    /// never a guess. 1 g of water is taken as 1 ml.
    public static func foodWaterML(_ p: Portion) -> Double? {
        guard p.grams.isFinite, p.grams > 0 else { return nil }
        let water: Double
        if let measured = p.waterG {
            water = measured
        } else {
            guard let protein = p.proteinG, let carbs = p.carbsG, let fat = p.fatG else { return nil }
            let ash = p.grams * (p.isDrink ? 0.005 : 0.015)
            let fiber = p.carbsIncludeFiber ? 0 : (p.fiberG ?? 0)
            water = p.grams - protein - carbs - fat - fiber - (p.alcoholG ?? 0) - ash
        }
        return max(0, min(p.grams, water)) * alcoholFactor(p)
    }

    /// Water in a logged food as the goal counts it, from nutrients already scaled to the portion: the alcohol
    /// share of what they add up to sets the same discount as `alcoholFactor` (beer half, wine nothing).
    public static func creditedFoodWaterML(waterG: Double, alcoholG: Double, solidsG: Double) -> Double {
        guard waterG > 0 else { return 0 }
        let share = alcoholG / max(1e-9, waterG + alcoholG + max(0, solidsG))
        return waterG * alcoholFactor(share: share)
    }

    static func alcoholFactor(_ p: Portion) -> Double { alcoholFactor(share: (p.alcoholG ?? 0) / p.grams) }

    /// How much of a drink's water stays, by its alcohol's share of the weight. About 100 ml of extra urine follow
    /// 10 g of alcohol (Eggleton, J Physiol 101:172, 1942; one subject, still the figure later reviews quote):
    /// a 5% beer has 4 g in 100 ml, so 40 of its 95 ml go again and about half stays; a 12% wine has 9.5 g in
    /// 100 ml, as much water lost as it brings.
    public static func alcoholFactor(share: Double) -> Double { share < 0.01 ? 1 : share < 0.08 ? 0.5 : 0 }

    /// What each drink the water screen logs counts toward the day's water, as a share of its volume.
    /// Coffee, tea, sparkling water and sports drinks leave as much in the body as still water does, over four
    /// hours, at everyday amounts (Maughan et al., Am J Clin Nutr 103:717, 2016). Milk leaves more there, but its
    /// extra is not credited. Juice is about 90% water by weight (USDA). Beer and wine follow `alcoholFactor`.
    public static let drinkFactors: [String: Double] = [
        "water": 1, "sparkling": 1, "electrolyte": 1, "tea": 1, "coffee": 1, "milk": 1, "juice": 0.9,
        "beer": alcoholFactor(share: 0.04), "wine": alcoholFactor(share: 0.095),
    ]

    // MARK: - Pace

    /// How a typical day spreads drinking over the window, in ten equal slices: more in the morning, less at night.
    public static let defaultShape: [Double] = [0.13, 0.12, 0.11, 0.11, 0.10, 0.10, 0.09, 0.09, 0.08, 0.07]
    /// Days of the wearer's own logging after which their habit and the default weigh the same.
    static let shapeHalfTrustDays = 14.0

    /// The wearer's shape from past days: each inner array is one day's drink times as a share of that day's
    /// window (0…1). Days with fewer than three drinks are skipped. Blended toward the default until there is
    /// enough history. Always ten slices summing to 1.
    public static func learnedShape(days: [[Double]]) -> [Double] {
        let used = days.filter { $0.count >= 3 }
        guard !used.isEmpty else { return defaultShape }
        var own = [Double](repeating: 0, count: 10)
        for day in used {
            for x in day { own[min(9, max(0, Int(x * 10)))] += 1 / Double(day.count) }
        }
        let n = Double(used.count), trust = n / (n + shapeHalfTrustDays)
        let mixed = (0..<10).map { defaultShape[$0] * (1 - trust) + own[$0] / n * trust }
        let sum = mixed.reduce(0, +)
        return mixed.map { $0 / sum }
    }

    /// Share of the day's need that should be in you at `hour`: 0 before wake, 1 at the window's end.
    public static func paceShare(hour: Double, window: Window, shape: [Double] = defaultShape) -> Double {
        guard window.length > 0 else { return 1 }
        let x = (hour - window.start) / window.length
        if x <= 0 { return 0 }
        if x >= 1 { return 1 }
        let slice = Int(x * 10), into = x * 10 - Double(slice)
        return shape.prefix(slice).reduce(0, +) + shape[slice] * into
    }

    // MARK: - Status

    public enum Freshness: String, Sendable { case fresh, dull, murky }

    public struct Status: Equatable, Sendable {
        public var paceML: Double
        /// Positive when behind.
        public var deficitML: Double
        public var freshness: Freshness
        public var goalMet: Bool
    }

    /// Being behind by less than this counts as on pace.
    public static let onPaceToleranceML = 60.0

    /// Where the wearer stands. `glassML` is their usual glass: behind by up to one glass looks dull, more looks murky.
    public static func status(totalML: Double, needML: Int, hour: Double, window: Window,
                              shape: [Double] = defaultShape, glassML: Double = 330) -> Status {
        let pace = Double(needML) * paceShare(hour: hour, window: window, shape: shape)
        let deficit = pace - totalML
        let met = totalML >= Double(needML)
        let fresh: Freshness = met || deficit <= onPaceToleranceML ? .fresh : deficit <= glassML ? .dull : .murky
        return Status(paceML: pace, deficitML: deficit, freshness: fresh, goalMet: met)
    }

    // MARK: - Reminders

    public static let maxRemindersPerDay = 3
    /// Two reminders are never closer than this.
    public static let reminderGapHours = 2.0

    /// The hours today's reminders fire at, if the wearer drinks nothing more. The first is the moment they
    /// fall a full glass behind pace, when the water turns murky; each later one is `reminderGapHours` on.
    /// Every drink logged re-plans, which pushes them later or removes them. None in the last half hour of
    /// the window, none once the goal is met, and never more than `maxRemindersPerDay` with those sent.
    public static func reminderHours(totalML: Double, needML: Int, hour: Double, window: Window,
                                     shape: [Double] = defaultShape, glassML: Double = 330,
                                     sentHours: [Double] = []) -> [Double] {
        let left = maxRemindersPerDay - sentHours.count
        guard left > 0, totalML < Double(needML) else { return [] }
        let last = window.end - 0.5
        var h = max(hour, window.start, (sentHours.max() ?? -.infinity) + reminderGapHours)
        // Step five minutes at a time to the first moment a glass behind.
        while h <= last, Double(needML) * paceShare(hour: h, window: window, shape: shape) - totalML <= glassML {
            h += 1.0 / 12
        }
        var out: [Double] = []
        while h <= last, out.count < left {
            out.append(h)
            h += reminderGapHours
        }
        return out
    }

    // MARK: - Days

    /// A day counts for the water streak and quests at this share of its need: close is good enough.
    public static let dayHitShare = 0.8

    public static func dayHit(totalML: Double, needML: Int) -> Bool {
        needML > 0 && totalML >= Double(needML) * dayHitShare
    }

    /// A perfect day: the goal hit and never a full glass behind pace, read at each drink and at
    /// `untilHour`. `drinks` are (hour, credited ml); `baseML` is what has no time (food water, Apple Health),
    /// counted from the start so it only helps.
    public static func perfectDay(drinks: [(hour: Double, ml: Double)], baseML: Double, needML: Int, window: Window,
                                  shape: [Double] = defaultShape, glassML: Double, untilHour: Double) -> Bool {
        var total = baseML
        func behind(_ h: Double) -> Bool { Double(needML) * paceShare(hour: h, window: window, shape: shape) - total > glassML }
        for d in drinks.sorted(by: { $0.hour < $1.hour }) where d.hour <= untilHour {
            if behind(d.hour) { return false }
            total += d.ml
        }
        return !behind(untilHour) && dayHit(totalML: total, needML: needML)
    }

    // MARK: - Helpers

    static func median(_ xs: [Double]) -> Double? {
        let s = xs.filter(\.isFinite).sorted()
        guard !s.isEmpty else { return nil }
        return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
    }
}
