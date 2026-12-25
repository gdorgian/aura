import Foundation
import StrandAnalytics
import WhoopProtocol
import WhoopStore

/// Each WHOOP 5.0 or MG's step settings (`StrapStepSettings`), by registry id. They ride backups
/// (`BackupAuraState`), and Delete my account clears them with the rest of the defaults.
@MainActor enum StrapSteps {
    static let key = "noop.strapSteps.v1"

    static func all() -> [String: StrapStepSettings] {
        UserDefaults.standard.data(forKey: key)
            .flatMap { try? JSONDecoder().decode([String: StrapStepSettings].self, from: $0) } ?? [:]
    }

    static func settings(_ id: String) -> StrapStepSettings { all()[id] ?? StrapStepSettings() }

    @discardableResult
    static func update(_ id: String, _ change: (inout StrapStepSettings) -> Void) -> StrapStepSettings {
        var every = all()
        var one = every[id] ?? StrapStepSettings()
        change(&one)
        guard every[id] != one else { return one }
        every[id] = one
        save(every)
        return one
    }

    /// Two rows became one strap, kept as `kept`: what the wearer chose on the live pairing (`target`) stays, and the
    /// kept row's days keep the way they were counted.
    static func merge(_ id: String, into target: String, kept: String) {
        var every = all()
        let live = every[target], other = every[id], history = every[kept]?.plan
        every[id] = nil; every[target] = nil
        var one = live?.placement != nil ? live : other ?? live
        if let history, !history.entries.isEmpty { one?.plan = history }
        every[kept] = one
        save(every)
    }

    private static func save(_ every: [String: StrapStepSettings]) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        UserDefaults.standard.set(try? encoder.encode(every), forKey: key)
    }

    /// Only a 5.0 or MG has a step counter; a 4.0's steps are estimated from its motion. A row with no model label is
    /// told by what the strap has sent: a 4.0 never sends step counter samples.
    static func counts(_ device: PairedDevice?, store: WhoopStore) async -> Bool {
        guard let device, SourceIdentity.isWhoop(device), !device.isImportSource else { return false }
        if let family = DeviceFamily.confirmedRegistryFamily(model: device.model, brand: device.brand) { return family == .whoop5 }
        return ((try? await store.stepSampleBefore(deviceId: device.id, before: Int.max)) ?? nil) != nil
    }

    /// The paired strap in use, when it counts steps.
    static func activeStrap(_ registry: DeviceRegistry?, store: WhoopStore?) async -> String? {
        guard let registry, let store,
              let device = NoopStraps.paired(registry.devices).first(where: { $0.id == registry.activeDeviceId }),
              await counts(device, store: store) else { return nil }
        return device.id
    }

    /// What the wearer's own correction does to their number, or nil when it is off. The profile stores the inverse,
    /// ticks per step: 0.8 adds a quarter.
    static func ownCorrection(_ ticksPerStep: Double) -> String? {
        let percent = ownPercent(ticksPerStep)
        guard percent != 0 else { return nil }
        let share = (Double(abs(percent)) / 100).formatted(.percent.precision(.fractionLength(0)).locale(AppLanguage.activeLocale))
        return percent > 0 ? String(localized: "Your own correction adds \(share) to every day.")
            : String(localized: "Your own correction takes \(share) off every day.")
    }

    static func ownPercent(_ ticksPerStep: Double) -> Int { Int((100 / ticksPerStep - 100).rounded()) }

    static func dayKeys(_ now: Date = Date()) -> (today: String, tomorrow: String) {
        (Repository.localDayKey(now),
         Repository.localDayKey(Calendar.current.date(byAdding: .day, value: 1, to: now) ?? now.addingTimeInterval(86_400)))
    }

    /// Every counting strap's plan, brought up to what the wearer and the measurements ask for. A change starts
    /// tomorrow. `countedBefore` says whether days were counted before plans existed: those keep the old count.
    static func settledPlans(devices: [PairedDevice], manual: Double, store: WhoopStore, now: Date = Date(),
                             countedBefore: () async -> Bool) async -> [String: StepPlan] {
        var straps: [String] = []
        for device in devices where await counts(device, store: store) { straps.append(device.id) }
        guard !straps.isEmpty else { return [:] }
        let known = all()
        let old = straps.contains { known[$0]?.plan.entries.isEmpty ?? true } ? await countedBefore() : false
        let keys = dayKeys(now)
        return Dictionary(uniqueKeysWithValues: straps.map { id in
            (id, update(id) {
                $0.plan.settle($0.wanted(manual: manual), today: keys.today, tomorrow: keys.tomorrow,
                               before: old ? StepRecipe(ticksPerStep: manual) : nil)
            }.plan)
        })
    }

    /// The wearer's change, taken into the plan at once: it starts tomorrow even when no scoring pass runs today.
    @discardableResult
    static func choose(_ id: String, manual: Double, _ change: (inout StrapStepSettings) -> Void = { _ in }) -> StrapStepSettings {
        let keys = dayKeys()
        return update(id) {
            change(&$0)
            // An empty plan waits for the scoring pass, which knows whether days were counted before.
            guard !$0.plan.entries.isEmpty else { return }
            $0.plan.settle($0.wanted(manual: manual), today: keys.today, tomorrow: keys.tomorrow, before: nil)
        }
    }

    /// The straps by who counts first where several cover the same time.
    nonisolated static func candidates(_ devices: [PairedDevice], activeId: String) -> [(owner: String, priority: Int)] {
        var ranked = devices.map { device in
            let priority: Int
            if device.id == activeId { priority = 0 }
            else if device.status == .archived { priority = 4 }
            else if device.sourceKind == .activityFile { priority = 3 }
            else if device.isImportSource { priority = 2 }
            else { priority = 1 }
            return (owner: device.id, priority: priority)
        }
        if !ranked.contains(where: { $0.owner == activeId }) { ranked.append((activeId, 0)) }
        return ranked
    }

    // MARK: Guided walk

    /// The strap's steps between two moments, or nil until its recordings reach past `end`.
    static func counted(strap: String, from start: Int, to end: Int, store: WhoopStore) async -> Int? {
        guard let reach = try? await store.stepTimestampCoverage(deviceId: strap, from: end, to: end + 86_400).last,
              reach >= end + 3,
              let samples = try? await store.stepSamples(deviceId: strap, from: start - 2, to: end + 5, limit: 10_000)
        else { return nil }
        return StepsCounter.stepsInWindow(samples, rule: settings(strap).countingRule) ?? 0
    }

    // MARK: Past days

    /// Past days that hold a step count, newest first.
    static func pastDays(store: WhoopStore) async -> [DailyMetric] {
        let today = dayKeys().today
        let rows = (try? await store.dailyMetrics(deviceId: Repository.whoopSource + "-noop",
                                                  from: "0000-01-01", to: today)) ?? []
        return rows.filter { $0.day < today && ($0.steps ?? 0) > 0 }.sorted { $0.day > $1.day }
    }

    /// Counts past days again the way the strap counts now, newest first. Only the step number changes, each day is
    /// saved before the next, and stopping keeps what is done. A day is left alone unless its recordings still give
    /// the number it holds, so a day with missing recordings, or a window that cannot be rebuilt, never changes.
    /// Returns the days counted.
    static func recount(strap: String, manual: Double, store: WhoopStore, noFootfall: [Range<Int>],
                        progress: (Int, Int) -> Void) async -> Int {
        guard !settings(strap).plan.entries.isEmpty else { return 0 }
        let registry = DeviceRegistryStore(dbQueue: store.registryWriter)
        let ranked = candidates((try? registry.all()) ?? [], activeId: (try? registry.activeDeviceId()) ?? strap)
        let priorities = Dictionary(ranked.map { ($0.owner, $0.priority) }, uniquingKeysWith: min)
        let days = await pastDays(store: store)
        let today = dayKeys().today
        let want = settings(strap).wanted(manual: manual)
        let offset = TimeZone.current.secondsFromGMT()
        let windows = await cycles(ranked: ranked, store: store, offsetSec: offset)
        var done = 0
        for (index, row) in days.enumerated() {
            if Task.isCancelled { break }
            progress(index, days.count)
            guard let midnight = Repository.dayKeyDate(row.day) else { continue }
            let start = Int(midnight.timeIntervalSince1970)
            let nextDay = Calendar.current.date(byAdding: .day, value: 1, to: midnight) ?? midnight
            let cycle = windows[row.day]
            let window = cycle ?? PhysiologicalSteps.CycleWindow(
                sleepId: row.day, onset: start,
                endExclusive: Int(nextDay.timeIntervalSince1970))
            let plans = all()
            do {
                let segments = try await DayCycleIntelligenceIntegration.stepSegments(
                    window, priorities: priorities, fallback: strap, store: store)
                guard segments.contains(where: { $0.owner == strap }) else { continue }
                var sleeps: [SleepSession] = []
                if cycle != nil {
                    for owner in Set(segments.map(\.owner) + [Repository.whoopSource]) {
                        sleeps += try await store.sleepSessions(deviceId: owner + "-noop", from: window.onset - 86_400,
                                                                to: window.endExclusive, limit: 200).map {
                            SleepSession(start: $0.effectiveStartTs, end: $0.endTs, efficiency: $0.efficiency ?? 0,
                                         stages: AnalyticsEngine.decodeStages($0.stagesJSON),
                                         restingHR: $0.restingHr, avgHRV: $0.avgHrv)
                        }
                    }
                }
                func steps(_ recipe: (String) -> StepRecipe) async throws -> Int {
                    let recipes = Dictionary(segments.map { ($0.owner, recipe($0.owner)) }, uniquingKeysWith: { a, _ in a })
                    return Int(try await DayCycleIntelligenceIntegration.countSteps(
                        segments, sleepContexts: sleeps, noFootfall: noFootfall, recipes: recipes, key: "",
                        store: store).steps.rounded())
                }
                let old = { (id: String) in plans[id]?.plan.recipe(for: row.day) ?? StepRecipe(ticksPerStep: manual) }
                guard let stored = row.steps, abs(Double(try await steps(old)) / Double(stored) - 1) <= 0.05 else { continue }
                let counted = try await steps { $0 == strap ? want : old($0) }
                guard counted > 0 else { continue }
                if counted != stored {
                    _ = try await store.upsertDailyMetrics([row.withSteps(counted)], deviceId: Repository.whoopSource + "-noop")
                }
                update(strap) { $0.plan.recount(row.day, next: Repository.localDayKey(nextDay), today: today, by: want) }
                done += 1
            } catch { continue }
        }
        return done
    }

    /// Each day's stored sleep-to-sleep window, by the day it wakes into; none when days run midnight to midnight.
    private static func cycles(ranked: [(owner: String, priority: Int)], store: WhoopStore,
                               offsetSec: Int) async -> [String: PhysiologicalSteps.CycleWindow] {
        guard DayCycleMode.persisted(UserDefaults.standard.string(forKey: DayCycleMode.storageKey)) == .sleepOnset
        else { return [:] }
        var onsets: [String: Int] = [:]
        for (owner, _) in ranked.sorted(by: { $0.priority < $1.priority }) {
            for point in (try? await store.metricSeries(deviceId: owner + "-noop", key: DayCycleIntelligenceIntegration.onsetKey,
                                                        from: "0000-01-01", to: "9999-12-31")) ?? []
            where onsets[point.day] == nil { onsets[point.day] = Int(point.value) }
        }
        let boundaries = DayCycleResolver.boundariesClosingLongGaps(
            onsets.map { .init(sleepId: $0.key, onset: $0.value) }, offsetSec: offsetSec)
        let windows = PhysiologicalSteps.cycleWindows(boundaries, now: Int(Date().timeIntervalSince1970))
        return Dictionary(windows.map { ($0.sleepId.replacingOccurrences(of: "synthetic:", with: ""), $0) },
                          uniquingKeysWith: { a, b in a.sleepId.hasPrefix("synthetic:") ? b : a })
    }
}
