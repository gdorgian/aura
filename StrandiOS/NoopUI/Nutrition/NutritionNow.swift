import Foundation
import WhoopStore
import StrandAnalytics

// MARK: - Today's nutrition, in one place
//
// The goal and what is left of it, worked out the same way for the Nutrition page, Today's Food tile and
// the Food widget, so the three never disagree. Reads two weeks of the strap's energy and today's food;
// the weight trend is read once a day and kept (it reads six weeks).

@MainActor
enum NutritionNow {
    struct Snapshot: Equatable {
        var day: String
        var targets: NutritionTargets
        var eaten: Nutrients
        var burnedToday: Double?

        var kcalLeft: Double { targets.calories - (eaten[.energy] ?? eaten.energyFromMacros) }
        var proteinLeft: Double { targets.protein - (eaten[.protein] ?? 0) }
        var fraction: Double { targets.calories > 0 ? (eaten[.energy] ?? eaten.energyFromMacros) / targets.calories : 0 }
    }

    static func person(_ profile: ProfileStore) -> UserProfile {
        UserProfile(weightKg: profile.weightKg, heightCm: profile.heightCm, age: Double(profile.age), sex: profile.sex,
                    stepTicksPerStep: profile.stepTicksPerStep)
    }

    /// Maintenance, the Maintenance card's figure (`NoopMaintenance`), read at most once a day.
    static func maintenance(repo: Repository) async -> MaintenanceModel.Estimate? {
        await NoopMaintenance.today(repo: repo, profile: ProfileStore.persistedUserProfile).estimate
    }

    /// The day's targets: maintenance, today's training, and the plan. `maintenance` nil reads today's kept
    /// estimate, so every caller builds the goal on the same figure once Nutrition has read it.
    static func targets(repo: Repository, profile: ProfileStore, day: String, goals: NutritionGoals,
                        maintenance: MaintenanceModel.Estimate? = nil) -> (targets: NutritionTargets, burnedToday: Double?) {
        let person = person(profile)
        let now = Date()
        let cal = Calendar.current
        let start = NoopCycleDay.date(day) ?? now
        let pastKeys: [String?] = (1...14).reversed().map { back in
            cal.date(byAdding: .day, value: -back, to: start).map(Repository.localDayKey)
        }
        // The fifteen reads below each filter the days to their own range; scan the full list once, for
        // the span that covers all of them, and hand them that.
        let keys = pastKeys.compactMap { $0 } + [day, Repository.localDayKey(now)]
        let low = keys.min() ?? day, high = keys.max() ?? day
        let days = repo.days.filter { $0.day >= low && $0.day <= high }
        let sources = repo.energySources
        let summary = NoopCycleDay.energy(days: days, key: day, profile: person, now: now, sources: sources)
        let past: [DailyEnergySummary?] = pastKeys.map { key in
            guard let key else { return nil }
            return NoopCycleDay.energy(days: days, key: key, profile: person, now: now, isPast: true, sources: sources)
        }
        var targets = NutritionTargets.make(goals: goals, burned: past.map { $0?.totalBurnedSoFar }, bmr24h: summary.estimatedBMR24h,
                                            weightKg: profile.weightKg, activeToday: summary.activeBurnedSoFar,
                                            activeHistory: past.map { $0?.activeBurnedSoFar },
                                            model: maintenance ?? NoopMaintenance.kept,
                                            allowsDeficit: WeightPlanForecast.allowsDeficit(weightKg: profile.weightKg,
                                                heightCm: profile.heightCm, ageYears: profile.age),
                                            weekday: cal.component(.weekday, from: start), day: day,
                                            dayFraction: now.timeIntervalSince(start) / 86_400)
        // The body's base until the day's full need (activity, weather, food) is read.
        targets.water = Double(HydrationEngine.need(body: .init(age: Double(profile.age), sex: profile.sex,
                                                                 weightKg: profile.weightKg),
                                                    pal: nil, weather: nil).totalML)
        return (targets, summary.totalBurnedSoFar)
    }

    /// Everything for today, for a tile or a widget.
    static func snapshot(repo: Repository, profile: ProfileStore) async -> Snapshot {
        let day = NoopCycleDay.today(repo)
        let made = targets(repo: repo, profile: profile, day: day, goals: NutritionGoals.load(),
                           maintenance: await maintenance(repo: repo))
        var withWater = made.targets
        withWater.water = await repo.hydrationNeed(day: day, sex: profile.sex)
        let food = await repo.foodDay(day)
        return Snapshot(day: day, targets: withWater, eaten: food.total, burnedToday: made.burnedToday)
    }
}
