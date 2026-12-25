#if os(iOS)
import StrandAnalytics
import StrandDesign
import SwiftUI
import WhoopStore

/// The day's own moments as cards in Today's stack (Today cards step 4, the later ones): water behind pace, the last
/// good time for caffeine, before and after a workout, the evening log and the wind-down. Each is nil unless it has
/// something to say now, and nil for a feature the wearer turned off or never uses. They share the stack's rules with
/// the supplement, weigh-in and alarm cards: at most three at once, a put-away counts (`NoopHabitClock`).
struct NoopDayCards: Equatable {
    typealias Key = NoopTimedCards.Card

    struct Water: Equatable {
        let behindMl: Int
        let drankMl: Double
        let needMl: Double
        let glassMl: Int
        let closes: Date
    }

    struct Upcoming: Equatable {
        /// The planned routine; nil when the time is the wearer's usual one.
        let name: String?
        let at: Date
    }

    var water: Water?
    /// The last good time for caffeine.
    var caffeine: Date?
    var before: Upcoming?
    var after: WorkoutRow?
    var evening: DayCardTiming.Window?
    var windDown: EveningPlan.LightsOut?
    /// The soonest one of these opens or closes later, so Today reads them again then.
    var edge: Date?

    /// The wind-down starts an hour before lights out and says "time for bed" for an hour after.
    private static let windDownLead: TimeInterval = 3600
    private static let windDownAfter: TimeInterval = 3600

    /// Each card's time, for the stack's choice of three. Water waits all day, so it gives way to the others.
    var due: [(id: String, window: DayCardTiming.Window)] {
        func at(_ time: Date, until end: Date) -> DayCardTiming.Window { .init(at: time, from: time, to: end) }
        var out: [(id: String, window: DayCardTiming.Window)] = []
        if let after {
            let end = Date(timeIntervalSince1970: TimeInterval(after.endTs))
            out.append((Key.workoutAfter.rawValue, at(end, until: end.addingTimeInterval(DayCardRules.afterWorkout))))
        }
        if let caffeine { out.append((Key.caffeine.rawValue, at(caffeine, until: caffeine))) }
        if let before { out.append((Key.workoutBefore.rawValue, at(before.at, until: before.at))) }
        if let evening { out.append((Key.evening.rawValue, evening)) }
        if let windDown { out.append((Key.windDown.rawValue, at(windDown.at, until: windDown.at.addingTimeInterval(Self.windDownAfter)))) }
        if let water { out.append((Key.water.rawValue, at(water.closes, until: .distantFuture))) }
        return out
    }

    /// What the last two weeks' log says for the caffeine and evening cards: whether a cup was logged, and when answers
    /// were given by hand.
    @MainActor static func log(repo: Repository, now: Date = Date()) async -> (caffeine: Bool, evenings: [Date]) {
        let oldest = Repository.localDayKey(now.addingTimeInterval(-TimeInterval(NoopHabitClock.lookbackDays * 86_400)))
        let rows = await repo.logEntries(from: oldest, to: Repository.localDayKey(now))
        // Answers, not the taps that log a coffee or a supplement stack.
        let stacked = Set(NoopStacksStore.shared.items.map(\.item))
        let answers = rows.filter { row in
            row.id.hasPrefix("j-") && !LogBook.isFilled(row)
                && ![LogBook.Source.migration, .auto, .health].map(\.rawValue).contains(row.source)
                && !stacked.contains(row.item) && LogCatalog.item(id: row.item)?.group != .supplements
        }
        return (rows.contains { LogCatalog.caffeineItems.contains($0.item) && $0.answer != false },
                answers.map { Date(timeIntervalSince1970: TimeInterval($0.createdAt)) })
    }

    /// `running`: a session is on now, so neither workout card has a say. `lightsOut`: tonight's, nil until the day is read.
    @MainActor static func load(repo: Repository, person: DayCardTiming.Person, sex: String, lightsOut: EveningPlan.LightsOut?,
                                running: Bool) async -> NoopDayCards {
        let now = person.now, cal = Calendar.current
        var cards = NoopDayCards()
        var edges: [Date] = []
        /// The minutes the card comes later today; nil when it is off, skips today, or was answered before midnight.
        func shift(_ key: Key) -> Int? {
            guard NoopTimedCards.shared.isOn(key), !NoopHabitClock.handledBeforeMidnight(key.rawValue, now: now) else { return nil }
            return NoopHabitClock.shift(key.rawValue, now: now)
        }
        /// Whether `now` is inside; what is still to come wakes Today again.
        func isOpen(_ from: Date, _ to: Date) -> Bool {
            edges += [from, to]
            return now >= from && now < to
        }

        if let shift = shift(.windDown), let lightsOut,
           isOpen(lightsOut.at.addingTimeInterval(TimeInterval(shift * 60) - windDownLead), lightsOut.at.addingTimeInterval(windDownAfter)) {
            cards.windDown = lightsOut
        }

        let caffeineShift = shift(.caffeine), eveningShift = shift(.evening)
        // Read on a day the evening card skips too: answered by hand, it comes as usual again.
        if caffeineShift != nil || eveningShift != nil || NoopHabitClock.putAways(Key.evening.rawValue).count > 0 {
            let log = await log(repo: repo, now: now)
            if DayCardTiming.isLogged(log.evenings, person: person) { NoopHabitClock.done(Key.evening.rawValue, now: now) }
            if let caffeineShift, let w = DayCardTiming.caffeine(logged: log.caffeine, lead: LogTimeline.lateCaffeineLead,
                                                                person: person, shift: caffeineShift), isOpen(w.from, w.to) {
                cards.caffeine = w.to
            }
            if let eveningShift, let w = DayCardTiming.evening(answered: log.evenings, boost: NoopHabitClock.boost(Key.evening.rawValue),
                                                               person: person, shift: eveningShift), isOpen(w.from, w.to) {
                cards.evening = w
            }
        }

        let beforeShift = shift(.workoutBefore), afterShift = shift(.workoutAfter)
        if !running, beforeShift != nil || afterShift != nil || NoopHabitClock.putAways(Key.workoutBefore.rawValue).count > 0 {
            // Start and end only: no heart rate is read (`reconcileHrCap: 0`).
            let sessions = await repo.workoutRows(days: NoopHabitClock.lookbackDays + 1, reconcileHrCap: 0)
                .filter { WorkoutSource.classify($0.source) != .detected }
            let starts = sessions.map { Date(timeIntervalSince1970: TimeInterval($0.startTs)) }
            if starts.contains(where: person.isToday) { NoopHabitClock.done(Key.workoutBefore.rawValue, now: now) }
            if let shift = beforeShift, !starts.contains(where: { cal.isDate($0, inSameDayAs: now) }) {
                let plans = (NoopFitnessSettings.live?.plans(on: now) ?? []).filter { $0.includesTime != false }
                var next: (upcoming: Upcoming, opens: Date)?
                if let plan = DayCardRules.nextPlan(plans.map(\.date), now: now) {
                    next = (Upcoming(name: plans[plan.index].routineName, at: plans[plan.index].date), plan.opens)
                } else if plans.isEmpty, let at = DayCardTiming.training(starts, person: person) {
                    next = (Upcoming(name: nil, at: at), at.addingTimeInterval(-DayCardRules.beforeWorkout))
                }
                if let next, isOpen(next.opens.addingTimeInterval(TimeInterval(shift * 60)), next.upcoming.at) { cards.before = next.upcoming }
            }
            // Svea's own note about this workout says it already.
            if afterShift != nil, let last = sessions.max(by: { $0.endTs < $1.endTs }), last.endTs - last.startTs >= 600,
               !SveaTodayNotes.shared.has("workout.\(last.startTs)") {
                let end = Date(timeIntervalSince1970: TimeInterval(last.endTs))
                if DayCardRules.justFinished(end: end, now: now) {
                    // Again with its heart rate, which the card shows.
                    cards.after = await repo.workoutRows(days: 1).first { $0.startTs == last.startTs && $0.source == last.source } ?? last
                    edges.append(end.addingTimeInterval(DayCardRules.afterWorkout))
                }
            }
        }

        if NoopHydration.on, shift(.water) != nil, WaterReminders.loggedRecently(repo: repo, now: now) {
            let day = await repo.hydrationDay(sex: sex, now: now)
            let start = NoopCycleDay.dayStart(for: now)
            let opens = start.addingTimeInterval(day.window.start * 3600), closes = start.addingTimeInterval(day.window.end * 3600)
            let behind = day.status(at: now).deficitML
            // Put away today, then caught up on: that was the point.
            if behind <= Double(day.glassMl), NoopHabitClock.putAways(Key.water.rawValue).last == person.day {
                NoopHabitClock.done(Key.water.rawValue, now: now)
            }
            if isOpen(opens, closes) {
                if behind > Double(day.glassMl) {
                    cards.water = Water(behindMl: Int((behind / 10).rounded()) * 10, drankMl: day.totalMl,
                                        needMl: Double(day.need.totalML), glassMl: day.glassMl, closes: closes)
                } else {
                    edges.append(WaterLiveActivityController.state(day: day, now: now).behindAt)
                }
            }
        }
        cards.edge = edges.filter { $0 > now }.min()
        return cards
    }
}

// MARK: - The cards

/// The strain so far against today's target, for the two workout cards; nil until recovery is scored.
private func noopStrainLine(_ rings: NoopRingValues) -> String? {
    guard let strain = rings.strain, let target = rings.strainTarget else { return nil }
    let low = noopStrainShort(target.lowerBound * 100), high = noopStrainShort(target.upperBound * 100)
    return String(localized: "Your strain is \(noopStrainShort(strain)) so far, and today's target is \(low)–\(high).")
}

struct NoopWaterPaceCard: View {
    let water: NoopDayCards.Water
    let onOpen: () -> Void
    let onLater: () -> Void

    var body: some View {
        NoopNoticeCard(tint: NoopIntakeTone.water, title: String(localized: "Your water is \(water.behindMl) ml behind"),
                       message: message,
                       decline: "Not now", accept: "Open water",
                       onDecline: { NoopHaptics.play(.cancel); onLater() }, onAccept: onOpen, onOpen: onOpen,
                       card: .waterPace(fraction: water.drankMl / max(1, water.needMl), drank: String(localized: "\(Self.litres(water.drankMl)) L"))) {
            Image(systemName: "drop.fill")
        }
    }

    private var message: String {
        let drank = Self.litres(water.drankMl), need = Self.litres(water.needMl)
        // One glass is only the whole answer when about one is missing.
        return Double(water.behindMl) < 1.5 * Double(water.glassMl)
            ? String(localized: "\(drank) of \(need) L so far. A glass now puts you back on pace.")
            : String(localized: "\(drank) of \(need) L so far. Catch up a glass at a time, over the next hours.")
    }

    private static func litres(_ ml: Double) -> String { (ml / 1000).formatted(.number.precision(.fractionLength(1))) }
}

struct NoopCaffeineCutoffCard: View {
    let last: Date
    let onOpen: () -> Void
    let onLater: () -> Void

    var body: some View {
        let time = AppClock.hourMinute(last)
        NoopNoticeCard(tint: NoopIntakeTone.caffeine, title: String(localized: "Last caffeine by \(time)"),
                       message: TonightBed.byAlarm() != nil
                           ? String(localized: "That is eight hours before tonight's bedtime. A later cup can still be working when you lie down.")
                           : String(localized: "That is eight hours before your usual bedtime. A later cup can still be working when you lie down."),
                       decline: "Not now", accept: "See your caffeine",
                       onDecline: { NoopHaptics.play(.cancel); onLater() }, onAccept: onOpen, onOpen: onOpen,
                       card: .caffeineCutoff(time)) {
            Image(systemName: "cup.and.saucer.fill")
        }
    }
}

struct NoopWorkoutSoonCard: View {
    let next: NoopDayCards.Upcoming
    let rings: NoopRingValues
    let onOpen: () -> Void
    let onLater: () -> Void

    var body: some View {
        let time = AppClock.hourMinute(next.at)
        NoopNoticeCard(tint: NoopHTMLColor.volt,
                       title: next.name.map { String(localized: "\($0) at \(time)") } ?? String(localized: "You usually train about \(time)"),
                       message: noopStrainLine(rings) ?? String(localized: "Your routines and sports are one tap away."),
                       decline: "Not now", accept: "Open Fitness",
                       onDecline: { NoopHaptics.play(.cancel); onLater() }, onAccept: onOpen, onOpen: onOpen,
                       card: .workoutSoon(symbol: NoopFitnessCardioLive.symbol(for: NoopSportIcon.strength), start: time)) {
            Image(systemName: "figure.run")
        }
    }
}

struct NoopWorkoutDoneCard: View {
    let row: WorkoutRow
    let rings: NoopRingValues
    let onOpen: () -> Void
    let onLater: () -> Void

    var body: some View {
        let minutes = NoopDurationText.short(minutes: max(1, (row.endTs - row.startTs) / 60))
        NoopNoticeCard(tint: NoopHTMLColor.volt, title: String(localized: "\(WorkoutSource.displaySport(row.sport)) done, \(minutes)"),
                       message: noopStrainLine(rings) ?? String(localized: "See your heart rate and zones while it is fresh."),
                       decline: "Not now", accept: "See the session",
                       onDecline: { NoopHaptics.play(.cancel); onLater() }, onAccept: onOpen, onOpen: onOpen,
                       card: .activity(row, sport: row.sport)) {
            NoopSportIcon(sport: row.sport, size: 11, color: NoopHTMLColor.voltInk)
        }
    }
}

struct NoopEveningLogCard: View {
    let onOpen: () -> Void
    let onLater: () -> Void

    var body: some View {
        NoopNoticeCard(tint: NoopHTMLColor.night, title: String(localized: "Log your day"),
                       message: String(localized: "Nothing answered yet this evening. A few taps, and Aura can compare today with your night."),
                       decline: "Not now", accept: "Open journal",
                       onDecline: { NoopHaptics.play(.cancel); onLater() }, onAccept: onOpen, onOpen: onOpen, card: .eveningLog) {
            Image(systemName: "square.and.pencil")
        }
    }
}

/// The last hour before lights out: how long is left, by the minute, then a calm "time for bed".
/// The light: an expert consensus asks for no more than 10 lux of melanopic light at the eye from three hours before
/// bed (Brown et al. 2022, PLOS Biology 20(3): e3001571). Nobody at home measures that, so the card says dim.
struct NoopWindDownCard: View {
    let lightsOut: EveningPlan.LightsOut
    let onOpen: () -> Void
    let onLater: () -> Void

    var body: some View {
        NoopSectionClock(.everyMinute) { ctx in
            let time = AppClock.hourMinute(lightsOut.at)
            let left: Int? = if case .left(let minutes)? = EveningPlan.countdown(to: lightsOut.at, now: ctx.date) { minutes } else { nil }
            NoopNoticeCard(tint: NoopHTMLColor.night, title: title(left),
                           message: left == nil ? String(localized: "The day is done. A few slow breaths, and put the phone away.")
                               : lightsOut.lights ? String(localized: "Lights out by \(time) gives you the sleep you need. Slow breathing is a calm way to get there.") + " " + dim
                               : String(localized: "Asleep by \(time) gives you the sleep you need. Slow breathing is a calm way to get there.") + " " + dim,
                           decline: "Not now", accept: "Breathe",
                           onDecline: { NoopHaptics.play(.cancel); onLater() }, onAccept: onOpen, onOpen: onOpen, card: .windDown) {
                Image(systemName: "moon.fill")
            }
        }
    }

    private var dim: String { String(localized: "Dim the lights too: bright light late in the evening keeps the body in day mode.") }

    private func title(_ left: Int?) -> String {
        guard let left else { return String(localized: "Time for bed") }
        let time = NoopDurationText.short(minutes: left)
        return lightsOut.lights ? String(localized: "Lights out in \(time)") : String(localized: "Bedtime in \(time)")
    }
}
#endif
