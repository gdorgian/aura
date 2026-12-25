#if os(iOS)
import SwiftUI
import WhoopStore
import StrandAnalytics

// NoopMaintenanceNudges and NoopWeighInReminder — the three moments Today asks for what keeps Maintenance honest, each a card in
// the stack and each only when it helps: in the evening, whether the day's food is all logged; after
// waking, a weigh-in when the trend is short of them this week; and when maintenance has moved, by how much
// and why, since the calorie goal moves with it.

struct NoopMaintenanceNudges: Equatable {
    struct Moved: Equatable {
        let from: Double
        let to: Double
    }

    /// Today's kcal so far, when the evening question is due.
    var fullDayKcal: Double?
    /// That day's calorie goal, when one was kept.
    var fullDayGoal: Double?
    /// The day the evening question is about.
    var fullDay: String?
    var moved: Moved?

    private static let fullDaySkipKey = "noop.nudge.fullDay.skipped"
    /// The maintenance last told, "kcal|unix seconds".
    private static let toldKey = "noop.maintenance.told"

    /// The question comes from 90 minutes before the usual bedtime, never before 5 pm.
    static let beforeBedMinutes = 90
    /// Maintenance must move this far, a week or more after it was last told, to be told again.
    static let movedKcal = 100.0

    @MainActor static func load(repo: Repository, profile: ProfileStore, now: Date = Date()) async -> NoopMaintenanceNudges {
        var out = NoopMaintenanceNudges()
        #if DEBUG
        // `--noop-nudges`: all three cards, for checking their look without the data that makes them due.
        if CommandLine.arguments.contains("--noop-nudges") {
            return NoopMaintenanceNudges(fullDayKcal: 1_840, fullDayGoal: 2_300, fullDay: "debug-day",
                                         moved: Moved(from: 2_290, to: 2_410))
        }
        #endif
        let cal = Calendar.current
        let defaults = UserDefaults.standard

        // Evening: is today's food all logged?
        let day = NoopCycleDay.today(repo, now: now)
        let food = await repo.foodDay(day)
        let marks = (try? await repo.storeHandle()?.foodDayMarks(deviceId: LogBook.deviceId, from: day, to: day)) ?? [:]
        if !food.foods.isEmpty, marks[day] == nil, defaults.string(forKey: fullDaySkipKey) != day,
           eveningDue(now: now, bedtimeMinute: await repo.eveningBedtime(), calendar: cal) {
            out.fullDay = day
            out.fullDayKcal = food.total.kcal
            out.fullDayGoal = CalorieGoalHistory.goal(on: day)
        }

        // Maintenance moved: told once it is measured, then again after each real move.
        if let e = await NoopMaintenance.today(repo: repo, profile: NutritionNow.person(profile)).estimate, e.stage != .starting {
            let told = (defaults.string(forKey: toldKey) ?? "").split(separator: "|").compactMap { Double($0) }
            if told.count == 2 {
                if abs(e.kcal - told[0]) >= movedKcal, now.timeIntervalSince1970 - told[1] >= 6 * 86_400 {
                    out.moved = Moved(from: told[0], to: e.kcal)
                }
            } else {
                tell(e.kcal, now: now)
            }
        }
        return out
    }

    static func eveningDue(now: Date, bedtimeMinute: Int, calendar: Calendar) -> Bool {
        let parts = calendar.dateComponents([.hour, .minute], from: now)
        var minute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        var bed = bedtimeMinute
        // A bedtime after midnight belongs to the evening before it; so does the small hour now.
        if bed < 5 * 60 { bed += 24 * 60 }
        if minute < 5 * 60 { minute += 24 * 60 }
        return minute >= 17 * 60 && minute >= bed - beforeBedMinutes
    }

    static func skipFullDay(_ day: String) { UserDefaults.standard.set(day, forKey: fullDaySkipKey) }
    static func tell(_ kcal: Double, now: Date = Date()) {
        UserDefaults.standard.set("\(kcal.rounded())|\(now.timeIntervalSince1970.rounded())", forKey: toldKey)
    }
}

/// The weigh-in after waking, or at the wearer's own time (`DayCardTiming.weighIn`). It leaves once today has a weight,
/// from Aura, the scale or Apple Health.
enum NoopWeighInReminder {
    static let card = NoopTimedCards.Card.weighIn.rawValue
    /// Where the card is being answered: the folded stack and the overview draw it at once.
    enum Place { case stack, overview }

    private static let skipKey = "noop.nudge.weighIn.skipped"

    /// `edge`: when the card next comes or goes, so Today reads its cards again then.
    @MainActor static func due(repo: Repository, person: DayCardTiming.Person) async -> (due: DayCardTiming.Window?, edge: Date?) {
        let now = person.now
        #if DEBUG
        if CommandLine.arguments.contains("--noop-nudges") {
            return (.init(at: now, from: now, to: now.addingTimeInterval(3600)), nil)
        }
        #endif
        guard NoopTimedCards.shared.isOn(.weighIn), !NoopHabitClock.handledBeforeMidnight(card, now: now),
              UserDefaults.standard.string(forKey: skipKey) != Repository.localDayKey(now),
              let shift = NoopHabitClock.shift(card, now: now),
              let window = await window(repo: repo, person: person, shift: shift, onlyOpen: true) else { return (nil, nil) }
        return (window.isOpen(now) ? window : nil, window.edge(after: now))
    }

    /// Its time today; nil for someone who never weighs in and has no scale, and once it is done. `onlyOpen`: Apple
    /// Health's weights are read only while the window is open.
    @MainActor static func window(repo: Repository, person: DayCardTiming.Person, shift: Int = 0,
                                  onlyOpen: Bool = false) async -> DayCardTiming.Window? {
        guard let store = await repo.storeHandle() else { return nil }
        let logged = ((try? await store.bodyMeasurements(deviceId: repo.deviceId)) ?? []).filter { $0.kind == .weight }
        let workouts = await NoopHabitClock.workoutDays(repo: repo, now: person.now)
        // Only weigh-ins logged in Aura carry their time; Apple Health's and Hevy's come in by day.
        func window(_ all: [BodyMeasurementRow], hasScale: Bool) -> DayCardTiming.Window? {
            DayCardTiming.weighIn(timed: timed(logged), boost: NoopHabitClock.boost(card),
                                  all: all.map { Date(timeIntervalSince1970: TimeInterval($0.ts)) }, hasScale: hasScale,
                                  person: person, workouts: workouts, shift: shift)
        }
        if onlyOpen {
            guard let own = window(logged, hasScale: true) else { return nil }
            guard own.isOpen(person.now) else { return own }
        }
        let all = await NoopFitnessBodyScreen.mergingHealth(logged, store: store).filter { $0.kind == .weight }
        return window(all, hasScale: UserDefaults.standard.bool(forKey: NoopScaleSettings.enabledKey))
    }

    /// The times of the weigh-ins that have one. Hevy's rows carry only a date (stored at noon), so they count as
    /// that day's weigh-in but do not teach the time of day.
    static func timed(_ rows: [BodyMeasurementRow]) -> [Date] {
        rows.filter { $0.kind == .weight && !$0.id.hasPrefix("hevy-") }.map { Date(timeIntervalSince1970: TimeInterval($0.ts)) }
    }

    static func skip(now: Date = Date()) {
        UserDefaults.standard.set(Repository.localDayKey(now), forKey: skipKey)
        NoopHabitClock.putAway(card, now: now)
    }
}

/// Evening: one tap says today's food is all there.
struct NoopFullDayCard: View {
    let kcal: Double
    let goal: Double?
    let onAnswer: (Bool) -> Void

    var body: some View {
        NoopNoticeCard(tint: NoopIntakeTone.food, eyebrow: "Maintenance", title: "Logged everything you ate today?",
                       message: String(localized: "Your log says \(Int(kcal.rounded()).formatted()) kcal. Full days are how Aura measures what keeps your weight steady."),
                       decline: "Not quite", accept: "Yes, all of it",
                       onDecline: {
                           NoopHaptics.play(.cancel)
                           onAnswer(false)
                       },
                       onAccept: {
                           NoopHaptics.play(.save)
                           onAnswer(true)
                       },
                       card: .foodLogged(kcal: kcal, goal: goal)) {
            Image(systemName: "fork.knife").font(.system(size: 15, weight: .semibold))
        }
    }
}

/// After waking: the weigh-in. With a scale, a tap opens it already listening; without one, or by choice, the weight is
/// typed right on the card. A jump Aura can explain is marked as water.
struct NoopWeighInCard: View {
    /// The weigh-in comes at the wearer's own time, so its words name no morning.
    var learned = false
    /// Which copy of the card shows its field; Today keeps it, so the card stays while a weight is typed.
    @Binding var typing: NoopWeighInReminder.Place?
    /// Opens the scale's screen, which Today shows: the card may leave under it.
    let onMeasure: (NoopWeighInReminder.Place) -> Void
    let onDone: () -> Void

    @Environment(Repository.self) private var repo
    @Environment(ProfileStore.self) private var profile
    @Environment(\.noopStackTap) private var stackTap
    @AppStorage(UnitPrefs.systemKey) private var unitSystemRaw = UnitSystem.metric.rawValue
    @State private var text = ""
    @State private var hints: [NoopWaterHints.Hint] = []
    @State private var saving = false
    @FocusState private var focused: Bool
    @AppStorage(NoopScaleSettings.enabledKey) private var scaleOn = false

    private var place: NoopWeighInReminder.Place { stackTap == nil ? .overview : .stack }

    private var units: UnitSystem { UnitSystem(rawValue: unitSystemRaw) ?? .metric }
    /// The card leads to the scale, until its field is open.
    private var onScale: Bool { scaleOn && typing != place }
    private var title: String { onScale ? "Step on the scale" : learned ? "Time to weigh in" : "Morning weigh-in" }
    private var message: String {
        onScale ? "Tap, then step on barefoot. Aura reads the scale and saves your weight."
            : learned ? "You usually weigh in about now. A few a week keep your maintenance sharp."
            : "A few a week keep your maintenance sharp. After the bathroom, before you eat."
    }
    private var lastWeight: String? {
        guard profile.weightKg > 0 else { return nil }
        return NoopBodyFormat.label(NoopBodyFormat.display(profile.weightKg, .weight, units), .weight, units)
    }
    private var kg: Double? {
        Double(text.replacingOccurrences(of: ",", with: ".")).flatMap { $0 > 0 ? NoopBodyFormat.stored($0, .weight, units) : nil }
    }
    /// Hints count only when the new weight jumps from the profile's last one.
    private var water: [NoopWaterHints.Hint] {
        guard let kg, abs(kg - profile.weightKg) >= NoopWaterHints.jumpKg else { return [] }
        return hints
    }

    var body: some View {
        // Until the field is asked for, the card keeps the stack's one shape.
        if typing == place { field } else {
            NoopNoticeCard(tint: Color(hex: 0xF5A97A), eyebrow: "Maintenance", title: title, message: message,
                           decline: scaleOn ? "Type it" : "Not today", accept: scaleOn ? "Measure" : "Weigh in",
                           onDecline: { if scaleOn { type() } else { notToday() } },
                           onAccept: open, onOpen: open,
                           card: .weighIn(last: lastWeight)) {
                Image(systemName: "scalemass.fill")
            }
        }
    }

    private func open() {
        guard scaleOn else { return type() }
        NoopHaptics.play(.tick)
        onMeasure(place)
    }

    private func type() {
        NoopHaptics.play(.tick)
        noopWithAnimation(NoopMotion.reveal) { typing = place }
    }

    private func notToday() {
        NoopHaptics.play(.cancel)
        NoopWeighInReminder.skip()
        onDone()
    }

    private var field: some View {
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "scalemass.fill").font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.canvas)
                    .frame(width: 34, height: 34)
                    .background(Color(hex: 0xF5A97A), in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title.noopLocalized).font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.ink)
                    Text(message.noopLocalized)
                        .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.inkSoft)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    TextField(NoopBodyFormat.display(profile.weightKg, .weight, units).formatted(.number.precision(.fractionLength(1))),
                              text: $text)
                        .keyboardType(.decimalPad)
                        .focused($focused)
                        .font(NoopHTMLFont.sans(NoopType.title3, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(NoopHTMLColor.ink)
                    Text(NoopBodyFormat.unit(.weight, units)).font(NoopHTMLFont.sans(NoopType.footnote))
                        .foregroundStyle(NoopHTMLColor.copy)
                }
                .padding(.horizontal, 14)
                .frame(height: 44)
                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
                NoopActionButton(title: "Save", enabled: kg.map { BodyMeasurementKind.weight.plausible.contains($0) } ?? false && !saving) {
                    Task { await save() }
                }
                .frame(width: 96)
            }
            ForEach(water, id: \.reason) { hint in
                Label { Text("Marked as water: \(hint.why.lowercased())") } icon: { Image(systemName: "sparkles") }
                    .font(NoopHTMLFont.sans(NoopType.caption, weight: .medium)).foregroundStyle(NoopHTMLColor.inkSoft)
            }
            Button("Not today", action: notToday)
            .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
            .foregroundStyle(NoopHTMLColor.inkSoft)
            .buttonStyle(.plain)
            .frame(minHeight: 44)
        }
        .padding(16)
        .background(NoopThemeFill(), in: shape)
        .overlay(shape.strokeBorder(NoopHTMLColor.border, lineWidth: 0.5))
        .task { hints = await NoopWaterHints.load(repo: repo, day: Repository.localDayKey(Date())) }
        .task {
            try? await Task.sleep(for: .seconds(0.3))
            focused = true
        }
        // Left without an answer, the card is back to its own shape.
        .onDisappear { if typing == place { typing = nil } }
    }

    private func save() async {
        guard let kg, let store = await repo.storeHandle() else { return }
        saving = true
        focused = false
        let ts = Int(Date().timeIntervalSince1970)
        let reasons = water.map(\.reason.rawValue).joined(separator: ",")
        let row = BodyMeasurementRow(id: "body-weight-\(ts)", deviceId: repo.deviceId, ts: ts, kind: .weight, value: kg,
                                     waterNote: reasons.isEmpty ? nil : reasons)
        if (try? await store.upsertBodyMeasurements([row])) != nil {
            profile.weightKg = kg
            repo.noteBodyChanged()
            NotificationCenter.default.post(name: .noopWeightRecorded, object: nil)
            NoopMaintenance.forget()
            NoopHaptics.play(.save)
            NoopHabitClock.acted(NoopWeighInReminder.card)
            onDone()
        } else {
            NoopToastCenter.shared.show(String(localized: "The weigh-in could not be saved. Try again."),
                                        symbol: "exclamationmark.triangle")
        }
        saving = false
    }
}

/// The scale's screen for the weigh-in card, on Today itself: once the reading is stored the card leaves, and the
/// results stay open. "Type your weight" opens the card's field.
struct NoopWeighInMeasuring: ViewModifier {
    @Binding var measuring: NoopWeighInReminder.Place?
    @Binding var typing: NoopWeighInReminder.Place?
    /// Where to type once the sheet has closed: the keyboard comes only then.
    @State private var typeAt: NoopWeighInReminder.Place?
    @Environment(Repository.self) private var repo
    @Environment(ProfileStore.self) private var profile

    func body(content: Content) -> some View {
        content.sheet(isPresented: Binding(get: { measuring != nil }, set: { if !$0 { measuring = nil } }), onDismiss: {
            guard let place = typeAt else { return }
            typeAt = nil
            noopWithAnimation(NoopMotion.reveal) { typing = place }
        }) {
            NoopMeasureNowSheet(previousWeightKg: profile.weightKg > 0 ? profile.weightKg : nil, onType: {
                typeAt = measuring
                measuring = nil
            }) { weighIn in
                Task { await save(weighIn) }
            }
            .noopSheet([.large])
        }
    }

    /// A scale weigh-in, stored as Body's "Measure now" stores it; the card is then answered.
    private func save(_ weighIn: NoopScaleWeighIn) async {
        guard let store = await repo.storeHandle() else { return }
        guard (try? await store.upsertBodyMeasurements(weighIn.rows(deviceId: repo.deviceId))) != nil else {
            NoopToastCenter.shared.show(String(localized: "The weigh-in could not be saved. Try again."),
                                        symbol: "exclamationmark.triangle")
            return
        }
        profile.weightKg = weighIn.reading.weightKg
        NoopHabitClock.acted(NoopWeighInReminder.card)
        NotificationCenter.default.post(name: .noopWeightRecorded, object: nil)
        NoopMaintenance.forget()
        await weighIn.storeScaleData(repo: repo)
    }
}

/// Maintenance moved: by how much, from what, and that the goal follows.
struct NoopMaintenanceMovedCard: View {
    let moved: NoopMaintenanceNudges.Moved
    let onSee: () -> Void
    let onDone: () -> Void

    var body: some View {
        let change = Int((moved.to - moved.from).rounded())
        let to = Int(moved.to.rounded()).formatted()
        NoopNoticeCard(tint: Color(hex: 0xF5A97A), eyebrow: "Maintenance",
                       title: change > 0 ? String(localized: "Up to \(to) kcal a day") : String(localized: "Down to \(to) kcal a day"),
                       message: change > 0
                           ? String(localized: "\(abs(change)) more than before, from what you ate and how your weight moved. Your calorie goal follows it.")
                           : String(localized: "\(abs(change)) less than before, from what you ate and how your weight moved. Your calorie goal follows it."),
                       decline: "See why", accept: "Got it",
                       onDecline: see,
                       onAccept: {
                           NoopHaptics.play(.save)
                           NoopMaintenanceNudges.tell(moved.to)
                           onDone()
                       },
                       // A tap opens why, as "See why" does.
                       onOpen: see,
                       card: .maintenanceMoved(from: moved.from, to: moved.to)) {
            Image(systemName: change > 0 ? "arrow.up.right" : "arrow.down.right").font(.system(size: 15, weight: .bold))
        }
    }

    private func see() {
        NoopHaptics.play(.tick)
        NoopMaintenanceNudges.tell(moved.to)
        onSee()
    }
}
#endif
