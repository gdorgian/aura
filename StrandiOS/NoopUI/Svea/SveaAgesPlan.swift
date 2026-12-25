import Foundation
import StrandAnalytics

/// Svea and the Get younger plan: she knows it, coaches to it, and can draft one from
/// the wearer's own data, change it as they talk, and start it when they say yes. The plan is the same one
/// the Your ages sheet makes (`AgesPlan`, `AgesTargets`); she never invents factors, paces or years.
@MainActor
enum SveaAgesPlan {
    /// The plan Svea last drafted in chat, waiting for a yes. Never saved; a new draft replaces it.
    private(set) static var draft: [AgesPlan.Move] = []

    /// The latest weekly record, kept by the ages store, which the draft is computed from.
    static var record: NoopAgesRecord? { NoopAgesYears.shared.record }

    // MARK: What she knows

    /// The running plan in plain lines, for her context and her page notes. Empty with no plan.
    static func block(now: Date = Date()) -> String {
        let targets = AgesTargets.shared
        guard !targets.all.isEmpty else { return "" }
        let readings = targets.all.compactMap { t in targets.snapshot.first { $0.key == t.key }.map { (t, $0) } }
        let weeksIn = targets.all.map { max(0, now.timeIntervalSince($0.setOn) / (7 * 86_400)) }.max() ?? 0
        let overall = readings.isEmpty ? 0 : readings.map(\.1.progress).reduce(0, +) / Double(readings.count)
        var lines = ["THE USER'S GET YOUNGER PLAN (their own; coach them to it): week \(Int(weeksIn) + 1), "
                     + "\(Int((overall * 100).rounded()))% of the way overall."]
        for (t, r) in readings {
            let state = r.reached ? "reached" : (r.onPace ?? true) ? "on pace" : "behind pace"
            var line = "- \(r.name): now \(r.nowText), target \(r.targetText), \(Int((r.progress * 100).rounded()))% there, \(state)"
            if let aim = r.aimText, !r.reached { line += ", this week's aim \(aim)" }
            let weeks = max(0, now.timeIntervalSince(t.setOn) / (7 * 86_400))
            if !r.reached, let habit = AgesCoach.thisWeek(t.key, weeksIn: weeks, onPace: r.onPace ?? true).last {
                line += ". This week's habit: \(habit)"
            }
            lines.append(line + ".")
        }
        // The same forecast and answers Today's plan check-ins show, so her notes agree with them.
        if let f = NoopPlanCheckIn.forecast(NoopPlanCheckIn.targets) {
            lines.append("Forecast at the current rate: \(Int((f.share * 100).rounded()))% of the plan by its end, "
                         + "\(AgesFormat.plain(f.yearsOff)) of \(AgesFormat.plain(f.yearsFull)) years off.")
        }
        let did = NoopPlanCheckIn.lastWeek(now: now)
        if did.asked > 0 { lines.append("Daily move done on \(did.done) of the last \(did.asked) days they answered.") }
        return lines.joined(separator: "\n")
    }

    /// The one thing that moves the plan most today: the habit of the target furthest behind. Nil with no
    /// plan or every target reached.
    static func todayStep(now: Date = Date()) -> (name: String, habit: String)? {
        let targets = AgesTargets.shared
        let open = targets.all.compactMap { t -> (AgesTarget, AgesTargets.Reading)? in
            guard let r = targets.snapshot.first(where: { $0.key == t.key }), !r.reached else { return nil }
            return (t, r)
        }
        // Behind pace first, then the least far along.
        guard let (t, r) = open.min(by: { a, b in
            let aBehind = !(a.1.onPace ?? true), bBehind = !(b.1.onPace ?? true)
            return aBehind != bBehind ? aBehind : a.1.progress < b.1.progress
        }) else { return nil }
        let weeks = max(0, now.timeIntervalSince(t.setOn) / (7 * 86_400))
        guard let habit = AgesCoach.thisWeek(t.key, weeksIn: weeks, onPace: r.onPace ?? true).last else { return nil }
        return (r.name, habit)
    }

    /// "2 of 3 on pace", for the plan card's pill.
    static var paceLine: String? {
        let readings = AgesTargets.shared.snapshot.filter { r in AgesTargets.shared.all.contains { $0.key == r.key } }
        guard !readings.isEmpty else { return nil }
        let good = readings.filter { $0.reached || ($0.onPace ?? true) }.count
        return good == readings.count
            ? String(localized: "All \(readings.count) on pace this week")
            : String(localized: "\(good) of \(readings.count) on pace this week")
    }

    // MARK: Drafting and starting

    enum Pace: String { case easy, steady, hard }

    /// Draft a plan from this week's record: a pace's preset (or the weeks to reach a goal body age), less
    /// what the user dropped, plus what they asked to add. Kept as the draft; returned in words for her.
    static func suggest(pace: String?, goalAge: Double?, include: [String], exclude: [String]) -> String {
        guard let record, let inputs = record.currentInputs else {
            return "No plan can be drafted yet: Body age needs about three weeks of readings first. Say so plainly."
        }
        let factors = AgesData.factors(record)
        guard let base = VitalityEngine.compute(inputs)?.bodyAge else {
            return "No plan can be drafted yet: there is no body age estimate this week."
        }
        let chosen = Pace(rawValue: (pace ?? "steady").lowercased()) ?? .steady
        let spec: (factors: Int, weeks: Int) = switch chosen {
        case .easy: AgesPlan.easy.spec ?? (2, 8)
        case .steady: AgesPlan.steady.spec ?? (3, 12)
        case .hard: AgesPlan.hard.spec ?? (8, 16)
        }
        var weeks = spec.weeks
        var count = spec.factors
        var goalNote = ""
        if let goalAge {
            let found = AgesPlan.weeks(toward: goalAge, factors, inputs: inputs)
            weeks = found.weeks
            count = Int.max
            goalNote = found.reached ? "" : " A body age of \(AgesFormat.plain(goalAge)) is not reachable within a year at a realistic pace and within the user's own past best; this is the closest."
        }
        let candidates = AgesPlan.candidates(factors, inputs: inputs, weeks: weeks)
        guard !candidates.isEmpty else {
            return "Nothing to suggest right now: every factor is at the user's own best of the last year, or already where it adds nothing. Say so."
        }
        let drop = Set(exclude.map(key))
        let add = Set(include.map(key))
        let picked = candidates.enumerated().filter { i, m in
            (i < count || add.contains(m.factor.key)) && !drop.contains(m.factor.key)
        }.map(\.element)
        guard !picked.isEmpty else { return "Every change was left out, so there is no plan to draft. Ask what they want in it." }
        draft = picked
        let after = AgesPlan.age(picked, inputs: inputs) ?? base
        var lines = ["DRAFT PLAN (not started): \(weeks) weeks, body age \(AgesFormat.plain(base)) → about \(AgesFormat.plain(after)).\(goalNote)"]
        for m in picked {
            let perWeek = (m.to - m.from) / Double(max(weeks, 1))
            lines.append("- \(m.factor.name) [key \(m.factor.key)]: \(m.factor.spoken(m.from)) → \(m.factor.spoken(m.to)) "
                         + "(\(AgesPlan.weekly(m.factor, perWeek))), worth about \(AgesFormat.plain(m.years)) years. "
                         + "First habit: \(AgesCoach.habits(m.factor.key).first ?? "—")")
        }
        let left = candidates.filter { c in !picked.contains { $0.factor.key == c.factor.key } }
        if !left.isEmpty {
            lines.append("Also possible, left out: " + left.map { "\($0.factor.name) [key \($0.factor.key)]" }.joined(separator: ", ") + ".")
        }
        lines.append("Show this to the user in a few short lines and ask if they want to start it or change it. "
                     + "Changes the totals overlap, so do not add up the rows. Do NOT say it has started.")
        return lines.joined(separator: "\n")
    }

    /// Start the draft as the user's plan, replacing any running one. Only after they said yes to it.
    static func start(now: Date = Date()) -> String {
        guard !draft.isEmpty else {
            return "There is no drafted plan to start. Draft one first with suggest_get_younger_plan and show it."
        }
        for t in AgesTargets.shared.all { AgesTargets.shared.remove(t.key) }
        for m in draft {
            AgesTargets.shared.set(AgesTarget(key: m.factor.key, target: m.to, start: m.from, setOn: now), record: record)
        }
        let names = draft.map(\.factor.name).joined(separator: ", ")
        draft = []
        return "Started. The plan (\(names)) is now on Your ages, and Today checks in on it twice a day. Tell the user it has started and "
            + "name the one habit to begin with this week."
    }

    /// A factor named loosely ("sleep regularity", "Daily movement") to its key.
    private static func key(_ raw: String) -> String {
        let cleaned = raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if let record {
            if let hit = AgesData.factors(record).first(where: { $0.key == cleaned || $0.name.lowercased() == cleaned }) {
                return hit.key
            }
        }
        return cleaned
    }
}
