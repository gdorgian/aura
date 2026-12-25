import Foundation
import StrandAnalytics
import WhoopProtocol
import WhoopStore

@MainActor enum DayCycleIntelligenceIntegration {
    static let onsetKey = "day_cycle_onset_ts"
    static let pageSize = 10_000

    struct Night { let daily: DailyMetric; let sleeps: [CachedSleepSession]; let workouts: [ExerciseSession]; let owner: String }
    struct SourcedMarker: Sendable { let deviceId: String; let point: MetricPoint }
    struct BoundaryRecoveryReader {
        let sleepSessions: (String, Int, Int) async throws -> [CachedSleepSession]
        let markers: (String, String, String) async throws -> [MetricPoint]
    }
    enum MarkerUpdate {
        case preserve
        case replace(points: [SourcedMarker], sourceIds: [String])
    }
    struct Result {
        let stepsByWakeDay: [String: Int]
        let strainByWakeDay: [String: Double]
        let caloriesByWakeDay: [String: Double]
        /// Seconds of each cycle the strap's heart rate covered: the worn time behind `caloriesByWakeDay`.
        var wornSecondsByWakeDay: [String: Double] = [:]
        let workoutCountByWakeDay: [String: Int]
        let onsetByWakeDay: [String: Int]
        let firstWakeDay: String?
        let markerUpdate: MarkerUpdate
    }
    struct PersistedBoundary {
        let boundary: PhysiologicalSteps.CycleBoundary
        let wakeDay: String
        let owner: String
        let sleepContext: SleepSession
    }
    struct CachedCycle {
        let key: String; let count: SleepAwareStepCounter.Count
        let pages: Int; let samples: Int; let evaluated: Bool
        /// The ticks as steps, each strap's by its own recipe.
        let steps: Double
    }
    /// A cycle's Effort and calories, with the key of the inputs they were computed from.
    fileprivate struct CachedLoad: Codable {
        let key: String; let strain: Double?; let calories: Double?; let wornSeconds: Double?
    }
    final class Cache {
        fileprivate var cycles: [String: CachedCycle] = [:]
        fileprivate var loads: [String: CachedLoad] = [:]
        /// The `KeptScans` file that holds the loads across launches; nil keeps them in memory only.
        fileprivate let kept: String?
        fileprivate var keptRead = false
        fileprivate var keptKeys: [String: String] = [:]

        init(kept: String? = nil) { self.kept = kept }
    }
    private static func computedId(_ owner: String) -> String { owner + "-noop" }

    static func recover(candidates: [(owner: String, priority: Int)], reader: BoundaryRecoveryReader,
                                claimedDays: Set<String>, windowStart: Int, now: Int,
                                offsetSec: Int, habitualMidsleepSec: Int?) async throws -> [PersistedBoundary] {
        var claimed = claimedDays, output: [PersistedBoundary] = []
        let fromDay = AnalyticsEngine.dayString(windowStart, offsetSec: offsetSec)
        let toDay = AnalyticsEngine.dayString(now, offsetSec: offsetSec)
        for candidate in candidates.sorted(by: {
            $0.priority == $1.priority ? $0.owner < $1.owner : $0.priority < $1.priority
        }) {
            let source = computedId(candidate.owner)
            let sessions = try await reader.sleepSessions(source, windowStart, now)
            let points = try await reader.markers(source, fromDay, toDay)
            let markers = Dictionary(points.compactMap { point -> (String, Int)? in
                let value = Int(point.value)
                return point.value == Double(value) ? (point.day, value) : nil
            }, uniquingKeysWith: { first, _ in first })
            let grouped = Dictionary(grouping: sessions) {
                AnalyticsEngine.dayString($0.endTs, offsetSec: offsetSec)
            }
            for day in grouped.keys.sorted() where !claimed.contains(day) {
                guard let marker = markers[day] else { continue }
                let rows = grouped[day] ?? []
                let blocks = rows.map { PhysiologicalSteps.SleepBlock(
                    onset: $0.startTs, end: $0.endTs, id: String($0.startTs),
                    editedOnset: $0.startTsAdjusted) }
                guard let winner = PhysiologicalSteps.classifyForCycle(
                    blocks, offsetSec: offsetSec, habitualMidsleepSec: habitualMidsleepSec)
                    .first(where: { $0.kind == .mainSleep && $0.effectiveOnset == marker }),
                      let row = rows.first(where: {
                          String($0.startTs) == winner.id && $0.effectiveStartTs == marker
                      }) else { continue }
                let context = SleepSession(start: row.effectiveStartTs, end: row.endTs,
                    efficiency: row.efficiency ?? 0, stages: AnalyticsEngine.decodeStages(row.stagesJSON),
                    restingHR: row.restingHr, avgHRV: row.avgHrv)
                output.append(PersistedBoundary(boundary: .init(
                    sleepId: "persisted:\(candidate.owner):\(row.startTs)", onset: marker),
                    wakeDay: day, owner: candidate.owner, sleepContext: context))
                claimed.insert(day)
            }
        }
        return output
    }

    /// One cycle's strain and calories from its owners' heart rate (first owner wins a shared second). Pure, so
    /// `compute` runs it off the main actor.
    /// `workoutSpans` are the owned sessions already clipped to the cycle.
    /// `beatsByOwner` holds, per owner in `rowsByOwner` order, a WHOOP 4.0's R-R and gravity for the cycle, or nil:
    /// with them its loose-strap spans stay out of the strain (`LooseStrapHR`), not out of the calories.
    nonisolated static func scoreCycle(_ rowsByOwner: [[HRSample]], maxHR: Double?, restingHR: Double,
                                       method: StrainScorer.Method, profile: UserProfile,
                                       tables: (any StrainModel)?, endTimestamp: Double,
                                       workoutSpans: [Calories.WorkoutSpan] = [],
                                       beatsByOwner: [(rr: [RRInterval], gravity: [GravitySample])?] = [],
                                       measuredRestingHR: Double? = nil)
        -> (strain: Double?, calories: Double?, wornSeconds: Double?) {
        func union(_ owners: [[HRSample]]) -> [HRSample] {
            var hrByTimestamp: [Int: HRSample] = [:]
            for rows in owners {
                for row in rows where hrByTimestamp[row.ts] == nil { hrByTimestamp[row.ts] = row }
            }
            return hrByTimestamp.values.sorted { $0.ts < $1.ts }
        }
        let cycleHR = union(rowsByOwner)
        let strainHR = beatsByOwner.contains(where: { $0 != nil })
            ? union(rowsByOwner.enumerated().map { i, rows in
                guard i < beatsByOwner.count, let beats = beatsByOwner[i] else { return rows }
                return LooseStrapHR.strainHR(rows, rr: beats.rr, gravity: beats.gravity,
                                             family: .whoop4, restingHR: measuredRestingHR)
            })
            : cycleHR
        let energy = cycleHR.isEmpty ? nil : Calories.estimateDayEnergy(cycleHR, profile: profile, hrmax: maxHR,
                                                                        restingHR: restingHR,
                                                                        workoutSpans: workoutSpans)
        return (DayStrainScorer.score(strainHR, maxHR: maxHR, restingHR: restingHR, method: method,
                                      sex: profile.sex, tables: tables, endTimestamp: endTimestamp),
                energy?.totalKcal, energy?.observedSeconds)
    }

    /// Which strap counts each part of a window: the ranked owners' step coverage, the window's own owner first.
    static func stepSegments(_ window: PhysiologicalSteps.CycleWindow, priorities: [String: Int], fallback: String,
                             store: WhoopStore) async throws -> [PhysiologicalSteps.OwnerSegment] {
        var ranked = priorities; ranked[fallback] = ranked[fallback] ?? ranked.values.min() ?? 0
        var coverage: [PhysiologicalSteps.OwnerCoverage] = []
        for (owner, priority) in ranked {
            let span = try await store.stepTimestampCoverage(
                deviceId: owner, from: window.onset, to: window.endExclusive)
            if let first = span.first, let last = span.last {
                coverage.append(.init(owner: owner, onset: first,
                    endExclusive: min(last + 1, window.endExclusive), priority: priority))
            }
        }
        return PhysiologicalSteps.ownerSegmentsFromCoverage(window, coverage: coverage, fallbackOwner: fallback)
    }

    /// A window's steps, each strap's part by its own recipe.
    static func countSteps(_ segments: [PhysiologicalSteps.OwnerSegment], sleepContexts: [SleepSession],
                                       noFootfall: [Range<Int>], recipes: [String: StepRecipe], key: String,
                                       store: WhoopStore) async throws -> CachedCycle {
        var count = SleepAwareStepCounter.Count.empty, pages = 0, samples = 0, evaluated = false, steps = 0.0
        for (index, segment) in segments.enumerated() {
            let hasClasses = try await store.hasStepActivityClasses(
                deviceId: segment.owner, from: segment.onset, to: segment.endExclusive)
            let recipe = recipes[segment.owner] ?? StepRecipe()
            let accumulator = SleepAwareStepCounter.Accumulator(
                sleepSessions: sleepContexts, hasActivityClasses: hasClasses, excludedWindows: noFootfall,
                rule: recipe.rule)
            var segmentSamples = 0
            if index == 0, let predecessor = try await store.stepSampleBefore(
                deviceId: segment.owner, before: segment.onset) {
                accumulator.acceptPage([predecessor]); samples += 1; segmentSamples += 1
            }
            var cursor = segment.onset - 1
            while cursor < segment.endExclusive {
                let page = try await store.stepSamplesPage(deviceId: segment.owner,
                    afterExclusive: cursor, endExclusive: segment.endExclusive, limit: pageSize)
                guard !page.isEmpty else { break }
                accumulator.acceptPage(page); pages += 1; samples += page.count; segmentSamples += page.count
                guard let last = page.last, last.ts >= cursor else { break }
                cursor = last.ts
                if page.count < pageSize { break }
            }
            let motion = try? await store.stepDiagnosticMotionCounts(
                deviceId: segment.owner, from: segment.onset, to: segment.endExclusive)
            accumulator.observeMotion(gravityCount: motion?.gravity ?? 0, auxCount: motion?.aux ?? 0)
            if segmentSamples >= 2 { evaluated = true }
            let counted = accumulator.finish()
            count = count.adding(counted)
            steps += Double(counted.totalTicks) / recipe.ticksPerStep
        }
        return CachedCycle(key: key, count: count, pages: pages, samples: samples, evaluated: evaluated, steps: steps)
    }

    static func compute(nights: [Night], editedRows: [CachedSleepSession], store: WhoopStore,
                        candidates: [(owner: String, priority: Int)], physiologyOwners: [String],
                        workouts: [WorkoutRow], windowStart: Int,
                        now: Int, offsetSec: Int, habitualMidsleepSec: Int?, ticksPerStep: Double,
                        stepPlans: [String: StepPlan] = [:],
                        mode: DayCycleMode, cache: Cache,
                        profile: UserProfile, maxHROverride: Double?, effortMethod: StrainScorer.Method,
                        strainTables: (any StrainModel)? = InstalledStrain.model,
                        whoop4Owners: Set<String> = [],
                        recoveryReader: BoundaryRecoveryReader? = nil,
                        trace: ((String) -> Void)? = nil) async -> Result {
        guard mode == .sleepOnset else {
            return Result(stepsByWakeDay: [:], strainByWakeDay: [:], caloriesByWakeDay: [:],
                          workoutCountByWakeDay: [:], onsetByWakeDay: [:], firstWakeDay: nil,
                          markerUpdate: .replace(points: [], sourceIds: Array(Set(
                            candidates.map { computedId($0.owner) })).sorted()))
        }
        let strainRecipe = DayStrainScorer.cacheIdentity(method: effortMethod, tables: strainTables)
        // Sessions the wearer owns: inside them the cycle's energy uses the bout's gate.
        let energySpans = WorkoutSource.energySpans(workouts)
        let editsByDay = Dictionary(grouping: editedRows) {
            AnalyticsEngine.dayString($0.endTs, offsetSec: offsetSec)
        }
        var boundaries: [PhysiologicalSteps.CycleBoundary] = []
        var wakeDayById: [String: String] = [:], ownerById: [String: String] = [:]
        var sleepContexts: [SleepSession] = []
        for night in nights {
            let dayEdits = editsByDay[night.daily.day] ?? []
            let edits = Dictionary(dayEdits.map { ($0.startTs, $0) }, uniquingKeysWith: { first, _ in first })
            let detectedStarts = Set(night.sleeps.map(\.startTs))
            var blocks: [PhysiologicalSteps.SleepBlock] = []
            for row in night.sleeps {
                let edit = edits[row.startTs]
                let start = edit?.effectiveStartTs ?? row.effectiveStartTs
                let end = edit?.endTs ?? row.endTs
                blocks.append(.init(onset: row.startTs, end: end, id: String(row.startTs), editedOnset: start))
                sleepContexts.append(SleepSession(start: start, end: end,
                    efficiency: row.efficiency ?? 0, stages: AnalyticsEngine.decodeStages(row.stagesJSON),
                    restingHR: row.restingHr, avgHRV: row.avgHrv))
            }
            for edit in dayEdits where !detectedStarts.contains(edit.startTs) {
                blocks.append(.init(onset: edit.startTs, end: edit.endTs,
                    id: "manual:\(edit.startTs)", editedOnset: edit.startTsAdjusted, kind: .nap))
                sleepContexts.append(SleepSession(start: edit.effectiveStartTs, end: edit.endTs,
                    efficiency: 0, stages: [], restingHR: nil, avgHRV: nil))
            }
            let classified = PhysiologicalSteps.classifyForCycle(
                blocks, offsetSec: offsetSec, habitualMidsleepSec: habitualMidsleepSec)
            guard let winner = classified.filter({ $0.kind == .mainSleep })
                .min(by: { $0.effectiveOnset < $1.effectiveOnset }), winner.effectiveOnset <= now else { continue }
            boundaries.append(.init(sleepId: winner.id, onset: winner.effectiveOnset))
            wakeDayById[winner.id] = night.daily.day; ownerById[winner.id] = night.owner
        }

        let recovered: [PersistedBoundary]
        do {
            let productionReader = BoundaryRecoveryReader(
                sleepSessions: { source, from, to in
                    try await store.sleepSessions(deviceId: source, from: from, to: to, limit: 4_000)
                },
                markers: { source, fromDay, toDay in
                    try await store.metricSeries(
                        deviceId: source, key: onsetKey, from: fromDay, to: toDay)
                })
            recovered = try await recover(candidates: candidates,
                reader: recoveryReader ?? productionReader,
                claimedDays: Set(wakeDayById.values), windowStart: windowStart, now: now,
                offsetSec: offsetSec, habitualMidsleepSec: habitualMidsleepSec)
        } catch {
            // Fail closed: an unread namespace is unknown, not empty. Returning no replacement source IDs
            // prevents the persistence transaction from deleting valid markers after a transient read error.
            trace?("stepsCycle status=error error=boundaryRecoveryRead")
            return Result(stepsByWakeDay: [:], strainByWakeDay: [:], caloriesByWakeDay: [:],
                          workoutCountByWakeDay: [:], onsetByWakeDay: [:], firstWakeDay: nil,
                          markerUpdate: .preserve)
        }
        for item in recovered {
            boundaries.append(item.boundary); wakeDayById[item.boundary.sleepId] = item.wakeDay
            ownerById[item.boundary.sleepId] = item.owner; sleepContexts.append(item.sleepContext)
        }
        // A gap of absoluteMaxOpenSeconds or more between two sleeps closes at local midnight, so a skipped
        // main night cannot leave one window spanning two wake days. A synthetic boundary takes the wake day
        // it opens and the owner of the sleep before it. The open tail is capped below.
        boundaries = DayCycleResolver.boundariesClosingLongGaps(boundaries, offsetSec: offsetSec)
        var lastOwner: String?
        for boundary in boundaries {
            if let owner = ownerById[boundary.sleepId] { lastOwner = owner }
            guard wakeDayById[boundary.sleepId] == nil, boundary.sleepId.hasPrefix("synthetic:") else { continue }
            wakeDayById[boundary.sleepId] = AnalyticsEngine.dayString(boundary.onset, offsetSec: offsetSec)
            if let lastOwner { ownerById[boundary.sleepId] = lastOwner }
        }
        if let latest = boundaries.max(by: { $0.onset < $1.onset }),
           let day = wakeDayById[latest.sleepId], let owner = ownerById[latest.sleepId] {
            let active = DayCycleResolver.activeWindow(mode: mode,
                latestSleep: DayCycleWindow(id: latest.sleepId, startInclusive: latest.onset,
                    endExclusive: now, displayDay: day, source: .detectedSleep), now: now,
                offsetSec: offsetSec)
            if active.source == .syntheticMidnight {
                boundaries.append(.init(sleepId: active.id, onset: active.startInclusive))
                wakeDayById[active.id] = active.displayDay; ownerById[active.id] = owner
            }
        }

        let windows = PhysiologicalSteps.cycleWindows(boundaries, now: now)
        // The first pass of a launch starts from the loads the last launch kept: scoring all 21 cycles again
        // took 9.5 s of that pass on an iPhone 11 Pro Max (9 Dec 2026). A kept load passes the same key check
        // below as one held in memory.
        if let name = cache.kept, !cache.keptRead {
            cache.keptRead = true
            if cache.loads.isEmpty,
               let file = await Task.detached(priority: .userInitiated, operation: {
                   KeptScans.load(name, as: CachedLoad.self)
               }).value, cache.loads.isEmpty {
                cache.loads = file.days.mapValues(\.scan)
                cache.keptKeys = file.days.mapValues(\.key)
            }
        }
        cache.cycles = cache.cycles.filter { entry in windows.contains(where: { $0.sleepId == entry.key }) }
        cache.loads = cache.loads.filter { entry in windows.contains(where: { $0.sleepId == entry.key }) }
        let priorities = Dictionary(candidates.map { ($0.owner, $0.priority) }, uniquingKeysWith: min)
        let witnesses = Dictionary(uniqueKeysWithValues: nights.map { night in
            let sleeps = night.sleeps.sorted { $0.startTs < $1.startTs }.map {
                "\($0.startTs)-\($0.endTs):\($0.stagesJSON ?? "")"
            }.joined(separator: "|")
            return (night.daily.day, "\(night.owner):\(night.daily.steps.map(String.init) ?? "nil")|\(sleeps)")
        })
        var steps: [String: Int] = [:], onsets: [String: Int] = [:]
        var strains: [String: Double] = [:], calories: [String: Double] = [:], wornSeconds: [String: Double] = [:]
        var workoutCounts: [String: Int] = [:]
        windowLoop: for window in windows {
            guard let day = wakeDayById[window.sleepId], let fallback = ownerById[window.sleepId] else { continue }
            do {
            onsets[day] = window.onset
            // Store ranges are inclusive. Read the active-first WHOOP + canonical union without borrowing
            // step coverage: an HR-only device may legitimately have no step rows.
            let hrEndInclusive = window.endExclusive - 1
            let owners = ([fallback] + physiologyOwners).reduce(into: [String]()) {
                if !$0.contains($1) { $0.append($1) }
            }
            let measuredRestingHR = nights.first(where: { $0.daily.day == day })?.daily.restingHr.map(Double.init)
            let restingHR = measuredRestingHR ?? StrainScorer.defaultRestingHR
            let effectiveMaxHR = maxHROverride ?? MaxHeartRate.gellish(age: profile.age)
            // Every pass re-read each cycle's full day of 1 Hz heart rate from every owner and re-scored it,
            // for all 21 cycles, although only the open one gains samples between syncs. On a replayed
            // phone database this was the costliest step of a pass in which every night was otherwise
            // reused (6–12 s of a 16 s pass). The index-only count and newest timestamp per owner witness
            // the heart rate the same way the day cache does, so a closed cycle is scored once.
            var hrWitness: [String] = []
            if hrEndInclusive >= window.onset {
                for owner in owners {
                    let fp = try? await store.hrFingerprint(deviceId: owner, from: window.onset, to: hrEndInclusive)
                    hrWitness.append("\(owner)=\(fp.map { "\($0.count):\($0.maxTs)" } ?? "unread")")
                }
            }
            let cycleSpans = energySpans.compactMap { $0.clipped(to: window.onset, window.endExclusive) }
            // Only a cycle that holds a session carries it in its key, so the others keep their kept loads.
            let spanWitness = WorkoutSource.energySpanWitness(cycleSpans, from: window.onset, to: window.endExclusive)
            let loadKey = "\(window.onset)-\(window.endExclusive)|\(hrWitness.joined(separator: ","))"
                + "|rhr=\(restingHR)|max=\(effectiveMaxHR.map { "\($0)" } ?? "nil")|\(effortMethod)|\(profile.cacheKey)"
                + "|\(strainRecipe)" + (spanWitness.isEmpty ? "" : "|energySpans=\(spanWitness)")
            let load: CachedLoad
            if let hit = cache.loads[window.sleepId], hit.key == loadKey, !hrWitness.contains(where: { $0.hasSuffix("=unread") }) {
                load = hit
            } else {
                var rowsByOwner: [[HRSample]] = []
                var beatsByOwner: [(rr: [RRInterval], gravity: [GravitySample])?] = []
                if hrEndInclusive >= window.onset {
                    for owner in owners {
                        rowsByOwner.append((try? await store.hrSamples(
                            deviceId: owner, from: window.onset, to: hrEndInclusive, limit: 200_000)) ?? [])
                        // A 4.0's beats and gravity arrive in the same history records as its HR, so the HR
                        // witness in the key above also covers them.
                        guard whoop4Owners.contains(owner), measuredRestingHR != nil else {
                            beatsByOwner.append(nil); continue
                        }
                        let rr = (try? await store.rrIntervals(deviceId: owner, from: window.onset,
                                                               to: hrEndInclusive, limit: StreamReadCap.rr)) ?? []
                        let gravity = (try? await store.gravitySamples(deviceId: owner, from: window.onset,
                                                                       to: hrEndInclusive, limit: 200_000)) ?? []
                        beatsByOwner.append((rr, gravity))
                    }
                }
                // Off the main actor: a day of 1 Hz heart rate merged, sorted and scored, for each of 21 cycles on
                // the first pass after a launch (this cache lives in memory), froze the screen on long histories
                // (3 Nov 2026 profile: the main thread's largest app cost; vex's grey screen, DerDenniis's heat).
                let endTimestamp = Double(window.endExclusive)
                let scored = await Task.detached(priority: .utility) {
                    Self.scoreCycle(rowsByOwner, maxHR: effectiveMaxHR, restingHR: restingHR, method: effortMethod,
                                    profile: profile, tables: strainTables, endTimestamp: endTimestamp,
                                    workoutSpans: cycleSpans, beatsByOwner: beatsByOwner,
                                    measuredRestingHR: measuredRestingHR)
                }.value
                load = CachedLoad(key: loadKey, strain: scored.strain, calories: scored.calories,
                                  wornSeconds: scored.wornSeconds)
                cache.loads[window.sleepId] = load
            }
            let cycleWorkouts = workouts.filter { $0.startTs >= window.onset && $0.startTs < window.endExclusive }
            // Only sessions the wearer owns add their share; a detected one waits to be confirmed (5 Nov 2026).
            let owned = cycleWorkouts.filter { WorkoutSource.classify($0.source) != .detected }
            if let strain = DayStrainScorer.holding(load.strain, workouts: owned.map(\.strain),
                                                    method: effortMethod, tables: strainTables) { strains[day] = strain }
            if let kcal = load.calories { calories[day] = kcal }
            if let worn = load.wornSeconds { wornSeconds[day] = worn }
            let persistedWorkoutKeys = workouts
                .filter { $0.startTs >= window.onset && $0.startTs < window.endExclusive }
                .map { "\($0.startTs):\($0.endTs)" }
            let freshDetectedKeys = nights.flatMap(\.workouts)
                .filter { $0.start >= window.onset && $0.start < window.endExclusive }
                .filter { detected in
                    !workouts.contains { persisted in
                        detected.start < persisted.endTs && persisted.startTs < detected.end
                    }
                }
                .map { "\($0.start):\($0.end)" }
            workoutCounts[day] = Set(persistedWorkoutKeys + freshDetectedKeys).count
            let segments = try await stepSegments(window, priorities: priorities, fallback: fallback, store: store)
            guard !segments.isEmpty else { continue }
            let active = window.endExclusive == now
            let identity = segments.enumerated().map { index, segment in
                "\(segment.owner):\(segment.onset)-\(active && index == segments.count - 1 ? 0 : segment.endExclusive)"
            }.joined(separator: ",")
            var revisions: [String] = []
            for segment in segments {
                let revision = await store.stepDataRevisionSignature(
                    deviceId: segment.owner, from: segment.onset, to: segment.endExclusive)
                revisions.append("\(segment.owner)=\(revision)")
            }
            let contextSignature = sleepContexts.filter { $0.end > window.onset && $0.start < window.endExclusive }
                .sorted { $0.start < $1.start }.map { sleep in
                    "\(sleep.start)-\(sleep.end):" + sleep.stages.sorted { $0.start < $1.start }
                        .map { "\($0.start)-\($0.end)=\($0.stage)" }.joined(separator: ":")
                }.joined(separator: "|")
            let firstDay = AnalyticsEngine.dayString(window.onset, offsetSec: offsetSec)
            let lastDay = AnalyticsEngine.dayString(max(window.onset, window.endExclusive - 1), offsetSec: offsetSec)
            let dayWitness = witnesses.keys.filter { $0 >= firstDay && $0 <= lastDay }.sorted()
                .map { "\($0)=\(witnesses[$0] ?? "")" }.joined(separator: "|")
            // Sessions without footfalls in this cycle (a swim, a ride): their strokes and pedalling are not steps.
            let noFootfall = WorkoutCatalog.stepExclusionSpans(workouts)
                .filter { $0.lowerBound < window.endExclusive && window.onset < $0.upperBound }
            // The day's own recipe per strap, so an old day keeps the way it was counted (`StepPlan`).
            let recipes = Dictionary(segments.map {
                ($0.owner, stepPlans[$0.owner]?.recipe(for: day) ?? StepRecipe(ticksPerStep: ticksPerStep))
            }, uniquingKeysWith: { first, _ in first })
            let key = "\(identity)|\(window.sleepId)|\(window.onset)|\(active ? 0 : window.endExclusive)"
                + "|stepRevision=\(revisions.joined(separator: "|"))|sleepContext=\(contextSignature)"
                + "|days=\(dayWitness)"
                + "|noFootfall=\(noFootfall.map { "\($0.lowerBound)-\($0.upperBound)" }.joined(separator: ","))"
                + "|steps=\(segments.map { recipes[$0.owner]?.key ?? "" }.joined(separator: ","))"
            var cached = cache.cycles[window.sleepId]
            if cached?.key != key {
                cached = try await countSteps(segments, sleepContexts: sleepContexts, noFootfall: noFootfall,
                                              recipes: recipes, key: key, store: store)
                cache.cycles[window.sleepId] = cached
            }
            guard let result = cached, result.evaluated else { continue }
            let scaled = Int(result.steps.rounded())
            steps[day] = scaled
            let status = active ? "active" : "closed"
            trace?("stepsCycle wakeDay=\(day) status=\(status) onsetTs=\(window.onset) "
                + "endTs=\(window.endExclusive) owner=\(identity) pages=\(result.pages) samples=\(result.samples) "
                + "totalTicks=\(result.count.totalTicks) outside=\(result.count.acceptedOutsideSleepTicks) "
                + "awakeGap=\(result.count.acceptedAwakeGapTicks) sleepBout=\(result.count.acceptedSleepBoutTicks) "
                + "rejectedIsolatedSleep=\(result.count.rejectedIsolatedSleepTicks) "
                + "rejectedClass=\(result.count.rejectedActivityClassTicks) "
                + "rejectedImplausible=\(result.count.rejectedImplausibleTicks) "
                + "gravitySamples=\(result.count.gravitySamplesAvailable) auxSamples=\(result.count.auxSamplesAvailable) "
                + "recipe=\(recipes.values.map { "\($0.rule.rawValue)/\($0.ticksPerStep)" }.joined(separator: ",")) "
                + "shortWalks=\(result.count.rejectedShortWalkTicks) scaledSteps=\(scaled)")
            } catch {
                trace?("stepsCycle wakeDay=\(day) status=error error=databaseRead")
                continue windowLoop
            }
        }
        // Keep the loads for the next launch when a cycle was scored.
        if let name = cache.kept {
            let keys = cache.loads.mapValues(\.key)
            if keys != cache.keptKeys {
                cache.keptKeys = keys
                let file = KeptScans.File(stamp: KeptScans.buildStamp, config: "", days: cache.loads.mapValues {
                    KeptScans.File<CachedLoad>.Day(key: $0.key, scan: $0)
                })
                Task.detached(priority: .utility) { KeptScans.save(file, name: name) }
            }
        }
        let recoveredMarkers = recovered.map { SourcedMarker(deviceId: computedId($0.owner),
            point: MetricPoint(day: $0.wakeDay, key: onsetKey, value: Double($0.boundary.onset))) }
        return Result(stepsByWakeDay: steps, strainByWakeDay: strains, caloriesByWakeDay: calories,
            wornSecondsByWakeDay: wornSeconds,
            workoutCountByWakeDay: workoutCounts, onsetByWakeDay: onsets,
            firstWakeDay: wakeDayById.values.min(), markerUpdate: .replace(
                points: recoveredMarkers,
                sourceIds: Array(Set(candidates.map { computedId($0.owner) })).sorted()))
    }

    /// A day with a cycle window filed under it takes the cycle values. Any other day (before the first
    /// cycle, after a 40 h+ night gap that leaves one open window up to now, or an Apple Health night the
    /// cycle never sees) keeps its calendar-day values: blank was the CB tester's "no strain" Today.
    static func isCycleDay(_ day: String, in result: Result) -> Bool {
        (result.firstWakeDay.map { day >= $0 } ?? false) && result.onsetByWakeDay[day] != nil
    }

    static func applying(_ result: Result, to daily: DailyMetric) -> DailyMetric {
        let established = isCycleDay(daily.day, in: result)
        let steps = established ? result.stepsByWakeDay[daily.day] : daily.steps
        let strain = established ? result.strainByWakeDay[daily.day] : daily.strain
        let calories = established ? result.caloriesByWakeDay[daily.day] : daily.activeKcalEst
        let workouts = established ? result.workoutCountByWakeDay[daily.day] : daily.exerciseCount
        return DailyMetric(day: daily.day, totalSleepMin: daily.totalSleepMin, efficiency: daily.efficiency,
            deepMin: daily.deepMin, remMin: daily.remMin, lightMin: daily.lightMin,
            disturbances: daily.disturbances, restingHr: daily.restingHr, avgHrv: daily.avgHrv,
            recovery: daily.recovery, strain: strain, exerciseCount: workouts,
            spo2Pct: daily.spo2Pct, skinTempDevC: daily.skinTempDevC, respRateBpm: daily.respRateBpm,
            steps: steps, activeKcalEst: calories, spo2Red: daily.spo2Red,
            spo2Ir: daily.spo2Ir, avgSdnn: daily.avgSdnn,
            skinTempC: daily.skinTempC, sleepHrOnly: daily.sleepHrOnly)
    }
}
