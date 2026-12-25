import Foundation
import StrandAnalytics
import StrandFitness
import WhoopStore

/// Svea and the progression (trophies plan U2): she reads the streak, the next trophy, the medals held and the
/// records, from the progress store and the lift log only, so "What's my next trophy?", "What's my best bench?" and
/// "How long is my streak?" are answered with Aura's own numbers. Read-only. Rest trophies need the sleep grant;
/// training, effort, records and fitness need the effort grant. A trophy not yet earned that is rare stays unnamed,
/// as it does in the case.
@MainActor
enum SveaProgress {
    static func overview(repo: Repository, exercise: String?, grants: SveaDataGrants) async -> String {
        let progress = NoopProgressStore.shared
        guard progress.loaded else { return "Progress has not been read yet. Ask again in a moment." }
        var lines: [String] = []
        if let wear = progress.wear {
            var line = "STREAK (days in a row with the band worn): \(wear.current) days, best \(wear.best), "
                + "freezes left \(min(ChestRoll.freezeCap, wear.freezesLeft))"
            if let next = progress.nextChest { line += ", next chest at day \(next.rung) (\(next.days) days away)" }
            if progress.streakAtRisk { line += ". Today is not worn yet: it ends tonight unless the band goes on" }
            lines.append(line + ".")
        }
        // A rare medal not yet earned stays unnamed, as in the case.
        let open = progress.trophies.filter { allowed($0.trophy, grants) && ($0.trophy.family != .rare || $0.tier > 0) }
        let chaseable = progress.wear == nil ? open.filter { $0.id != TrophyCatalog.alwaysOn.id } : open
        if let chase = TrophyChase.pick(chaseable, pinned: progress.pinned), let next = chase.next {
            var line = "NEXT TROPHY: \(name(chase.trophy, tier: chase.tier + 1)), "
                + "\(NoopTrophyLook.amount(next - chase.value, chase.trophy)) to go (\(Int(chase.value)) of \(Int(next)) \(chase.trophy.unit))"
            if let chest = NoopTrophyLook.nextChest(chase) { line += ", pays a \(chest.label.lowercased()) chest" }
            if progress.pinned == chase.id { line += ", pinned by the user" }
            lines.append(line + ".")
        }
        let near = chaseable.filter { $0.trophy.isTiered && $0.next != nil }
            .sorted { ($0.toNext ?? 0) > ($1.toNext ?? 0) }.prefix(5)
        if !near.isEmpty {
            lines.append("CLOSEST TIERS: " + near.map { p in
                "\(name(p.trophy, tier: p.tier + 1)) \(Int(p.value))/\(Int(p.next ?? 0)) \(p.trophy.unit)"
            }.joined(separator: "; ") + ".")
        }
        let held = open.filter { $0.tier > 0 }
        lines.append("MEDALS HELD: \(held.count) trophies, \(held.reduce(0) { $0 + $1.tier }) tiers in all.")
        let recent = progress.awarded.compactMap { id, date -> (String, Date)? in
            guard let (t, tier) = ProgressRules.trophyTier(id), allowed(t, grants) else { return nil }
            return (name(t, tier: tier), date)
        }.sorted { $0.1 > $1.1 }.prefix(5)
        if !recent.isEmpty {
            lines.append("LATEST MEDALS: " + recent.map { "\($0.0) (\(Repository.localDayKey($0.1)))" }.joined(separator: "; ") + ".")
        }
        if grants.allows(.effort) {
            lines.append(contentsOf: await records(repo: repo, exercise: exercise))
        }
        return lines.joined(separator: "\n")
    }

    /// The trophy Svea may name for these grants.
    private static func allowed(_ t: Trophy, _ grants: SveaDataGrants) -> Bool {
        // Sober's trophy is a sensitive topic.
        if t.isPrivate { return grants.allows(.tender) }
        switch t.id {
        case "on-record", "engine": return grants.allows(.body)
        case "turning-back": return grants.allows(.ages)
        default: break
        }
        switch t.family {
        case .rest: return grants.allows(.sleep)
        case .training, .effort, .records, .fitness: return grants.allows(.effort)
        case .wear, .logging, .firsts, .rare: return true
        }
    }

    private static func name(_ t: Trophy, tier: Int) -> String {
        t.isTiered ? "\(t.name) \(Trophy.tierNames[min(tier, Trophy.tierNames.count) - 1])" : t.name
    }

    /// Each lift's records (the same reading as You › Highlights), narrowed to `exercise` when given, and the run
    /// and ride best efforts.
    private static func records(repo: Repository, exercise: String?) async -> [String] {
        var lines: [String] = []
        let units = UnitPrefs.massSystem
        if let store = await repo.storeHandle() {
            let sessions = ((try? await store.liftSessions(deviceId: repo.deviceId, fromTs: 0, toTs: Int(Date().timeIntervalSince1970))) ?? [])
                .filter { $0.endTs != nil }
            let sets = (try? await store.liftSets(sessionIds: sessions.map(\.id))) ?? [:]
            var lifts = await Task.detached(priority: .utility) { NoopLiftRecords.all(sessions, sets: sets) }.value
            let wanted = exercise?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
            if !wanted.isEmpty {
                lifts = lifts.filter { $0.name.lowercased().contains(wanted) || wanted.contains($0.name.lowercased()) }
                if lifts.isEmpty { lines.append("LIFT RECORDS: none logged for \"\(exercise ?? "")\".") }
            }
            if !lifts.isEmpty {
                lines.append("LIFT RECORDS (best ever per exercise, newest first; estimated max is from sets of 12 reps or fewer):")
                for lift in lifts.prefix(wanted.isEmpty ? 12 : 5) {
                    let parts = [LiftRecords.Kind.heaviestWeight, .bestOneRepMax, .mostReps].compactMap { kind -> String? in
                        guard let v = lift.exercise.records[kind] else { return nil }
                        return "\(NoopExerciseFormat.title(kind).lowercased()) \(NoopExerciseFormat.value(kind, v, units))"
                            + " (\(Repository.localDayKey(Date(timeIntervalSince1970: TimeInterval(v.sessionStartTs)))))"
                    }
                    lines.append("- \(lift.name): " + parts.joined(separator: ", "))
                }
            }
        }
        guard exercise?.isEmpty ?? true else { return lines }
        let efforts = NoopBestEffortsStore.shared
        for family in [BestEfforts.Family.run, .ride] {
            let best = family.distances.compactMap { efforts.top(family, $0).first }
            guard !best.isEmpty else { continue }
            lines.append("\(family == .run ? "RUN" : "RIDE") BEST EFFORTS: "
                + best.map { "\($0.distance.name) \(NoopEffortText.clock($0.seconds)) (\(Repository.localDayKey($0.date)))" }
                    .joined(separator: "; ") + ".")
        }
        if let best = NoopProgressStore.shared.trainingBest, best > 0 {
            lines.append("OLD TRAINING STREAK (closed when the streak moved to the band): best \(best) days.")
        }
        return lines
    }

    // MARK: The weekly mention

    private static let mentionKey = "noop.svea.progress.mentioned"

    /// One near trophy for the brief, at most once in 7 days: one that is on its last step to the next tier, and that
    /// may be named today (never a weight trophy; on a red or ill day only rest, wear and logging ones). Nil otherwise.
    static func weeklyMention(recovery: Double?, grants: SveaDataGrants, now: Date = Date()) -> String? {
        if let last = UserDefaults.bookkeeping(moving: []).object(forKey: mentionKey) as? Date,
           now.timeIntervalSince(last) < 7 * 86_400 { return nil }
        let progress = NoopProgressStore.shared
        let open = progress.trophies.filter { allowed($0.trophy, grants) }
        guard let p = ProgressTalk.chase(open, pinned: progress.pinned, restDay: ProgressTalk.restToday(recovery: recovery)),
              ProgressTalk.isNear(p),
              let next = p.next else { return nil }
        return "Optional, at most one sentence at the very end: the user is close to the trophy \(name(p.trophy, tier: p.tier + 1)) "
            + "(\(NoopTrophyLook.amount(next - p.value, p.trophy)) to go). Mention it only if it fits; no pressure, never as a "
            + "reason to train harder."
    }

    static func markMentioned(now: Date = Date()) {
        UserDefaults.bookkeeping(moving: []).set(now, forKey: mentionKey)
    }
}

extension ProgressTalk {
    /// Today as a rest day for the progression's nudges: today's Charge, the illness signal and a pause.
    @MainActor
    static func restToday(recovery: Double?) -> Bool {
        let illness = AppModel.shared?.illnessSignal?.level
        return isRestDay(recovery: recovery, unwell: illness == .raised || illness == .alreadyUnwell,
                         paused: NoopGoalsStore.shared.activePause != nil)
    }
}
