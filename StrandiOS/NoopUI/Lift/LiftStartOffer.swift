#if os(iOS)
import SwiftUI
import WhoopStore
import StrandAnalytics
import StrandTraining

// MARK: - Reading what the offer needs

/// Gathers the inputs of `StartOffer` when a routine starts, off the screen: earlier sessions, the illness
/// signal, today's Charge, sleep debt, and the log. Runs once per start.
@MainActor
enum LiftStartOfferLoader {
    /// Aura's low Charge band: under 34, the line every low-recovery gate in Aura already uses (Goals streak
    /// days, the jet-lag plan, the companion's mood).
    static let lowChargeBelow = 34.0
    /// Sessions this far back give the lighter-week rule its usual strength and the three sessions it tests.
    private static let strengthLookbackDays = 120

    static func offer(repo: Repository, app: AppModel, startTs: Int, now: Date = Date()) async -> StartOffer.Offer? {
        guard let store = await repo.storeHandle() else { return nil }
        let calendar = Calendar.current
        let today = StartOfferDay.number(now)
        let sessions = ((try? await store.liftSessions(deviceId: repo.deviceId, fromTs: 0, toTs: startTs - 1)) ?? [])
        func day(_ ts: Int) -> Int { StartOfferDay.number(Date(timeIntervalSince1970: TimeInterval(ts))) }

        // Strength: each session's best estimated one-rep max per exercise, from its working sets. Sessions run
        // lighter on purpose are left out, so a comeback or a lighter week never reads as a fall.
        let eased = LiftStartOfferMemory.easedStarts
        let since = startTs - strengthLookbackDays * 86_400
        let recent = sessions.filter { $0.startTs >= since && !eased.contains($0.startTs) }
        let sets = (try? await store.liftSets(sessionIds: recent.map(\.id))) ?? [:]
        let strength = recent.map { session in
            var best: [String: Double] = [:]
            for set in sets[session.id] ?? [] {
                guard let kg = estimate(set) else { continue }
                best[set.exercise] = max(best[set.exercise] ?? 0, kg)
            }
            return StartOffer.StrengthSession(id: session.id, day: day(session.startTs), bestOneRepMaxKg: best)
        }

        let level = app.illnessSignal?.level
        let todayKey = Repository.localDayKey(now)
        let keys = (0..<StartOffer.Numbers.debtNights).reversed().compactMap { back in
            calendar.date(byAdding: .day, value: -back, to: now).map(Repository.localDayKey)
        }
        let yesterdayKey = keys.dropLast().last ?? todayKey
        let logs = await repo.logEntries(from: yesterdayKey, to: todayKey)
        let input = StartOffer.Inputs(
            today: today,
            illnessUp: level == .raised || level == .alreadyUnwell,
            sessionDays: sessions.map { day($0.startTs) },
            strength: strength,
            weightLossGoal: NutritionGoals.load().aim == .lose,
            lighterWeekStart: LiftStartOfferMemory.lighterWeekStart,
            strap: .init(
                lowCharge: lowCharge(repo.today, now: now),
                debtMinutes: debtMinutes(repo, keys: keys),
                // A night item belongs to the evening it describes.
                alcoholLastNight: logs.contains { $0.item == "alcohol" && $0.day == yesterdayKey && $0.answer != false },
                stressLogged: logs.contains { $0.item == "stress" && $0.answer != false }),
            answered: LiftStartOfferMemory.answered)
        return StartOffer.choose(input)
    }

    /// Epley, with the reps in reserve when the set's RPE says them. Warm-ups and drop sets are not a best.
    private static func estimate(_ set: LiftSetRow) -> Double? {
        guard !set.isWarmup, set.setKind != .drop, let kg = set.weightKg, let reps = set.reps else { return nil }
        if let rpe = set.rpe, (6...10).contains(rpe) { return OneRepMax.epley(weightKg: kg, reps: reps, rir: 10 - rpe) }
        return OneRepMax.epley(weightKg: kg, reps: reps)
    }

    /// Only today's own Charge: before this morning's night is in, there is none to read.
    private static func lowCharge(_ day: DailyMetric?, now: Date) -> Bool {
        guard let day, day.day == Repository.localDayKey(now) || day.day == Repository.logicalDayKey(now),
              let charge = day.recovery else { return false }
        return charge < lowChargeBelow
    }

    /// The sleep debt of each night in `keys`, from the same ledger and need the Rest page reads.
    private static func debtMinutes(_ repo: Repository, keys: [String]) -> [Double?] {
        let days = repo.days
        let series = SleepDebt.debtSeries(
            series: days.map { (day: $0.day, totalSleepMin: SleepDebt.creditedSleepMin(mainSleepMin: $0.totalSleepMin)) },
            needHours: SleepModel.debtNeedMin(days: days) / 60,
            importedDebtMin: repo.importedSleep.compactMapValues(\.debtMin),
            adjustMinByDay: SleepModel.nightAdjustments(days: days, napSleepMinByDay: [:]))
        let byDay = Dictionary(series.map { ($0.day, $0.value) }, uniquingKeysWith: { _, new in new })
        return keys.map { byDay[$0] }
    }
}

// MARK: - What the last workout skipped

/// Offers the exercises the last workout skipped, before the first set is done. One answer, then it goes.
struct LiftSkippedOfferCard: View {
    let exercises: [SkippedExercise]
    @Environment(LiftSessionController.self) private var live

    var body: some View {
        NoopNoticeCard(tint: NoopHTMLColor.volt, eyebrow: String(localized: "Before you start"),
                       title: String(localized: "Skipped last time"),
                       message: String(localized: "\(exercises.map(\.exercise.noopLocalized).formatted(.list(type: .and))). Add to the end of today’s workout?"),
                       decline: String(localized: "Not today"), accept: String(localized: "Add"),
                       onDecline: {
                           NoopHaptics.play(.cancel)
                           close()
                       },
                       onAccept: {
                           NoopHaptics.play(.save)
                           live.addSkipped(exercises.map(Self.line))
                           close()
                       }) {
            Image(systemName: "arrow.uturn.left")
        }
    }

    private func close() {
        LiftStartOfferMemory.skipped = nil
        noopWithAnimation(NoopMotion.swap) { live.skippedOffer = [] }
    }

    private static func line(_ item: SkippedExercise) -> LiftPlanItem {
        let choice = NoopFitnessExerciseChoice.lookup(item.exercise)
        let set = item.plan.sets.first { $0.phase == .work } ?? item.plan.sets.first
        return LiftPlanItem(exercise: item.exercise, primaryMuscle: choice?.primary, secondaryMuscles: choice?.secondaries ?? [],
                            targetSets: item.plan.sets.count, restSec: item.plan.restSeconds, targetRepsLow: set?.repsMin,
                            targetRepsHigh: set?.repsMax, targetWeightKg: set?.targetWeightKg, note: item.plan.note,
                            programItemId: UUID().uuidString, addedInSession: true, routinePlan: item.plan)
    }

    /// Keeps what this workout skipped for the next one, in place of what the one before it did.
    static func remember(_ engine: LiftSessionEngine, eased: Bool) {
        let lines = engine.plan.indices.map { i -> SkippedExercises.Line in
            let line = engine.plan[i]
            let plan = line.routinePlan ?? RoutineExercise(
                exerciseId: line.exercise, sets: (0..<line.targetSets).map { _ in
                    .init(targetWeightKg: line.targetWeightKg, repsMin: line.targetRepsLow, repsMax: line.targetRepsHigh)
                }, restSeconds: line.restSec, note: line.note)
            let choice = NoopFitnessExerciseChoice.lookup(line.exercise)
            return .init(exercise: .init(exercise: line.exercise, plan: plan),
                         setsDone: engine.sets.filter { $0.exerciseIndex == i }.count,
                         swapped: line.routinePlan.map { plan in choice.map { $0.id != plan.exerciseId } ?? false } ?? false,
                         added: line.addedInSession)
        }
        let skipped = SkippedExercises.skipped(lines, lighter: eased)
        LiftStartOfferMemory.skipped = skipped.isEmpty ? nil
            : .init(day: StartOfferDay.number(Date(timeIntervalSince1970: TimeInterval(engine.startTs))), exercises: skipped)
    }
}

// MARK: - The card

/// The start offer on the live lift screen, before the first set is done. One answer, then it goes.
struct LiftStartOfferCard: View {
    let offer: StartOffer.Offer
    var navigation: NoopNavigation
    /// The smallest weight step on the bar, for lighter weights the plates can make.
    let stepKg: Double
    @Environment(LiftSessionController.self) private var live

    var body: some View {
        NoopNoticeCard(tint: NoopHTMLColor.volt, eyebrow: String(localized: "Before you start"),
                       title: title, message: message, decline: decline, accept: accept,
                       onDecline: {
                           NoopHaptics.play(.cancel)
                           LiftStartOfferMemory.answer(offer.key)
                           noopWithAnimation(NoopMotion.swap) { live.startOffer = nil }
                       },
                       onAccept: accepted) {
            Image(systemName: offer.kind == .rest ? "bed.double" : "scalemass")
        }
    }

    private func accepted() {
        NoopHaptics.play(.save)
        LiftStartOfferMemory.answer(offer.key)
        guard let ease = offer.kind.ease else {
            // Rest: nothing was done yet, so nothing is lost.
            live.discard()
            navigation.replace(with: .fitness)
            return
        }
        guard let engine = live.engine else { return }
        if case .lighterWeek(1) = offer.kind { LiftStartOfferMemory.startLighterWeek(day: StartOfferDay.number(Date())) }
        let lines = engine.plan.map { line -> LiftPlanItem in
            var line = line
            if let routine = line.routinePlan {
                let eased = StartOffer.eased(routine, targetSets: line.targetSets, ease: ease, stepKg: stepKg)
                line.routinePlan = eased.routine
                line.targetSets = eased.targetSets
            } else {
                line.targetSets = StartOffer.easedSetCount(line.targetSets, oneSetFewer: ease.oneSetFewer)
            }
            if let kg = line.targetWeightKg {
                line.targetWeightKg = StartOffer.easedWeight(kg, share: ease.weightShare, stepKg: stepKg)
            }
            return line
        }
        if live.ease(to: lines) { LiftStartOfferMemory.markEased(startTs: engine.startTs) }
        noopWithAnimation(NoopMotion.swap) { live.startOffer = nil }
    }

    private static func percent(_ share: Double) -> Int { Int((share * 100).rounded()) }

    private var title: String {
        switch offer.kind {
        case .rest: return String(localized: "Rest today?")
        case .comeback(_, let days, 0): return String(localized: "Welcome back after \(days) days")
        case .comeback: return String(localized: "Easing back in")
        case .lighterWeek(1): return String(localized: "Your lifts are below your usual")
        case .lighterWeek(let day): return String(localized: "Lighter week, day \(day) of 7")
        case .lighterToday: return String(localized: "A lighter session today?")
        }
    }

    private var message: String {
        switch offer.kind {
        case .rest:
            return String(localized: "Aura's illness watch is up today. Rest is the safer choice.")
        case .comeback(let share, _, 0):
            return String(localized: "Start with weights \(Self.percent(share))% lighter. Aura brings them back over your next sessions.")
        case .comeback(let share, _, _):
            return String(localized: "Weights \(Self.percent(share))% lighter today, on the way back to your routine's own.")
        case .lighterWeek(1):
            return String(localized: "Your main lifts fell three sessions in a row. Try a lighter week: 10% less weight and one set fewer, for seven days.")
        case .lighterWeek:
            return String(localized: "10% less weight and one set fewer on each exercise.")
        case .lighterToday(let reasons):
            let why: String
            switch reasons.first {
            case .lowCharge?: why = String(localized: "Your Charge is low.")
            case .sleepDebt?: why = String(localized: "You slept short three nights in a row.")
            case .alcohol?: why = String(localized: "You logged alcohol last night.")
            default: why = String(localized: "You logged a stressful day.")
            }
            return why + " " + String(localized: "One set fewer on each exercise, and stop each set with three or more reps left. About a quarter shorter.")
        }
    }

    private var accept: String {
        switch offer.kind {
        case .rest: return String(localized: "Rest today")
        case .lighterWeek(1): return String(localized: "Start a lighter week")
        default: return String(localized: "Go lighter")
        }
    }

    private var decline: String {
        switch offer.kind {
        case .rest: return String(localized: "Train anyway")
        case .comeback: return String(localized: "Keep my weights")
        case .lighterWeek(1): return String(localized: "Not now")
        case .lighterWeek: return String(localized: "Not today")
        case .lighterToday: return String(localized: "Keep the plan")
        }
    }
}
#endif
