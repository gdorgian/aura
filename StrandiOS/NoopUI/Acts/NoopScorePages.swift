import StrandAnalytics
import WhoopStore
import SwiftUI
import StrandDesign

// MARK: - Recovery and Strain pages
//
// Both follow the score page template: title, an animated Aura hero at the template's size, two
// tiles, then the page's Trends list. Recovery's hero is liquid in a glass sphere filled to the
// score and coloured by its band; it keeps level as the phone tilts. Strain's is heat rising inside
// a ring as high as the day's strain, around the figure.

let noopRecoveryIDs = ["my-whoop:recovery", "my-whoop:hrv", "my-whoop:rhr", "my-whoop:resp_rate",
                               "my-whoop:spo2", "my-whoop:skin_temp"]
let noopStrainIDs = ["my-whoop:strain", "my-whoop:hr_zones_all_min", "my-whoop:avg_hr", "my-whoop:energy_kcal",
                             "my-whoop:steps", "my-whoop:hr_zones45_min", "my-whoop:strength_min"]
/// Sleep's list for Rest: consistency first, then the score and the night's measures.
let noopSleepTrendIDs = ["my-whoop:sleep_consistency", "my-whoop:sleep_performance", "my-whoop:sleep_total_min",
                         "my-whoop:sleep_rem_min", "my-whoop:sleep_deep_min", "my-whoop:sleep_efficiency",
                         "my-whoop:restorative_pct", "my-whoop:sleep_debt_min", "my-whoop:in_bed_min"]

/// The key of the day before the one a page shows.
func noopDayKeyBefore(_ offset: Int, shift: Int) -> String { noopDayKey((offset == 0 ? shift : offset) + 1) }

/// The stored day key for a day `offset` days back. Today (0) is the present cycle, `shift` days behind
/// the calendar after midnight until the next sleep (`NoopCycleDay`).
func noopDayKey(_ offset: Int, shift: Int = 0) -> String {
    let back = offset == 0 ? shift : offset
    let d = Calendar.current.date(byAdding: .day, value: -back, to: Calendar.current.startOfDay(for: Date())) ?? Date()
    return Repository.localDayKey(d)
}

/// The night's two figures: Recovery's tiles, on Today too for those who put them there.
struct NoopRecoveryFigures: View {
    let day: NoopDayRecord?
    let offset: Int
    @Environment(Repository.self) private var repo

    private func metric(_ repo: Repository) -> DailyMetric? {
        repo.days.last { $0.day == noopDayKey(offset, shift: day?.cycleShift ?? 0) }
    }
    // The day's own row first, the one its recovery was scored from, so the tiles never show another
    // night's figures under this day's score; Today's vitals only fill in before that row exists.
    private func hrv(_ repo: Repository) -> Double? {
        metric(repo)?.avgHrv ?? (offset == 0 ? day?.vitals.first { $0.key == "hrv" }?.value : nil)
    }
    func rhr(_ repo: Repository) -> Double? {
        metric(repo)?.restingHr.map(Double.init) ?? (offset == 0 ? day?.vitals.first { $0.key == "rhr" }?.value : nil)
    }

    var body: some View {
        NoopStatTiles(tiles: [("HRV", hrv(repo).map { String(localized: "\(Int($0.rounded())) ms") } ?? "—"),
                              (String(localized: "Resting HR"), rhr(repo).map { String(localized: "\(Int($0.rounded())) bpm") } ?? "—")],
                      topics: [.night, .heart], neon: [.hrv, .heart])
    }
}

/// The day's two figures: Strain's tiles, on Today too for those who put them there.
struct NoopStrainFigures: View {
    let day: NoopDayRecord?
    let offset: Int
    @Environment(Repository.self) private var repo

    /// Zero minutes is a reading only once the strap has recorded some of the day.
    private var dayRecorded: Bool { !(day?.ribbonPoints ?? []).isEmpty || !(day?.ribbonSessions ?? []).isEmpty }
    private var exerciseMinutes: Double {
        (day?.ribbonSessions ?? []).reduce(0) { $0 + $1.end.timeIntervalSince($1.start) / 60 }
    }

    var body: some View {
        if offset == 0 {
            NoopStatTiles(tiles: [("Exercise", dayRecorded ? NoopRestRecord.duration(exerciseMinutes) : "—"),
                                  ("Total energy", day?.energy?.totalBurnedSoFar
                                      .map { String(localized: "\($0.formatted(.number.precision(.fractionLength(0)))) kcal") } ?? "—")],
                          topics: [.move, .energy], neon: [.workout, .energy])
        } else {
            let metric = repo.days.last { $0.day == noopDayKey(offset, shift: day?.cycleShift ?? 0) }
            NoopStatTiles(tiles: [("Steps", metric?.steps.map { $0.formatted() } ?? "—"),
                                  ("Active energy", metric
                                      .flatMap { DayEnergy.activeKcal($0, sources: repo.energySources, profile: ProfileStore.persistedUserProfile) }
                                      .map { String(localized: "\($0.formatted(.number.precision(.fractionLength(0)))) kcal") } ?? "—")],
                          topics: [.neutral, .energy], neon: [.steps, .energy])
        }
    }
}

struct NoopRecoveryPage: View {
    @Bindable var navigation: NoopNavigation
    let day: NoopDayRecord?
    @Environment(Repository.self) private var repo

    private var offset: Int { navigation.scoreDayOffset }
    /// The arrows and swipes: Today is the present cycle, so they never show its day twice.
    private var dayStep: Binding<Int> { NoopCycleDay.stepping($navigation.scoreDayOffset, shift: day?.cycleShift ?? 0) }
    private var metric: DailyMetric? { repo.days.last { $0.day == noopDayKey(offset, shift: day?.cycleShift ?? 0) } }
    private var recovery: Double? { offset == 0 ? (day?.rings.recovery ?? metric?.recovery) : metric?.recovery }
    /// The band's light and deep colour: the liquid is the deep one at the floor, lighter at the top.
    private var band: (light: Color, deep: Color) {
        guard let r = recovery else { return (Color(hex: 0x7A8590), Color(hex: 0x3A4148)) }
        return r >= 67 ? (Color(hex: 0x5BF0A6), Color(hex: 0x0E6B47))
            : r >= 34 ? (Color(hex: 0xF7D86A), Color(hex: 0x7A5A12)) : (Color(hex: 0xF57A72), Color(hex: 0x7A2321))
    }
    private var rhr: Double? { NoopRecoveryFigures(day: day, offset: offset).rhr(repo) }

    /// The page's sections: the header that follows the theme, Aura's other drawings
    /// waiting in Add section, the figures and the Trends list.
    static let sections: [NoopPageSection] = [
        NoopPageSection(id: "hero", title: "Header", detail: "Follows your theme", topic: .headers),
        NoopPageSection(id: "hero-dials", title: "Header · Dials", detail: "One plain ring with a heavy figure, as Today's Dials", topic: .headers, onByDefault: false),
        NoopPageSection(id: "hero-donut", title: "Header · Donut", detail: "One thick ring, as Today's Donuts", topic: .headers, onByDefault: false),
        NoopPageSection(id: "hero-glance", title: "Header · Glance", detail: "A sphere of dots in the colour of the score, as Today's Glance", topic: .headers, onByDefault: false),
        NoopPageSection(id: "hero-glow", title: "Header · Glow", detail: "A round dial of dots lit to the score, as Today's Glow", topic: .headers, onByDefault: false),
        NoopPageSection(id: "hero-outline", title: "Header · Outline", detail: "One big ring in an outlined card, as Today's Outline", topic: .headers, onByDefault: false),
        NoopPageSection(id: "hero-neon", title: "Header · Neon", detail: "One big ring in the score's colour, from pale to deep, as Today's Neon", topic: .headers, onByDefault: false),
        NoopPageSection(id: "hero-bloom", title: "Header · Bloom", detail: "A flower that opens as far as the score", topic: .headers, onByDefault: false),
        NoopPageSection(id: "hero-pulse", title: "Header · Pulse", detail: "One ring, with pulses at your resting heart rate", topic: .headers, onByDefault: false),
        NoopPageSection(id: "hero-sphere", title: "Header · Sphere", detail: "Liquid in a glass, filled to the score", topic: .headers, onByDefault: false),
        NoopWhyCard.section,
        NoopPageSection(id: "tiles", title: "HRV and resting heart rate", detail: "The night's figures", topic: .details),
        NoopPageSection(id: "trophies", title: String(localized: "Trophies"), detail: String(localized: "Your recovery trophies, with the next tier"), topic: .details),
        NoopPageSection(id: "timeline", title: "Timeline", detail: "What shaped this score today", topic: .details),
        NoopPageSection(id: "trends", title: "Trends", detail: "Recovery and its signals as charts", topic: .details),
        NoopPageSection(id: "about", title: "About this page", detail: "What recovery is and how to read this page", topic: .details)
    ]
    @State private var layout = NoopPageLayout(page: "recovery", catalog: NoopRecoveryPage.sections)
    @State private var editing = NoopPageEditing()
    @AppStorage(NoopTheme.key) private var theme = NoopHeroFamily.noop
    private var shown: [String] { editing.active ? editing.draft : layout.order }

    private var score: NoopHeroScore {
        NoopHeroScore(kind: .recovery, fill: (recovery ?? 0) / 100, text: recovery.map { "\(Int($0.rounded()))" })
    }
    @ViewBuilder private var kitHero: some View {
        if let recipe = theme.recipe {
            let shift = day?.cycleShift ?? 0, before = repo.days.last { $0.day == noopDayKeyBefore(offset, shift: shift) }?.recovery
            NoopKitHero(recipe: recipe, score: score, before: before.map { ($0 / 100, "\(Int($0.rounded()))") }, isYesterday: offset == 0 && shift == 0, say: say)
        }
    }
    /// Today's row has the night's two signals against the wearer's own normal; a past day's score stands alone.
    private var say: NoopSay {
        func off(_ key: String) -> Double? { offset != 0 ? nil : day?.vitals.first { $0.key == key }.flatMap { v in v.baseline.map { v.value - $0 } } }
        return NoopPageSentence.recovery(recovery, hrv: off("hrv"), resting: off("rhr"), gap: offset == 0 ? day?.rings.recoveryGap : nil)
    }
    private var glowDial: some View { NoopGlowDial(recovery: recovery, side: 280).frame(maxWidth: .infinity) }

    var body: some View {
        NoopScreen(topInset: 56, columns: true) {
            VStack(alignment: .leading, spacing: 0) {
                NoopScorePageTitle(theme: .recovery, title: "Recovery", dayOffset: dayStep, jumpOffset: $navigation.scoreDayOffset,
                                   shift: day?.cycleShift ?? 0,
                                   share: .metric(.recovery),
                                   ring: { date in
                                       repo.days.last { $0.day == Repository.localDayKey(date) }?.recovery
                                           .map { (min(1, $0 / 100), theme.dayColor(.recovery, $0)) }
                                   },
                                   back: { navigation.back(or: .today) })
                // Today with no score says why, as Today's rings do.
                if offset == 0, recovery == nil, theme.recipe?.header != .sentence, let gap = day?.rings.recoveryGap {
                    NoopRecoveryGapLine(gap: gap)
                        .frame(maxWidth: .infinity)
                        .noopFirstColumn()
                        .padding(.bottom, NoopSpace.s)
                } else if offset == 0, let drift = day?.rings.recoveryDrift {
                    NoopRecoveryGapLine(text: drift)
                        .frame(maxWidth: .infinity)
                        .noopFirstColumn()
                        .padding(.bottom, NoopSpace.s)
                }
                if offset == 0 { NoopJetLagDayLine() }
                // Split, the score stays in view under its title before the fold while the rest scrolls after it.
                NoopEditableSections(layout: layout, editing: $editing, spacing: 0,
                                     leads: layout.order.first?.hasPrefix("hero") == true) { id in
                    section(id).noopOwnLook(id).noopThemeCards(theme, .of(id, page: .energy), neon: .of(id))
                }
            }
            .noopKitTop()
        }
        // Share, on today only as in the title row, in the closed Duo's status column.
        .noopColumnActions { _ in
            if dayStep.wrappedValue == 0 { AuraShareIconButton(origin: .metric(.recovery), upright: true) }
        }
        .noopEditBar($editing, layout: layout) { navigation.push(.settingsScores) }
        .environment(\.noopPageFamily, theme)
    }

    @NoopSectionBuilder
    private func section(_ id: String) -> AnyView {
        let fill = (recovery ?? 0) / 100
        switch id {
        case "hero":
            NoopScoreHero(natural: theme == .glance || theme.lightsCards) {
                switch theme {
                case .dials: NoopDialsHero(score: score, recovery: recovery)
                case .donut: NoopDonutHero(score: score)
                case .glance: NoopGlanceHero(score: score)
                case .glow: glowDial
                case .outline: NoopOutlineHero(score: score)
                case .neon: NoopNeonHero(score: score)
                case .kit: kitHero
                case .noop: NoopRecoverySphere(fill: fill, color: band.light, deep: band.deep, value: recovery)
                }
            }
            .id("recovery-hero-\(offset)").transition(.opacity)
            .modifier(NoopDaySwipe(offset: dayStep))
        case "hero-dials":
            NoopScoreHero { NoopDialsHero(score: score, recovery: recovery) }
                .id("dials-\(offset)").transition(.opacity).modifier(NoopDaySwipe(offset: dayStep))
        case "hero-donut":
            NoopScoreHero { NoopDonutHero(score: score) }
                .id("donut-\(offset)").transition(.opacity).modifier(NoopDaySwipe(offset: dayStep))
        case "hero-glance":
            NoopScoreHero(natural: true) { NoopGlanceHero(score: score) }
                .id("glance-\(offset)").transition(.opacity).modifier(NoopDaySwipe(offset: dayStep))
        case "hero-glow":
            NoopScoreHero(natural: true) { glowDial }
                .id("glow-\(offset)").transition(.opacity).modifier(NoopDaySwipe(offset: dayStep))
        case "hero-outline":
            NoopScoreHero(natural: true) { NoopOutlineHero(score: score) }
                .id("outline-\(offset)").transition(.opacity).modifier(NoopDaySwipe(offset: dayStep))
        case "hero-neon":
            NoopScoreHero(natural: true) { NoopNeonHero(score: score) }
                .id("neon-\(offset)").transition(.opacity).modifier(NoopDaySwipe(offset: dayStep))
        case "hero-bloom":
            NoopScoreHero { NoopRecoveryBloom(fill: fill, tint: band.light, deep: band.deep, value: recovery) }
                .id("bloom-\(offset)").transition(.opacity).modifier(NoopDaySwipe(offset: dayStep))
        case "hero-pulse":
            NoopScoreHero { NoopRecoveryPulse(fill: fill, tint: band.light, value: recovery, restingBPM: rhr) }
                .id("pulse-\(offset)").transition(.opacity).modifier(NoopDaySwipe(offset: dayStep))
        case "hero-sphere":
            NoopScoreHero { NoopRecoverySphere(fill: fill, color: band.light, deep: band.deep, value: recovery) }
                .id("sphere-\(offset)").transition(.opacity).modifier(NoopDaySwipe(offset: dayStep))
        case NoopWhyCard.section.id:
            NoopScoreReasonsReader(day: noopDayKey(offset, shift: day?.cycleShift ?? 0), recovery: recovery, gap: offset == 0 ? day?.rings.recoveryGap : nil,
                                   vitals: offset == 0 ? day?.vitals : nil, ready: offset != 0 || day?.loaded == true) { NoopWhyCard(reasons: $0) }
                .padding(.bottom, NoopSpace.sectionGap)
        case "tiles":
            NoopRecoveryFigures(day: day, offset: offset)
                .padding(.bottom, theme == .outline && offset == 0 ? NoopSpace.cardGap : NoopSpace.sectionGap)
            // Outline draws the night's figures with all five on their band. Only today's row has them judged.
            if theme == .outline, offset == 0 {
                Button { navigation.push(.vitals) } label: { NoopOutlineHealthCard(vitals: day?.vitals ?? [], loaded: day?.loaded ?? false) }
                    .buttonStyle(NoopHTMLPressStyle())
                    .padding(.bottom, NoopSpace.sectionGap)
            }
        case "trophies":
            NoopTrophyStrip(ids: ["green-days", "bounce-back"], note: theme.recipe?.scores.ownBands == true ? "Bounce Back: a morning of high recovery after a hard stretch."
                : "Bounce Back: a green morning after a hard stretch.")
                .padding(.bottom, NoopSpace.sectionGap)
        case "timeline":
            NoopPageTimeline(kind: .recovery, day: noopDayKey(offset, shift: day?.cycleShift ?? 0), navigation: navigation)
                .padding(.bottom, NoopSpace.sectionGap)
        case "trends":
            NoopTrendsList(navigation: navigation, ids: noopRecoveryIDs)
        case "about":
            NoopPageAbout.recovery(shown: shown, family: .forPage(shown))
        default:
            EmptyView()
        }
    }
}


struct NoopStrainPage: View {
    @Bindable var navigation: NoopNavigation
    let day: NoopDayRecord?
    @Environment(Repository.self) private var repo

    private var offset: Int { navigation.scoreDayOffset }
    /// The arrows and swipes: Today is the present cycle, so they never show its day twice.
    private var dayStep: Binding<Int> { NoopCycleDay.stepping($navigation.scoreDayOffset, shift: day?.cycleShift ?? 0) }
    private var metric: DailyMetric? { repo.days.last { $0.day == noopDayKey(offset, shift: day?.cycleShift ?? 0) } }
    private var strain: Double? { offset == 0 ? (day?.rings.strain ?? metric?.strain) : metric?.strain }
    private var recoveryForTarget: Double? { offset == 0 ? (day?.rings.recovery ?? metric?.recovery) : metric?.recovery }
    /// The day's target, on the strain scale: easier after a low recovery, harder after a high one.
    /// An installed strain model's own band comes first.
    private var target: ClosedRange<Double>? {
        guard let r = recoveryForTarget else { return nil }
        if let band = InstalledStrain.model?.targetBand21(recovery: r) {
            let lower = StrainScorer.effortValue(fromWhoopStrain: band.lowerBound) / 100
            let upper = StrainScorer.effortValue(fromWhoopStrain: band.upperBound) / 100
            return lower...upper
        }
        let mid = 0.2 + 0.4 * min(1, max(0, r / 100))
        return (mid - 0.08)...(mid + 0.08)
    }

    static let sections: [NoopPageSection] = [
        NoopPageSection(id: "hero", title: "Header", detail: "Follows your theme", topic: .headers),
        NoopPageSection(id: "hero-dials", title: "Header · Dials", detail: "One plain ring with a heavy figure, as Today's Dials", topic: .headers, onByDefault: false),
        NoopPageSection(id: "hero-donut", title: "Header · Donut", detail: "One thick ring, as Today's Donuts", topic: .headers, onByDefault: false),
        NoopPageSection(id: "hero-glance", title: "Header · Glance", detail: "A sphere of dots that lights up with the strain, and today's target on a dot meter", topic: .headers, onByDefault: false),
        NoopPageSection(id: "hero-glow", title: "Header · Glow", detail: "A ruler of the day's strain, with your target and a mark at now", topic: .headers, onByDefault: false),
        NoopPageSection(id: "hero-outline", title: "Header · Outline", detail: "One big ring in an outlined card, with your target striped on it", topic: .headers, onByDefault: false),
        NoopPageSection(id: "hero-neon", title: "Header · Neon", detail: "One big ring from ice blue to violet, with your target on its track", topic: .headers, onByDefault: false),
        NoopPageSection(id: "hero-gauge", title: "Header · Gauge", detail: "A gauge with the day's target and a needle", topic: .headers, onByDefault: false),
        NoopPageSection(id: "hero-day", title: "Header · Day", detail: "Today's heart rate wrapped round a ring", topic: .headers, onByDefault: false),
        NoopPageSection(id: "hero-heat", title: "Header · Heat", detail: "Heat rising as high as the strain", topic: .headers, onByDefault: false),
        NoopPageSection(id: "tiles", title: "Exercise and energy", detail: "The day's two figures", topic: .details),
        NoopPageSection(id: "trophies", title: String(localized: "Trophies"), detail: String(localized: "Big Days, with the next tier"), topic: .details),
        NoopPageSection(id: "timeline", title: "Timeline", detail: "What shaped this score today", topic: .details),
        NoopPageSection(id: "trends", title: "Trends", detail: "Strain and its parts as charts", topic: .details),
        NoopPageSection(id: "about", title: "About this page", detail: "What strain is and how to read this page", topic: .details)
    ]
    @State private var layout = NoopPageLayout(page: "strain", catalog: NoopStrainPage.sections)
    @State private var editing = NoopPageEditing()
    @AppStorage(NoopTheme.key) private var theme = NoopHeroFamily.noop
    private var shown: [String] { editing.active ? editing.draft : layout.order }

    private var level: Double { min(1, (strain ?? 0) / 100) }
    @ViewBuilder private var kitHero: some View {
        if let recipe = theme.recipe {
            let shift = day?.cycleShift ?? 0, before = repo.days.last { $0.day == noopDayKeyBefore(offset, shift: shift) }?.strain
            NoopKitHero(recipe: recipe, score: score, before: before.map { ($0 / 100, noopStrainText($0)) }, isYesterday: offset == 0 && shift == 0,
                        say: NoopPageSentence.strain(strain.map { $0 / 100 }, text: score.text, outOf: noopEffortScale == .whoop ? "21" : "100",
                                                     target: score.target, targetText: score.targetText))
        }
    }
    private var glowRuler: some View { NoopGlowStrainHero(score: score, isToday: offset == 0) }
    private var score: NoopHeroScore {
        let scale = noopEffortScale
        let factor = UnitFormatter.effortValue(100, scale: scale) / 100
        return NoopHeroScore(kind: .strain, fill: level, text: strain.map(noopStrainText), suffix: "",
                             target: target,
                             targetText: target.map { t in
                                 let lo = t.lowerBound * 100 * factor, hi = t.upperBound * 100 * factor
                                 return scale == .whoop ? String(format: "%.1f – %.1f", locale: AppLanguage.activeLocale, lo, hi) : "\(Int(lo.rounded())) – \(Int(hi.rounded()))"
                             })
    }

    var body: some View {
        NoopScreen(topInset: 56, columns: true) {
            VStack(alignment: .leading, spacing: 0) {
                NoopScorePageTitle(theme: .strain, title: "Strain", dayOffset: dayStep, jumpOffset: $navigation.scoreDayOffset,
                                   shift: day?.cycleShift ?? 0,
                                   share: .metric(.strain),
                                   ring: { date in
                                       repo.days.last { $0.day == Repository.localDayKey(date) }?.strain
                                           .map { (min(1, $0 / 100), theme.dayColor(.strain, $0)) }
                                   },
                                   back: { navigation.back(or: .today) })
                // Split, the score stays in view under its title before the fold while the rest scrolls after it.
                NoopEditableSections(layout: layout, editing: $editing, spacing: 0,
                                     leads: layout.order.first?.hasPrefix("hero") == true) { id in
                    section(id).noopOwnLook(id).noopThemeCards(theme, .of(id, page: .move), neon: .of(id))
                }
            }
            .noopKitTop()
        }
        // Share, on today only as in the title row, in the closed Duo's status column.
        .noopColumnActions { _ in
            if dayStep.wrappedValue == 0 { AuraShareIconButton(origin: .metric(.strain), upright: true) }
        }
        .noopEditBar($editing, layout: layout) { navigation.push(.settingsScores) }
        .environment(\.noopPageFamily, theme)
    }

    @NoopSectionBuilder
    private func section(_ id: String) -> AnyView {
        switch id {
        case "hero":
            NoopScoreHero(natural: theme == .glance || theme.lightsCards) {
                switch theme {
                case .dials: NoopDialsHero(score: score)
                case .donut: NoopDonutHero(score: score)
                case .glance: NoopGlanceHero(score: score)
                case .glow: glowRuler
                case .outline: NoopOutlineHero(score: score)
                case .neon: NoopNeonHero(score: score)
                case .kit: kitHero
                case .noop: NoopStrainHeat(level: level, value: strain, target: target)
                }
            }
            .id("strain-hero-\(offset)").transition(.opacity).modifier(NoopDaySwipe(offset: dayStep))
        case "hero-dials":
            NoopScoreHero { NoopDialsHero(score: score) }
                .id("dials-\(offset)").transition(.opacity).modifier(NoopDaySwipe(offset: dayStep))
        case "hero-donut":
            NoopScoreHero { NoopDonutHero(score: score) }
                .id("donut-\(offset)").transition(.opacity).modifier(NoopDaySwipe(offset: dayStep))
        case "hero-glance":
            NoopScoreHero(natural: true) { NoopGlanceHero(score: score) }
                .id("glance-\(offset)").transition(.opacity).modifier(NoopDaySwipe(offset: dayStep))
        case "hero-glow":
            NoopScoreHero(natural: true) { glowRuler }
                .id("glow-\(offset)").transition(.opacity).modifier(NoopDaySwipe(offset: dayStep))
        case "hero-outline":
            NoopScoreHero(natural: true) { NoopOutlineHero(score: score) }
                .id("outline-\(offset)").transition(.opacity).modifier(NoopDaySwipe(offset: dayStep))
        case "hero-neon":
            NoopScoreHero(natural: true) { NoopNeonHero(score: score) }
                .id("neon-\(offset)").transition(.opacity).modifier(NoopDaySwipe(offset: dayStep))
        case "hero-gauge":
            NoopScoreHero { NoopStrainGauge(level: level, value: strain, target: target) }
                .id("gauge-\(offset)").transition(.opacity).modifier(NoopDaySwipe(offset: dayStep))
        case "hero-day":
            NoopScoreHero {
                NoopStrainDayRing(points: offset == 0 ? (day?.ribbonPoints ?? []) : [],
                                  resting: day?.vitals.first { $0.key == "rhr" }?.value, value: strain)
            }
            .id("day-\(offset)").transition(.opacity).modifier(NoopDaySwipe(offset: dayStep))
        case "hero-heat":
            NoopScoreHero { NoopStrainHeat(level: level, value: strain, target: target) }
                .id("heat-\(offset)").transition(.opacity).modifier(NoopDaySwipe(offset: dayStep))
        case "tiles":
            NoopStrainFigures(day: day, offset: offset).padding(.bottom, NoopSpace.sectionGap)
        case "trophies":
            NoopTrophyStrip(ids: ["big-days"], note: "Big Days counts a day of Strain 14 or more, up to 3 days a week, so no single week can earn it.")
                .padding(.bottom, NoopSpace.sectionGap)
        case "timeline":
            NoopPageTimeline(kind: .strain, day: noopDayKey(offset, shift: day?.cycleShift ?? 0), navigation: navigation)
                .padding(.bottom, NoopSpace.sectionGap)
        case "trends":
            NoopTrendsList(navigation: navigation, ids: noopStrainIDs)
        case "about":
            NoopPageAbout.strain(shown: shown, family: .forPage(shown))
        default:
            EmptyView()
        }
    }
}

// MARK: Heroes

/// A glass sphere holding liquid to the score, its surface level as the phone tilts.
private struct NoopRecoverySphere: View {
    let fill: Double
    let color: Color
    let deep: Color
    let value: Double?

    @State private var level: Double = 0
    @State private var onScreen = true
    @State private var lastTilt: Double = 0
    @State private var slosh: Double = 0
    /// Whether this view holds the shared tilt sensor, so appear and disappear stay paired.
    @State private var holdsMotion = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let side = NoopPageHeroMetrics.heroSide
        NoopAnimatedTimeline(minimumInterval: 1.0 / 20.0, paused: !onScreen || reduceMotion) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 3600)
            let tilt = reduceMotion ? 0 : LiquidMotion.shared.tilt
            ZStack {
                Circle().fill(RadialGradient(colors: [color.opacity(0.10), Color.white.opacity(0.02)],
                                             center: .center, startRadius: 0, endRadius: side / 2))
                Rectangle()
                    .colorEffect(ShaderLibrary.noopLiquid(
                        .float2(CGSize(width: side, height: side)), .float(Float(t)), .float(Float(fill * level)),
                        .float(Float(-tan(tilt))), .float(Float(slosh + 0.3 * max(0, 1 - level))),
                        .float(1), .color(deep), .color(deep)))
                    .clipShape(Circle())
                // Light falls in from the top of the glass and fades with depth.
                Circle().fill(LinearGradient(colors: [color.opacity(0.55), color.opacity(0.0)],
                                             startPoint: .top, endPoint: .bottom))
                    .blendMode(.plusLighter)
                    .mask {
                        Rectangle().colorEffect(ShaderLibrary.noopLiquid(
                            .float2(CGSize(width: side, height: side)), .float(Float(t)), .float(Float(fill * level)),
                            .float(Float(-tan(tilt))), .float(Float(slosh + 0.3 * max(0, 1 - level))),
                            .float(1), .color(.white), .color(.white)))
                    }
                    .clipShape(Circle())
                // Glass: a rim, and a highlight across the upper left.
                Circle().strokeBorder(Color.white.opacity(0.16), lineWidth: 1.5)
                Circle().trim(from: 0.58, to: 0.72).stroke(Color.white.opacity(0.35), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .padding(14)
                VStack(spacing: 0) {
                    if let value {
                        HStack(alignment: .firstTextBaseline, spacing: 1) {
                            NoopCountUp(value: value, font: .outfit(NoopType.title1 + 14, weight: .light))
                            Text("%").noopCardFont(.outfit(NoopType.title3, weight: .light))
                        }
                        .foregroundStyle(NoopHTMLColor.ink)
                    } else {
                        Text("—").noopCardFont(.outfit(NoopType.title1 + 14, weight: .light)).foregroundStyle(.noopCardFaint)
                    }
                    Text("RECOVERED").noopCardFont(.sans(NoopType.eyebrow, weight: .semibold)).noopCapsTracking(1.4)
                        .foregroundStyle(NoopHTMLColor.inkSoft)
                }
                .shadow(color: .black.opacity(0.35), radius: 6)
            }
            .onChange(of: timeline.date) {
                let turn = abs(tilt - lastTilt)
                slosh = min(1.4, slosh * 0.94 + turn * 9)
                lastTilt = tilt
            }
        }
        .onAppear {
            if !holdsMotion { holdsMotion = true; LiquidMotion.shared.acquire() }
            if reduceMotion { level = 1 } else { withAnimation(.spring(response: 0.9, dampingFraction: 0.72)) { level = 1 } }
        }
        .onDisappear { if holdsMotion { holdsMotion = false; LiquidMotion.shared.release() } }
        .modifier(NoopSlotVisibility(onScreen: $onScreen))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(value.map { String(localized: "Recovery \(Int($0.rounded())) percent") } ?? String(localized: "Recovery not measured yet"))
    }
}

/// Heat rising inside a ring as high as the day's strain, the ring itself filled to it.
private struct NoopStrainHeat: View {
    let level: Double
    let value: Double?
    /// The day's target as ring fractions; nil draws none.
    var target: ClosedRange<Double>? = nil

    /// The ring sits inside the frame and hugs the heat disc: a grey track,
    /// a lighter stretch for today's target, a white tick at its middle, and the arc on the track.
    private static let line: CGFloat = 10
    private static let gap: CGFloat = 6

    var body: some View {
        let side = NoopPageHeroMetrics.heroSide
        let disc = side - 2 * (Self.line + Self.gap)
        NoopSlotClock(frameInterval: 1.0 / 15.0) { t, reveal in
            let shown = level * NoopRingValues.spring(reveal)
            ZStack {
                Circle().fill(Color.white.opacity(0.03)).frame(width: disc, height: disc)
                Rectangle()
                    .colorEffect(ShaderLibrary.noopHeat(.float2(CGSize(width: disc, height: disc)),
                                                        .float(Float(t)), .float(Float(shown))))
                    .frame(width: disc, height: disc)
                    .clipShape(Circle())
                Circle().inset(by: Self.line / 2).stroke(Color(hex: 0x32383D), lineWidth: Self.line)
                if let target {
                    Circle().inset(by: Self.line / 2).trim(from: target.lowerBound, to: target.upperBound)
                        .stroke(Color(hex: 0x5A5F62), style: StrokeStyle(lineWidth: Self.line, lineCap: .butt))
                        .rotationEffect(.degrees(-90))
                }
                Circle().inset(by: Self.line / 2).trim(from: 0, to: shown)
                    .stroke(AngularGradient(colors: [Color(hex: 0xF5B451), Color(hex: 0xFF6A3D)], center: .center,
                                            startAngle: .degrees(0), endAngle: .degrees(360 * max(shown, 0.01))),
                            style: StrokeStyle(lineWidth: Self.line, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                if let target {
                    Capsule().fill(.white)
                        .frame(width: 2.5, height: Self.line)
                        .offset(y: -(side - Self.line) / 2)
                        .rotationEffect(.degrees(360 * (target.lowerBound + target.upperBound) / 2))
                }
                VStack(spacing: 0) {
                    if let value {
                        NoopCountUp(value: value, format: { noopStrainText($0) },
                                    font: .outfit(NoopType.title1 + 14, weight: .light))
                            .foregroundStyle(NoopHTMLColor.ink)
                    } else {
                        Text("—").noopCardFont(.outfit(NoopType.title1 + 14, weight: .light)).foregroundStyle(.noopCardFaint)
                    }
                    Text("STRAIN").noopCardFont(.sans(NoopType.eyebrow, weight: .semibold)).noopCapsTracking(1.4)
                        .foregroundStyle(NoopHTMLColor.inkSoft)
                }
                .shadow(color: .black.opacity(0.4), radius: 6)
            }
            .frame(width: side, height: side)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(value.map { "Strain \(noopStrainText($0)) of \(UnitFormatter.effortScaleMax(noopEffortScale))" } ?? "No strain yet")
    }
}
