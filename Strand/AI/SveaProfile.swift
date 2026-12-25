import Foundation
import StrandAnalytics
import WhoopStore

// MARK: - What Svea knows about the wearer's patterns
//
// A few facts worked out from the wearer's own data on the phone, sent with every question so Svea can
// speak to this person rather than to an average one: when they usually sleep, the
// days they train, and how long their Charge takes to come back after a hard day. Each line names the
// grant it needs, so a reader shows only what was shared.

enum SveaProfile {
    struct Line: Equatable {
        let text: String
        let grants: Set<SveaDataGrant>
    }

    /// "Usually asleep by 23:20 and up at 07:05 (last three weeks)."
    static func routineLine(bedtime: Int, wake: Int, nights: Int) -> Line? {
        guard nights >= 7 else { return nil }
        return Line(text: "Usually asleep by \(clock(bedtime)) and up at \(clock(wake)) (\(nights) nights in the last three weeks).",
                    grants: [.sleep])
    }

    /// The weekdays with the most sessions in the last 90 days, each with 4 or more.
    static func trainingLine(_ workouts: [WorkoutRow], now: Date = Date(), calendar: Calendar = .current) -> Line? {
        let since = now.addingTimeInterval(-90 * 86_400)
        var byWeekday: [Int: Int] = [:]
        for w in workouts where Date(timeIntervalSince1970: TimeInterval(w.startTs)) >= since {
            byWeekday[calendar.component(.weekday, from: Date(timeIntervalSince1970: TimeInterval(w.startTs))), default: 0] += 1
        }
        let top = byWeekday.filter { $0.value >= 4 }.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.prefix(3)
        guard !top.isEmpty else { return nil }
        let names = top.map { "\(calendar.weekdaySymbols[$0.key - 1]) (\($0.value))" }
        return Line(text: "Trains most on \(names.joined(separator: ", ")) in the last 90 days.", grants: [.effort])
    }

    /// Days until Charge is back within 3 points of the wearer's usual after a hard day (top third of strain),
    /// from 5 or more hard days with Charge on the mornings after.
    /// Maintenance, the figure the calorie goal is built on, said with where it comes from so Svea answers
    /// "how much should I eat" with their own number and its certainty.
    /// Their fasting: the plan, the fast running now, and the last seven days. Logs, so the journal grant.
    static func fastingLine(goals: NutritionGoals, current: FastLog.State?, week: [FastLog.Past], now: Int) -> Line? {
        let planned = goals.fastingStyle != .none
        guard planned || current != nil || !week.isEmpty else { return nil }
        var parts: [String] = []
        switch goals.fastingStyle {
        case .window16: parts.append("Fasting plan \(goals.windowName) (\(goals.fastGoalHours) h fast; \(goals.fastRule == .clean ? "black coffee and the like keep it" : "any calories break it")).")
        case .fiveTwo: parts.append("Fasting plan 5:2 (two low days a week).")
        case .none: parts.append("No fasting plan set.")
        }
        if let current {
            let hours = Double(now - current.start) / 3600
            parts.append(String(format: "Fasting now for %.1f h, %@.", hours,
                                current.started ? "a fast they started" : "since their last food"))
        }
        if !week.isEmpty {
            let avg = week.map(\.hours).reduce(0, +) / Double(week.count)
            let met = week.filter { $0.hours >= Double(goals.fastGoalHours) }.count
            parts.append(String(format: "Last 7 days: %d fasts, average %.1f h, %d at the %d h goal.", week.count, avg, met, goals.fastGoalHours))
        }
        return Line(text: parts.joined(separator: " "), grants: [.journal])
    }

    /// One line a Sober counter: time free, slips, and the night changes past the wobble once a week of nights on both
    /// sides can tell. Sober is a sensitive topic, so every line needs the sensitive-topics grant; the night figures
    /// need sleep and vitals too.
    static func detoxLines(_ detoxes: [DetoxLog.State], days: [DailyMetric], now: Int) -> [Line] {
        detoxes.map { d in
            let started = Date(timeIntervalSince1970: TimeInterval(d.started)).formatted(.dateTime.day().month(.abbreviated).year())
            var text = "Sober: quit \(d.target.title.lowercased()) on \(started), \(d.days(now: now)) days free now"
            text += d.slips == 0 ? ", no slips that restarted the count." : ", \(d.slips) slip\(d.slips == 1 ? "" : "s") that restarted the count, longest stretch \(d.longest / 86_400) days."
            let c = DetoxLog.compare(days: days, start: Date(timeIntervalSince1970: TimeInterval(d.started)))
            guard c.ready else { return Line(text: text, grants: [.tender]) }
            let changes = c.visible.map { ch -> String in
                let a = abs(ch.delta)
                switch ch.metric {
                case .hrv: return "HRV \(Int((a / max(ch.before, 1) * 100).rounded()))% \(ch.delta > 0 ? "higher" : "lower")"
                case .restingHR: return "resting heart rate \(Int(a.rounded())) bpm \(ch.delta > 0 ? "higher" : "lower")"
                case .sleep: return "\(Int(a.rounded())) min \(ch.delta > 0 ? "more" : "less") sleep"
                case .recovery: return "recovery \(Int(a.rounded())) points \(ch.delta > 0 ? "higher" : "lower")"
                }
            }
            text += changes.isEmpty
                ? " Their nights look the same as the 30 days before (\(c.duringNights) nights)."
                : " Since quitting: " + changes.joined(separator: ", ") + " (\(c.duringNights) nights against the 30 days before)."
            return Line(text: text, grants: changes.isEmpty ? [.tender] : [.tender, .sleep, .vitals])
        }
    }

    static func maintenanceLine(_ e: MaintenanceModel.Estimate?) -> Line? {
        guard let e else { return nil }
        let basis: String
        switch (e.stage, e.start) {
        case (.starting, .strap): basis = "from their wearable's burn so far; food and weight have not measured it yet"
        case (.starting, .profile): basis = "a first guess from age, height and weight; not measured yet"
        case (.learning, _): basis = "moving from a first guess to their own food and weight (\(e.intakeDays) logged days, \(e.weighIns) weigh-ins)"
        case (.measured, _): basis = "measured from \(e.intakeDays) fully logged days and \(e.weighIns) weigh-ins over eight weeks"
        }
        var text = "Maintenance about \(Int(e.kcal.rounded())) kcal a day (likely \(Int(e.low.rounded()))–\(Int(e.high.rounded()))), \(basis). "
            + "Their calorie goal is built on it."
        if let ratio = e.wearableRatio, abs(ratio - 1) >= 0.03 {
            text += " Their wearable reads \(Int((abs(ratio - 1) * 100).rounded()))% \(ratio > 1 ? "low" : "high") against food and weight."
        }
        return Line(text: text, grants: [.body])
    }

    static func recoveryLine(days: [DailyMetric]) -> Line? {
        var strain: [String: Double] = [:], charge: [String: Double] = [:]
        for d in days {
            if let s = d.strain, s > 0 { strain[d.day] = s }
            if let c = d.recovery, c > 0 { charge[d.day] = c }
        }
        guard let split = PersonalInsights.topThird(strain), charge.count >= 20 else { return nil }
        let usual = split.control.compactMap { CorrelationEngine.shiftDay($0, by: 1).flatMap { charge[$0] } }
        guard usual.count >= 10 else { return nil }
        let baseline = usual.reduce(0, +) / Double(usual.count)
        var firstMorning: Double?
        for k in 1...3 {
            let after = split.with.compactMap { CorrelationEngine.shiftDay($0, by: k).flatMap { charge[$0] } }
            guard after.count >= 5 else { return nil }
            let mean = after.reduce(0, +) / Double(after.count)
            if k == 1 { firstMorning = mean }
            if mean >= baseline - 3 {
                let dip = Int(((firstMorning ?? mean) - baseline).rounded())
                let text = k == 1 && dip >= -3
                    ? "After a hard training day, Charge the next morning stays near usual (\(Int(baseline.rounded())); \(split.with.count) hard days)."
                    : "After a hard training day, Charge dips about \(abs(dip)) the next morning and is back to usual (\(Int(baseline.rounded()))) by day \(k) (\(split.with.count) hard days)."
                return Line(text: text, grants: [.effort, .vitals])
            }
        }
        return Line(text: "After a hard training day, Charge stays below usual (\(Int(baseline.rounded()))) for more than 3 days (\(split.with.count) hard days).",
                    grants: [.effort, .vitals])
    }

    static func clock(_ minute: Int) -> String {
        String(format: "%02d:%02d", ((minute % 1440) + 1440) % 1440 / 60, ((minute % 1440) + 1440) % 1440 % 60)
    }
}

extension AICoachEngine {
    /// The profile lines the wearer's grants allow, or "" when none.
    func profileBlock(grants: SveaDataGrants) async -> String {
        let routine = await repo.usualRoutine()
        let nights = await repo.allSleepSessions(days: 21).filter { $0.endTs - $0.startTs >= 3 * 3600 }.count
        let lines = ([
            SveaProfile.routineLine(bedtime: routine.bedtime, wake: routine.wake, nights: nights),
            SveaProfile.trainingLine(await repo.workoutRows(days: 90)),
            SveaProfile.recoveryLine(days: repo.days),
            SveaProfile.maintenanceLine(await NoopMaintenance.today(repo: repo, profile: ProfileStore.persistedUserProfile).estimate),
            await fastingProfileLine(),
            await jetLagProfileLine(),
        ].compactMap { $0 } + (grants.allows(.tender) && !SoberLock.shared.isOn
            ? SveaProfile.detoxLines(await repo.runningDetoxes(), days: repo.days, now: Int(Date().timeIntervalSince1970)) : []))
            .filter { grants.allowsAll($0.grants) }
        guard !lines.isEmpty else { return "" }
        return "ABOUT THEM (from their own data on this phone; speak to these patterns):\n"
            + lines.map { "• " + $0.text }.joined(separator: "\n")
    }

    /// A trip's jet lag plan, so Svea can explain it (never change it).
    /// The plan the wearer sees: the jet lag model's schedule, with the caffeine and illness it was built from.
    private func jetLagProfileLine() async -> SveaProfile.Line? {
        // No trip stored: nothing to say, and no reload (it would read the zone history and the reminders).
        guard UserDefaults.standard.object(forKey: JetLagTrips.storageKey) != nil else { return nil }
        let model = NoopJetLagModel.shared
        if model.schedule == nil { await model.reload(repo: repo) }
        guard let record = model.record, let schedule = model.schedule, JetLagTrips.isCurrent(schedule) else { return nil }
        let now = Date()
        let day = JetLagCoach.livingDay(schedule, at: now).map { schedule.days[$0] } ?? schedule.days.last
        let f = NoopJetLagText.formatter("HH:mm", zone: day?.zone ?? "")
        let items = (day?.items ?? []).map { i in
            "\(i.kind.rawValue) \(f.string(from: i.start))-\(f.string(from: i.end))\(i.inFlight ? " (on the plane)" : "")\(i.dark == true ? " (dark outside)" : "")"
        }.joined(separator: ", ")
        let meter = JetLagCoach.meter(schedule, at: now)
        let way = schedule.mode == .homeTime ? "short stay, kept on home time"
            : meter.map { "\($0.direction.rawValue), \(String(format: "%.1f", $0.legHours)) h" } ?? ""
        let d = NoopJetLagText.formatter("EEE d MMM", zone: meter?.onLocalZone ?? "")
        let text = "Jet lag plan to \(record.trip.destName) (\(way)): day \((day?.index ?? 0) + 1) of \(schedule.days.count)"
            + (meter.map { "; \(String(format: "%.1f", $0.toGo)) h still to go" } ?? "")
            + (meter?.onLocalBy.map { "; local time expected by \(d.string(from: $0))" } ?? "")
            + (meter?.reached == true ? "; on local time" : "")
            + ". Today: \(items). The plan comes from Aura's engine: explain it, never move an item or give medical advice."
        return SveaProfile.Line(text: text, grants: [.sleep])
    }

    private func fastingProfileLine() async -> SveaProfile.Line? {
        let goals = NutritionGoals.load()
        return SveaProfile.fastingLine(goals: goals, current: await repo.currentFast(rule: goals.fastRule),
                                       week: await repo.fastHistory(days: 7, rule: goals.fastRule),
                                       now: Int(Date().timeIntervalSince1970))
    }
}
