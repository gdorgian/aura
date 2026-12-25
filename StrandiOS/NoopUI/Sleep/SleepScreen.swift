import Foundation
import SwiftUI
import StrandDesign
import StrandAnalytics

struct NoopAct1Screens: View {
    var navigation: NoopNavigation
    /// The measured Rest record.
    let rest: NoopRestRecord
    /// The active device's charge for the header chip.
    var battery: Int? = nil
    @Environment(BehaviorStore.self) private var behavior
    @Environment(AppModel.self) private var model
    /// The firmware alarm on a 5.0/MG is unconfirmed upstream, so `armStrapAlarm` only sends it once the
    /// wearer allows it. Aura had no control for this and told every 5.0 wearer the strap was armed.
    @AppStorage(PuffinExperiment.defaultsKey) private var strapAlarm5Allowed = false
    @AppStorage(WakeTiming.phoneRingsKey) private var phoneRings = true

    @AppStorage("noop.schedule.kind") private var scheduleKind = "mostly-nights"
    /// The stage card as lanes under the night's heart rate rather than the stepped timeline.
    /// Nil until the first night's heart rate is read.
    @State private var nightHeart: [(time: Date, bpm: Double)]?
    @State private var nightHeartSettle: Int?
    @State private var selectedStage: Int?
    @State private var editingNight: NoopRestRecord.EditTarget?
    /// The shown night when one of its readings sits outside the wearer's usual range, worded (`NoopNightLabel`).
    @State private var unusualNight: NoopNightLabel?
    /// Outline: each stage's usual share of the night, sorted once per night and not at every redraw.
    @State private var usualShares: [ClosedRange<Double>]?
    @State private var openUnusual: NoopNightLabel?
    @State private var unusualAnswers = 0
    @State private var restLayout = NoopPageLayout(page: "rest", catalog: NoopAct1Screens.restSections)
    @State private var restEditing = NoopPageEditing()
    @SceneStorage("noop.act1.selected-bedtime") private var selectedBedtime = 2
    @SceneStorage("noop.act1.bedtime-committed") private var bedtimeCommitted = false
    /// The night held on the debt chart; nil shows the night the Sleep page is on.
    @State private var editingAlarm: NoopAlarmTarget?
    // Alarm plan kept outside BehaviorStore; read here so Tonight redraws when it changes.
    @AppStorage("alarm.extraSchedules") private var alarmExtrasRaw: Data = Data()
    @AppStorage("alarm.oneOff") private var alarmOneOffRaw: Double = 0
    @AppStorage("alarm.skippedWake") private var alarmSkippedRaw: Double = 0
    /// Set when this draws the debt or alarm sheet rather than the page under the shell.
    var sheetRoute: NoopRoute? = nil
    /// The route this draws, from the shell: Sleep as the fourth tab keeps the app's navigation while another
    /// page is in front. Nil outside the shell.
    var shownRoute: NoopRoute? = nil
    @Environment(\.noopPageInSheet) private var inSheet
    @Environment(\.noopTabRootPage) private var tabRootPage

    var body: some View {
        let _ = (alarmExtrasRaw, alarmOneOffRaw, alarmSkippedRaw)
        switch sheetRoute ?? shownRoute ?? navigation.route {
        case .rest:
            restScreen
        case .tonight:
            alarmScreen
        case .alarm:
            alarmScreen
        default:
            restScreen
        }
    }

    // MARK: - Rest

    private var restSectionsShown: [String] { restEditing.active ? restEditing.draft : restLayout.order }
    @AppStorage(NoopTheme.key) private var theme = NoopHeroFamily.noop
    /// A header added in Edit page is the page's ring; "Your sleep" then keeps only its reading.
    private var restHasOwnHeader: Bool { restSectionsShown.contains { $0.hasPrefix("hero") } }

    private var restScreen: some View {
        NoopScreen(topInset: 58, columns: true) {
            VStack(spacing: 0) {
                // The same top as Recovery and Strain: title, the day pill, the month sheet.
                NoopScorePageTitle(theme: .sleep, title: "Sleep", dayOffset: restDayStep, maxBack: NoopRestRecord.olderDays,
                                   shift: rest.todayLag, share: .sleep,
                                   ring: { date in
                    // The same nights the page steps through, each under the day it ended on, so the
                    // ring under a date is the night that date opens.
                    let key = Repository.localDayKey(date)
                    guard rest.needMin > 0,
                          let n = rest.slots.lazy.compactMap({ $0 }).first(where: { $0.dayKey == key })
                    else { return nil }
                    let fill = n.score.map { $0 / 100 } ?? n.asleepMin / rest.needMin(of: n)
                    return (min(1, fill), theme.dayColor(.sleep, min(1, fill) * 100))
                },
                                   // The same back as Recovery and Strain.
                                   // No chevron while Sleep is the fourth tab's own page.
                                   back: tabRootPage || navigation.isTabRoot ? nil : { navigation.back(or: .today) })
                if navigation.selectedRestDay == 0 { NoopJetLagDayLine() }

                // Split, the night (or a header ring) stays in view under the title before the fold while the
                // rest scrolls after it.
                NoopEditableSections(layout: restLayout, editing: $restEditing,
                                     leads: restLayout.order.first.map { $0.hasPrefix("hero") || $0.hasPrefix("night") } == true) { id in
                    Group {
                        if rest.phase == .loading, Self.restLoadingIDs.contains(id) {
                            restLoadingSection(id)
                        } else {
                            restSection(id)
                        }
                    }
                    .noopOwnLook(id)
                    .noopThemeCards(theme, .of(id, page: .night), neon: .of(id, page: .sleep))
                }
            }
            .noopKitTop()
        }
        // Share, on today only as in the title row, in the closed Duo's status column; the
        // title row then leaves it out (`NoopScorePageTitle`).
        .noopColumnActions { _ in
            if navigation.selectedRestDay == 0 {
                AuraShareIconButton(origin: .sleep, upright: true)
            }
        }
        .noopEditBar($restEditing, layout: restLayout) { navigation.push(.settingsSleep) }
        .environment(\.noopPageFamily, theme)
        .sheet(item: $editingNight) { edit in
            NoopSleepEditSheet(edit: edit).noopSheet()
        }
        .noopFrontTask(id: "\(restNight?.dayKey ?? "")|\(model.repo.refreshSeq)|\(unusualAnswers)") {
            var found: NoopNightLabel?
            if let day = restNight?.dayKey { found = await NoopNightLabel.unusual(wakeDay: day, repo: model.repo) }
            if found != unusualNight { unusualNight = found }
        }
        .sheet(item: $openUnusual) { label in
            NoopNightOutlierSheet(label: label, answer: { answer in
                NightOutlierStore.save(answer, wakeDay: label.wakeDay)
                unusualAnswers += 1
            }, openNight: nil)
            .noopFloatingSheet(height: NoopNightOutlierSheet.height)
        }
    }

    /// Rest's sections in their default order.
    static let restSections: [NoopPageSection] = [
        NoopPageSection(id: "night", title: "Your sleep", detail: "Last night against your need", topic: .night, look: "night"),
        NoopPageSection(id: "inbed", title: "In bed and asleep", detail: "Time in bed, asleep and awake, lights out to up", topic: .details),
        NoopPageSection(id: "hero-dials", title: "Header · Dials", detail: "One plain ring with a heavy figure, as Today's Dials", topic: .headers, onByDefault: false),
        NoopPageSection(id: "hero-donut", title: "Header · Donut", detail: "One thick ring, as Today's Donuts", topic: .headers, onByDefault: false),
        NoopPageSection(id: "hero-glance", title: "Header · Glance", detail: "A sphere of dots in the colour of the score, and your need on a dot meter", topic: .headers, onByDefault: false),
        NoopPageSection(id: "hero-glow", title: "Header · Glow", detail: "A ring of ticks lit to the score, with when you fell asleep and woke", topic: .headers, onByDefault: false),
        NoopPageSection(id: "hero-outline", title: "Header · Outline", detail: "One big ring in an outlined card, with when you fell asleep and woke", topic: .headers, onByDefault: false),
        NoopPageSection(id: "hero-neon", title: "Header · Neon", detail: "One big ring from lilac to blue, with when you fell asleep and woke", topic: .headers, onByDefault: false),
        NoopPageSection(id: "hero-aurora", title: "Header · Aurora", detail: "The night's lights in a dark disc", topic: .headers, onByDefault: false),
        NoopPageSection(id: "hero-glass", title: "Header · Glass", detail: "The night's stages settled in a glass", topic: .headers, onByDefault: false),
        NoopPageSection(id: "hero-ring", title: "Header · Ring", detail: "The night's stages in a ring that closes at your need", topic: .headers, onByDefault: false),
        NoopPageSection(id: "night-glass", title: "Sleep · Glass", detail: "The night as layered liquid, filled toward your need", topic: .night, onByDefault: false, look: "night"),
        NoopPageSection(id: "night-aurora", title: "Sleep · Aurora", detail: "The night as curtains of light, as tall as the sleep was deep", topic: .night, onByDefault: false, look: "night"),
        NoopPageSection(id: "night-dial", title: "Sleep · Dial", detail: "The night on a clock face, cut into its stages", topic: .night, onByDefault: false, look: "night"),
        NoopPageSection(id: "night-performance", title: "Sleep · Performance", detail: "One gauge of sleep against need, with stage rows", topic: .night, onByDefault: false, look: "night"),
        NoopPageSection(id: "night-ledger", title: "Sleep · Ledger", detail: "The night as plain figures over a stage strip", topic: .night, onByDefault: false, look: "night"),
        NoopPageSection(id: "seven", title: "Your last seven", detail: "Seven nights against your need", topic: .trends),
        NoopPageSection(id: "shape", title: "The shape of it", detail: "The night's stages on one timeline", topic: .stages, onByDefault: false),
        NoopPageSection(id: "shape-lanes", title: "Stages in lanes", detail: "Heart rate over one lane per stage", topic: .stages),
        NoopPageSection(id: "sleep-period", title: "Sleep period", detail: "In bed and asleep, with six reads of the night rated", topic: .stages, onByDefault: false),
        NoopPageSection(id: "sleep-stages", title: "Sleep stages", detail: "The night's stages to scrub, against your usual range", topic: .stages, onByDefault: false),
        NoopPageSection(id: "fall-asleep", title: "Time to fall asleep", detail: "Lying down to asleep, fast to late", topic: .details, onByDefault: false),
        NoopPageSection(id: "sleep-vitals", title: "Sleeping vitals", detail: "Heart rate, HRV, breathing and oxygen through the night", topic: .details, onByDefault: false),
        NoopPageSection(id: "sleep-needed", title: "Sleep needed", detail: "What the night asked of you, and why", topic: .details, onByDefault: false),
        NoopPageSection(id: "overtime", title: "Over time", detail: "Sleep debt, consistency and history", topic: .trends),
        NoopPageSection(id: "next", title: "Your next sleep", detail: "Evening journal and tonight", topic: .more),
        NoopPageSection(id: "timeline", title: "Timeline", detail: "What shaped this night", topic: .more),
        NoopPageSection(id: "trends", title: "Trends", detail: "Consistency, sleep score and each measure as a chart", topic: .trends),
        // Progress (17 Dec 2026): after the night's figures, never in the evening (no score to chase at bedtime).
        NoopPageSection(id: "trophies", title: String(localized: "Trophies"), detail: String(localized: "Full Nights and Clockwork, with the next tier"), topic: .more),
        NoopPageSection(id: "about", title: "About this page", detail: "What the sleep score is and how to read this page", topic: .more)
    ]

    @NoopSectionBuilder
    private func restSection(_ id: String) -> AnyView {
        switch id {
        case "timeline":
            NoopPageTimeline(kind: .sleep, day: restNight?.dayKey ?? Repository.localDayKey(Date()), navigation: navigation)
                .noopSectionGap(stacked: true)
        case "trends":
            NoopTrendsList(navigation: navigation, ids: noopSleepTrendIDs).noopSectionGap(stacked: true)
        case "about":
            NoopPageAbout.sleep(shown: restSectionsShown, family: .forPage(restSectionsShown)).noopSectionGap(stacked: true)
        case "trophies":
            // Mornings and days only: at bedtime a target to hit can keep a wearer awake.
            if (5..<20).contains(Calendar.current.component(.hour, from: Date())) {
                NoopTrophyStrip(ids: ["full-nights", "clockwork"]).noopSectionGap(stacked: true)
            }
        case "hero-ring":
            // Sleep's own ring on its own, whatever header style the page's "Your sleep" follows.
            if let night = restNight {
                let delta = NoopRestRecord.delta(asleepMin: night.asleepMin, needMin: rest.needMin(of: night))
                Act1SleepRing(
                    hours: NoopRestRecord.duration(night.asleepMin),
                    delta: delta.text,
                    progress: min(1, night.asleepMin / max(1, rest.needMin(of: night))),
                    selectedStage: selectedStage,
                    slices: night.slices,
                    needCaption: String(localized: "the ring closes at this night's need \u{00B7} \(NoopRestRecord.duration(rest.needMin(of: night)))"),
                    closes: delta.closes,
                    measured: true
                )
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
            }
        case "hero-dials", "hero-donut":
            if let night = restNight {
                let rated = min(1, night.score.map { $0 / 100 } ?? night.asleepMin / max(1, rest.needMin(of: night)))
                let score = NoopHeroScore(kind: .sleep, fill: rated, text: "\(Int((rated * 100).rounded()))")
                Group {
                    if id == "hero-dials" { NoopDialsHero(score: score) } else { NoopDonutHero(score: score) }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
            }
        case "hero-glance":
            // Drawn on a day with no night too, grey and unscored, so the day can still be swiped.
            restGlance(restNight)
                .padding(.vertical, 12)
                .id("glance-\(navigation.selectedRestDay)").transition(.opacity)
                .modifier(NoopDaySwipe(offset: restDayStep, maxBack: NoopRestRecord.olderDays))
        case "hero-glow":
            // Drawn on a day with no night too, as Glance's is.
            restGlow(restNight)
                .padding(.vertical, 12)
                .id("glow-\(navigation.selectedRestDay)").transition(.opacity)
                .modifier(NoopDaySwipe(offset: restDayStep, maxBack: NoopRestRecord.olderDays))
        case "hero-outline":
            restOutline(restNight)
                .padding(.vertical, 12)
                .id("outline-\(navigation.selectedRestDay)").transition(.opacity)
                .modifier(NoopDaySwipe(offset: restDayStep, maxBack: NoopRestRecord.olderDays))
        case "hero-neon":
            restNeon(restNight)
                .padding(.vertical, 12)
                .id("neon-\(navigation.selectedRestDay)").transition(.opacity)
                .modifier(NoopDaySwipe(offset: restDayStep, maxBack: NoopRestRecord.olderDays))
        case "hero-aurora", "hero-glass":
            if let night = restNight {
                Group {
                    if id == "hero-aurora" {
                        NoopSleepAuroraHero(night: night, needMin: rest.needMin(of: night), side: NoopPageHeroMetrics.heroSide)
                    } else {
                        NoopSleepGlassHero(night: night, needMin: rest.needMin(of: night))
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
            }
        case "night-aurora", "night-dial", "night-performance", "night-ledger", "night-glass":
            if let night = restNight {
                switch id {
                case "night-aurora": NoopSleepAuroraSection(night: night, needMin: rest.needMin(of: night))
                case "night-glass": NoopSleepGlassSection(night: night, needMin: rest.needMin(of: night))
                case "night-dial": NoopSleepDialSection(night: night, needMin: rest.needMin(of: night))
                case "night-performance": NoopSleepPerformanceSection(night: night, needMin: rest.needMin(of: night))
                default: NoopSleepLedgerSection(night: night, needMin: rest.needMin(of: night))
                }
            }
        case "night":
            VStack(spacing: NoopSpace.cardGap) {
                if rest.phase != .ready || restDayIsEmpty {
                    restAbsentCard(rest.phase).noopKitPanelBehind()
                } else {
                Button {  } label: {
                    restHero(restNight)
                }
                .buttonStyle(NoopHTMLPressStyle())
                .id("sleep-hero-\(navigation.selectedRestDay)").transition(.opacity)
                .modifier(NoopDaySwipe(offset: restDayStep, maxBack: NoopRestRecord.olderDays))
                // Only for a night outside the wearer's usual range: "is this normal?" is asked right here.
                if let unusual = unusualNight, unusual.wakeDay == restNight?.dayKey {
                    NoopNightLine(label: unusual) { openUnusual = unusual }
                        .transition(.opacity)
                }
                if let edit = restNight?.edit {
                    NoopActionButton(title: edit.userEdited ? "Edit sleep (edited)" : "Edit sleep",
                                     systemImage: "pencil", variant: .secondary, size: .medium) {
                        editingNight = edit
                    }
                }
                }
            }
        case "sleep-period":
            if let night = restNight { NoopSleepPeriodSection(night: night, needMin: rest.needMin(of: night)) }
        case "sleep-stages":
            if let night = restNight { NoopSleepStagesSection(night: night, history: rest.slots.compactMap { $0 }) }
        case "fall-asleep":
            if let night = restNight { NoopFallAsleepSection(night: night) }
        case "sleep-vitals":
            if let night = restNight, night.span != nil { NoopSleepVitalsSection(night: night) }
        case "sleep-needed":
            if let night = restNight { NoopSleepNeededSection(night: night, rest: rest, isLatest: restIsLatest) }
        case "inbed":
            if let bed = restNight?.bed {
                inBedCard(bed)
            }
        case "seven":
            VStack(spacing: NoopSpace.cardGap) {
                NoopSevenNightsCard(rest: rest, base: restStripBase, selected: restStripSelectedIndex) { back in
                    noopWithAnimation(NoopMotion.quick) {
                        navigation.selectedRestDay = back
                        selectedStage = nil
                    }
                }
                    .opacity(restAbsent ? 0.38 : 1)
                    .allowsHitTesting(!restAbsent)
            }
        case "shape-lanes":
            if let night = restNight, let runs = night.runs, let span = night.span, !runs.isEmpty {
                sleepLanesCard(window: night.window, stages: night.stages, runs: runs, span: span)
                    .task(id: night.dayKey) { await loadNightHeart(span, runs: runs) }
                    .opacity(restAbsent ? 0.38 : 1)
                    .allowsHitTesting(!restAbsent)
            }
        case "shape":
            VStack(spacing: NoopSpace.cardGap) {
                sleepShapeCard
                    .opacity(restAbsent ? 0.38 : 1)
                    .allowsHitTesting(!restAbsent)

                // Why a real night went the way it did needs a causes engine the app does not have;
                // production shows no door into an empty screen.
            }
        case "overtime":
            NoopLabeledSection(title: "Over time", color: NoopHTMLColor.nightLight,
                               topGap: NoopSpace.sectionGap - NoopSpace.cardGap) {
            VStack(spacing: NoopSpace.cardGap) {
                // Sleep debt is its Trends row and that sheet: one place for it.
                // The consistency figure is a Trends row; this is the page behind it: timing, drift and target.
                Act1LinkRow(
                    title: "Sleep rhythm",
                    detail: "Regularity, timing and your sleep need",
                    glyph: .clock
                ) { navigation.push(.rhythm) }
                .noopNeonTopic(.day)
                .opacity(restAbsent ? 0.38 : 1)
                .allowsHitTesting(!restAbsent)

                // Time asleep's one sheet, with the night's other measures as chips.
                Act1LinkRow(title: "Sleep history", detail: "Daily values, periods and recorded nights", glyph: .read) {
                    navigation.metricSheet = NoopMetricSheetRequest(metricID: NoopMetric.asleep.id, group: "sleep")
                }
                .noopNeonTopic(.sleep)
            }
            }
        case "next":
            NoopLabeledSection(title: "Your next sleep", color: NoopHTMLColor.nightLight,
                               topGap: NoopSpace.sectionGap - NoopSpace.cardGap) {
            VStack(spacing: NoopSpace.cardGap) {
                Act1LinkRow(title: "Evening journal",
                            detail: navigation.journalAnsweredToday > 0
                                ? String(localized: "\(navigation.journalAnsweredToday) logged today")
                                : String(localized: "Add context before your next sleep"),
                            glyph: .read) {
                    navigation.journalOpensOnAnswers = true
                    navigation.push(.journal)
                }
                .noopNeonTopic(.journal)

                // One compact row (tester, 27 Oct): the card is often moved to the top of the page, where
                // the old two-paragraph card with its own button took half the screen.
                Button { navigation.push(.tonight) } label: {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            NoopSectionLabel(isNightWorker ? "Before you sleep" : "Tonight", color: NoopAccent.page(NoopHTMLColor.blue).words)
                            if !activeBedtimes.isEmpty {
                                let pick = activeBedtimes[min(selectedBedtime, activeBedtimes.count - 1)]
                                if theme == .glow {
                                    Text("LIGHTS OUT BY")
                                        .noopCardFont(.sans(NoopType.caption, weight: .medium))
                                        .foregroundStyle(NoopHTMLColor.inkSoft)
                                    NoopDotFigure(text: pick.time.noopClock, pitch: 5, unit: NoopType.footnote)
                                        .foregroundStyle(NoopHTMLColor.ink)
                                        .padding(.vertical, 6)
                                } else {
                                    Text("Lights out by \(pick.time.noopClock)")
                                        .noopCardFont(.title(NoopType.title3, weight: .light))
                                        .foregroundStyle(NoopHTMLColor.ink)
                                }
                                Text("\(pick.length) before your \(alarmTime.noopClock) alarm.")
                                    .noopCardFont(.sans(NoopType.caption))
                                    .foregroundStyle(Color(hex: 0xB7C3C9))
                                    .lineLimit(1)
                            } else if model.wakeAlarmActive {
                                Text("Wake by \(alarmSetText.noopClock)")
                                    .noopCardFont(.title(NoopType.title3, weight: .light))
                                    .foregroundStyle(NoopHTMLColor.ink)
                                Text("Your alarm is set.")
                                    .noopCardFont(.sans(NoopType.caption))
                                    .foregroundStyle(Color(hex: 0xB7C3C9))
                            } else {
                                Text(alarmTonightTitle)
                                    .noopCardFont(.title(NoopType.title3, weight: .light))
                                    .foregroundStyle(NoopHTMLColor.ink)
                            }
                        }
                        Spacer(minLength: 4)
                        NoopA4CSSChevron(direction: .right, color: NoopAccent.page(NoopHTMLColor.blue).words)
                    }
                    .padding(.horizontal, NoopSpace.cardPadding)
                    .padding(.vertical, 13)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .noopCardGround(
                        NoopCSSLinearGradient(
                            colors: [NoopHTMLColor.blue.opacity(0.17), NoopHTMLColor.blue.opacity(0.03)]
                        )
                        .clipShape(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
                    )
                    .noopCardRim(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous).stroke(NoopHTMLColor.blue.opacity(0.3), lineWidth: 0.5))
                }
                .buttonStyle(NoopHTMLPressStyle())
                // Its title in the theme's letters, as the cards around it: Outline's are bold.
                .environment(\.noopOutlineFigures, true)
            }
            }
        default:
            EmptyView()
        }
    }

    /// The night's ring and its line. With no night, the same layout with stand-in figures: only ever hidden, for its size.
    private func restHero(_ night: NoopRestRecord.Night?) -> some View {
        VStack(spacing: 2) {
            if restHasOwnHeader {
                EmptyView()
            } else if let night {
                let delta = NoopRestRecord.delta(asleepMin: night.asleepMin, needMin: rest.needMin(of: night))
                // Rest's own ring first; the aurora and the glass are the other two heroes.
                // The header follows the theme; Rest's own ring is Aura's.
                let performance = min(1, night.asleepMin / max(1, rest.needMin(of: night)))
                // The number is the engine's sleep score; Noop's own ring below still closes at the need.
                let rated = min(1, night.score.map { $0 / 100 } ?? performance)
                let score = NoopHeroScore(kind: .sleep, fill: rated, text: "\(Int((rated * 100).rounded()))")
                switch theme {
                case .dials:
                    NoopDialsHero(score: score).frame(maxWidth: .infinity).padding(.vertical, 8)
                case .donut:
                    NoopDonutHero(score: score).frame(maxWidth: .infinity).padding(.vertical, 8)
                case .glance:
                    restGlance(night).padding(.vertical, 8)
                case .glow:
                    restGlow(night).padding(.vertical, 8)
                case .outline:
                    restOutline(night).padding(.vertical, 8)
                case .neon:
                    restNeon(night).padding(.vertical, 8)
                case .kit:
                    restKit(night).padding(.vertical, 8)
                case .noop:
                    Act1SleepRing(
                        hours: NoopRestRecord.duration(night.asleepMin),
                        delta: delta.text,
                        progress: performance,
                        selectedStage: selectedStage,
                        slices: night.slices,
                        needCaption: String(localized: "the ring closes at this night's need \u{00B7} \(NoopRestRecord.duration(rest.needMin(of: night)))"),
                        closes: delta.closes,
                        measured: true
                    )
                }
            } else {
                switch theme {
                case .noop: restStandInRing
                case .dials, .donut: Color.clear.frame(height: NoopPageHeroMetrics.heroSide).padding(.vertical, 8)
                case .glance: restStandInGlance.padding(.vertical, 8)
                case .glow: restStandInGlow.padding(.vertical, 8)
                case .outline: restStandInOutline.padding(.vertical, 8)
                case .neon: restStandInNeon.padding(.vertical, 8)
                case .kit: restKit(nil).environment(\.noopPageHidden, true).hidden().padding(.vertical, 8)
                }
            }

            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(night.map { restNightDate($0) + String(localized: "Asleep \($0.asleepWindow)")
                        + ($0.source.map { " · " + $0 } ?? "") } ?? selectedNight.window)
                        .noopCardFont(.sans(NoopType.caption, weight: .medium))
                        .foregroundStyle(.noopCardFaint)
                        .monospacedDigit()
                    Text(restRingRead.noopLocalized)
                        .noopCardFont(.sans(NoopType.subhead))
                        .foregroundStyle(NoopHTMLColor.inkSoft)
                        .multilineTextAlignment(.leading)
                    if night?.hrOnly == true {
                        Text("Read from heart rate alone, without movement, so this night is an estimate.")
                            .noopCardFont(.sans(NoopType.caption))
                            .foregroundStyle(.noopCardFaint)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 4)
            }
            .padding(.horizontal, NoopSpace.cardPadding)
            .padding(.vertical, 14)
            .noopCardGround(NoopHTMLColor.card, in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
            .noopCardRim(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous).stroke(NoopHTMLColor.border, lineWidth: 0.5))
            .padding(.top, 6)
        }
    }

    /// Glance's sphere and meter for a night; with no night, the same header grey and unscored.
    private func restGlance(_ night: NoopRestRecord.Night?) -> some View {
        let need = night.map { rest.needMin(of: $0) } ?? rest.needMin
        let rated = night.map { min(1, $0.score.map { $0 / 100 } ?? $0.asleepMin / max(1, need)) }
        return NoopGlanceHero(score: NoopHeroScore(kind: .sleep, fill: rated ?? 0, text: rated.map { "\(Int(($0 * 100).rounded()))" }),
                              night: NoopGlanceNight(asleepMin: night?.asleepMin, needMin: need, stage: night.flatMap { restGlanceStage($0) }))
    }

    /// The stage picked further down the page, as the header's meter shows it. Time awake is no part of the sleep
    /// the meter measures, so picking it changes nothing here.
    private func restGlanceStage(_ night: NoopRestRecord.Night) -> NoopGlanceNight.Stage? {
        guard let selectedStage, selectedStage > 0 else { return nil }
        let s = night.stages
        return NoopGlanceNight.Stage(
            name: [String(localized: "Awake"), String(localized: "Light"), String(localized: "REM"), String(localized: "Deep")][selectedStage],
            minutes: [s.awake, s.light, s.rem, s.deep][selectedStage], color: NoopTodayNightCard.stageColors[selectedStage])
    }

    /// Glance's place while the night is read: the real header, so its size is the same, hidden with its clocks at rest.
    private var restStandInGlance: some View {
        restGlance(nil).environment(\.noopPageHidden, true).hidden()
    }

    /// Glow's ticks for a night; with no night, the same header grey and unscored.
    private func restGlow(_ night: NoopRestRecord.Night?) -> some View {
        let r = restFigures(night)
        return NoopGlowSleepHero(score: r.rated, fellAsleep: r.fellAsleep, slept: r.slept, woke: r.woke)
    }

    /// Outline's big ring for a night; with no night, the same header grey and unscored.
    private func restOutline(_ night: NoopRestRecord.Night?) -> some View { restRing(night) }

    /// Neon's, the same.
    private func restNeon(_ night: NoopRestRecord.Night?) -> some View {
        let ring = restRing(night)
        return NoopNeonHero(score: ring.score, details: ring.details)
    }

    /// A recipe's, the same, with the night before on its ring.
    @ViewBuilder private func restKit(_ night: NoopRestRecord.Night?) -> some View {
        if let recipe = theme.recipe {
            let ring = restRing(night), before = night.flatMap { rest.before($0.dayKey)?.score }
            NoopKitHero(recipe: recipe, score: ring.score, before: before.map { (min(1, $0 / 100), "\(Int($0.rounded()))") },
                        isYesterday: navigation.selectedRestDay == 0, details: ring.details,
                        say: NoopPageSentence.sleep(asleep: night?.asleepMin, need: night.map { rest.needMin(of: $0) }, score: ring.score.text == nil ? nil : ring.score.fill * 100),
                        runs: night.map { $0.runs ?? NoopNeonStageBars.runs($0.slices ?? []) } ?? [])
        }
    }

    private func restRing(_ night: NoopRestRecord.Night?) -> NoopOutlineHero {
        let r = restFigures(night)
        return NoopOutlineHero(score: NoopHeroScore(kind: .sleep, fill: r.rated ?? 0, text: r.rated.map { "\(Int(($0 * 100).rounded()))" }, suffix: ""),
                               details: [.init(title: "Fell asleep", figure: r.fellAsleep), .init(title: "Asleep", figure: r.slept),
                                         .init(title: "Woke up", figure: r.woke)])
    }

    /// A night's score, 0…1, and its times as the headers write them.
    private func restFigures(_ night: NoopRestRecord.Night?) -> (rated: Double?, fellAsleep: String?, slept: String?, woke: String?) {
        let rated = night.map { min(1, $0.score.map { $0 / 100 } ?? $0.asleepMin / max(1, rest.needMin(of: $0))) }
        let edges = night?.bed.map { ($0.fellAsleep, $0.finalWake) } ?? night?.span.map { ($0.lowerBound, $0.upperBound) }
        return (rated, edges.map { AppClock.hourMinute($0.0) }, night.map { NoopRestRecord.duration($0.asleepMin) },
                edges.map { AppClock.hourMinute($0.1) })
    }

    private var restStandInGlow: some View {
        restGlow(nil).environment(\.noopPageHidden, true).hidden()
    }

    private var restStandInOutline: some View {
        restOutline(nil).environment(\.noopPageHidden, true).hidden()
    }

    private var restStandInNeon: some View {
        restNeon(nil).environment(\.noopPageHidden, true).hidden()
    }

    private var restStandInRing: some View {
        Act1SleepRing(
            hours: selectedNight.hours,
            delta: selectedNight.delta,
            progress: min(1, selectedNight.value / 7.083),
            selectedStage: selectedStage
        )
    }

    /// The page's blocks while the record is read, each at the size it will have, so nothing moves down when the night
    /// arrives. The first card stands where the ring, its line and the edit button will.
    @NoopSectionBuilder
    private func restLoadingSection(_ id: String) -> AnyView {
        switch id {
        case "night":
            VStack(spacing: NoopSpace.cardGap) {
                restHero(nil)
                NoopActionButton(title: "Edit sleep", systemImage: "pencil", variant: .secondary, size: .medium) {}
            }
            .hidden()
            .overlay { restAbsentCard(.loading) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Loading"))
        case "hero-ring":
            restStandInRing.frame(maxWidth: .infinity).padding(.vertical, 12).hidden()
        case "hero-glance":
            restStandInGlance.padding(.vertical, 12)
        case "hero-glow":
            restStandInGlow.padding(.vertical, 12)
        case "hero-outline":
            restStandInOutline.padding(.vertical, 12)
        case "hero-neon":
            restStandInNeon.padding(.vertical, 12)
        case "hero-dials", "hero-donut", "hero-aurora", "hero-glass":
            Color.clear.frame(height: NoopPageHeroMetrics.heroSide).padding(.vertical, 12)
        case "inbed":
            if let bed = Self.standInBed {
                inBedCard(bed).hidden().overlay { restLoadingCard("In bed and asleep") }
            }
        default:
            sleepLanesCard(window: selectedNight.window, stages: .init(deep: 94, rem: 108, light: 222, awake: 8), runs: [],
                           span: Date(timeIntervalSince1970: 0)...Date(timeIntervalSince1970: 26_820))
                .hidden().overlay { restLoadingCard("Stages in lanes") }
        }
    }

    /// The blocks that are not there until the record is read; the others draw by themselves.
    private static let restLoadingIDs: Set<String> = ["night", "hero-ring", "hero-dials", "hero-donut", "hero-glance", "hero-glow", "hero-outline", "hero-neon", "hero-aurora", "hero-glass",
                                                      "inbed", "shape-lanes"]

    /// Eight hours in bed with some time awake: the card's usual three lines of figures and its sentence.
    private static let standInBed = NoopRestRecord.Bed(segments: [SleepInterval(stage: .light, start: 900, end: 14_000),
                                                                  SleepInterval(stage: .light, start: 15_000, end: 28_000)],
                                                       start: Date(timeIntervalSince1970: 0), end: Date(timeIntervalSince1970: 28_800))

    private func restLoadingCard(_ title: String) -> some View {
        NoopSectionLabel(title)
            .padding(.horizontal, NoopSpace.cardPadding)
            .padding(.top, 17)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .noopCardGround(NoopHTMLColor.card, in: RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous))
            .noopCardRim(RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous).stroke(NoopHTMLColor.border, lineWidth: 0.5))
    }

    /// Time asleep against time in bed. Lying awake before sleep and staying in bed after the final waking
    /// are shown as what they are, not folded into the night's sleep.
    private func inBedCard(_ bed: NoopRestRecord.Bed) -> some View {
        let clock = AppClock.hourMinuteFormatter()
        let span = max(1, bed.outOfBed.timeIntervalSince(bed.inBed))
        func x(_ d: Date) -> CGFloat { CGFloat(d.timeIntervalSince(bed.inBed) / span) }
        let awakeTint = Color.white.opacity(0.16)
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                NoopSectionLabel("In bed and asleep")
                Spacer()
                Text("\(Int((bed.efficiency * 100).rounded()))% of it asleep")
                    .noopCardFont(.sans(NoopType.eyebrow))
                    .foregroundStyle(.noopCardFaint)
                NoopFixedChevron(direction: .right, color: NoopHTMLColor.chevronDim)
            }
            .noopKitHead(inset: NoopSpace.cardPadding)

            HStack(alignment: .top, spacing: 0) {
                inBedFigure("Asleep", NoopRestRecord.duration(bed.asleepMin), color: NoopHTMLColor.nightLight)
                inBedFigure("In bed", NoopRestRecord.duration(bed.inBedMin), color: NoopHTMLColor.ink)
                inBedFigure("Awake in bed", NoopRestRecord.duration(bed.awakeMin), color: theme == .neon ? NoopHTMLColor.copy : NoopHTMLColor.muted)
            }

            VStack(spacing: 7) {
                if let recipe = theme.recipe, recipe.dotted {
                    NoopKitDotShares(parts: [(Double(x(bed.fellAsleep)), NoopKitDots.missing), (Double(x(bed.finalWake) - x(bed.fellAsleep)), recipe.tone(.night)),
                                             (Double(1 - x(bed.finalWake)), NoopKitDots.missing)])
                } else {
                GeometryReader { proxy in
                    let w = proxy.size.width
                    ZStack(alignment: .leading) {
                        Capsule().fill(awakeTint)
                        Capsule()
                            .fill(LinearGradient(colors: [Color(hex: 0xA9B6E8), Color(hex: 0x6E7DB8)],
                                                 startPoint: .leading, endPoint: .trailing))
                            .frame(width: max(6, w * (x(bed.finalWake) - x(bed.fellAsleep))))
                            .offset(x: w * x(bed.fellAsleep))
                    }
                }
                .frame(height: 10)
                }
                HStack(alignment: .top) {
                    inBedMoment("In bed", clock.string(from: bed.inBed), alignment: .leading)
                    Spacer(minLength: 4)
                    inBedMoment("Asleep", clock.string(from: bed.fellAsleep), alignment: .leading)
                    Spacer(minLength: 4)
                    inBedMoment("Woke", clock.string(from: bed.finalWake), alignment: .trailing)
                    Spacer(minLength: 4)
                    inBedMoment("Up", clock.string(from: bed.outOfBed), alignment: .trailing)
                }
            }

            Text(inBedRead(bed))
                .noopCardFont(.sans(NoopType.caption))
                .foregroundStyle(NoopHTMLColor.inkSoft)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, NoopSpace.cardPadding)
        .padding(.top, 16)
        .padding(.bottom, 15)
        .noopCardGround(NoopHTMLColor.card, in: RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous))
        .noopCardRim(RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous).stroke(NoopHTMLColor.border, lineWidth: 0.5))
        .noopKitHeaded()
        .contentShape(Rectangle())
        // The night's figures over time open the shared metric sheet on sleep.
        .noopPressableCard { navigation.metricSheet = NoopMetricSheetRequest(metricID: "asleep", group: "sleep") }
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens your sleep over time")
    }

    private func inBedFigure(_ label: String, _ value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            if theme.lightsCards {
                NoopDotFigure(text: value.noopLocalized, pitch: 3, unit: NoopType.eyebrow).foregroundStyle(theme.recipe?.dotted == true ? NoopHTMLColor.ink : color)
            } else {
                Text(value.noopLocalized)
                    .noopCardFont(.outfit(NoopType.title3, weight: .regular))
                    .foregroundStyle(color)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            // A long label ("Бодрствование в постели") wraps under its own value.
            Text(label.noopLocalized)
                .noopCardFont(.sans(NoopType.eyebrow))
                .foregroundStyle(.noopCardFaint)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        // A gap the value never fills, so three long durations ("6 ч 49 мин") cannot run into each other.
        .padding(.trailing, NoopSpace.s)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func inBedMoment(_ label: String, _ time: String, alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 1) {
            Text(time.noopLocalized)
                .noopCardFont(.sans(NoopType.caption, weight: .semibold))
                .foregroundStyle(NoopHTMLColor.ink)
                .monospacedDigit()
            Text(label.noopLocalized)
                .noopCardFont(.sans(NoopType.eyebrow))
                .foregroundStyle(.noopCardFaint)
        }
    }

    /// One plain sentence on where the awake time went.
    private func inBedRead(_ bed: NoopRestRecord.Bed) -> String {
        var parts: [String] = []
        if bed.latencyMin >= 1 { parts.append(String(localized: "\(NoopRestRecord.duration(bed.latencyMin)) to fall asleep")) }
        if bed.interruptionsMin >= 1 { parts.append(String(localized: "\(NoopRestRecord.duration(bed.interruptionsMin)) awake in the night")) }
        if bed.afterWakeMin >= 1 { parts.append(String(localized: "\(NoopRestRecord.duration(bed.afterWakeMin)) in bed after waking")) }
        guard !parts.isEmpty else { return String(localized: "Asleep from lights out to getting up.") }
        let list = parts.formatted(.list(type: .and).locale(AppLanguage.activeLocale))
        let capped = list.noopCapitalizedFirst
        return String(localized: "\(capped). Only the time asleep counts toward your need.")
    }

    /// In Neon the night's chart lies under the moon, as on Today, and the stages' rows on a calm card of their own.
    @ViewBuilder private var sleepShapeCard: some View {
        if theme == .neon, restHasTimeline, let night = restNight {
            NoopNeonNightCard(title: String(localized: "The shape of it"), figure: NoopRestRecord.duration(night.asleepMin),
                              fellAsleep: restAxis.first, woke: restAxis.last, need: nil,
                              runs: night.runs ?? NoopNeonStageBars.runs(night.slices ?? []), selected: selectedStage, end: .none)
                .accessibilityElement(children: .combine)
        }
        shapeCard
    }

    private var shapeCard: some View {
        let drawn = theme == .neon && restHasTimeline && restNight != nil
        return VStack(alignment: .leading, spacing: 13) {
                if !drawn {
                HStack(alignment: .firstTextBaseline) {
                    NoopSectionLabel("The shape of it")
                    Spacer()
                    Text(restNight?.window ?? (""))
                        .noopCardFont(.sans(NoopType.eyebrow))
                        .foregroundStyle(.noopCardFaint)
                        .monospacedDigit()
                }
                }
                // The verdict line is written per night for the example person only; there is no
                // approved template for a real night yet, so production omits it (listed for design).

                if restNight != nil {
                    if drawn {
                        EmptyView()
                    } else if restHasTimeline {
                        VStack(spacing: 7) {
                            NoopStageTimeline(slices: restNight?.slices ?? [],
                                              colors: theme.recipe?.stageColors ?? NoopTodayNightCard.stageColors(neon: theme == .neon), selected: selectedStage)
                                .frame(height: 96)
                            HStack {
                                Text(restAxis[0]); Spacer()
                                Text(restAxis[1]); Spacer()
                                Text(restAxis[2]); Spacer()
                                Text(restAxis[3])
                            }
                            .noopCardFont(.sans(NoopType.eyebrow)).monospacedDigit()
                            .foregroundStyle(.noopCardFaint)
                        }
                    } else {
                        Act1StageStrip(selectedStage: selectedStage, minutes: restStageMinutes)
                            .frame(height: 10)
                            .clipShape(Capsule())
                    }
                    stageRows
                    Text(selectedStage == nil
                         ? restStageCaption
                         : String(localized: "Showing \([String(localized: "awake"), String(localized: "light"), String(localized: "REM"), String(localized: "deep")][selectedStage!]) only. Tap again to show all."))
                        .noopCardFont(.sans(NoopType.eyebrow))
                        .foregroundStyle(.noopCardFaint)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.leading, 4)
                }
        }
        .padding(.horizontal, 17)
        .padding(.top, 17)
        .padding(.bottom, 15)
        .noopCardGround(NoopHTMLColor.card, in: RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous), inset: 17)
        .noopCardRim(RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous).stroke(NoopHTMLColor.border, lineWidth: 0.5))
    }

    /// The night as four lanes, awake to deep, under its heart rate; tapping a lane picks that stage
    /// out of the night (its own section since 25 Oct 2026; it was a tab of the timeline before).
    private func sleepLanesCard(window: String, stages: NoopRestRecord.StageMinutes, runs: [NoopRestRecord.StageRun],
                                span: ClosedRange<Date>) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(alignment: .firstTextBaseline) {
                NoopSectionLabel("Stages in lanes")
                Spacer()
                Text(window.noopLocalized)
                    .noopCardFont(.sans(NoopType.eyebrow))
                    .foregroundStyle(.noopCardFaint)
                    .monospacedDigit()
            }
            .noopKitHead(inset: 17)
            VStack(spacing: 7) {
                NoopSleepLanes(runs: runs, span: span, minutes: stages, heart: nightHeart,
                               settledMinutes: nightHeartSettle,
                               selected: $selectedStage)
                HStack {
                    Text(restAxis[0]); Spacer()
                    Text(restAxis[1]); Spacer()
                    Text(restAxis[2]); Spacer()
                    Text(restAxis[3])
                }
                .noopCardFont(.sans(NoopType.eyebrow)).monospacedDigit()
                .foregroundStyle(.noopCardFaint)
                .padding(.horizontal, 12)
            }
        }
        .padding(.horizontal, 17)
        .padding(.top, 17)
        .padding(.bottom, 15)
        .noopCardGround(NoopHTMLColor.card, in: RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous), inset: 17)
        .noopCardRim(RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous).stroke(NoopHTMLColor.border, lineWidth: 0.5))
        .noopKitHeaded()
    }

    private func loadNightHeart(_ span: ClosedRange<Date>, runs: [NoopRestRecord.StageRun]) async {
        let series = await model.repo.timelineSeries(metric: .hr, from: Int(span.lowerBound.timeIntervalSince1970),
                                                     to: Int(span.upperBound.timeIntervalSince1970), targetPoints: 320)
        let heart = series.points.map { (time: $0.date, bpm: $0.value) }
        nightHeart = heart
        // Counted from falling asleep to the final waking, so time lying awake in bed does not count.
        let start = span.lowerBound.timeIntervalSince1970
        let length = span.upperBound.timeIntervalSince1970 - start
        let asleep = runs.filter { $0.stage != 0 }
        nightHeartSettle = asleep.first.flatMap { first in
            asleep.last.flatMap { last in
                NightHeartSettle.minutes(heart: heart.map { (time: $0.time.timeIntervalSince1970, bpm: $0.bpm) },
                                         asleep: start + first.from * length, woke: start + last.to * length)
            }
        }
    }

    private var stageRows: some View {
        let rows: [(String, String, Double, Int, Color)]
        // Outline marks each stage's usual share of the night on its bar, on the bars' own scale.
        var usual: [Int: ClosedRange<Double>] = [:]
        if theme.outlines, let m = restStageMinutes, let shares = usualShares {
            let part = 0.88 * (m.asleep + m.awake) / max(1, m.deep, m.rem, m.light, m.awake)
            for (stage, share) in shares.enumerated() { usual[stage] = min(1, share.lowerBound * part)...min(1, share.upperBound * part) }
        }
        if let m = restStageMinutes {
            // The prototype's row widths are hand-set; here each is scaled against the night's
            // longest stage, with the longest drawn at the prototype's widest (88%).
            let longest = max(1, m.deep, m.rem, m.light, m.awake)
            func w(_ v: Double) -> Double { 0.88 * v / longest }
            rows = [
                ("Deep", NoopRestRecord.duration(m.deep), w(m.deep), 3, Color(hex: 0x5D6BC4)),
                ("REM", NoopRestRecord.duration(m.rem), w(m.rem), 2, Color(hex: 0x4FB8E8)),
                ("Light", NoopRestRecord.duration(m.light), w(m.light), 1, NoopHTMLColor.nightLight),
                ("Awake", NoopRestRecord.duration(m.awake), w(m.awake), 0, Color.white.opacity(0.22))
            ]
        } else {
            rows = [
                ("Deep", "1h 34m", 0.61, 3, Color(hex: 0x5D6BC4)),
                ("REM", "1h 48m", 0.70, 2, Color(hex: 0x4FB8E8)),
                ("Light", "3h 42m", 0.88, 1, NoopHTMLColor.nightLight),
                ("Awake", "8m", 0.07, 0, Color.white.opacity(0.22))
            ]
        }
        return VStack(spacing: 3) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, item in
                let own = theme == .neon ? NoopNeonStageBars.colors : theme.recipe?.stageColors
                let row = own.map { (item.0, item.1, item.2, item.3, $0[item.3]) } ?? item
                let selected = selectedStage == row.3
                let dimmed = selectedStage != nil && !selected
                Button {
                    withAnimation(NoopMotion.quick) {
                        selectedStage = selected ? nil : row.3
                    }
                } label: {
                    HStack(spacing: 10) {
                        RoundedRectangle(cornerRadius: 3, style: .continuous).fill(row.4).frame(width: 10, height: 10)
                        Text(row.0).frame(width: 40, alignment: .leading)
                        if theme.outlines {
                            NoopOutlineBar(fill: row.2, color: row.3 == 0 && theme == .outline ? Color.white.opacity(0.45) : row.4, aim: usual[row.3])
                        } else {
                            GeometryReader { proxy in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(Color.white.opacity(0.06))
                                    Capsule().fill(row.4).frame(width: proxy.size.width * row.2)
                                }
                            }
                            .frame(height: 6)
                        }
                        Text(row.1).frame(width: 54, alignment: .trailing).foregroundStyle(NoopHTMLColor.ink)
                    }
                    .noopCardFont(.sans(NoopType.caption, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? NoopHTMLColor.ink : NoopHTMLColor.copy)
                    .padding(.horizontal, 6)
                    .frame(height: 31)
                    .background(selected ? Color.white.opacity(0.06) : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .opacity(dimmed ? 0.45 : 1)
                }
                .buttonStyle(NoopPlainHitStyle())
            }
        }
        .task(id: "\(theme.rawValue)|\(restNight?.dayKey ?? "")|\(rest.slots.count { $0 != nil })") {
            usualShares = theme.outlines
                ? restNight.flatMap { NoopSleepStagesSection.typical($0, history: rest.slots.compactMap { $0 }) } : nil
        }
    }

    // MARK: - Tonight

    /// Lights out, counted back from the next alarm: on top of the alarm sheet once Aura knows how long
    /// you take to fall asleep (it was the Tonight page until 8 Nov 2026).
    private var lightsOutSection: some View {
        VStack(spacing: 0) {
                if !activeBedtimes.isEmpty {
                    VStack(spacing: 9) {
                        Text("LIGHTS OUT BY")
                            .noopCardFont(.sans(NoopType.caption, weight: .semibold))
                            .noopCapsTracking(1.25)
                            .foregroundStyle(.noopCardFaint)
                        Text(activeBedtimes[selectedBedtime].time.noopClock)
                            .font(NoopHTMLFont.act1Outfit200(82))
                            .tracking(-3.69)
                            .monospacedDigit()
                            .frame(minHeight: 77.08, alignment: .top)
                            .offset(y: -13)
                        Text("\(activeBedtimes[selectedBedtime].length) before your \(alarmTime.noopClock) alarm")
                            .noopCardFont(.sans(NoopType.subhead))
                            .foregroundStyle(NoopHTMLColor.copy)
                            .monospacedDigit()
                    }
                    .padding(.top, 6)
                    .padding(.bottom, 26)
                }

                VStack(spacing: 10) {
                    if !activeBedtimes.isEmpty {
                        HStack(spacing: 6) {
                            ForEach(Array(activeBedtimes.enumerated()), id: \.offset) { index, stop in
                                let selected = index == selectedBedtime
                                Button {
                                    selectedBedtime = index
                                    bedtimeCommitted = false
                                } label: {
                                    VStack(spacing: 4) {
                                        Text(stop.time.noopClock.noopLocalized)
                                            .noopCardFont(.sans(NoopType.footnote, weight: .semibold))
                                            .foregroundStyle(selected ? NoopHTMLColor.ink : NoopHTMLColor.copy)
                                        Text(stop.length.noopLocalized)
                                            .noopCardFont(.sans(NoopType.eyebrow))
                                            .foregroundStyle(selected ? AnyShapeStyle(.noopAct(NoopHTMLColor.blue)) : AnyShapeStyle(.noopCardFaint))
                                    }
                                    .padding(.horizontal, 4)
                                    .padding(.top, 11)
                                    .padding(.bottom, 10)
                                    .frame(maxWidth: .infinity)
                                    .background(selected ? NoopAccent.page(NoopHTMLColor.blue).words.opacity(0.16) : Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous).stroke(selected ? NoopAccent.page(NoopHTMLColor.blue).words.opacity(0.55) : NoopHTMLColor.border, lineWidth: 0.5))
                                }
                                .buttonStyle(NoopPlainHitStyle())
                            }
                        }

                        if !activeBedtimes[selectedBedtime].note.isEmpty {
                        Text(activeBedtimes[selectedBedtime].note)
                            .font(NoopHTMLFont.serif(16.5))
                            .foregroundStyle(NoopHTMLColor.inkSoft)
                            .noopAct1LineBox(fontSize: 16.5, ratio: 1.45)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 2)
                            .padding(.top, 2)
                            .padding(.bottom, 6)
                        }

                        VStack(spacing: 0) {
                        // Only shown if an in-bed-to-sleep interval becomes available. The current
                        // detected session timeline alone cannot supply that measurement.
                        tonightReason(String(localized: "Your baseline \u{00B7} \(NoopRestRecord.duration(rest.needMin))"), note: "", value: "")
                        Divider().overlay(NoopHTMLColor.border).frame(height: 0.5)
                        if let latency = rest.latencyMin {
                            tonightReason(String(localized: "Falling asleep \u{00B7} \(NoopRestRecord.duration(latency))"), note: "", value: "")
                        }
                        
                        }
                        .padding(.horizontal, NoopSpace.cardPadding)
                        .padding(.vertical, 6)
                        .noopCardGround(NoopHTMLColor.card, in: RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous))
                        .noopCardRim(RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous).stroke(NoopHTMLColor.border, lineWidth: 0.5))
                    }
                }
        }
    }

    /// `title` arrives translated (it carries a duration); `note` and `value` are catalog keys.
    private func tonightReason(_ title: String, note: String, value: String, blue: Bool = false) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).noopCardFont(.sans(NoopType.footnote, weight: .semibold))
                if !note.isEmpty {
                Text(note.noopLocalized)
                    .noopCardFont(.sans(NoopType.caption))
                    .foregroundStyle(NoopHTMLColor.copy)
                    .noopAct1LineBox(fontSize: 12, ratio: 1.5)
                }
            }
            Spacer(minLength: 6)
            Text(value.noopLocalized)
                .noopCardFont(.outfit(NoopType.body))
                .foregroundStyle(blue ? AnyShapeStyle(.noopAct(NoopHTMLColor.blue)) : AnyShapeStyle(.noopCardFaint))
        }
        .frame(minHeight: 68)
    }

    // MARK: - Why

    // MARK: - Debt

    // MARK: - Context and helpers

    private var selectedNightOffset: Int {
        min(max(navigation.selectedRestDay, 0), Self.nights.count - 1)
    }

    private var selectedNightIndex: Int {
        Self.nights.count - 1 - selectedNightOffset
    }

    private var selectedNight: Act1Night {
        let base = Self.nights[selectedNightIndex]
        guard isNightWorker else { return base }
        let latest = selectedNightOffset == 0
        return Act1Night(
            day: base.day,
            date: base.date,
            shortDate: latest ? "that sleep" : base.shortDate,
            value: base.value,
            hours: base.hours,
            window: Self.nightWindows[selectedNightIndex],
            verdict: base.verdict,
            delta: base.delta,
            reason: latest
                ? "Asleep 22 minutes faster than usual — that's most of it. The room warmed up after 1pm."
                : base.reason,
            whyHeadline: latest ? "You slept well, for a day sleep." : base.whyHeadline,
            whyParagraphOne: latest
                ? "You were asleep by 08:10 — twenty-two minutes faster than you usually manage after a shift — and your deep sleep arrived in the first ninety minutes instead of after two hours."
                : base.whyParagraphOne,
            whyParagraphTwo: latest
                ? "One thing cost you: from about 1pm your skin ran 0.4°C warmer than a normal sleep and you surfaced twice, briefly. On past day sleeps that pattern has been the afternoon getting into the room, not you."
                : base.whyParagraphTwo,
            axis: ["08:10", "10:30", "13:00", "15:22"],
            warmestLabel: "13:00 — warmest",
            causes: Self.nightShiftCauses
        )
    }

    // MARK: - Rest, measured (production shell)

    /// True when the production record has no night to show: the cards below the hero render at
    /// 38 % and do not respond, per the spec's empty state.
    private var restAbsent: Bool { rest.phase != .ready }

    /// Today shows the newest night until tonight's exists (after midnight, before waking). A step back
    /// from it then skips the day whose night Today is already showing, and a step forward onto that
    /// day lands on Today, so the arrows and the swipe never show one night twice. A jump from the
    /// calendar goes exactly where it was sent.
    private var restDayStep: Binding<Int> {
        Binding(get: { navigation.selectedRestDay }, set: { new in
            let old = navigation.selectedRestDay
            let shownByToday = rest.todayLag
            guard abs(new - old) == 1, shownByToday > 0 else {
                navigation.selectedRestDay = new
                return
            }
            if old == 0, new == 1 { navigation.selectedRestDay = min(6, shownByToday + 1) }
            else if new == shownByToday { navigation.selectedRestDay = 0 }
            else { navigation.selectedRestDay = new }
        })
    }

    /// A day before the last seven: its night comes from the record's older nights, and the strip shows its week.
    private var olderNightRequested: Bool { navigation.selectedRestDay >= rest.slots.count }

    private var olderNight: NoopRestRecord.Night? {
        guard let day = Calendar.current.date(byAdding: .day, value: -navigation.selectedRestDay,
                                              to: Calendar.current.startOfDay(for: Date())) else { return nil }
        return rest.older[Repository.localDayKey(day)]
    }

    /// The strip slot the header, ring and shape card describe: the requested day when it holds a
    /// night, otherwise the newest slot with one (nil when the week holds none).
    private var restSelectedIndex: Int? {
        if olderNightRequested { return nil }
        let requested = rest.slots.count - 1 - max(0, navigation.selectedRestDay)
        if rest.slots.indices.contains(requested), rest.slots[requested] != nil { return requested }
        return rest.newestIndex
    }

    /// The asked-for day holds no night. Today shows the present day's night only (`NoopRestRecord.current`).
    private var restDayIsEmpty: Bool {
        guard navigation.selectedRestDay > 0 else { return rest.slots.last.flatMap { $0 } == nil && rest.current == nil }
        if olderNightRequested { return olderNight == nil }
        let requested = rest.slots.count - 1 - navigation.selectedRestDay
        return !rest.slots.indices.contains(requested) || rest.slots[requested] == nil
    }

    /// The night on screen: the selected slot's, or the newest night on record when the week is empty.
    private var restNight: NoopRestRecord.Night? {
        if restDayIsEmpty { return nil }
        if olderNightRequested { return olderNight }
        if let index = restSelectedIndex { return rest.slots[index] }
        return rest.latest
    }

    /// Today can show an older night: it says which one.
    private func restNightDate(_ night: NoopRestRecord.Night) -> String {
        guard night.dayKey != Repository.localDayKey(Date()) else { return "" }
        guard let date = Repository.dayKeyDate(night.dayKey) else { return "" }
        return date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)) + " · "
    }

    private var restIsLatest: Bool {
        return restNight?.dayKey == rest.latest?.dayKey
    }

    /// Days back at the strip's newest bar: 0 for the last seven days; for an older night, the strip moves
    /// back in whole weeks to the seven days that hold it.
    private var restStripBase: Int {
        navigation.selectedRestDay >= rest.slots.count ? navigation.selectedRestDay / rest.slots.count * rest.slots.count : 0
    }

    /// The lit bar: the selected slot in the last seven days, or the opened older night's place in its week.
    private var restStripSelectedIndex: Int? {
        guard olderNightRequested else { return restSelectedIndex }
        return olderNight == nil ? nil : rest.slots.count - 1 - (navigation.selectedRestDay - restStripBase)
    }

    private var restStageMinutes: NoopRestRecord.StageMinutes? { restNight?.stages }

    private var restStageCaption: String {
        guard let m = restStageMinutes else { return "Deep 1h 34m · REM 1h 48m · Light 3h 42m" }
        return String(localized: "Deep \(NoopRestRecord.duration(m.deep)) \u{00B7} REM \(NoopRestRecord.duration(m.rem)) \u{00B7} Light \(NoopRestRecord.duration(m.light))")
    }

    /// A real per-epoch timeline exists, so the ring's stage order and the hypnogram are measured.
    private var restHasTimeline: Bool { restNight?.slices != nil }

    private var restAxis: [String] { restNight?.axis ?? selectedNight.axis }

    private var restRingRead: String {
        guard let night = restNight else { return ringRead }
        let short = (rest.needMin(of: night) - night.asleepMin) / 60
        // Glance has a meter in place of a ring, and the rings of the themes with cards of their own are the score.
        let look = NoopHeroFamily.forPage(restSectionsShown)
        if look == .glance || look.lightsCards {
            return short > 0.12 ? String(localized: "\(NoopRestRecord.duration(short * 60)) short of your need") : String(localized: "Need met")
        }
        // The template's tail ("see why…", "See what…") points at the Why page, which has no engine
        // behind measured nights yet and does not open from here; only the measured clause is kept.
        if short > 0.12 { return String(localized: "The ring stops short by \(NoopRestRecord.duration(short * 60))") }
        return "A closed ring: the night met its need"
    }

    /// The hero slot when there is no night to draw. Empty carries the spec's one static sentence;
    /// loading fills the place of the ring and its line with the figure as a bordered pill, no shimmer.
    private func restAbsentCard(_ phase: NoopRestRecord.Phase) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            NoopSectionLabel("Against your need", color: Color(hex: 0x8B958F))
            if phase == .loading {
                Capsule()
                    .fill(Color.white.opacity(0.04))
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.1), lineWidth: 0.5))
                    .frame(width: 132, height: 40)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.vertical, 18)
            } else {
                Text("No night recorded. Wear your device to bed, or choose where Aura reads sleep from.")
                    .noopCardFont(.sans(NoopType.footnote))
                    .foregroundStyle(.noopCardFaint)
                    .noopAct1LineBox(fontSize: 13.5, ratio: 1.5)
                NoopActionButton(title: "Sleep sources", variant: .secondary, size: .small, fullWidth: false) {
                    navigation.push(.sources)
                }
            }
        }
        .padding(.horizontal, NoopSpace.cardPadding)
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity, maxHeight: phase == .loading ? .infinity : nil, alignment: .topLeading)
        .noopCardGround(NoopHTMLColor.card, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .noopCardRim(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(NoopHTMLColor.border, lineWidth: 0.5))
    }

    private var ringRead: String {
        let short = 7.083 - selectedNight.value
        if short > 0.12 {
            return isNightWorker
                ? String(localized: "The ring stops short by \(NoopRestRecord.duration(short * 60)) — see why that sleep went that way")
                : String(localized: "The ring stops short by \(NoopRestRecord.duration(short * 60)) — see why last night went that way")
        }
        return "A closed ring. See what the night was made of"
    }

    private var activeBedtimes: [Act1Bedtime] {
        return liveBedtimes(rest)
    }
    private var alarmTime: String { alarmSetText}

    /// The five prototype stops can be derived only with an armed alarm and a verified interval
    /// between getting into bed and first sleep. The current store lacks in-bed start, so Release
    /// offers no invented lights-out time even when the alarm is armed.
    private func liveBedtimes(_ rest: NoopRestRecord) -> [Act1Bedtime] {
        guard model.wakeAlarmActive, let latency = rest.latencyMin, rest.planNeedMin > 0 else { return [] }
        let alarm = alarmSetMinutes
        let raw = Double(alarm) - rest.planNeedMin - latency
        let anchor = Int((raw / 10).rounded()) * 10
        return [-40, -20, 0, 20, 40].map { offset in
            let stop = anchor + offset
            let inBed = ((alarm - stop) % 1440 + 1440) % 1440
            return Act1Bedtime(time: alarmClock(stop), length: NoopRestRecord.duration(Double(inBed)), note: "")
        }
    }

    // MARK: - 1.5 `alarm` — the smart alarm

    /// The next wake, whichever alarm makes it; the main alarm's time when none is set.
    private var alarmSetMinutes: Int {
        model.nextWakeAlarm.map(NoopAlarmText.minutes(of:)) ?? behavior.smartAlarmMinutes
    }

    /// When the wake reaches the wearer first (a buzz set before the phone): the smart-wake window ends here.
    private var alarmFirstMinutes: Int {
        model.nextWakeAlarm.map { NoopAlarmText.minutes(of: model.wakeTargets($0).first) } ?? alarmSetMinutes
    }

    /// "Wake me by 7:00", naming the day when it is not tomorrow morning.
    private var alarmTonightTitle: String {
        guard let next = model.nextWakeAlarm, alarmArmed else { return String(localized: "Set an alarm") }
        let day = NoopAlarmText.day(next)
        return day == String(localized: "Tomorrow") || day == String(localized: "Today")
            ? String(localized: "Wake me by \(alarmSetText.noopClock)")
            : String(localized: "Wake me by \(alarmSetText.noopClock) on \(day)")
    }

    private static let alarmWindows = [0, 15, 30, 45]
    /// The strap alarm has no wake window (the setting was retired, never read), so production is
    /// always exact and the three windows are drawn unavailable.
    private var alarmWindowMinutes: Int { behavior.wakeWindowEnabled ? behavior.wakeWindowMinutes : 0 }

    private func alarmClock(_ minutes: Int) -> String {
        let m = ((minutes % 1440) + 1440) % 1440
        return String(format: "%02d:%02d", m / 60, m % 60)
    }

    private var alarmSetText: String { alarmClock(alarmSetMinutes) }
    private var alarmScreen: some View {
        NoopScreen(bottomInset: inSheet ? 32 : 116, topInset: 56) {
            VStack(alignment: .leading, spacing: 0) {
                if !inSheet {
                    NoopBackHeader(label: "Smart alarm") { navigation.back(or: .rest) }
                        .padding(.horizontal, -2)
                }

                // The answer, the alarms that make it, how it wakes you, then the fine print.
                VStack(alignment: .leading, spacing: NoopSpace.xl) {
                    if !activeBedtimes.isEmpty { lightsOutSection }
                    NoopAlarmHero { editingAlarm = $0 }
                    NoopAlarmList { editingAlarm = $0 }
                    // The same timer as Today's section, for wearers who keep Today without it.
                    NoopTimerCard()
                    NoopAlarmWakeSettings(strapBuzzes: alarmStrapBuzzes,
                                          fitbitBuzzes: FitbitAlarm.buzzes(strapBuzzes: alarmStrapBuzzes))
                    VStack(alignment: .leading, spacing: 11) {
                        // Nothing can buzz early for a Fitbit that cannot buzz, so the window is not offered.
                        if alarmWindowCanAct { alarmWindowPicker }
                        if !behavior.wakeWindowEnabled || !alarmWindowCanAct {
                            Group {
                                if alarmFitbitOnly && !alarmFitbitBuzzes {
                                    Text("Exact means exact — your phone rings at the alarm time, whatever stage you are in.")
                                } else if alarmFitbitOnly {
                                    Text("Exact means exact — your Fitbit buzzes at the alarm time, whatever stage you are in.")
                                } else {
                                    Text("Exact means exact — the strap wakes you at the alarm time, whatever stage you are in.")
                                }
                            }
                                .font(NoopHTMLFont.sans(NoopType.caption))
                                .foregroundStyle(NoopQuietInk())
                                .lineSpacing(NoopSpecType.lineSpacing(size: 11.5, cssLineHeight: 1.55, face: NoopSpecType.Face.sansRegular))
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.horizontal, 2)
                        }
                    }
                    VStack(spacing: 10) {
                        alarmStrapCard
                        alarmFailureCard
                    }
                }
                .noopPageTopics()
                .padding(.top, 10)
            }
        }
        .sheet(item: $editingAlarm) { target in
            NoopAlarmEditor(target: target)
                .presentationDetents([.large])
                .presentationDragIndicator(.hidden)
                .noopSheetPane()
        }
    }

    /// A Fitbit and no strap: the alarm copy names the Fitbit and drops the strap-only lines.
    private var alarmFitbitOnly: Bool { NoopStraps.fitbitOnly(model.deviceRegistry?.devices ?? []) }

    /// The Fitbit buzzes for the alarm, as `NoopAlarmWakeSettings` is told; otherwise only the phone wakes them.
    private var alarmFitbitBuzzes: Bool { FitbitAlarm.buzzes(strapBuzzes: alarmStrapBuzzes) }

    /// Something can buzz early in the wake window (`WakeWindow.buzzer`): a strap, or a Fitbit that buzzes.
    private var alarmWindowCanAct: Bool { !alarmFitbitOnly || alarmFitbitBuzzes }

    /// The strap will buzz: one is paired and, on a 5.0, its experimental alarm is allowed.
    private var alarmStrapBuzzes: Bool { strapPaired && !strapAlarmHeld }

    private var alarmWindowPicker: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text("How early it may wake you")
                .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold))
                .noopCapsTracking(1.2)
                .textCase(String.noopHasCaps ? .uppercase : nil)
                .foregroundStyle(Color(hex: 0x6C7570))
                .padding(.horizontal, 2)
            HStack(spacing: 0) {
                ForEach(Array(Self.alarmWindows.enumerated()), id: \.offset) { index, window in
                    let on = window == 0 ? !behavior.wakeWindowEnabled
                        : behavior.wakeWindowEnabled && behavior.wakeWindowMinutes == window
                    Button {
                        behavior.wakeWindowEnabled = window > 0
                        if window > 0 { behavior.wakeWindowMinutes = window }
                        model.applySmartAlarm()
                    } label: {
                        VStack(spacing: 2) {
                            Text(window == 0 ? String(localized: "Exact") : String(localized: "\(window) min"))
                                .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                                .foregroundStyle(on ? AnyShapeStyle(Color(hex: 0xC9CEE8)) : AnyShapeStyle(NoopQuietInk(.muted)))
                            Text(window == 0 ? alarmSetText.noopClock : String(localized: "from \(alarmClock(alarmFirstMinutes - window).noopClock)"))
                                .font(NoopHTMLFont.sans(NoopType.eyebrow))
                                .monospacedDigit()
                                .foregroundStyle(NoopQuietInk())
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(
                            RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous)
                                .fill(on ? NoopHTMLColor.night.opacity(0.2) : .clear)
                        )
                    }
                    .buttonStyle(NoopPlainHitStyle())
                    .accessibilityValue(on ? "selected" : "")
                }
            }
            .padding(3)
            .background(
                RoundedRectangle(cornerRadius: NoopRadius.control + 3, style: .continuous).fill(NoopThemeFill())
                    .overlay(RoundedRectangle(cornerRadius: NoopRadius.control + 3, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.06), lineWidth: 0.5))
            )
            if behavior.wakeWindowEnabled {
                // The sweep lives in the app and reads heart rate, not sleep stages, so the promise stays modest.
                Text("Aura watches your heart rate for a lighter moment and buzzes gently. If none comes, your alarm still goes off at \(alarmSetText.noopClock).")
                    .font(NoopHTMLFont.sans(NoopType.caption))
                    .foregroundStyle(NoopQuietInk())
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 2)
            }
        }
    }

    /// The reason the screen exists: this is the one alarm on the phone that is not the phone's.
    private var alarmStrapCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            Group {
                if alarmFitbitOnly && !alarmFitbitBuzzes {
                    Text("Your phone wakes you")
                } else if alarmFitbitOnly {
                    Text("Fitbit first, phone as the backup")
                } else {
                    Text("Strap first, phone as the backup")
                }
            }
                .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                .foregroundStyle(Color(hex: 0xEDF1EF))
            Text(alarmStrapCopy.noopLocalized)
                .font(NoopHTMLFont.sans(NoopType.caption))
                .foregroundStyle(Color(hex: 0xC9CEE8))
                .lineSpacing(NoopSpecType.lineSpacing(size: 12.5, cssLineHeight: 1.6, face: NoopSpecType.Face.sansRegular))
                .fixedSize(horizontal: false, vertical: true)
            if model.whoop5Detected && !alarmFitbitOnly {
                Divider().overlay(NoopHTMLColor.night.opacity(0.22)).frame(height: 0.5).padding(.vertical, 3)
                Toggle(isOn: Binding(
                    get: { strapAlarm5Allowed },
                    set: { strapAlarm5Allowed = $0; model.applySmartAlarm() }
                )) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Let the 5.0 try")
                            .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                            .foregroundStyle(Color(hex: 0xEDF1EF))
                        Text("Experimental. Keep a phone alarm for anything you cannot miss.")
                            .font(NoopHTMLFont.sans(NoopType.caption))
                            .foregroundStyle(NoopHTMLColor.copy)
                    }
                }
                .tint(NoopHTMLColor.night)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous)
                .fill(NoopHTMLColor.night.opacity(0.08))
                .overlay(RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous)
                    .strokeBorder(NoopHTMLColor.night.opacity(0.22), lineWidth: 0.5))
        )
    }

    /// True when the wearer has armed a time that a 5.0/MG strap will not buzz for.
    private var strapAlarmHeld: Bool {
        model.whoop5Detected && !strapAlarm5Allowed
    }

    private var alarmStrapCopy: String {
        if alarmFitbitOnly && !alarmFitbitBuzzes {
            return String(localized: "Your phone rings at the wake time, even on silent.")
        }
        if alarmFitbitOnly {
            // The Fitbit buzzes only while Aura runs in the background (`FitbitAlarm`), so no phone-off promise.
            return String(localized: "Aura buzzes your Fitbit at the wake time while it runs in the background. If you sleep through it, the phone rings, even on silent.")
        }
        guard model.whoop5Detected else {
            return String(localized: "Aura hands the wake time to the band, so it buzzes your wrist even with your phone off or in another room. If you sleep through it, the phone rings, even on silent.")
        }
        if strapAlarm5Allowed && !phoneRings {
            return String(localized: "Your 5.0 is armed with its experimental alarm, but a wake from the strap is not yet confirmed on one. With the phone off, only the strap wakes you.")
        }
        return strapAlarm5Allowed
            ? String(localized: "Your 5.0 is armed with its experimental alarm. Aura has seen a 5.0 accept it, but a wake from the strap is not yet confirmed on one, so the phone’s backup still sounds.")
            : String(localized: "On a 5.0 the strap’s own alarm is still experimental, so it is not armed. Your wake time is saved and the phone’s backup will sound. Allow the strap below to let it buzz too.")
    }

    /// Every failure mode named before it happens. An alarm that silently does not fire is worse
    /// than no alarm, and the honest place to say so is here rather than in tomorrow's read.
    private var alarmFailureCard: some View {
        // Production names its own failure modes: the strap holds one alarm at a time and Noop re-arms
        // it on open, on reconnect and after it fires. The prototype's bedtime hand-over and the morning
        // battery line are not built.
        // A Fitbit holds no alarm of its own (Aura buzzes it), so the strap's one-alarm line is left out for it.
        let failures = alarmFitbitOnly && !alarmFitbitBuzzes ? [
            String(localized: "Alarms are off for Aura in iPhone Settings. Then the phone cannot ring, and only a quiet notification is left.")
        ] : alarmFitbitOnly ? [
            String(localized: "Your Fitbit is not on your wrist when you fall asleep. Its buzz cannot wake you; the phone still rings."),
            String(localized: "Your Fitbit runs flat overnight. A Fitbit with no charge cannot buzz; the phone still rings."),
            String(localized: "Alarms are off for Aura in iPhone Settings. Then the phone cannot ring, and only a quiet notification backs up your Fitbit."),
            String(localized: "iOS closes Aura overnight, or Bluetooth is off on the iPhone. Then the Fitbit cannot buzz; the phone still rings.")
        ] : [
            String(localized: "The band is not on your wrist when you fall asleep. It cannot buzz an empty strap; the phone still rings."),
            String(localized: "The band runs flat overnight. A strap with no charge cannot buzz; the phone still rings."),
            String(localized: "Alarms are off for Aura in iPhone Settings. Then the phone cannot ring, and only a quiet notification backs up the strap."),
            String(localized: "Aura has not run since the last alarm. The strap holds one alarm at a time, and Aura sets the next one when it opens or the strap reconnects. The phone’s alarm is set ahead and does not need Aura to run.")
        ]
        return VStack(alignment: .leading, spacing: 10) {
            Text("When it will not fire")
                .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                .foregroundStyle(Color(hex: 0xEDF1EF))
            ForEach(Array(failures.enumerated()), id: \.offset) { index, line in
                HStack(alignment: .firstTextBaseline, spacing: 11) {
                    Circle().fill(Color(hex: 0xC8934B)).frame(width: 5, height: 5)
                    Text(line.noopLocalized)
                        .font(NoopHTMLFont.sans(NoopType.caption))
                        .foregroundStyle(NoopHTMLColor.copy)
                        .lineSpacing(NoopSpecType.lineSpacing(size: 12.5, cssLineHeight: 1.55, face: NoopSpecType.Face.sansRegular))
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.vertical, 8)
                if index < failures.count - 1 {
                    Divider().overlay(NoopHTMLColor.border).frame(height: 0.5)
                }
            }
        }
        .padding(.horizontal, NoopSpace.cardPadding)
        .padding(.top, 16)
        .padding(.bottom, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous).fill(NoopThemeFill())
                .overlay(RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.06), lineWidth: 0.5))
        )
    }

    /// Armed means the strap alarm is on, in production; the prototype keeps its own flag.
    private var alarmArmed: Bool { model.wakeAlarmActive }
    /// The alarm lives on the strap, so with none paired it cannot be armed, whatever was saved.
    private var strapPaired: Bool {
        !NoopStraps.paired(model.deviceRegistry?.devices ?? []).isEmpty
    }

    private var isNightWorker: Bool { NoopScheduleInference.isNightWorker(kind: scheduleKind) }

    private func debtLabel(_ label: String) -> String {
        isNightWorker && label == "Last night" ? "Last sleep" : label
    }
}

private extension NoopAct1Screens {
    static let defaultCauses = [
        Act1Cause(
            title: "In bed at 23:14",
            meta: "26 minutes earlier than your usual",
            effect: "most of it",
            good: true,
            detail: "Across ninety nights, your bedtime explains more of your sleep than anything else you do — more than training, more than caffeine. Twenty-six minutes early bought you roughly forty minutes of sleep, because you also fell asleep faster."
        ),
        Act1Cause(
            title: "The room ran warm",
            meta: "Skin temp +0.4°C after 3am, two brief wakes",
            effect: "cost ~18m deep",
            good: false,
            detail: "Your skin held warmer than a normal night from about 3am, and both wakes sit inside that window. The pattern looks like the room rather than you — nothing else in the night moved.",
            hasTemperatureChart: true
        ),
        Act1Cause(
            title: "No alcohol",
            meta: "Nothing logged yesterday",
            effect: "nothing to account for",
            good: true,
            detail: "On nights you drink, you lose about fifty minutes and most of it comes out of deep sleep in the first half. None of that is in this night."
        ),
        Act1Cause(
            title: "Last coffee 11:40",
            meta: "Eleven hours before lights out",
            effect: "clear",
            good: true,
            detail: "Caffeine only shows up in your nights when it lands after \("14:00".noopClock). This was long clear of that."
        )
    ]

    static let nightShiftCauses = [
        Act1Cause(
            title: "Asleep by 08:10",
            meta: "22 minutes faster than your usual",
            effect: "most of it",
            good: true,
            detail: "Across ninety sleeps, how fast you get to bed after a shift explains more of your sleep than anything else you do. Twenty-two minutes bought you roughly forty minutes of sleep, because you also fell asleep quicker."
        ),
        Act1Cause(
            title: "The room warmed up",
            meta: "Skin temp +0.4°C after 13:00, two brief wakes",
            effect: "cost ~18m deep",
            good: false,
            detail: "Your skin held warmer from about 1pm, and both wakes sit inside that window. Blackout curtains fix the light; they do not fix the heat.",
            hasTemperatureChart: true
        ),
        Act1Cause(
            title: "No alcohol",
            meta: "Nothing logged after the shift",
            effect: "nothing to account for",
            good: true,
            detail: "On sleeps after a drink you lose about fifty minutes, and most of it comes out of deep sleep in the first half. None of that is in this one."
        ),
        Act1Cause(
            title: "Last coffee 04:40",
            meta: "Three and a half hours before bed",
            effect: "borderline",
            good: false,
            detail: "This one is close. Caffeine inside four hours of your bed time shows up in your sleeps as a shallower first block — worth pulling earlier in the shift."
        )
    ]

    static let nightWindows = ["09:52 – 15:22", "07:40 – 15:00", "09:52 – 15:22", "09:16 – 15:22", "08:22 – 15:22", "08:46 – 15:22", "08:10 – 15:22"]

    static let nights: [Act1Night] = [
        Act1Night(day: "S", date: "Sunday 16 August", shortDate: "Sunday", value: 5.5, hours: "5h 30m", window: "01:12 – 06:42", verdict: "Late night. Short, but you slept through it.", delta: "1h 35m short", reason: "A late bedtime did most of it. Once asleep, the night held together.", whyHeadline: "The night was short because it started late.", whyParagraphOne: "You got into bed at 01:12, well after your own usual window. That explains almost all of the missing hour and a half.", whyParagraphTwo: "Once asleep, you held the night together. There is no second problem hiding in the stages.", axis: ["01:12", "03:00", "05:00", "06:42"], warmestLabel: "04:10 — warmest", causes: defaultCauses),
        Act1Night(day: "M", date: "Monday 17 August", shortDate: "Monday", value: 7.3, hours: "7h 18m", window: "23:02 – 06:20", verdict: "The best night of the week — and the earliest bedtime.", delta: "13m over", reason: "Your earliest bedtime of the week gave you the fullest night.", whyHeadline: "The earliest bedtime made the best night.", whyParagraphOne: "You were in bed at 23:02 and asleep quickly. Deep sleep arrived in the first block, exactly where it usually does on your clearest nights.", whyParagraphTwo: "Nothing else asked for an explanation. This one was timing, not a trick.", axis: ["23:02", "01:20", "04:00", "06:20"], warmestLabel: "03:20 — warmest", causes: defaultCauses),
        Act1Night(day: "T", date: "Tuesday 18 August", shortDate: "Tuesday", value: 5.5, hours: "5h 30m", window: "23:48 – 05:18", verdict: "Woke twice after midnight and gave up early.", delta: "1h 35m short", reason: "Two wakes after midnight shortened the final block.", whyHeadline: "Two wakes broke the back half of the night.", whyParagraphOne: "The first half looked ordinary. After midnight you surfaced twice and the second wake became the end of the night.", whyParagraphTwo: "The room was warmer through that window. Treat that as a good guess, not a thermometer reading.", axis: ["23:48", "01:20", "03:20", "05:18"], warmestLabel: "03:20 — warmest", causes: defaultCauses),
        Act1Night(day: "W", date: "Wednesday 19 August", shortDate: "Wednesday", value: 6.1, hours: "6h 06m", window: "23:36 – 05:42", verdict: "Fine. A little short, nothing more to say.", delta: "59m short", reason: "A slightly late start and early wake. Nothing unusual inside it.", whyHeadline: "A little short, and otherwise ordinary.", whyParagraphOne: "You started later than your own middle and woke before the final light block had finished.", whyParagraphTwo: "The stages, temperature and pulse all stayed inside your normal shape. There is nothing else to solve.", axis: ["23:36", "01:30", "03:50", "05:42"], warmestLabel: "03:30 — warmest", causes: defaultCauses),
        Act1Night(day: "T", date: "Thursday 20 August", shortDate: "Thursday", value: 7.0, hours: "7h 00m", window: "23:20 – 06:20", verdict: "Solid and unbroken.", delta: "5m short — even", reason: "A steady night sitting almost exactly on your own need.", whyHeadline: "Nothing got in the way.", whyParagraphOne: "You went down close to your usual time and stayed asleep through the final block.", whyParagraphTwo: "Five minutes below your measured need is noise. This was an even night.", axis: ["23:20", "01:40", "04:00", "06:20"], warmestLabel: "03:20 — warmest", causes: defaultCauses),
        Act1Night(day: "F", date: "Friday 21 August", shortDate: "Friday", value: 6.6, hours: "6h 36m", window: "00:04 – 06:40", verdict: "Late to bed, then slept the whole way through.", delta: "29m short", reason: "The late start cost half an hour; the sleep itself stayed intact.", whyHeadline: "The night was good once it started.", whyParagraphOne: "You were twenty-nine minutes late against your own need, and the final number follows that almost exactly.", whyParagraphTwo: "No wake, temperature or pulse pattern added a second cost.", axis: ["00:04", "02:10", "04:30", "06:40"], warmestLabel: "03:40 — warmest", causes: defaultCauses),
        Act1Night(day: "S", date: "Saturday 22 August", shortDate: "last night", value: 7.2, hours: "7h 12m", window: "23:14 – 06:41", verdict: "Full night, and deep sleep came early.", delta: "7m over", reason: "You were in bed 26 minutes early — that's most of it. The room ran warm after 3am.", whyHeadline: "You slept well, and you nearly slept better.", whyParagraphOne: "Getting into bed at 23:14 did most of the work — that's 26 minutes earlier than your usual, and your deep sleep arrived in the first ninety minutes instead of after two hours.", whyParagraphTwo: "One thing cost you: after 3am your skin ran 0.4°C warmer than a normal night and you surfaced twice, briefly. On past nights that pattern has been the room, not you.", axis: ["23:14", "01:30", "04:00", "06:41"], warmestLabel: "03:20 — warmest", causes: defaultCauses)
    ]

    static let correlates: [(String, String, String, Bool)] = [
        ("Nights you drink", "9 nights logged", "−52 min", true),
        ("Screens in bed", "17 nights logged", "−21 min", true),
        ("After a hard session", "21 nights", "+14 min", false),
        ("Weekends", "8 nights", "+34 min", false)
    ]

}
