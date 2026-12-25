#if os(iOS)
import SwiftUI

// NoopPlanCheckIn — the Get younger plan's two daily check-ins in Today's stack: two hours
// after waking, today's one move; before bed, a look back with where this pace ends the plan. The words are
// Aura's own, so they work with Svea off; Svea is told the same forecast in her plan block.

enum NoopPlanCheckIn {
    enum Moment: String { case morning, evening }
    enum Kind: Equatable { case move, week, done, look }

    struct Card: Equatable {
        let id: String
        let moment: Moment
        let kind: Kind
        let title: String
        let message: String
        let decline: String
        let accept: String
    }

    /// One target as the forecast reads it.
    struct Target: Equatable {
        let progress: Double
        let weeksIn: Double
        let totalWeeks: Int?
        /// Years off the body age when it is reached.
        let worth: Double
    }

    /// Where the plan ends if this pace holds.
    struct Forecast: Equatable {
        /// Share of the plan reached by its end, 0...1.
        let share: Double
        let yearsOff: Double
        let yearsFull: Double
    }

    /// The morning card comes this long after waking.
    static let afterWaking: TimeInterval = 2 * 3600

    private static let answeredKey = "noop.plan.check.answered"   // "yyyy-MM-dd|morning,evening"
    private static let weekKey = "noop.plan.check.week"           // the last plan week reviewed
    private static let doneKey = "noop.plan.check.doneTold"       // setOn of the plan told as reached
    private static let didKey = "noop.plan.check.did.v1"          // [day: did today's move]

    // MARK: Pure

    /// Where each target ends at its own rate so far, weighted by what it is worth. Nil in week 1: one week
    /// of rate says too little.
    static func forecast(_ targets: [Target]) -> Forecast? {
        guard let weeks = targets.map(\.weeksIn).max(), weeks >= 1, !targets.isEmpty else { return nil }
        let full = targets.map(\.worth).reduce(0, +)
        var off = 0.0, share = 0.0
        for t in targets {
            let end: Double
            if t.progress >= 1 { end = 1 }
            else if let total = t.totalWeeks, t.weeksIn > 0 { end = min(1, max(0, t.progress / t.weeksIn * Double(total))) }
            else { end = t.progress }
            off += t.worth * end
            share += full > 0 ? end * t.worth / full : end / Double(targets.count)
        }
        return Forecast(share: min(1, share), yearsOff: off, yearsFull: full)
    }

    /// "At this rate you finish at 40% of the plan: about 0.8 of 2.1 years off."
    static func forecastLine(_ f: Forecast?) -> String {
        guard let f else { return String(localized: "Aura forecasts where the plan ends from week 2.") }
        let pct = Int((f.share * 100).rounded())
        if pct >= 100 { return String(localized: "At this rate you reach the whole plan in time.") }
        if f.yearsFull > 0.05 {
            return String(localized: "At this rate you finish at \(pct)% of the plan: about \(AgesFormat.plain(f.yearsOff)) of \(AgesFormat.plain(f.yearsFull)) years off.")
        }
        return String(localized: "At this rate you finish at \(pct)% of the plan.")
    }

    /// The morning card is due from two hours after waking until the evening one takes over.
    static func morningDue(now: Date, wokeAt: Date?, bedtimeMinute: Int, calendar: Calendar) -> Bool {
        guard !NoopMaintenanceNudges.eveningDue(now: now, bedtimeMinute: bedtimeMinute, calendar: calendar) else { return false }
        if let wokeAt, calendar.isDate(wokeAt, inSameDayAs: now) || now.timeIntervalSince(wokeAt) < 12 * 3600 {
            return now.timeIntervalSince(wokeAt) >= afterWaking
        }
        // No night seen today: from 10 am.
        return (calendar.dateComponents([.hour], from: now).hour ?? 0) >= 10
    }

    // MARK: Stored answers

    static func answered(_ moment: Moment, now: Date = Date()) -> Bool {
        let parts = (UserDefaults.standard.string(forKey: answeredKey) ?? "").split(separator: "|").map(String.init)
        return parts.count == 2 && parts[0] == Repository.localDayKey(now) && parts[1].split(separator: ",").contains { $0 == moment.rawValue }
    }

    @MainActor static func answer(_ card: Card, did: Bool? = nil, now: Date = Date()) {
        let d = UserDefaults.standard
        let day = Repository.localDayKey(now)
        var done = Set<String>()
        let parts = (d.string(forKey: answeredKey) ?? "").split(separator: "|").map(String.init)
        if parts.count == 2, parts[0] == day { done = Set(parts[1].split(separator: ",").map(String.init)) }
        done.insert(card.moment.rawValue)
        d.set(day + "|" + done.sorted().joined(separator: ","), forKey: answeredKey)
        if card.kind == .week { d.set(week(now: now), forKey: weekKey) }
        if card.kind == .done, let setOn = AgesTargets.shared.all.map(\.setOn).max() {
            d.set(setOn.timeIntervalSince1970, forKey: doneKey)
        }
        if let did {
            var all = (d.dictionary(forKey: didKey) as? [String: Bool]) ?? [:]
            all[day] = did
            for old in all.keys.sorted().dropLast(28) { all[old] = nil }
            d.set(all, forKey: didKey)
        }
    }

    /// Days the move was done, of the days asked, in the last week.
    static func lastWeek(now: Date = Date()) -> (done: Int, asked: Int) {
        let all = (UserDefaults.standard.dictionary(forKey: didKey) as? [String: Bool]) ?? [:]
        let from = Repository.localDayKey(now.addingTimeInterval(-6 * 86_400))
        let week = all.filter { $0.key >= from }
        return (week.values.filter { $0 }.count, week.count)
    }

    // MARK: Reading the plan

    @MainActor static var targets: [Target] {
        let store = AgesTargets.shared
        return store.all.compactMap { t in
            store.snapshot.first { $0.key == t.key }.map { r in
                Target(progress: r.progress, weeksIn: max(0, Date().timeIntervalSince(t.setOn) / (7 * 86_400)),
                       totalWeeks: AgesPace.weeks(t.key, from: t.start, to: t.target), worth: r.worth)
            }
        }
    }

    /// The plan's week, 1 on the first.
    @MainActor static func week(now: Date = Date()) -> Int {
        Int((AgesTargets.shared.all.map { max(0, now.timeIntervalSince($0.setOn) / (7 * 86_400)) }.max() ?? 0).rounded(.down)) + 1
    }

    /// The plan's length in weeks, when every target's pace is known.
    @MainActor static var totalWeeks: Int? {
        let all = targets.map(\.totalWeeks)
        guard !all.isEmpty, !all.contains(nil) else { return nil }
        return all.compactMap { $0 }.max()
    }

    /// The card due now, or nil.
    @MainActor static func due(now: Date, wokeAt: Date?, bedtimeMinute: Int, calendar: Calendar = .current) -> Card? {
        let store = AgesTargets.shared
        let readings = store.snapshot.filter { r in store.all.contains { $0.key == r.key } }
        guard !store.all.isEmpty, !readings.isEmpty else { return nil }
        let day = Repository.localDayKey(now)
        if NoopMaintenanceNudges.eveningDue(now: now, bedtimeMinute: bedtimeMinute, calendar: calendar) {
            return answered(.evening, now: now) ? nil : card(.evening, day: day, readings: readings, now: now)
        }
        guard !answered(.morning, now: now),
              morningDue(now: now, wokeAt: wokeAt, bedtimeMinute: bedtimeMinute, calendar: calendar) else { return nil }
        return card(.morning, day: day, readings: readings, now: now)
    }

    @MainActor private static func card(_ moment: Moment, day: String, readings: [AgesTargets.Reading], now: Date) -> Card? {
        let store = AgesTargets.shared
        let week = week(now: now)
        let move = SveaAgesPlan.todayStep(now: now)
        let good = readings.filter { $0.reached || ($0.onPace ?? true) }.count

        if readings.allSatisfy(\.reached) {
            // Told once per plan; after that the plan is quiet until new targets are set.
            guard moment == .morning, let setOn = store.all.map(\.setOn).max(),
                  UserDefaults.standard.double(forKey: doneKey) != setOn.timeIntervalSince1970 else { return nil }
            let years = readings.map(\.worth).reduce(0, +)
            return Card(id: "plan-done-\(day)", moment: .morning, kind: .done, title: String(localized: "Plan reached"),
                        message: String(localized: "All \(readings.count) targets reached: about \(AgesFormat.plain(years)) years off your body age. Set the next ones when you're ready."),
                        decline: String(localized: "Later"), accept: String(localized: "New targets"))
        }
        guard let move else { return nil }

        switch moment {
        case .morning:
            if week >= 2, UserDefaults.standard.integer(forKey: weekKey) < week {
                let title = totalWeeks.map { String(localized: "Week \(week) of \($0)") } ?? String(localized: "Week \(week)")
                return Card(id: "plan-week-\(week)", moment: .morning, kind: .week, title: title,
                            message: String(localized: "Last week \(good) of \(readings.count) targets were on pace. This week: \(move.habit)"),
                            decline: String(localized: "Open plan"), accept: String(localized: "Got it"))
            }
            return Card(id: "plan-morning-\(day)", moment: .morning, kind: .move, title: String(localized: "Today's move"),
                        message: move.habit,
                        decline: String(localized: "Open plan"), accept: String(localized: "Got it"))
        case .evening:
            let did = lastWeek(now: now)
            // Week 1 has no forecast yet: the move itself, to look back on.
            let f = forecast(targets)
            var message = f == nil ? String(localized: "Today's move: \(move.habit)") : forecastLine(f)
            if did.asked >= 3 { message += " " + String(localized: "Moves done \(did.done) of the last \(did.asked) days.") }
            return Card(id: "plan-evening-\(day)", moment: .evening, kind: .look,
                        title: String(localized: "Did today's move happen?"),
                        message: message, decline: String(localized: "Not today"), accept: String(localized: "I did it"))
        }
    }
}

/// One plan check-in, in the stack's card shape. A tap on the card opens the plan.
struct NoopPlanCheckInCard: View {
    let card: NoopPlanCheckIn.Card
    let openPlan: () -> Void
    let onDone: () -> Void

    var body: some View {
        NoopNoticeCard(tint: NoopHTMLColor.green, eyebrow: String(localized: "Your plan \u{00B7} Week \(NoopPlanCheckIn.week())"), title: card.title, message: card.message,
                       decline: card.decline, accept: card.accept,
                       onDecline: {
                           NoopHaptics.play(card.kind == .look ? .cancel : .tick)
                           NoopPlanCheckIn.answer(card, did: card.kind == .look ? false : nil)
                           // "Open plan" and "Later" read the same way: the morning is seen.
                           if card.kind == .move || card.kind == .week { openPlan() }
                           onDone()
                       },
                       onAccept: {
                           NoopHaptics.play(.save)
                           NoopPlanCheckIn.answer(card, did: card.kind == .look ? true : nil)
                           if card.kind == .done { openPlan() }
                           onDone()
                       },
                       onOpen: openPlan, card: .planCheckIn(symbol: symbol)) {
            Image(systemName: symbol).font(.system(size: 14, weight: .semibold))
        }
    }

    /// What the card asks about, not the time of day: a moon over the move question read as sleep.
    private var symbol: String { card.kind == .week ? "calendar" : card.kind == .done ? "flag.checkered" : "figure.run" }
}
#endif
