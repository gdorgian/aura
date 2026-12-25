#if os(iOS)
import Biscuit
import StrandAnalytics
import StrandFitness
import SwiftUI
import WhoopStore

// MARK: - What is being shared
//
// One share sheet for the whole app. A screen hands it a subject — the day, a finished session, the
// night, a single metric or the streak — and the sheet ranks every card by what that moment is about:
// a run puts its route first, a lift its sets, Today its three rings. The cards are the same
// everywhere, so a sticker made from a workout and one made from Today belong to one family.

/// The day's numbers a card can draw. Built from the same `NoopRingValues` Today's rings read.
struct AuraShareDay: Equatable {
    var date: Date
    var rings: NoopRingValues
    /// 0–3 stress proxy, nil when unscored.
    var stress: Double?
    /// Weekly Fitness Age against calendar age.
    var fitnessAge: Double?
    var chronoAge: Int?
    /// Five-minute heart-rate means across the waking day, for the heart card.
    var heart: [Double] = []
    /// The look its cards are drawn in; nil is the one Today sets.
    var look: NoopHeroFamily? = nil

    var hasAnyScore: Bool { rings.recovery != nil || rings.strain != nil || rings.sleep != nil }
}

/// The streak a card can draw: its length and the week it closed.
struct AuraShareStreak: Equatable {
    var days: Int
    /// The last seven days, oldest first: true when the day counted.
    var week: [Bool]
}

/// A trophy tier a card can draw: its medal, its name and what it cost.
struct AuraShareTrophy {
    var progress: TrophyProgress
    /// 1-based; a one-tier trophy is 1.
    var tier: Int
    var earned: Date
}

/// A record a card can draw: "Bench press", "Heaviest lift", "120 kg · +5 kg".
struct AuraShareRecord: Equatable {
    var what: String
    var kind: String
    var value: String
}

/// A Sober chip a card can draw, and the colour of the words beside it. What the wearer is free of and why stay out of it.
struct AuraShareChip: Equatable {
    var chip: SoberChip
    var tint: Color
    static let side: CGFloat = 240
}

/// The event that just earned a card. The sheet leads with that card.
enum AuraShareEvent: Equatable {
    /// A trophy tier, by award id ("full-nights.2").
    case tier(String)
    /// A streak rung reached.
    case rung
    case record
    /// A Sober chip, shared from the hand.
    case chip
}

/// The last seven days, oldest first, for the week in review (roadmap step 7, 4 Nov 2026).
struct AuraShareWeek: Equatable {
    struct Day: Equatable {
        var date: Date
        var recovery: Double?
        /// Stored 0–100 effort, as Today's rings carry it.
        var strain: Double?
        var sleepMinutes: Double?
        var hasAny: Bool { recovery != nil || strain != nil || sleepMinutes != nil }
    }

    var days: [Day]

    /// Days of the seven with any score; the card needs `minScoredDays` (5 Nov 2026: shown greyed below that).
    static let minScoredDays = 3
    var scoredDays: Int { days.filter(\.hasAny).count }
    var isReady: Bool { scoredDays >= Self.minScoredDays }

    var end: Date { days.last?.date ?? Date() }

    func mean(_ value: KeyPath<Day, Double?>) -> Double? {
        let v = days.compactMap { $0[keyPath: value] }
        return v.isEmpty ? nil : v.reduce(0, +) / Double(v.count)
    }

    /// "29 Oct – 4 Nov".
    var range: String {
        guard let first = days.first?.date else { return "" }
        let f = Date.FormatStyle.dateTime.day().month(.abbreviated)
        return "\(first.formatted(f)) – \(end.formatted(f))"
    }

    /// The seven days ending on `now`'s day, scored or not; `isReady` says whether the card can be drawn.
    static func from(_ metrics: [DailyMetric], now: Date = Date(), calendar: Calendar = .current) -> AuraShareWeek {
        let today = calendar.startOfDay(for: now)
        // Only the newest rows can fall in the week (the list runs oldest first); Today asks on every redraw.
        let byDay = Dictionary(metrics.suffix(14).map { ($0.day, $0) }, uniquingKeysWith: { _, last in last })
        let days: [Day] = (0..<7).reversed().compactMap { back in
            guard let date = calendar.date(byAdding: .day, value: -back, to: today) else { return nil }
            let m = byDay[Repository.localDayKey(date)]
            return Day(date: date, recovery: m?.recovery, strain: m?.strain,
                       sleepMinutes: m?.totalSleepMin.flatMap { $0 > 0 ? $0 : nil })
        }
        return AuraShareWeek(days: days)
    }
}

/// Today's plate, for the food card: eaten against the goal, and the three macros against theirs.
struct AuraShareFood: Equatable {
    var date: Date
    var kcal: Double
    var goal: Double
    /// Protein, carbs, fat: eaten and target, grams.
    var macros: [(name: String, eaten: Double, target: Double)]
    /// Food quality 0–100, when the day has enough logged to score.
    var quality: Int?

    static func == (a: AuraShareFood, b: AuraShareFood) -> Bool {
        a.date == b.date && a.kcal == b.kcal && a.goal == b.goal && a.quality == b.quality
            && a.macros.map(\.eaten) == b.macros.map(\.eaten) && a.macros.map(\.target) == b.macros.map(\.target)
    }
}

/// Where the sheet was opened from. Decides the order of the cards, never which exist.
enum AuraShareOrigin: Equatable {
    case food
    case week
    case today
    case session
    case sleep
    case metric(AuraShareMetric)
    case streak
    /// A finished month or the year, from You: that one card, over its own painting.
    case recap
}

/// A single number a hero card can carry.
enum AuraShareMetric: String, CaseIterable, Identifiable, Equatable {
    case recovery, strain, sleep, stress, age

    var id: String { rawValue }

    var label: String {
        switch self {
        case .recovery: "Recovery"
        case .strain: "Strain"
        case .sleep: "Sleep"
        case .stress: "Stress"
        case .age: "Aura Age"
        }
    }

    /// The metric's colour as the app draws it: the score headers' own (`NoopHeroFamily.dayColor`),
    /// recovery coloured by its band, never a colour of the share studio's own.
    func tint(_ day: AuraShareDay?) -> Color {
        let family = day?.look ?? NoopHeroFamily.current, r = day?.rings
        switch self {
        case .recovery: return family.dayColor(.recovery, r?.recovery ?? 67)
        case .strain: return family.dayColor(.strain, r?.strain ?? 0)
        case .sleep: return family.dayColor(.sleep, (r?.sleep ?? 0.85) * 100)
        case .stress: return NoopHTMLColor.warm
        case .age: return NoopHTMLColor.blush
        }
    }
}

extension NoopHeroFamily: Identifiable {
    var id: String { rawValue }

    var shareName: String {
        switch self {
        case .noop: "Aura"
        case .dials: "Dials"
        case .donut: "Donut"
        case .glance: "Glance"
        case .glow: "Glow"
        case .outline: "Outline"
        case .neon: "Neon"
        case .kit: recipe?.shownName ?? "Aura"
        }
    }

    /// The looks a share card can wear. Glow, Outline, Neon and the recipes have no share drawing yet, so their pages share in Aura's.
    static let shareLooks = allCases.filter(\.sharesItsLook)
    private var sharesItsLook: Bool { self == .glance || !lightsCards }

    /// The look of the page the sheet was opened from, as that page is set up.
    @MainActor static func page(of origin: AuraShareOrigin) -> NoopHeroFamily {
        let page: String
        switch origin {
        case .metric(.recovery): page = "recovery"
        case .metric(.strain): page = "strain"
        case .sleep, .metric(.sleep): page = "rest"
        default: return shareable(current)
        }
        let saved = UserDefaults.standard.string(forKey: NoopPageLayout.orderKey(page)) ?? ""
        return shareable(forPage(saved.split(separator: ",").map(String.init)))
    }

    private static func shareable(_ look: NoopHeroFamily) -> NoopHeroFamily { look.sharesItsLook ? look : .noop }
}

extension NoopRingStyle: CaseIterable, Identifiable {
    static var allCases: [NoopRingStyle] { [.gyro, .donuts, .dials, .living, .segmented] }
    var id: String { name }

    var name: String {
        switch self {
        case .gyro: "Gyro"
        case .donuts: "Donuts"
        case .dials: "Dials"
        case .living: "Living"
        case .segmented: "Segmented"
        }
    }

    /// The ring design shown on Today (its first rings section), so a card matches the wearer's own.
    @MainActor static var today: NoopRingStyle {
        let ids: [String: NoopRingStyle] = ["rings-gyro": .gyro, "rings-donuts": .donuts, "rings-dials": .dials,
                                            "rings": .living, "rings-segmented": .segmented]
        let order = (UserDefaults.standard.string(forKey: NoopPageLayout.orderKey("today")) ?? "").split(separator: ",")
        return order.lazy.compactMap { ids[String($0)] }.first ?? .gyro
    }

    /// The ring design Today shows, or nil when Today has no rings section.
    @MainActor static var todayShown: NoopRingStyle? {
        let ids: [String: NoopRingStyle] = ["rings-gyro": .gyro, "rings-donuts": .donuts, "rings-dials": .dials,
                                            "rings": .living, "rings-segmented": .segmented]
        let order = (UserDefaults.standard.string(forKey: NoopPageLayout.orderKey("today")) ?? "").split(separator: ",")
        return order.lazy.compactMap { ids[String($0)] }.first
    }
}

/// Everything the sheet knows about the moment. Any part may be missing; a card that needs a missing
/// part is not offered, and a card whose numbers are not scored yet draws its "not yet" state.
struct AuraShareSubject {
    var origin: AuraShareOrigin
    var day: AuraShareDay?
    var session: NoopShareContent?
    var streak: AuraShareStreak?
    var week: AuraShareWeek? = nil
    var food: AuraShareFood? = nil
    /// The newest trophy tier, or the one the event earned.
    var trophy: AuraShareTrophy? = nil
    var record: AuraShareRecord? = nil
    /// Only when the wearer shares the chip itself.
    var chip: AuraShareChip? = nil
    /// Only when the wearer shares a month or the year from You.
    var recap: AuraShareRecap? = nil
    /// The card the event just earned; it goes first (`AuraShareRanking.rank`).
    var lead: AuraShareTemplate? = nil
    /// What makes this moment worth sharing, in a few words ("Your 3rd run this week"). Shown above
    /// the cards; nil leaves the plain title.
    var moment: String?

    var sessionIsStrength: Bool { session?.symbol.contains("strength") == true }
    var sessionHasRoute: Bool { (session?.route.count ?? 0) >= 2 }
}

// MARK: - The cards

/// Every card the studio can draw. Each is a layout; its look comes from the background picked.
enum AuraShareTemplate: String, CaseIterable, Identifiable {
    /// Recovery, strain and sleep as three rings in a row, labelled underneath.
    case ringsRow
    /// The three numbers on one line, for the edge of a photo.
    case ringsLine
    /// One metric, very large.
    case hero
    /// A finished session: its title, figures and route shape.
    case session
    /// A session's route alone with its figures stacked beside it.
    case route
    /// A session's figures stacked, no ornament.
    case stack
    /// Last night's stages as one strip with its total.
    case sleepStrip
    /// The streak and the week that built it.
    case streak
    /// The day as a short paragraph with the companion: how Aura would say it.
    case note
    /// The day's heart rate as one line, with its low and high.
    case heart
    /// The last seven days: recovery, strain and sleep, each as its week of bars and its average.
    case week
    /// Today's plate: calories against the goal and the three macros.
    case food
    /// A trophy tier: its medal, name and what it cost.
    case trophy
    /// A personal record: what, which kind and the value.
    case record
    /// A Sober chip.
    case chip
    /// A finished month's sleep, or the year's worn days.
    case recap

    var id: String { rawValue }

    var name: String {
        switch self {
        case .ringsRow: "Rings"
        case .ringsLine: "Line"
        case .hero: "Big number"
        case .session: "Session"
        case .route: "Route"
        case .stack: "Stack"
        case .sleepStrip: "Night"
        case .streak: "Streak"
        case .note: "Aura says"
        case .heart: "Heart"
        case .week: "Week"
        case .food: String(localized: "Plate")
        case .trophy: String(localized: "Trophy")
        case .record: String(localized: "Personal record")
        case .chip: String(localized: "Chip")
        case .recap: String(localized: "Moments")
        }
    }

    /// The group it sits in under "All styles".
    var group: String {
        switch self {
        case .ringsRow, .ringsLine, .hero, .note, .heart: "Today"
        case .session, .route, .stack: "Session"
        case .sleepStrip: "Sleep"
        case .streak: "Streak"
        case .week: "Week"
        case .food: "Food"
        case .trophy, .record, .chip, .recap: "Progress"
        }
    }

    /// Whether the subject holds what the card draws.
    func available(for s: AuraShareSubject) -> Bool {
        switch self {
        case .ringsRow, .ringsLine, .hero, .note: s.day != nil
        case .session, .stack: s.session != nil
        case .route: s.sessionHasRoute
        case .sleepStrip: s.day?.rings.sleepMinutes != nil
        case .streak: (s.streak?.days ?? 0) > 0
        case .heart: (s.day?.heart.count ?? 0) >= 12
        case .week: s.week?.isReady == true
        case .food: (s.food?.kcal ?? 0) > 0
        case .trophy: s.trophy != nil
        case .record: s.record != nil
        case .chip: s.chip != nil
        case .recap: s.recap != nil
        }
    }
}

enum AuraShareRanking {
    /// Every available card, best first for where the sheet was opened. The first few fill the pager;
    /// the rest sit under "All styles".
    static func rank(_ s: AuraShareSubject) -> [AuraShareTemplate] {
        let order: [AuraShareTemplate]
        switch s.origin {
        case .recap:
            return [.recap].filter { $0.available(for: s) }
        case .food:
            order = [.food, .ringsRow, .ringsLine, .hero, .note, .heart, .week, .streak, .sleepStrip, .session, .stack, .route]
        case .week:
            order = [.week, .ringsRow, .ringsLine, .hero, .note, .heart, .streak, .sleepStrip, .session, .stack, .route]
        case .session:
            order = s.sessionHasRoute
                ? [.route, .session, .stack, .ringsLine, .ringsRow, .streak, .heart, .hero, .note, .sleepStrip, .week]
                : [.session, .stack, .ringsLine, .ringsRow, .heart, .streak, .hero, .note, .sleepStrip, .route, .week]
        case .today:
            order = [.ringsRow, .ringsLine, .hero, .note, .heart, .week, .streak, .sleepStrip, .session, .stack, .route]
        case .sleep:
            // A page in a look of its own leads with its big ring; Noop's own night leads with the night.
            order = (s.day?.look ?? .noop) != .noop
                ? [.hero, .sleepStrip, .ringsRow, .ringsLine, .note, .heart, .week, .streak, .session, .stack, .route]
                : [.sleepStrip, .hero, .ringsRow, .ringsLine, .note, .heart, .week, .streak, .session, .stack, .route]
        case .metric:
            order = [.hero, .ringsRow, .ringsLine, .note, .heart, .week, .sleepStrip, .streak, .session, .stack, .route]
        case .streak:
            order = [.streak, .week, .ringsRow, .ringsLine, .hero, .note, .heart, .sleepStrip, .session, .stack, .route]
        }
        // The plate sits after the rest wherever else the sheet opens; the trophy, the record and the chip after the streak.
        var all = order.contains(.food) ? order : order + [.food]
        let at = (all.firstIndex(of: .streak) ?? all.count - 1) + 1
        all.insert(contentsOf: [.trophy, .record, .chip], at: at)
        if let lead = leading(s), let i = all.firstIndex(of: lead) {
            all.remove(at: i)
            all.insert(lead, at: 0)
        }
        return all.filter { $0.available(for: s) }
    }

    /// Right after an event, the card it earned leads. A session's own cards give way only to its record.
    static func leading(_ s: AuraShareSubject) -> AuraShareTemplate? {
        guard let lead = s.lead, s.origin != .session || lead == .record else { return nil }
        return lead
    }

    /// The metric a hero card carries: the one the sheet was opened on, else the day's strongest.
    static func heroMetric(_ s: AuraShareSubject) -> AuraShareMetric {
        if case .metric(let m) = s.origin { return m }
        if s.origin == .sleep { return .sleep }
        guard let r = s.day?.rings else { return .recovery }
        let scored: [(AuraShareMetric, Double)] = [
            r.recovery.map { (.recovery, $0 / 100) }, r.strain.map { (.strain, $0 / 100) }, r.sleep.map { (.sleep, $0) },
        ].compactMap { $0 }
        return scored.max { $0.1 < $1.1 }?.0 ?? .recovery
    }
}

// MARK: - Backgrounds

/// What sits behind a card. Transparent is a sticker for a story or a photo; Photo puts the card on
/// one of the wearer's own; the rest are finished posts.
enum AuraShareBackdrop: String, CaseIterable, Identifiable {
    case clear, aura, glow, light, map, photo

    var id: String { rawValue }

    var name: String {
        switch self {
        case .clear: "Clear"
        case .aura: "Aura"
        case .glow: "Glow"
        case .light: "Light"
        case .map: "Map"
        case .photo: "Photo"
        }
    }

    var symbol: String {
        switch self {
        case .clear: "square.dashed"
        case .aura: "circle.fill"
        case .glow: "sun.max.fill"
        case .light: "circle"
        case .map: "map.fill"
        case .photo: "photo"
        }
    }

    /// Ink on this backdrop: light cards draw dark text, everything else draws light.
    var isLight: Bool { self == .light }
}

/// The shapes a card is exported in.
enum AuraShareFormat: String, CaseIterable, Identifiable {
    case story, post

    var id: String { rawValue }
    var name: String { self == .story ? String(localized: "Story") : String(localized: "Post") }
    var size: CGSize { self == .story ? CGSize(width: 1080, height: 1920) : CGSize(width: 1080, height: 1350) }
}

// MARK: - Text

enum AuraShareText {
    /// The day or session in plain words, for "Copy for AI" and the share sheet's text.
    static func summary(_ s: AuraShareSubject) -> String {
        var lines: [String] = []
        if let session = s.session {
            lines.append("\(session.kind): \(session.title), \(session.when)")
            for f in session.figures { lines.append("- \(f.label): \(f.value)") }
        }
        if let d = s.day {
            let date = d.date.formatted(.dateTime.weekday(.wide).day().month(.wide))
            lines.append(String(localized: "Aura, \(date)"))
            if let r = d.rings.recovery { lines.append(String(localized: "- Recovery: \(Int(r.rounded()))%")) }
            if let st = d.rings.strain { lines.append(String(localized: "- Strain: \(noopStrainText(st))")) }
            if let m = d.rings.sleepMinutes { lines.append(String(localized: "- Sleep: \(duration(m))")) }
            if let sl = d.rings.sleep { lines.append(String(localized: "- Sleep score: \(Int((sl * 100).rounded()))%")) }
            if let st = d.stress { lines.append(String(localized: "- Stress: \(NoopDayRecord.stressNames[NoopDayRecord.stressStep(st)])")) }
        }
        if let k = s.streak?.days, k > 0 { lines.append(String(localized: "- Streak: \(k) days")) }
        if let t = s.trophy {
            lines.append(String(localized: "- Trophy: \(NoopTrophyLook.name(t.progress.trophy, tier: t.tier)), \(NoopTrophyLook.cost(t.progress, tier: t.tier))"))
        }
        if let r = s.record { lines.append(String(localized: "- Record: \(r.what.noopLocalized), \(r.kind.noopLocalized.lowercased()) \(r.value)")) }
        if let c = s.chip { lines.append(String(localized: "- Chip: \(NoopChipText.name(c.chip)) free")) }
        if let r = s.recap?.recap { lines.append("\(r.title): \(r.value), \(r.label.lowercased())") }
        if s.origin == .week, let w = s.week, w.isReady {
            lines.insert(String(localized: "Aura, week of \(w.range)"), at: 0)
            if let r = w.mean(\.recovery) { lines.insert(String(localized: "- Average recovery: \(Int(r.rounded()))%"), at: 1) }
            if let st = w.mean(\.strain) { lines.insert(String(localized: "- Average strain: \(noopStrainText(st))"), at: min(2, lines.count)) }
            if let m = w.mean(\.sleepMinutes) { lines.insert(String(localized: "- Average sleep: \(duration(m))"), at: min(3, lines.count)) }
        }
        lines.append(String(localized: "Measured with Aura."))
        return lines.joined(separator: "\n")
    }

    /// Minutes as "7h 12m".
    static func duration(_ minutes: Double) -> String {
        let m = Int(minutes.rounded())
        return NoopDurationText.short(minutes: m, padMinutes: true)
    }

    /// The day's line for the companion card: what the three numbers add up to, in Aura's voice.
    static func note(_ d: AuraShareDay) -> String {
        let r = d.rings.recovery, st = d.rings.strain
        switch (r, st) {
        case let (r?, st?) where r >= 67 && st >= 60: return "Fully charged and I used it."
        case let (r?, _) where r >= 67: return "Woke up ready for anything."
        case let (r?, st?) where r < 34 && st < 35: return "Low tank. Took it easy, on purpose."
        case let (r?, _) where r < 34: return "Running on reserves today."
        case let (_, st?) where st >= 70: return "Big day. Earned the rest."
        case (.some, _): return "Steady day, steady body."
        default:
            if let m = d.rings.sleepMinutes, m >= 450 { return "Slept like it was my job." }
            return "Just getting started today."
        }
    }

    /// The companion's mood for the same day.
    static func mood(_ d: AuraShareDay) -> BiscuitMood {
        guard let r = d.rings.recovery else { return d.rings.sleepMinutes != nil ? .calm : .curious }
        if r >= 67 { return (d.rings.strain ?? 0) >= 60 ? .proud : .radiant }
        if r < 34 { return .sleepy }
        return .happy
    }
}
#endif
