import Foundation
import StrandTraining
import WhoopStore

/// Svea and workout routines: she reads the wearer's routines and what is planned,
/// drafts a new one or an adapted one ("my leg hurts": today's routine without anything that loads the
/// legs), changes it as they talk, and saves it when they say yes, putting it in today's slot if asked.
/// She can only use exercises from the app's library, so she never invents a movement.
@MainActor
enum SveaRoutines {
    struct Line: Equatable {
        let name: String
        let sets: Int
        let repsLow: Int?
        let repsHigh: Int?
        let restSec: Int
        let choice: NoopFitnessExerciseChoice
    }

    struct Draft {
        let title: String
        let lines: [Line]
        /// The routine it was made from, when it adapts one; today's slot swaps that one out.
        let basedOn: (id: String, name: String)?
    }

    private(set) static var draft: Draft?

    /// Body areas to keep clear, onto the Lift muscles that load them, primary or supporting.
    static let areas: [String: Set<LiftMuscle>] = [
        "legs": [.quads, .hamstrings, .glutes, .adductors, .abductors, .calves],
        "knees": [.quads, .hamstrings, .calves],
        "hips": [.glutes, .adductors, .abductors],
        "ankles": [.calves],
        "lower_back": [.lowerBack],
        "back": [.lowerBack, .upperBack, .lats, .traps],
        "shoulders": [.frontDelts, .sideDelts, .rearDelts],
        "chest": [.chest],
        "arms": [.biceps, .triceps, .forearms],
        "elbows": [.biceps, .triceps],
        "wrists": [.forearms],
        "core": [.abs, .obliques],
        "neck": [.neck, .traps],
    ]

    static func muscles(avoiding areas: [String]) -> Set<LiftMuscle> {
        Set(areas.flatMap { Self.areas[$0.lowercased().replacingOccurrences(of: " ", with: "_")] ?? [] })
    }

    static func hits(_ choice: NoopFitnessExerciseChoice, _ avoid: Set<LiftMuscle>) -> Bool {
        if let p = choice.primary, avoid.contains(p) { return true }
        return choice.secondaries.contains { avoid.contains($0) }
    }

    /// A library exercise by name or alias, folded; nil when the library has no such movement.
    static func find(_ name: String) -> NoopFitnessExerciseChoice? {
        let key = NoopFitnessExercisePicker.fold(name)
        if let exact = TrainingExerciseLibrary.all.first(where: {
            NoopFitnessExercisePicker.fold($0.title) == key || $0.aliases.contains { NoopFitnessExercisePicker.fold($0) == key }
        }) { return .choice(exact) }
        return nil
    }

    // MARK: Read

    static func overview(repo: Repository, now: Date = Date()) async -> String {
        guard let store = await repo.storeHandle() else { return "No training data available." }
        let programs = ((try? await store.liftPrograms(deviceId: repo.deviceId)) ?? []).sorted { $0.updatedAt > $1.updatedAt }
        let vocabulary = (try? await store.liftExercises(deviceId: repo.deviceId)) ?? []
        var lines = ["ROUTINES:"]
        if programs.isEmpty { lines.append("None saved.") }
        for p in programs.prefix(12) {
            let items = (try? await store.liftProgramItems(programId: p.id)) ?? []
            let parts = items.map { item -> String in
                let muscle = vocabulary.first { $0.name == item.exercise }?.primaryMuscle?.rawValue
                    ?? find(item.exercise)?.primary?.rawValue ?? "?"
                let reps = item.targetRepsLow.map { low in item.targetRepsHigh.map { $0 == low ? "\(low)" : "\(low)-\($0)" } ?? "\(low)" } ?? "?"
                return "\(item.exercise) \(item.targetSets ?? 3)x\(reps) (\(muscle))"
            }
            lines.append("- \(p.name): " + (parts.isEmpty ? "no exercises" : parts.joined(separator: "; ")))
        }
        let cal = Calendar.current
        let planner = NoopFitnessSettings.live
        let today = planner?.plans(on: now) ?? []
        lines.append("PLANNED TODAY: " + (today.isEmpty ? "nothing" : today.map(\.routineName).joined(separator: ", ")))
        var week: [String] = []
        for d in 1...6 {
            guard let day = cal.date(byAdding: .day, value: d, to: now) else { continue }
            let names = planner?.plans(on: day).map(\.routineName) ?? []
            if !names.isEmpty { week.append(day.formatted(.dateTime.weekday(.abbreviated)) + ": " + names.joined(separator: ", ")) }
        }
        lines.append("PLANNED THIS WEEK: " + (week.isEmpty ? "nothing" : week.joined(separator: "; ")))
        lines.append("Body areas draft_routine can keep clear: " + areas.keys.sorted().joined(separator: ", ") + ".")
        return lines.joined(separator: "\n")
    }

    // MARK: Draft

    struct Wanted { let name: String; let sets: Int?; let repsLow: Int?; let repsHigh: Int?; let restSec: Int? }

    /// Draft a routine: from the listed exercises, or from an existing routine ("today" for today's), with
    /// everything that loads an avoided area left out. Returns the draft in words, plus swaps that keep
    /// clear of those areas.
    static func draftRoutine(repo: Repository, title: String?, basedOn: String?, avoid: [String],
                             exercises: [Wanted], now: Date = Date()) async -> String {
        guard let store = await repo.storeHandle() else { return "No training data available." }
        let avoidMuscles = muscles(avoiding: avoid)
        let programs = (try? await store.liftPrograms(deviceId: repo.deviceId)) ?? []
        let vocabulary = (try? await store.liftExercises(deviceId: repo.deviceId)) ?? []

        var base: LiftProgramRow?
        if let basedOn, !basedOn.isEmpty {
            if basedOn.lowercased() == "today" {
                let todays = NoopFitnessSettings.live?.plans(on: now) ?? []
                base = programs.first { p in todays.contains { $0.routineID == p.id } }
                if base == nil { return "Nothing is planned for today, so there is no routine to adapt. Say so and offer to make one." }
            } else {
                base = programs.first { NoopFitnessExercisePicker.fold($0.name) == NoopFitnessExercisePicker.fold(basedOn) }
                if base == nil {
                    return "No routine is called \"\(basedOn)\". Routines: " + programs.map(\.name).joined(separator: ", ") + "."
                }
            }
        }

        var lines: [Line] = []
        var dropped: [String] = []
        var unknown: [String] = []
        if !exercises.isEmpty {
            for w in exercises {
                guard let choice = find(w.name) ?? vocabulary.first(where: {
                    NoopFitnessExercisePicker.fold($0.name) == NoopFitnessExercisePicker.fold(w.name)
                }).map({ NoopFitnessExerciseChoice.choice($0) }) else { unknown.append(w.name); continue }
                if hits(choice, avoidMuscles) { dropped.append(choice.name); continue }
                lines.append(Line(name: choice.name, sets: max(1, min(w.sets ?? 3, 10)), repsLow: w.repsLow,
                                  repsHigh: w.repsHigh ?? w.repsLow, restSec: max(0, min(w.restSec ?? 90, 600)), choice: choice))
            }
        } else if let base {
            let items = (try? await store.liftProgramItems(programId: base.id)) ?? []
            for item in items.sorted(by: { $0.ord < $1.ord }) {
                let choice = vocabulary.first(where: { $0.name == item.exercise }).map({ NoopFitnessExerciseChoice.choice($0) })
                    ?? find(item.exercise)
                    ?? NoopFitnessExerciseChoice(name: item.exercise, primary: nil, secondaries: [], equipment: nil, isYours: true)
                if hits(choice, avoidMuscles) { dropped.append(item.exercise); continue }
                lines.append(Line(name: item.exercise, sets: item.targetSets ?? 3, repsLow: item.targetRepsLow,
                                  repsHigh: item.targetRepsHigh, restSec: item.restSec ?? 90, choice: choice))
            }
        } else {
            return "Name the exercises (from the library) or a routine to adapt."
        }

        let name = (title?.isEmpty == false ? title! : nil)
            ?? base.map { avoid.isEmpty ? $0.name : "\($0.name), \(avoid.joined(separator: " and ").replacingOccurrences(of: "_", with: " ")) rested" }
            ?? String(localized: "Coach's routine")
        draft = Draft(title: name, lines: lines, basedOn: base.map { ($0.id, $0.name) })

        var out = ["DRAFT ROUTINE (not saved): \(name)" + (base.map { ", adapted from \($0.name)" } ?? "")]
        for l in lines {
            let reps = l.repsLow.map { low in (l.repsHigh ?? low) == low ? "\(low)" : "\(low)-\(l.repsHigh!)" } ?? "to feel"
            out.append("- \(l.name): \(l.sets) x \(reps), rest \(l.restSec)s (\(l.choice.primary?.rawValue ?? "?"))")
        }
        if lines.isEmpty { out.append("(no exercises left)") }
        if !dropped.isEmpty { out.append("Left out because they load " + avoid.joined(separator: ", ") + ": " + dropped.joined(separator: ", ") + ".") }
        if !unknown.isEmpty { out.append("Not in the library, so not added: " + unknown.joined(separator: ", ") + ". Use library names.") }
        if !avoidMuscles.isEmpty || lines.count < 3 {
            let used = Set(lines.map(\.name))
            let swaps = NoopFitnessExerciseChoice.catalogue
                .filter { $0.primary != nil && !hits($0, avoidMuscles) && !used.contains($0.name) }
                .reduce(into: [LiftMuscle: [String]]()) { acc, c in
                    if let p = c.primary, (acc[p]?.count ?? 0) < 2 { acc[p, default: []].append(c.name) }
                }
                .sorted { $0.key.rawValue < $1.key.rawValue }
                .flatMap(\.value)
                .prefix(16)
            if !swaps.isEmpty { out.append("Swaps that keep clear of those areas: " + swaps.joined(separator: ", ") + ".") }
        }
        out.append("Show it briefly and ask if they want to save it" + (base == nil ? "" : " (and use it for today)")
                   + " or change it. To change it, call draft_routine again with the full exercise list. Do NOT say it is saved.")
        return out.joined(separator: "\n")
    }

    // MARK: Save

    /// Save the draft as a routine; with `forToday`, put it in today's slot in place of the routine it
    /// adapts (or add it to today). Only after the user said yes to the draft.
    static func save(repo: Repository, forToday: Bool, now: Date = Date()) async -> String {
        guard let draft, !draft.lines.isEmpty else {
            return "There is no drafted routine to save. Draft one with draft_routine first and show it."
        }
        guard let store = await repo.storeHandle() else { return "Could not save: no training store." }
        let stamp = Int(now.timeIntervalSince1970)
        let id = "routine-\(UUID().uuidString)"
        let vocabulary = (try? await store.liftExercises(deviceId: repo.deviceId)) ?? []
        let taken = Set(((try? await store.liftPrograms(deviceId: repo.deviceId)) ?? []).map { $0.name.lowercased() })
        var title = draft.title
        var n = 2
        while taken.contains(title.lowercased()) { title = "\(draft.title) \(n)"; n += 1 }
        do {
            let items = try draft.lines.enumerated().map { ord, l in
                let plan = RoutineExercise(exerciseId: l.choice.id,
                                           sets: (0..<l.sets).map { _ in .init(repsMin: l.repsLow, repsMax: l.repsHigh) },
                                           restSeconds: l.restSec)
                return LiftProgramItemRow(id: plan.id.uuidString, deviceId: repo.deviceId, programId: id, ord: ord,
                    exercise: l.name, targetSets: l.sets, targetRepsLow: l.repsLow, targetRepsHigh: l.repsHigh,
                    targetRpe: nil, targetWeightKg: nil, restSec: l.restSec, note: nil,
                    planJSON: String(decoding: try JSONEncoder().encode(plan), as: UTF8.self))
            }
            let exercises = try draft.lines.map { l in
                let known = vocabulary.first { $0.name == l.name }
                return LiftExerciseRow(id: known?.id ?? "ex-\(UUID().uuidString)", deviceId: repo.deviceId,
                    name: l.name, primaryMuscle: l.choice.primary, secondaryMuscles: l.choice.secondaries,
                    createdAt: known?.createdAt ?? stamp, lastUsedTs: known?.lastUsedTs,
                    definitionJSON: try l.choice.definition.map { String(decoding: try JSONEncoder().encode($0), as: UTF8.self) })
            }
            _ = try await store.upsertLiftExercises(exercises)
            try await store.saveLiftProgram(LiftProgramRow(id: id, deviceId: repo.deviceId, name: title, note: nil,
                                                           createdAt: stamp, updatedAt: stamp, archived: false),
                                            items: items)
        } catch {
            return "Saving failed. Tell the user it was not saved and they can try again."
        }
        var where_ = "It is in Fitness › Routines."
        if forToday, let planner = NoopFitnessSettings.live {
            let todays = planner.plans(on: now)
            let replaced = todays.first { $0.routineID == draft.basedOn?.id } ?? (draft.basedOn == nil ? nil : todays.first)
            if let replaced {
                planner.remove(replaced)
                planner.schedule(routineID: id, name: title, dates: [replaced.date], includesTime: replaced.includesTime ?? true)
                where_ += " Today's \(replaced.routineName) is swapped for it; the original routine is unchanged for next time."
            } else {
                planner.schedule(routineID: id, name: title, dates: [Calendar.current.startOfDay(for: now)], includesTime: false)
                where_ += " It is planned for today."
            }
        }
        NoopFitnessModel.markChanged()
        self.draft = nil
        return "Saved \"\(title)\". \(where_) Tell the user in one or two short lines."
    }
}
