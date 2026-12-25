import SwiftUI
import WhoopStore
import StrandAnalytics

// MARK: - Your week: the diet plan's weekly check-in on Nutrition
//
// Looks back at last Monday to Sunday (`WeeklyCheckIn`): the weight trend against the plan's pace, the burn the
// goal rests on, why this week's goal differs from last week's, an offer to move the goal when the week shows the
// burn is off, and at most three nudges, each with one action. Shown while losing, gaining or recomposing.

/// What the goal was made of in a week, kept so the next week can say what moved it.
struct CheckInSnapshot: Codable, Equatable {
    var calories: Double
    var maintenance: Double
    var adjustment: Double
    var weightKg: Double

    static func key(_ monday: String) -> String { "noop.checkin.snapshot.\(monday)" }
    static func load(_ monday: String) -> CheckInSnapshot? {
        UserDefaults.standard.data(forKey: key(monday)).flatMap { try? JSONDecoder().decode(Self.self, from: $0) }
    }
    func save(_ monday: String) {
        if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data, forKey: Self.key(monday)) }
    }
}

struct NoopCheckIn: Equatable {
    var result: WeeklyCheckIn.Result
    var from: String
    var to: String
    var thisMonday: String
    var burn: Double
    var burnMeasured: Bool
    var lastWeek: CheckInSnapshot?
    var thisWeek: CheckInSnapshot
    var canAdjust: Bool

    /// Monday of the week holding `date`.
    static func monday(of date: Date) -> Date {
        var cal = Calendar(identifier: .iso8601)
        cal.timeZone = .current
        return cal.dateInterval(of: .weekOfYear, for: date)?.start ?? date
    }

    @MainActor
    static func load(repo: Repository, profile: ProfileStore, goals: NutritionGoals, targets: NutritionTargets,
                     maintenance: MaintenanceModel.Estimate?) async -> NoopCheckIn? {
        guard goals.aim != .keep else { return nil }
        let cal = Calendar.current
        let thisMonday = monday(of: Date())
        guard let lastMonday = cal.date(byAdding: .day, value: -7, to: thisMonday) else { return nil }
        let keys = (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: lastMonday) }.map(Repository.localDayKey)
        guard let first = keys.first, let last = keys.last else { return nil }
        let food = await repo.foodDays(from: first, to: last)
        let days = keys.map { key -> WeeklyCheckIn.Day in
            let made = NutritionNow.targets(repo: repo, profile: profile, day: key, goals: goals, maintenance: maintenance).targets
            let f = food[key]
            let full = (f?.foods.count ?? 0) >= 2 && (f?.kcal ?? 0) >= 800
            return .init(day: key, eaten: full ? f?.kcal : nil,
                         protein: full ? f?.total[.protein] : nil, carbs: full ? f?.total[.carbs] : nil,
                         fat: full ? f?.total[.fat] : nil, goal: made.calories, isBreak: made.isBreak)
        }
        // Weigh-ins of the week, and the smoothed trend's rate now.
        var weighIns = 0
        var rate: Double?
        if let store = await repo.storeHandle() {
            let logged = (try? await store.bodyMeasurements(deviceId: repo.deviceId)) ?? []
            let rows = await NoopFitnessBodyScreen.mergingHealth(logged, store: store).filter { $0.kind == .weight }
            let from = Int(lastMonday.timeIntervalSince1970), to = Int(thisMonday.timeIntervalSince1970)
            weighIns = rows.filter { $0.ts >= from && $0.ts < to }.count
            rate = WeightTrendSummary.summarize(rows.map { (date: Date(timeIntervalSince1970: TimeInterval($0.ts)), value: $0.value) })?
                .ratePerWeekKg
        }
        let today = Repository.localDayKey(Date())
        let input = WeeklyCheckIn.Input(
            aim: goals.aim, paceFraction: goals.aim == .lose || goals.aim == .gain ? goals.paceFraction : 0,
            weightKg: profile.weightKg, trendKgPerWeek: rate, weighIns: weighIns, days: days,
            planDays: goals.planStart.flatMap { NutritionGoals.days(from: $0, to: today) },
            logCheckActive: (targets.maintenance.model.map { $0.stage != .starting } ?? false),
            goalKcal: targets.calories, proteinTarget: targets.protein, carbTarget: targets.carbs, fatTarget: targets.fat,
            eating: goals.eatingStyle)
        let mondayKey = Repository.localDayKey(thisMonday)
        let snapshot = CheckInSnapshot(calories: targets.calories, maintenance: targets.maintenance.kcal,
                                       adjustment: goals.calorieAdjustment ?? 0, weightKg: profile.weightKg)
        // This week's goal as it first stood; the next week compares against it.
        let thisWeek = CheckInSnapshot.load(mondayKey) ?? { snapshot.save(mondayKey); return snapshot }()
        return NoopCheckIn(result: WeeklyCheckIn.review(input), from: first, to: last, thisMonday: mondayKey,
                           burn: targets.maintenance.kcal, burnMeasured: targets.maintenance.measured,
                           lastWeek: CheckInSnapshot.load(Repository.localDayKey(lastMonday)), thisWeek: thisWeek,
                           canAdjust: goals.adjustedWeek != mondayKey)
    }
}

struct NoopCheckInSlot: View {
    let checkIn: NoopCheckIn
    var openGoal: () -> Void
    var addFood: () -> Void
    var logWeight: () -> Void
    var applied: () -> Void

    @AppStorage(UnitPrefs.systemKey) private var unitSystemRaw = UnitSystem.metric.rawValue
    @State private var adjusted = false
    private var units: UnitSystem { UnitSystem(rawValue: unitSystemRaw) ?? .metric }
    private var r: WeeklyCheckIn.Result { checkIn.result }

    var body: some View {
        NoopNutritionSlotCard(title: "Your week", trailing: range) {
            VStack(alignment: .leading, spacing: NoopSpace.s) {
                verdictBlock
                line(String(localized: "You burn about \(Int(checkIn.burn).formatted()) kcal a day") + (checkIn.burnMeasured
                     ? String(localized: ", measured by your device.") : String(localized: ", estimated until your device has 5 full days.")))
                if let change = goalChange { line(change) }
                offerBlock
                if !r.nudges.isEmpty {
                    Divider().overlay(NoopHTMLColor.border)
                    ForEach(Array(r.nudges.enumerated()), id: \.offset) { _, nudge in nudgeRow(nudge) }
                }
                Button(action: openGoal) {
                    Text("Your goal".noopLocalized)
                        .noopCardFont(.sans(NoopType.footnote, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.green)
                        .frame(minHeight: 44, alignment: .leading)
                }
                .buttonStyle(NoopPlainHitStyle())
            }
        }
        .sensoryFeedback(.success, trigger: adjusted)
    }

    private var range: String {
        guard let a = Repository.dayKeyDate(checkIn.from), let b = Repository.dayKeyDate(checkIn.to) else { return "" }
        return "\(a.formatted(.dateTime.day().month(.abbreviated)))–\(b.formatted(.dateTime.day().month(.abbreviated)))"
    }

    private var verdictBlock: some View {
        let (word, tint): (String, Color) = switch r.verdict {
        case .onPace: (String(localized: "On pace"), NoopHTMLColor.green)
        case .slower: (String(localized: "Slower than planned"), NoopHTMLColor.warm)
        case .faster: (String(localized: "Faster than planned"), NoopHTMLColor.warm)
        case .holding: (String(localized: "Holding steady"), NoopHTMLColor.green)
        case .losing: (String(localized: "Losing weight"), NoopHTMLColor.warm)
        case .gaining: (String(localized: "Gaining weight"), NoopHTMLColor.warm)
        case .unknown: (String(localized: "Not enough weigh-ins yet"), NoopHTMLColor.copy)
        }
        return VStack(alignment: .leading, spacing: 3) {
            Text(word.noopLocalized)
                .noopCardFont(.title(NoopType.title3, weight: .medium))
                .foregroundStyle(tint)
            if let trend = r.trendKgPerWeek {
                Text(String(localized: "Trend \(signed(trend)) a week") + (r.plannedKgPerWeek.map { String(localized: " · plan \(signed($0))") } ?? ""))
                    .noopCardFont(.sans(NoopType.footnote, weight: .medium))
                    .foregroundStyle(NoopHTMLColor.inkSoft)
                    .monospacedDigit()
            }
        }
    }

    /// Why this week's goal differs from last week's, from the two snapshots.
    private var goalChange: String? {
        guard let last = checkIn.lastWeek else { return nil }
        let now = checkIn.thisWeek
        let diff = now.calories - last.calories
        guard abs(diff) >= 10 else { return String(localized: "Goal \(Int(now.calories).formatted()) kcal, the same as last week.") }
        var parts: [String] = []
        let burn = now.maintenance - last.maintenance
        if abs(burn) >= 10 { parts.append(String(localized: "your burn \(signedKcal(burn))")) }
        let adjust = now.adjustment - last.adjustment
        if abs(adjust) >= 10 { parts.append(String(localized: "your check-in \(signedKcal(adjust))")) }
        let rest = diff - burn - adjust
        if abs(rest) >= 10 { parts.append(String(localized: "your pace and weight \(signedKcal(rest))")) }
        return String(localized: "Goal \(Int(now.calories).formatted()) kcal, last week \(Int(last.calories).formatted())")
            + (parts.isEmpty ? "." : ": " + parts.joined(separator: ", ") + ".")
    }

    @ViewBuilder private var offerBlock: some View {
        if let offer = r.offer, checkIn.canAdjust, !adjusted {
            VStack(alignment: .leading, spacing: NoopSpace.xs) {
                line(offer < 0
                     ? String(localized: "You ate on your goal and still lost slower than planned, so your burn is lower than Aura thought.")
                     : String(localized: "You ate on your goal and moved faster than planned, so your burn is higher than Aura thought."))
                NoopActionButton(title: offer < 0 ? String(localized: "Lower goal by \(Int(-offer)) kcal")
                                                  : String(localized: "Raise goal by \(Int(offer)) kcal"),
                                 size: .medium) {
                    var g = NutritionGoals.load()
                    g.calorieAdjustment = (g.calorieAdjustment ?? 0) + offer
                    g.adjustedWeek = checkIn.thisMonday
                    g.save()
                    noopWithAnimation(NoopMotion.swap) { adjusted = true }
                    FoodLog.changed()
                    applied()
                }
            }
        } else if adjusted || !checkIn.canAdjust, r.offer != nil {
            line(String(localized: "Your goal was adjusted this week."))
        } else if let held = r.heldBecause {
            line(held)
        }
    }

    private func nudgeRow(_ nudge: WeeklyCheckIn.Nudge) -> some View {
        let text: String = switch nudge {
        case let .overGoal(avg, days): String(localized: "You ate \(avg) kcal over your goal on average, over it on \(days) days.")
        case let .underGoal(avg, days): String(localized: "You ate \(avg) kcal under your goal on average, under it on \(days) days.")
        case let .weighIns(count): String(localized: "\(count) weigh-ins last week. The trend needs three to tell water from real change.")
        case let .logging(days): String(localized: "\(days) of 7 days fully logged. Aura checks your burn against your log once there are enough.")
        case let .protein(avg, target, days): String(localized: "Protein short on \(days) days: \(avg) g on average of \(target) g.")
        case let .carbs(avg, target, days): String(localized: "Carbs over on \(days) days: \(avg) g on average of \(target) g.")
        case let .fat(avg, target, days): String(localized: "Fat over on \(days) days: \(avg) g on average of \(target) g.")
        }
        return HStack(alignment: .center, spacing: NoopSpace.s) {
            Text(text.noopLocalized)
                .noopCardFont(.sans(NoopType.caption))
                .foregroundStyle(NoopHTMLColor.copy)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            NoopChip(title: nudge.action == .logWeight ? "Log weight" : "Add food", isOn: false) {
                nudge.action == .logWeight ? logWeight() : addFood()
            }
        }
    }

    /// `text` arrives translated; most lines carry a number.
    private func line(_ text: String) -> some View {
        Text(text)
            .noopCardFont(.sans(NoopType.caption))
            .foregroundStyle(NoopHTMLColor.copy)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func signed(_ kg: Double) -> String {
        (kg >= 0 ? "+" : "−") + UnitFormatter.massFromKilograms(abs(kg), system: units)
    }

    private func signedKcal(_ kcal: Double) -> String {
        (kcal >= 0 ? "+" : "−") + Int(abs(kcal).rounded()).formatted()
    }
}
