#if os(iOS)
import StrandFitness
import SwiftUI

// MARK: - Opening the studio from anywhere
//
// A screen says what it is about (`origin`, and a session when it has one); the subject is filled in
// from the records the shell already keeps — today from `NoopDayStore`, the streak from
// `NoopGoalsStore` — so every Share button in the app sees the same day.

extension AuraShareSubject {
    @MainActor
    static func build(origin: AuraShareOrigin, record: NoopDayRecord?, session: NoopShareContent? = nil,
                      week: AuraShareWeek? = nil, moment: String? = nil, chip: AuraShareChip? = nil, event: AuraShareEvent? = nil,
                      now: Date = Date()) -> AuraShareSubject {
        var day: AuraShareDay?
        if let record, record.loaded {
            let d = AuraShareDay(date: now, rings: record.rings, stress: record.stressLevel,
                                 fitnessAge: record.fitnessAge?.value, chronoAge: record.fitnessAge?.chrono,
                                 heart: record.dayHR, look: NoopHeroFamily.page(of: origin))
            // A day with nothing measured is left out, so the sheet offers what exists, not empty rings.
            if d.hasAnyScore || d.heart.count >= 12 { day = d }
        }
        var streak: AuraShareStreak?
        // The wear streak, the one daily streak (U-D1), with this week's worn days.
        let progress = NoopProgressStore.shared
        let days = progress.streakDays
        if days > 0 {
            let week = (WearDays.shared.shown?.week ?? []).map { $0.state == .worn }
            streak = AuraShareStreak(days: days, week: Array(repeating: false, count: max(0, 7 - week.count)) + week)
        }
        // Unasked, a fresh medal leads only where the day or the streak is shared, never over a plate or a night.
        let event = event ?? (session?.record != nil ? .record
            : origin == .today || origin == .streak ? freshEvent(progress, now: now) : nil)
        let tiers = progress.awarded.filter { ProgressRules.trophyTier($0.key) != nil && SoberPrivacy.shows(award: $0.key) }
        var held = tiers.max { $0.value < $1.value }
        if case let .tier(id) = event, let date = tiers[id] { held = (id, date) }
        // The trophy card shows the tier the event earned, else the newest one held.
        var trophy: AuraShareTrophy?
        if let held, let (t, tier) = ProgressRules.trophyTier(held.key), let p = progress.trophies.first(where: { $0.id == t.id }) {
            trophy = AuraShareTrophy(progress: p, tier: tier, earned: held.value)
        }
        // Made now: a card is exported in one pass and cannot wait for it.
        if let chip { NoopChipStills.still(chip.chip, size: AuraShareChip.side) }
        let lead: AuraShareTemplate? = switch event {
        case .tier: .trophy
        case .rung: .streak
        case .record: .record
        case .chip: .chip
        case nil: nil
        }
        var subject = AuraShareSubject(origin: origin, day: day, session: session, streak: streak, week: week,
                                       trophy: trophy, record: session?.record, chip: chip, lead: lead)
        #if DEBUG
        demoProgress(&subject, now: now)
        #endif
        subject.moment = moment ?? defaultMoment(subject, now: now)
        return subject
    }

    #if DEBUG
    /// `--aura-demo-progress-share trophy|record|streak`: the Progress cards on fixed data (Full Nights Tier II, a bench
    /// record, a 23-day streak), with that card first.
    private static func demoProgress(_ s: inout AuraShareSubject, now: Date) {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--aura-demo-progress-share") else { return }
        let cal = Calendar.current
        let back = { (days: Int) in cal.date(byAdding: .day, value: -days, to: now) ?? now }
        if let t = TrophyCatalog.named("full-nights") {
            let p = TrophyProgress(trophy: t, value: 162, crossed: [back(300), back(1)], started: back(420))
            s.trophy = AuraShareTrophy(progress: p, tier: 2, earned: back(1))
        }
        s.record = AuraShareRecord(what: "Bench press", kind: "Heaviest lift", value: "100 kg")
        s.streak = AuraShareStreak(days: 23, week: [true, true, true, true, true, true, true])
        switch i + 1 < args.count ? args[i + 1] : "trophy" {
        case "record": s.lead = .record
        case "streak": s.lead = .streak
        default: s.lead = .trophy
        }
    }
    #endif

    /// The event worth leading with when the screen named none: a tier earned in the last day, or a streak rung
    /// reached today, the newer of the two.
    @MainActor private static func freshEvent(_ progress: NoopProgressStore, now: Date) -> AuraShareEvent? {
        let rung = progress.rungReached(on: now) != nil
        guard let (id, date) = progress.awarded.filter({ ProgressRules.trophyTier($0.key) != nil && SoberPrivacy.shows(award: $0.key) })
                .max(by: { $0.value < $1.value }),
              now.timeIntervalSince(date) < 24 * 3_600 else { return rung ? .rung : nil }
        // A rung and its Always On tier are one event: the streak card tells it.
        return rung && Calendar.current.isDate(date, inSameDayAs: now) && id.hasPrefix(TrophyCatalog.alwaysOn.id + ".") ? .rung : .tier(id)
    }

    /// The line under the sheet's title when the screen gave none.
    private static func defaultMoment(_ s: AuraShareSubject, now: Date) -> String {
        let (origin, day, session, streak, week) = (s.origin, s.day, s.session, s.streak, s.week)
        switch AuraShareRanking.leading(s) {
        case .trophy:
            if let t = s.trophy { return String(localized: "New medal: \(NoopTrophyLook.name(t.progress.trophy, tier: t.tier))") }
        case .record:
            if let r = s.record { return String(localized: "New record: \(r.what.noopLocalized)") }
        case .chip:
            if let c = s.chip { return String(localized: "\(NoopChipText.name(c.chip)) free") }
        default:
            break
        }
        switch origin {
        case .week:
            if let week, week.isReady { return String(localized: "Your week, \(week.range)") }
        case .session:
            // The workout's own day and time, which is often not today.
            if let session { return session.when }
        case .streak:
            if let k = streak?.days { return k == 1 ? String(localized: "1 day and counting") : String(localized: "\(k) days and counting") }
        case .sleep:
            if let m = day?.rings.sleepMinutes { return String(localized: "\(AuraShareText.duration(m)) asleep last night") }
        case .metric(let m) where m == .recovery:
            if let r = day?.rings.recovery { return String(localized: "Recovered \(Int(r.rounded()))% this morning") }
        default:
            break
        }
        return now.formatted(.dateTime.weekday(.wide).day().month(.wide))
    }
}

extension View {
    /// Presents the share studio. `subject` is built when the sheet opens, so it carries the latest day.
    func auraShareSheet(isPresented: Binding<Bool>, subject: @escaping () -> AuraShareSubject) -> some View {
        sheet(isPresented: isPresented) {
            AuraShareSheet(subject: subject()).noopSheet()
        }
    }
}

/// The round Share button for a screen's header or a card's corner. Opens the studio for `origin`.
struct AuraShareIconButton: View {
    let origin: AuraShareOrigin
    var session: NoopShareContent? = nil
    var size: NoopControlSize = .small
    /// The round header button of the closed iPhone Duo's status column.
    var upright = false
    @Environment(\.auraDayStore) private var dayStore
    @Environment(Repository.self) private var repo
    @State private var open = false

    var body: some View {
        button
            .auraShareSheet(isPresented: $open) {
                .build(origin: origin, record: dayStore?.record, session: session, week: AuraShareWeek.from(repo.days))
            }
    }

    @ViewBuilder private var button: some View {
        if upright {
            NoopHeaderButton(label: "Share", action: { open = true }) {
                Image(systemName: "square.and.arrow.up").font(.system(size: NoopHeaderButton<Image>.icon, weight: .medium))
            }
        } else {
            NoopIconButton(systemImage: "square.and.arrow.up", size: size, label: "Share") { open = true }
        }
    }
}
#endif
