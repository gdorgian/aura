import SwiftUI
import StrandImport
import WhoopStore

// MARK: - Activities in the log field
//
// A sport or a routine is searched like any logged item, but what you did goes to Fitness as a workout,
// so it is scored, counted and on the Timeline like every other session. These ids are never stored
// in the day log.

enum NoopLogActivity {
    private static let sportPrefix = "sport:"
    private static let routinePrefix = "routine:"

    /// What people call a sport when they type it. A sport's own name always finds it.
    private static let aliases: [String: [String]] = [
        "Running": ["run", "ran", "jog", "jogging"], "Walking": ["walk", "walked"],
        "Cycling": ["bike", "biking", "ride", "cycle"], "Hiking": ["hike", "hiked"],
        "Pool swim": ["swim", "swimming", "swam"], "Dancing": ["dance", "danced"],
        "Weightlifting": ["weights", "lifting", "lift", "gym"], "Climbing": ["climb"],
        "Soccer": ["football"], "Rowing": ["row"], "Martial arts": ["karate", "taekwondo", "mma"],
        WorkoutCatalog.unnamedSession: ["start workout", "session", "training", "exercise"],
    ]

    /// Stretching and meditation stay log items: they are not sessions the strap should score.
    private static let notSessions: Set<String> = ["Stretching", "Meditation"]

    static let sports: [LogItem] = ([WorkoutCatalog.unnamedSession] + NoopSportGroups.all.flatMap(\.sports)).filter { !notSessions.contains($0) }.map { name in
        LogItem(id: sportPrefix + name, name: name, symbol: NoopFitnessCardioLive.symbol(for: name), group: .custom,
                when: .day, kind: .yesNo, aliases: aliases[name] ?? [], questions: [])
    }

    static func item(routine: NoopFitnessSnapshot.Routine) -> LogItem {
        LogItem(id: routinePrefix + "\(routine.id)", name: routine.name, symbol: NoopFitnessCardioLive.symbol(for: NoopSportIcon.strength),
                group: .custom, when: .day, kind: .yesNo, aliases: [], questions: [])
    }

    static func isActivity(_ item: LogItem) -> Bool { isSport(item) || isRoutine(item) }
    static func isSport(_ item: LogItem) -> Bool { item.id.hasPrefix(sportPrefix) }
    static func isRoutine(_ item: LogItem) -> Bool { item.id.hasPrefix(routinePrefix) }

    /// The sport the workout is saved under.
    static func sport(of item: LogItem) -> String { isRoutine(item) ? LiftingImporter.sport : item.name }

    static func routines(repo: Repository) async -> [NoopFitnessSnapshot.Routine] {
        guard let store = await repo.storeHandle() else { return [] }
        let programs = ((try? await store.liftPrograms(deviceId: repo.deviceId)) ?? []).sorted { $0.updatedAt > $1.updatedAt }
        var out: [NoopFitnessSnapshot.Routine] = []
        for p in programs {
            let items = (try? await store.liftProgramItems(programId: p.id)) ?? []
            out.append(.init(id: p.id, name: p.name, exercises: Set(items.map(\.exercise)).count,
                             sets: items.reduce(0) { $0 + ($1.targetSets ?? 1) }))
        }
        return out
    }

    /// When each routine was last started, over half a year.
    static func lastRuns(repo: Repository) async -> [String: Int] {
        guard let store = await repo.storeHandle() else { return [:] }
        let now = Int(Date().timeIntervalSince1970)
        let sessions = (try? await store.liftSessions(deviceId: repo.deviceId, fromTs: now - 180 * 86_400, toTs: now)) ?? []
        return sessions.reduce(into: [:]) { out, session in
            if let id = session.programId { out[id] = max(out[id] ?? 0, session.startTs) }
        }
    }

    /// The routine an item stands for.
    static func routineID(of item: LogItem) -> String? { isRoutine(item) ? String(item.id.dropFirst(routinePrefix.count)) : nil }

    @MainActor private static func liftID(_ row: WorkoutRow, repo: Repository) -> String { "manual-lift-\(repo.deviceId)-\(row.startTs)" }

    /// A routine logged after it was done: a lift session under its name, with the sets it plans. A number the
    /// routine leaves open is last time's, as the live sheet shows it in grey; nothing says when each set was done.
    /// Returns the workout row under the same name.
    @MainActor static func saveRoutine(_ item: LogItem, row: WorkoutRow, repo: Repository) async -> WorkoutRow {
        guard let id = routineID(of: item), row.sport == LiftingImporter.sport, let store = await repo.storeHandle() else { return row }
        let engine = LiftSessionEngine(plan: await NoopFitnessRoutineStarter.lines(routineID: id, store: store, deviceId: repo.deviceId),
                                       startTs: row.startTs)
        guard !engine.plan.isEmpty else { return row }
        var last: [String: [Int: LiftSetCarry]] = [:]
        for name in Set(engine.plan.map(\.exercise)) {
            last[name] = LiftSetCarry.bySetNumber((try? await store.lastLiftSets(deviceId: repo.deviceId, exercise: name,
                                                                                before: row.startTs)) ?? [])
        }
        let sessionID = liftID(row, repo: repo)
        let sets = engine.allSlots.enumerated().map { ord, slot -> LiftSetRow in
            let line = engine.plan[slot.exerciseIndex]
            let planned = line.routinePlan.flatMap { $0.sets.indices.contains(slot.setIndex - 1) ? $0.sets[slot.setIndex - 1] : nil }
            let numbers = engine.carry(for: slot, lastSession: last[line.exercise] ?? [:])
            return LiftSetRow(id: "\(sessionID)-set-\(ord)", deviceId: repo.deviceId, sessionId: sessionID, ord: ord,
                              exercise: line.exercise, primaryMuscle: line.primaryMuscle, secondaryMuscles: line.secondaryMuscles,
                              setIndex: slot.setIndex, weightKg: numbers.weightKg, reps: numbers.reps, rpe: nil,
                              isWarmup: planned?.phase == .warmup, startTs: nil, endTs: nil, restSec: nil, note: nil,
                              setKind: planned?.intensifier == .dropSet ? .drop : planned?.intensifier == .failure ? .failure : nil)
        }
        let session = LiftSessionRow(id: sessionID, deviceId: repo.deviceId, startTs: row.startTs, endTs: row.endTs,
                                     sport: row.sport, programId: id, programName: item.name, sessionRpe: nil, note: item.name)
        guard (try? await store.upsertLiftSessions([session])) != nil else { return row }
        _ = try? await store.replaceLiftSessionSets(sessionId: sessionID, rows: sets)
        return WorkoutRow(startTs: row.startTs, endTs: row.endTs, sport: row.sport, source: row.source, durationS: row.durationS,
                          energyKcal: row.energyKcal, avgHr: row.avgHr, maxHr: row.maxHr, strain: row.strain, distanceM: row.distanceM,
                          zonesJSON: row.zonesJSON, notes: row.notes ?? item.name, steps: row.steps, kcalTyped: row.kcalTyped,
                          avgHrTyped: row.avgHrTyped)
    }

    /// Takes back what `saveRoutine` wrote for this workout.
    @MainActor static func removeRoutine(row: WorkoutRow, repo: Repository) async {
        guard let store = await repo.storeHandle() else { return }
        _ = try? await store.deleteLiftSession(id: liftID(row, repo: repo))
    }

    /// Saved through the same door as the manual workout sheet, then scored.
    @MainActor static func save(_ row: WorkoutRow, repo: Repository, app: AppModel) async {
        await repo.saveManualWorkout(row, replacing: nil)
        NoopFitnessModel.markChanged()
        await app.intelligence.analyzeRecent()
        await repo.refresh()
        // Again, now that it has been scored: Fitness, Goals, streaks and Today all read on this notice.
        NoopFitnessModel.markChanged()
    }
}
