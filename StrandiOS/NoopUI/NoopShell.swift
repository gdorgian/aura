import SwiftUI
import UIKit
import WhoopStore
import StrandDesign

/// Change 2 · the live bar. Left the workout, centre the ticking clock, right the pulse — or
/// `Paused` where the pulse was. Tapping it returns to the session's own screen.
private struct NoopCardioLiveBar: View {
    var navigation: NoopNavigation
    /// Production: the recorder's clock and the strap's pulse instead of the fixture's.
    var measured = false
    /// The bar's frame, so the session's screen grows out of it.
    @State private var barFrame = NoopPushOriginBox()
    @Environment(AppModel.self) private var app
    @Environment(NoopLiveGlance.self) private var live

    private var model: Act3WorkoutModel { navigation.selectedWorkout.act3 }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { timeline in
            let elapsed = navigation.sessionElapsed(at: timeline.date)
            let shown = measured
                ? Int(app.activeWorkout?.elapsed(at: timeline.date) ?? 0)
                : navigation.sessionElapsedDisplay(at: timeline.date)
            let paused = measured ? (app.activeWorkout?.isPaused ?? false) : navigation.sessionPaused
            // The lift session's bar: one live bar for every session (29 Nov 2026).
            NoopSessionBar(title: measured ? (app.activeWorkout?.sport ?? "Session") : model.name,
                           tint: paused ? Color(hex: 0x7F8A85) : NoopHTMLColor.blue,
                           bpm: paused ? nil : (measured ? live.heartRate : Self.bpm(model: model, elapsed: elapsed)),
                           open: {
                               navigation.pushOriginFrame = barFrame.frame
                               navigation.push(measured ? .live : navigation.liveRoute)
                           }) {
                Text(paused ? "Paused" : Self.clock(shown))
                    .foregroundStyle(paused ? NoopHTMLColor.inkSoft : NoopHTMLColor.blueLight)
            }
            .noopTracksFrame(barFrame)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
        }
    }

    private static func clock(_ seconds: Int) -> String {
        String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    /// The same fixture pulse the live screen draws, so the bar and the screen agree.
    private static func bpm(model: Act3WorkoutModel, elapsed: Int) -> Int {
        let middle = Double(model.low + model.high) / 2
        return Int((middle + 9 * sin(Double(elapsed) / 7) + 4 * sin(Double(elapsed) / 2.4)).rounded())
    }
}

/// Act 10's one in-app projection of the root-owned Lift session. It has no controls and no local
/// clock. Tapping it returns to `lift-live`; every displayed value comes from the controller that
/// also drives the Lock Screen and Dynamic Island.
private struct NoopLiftLiveBar: View {
    var navigation: NoopNavigation
    @Environment(LiftSessionController.self) private var session
    @Environment(NoopLiveGlance.self) private var glance
    /// The bar's frame, so the session's screen grows out of it.
    @State private var barFrame = NoopPushOriginBox()
    @AppStorage(UnitPrefs.systemKey) private var unitSystemRaw = UnitSystem.metric.rawValue

    private var unitSystem: UnitSystem { UnitSystem(rawValue: unitSystemRaw) ?? .metric }

    var body: some View {
        // The live screen's own bar, minimised: the same look, clock and button, so a set can be logged
        // or a rest ended from any tab. The finish opens the session, where the effort is rated.
        NoopLiftSessionBar(units: unitSystem, bpm: glance.heartRate, open: openSession) {
            if session.engine?.allCompleted == true { openSession() } else { session.advance() }
        }
        .noopTracksFrame(barFrame)
        .accessibilityAction(named: "Open the running lift session") { openSession() }
    }

    private func openSession() {
        session.isPresented = true
        navigation.pushOriginFrame = barFrame.frame
        navigation.reset(to: .liftLive)
    }
}

/// Each act's ambient glow — one rule, read by the seeded shell and the production shell alike.
@MainActor
enum NoopAmbient {
    static func color(for route: NoopRoute, warmEffort: Bool) -> Color {
        switch route.act {
        case .night: NoopHTMLColor.night
        // Trends and Your ages carry the age tone: green while body age is under the calendar, amber over.
        case .picture, .ages: NoopAgeTone.shared.accent
        case .plumbing:
            switch route {
            case .strap, .devices, .pair: NoopHTMLColor.blue
            case .lab: NoopHTMLColor.night
            case .youPage, .youTrophies, .youHighlights, .youLooks: NoopHTMLColor.aqua
            default: NoopHTMLColor.blush
            }
        case .svea: NoopHTMLColor.night
        case .goals: NoopHTMLColor.warm
        case .instrument: NoopHTMLColor.night
        case .effort: warmEffort ? NoopHTMLColor.warm : NoopHTMLColor.blue
        // PROVISIONAL, and the same value the default would have given. Stated explicitly so the
        // act's ambient is a named decision design can change rather than an inherited accident.
        case .lift: NoopHTMLColor.blue
        // Fitness is the training tab: its own volt, the accent its cards, routines and planner carry.
        case .fitness: NoopHTMLColor.volt
        // Nutrition: aqua, fresh and clear of the status colours its cards use for verdicts.
        case .nutrition: NoopHTMLColor.aqua
        default: NoopHTMLColor.blue
        }
    }

    static func opacity(for route: NoopRoute, warmEffort: Bool) -> Double {
        switch route.act {
        case .picture, .ages, .goals, .fitness, .nutrition: 0.15
        case .instrument: 0.16
        case .svea: 0.16
        case .effort: warmEffort ? 0.15 : 0.17
        case .plumbing:
            switch route {
            case .strap, .devices, .pair: 0.14
            default: 0.13
            }
        default: 0.17
        }
    }
}

/// Premium dark, for every tab: the canvas is not flat black but a deep near-black that is a
/// shade lighter at the top and darker at the foot, with a faint second glow of the tab's own colour low on the
/// right, so a long page never goes dead. The tab's main glow at the top stays `ambientGlow`. The shell owns it,
/// so it never fades or jumps when tabs change; pages draw no background of their own.
struct NoopPremiumCanvas: View {
    let route: NoopRoute

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(hex: 0x111615), NoopHTMLColor.canvas, Color(hex: 0x070908)],
                           startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [NoopAmbient.color(for: route, warmEffort: false).opacity(0.07), .clear],
                           center: UnitPoint(x: 1.0, y: 0.6), startRadius: 0, endRadius: 380)
        }
        .ignoresSafeArea()
        // Drawn on the GPU. Painted by the CPU, this gradient and the glow over it were painted again on
        // nearly every frame while a page moved: about 60 % of the main thread on every page, 1.5 % after (15 Nov
        // 2026).
        .drawingGroup()
        .allowsHitTesting(false)
    }
}

/// Act 1's lavender glow, shared by both shells so the measured Rest screen sits on exactly the
/// ambient the seeded one does. Still (30 Oct 2026): it used to breathe forever, and an endless
/// SwiftUI repeat is worked out on the main thread every frame, whatever the screen shows; the
/// watchdog kills of 30 Oct caught the main thread in exactly that. It rests at the level it had
/// under Reduce Motion.
struct NoopNightAmbientGlow: View {

    var body: some View {
        VStack {
            Ellipse()
                .fill(
                    RadialGradient(
                        stops: [
                            .init(color: NoopHTMLColor.night.opacity(0.20), location: 0),
                            .init(color: NoopHTMLColor.night.opacity(0), location: 0.70)
                        ],
                        center: .center,
                        startRadius: 0,
                        endRadius: 312
                    )
                )
                .frame(width: 470, height: 430)
                .blur(radius: 18)
                .offset(y: -170)
            Spacer()
        }
        // The 470 pt ellipse is wider than the phone. A flexible frame lets it draw past the
        // edges without widening the shell, which pushed the + sheets and the terms gate off-screen.
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
        .ignoresSafeArea()
        // Drawn once on the GPU. The group spans the whole screen, so it clips only what the screen
        // already clips.
        .drawingGroup()
        .opacity(0.72)
        .allowsHitTesting(false)
    }
}

/// Fail-closed production surface. It deliberately renders only values present in the local record;
/// the richly populated canonical person remains a Debug-only visual fixture in `NoopAppShell`.
/// As individual canonical screens gain verified adapters they can replace this route-by-route, but
/// Release must never silently fall back to the fixture.
/// A WHOOP 4.0 sends live heart rate only after TOGGLE_REALTIME_HR. Upstream arms it from its Live
/// tab, which Aura does not have, so a 4.0 showed no pulse on Today, the live bar or the Dynamic
/// Island. Hold one realtime want while Aura is not in the background; `holding` keeps each
/// `startRealtimeHR()` balanced by exactly one `stopRealtimeHR()`.
private struct NoopRealtimeHRHold: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @State private var holding = false

    func body(content: Content) -> some View {
        content
            .onAppear { hold(scenePhase != .background) }
            .onChange(of: scenePhase) { _, phase in hold(phase != .background) }
            .onDisappear { hold(false) }
    }

    private func hold(_ want: Bool) {
        guard want != holding else { return }
        holding = want
        if want { model.startRealtimeHR() } else { model.stopRealtimeHR() }
    }
}

struct NoopVerifiedAppShell: View {
    @Bindable var navigation: NoopNavigation
    private let tabBarScroll = NoopTabBarScroll.shared
    @Environment(Repository.self) private var repo
    @Environment(NavRouter.self) private var router
    @Environment(AICoachEngine.self) private var coach
    @Environment(LiftSessionController.self) private var liftSession
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The window's width, for the bars and the back swipe's distance.
    @Environment(\.noopWindow) private var window
    @State private var labDraft = NoopLabReviewDraft()
    /// "Your report is ready": shown when a lab report finishes reading while the person is elsewhere.
    @State private var labReadyBanner = false
    @State private var instrumentStore = NoopInstrumentLiveStore()
    @State private var liftFlow = NoopLiftFlowModel()
    @State private var fitnessStore = NoopFitnessModel()
    @State private var fitnessSettings = NoopFitnessSettings()
    @State private var pickerCheck: String?
    @State private var tappedActivity: WorkoutRow?
    /// The start the tapped row asked for, so the session sheet grows out of that row.
    @State private var tappedActivityStart = 0
    @Namespace private var shellZoom
    /// Shake to report a bug: the screen as it was, while the sheet is open.
    @State private var bugReport: NoopBugReportDraft?
    @State private var restStore = NoopRestStore()
    /// What the fourth tab holds; read here so the bar and the tab's stack follow a change at once.
    @AppStorage(NoopFourthTab.key) private var fourthTabRaw = NoopFourthTab.nutrition.rawValue
    @AppStorage(NoopFood.key) private var foodOn = true
    @AppStorage(NoopHydration.key) private var waterOn = true
    /// Watchers kept out of the body's long modifier chain, which the compiler can no longer type-check in time.
    private var shellWatchers: some View {
        verifiedBackSwipe.onChange(of: navigation.path, countVisit)
            // The fourth tab now holds another page: the page kept for it is dropped, so it is built fresh.
            .onChange(of: fourthTabRaw) { _, _ in keptTabs.forget(.nutrition) }
            .onChange(of: foodOn) { _, _ in keptTabs.forget(.nutrition) }
            .onChange(of: waterOn) { _, _ in keptTabs.forget(.nutrition) }
            .onChange(of: window.full, initial: true) { _, width in backSwipe.pageWidth = width }
            .onChange(of: window.splits, initial: true) { _, splits in navigation.windowSplitChanged(splits) }
    }
    @State private var dayStore = NoopDayStore()
    @State private var trendsStore = NoopTrendsStore()
    @State private var youStore = NoopYouStore()
    @State private var historyStore = NoopHistoryStore()
    @State private var agesStore = NoopAgesStore()
    private let ageTone = NoopAgeTone.shared
    @AppStorage(NoopTheme.key) private var theme = NoopHeroFamily.noop
    /// Today's day-log counts as last written to the journal, and the day they belong to.
    /// The back swipe: how far the page has followed the finger, and the picture of the page beneath.
    @State private var backSwipe = NoopBackSwipeModel()
    /// Apple's back swipe on the tabs' stacks, read for the bar's morph.
    @State private var systemSwipe = NoopSystemBackSwipe()
    /// Stand-ins for the pages the tabs' stacks keep beneath the one in front.
    @State private var stackNavs = NoopStackNavs()
    @State private var tabShows = NoopTabShows()
    /// The page a back would land on, kept alive under the page in front (13 Nov 2026).
    @State private var beneath = NoopBeneathPage()
    /// Each tab's own page, kept alive and hidden once shown, as a tab bar keeps its tabs (15 Nov 2026).
    @State private var keptTabs = NoopKeptTabs()
    /// The tabs that have been in front. A class, so the shell can fill it while drawing.
    @State private var shownTabs = NoopShownTabs()
    /// The tabs built before their first visit (`buildTabsAhead`).
    @State private var tabsAhead: Set<NoopTab> = []
    /// How many times each kept page came back into view, by layer id (`noopVisits`).
    @State private var visits: [String: Int] = [:]
    @Environment(ProfileStore.self) private var profile
    @Environment(AppModel.self) private var model
    /// Read so the Rest header's battery chip redraws when the strap starts or stops charging — via the
    /// glance, not LiveState, whose BLE log and offload counters re-rendered the whole shell.
    @Environment(NoopLiveGlance.self) private var live

    /// The four Act 8 screens that are safe to show outside the fixture shell.
    ///
    /// They read the Lab Book directly and render an absent state wherever it holds nothing — no
    /// demo band, no clinic, no invented date, no trend from a single point. The rest of the
    /// canonical shell is still fixture-backed, so it stays behind `--demo-seed`; routing these
    /// four here is what replaces the generic Local-record list with the screens the design
    /// actually specifies.
    private static let canonicalLabRoutes: Set<NoopRoute> = [.labs, .picker, .review]

    /// Breathe runs on the real protocol catalog, the strap's buzz and `ResonanceEngine`. With no
    /// strap it paces on screen and says so; with no sweep it says there is no pace yet. Nothing on
    /// it is a fixture outside `--demo-seed`, so it is safe here too.
    private static let canonicalBreatheRoutes: Set<NoopRoute> = [.breathe, .bcatalog, .bplayer, .bsweep, .bfound]

    /// Act 5's data door is backed by the real importers, local store and backup engines. Its Debug
    /// fixture lives inside `NoopDataScreen`; the same view fails closed onto measured values here.
    private static let canonicalDataRoutes: Set<NoopRoute> = [
        .data, .importHistory, .reading, .imported, .rejected, .backup
    ]

    /// Act 9's catalog is static, but every value and every relationship comes from the local record.
    /// The prototype person never crosses this boundary.
    private static let canonicalInstrumentRoutes: Set<NoopRoute> = [
        .instrumentIndex, .instrumentMetric, .instrumentCompare, .instrumentEffects,
        .instrumentRaw, .instrumentCapture
    ]

    /// Act 10 is canonical from the start. The Lift Log is not a prototype fixture: the session, the
    /// engine, the persistence and the 1,324-exercise catalogue are all real, local and already
    /// shipping — so these routes belong on the measured side of the boundary rather than behind
    /// `--demo-seed`. The screens themselves are placeholders until design lands them; being
    /// canonical is what makes `--noop-route lift-live` reach one in an ordinary Debug build.
    private static let canonicalLiftRoutes: Set<NoopRoute> = [
        .liftLive, .liftLibrary, .liftDetail,
        .liftEdit, .liftImport, .liftReview, .liftMuscles
    ]

    /// Act 1's home. Measured from the same sleep pipeline the classic Sleep tab uses; a night with no
    /// record stays absent, and sentences design has written only for the example person are omitted.
    private static let canonicalNightRoutes: Set<NoopRoute> = [.rest, .alarm, .tonight]

    /// Act 2's home. Charge left and every sentence written only for the example person are absent.
    private static let canonicalDayRoutes: Set<NoopRoute> = [.today, .vitals, .stress, .heart, .journal, .inbox, .recovery, .strain]

    /// Act 4's home: four weekly lines and the attendance grid from the stored daily rows. Body age
    /// stays out until its engine is chosen.
    private static let canonicalPictureRoutes: Set<NoopRoute> = [.trends, .rhythm]

    /// Act 6 on one engine (`VitalityEngine`): hero, band, drivers and history from the same call.
    /// Driver detail, the method page and the health hub have no production source and stay out.
    private static let canonicalAgesRoutes: Set<NoopRoute> = [.ages, .driver, .method, .health]

    /// Act 3 on the stored sessions and the real recorder. The prescription (what today can take,
    /// what a session would cost) has no engine and stays out.
    private static let canonicalEffortRoutes: Set<NoopRoute> = [.session, .pick, .ready, .live, .intervals]

    /// Act 7 runs on the real coach engine, grants and memory; its prototype conversation is gated on
    /// `--demo-seed` inside the act.
    private static let canonicalSveaRoutes: Set<NoopRoute> = [.coach, .setup, .consent, .memory]

    /// Act 5's hub: the wearer's own name, photo, usual sleep window and need. The rest of Act 5 is
    /// wired separately, screen by screen.
    private static let canonicalYouRoutes: Set<NoopRoute> = [.shortcuts, .you, .zones, .settings, .lab, .strap, .history, .devices, .apple, .googleHealth, .fitbit, .fitbitLink, .sources, .widgets, .appIcon, .doubleTap, .automations, .pair,
        .howItWorks, .limitations, .siri, .shortcutExport, .storage, .digest, .report, .hydration, .companion, .biscuitStyle,
        .settingsToday, .settingsSleep, .settingsFitness, .settingsScores, .settingsYou, .settingsStrap, .settingsAlerts, .settingsSvea, .settingsData, .settingsLook, .settingsLater, .settingsAbout, .settingsBattery, .settingsUpdates, .settingsDevices, .settingsScale, .settingsStrapSteps]

    static let youRoutes: Set<NoopRoute> = [.youPage, .youTrophies, .youHighlights, .youLooks]

    /// Pages that stand alone: one centred column where two columns have the tabs at the bottom.
    private static let singleColumnRoutes: Set<NoopRoute> = [.pair, .fitnessRoutineEdit, .fitnessEdit, .review, .setup, .consent]

    private var usesCanonicalCanvas: Bool { Self.usesCanonicalCanvas(navigation.route) }

    private static func usesCanonicalCanvas(_ route: NoopRoute) -> Bool {
        route == .energy || route == .nutrition || route == .cycle || route == .sober || route == .findings || route == .mealPlan || Self.youRoutes.contains(route)
            || canonicalNightRoutes.contains(route)
            || canonicalDayRoutes.contains(route)
            || canonicalPictureRoutes.contains(route)
            || canonicalEffortRoutes.contains(route)
            || canonicalAgesRoutes.contains(route)
            || canonicalSveaRoutes.contains(route)
            || canonicalYouRoutes.contains(route)
            || canonicalLabRoutes.contains(route)
            || canonicalBreatheRoutes.contains(route)
            || canonicalDataRoutes.contains(route)
            || canonicalInstrumentRoutes.contains(route)
            || canonicalLiftRoutes.contains(route)
            || route.act == .fitness
    }

    /// The strap is on its charger and taking charge, for Today's battery.
    private var strapCharging: Bool { live.connected && live.charging == true }

    /// Opens the stored session nearest `start` on its page. The row may be renamed or moved by a minute
    /// since it was listed, so the closest one within twenty minutes is taken.
    private func openActivity(near start: Int) {
        tappedActivityStart = start
        Task { @MainActor in
            let days = max(3, (Int(Date().timeIntervalSince1970) - start) / 86_400 + 2)
            tappedActivity = (await repo.workoutRows(days: days))
                .filter { abs($0.startTs - start) <= 20 * 60 }
                .min { abs($0.startTs - start) < abs($1.startTs - start) }
        }
    }

    /// Room for the live bar over the page, when one shows.
    private var liveBarInset: CGFloat {
        (liftSession.isActive || navigation.sessionRunning || model.workoutStart != nil) && !navigation.route.hidesBottomBar ? NoopSessionBarMetrics.height + 6 : 0
    }

    /// Lets any sheet open another on top of itself.
    private var sheetStack: NoopSheetStackContext {
        NoopSheetStackContext(navigation: navigation, build: { AnyView(stackedSheetPage($0)) })
    }

    /// The bar, its lift, a 24 pt run-in above it, and the live bar when one shows.
    private var tabBarCover: CGFloat {
        // Not 0 under Today's overview: the overview sets its own, and Today keeps its page as it is.
        guard !navigation.route.hidesTabBar else { return 0 }
        let live: CGFloat = liftSession.isActive || navigation.sessionRunning || model.workoutStart != nil ? NoopSessionBarMetrics.height + 6 : 0
        // Beside a rail only Settings' search keeps the bar's place over the page.
        let bar: CGFloat = railShift != nil && navigation.route != .settings ? 0 : NoopBottomNavigation.height
        guard bar + live > 0 else { return 0 }
        return bar + NoopBottomNavigation.edge + 24 + live
    }

    /// The bar's share of a page's bottom inset, which the page gives back where the tabs are a rail.
    private var railReclaim: CGFloat {
        guard railShift != nil, !navigation.route.hidesTabBar, navigation.route != .settings else { return 0 }
        return NoopBottomNavigation.height + NoopBottomNavigation.edge
    }

    /// On a split window the tabs are a rail in the status column, and in the
    /// closed Duo's status column too: how far it moves from the middle of the bars' layer. Nil
    /// where there is no rail.
    private var railShift: CGFloat? {
        guard window.hasRail else { return nil }
        return window.railCentre - barsMiddle
    }

    /// The middle of the layer the bottom bars and the rail sit in, from the window's leading edge. A page on the
    /// canonical canvas takes the shell past the safe area, so the layer spans the whole window; any other keeps
    /// it inside the safe area. Read as the safe area's middle on Today, the rail went half the status column too
    /// far, off the screen's edge (Duo open, 17 Dec 2026).
    private var barsMiddle: CGFloat {
        usesCanonicalCanvas ? window.full / 2 : window.leading + (window.width - window.column) / 2
    }

    /// The bottom bars' width, and how far they move from the middle: across the window on a phone, and in the
    /// column after the fold on a window wide enough to split, so they stay off the crease and under that
    /// column's cards; beside a status column, left of it, under the page. The tabs leave them there for the rail.
    /// Under two columns without a rail they keep a phone's width, in the middle.
    private var barsPlace: (width: CGFloat, shift: CGFloat) {
        guard window.hasRail, let pane = window.secondPane(margin: NoopSpace.gutter) else {
            let page = window.width - window.column
            let width = max(0, page - NoopBottomNavigation.edge * 2)
            return (window.splits ? min(width, NoopBottomNavigation.maximumWidth) : width,
                    window.leading + page / 2 - barsMiddle)
        }
        return (pane.width, pane.x + pane.width / 2 - barsMiddle)
    }

    /// Settings' search beside a rail: the column before the fold. Nil elsewhere, where it keeps the bars' place.
    private var searchPlace: (width: CGFloat, shift: CGFloat)? {
        guard window.hasRail else { return nil }
        return window.panes(margin: NoopSpace.gutter).map { ($0.first.width, $0.first.x + $0.first.width / 2 - barsMiddle) }
    }

    /// How far a back swipe has gone, 0 to 1; held at 1 while a landed swipe settles.
    private var swipeProgress: Double {
        if systemSwipe.beneath != nil { return systemSwipe.progress }
        guard backSwipe.active, backSwipe.standIn != nil else { return 0 }
        if backSwipe.covering { return 1 }
        return min(1, max(0, Double(backSwipe.offset / max(window.full, 1))))
    }

    /// From this page's value to the one a back swipe reveals, as far as the swipe has gone.
    private func swiping(_ value: (NoopRoute) -> Double) -> Double {
        let here = value(navigation.route)
        guard let beneath = systemSwipe.beneath ?? backSwipe.standIn?.route else { return here }
        return here + (value(beneath) - here) * swipeProgress
    }

    /// Each tab's stack is the system's navigation stack (19 Nov 2026): iOS moves the page under a back
    /// swipe, so nothing here redraws per frame. Settings opens from Today, so it lives in Today's.
    /// Nil when the path starts somewhere else (a deep link straight to a page), which keeps the shell's own layers.
    private var stackTab: NoopTab? {
        guard let first = navigation.path.first else { return nil }
        return NoopTab.allCases.first { $0.root == first }
    }

    /// The path past the tab's own page, as its system stack holds it. Empty while another tab is in front,
    /// so the tab's page stays built underneath, as a kept tab.
    private func stackPath(_ tab: NoopTab) -> Binding<[NoopStackEntry]> {
        Binding(
            get: {
                guard stackTab == tab else { return [] }
                return navigation.path.enumerated().dropFirst().map { NoopStackEntry(depth: $0.offset, route: $0.element) }
            },
            set: { entries in
                guard stackTab == tab else { return }
                navigation.followStack([tab.root] + entries.map(\.route))
            })
    }

    /// A tab's page exists once the tab has been in front, or once `buildTabsAhead` reached it.
    private func tabIsBuilt(_ tab: NoopTab) -> Bool {
        if stackTab == tab { shownTabs.tabs.insert(tab) }
        return shownTabs.tabs.contains(tab) || tabsAhead.contains(tab)
    }

    /// Builds the tabs not yet visited, one at a time, so the first switch to each is as quick as the later
    /// ones. A launch built all four pages before its first frame; now it builds the one in front, and these
    /// follow at once, each while no page is being scrolled. On an iPhone 11 Pro Max
    /// the first page shows 0.33 s sooner (0.86 s after the tap, was 1.19 s). Built on its first visit instead,
    /// a page held its first switch for up to 317 ms (9 Dec 2026).
    private func buildTabsAhead() async {
        // The catalogue looks up a few hundred localized names on first use, 28 ms inside the frame that builds
        // Trends. Looked up here instead, off the main thread.
        Task.detached(priority: .userInitiated) { _ = MetricCatalog.all.count }
        // Trends as last loaded, so a tap before its fresh load lands shows the page filled.
        // Body age only when it is a reading: a calibrating count moves daily.
        if let saved = await NoopTrendsSnapshot.read() {
            trendsStore.seed(saved.trends, deviceId: saved.deviceId)
            if saved.ages.bodyAge != nil { agesStore.seed(saved.ages) }
            NoopAutoScroll.launchMark("trends-seeded")
        }
        let gap = Duration.milliseconds(100)
        try? await Task.sleep(for: gap)
        for tab in NoopTab.allCases where !tabIsBuilt(tab) {
            while !Task.isCancelled, NoopShownTabs.scrolling {
                try? await Task.sleep(for: .milliseconds(300))
            }
            guard !Task.isCancelled else { return }
            tabsAhead.insert(tab)
            try? await Task.sleep(for: gap)
        }
        NoopAutoScroll.launchMark("tabs-built")
    }

    /// Moves when a record the shell hands this tab's page changed, so the hidden tab takes it in.
    private func heldData(_ tab: NoopTab) -> Int {
        tab == .trends ? trendsStore.revision &+ agesStore.revision &* 65_536 : 0
    }

    private func tabStack(_ tab: NoopTab) -> some View {
        let shown = stackTab == tab
        // Built here for the same reason as `NoopHeldWhenHidden.content`: the stack runs its root closure in a
        // body of its own, and what the page reads there would redraw a hidden tab directly.
        let root = stackPage(NoopStackEntry(depth: 0, route: tab.root), in: tab)
        return NavigationStack(path: stackPath(tab)) {
            root
                .background {
                    NoopNavigationProbe(swipe: systemSwipe) {
                        // A page with no way back (a forward-only state), or a sheet over it, keeps the swipe.
                        guard stackTab == tab, navigation.overlay == nil, navigation.hasSwipeBack else { return nil }
                        let path = navigation.path
                        return path.count > 1 ? path[path.count - 2] : nil
                    }
                }
                .navigationDestination(for: NoopStackEntry.self) { stackPage($0, in: tab) }
        }
        // Set again here so a hidden tab keeps the values it had in front (`NoopHeldWhenHidden`). From the shell
        // they change with the page in front, and a changed value reaches even a skipped tab: a page hiding the
        // bar moved the hidden Trends page, its list dropped and rebuilt its markers, and each rebuild read 400
        // days of readings on the main thread (20 Nov 2026).
        .environment(\.noopTabBarCover, tabBarCover)
        .environment(\.noopRailReclaim, railReclaim)
        .environment(\.noopLiveBarInset, liveBarInset)
        // A tab out of sight keeps its own page's accent, so leaving it changes nothing it reads.
        .environment(\.noopAccent, shown ? sectionAccent : NoopAccent.page(.of(NoopAmbient.color(for: tab.root, warmEffort: false)), theme))
        .environment(\.noopSheetStack, sheetStack)
        .opacity(shown ? 1 : 0)
        .allowsHitTesting(shown)
        .accessibilityHidden(!shown)
    }

    /// One page of a tab's stack: the real navigation when it is in front, else a stand-in for its place.
    private func stackPage(_ entry: NoopStackEntry, in tab: NoopTab) -> some View {
        let front = stackTab == tab && entry.depth == navigation.path.count - 1
        let id = "\(entry.depth)-\(entry.route.rawValue)"
        // Ends at the entry's own route: a page sliding out on a back is drawn once more after the path has
        // shortened, and built from that path it drew the page beneath it instead, a whole new Today (7 Dec 2026).
        let path = stackTab == tab ? Array(navigation.path.prefix(entry.depth)) + [entry.route] : [tab.root]
        // A tab's own page keeps the app's navigation for life and draws the route it is given. It got a
        // stand-in whenever it was not in front, so every tab switch handed two pages another object and SwiftUI
        // went through both of them: about 20 ms of each switch on an iPhone 11 Pro Max (10 Dec 2026).
        let root = entry.depth == 0
        let nav = front || root ? navigation : stackNavs.nav(for: entry, in: tab, path: path, from: navigation)
        return page(for: nav, route: entry.route)
            .environment(\.noopWindow, Self.singleColumnRoutes.contains(entry.route) ? window.singleColumn : window)
            .noopThemePage()
            // A hidden tab does not read the swipe: the read would redraw it, held or not, and show its pages.
            .environment(\.noopPageHidden, !front && (stackTab != tab || systemSwipe.beneath == nil))
            .environment(\.noopScrollKey, "\(entry.depth + 1)-\(entry.route.rawValue)")
            .environment(\.noopScrollMemory, nav.scrollMemory)
            .environment(\.noopSettingsSurface, entry.route.isSettingsPage)
            .environment(\.noopPageTitle, entry.route.screenTitle)
            .environment(\.noopBackLabel, root ? nil : nav.previousScreenTitle)
            .environment(\.noopTabRootPage, root)
            .environment(\.noopReturning, front ? navigation.arrival == .popped : true)
            .environment(\.noopStandIn, !front)
            .environment(\.noopScrollReports, front)
            .environment(\.noopVisits, (visits[id] ?? 0) + (entry.depth == 0 ? tabShows.count(for: tab, front: stackTab, atRoot: navigation.path.count == 1) : 0))
            // Edge to edge, as the shell draws its pages: each page in the system stack gets the safe area
            // back, and its 56 pt header inset then came on top of it, 62 pt too low (19 Nov 2026).
            .ignoresSafeArea(.container, edges: Self.usesCanonicalCanvas(entry.route) ? .all : [])
            .background { backdrop(for: entry.route).ignoresSafeArea() }
            .toolbar(.hidden, for: .navigationBar)
    }

    /// 1 shows Settings' search in the bar, 0 the tabs.
    private var searchAmount: Double { swiping { $0 == .settings ? 1 : 0 } }
    /// The bar itself, for pages that hide it.
    private var barShown: Double { overviewOpen ? 0 : swiping { $0.hidesTabBar ? 0 : 1 } }
    /// Today's overview is up: it takes the whole screen.
    private var overviewOpen: Bool { navigation.overviewPresented && navigation.route == .today }
    /// The page in front that carries a note from Svea: Sleep (tonight's only), Recovery, Fitness, Nutrition, Water, and Trends (Body age's).
    private var sveaPage: NoopSveaPage? {
        switch navigation.route {
        case .rest: navigation.selectedRestDay == 0 ? .sleep : nil
        case .recovery: .recovery
        case .fitness: .fitness
        case .nutrition: .nutrition
        case .hydration: .water
        // The Trends hub leads with body age, so it carries Body age's note.
        case .trends: .ages
        default: nil
        }
    }

    var body: some View {
        let _ = NoopAutoScroll.logsBodies ? Self._printChanges() : ()
        ZStack {
            NoopThemeBackdrop(route: navigation.route) {
                if navigation.route.isSettingsPage { Color.black.ignoresSafeArea() } else { NoopPremiumCanvas(route: navigation.route) }
                if !navigation.route.isSettingsPage { verifiedAmbientGlow }
            }

            // The page in front and the page a back lands on, as one list keyed by place in the stack
            // (13 Nov 2026). The page beneath stays alive, hidden, as UINavigationController keeps the
            // screen before: a back swipe shows the real page, and when it lands that same page is the
            // page in front. Before, the page beneath was a new copy built as the swipe began and dropped
            // when it landed for a third: each started empty, so a back showed placeholder figures, the
            // real ones, a flash of the placeholders again, and cards growing as their data arrived.
            // Pages outside the tabs' stacks (a deep link straight to a page) keep the shell's own layers.
            ForEach(pageLayers.filter { layer in !NoopTab.allCases.contains { $0.root == layer.nav.path.first } }) { layer in
                pageLayer(layer)
            }
            // A hidden tab is held as it was: built, with its state and scroll, but skipped by every update until it
            // shows again. Before, all four stacks redrew on every change, hidden or not: switching tabs froze a
            // phone 43 times in 35 s, up to 1.7 s each.
            // Built with the first frame: only the tab in front. The others follow (`buildTabsAhead`).
            ForEach(NoopTab.allCases) { tab in
                if tabIsBuilt(tab) {
                    NoopHeldWhenHidden(hidden: stackTab != tab, data: heldData(tab)) { tabStack(tab) }.equatable()
                }
            }

            // Re-read as a back swipe moves, so the bar's morph follows the finger without the shell.
            NoopBackSwipeReader(track: backSwipe.track, system: systemSwipe) {
                if barShown > 0 {
                    let bars = barsPlace
                    let rail = railShift
                    ZStack {
                        VStack(spacing: 6) {
                            Spacer()
                            // The app's one toast (`NoopToastCenter`), stacked above everything at the bottom.
                            NoopToastSlot()
                                .frame(width: bars.width)
                            // Svea on the pages she writes a note for, in her one look, just above the bar.
                            if let page = sveaPage {
                                NoopSveaPageFloat(page: page, navigation: navigation, folded: tabBarScroll.pageScrolled)
                                    .padding(.bottom, 6)
                            }
                            if liftSession.isActive {
                                NoopLiftLiveBar(navigation: navigation)
                                    .frame(width: bars.width)
                                    .transition(reduceMotion
                                        ? .opacity
                                        : .move(edge: .bottom).combined(with: .opacity))
                            } else if model.workoutStart != nil {
                                NoopCardioLiveBar(navigation: navigation, measured: true)
                                    .frame(width: bars.width)
                            }
                            if rail == nil {
                                // On the Settings page the bar becomes its search, within reach, as Apple's Settings does. One
                                // glass bar morphs between the two, following a back swipe's finger (5 Nov 2026).
                                NoopMorphingBottomBar(navigation: navigation, search: searchAmount)
                                    .frame(width: bars.width)
                            } else if searchAmount > 0 {
                                // Beside the rail the search keeps the bar's place in the column, fading with a back swipe.
                                // On a split window it stands before the fold, under you and your devices, where the hub
                                // leaves room: after it, it covered the last page row (Duo review, 18 Dec 2026). The
                                // results still come after the fold.
                                let place = searchPlace ?? bars
                                NoopSettingsSearchBar(navigation: navigation)
                                    .frame(width: place.width)
                                    .offset(x: place.shift - bars.shift)
                                    .opacity(searchAmount)
                            }
                        }
                        .padding(.bottom, NoopBottomNavigation.edge)
                        .offset(x: bars.shift)
                        .opacity(barShown)
                        // The search rides up with the keyboard; the tab bar stays put under it, as before.
                        .ignoresSafeArea(navigation.route == .settings ? .container : .all, edges: .bottom)
                        // Slides away while a page scrolls down, when the wearer turned that on.
                        .offset(y: tabBarScroll.hidden && !reduceMotion ? 130 : 0)
                        .opacity(tabBarScroll.hidden ? 0 : 1)
                        .noopAnimation(NoopMotion.reveal, value: tabBarScroll.hidden)
                        .onChange(of: navigation.route) { _, _ in tabBarScroll.pageChanged() }
                        // The rail stands in the status column, clear of every page, so it never slides away. Measured
                        // from the screen's top and bottom edges, so the keyboard never moves it (`railTop`).
                        if let rail {
                            NoopBottomNavigation(navigation: navigation, rail: true)
                                .frame(maxHeight: .infinity)
                                .padding(.top, window.railTop)
                                .padding(.bottom, NoopBottomNavigation.edge)
                                .offset(x: rail)
                                .opacity(barShown)
                                .ignoresSafeArea(.all, edges: [.top, .bottom])
                        }
                    }
                }
            }
            .zIndex(5)

            NoopSveaChatsSidebar(navigation: navigation)
                .zIndex(6)

            if let overlay = navigation.overlay {
                // Every sheet is the designed one. Those that carry figures read the wearer's record in
                // Release (day log, night journal, logged items, goal editor); the rest are catalogs,
                // confirmations of real actions, or navigation.
                NoopOverlayHost(overlay: overlay, navigation: navigation)
                    // Sheets are drawn edge to edge like the fixture shell's. Without this the
                    // bottom safe area stayed out of the layer: every sheet stopped ~34 pt above
                    // the screen edge with an undimmed strip of the page showing beneath it.
                    .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                    .ignoresSafeArea()
                    // VoiceOver stays inside the overlay, and its escape gesture closes it (a confirmation cancels).
                    .accessibilityElement(children: .contain)
                    .accessibilityAddTraits(.isModal)
                    .accessibilityAction(.escape) { navigation.dismissOverlay() }
                    .zIndex(20)
            }
        }
        .foregroundStyle(NoopHTMLColor.ink)
        .font(NoopHTMLFont.sans(14))
        .preferredColorScheme(.dark)
        .contentShape(Rectangle())
        .background { shellWatchers }
        .onAppear { NoopAutoScroll.firstFrameMarks() }
        .task { await buildTabsAhead() }
        // Shake to report a bug, except mid-session, where a shake is a stride, not a request.
        .onReceive(NotificationCenter.default.publisher(for: .noopDeviceDidShake)) { _ in
            guard bugReport == nil, !liftSession.isActive, !navigation.sessionRunning, model.workoutStart == nil else { return }
            NoopHaptics.play(.tick)
            bugReport = NoopBugReportDraft.capture()
        }
        // The bell's note asks for the same sheet a shake opens.
        .onReceive(NotificationCenter.default.publisher(for: .noopOpenBugReport)) { _ in
            guard bugReport == nil else { return }
            bugReport = NoopBugReportDraft.capture()
        }
        .onAppear {
            // A tap on a back control plays the back swipe's slide, so both look the same.
            let swipe = backSwipe
            navigation.animatedBack = { [weak navigation] pop in
                // A tab's stack: the system stack plays the back itself.
                guard let navigation, !NoopTab.allCases.contains(where: { $0.root == navigation.path.first }) else { return false }
                // A slide is already under way: a second tap is the same back, not one more page.
                guard !swipe.active else { return true }
                guard !UIAccessibility.isReduceMotionEnabled else { return false }
                let standIn = navigation.standIn()
                standIn.back()
                guard standIn.route != navigation.route else { return false }
                swipe.began(revealing: reveal(standIn))
                swipe.slideOff(width: swipe.pageWidth) {
                    navigation.popsQuietly = true
                    pop()
                    navigation.popsQuietly = false
                }
                return true
            }
        }
        #if DEBUG
        .task { await runScript() }
        // A report left reading when the app closed reads again now (its pages were kept).
        .task { await labDraft.resumePending() }
        .modifier(NoopLabReadyBanner(draft: labDraft, navigation: navigation, shown: $labReadyBanner))
        #endif
        .sheet(item: $bugReport) { draft in
            NoopBugReportSheet(draft: draft, logText: { model.live.exportableLogText() }) { bugReport = nil }
                .noopSheet([.large])
        }
        .sheet(isPresented: Binding(get: { navigation.fitnessSheet != nil }, set: { if !$0 { navigation.fitnessSheet = nil } })) {
            NoopFitnessSheet(navigation: navigation, fitness: fitnessStore)
                .environment(\.noopAccent, sectionAccent)
        }
        .sheet(item: Binding(get: { navigation.cardioFinish.map(NoopTappedActivity.init) },
                             set: { navigation.cardioFinish = $0?.row })) { item in
            NoopCardioFinishSheet(row: item.row)
                .environment(repo)
                .noopSheet()
        }
        // `--noop-auto-picker`: the exercise library, then the custom exercise sheet, over Today, for pictures of them.
        .sheet(isPresented: Binding(get: { pickerCheck != nil }, set: { if !$0 { pickerCheck = nil } })) {
            if pickerCheck == "custom" { NoopFitnessCustomExercise { _ in }.noopSheet() }
            else { NoopFitnessExercisePicker(yours: []).noopSheet() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NoopAutoScroll.exercisePicker)) { pickerCheck = $0.object as? String }
        .sheet(item: Binding(get: { tappedActivity.map(NoopTappedActivity.init) }, set: { tappedActivity = $0?.row })) { item in
            NoopActivityConfirmSheet(row: item.row)
                .environment(repo)
                .noopSheet()
                .zoomDestination(id: "session-\(tappedActivityStart)", namespace: shellZoom)
        }
        .noopProgressUpkeep(repo: repo, navigation: navigation)
        // The progression's moments (morning, rungs, medals, chests), held back while a workout or any sheet is up.
        .noopProgressMoments(repo: repo, navigation: navigation,
                             sessionUp: liftSession.isActive || model.workoutStart != nil || tappedActivity != nil)
        .noopClosedExplainer()
        .modifier(NoopAskSveaHandoff(navigation: navigation, coach: coach))
        .modifier(NoopSveaPageNotesUpkeep(coach: coach))
        .onChange(of: navigation.openSessionStart) { _, start in
            guard let start else { return }
            navigation.openSessionStart = nil
            openActivity(near: start)
        }
        .sheet(isPresented: $navigation.sveaSheetOpen) {
            NoopSveaCoach(navigation: navigation)
                .environment(\.noopSveaInSheet, true)
                .environment(repo)
                .presentationBackground { NoopSheetGround { NoopHTMLColor.canvas } }
                .presentationCornerRadius(32)
                .noopSheetPane()
        }
        .sheet(item: $navigation.metricSheet) { request in
            NoopMetricSheet(metrics: request.metrics, selectedID: request.selectedID)
                .environment(repo)
                .noopSheet()
                .environment(\.noopAccent, sectionAccent)
                // On a split window the rows that open a measure sit after the fold: it takes the side before it.
                .environment(\.noopSheetSide, .leading)
        }
        .modifier(NoopAddSheetPresenter(navigation: navigation))
        .modifier(NoopJetLagPresenter(repo: repo))
        .modifier(NoopGuidePresenter(navigation: navigation))
        .sheet(item: Binding(get: { navigation.sleepSheet.map(NoopSleepSheetItem.init) },
                             set: { navigation.sleepSheet = $0?.route })) { item in
            sleepSheetPage(item.route)
        }
        .modifier(NoopFlagSheetPresenter(navigation: navigation, flag: \.heartSheetPresented, name: "heart") {
            heartSheetPage.modifier(NoopShellZoomInto(id: "heart", navigation: navigation, namespace: shellZoom))
        })
        .modifier(NoopFlagSheetPresenter(navigation: navigation, flag: \.energySheetPresented, name: "energy") {
            energySheetPage
        })
        .modifier(NoopFlagSheetPresenter(navigation: navigation, flag: \.stressSheetPresented, name: "stress") {
            stressSheetPage.modifier(NoopShellZoomInto(id: "stress", navigation: navigation, namespace: shellZoom))
        })
        .modifier(NoopFlagSheetPresenter(navigation: navigation, flag: \.fastingSheetPresented, name: "fasting") {
            fastingSheetPage
        })
        .modifier(NoopSoberUrgePresenter(navigation: navigation))
        .modifier(NoopFlagSheetPresenter(navigation: navigation, flag: \.stacksSheetPresented, name: "stacks") {
            NoopStacksSheet(navigation: navigation).noopSheet()
        })
        .modifier(NoopFlagSheetPresenter(navigation: navigation, flag: \.medicinesSheetPresented, name: "medicines") {
            NoopMedicinesSheet(navigation: navigation).noopSheet()
        })
        .sheet(isPresented: $navigation.zonesSheetPresented) {
            NoopZonesSheet(navigation: navigation)
        }
        .sheet(isPresented: $navigation.labPickerPresented) {
            NoopLabPicker(navigation: navigation, draft: labDraft)
                .environment(\.noopScrollMemory, NoopScrollMemory())
                .environment(\.noopScrollKey, "lab-picker-sheet")
                .noopSheet()
        }
        .onReceive(NotificationCenter.default.publisher(for: NoopFitnessModel.changed)) { _ in
            navigation.workoutRevision += 1
        }
        .onChange(of: router.logRequested, initial: true) { _, asked in
            guard asked else { return }
            router.logRequested = false
            navigation.plus()
        }
        // Lets any sheet open another on top of itself.
        .environment(\.noopSheetStack, sheetStack)
        .environment(\.noopShellZoom, shellZoom)
        .environment(\.noopLiveBarInset, liveBarInset)
        .environment(\.noopTabBarCover, tabBarCover)
        .environment(\.noopRailReclaim, railReclaim)
        // Canonical pages measure their 56 pt header inset from the full 402 x 874 canvas, exactly
        // like the fixture shell. Without the top edge, SwiftUI first removes the status-bar safe
        // area and NoopScreen adds 56 pt again, putting every verified Lab/Breathe page about 60 pt
        // too low. Without the bottom edge, every scroll view stopped ~34 pt above the screen edge
        // instead of running under the tab bar as the HTML does.
        .ignoresSafeArea(.container, edges: usesCanonicalCanvas ? .all : [])
        .modifier(NoopRealtimeHRHold())
        .environment(\.noopBackLabel, navigation.previousScreenTitle)
        .environment(\.noopPageTitle, navigation.currentScreenTitle)
        .environment(\.noopSettingsSurface, navigation.route.isSettingsPage)
        // Today's record for any Share button, so a card made from a session can carry the day too.
        .environment(\.auraDayStore, dayStore)
        // The one Fitness model, for a session sheet's training load (pages and sheets alike).
        .environment(fitnessStore)
        .environment(\.noopScrollKey, navigation.scrollKey)
        .environment(\.noopAccent, sectionAccent)
        .environment(\.noopScrollMemory, navigation.scrollMemory)
        .onAppear {
            // Svea's routine tools plan on this one (set here, not in its init: see `NoopFitnessSettings.live`).
            NoopFitnessSettings.live = fitnessSettings
            NoopAISwitches.settle(hasProvider: coach.isConfigured)
            // Apple Health's weigh-ins count for her charts too, as on Fitness and Trends.
            coach.extraWeightReadings = { [repo] in
                guard let store = await repo.storeHandle() else { return [] }
                let logged = (try? await store.bodyMeasurements(deviceId: repo.deviceId)) ?? []
                return await NoopFitnessBodyScreen.mergingHealth(logged, store: store)
                    .filter { $0.kind == .weight }
                    .map { (date: Date(timeIntervalSince1970: TimeInterval($0.ts)), kg: $0.value) }
            }
        }
        .modifier(Loads(navigation: navigation, instrumentStore: instrumentStore, restStore: restStore, dayStore: dayStore,
                        trendsStore: trendsStore, youStore: youStore, historyStore: historyStore, agesStore: agesStore,
                        minutes: Self.fiveMinutes))
    }

    /// The five-minute bucket keeps "the day so far" moving between syncs, as returning to Today did.
    private static var fiveMinutes: Int { Int(Date().timeIntervalSince1970) / 300 }

    /// The section's accent for NoopSystem components: the same colour as its ambient glow below.
    private var sectionAccent: NoopAccent { NoopAccent.page(.of(NoopAmbient.color(for: navigation.route, warmEffort: false)), theme) }

    private var verifiedAmbientGlow: some View { ambientGlow(for: navigation.route) }

    /// A page's backdrop as the shell paints it under that page: black for a settings page, otherwise the
    /// canvas and the page's ambient glow. The page under a back swipe is drawn on its own, so that the
    /// page that takes over from it when the swipe lands looks the same, the glow included.
    private func backdrop(for route: NoopRoute) -> some View {
        NoopThemeBackdrop(route: route) {
            if route.isSettingsPage {
                Color.black.ignoresSafeArea()
            } else {
                ZStack {
                    NoopPremiumCanvas(route: route)
                    ambientGlow(for: route)
                }
            }
        }
    }

    @ViewBuilder
    private func ambientGlow(for route: NoopRoute) -> some View {
        if Self.usesCanonicalCanvas(route) && route.act == .night {
            NoopNightAmbientGlow()
        } else if Self.usesCanonicalCanvas(route) {
            let act = route.act
            let isLab = act == .ages || act == .svea || act == .goals
            // Amber meant "above what today can take" — a verdict production has no engine for.
            let warmEffort = false
            // Today with the weather sky on: the glow is the sky's own colour, so the page below the sky
            // keeps the weather instead of the usual blue.
            let sky = route == .today ? DaySky.now : nil
            // Neon's body age ring says nothing about good or bad, so the light behind it does not either.
            // Breathing's card is a violet blue there, and so is its page.
            let neon: Color? = theme != .neon ? nil : route == .trends ? Color(hex: 0xF56DB8) : Self.canonicalBreatheRoutes.contains(route) ? Color(hex: 0x5B5FE6) : nil
            let color = sky.map(NoopWeatherSky.glow) ?? (neon ?? NoopAmbient.color(for: route, warmEffort: warmEffort))
            let opacity = sky == nil ? NoopAmbient.opacity(for: route, warmEffort: warmEffort) : 0.75
            VStack {
                Ellipse()
                    .fill(RadialGradient(
                        stops: [
                            .init(color: color.opacity(opacity), location: 0),
                            .init(color: color.opacity(0), location: 0.7)
                        ],
                        center: .center,
                        startRadius: 0,
                        endRadius: isLab ? 319 : 312
                    ))
                    .frame(width: isLab ? 480 : 470, height: isLab ? 420 : 410)
                    .blur(radius: 18)
                    .offset(y: isLab ? -170 : -150)
                Spacer()
            }
            // Wider than the phone; see NoopNightAmbientGlow.
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
            .ignoresSafeArea()
            // On the GPU, as NoopNightAmbientGlow and NoopPremiumCanvas.
            .drawingGroup()
            .allowsHitTesting(false)
        }
    }

    private func verifiedBack() {
        if navigation.canGoBack {
            navigation.back()
            return
        }

        switch navigation.route.act {
        case .effort:
            navigation.reset(to: .fitness)
        case .plumbing:
            navigation.reset(to: .settings)
        default:
            navigation.reset(to: navigation.route.tab.root)
        }
    }

    /// Sleep debt, Rhythm or the alarm, drawn in a sheet: over the current page, or stacked on a sheet.
    private func sleepSheetPage(_ route: NoopRoute) -> some View {
        Group {
            if route == .rhythm {
                NoopAct4Screens(navigation: navigation, trends: trendsStore.record(for: repo.deviceId),
                                ages: agesStore.record, sheetRoute: route)
            } else {
                NoopAct1Screens(navigation: navigation, rest: restStore.record, sheetRoute: route)
            }
        }
        // Its own scroll memory, fresh per sheet: the shared one opened it at the Sleep page's offset.
        .environment(\.noopScrollMemory, NoopScrollMemory())
        .environment(\.noopScrollKey, "sleep-sheet-\(route.rawValue)")
        .environment(\.noopPageInSheet, true)
        .environment(\.noopScreenTopCap, 6)
        .environment(\.noopLiveBarInset, 0)
        .noopPageSheetHeader(route.screenTitle)
        .noopSheet()
        // The sheet's own section colour, wherever it opens from: the alarm stays Sleep's on Today. Rhythm is a
        // measure sheet, and those take the page they open from.
        .environment(\.noopAccent, route == .rhythm ? sectionAccent
                                                    : NoopAccent.page(.of(NoopAmbient.color(for: route, warmEffort: false)), theme))
    }

    /// Heart, drawn in a sheet: the day of the page behind it, so a Today stepped back to a past day
    /// opens that day's Heart.
    private var heartSheetPage: some View {
        NoopAct2Screens(navigation: navigation,
                        day: navigation.route == .today && navigation.todayDayOffset > 0
                            ? (dayStore.past ?? NoopDayRecord()) : dayStore.record,
                        heartSheet: true)
            .equatable()
            .environment(fitnessSettings)
            // Its Resting heart rate and HRV rows open the metric sheet; the shell's own presenter sits
            // under this sheet and cannot show it, so this sheet presents it (as Body age does).
            .sheet(item: $navigation.metricSheet) { request in
                NoopMetricSheet(metrics: request.metrics, selectedID: request.selectedID)
                    .environment(repo)
                    .noopSheet()
                    .environment(\.noopAccent, sectionAccent)
                    .environment(\.noopSheetSide, .leading)
            }
            .noopSheet()
    }

    /// Energy, drawn in a sheet: over the page or sheet it opens from, like Heart. The one sheet
    /// of both Today cards, Energy and Calories: the Energy level of the day behind it.
    private var energySheetPage: some View {
        energyScreen(navigation)
            .environment(\.noopScrollMemory, NoopScrollMemory())
            .environment(\.noopScrollKey, "energy-sheet")
            .environment(\.noopPageInSheet, true)
            .environment(\.noopScreenTopCap, 6)
            .environment(\.noopLiveBarInset, 0)
            .noopPageSheetHeader(NoopRoute.energy.screenTitle)
            .noopSheet()
    }

    /// The Energy screen with the Energy level of the day Today shows: a past day's when Today is on one.
    private func energyScreen(_ nav: NoopNavigation) -> some View {
        let past = navigation.route == .today && navigation.todayDayOffset > 0
        let day = past ? dayStore.past : dayStore.record
        return NoopVerifiedEnergyScreen(navigation: nav, level: day?.energyLevel, ahead: day?.ahead, sessions: day?.ribbonSessions ?? [],
                                        canLog: !past, pastDay: past ? day : nil)
    }

    /// Stress, always a sheet: opens on the day of the page behind it, like Heart. It is always
    /// handed today's record, which it draws under today's date.
    private var stressSheetPage: some View {
        let d = dayStore.record
        return NoopStressSheet(timeline: d.stressTimeline.map { ($0.time, $0.level, $0.masked) },
                               scoredHours: d.stressScoredHours.map { ($0.start, $0.level, $0.masked) },
                               sleep: d.ribbonSleep.map { ($0.start, $0.end) },
                               sessions: d.ribbonSessions.map { ($0.start, $0.end, $0.sport) }, personal: d.stressPersonal,
                               startBack: navigation.route == .today ? navigation.todayDayOffset : 0,
                               onBreathe: { navigation.push(.breathe) },
                               onBreatheNow: {
                                   // The player opens first and starts at once, so the strap and the heart must be there already.
                                   let session = NoopBreatheSession.shared
                                   session.attach(model: model, live: model.live)
                                   session.once = NoopBreathCard.breath(pace: session.lockedPace)
                                   navigation.push(.bplayer)
                               }, navigation: navigation)
            .noopSheet()
    }

    /// Fasting, always a sheet, on the shared sheet glass as Heart is: the glass takes the colour
    /// of the page it opens from, and the lavender is the content's own (its ring's glow, its buttons).
    private var fastingSheetPage: some View {
        NoopFastingSheet()
            .environment(\.noopScrollMemory, NoopScrollMemory())
            .environment(\.noopScrollKey, "fasting-sheet")
            .environment(\.noopPageInSheet, true)
            .environment(\.noopScreenTopCap, 6)
            .environment(\.noopLiveBarInset, 0)
            .environment(\.noopAccent, NoopAccent.page(.of(NoopIntakeTone.fasting), theme))
            .noopPageSheetHeader(NoopRoute.fasting.screenTitle)
            .noopSheet()
    }

    /// A sheet opened from inside a sheet (`NoopNavigation.stackedSheets`).
    @ViewBuilder
    private func stackedSheetPage(_ route: NoopRoute) -> some View {
        if route == .heart { heartSheetPage } else if route == .energy { energySheetPage } else if route == .stress { stressSheetPage } else if route == .fasting { fastingSheetPage } else if route == .zones { NoopZonesSheet(navigation: navigation) } else { sleepSheetPage(route) }
    }

    /// One route's page. The shell draws its own from here, and a back swipe the one it would land on.
    @ViewBuilder
    private func page(for nav: NoopNavigation, route: NoopRoute) -> some View {
        if route == .energy {
            energyScreen(nav)
        } else if route == .nutrition {
            NoopNutritionScreen(navigation: nav)
        } else if route.act == .fitness {
            NoopFitnessScreens(navigation: nav, fitness: fitnessStore, layout: fitnessSettings, shownRoute: route)
                .environment(fitnessSettings)
                .environment(liftFlow)
        } else if Self.canonicalSveaRoutes.contains(route) {
            NoopAct7Screens(navigation: nav)
        } else if route == .cycle {
            NoopCyclePage(navigation: nav)
        } else if route == .findings {
            NoopFindingsPage(navigation: nav)
        } else if route == .mealPlan {
            NoopMealPlanPage(navigation: nav)
        } else if route == .youPage {
            NoopYouPage(navigation: nav, agesStore: agesStore)
        } else if route == .youTrophies {
            NoopYouTrophiesPage(navigation: nav)
        } else if route == .youHighlights {
            NoopYouHighlightsPage(navigation: nav)
        } else if route == .youLooks {
            NoopYouLooksPage(navigation: nav)
        } else if route == .sober {
            NoopSoberPage(navigation: nav)
        } else if route == .hydration {
            // Water can be a tab's own page. Drawn through the settings screens, it paid for their one large
            // switch in the frame that builds the tab after launch: 26 ms on an iPhone 11 Pro Max (10 Dec 2026).
            NoopWaterPage(navigation: nav)
        } else if Self.canonicalYouRoutes.contains(route) {
            NoopAct5Screens(navigation: nav, you: youStore.record,
                            battery: WidgetSnapshot.activeBatteryPct(from: model),
                            history: historyStore.record)
        } else if Self.canonicalAgesRoutes.contains(route) {
            NoopAct6Screens(navigation: nav, measured: agesStore.record)
        } else if Self.canonicalEffortRoutes.contains(route) {
            NoopAct3Screens(navigation: nav,
                            battery: WidgetSnapshot.activeBatteryPct(from: model))
        } else if Self.canonicalPictureRoutes.contains(route) {
            NoopAct4Screens(navigation: nav, trends: trendsStore.record(for: repo.deviceId),
                            battery: WidgetSnapshot.activeBatteryPct(from: model),
                            ages: agesStore.record, shownRoute: route)
        } else if Self.canonicalDayRoutes.contains(route) {
            NoopAct2Screens(navigation: nav, day: route == .today && nav.todayDayOffset > 0 ? (dayStore.past ?? NoopDayRecord()) : dayStore.record,
                            battery: WidgetSnapshot.activeBatteryPct(from: model),
                            charging: strapCharging,
                            displayName: profile.displayName, shownRoute: route,
                            cycleShift: dayStore.record.cycleShift)
                .equatable()
                // Today's Next workout tile reads the plans.
                .environment(fitnessSettings)
        } else if Self.canonicalNightRoutes.contains(route) {
            NoopAct1Screens(navigation: nav, rest: restStore.record,
                            battery: WidgetSnapshot.activeBatteryPct(from: model), shownRoute: route)
        } else if Self.canonicalLabRoutes.contains(route) {
            NoopAct8Screens(navigation: nav, labDraft: labDraft)
        } else if Self.canonicalBreatheRoutes.contains(route) {
            NoopBreatheScreens(navigation: nav)
        } else if Self.canonicalDataRoutes.contains(route) {
            NoopDataScreen(navigation: nav)
        } else if Self.canonicalInstrumentRoutes.contains(route) {
            NoopAct9Screens(navigation: nav, data: instrumentStore.data(for: repo.deviceId), loadState: instrumentStore.state(for: repo.deviceId),
                              retry: { Task { await instrumentStore.load(from: repo, force: true) } })
        } else if Self.canonicalLiftRoutes.contains(route) {
            NoopAct10Screens(navigation: nav, flow: liftFlow)
        } else {
            NoopVerifiedRouteScreen(
                route: route,
                repo: repo,
                backAction: verifiedBack
            )
        }

    }

    /// A page's place in the stack. The page beneath and the page that takes over when a back lands share it,
    /// so SwiftUI keeps the one page, its loaded figures and scroll position, instead of building another.
    private static func layerID(_ nav: NoopNavigation) -> String { "\(nav.path.count - 1)-\(nav.route.rawValue)" }

    /// The tab pages kept out of sight, the page beneath (when a back has somewhere to land), then the page in
    /// front. A tab tap used to build the tab's page from nothing and drop the one it left: about half a
    /// second of a busy main thread per tap. A kept page shares its id
    /// with the tab's root, so a tap shows the page already built.
    private var pageLayers: [NoopPageLayer] {
        let frontID = Self.layerID(navigation)
        if navigation.path.count == 1, let tab = NoopTab.allCases.first(where: { $0.root == navigation.route }) {
            keptTabs.keep(tab) { navigation.standIn() }
        }
        var layers: [NoopPageLayer] = []
        let under = beneathNavigation().flatMap { Self.layerID($0) != frontID ? $0 : nil }
        let underID = under.map(Self.layerID)
        for nav in keptTabs.pages {
            let id = Self.layerID(nav)
            if id != frontID, id != underID { layers.append(NoopPageLayer(id: id, nav: nav, front: false, kept: true)) }
        }
        if let under, let underID { layers.append(NoopPageLayer(id: underID, nav: under, front: false)) }
        layers.append(NoopPageLayer(id: frontID, nav: navigation, front: true))
        return layers
    }

    /// Where a back swipe from here lands, worked out on a stand-in once per stack.
    private func beneathNavigation() -> NoopNavigation? {
        if let held = beneath.held(for: navigation.path) { return held }
        let standIn = navigation.standIn()
        var under: NoopNavigation?
        if standIn.hasSwipeBack {
            verifiedSwipeBack(on: standIn)
            if standIn.route != navigation.route { under = standIn }
        }
        beneath.hold(under, for: navigation.path)
        return under
    }

    /// A back is starting toward `landing`: the kept page when it is that page, else `landing` drawn new.
    /// Each reveal counts as a visit, so the page reads its figures again and replays its draw-ins, as the
    /// page built for every back used to.
    private func reveal(_ landing: NoopNavigation) -> NoopNavigation {
        let id = Self.layerID(landing)
        var page = landing
        if let held = beneathNavigation(), Self.layerID(held) == id { page = held } else { beneath.hold(landing, for: navigation.path) }
        visits[id, default: 0] += 1
        beneath.revealed = id
        return page
    }

    /// A back that lands without a slide first (Reduce Motion, a page shrinking into its tile) still counts as a
    /// visit to the kept page; one that slid counted when its slide began.
    private func countVisit(from old: [NoopRoute], to new: [NoopRoute]) {
        let popped = new.count == old.count - 1 && Array(old.prefix(new.count)) == new
        let id = Self.layerID(navigation)
        if popped, beneath.revealed != id { visits[id, default: 0] += 1 }
        beneath.revealed = nil
        // A kept tab page shown again reads its figures and replays its draw-ins, as the page built for
        // every tab tap used to (Today's rings sweep each time Today shows, 7 Nov 2026).
        let tab = new.count == 1 ? NoopTab.allCases.first { $0.root == new[0] } : nil
        // Only a return to the root inside the same tab counts here; a switch to the tab is counted while it
        // is drawn (`NoopTabShows`).
        if keptTabs.changed(to: tab), !popped, old != new, old.first == new.first { visits[id, default: 0] += 1 }
    }

    /// One page of the stack, in front or kept beneath. Every modifier is the same for both, only their
    /// values change, so the page keeps its identity when it moves from beneath to the front.
    private func pageLayer(_ layer: NoopPageLayer) -> some View {
        let nav = layer.nav
        let width = window.full
        let sliding = backSwipe.active && !backSwipe.covering
        // Beneath, it shows only while a back is under way; otherwise it waits out of sight.
        // A kept tab page waits out of sight whatever happens in front of it.
        let shown = layer.front || (!layer.kept && (backSwipe.active || navigation.closingToOrigin))
        return page(for: nav, route: nav.route)
            .environment(\.noopWindow, Self.singleColumnRoutes.contains(nav.route) ? window.singleColumn : window)
            .noopThemePage()
            .environment(\.noopPageHidden, !shown)
            .environment(\.noopScrollKey, nav.scrollKey)
            .environment(\.noopScrollMemory, nav.scrollMemory)
            // Each page keeps its own look and name, whatever page is in front of it.
            .environment(\.noopSettingsSurface, nav.route.isSettingsPage)
            .environment(\.noopPageTitle, nav.currentScreenTitle)
            .environment(\.noopBackLabel, nav.previousScreenTitle)
            // A page you go back to is shown as you left it: its figures do not count up again.
            .environment(\.noopReturning, layer.front ? navigation.arrival == .popped : true)
            .environment(\.noopStandIn, !layer.front)
            // Only the page in front moves the tab bar.
            .environment(\.noopScrollReports, layer.front)
            .environment(\.noopVisits, visits[layer.id] ?? 0)
            .background {
                if !layer.front {
                    ZStack {
                        NoopHTMLColor.canvas
                        backdrop(for: nav.route)
                    }
                    .ignoresSafeArea()
                } else if sliding {
                    // Opaque while it slides, so the page beneath does not show through it.
                    ZStack {
                        NoopHTMLColor.canvas
                        NoopThemeBackdrop(route: nav.route) {
                            if nav.route.isSettingsPage { Color.black } else { verifiedAmbientGlow }
                        }
                    }
                    .ignoresSafeArea()
                }
            }
            .overlay(alignment: .leading) {
                if layer.front && sliding {
                    LinearGradient(colors: [.clear, .black.opacity(0.28)], startPoint: .leading, endPoint: .trailing)
                        .frame(width: 14)
                        .offset(x: -14)
                        .ignoresSafeArea()
                        .allowsHitTesting(false)
                }
            }
            .modifier(NoopBackSwipeFollow(track: backSwipe.track, front: layer.front, sliding: sliding, width: width))
            // A push fades the page it leaves inside the push's own animation, as its removal did before.
            .opacity(shown ? 1 : 0)
            .allowsHitTesting(layer.front)
            .accessibilityHidden(!layer.front)
            // Deeper pages draw above shallower ones, so a pushed page arrives over the one it leaves.
            .zIndex(0.01 * Double(min(nav.path.count, 9)))
            // Same arrival grammar as the fixture shell: a push rises 9 pt, a tab arrival
            // crossfades, and a cover (the finished-session landing) slides up and leaves down.
            .transition(.asymmetric(insertion: verifiedInsertion, removal: verifiedRemoval))
    }

    /// The page arriving. Before 5 Nov 2026 the page leaving was removed at once while the new one faded in
    /// from nothing, so every push and back showed a few empty frames (and the glass tab bar dimmed with
    /// them); a back also rose 9 pt like a push, because it kept the last push's arrival.
    private var verifiedInsertion: AnyTransition {
        if backSwipe.landing { return .identity }
        if reduceMotion { return navigation.arrival == .popped ? .identity : .opacity }
        switch navigation.arrival {
        case .coverIn: return .move(edge: .bottom)
        case .pushed:
            // Opened from a ring, tile or card, the card grows into the page; any other push rises.
            if let origin = navigation.pushOrigin { return grow(from: origin) }
            return .opacity.combined(with: .offset(y: 9))
        // Already there, underneath the page leaving.
        case .popped: return .identity
        case .arrived, .coverOut: return .opacity
        }
    }

    /// The page leaving fades under whatever replaces it. SwiftUI keeps the transition a page was inserted
    /// with, so this does not depend on how the page will leave. Removed at once before, it left empty frames
    /// while the new page faded in. A back swipe's landing pops without animation, so it goes in one frame.
    private var verifiedRemoval: AnyTransition {
        // A back from a page that grew out of a ring, tile or card: it shrinks back into that card.
        if navigation.closingToOrigin, let origin = navigation.origins[navigation.route] { return grow(from: origin) }
        if !reduceMotion, navigation.arrival == .coverOut { return .move(edge: .bottom) }
        return .opacity
    }

    /// The card at `origin` growing into the page (insertion) or the page shrinking back into it (removal).
    private func grow(from origin: CGRect) -> AnyTransition {
        let backdrop = AnyView(backdrop(for: navigation.route))
        return .modifier(active: NoopCardGrow(progress: 0, origin: origin, backdrop: backdrop),
                         identity: NoopCardGrow(progress: 1, origin: origin, backdrop: backdrop))
    }

    /// A swipe anywhere on the page, as in Settings. A sheet drawn over the page closes first, on a swipe
    /// from its edge only and without the page moving: the rest of a sheet is its own to scroll and drag.
    private var verifiedBackSwipe: some View {
        NoopBackSwipeRecognizer(
            // The tabs' stacks go back on Apple's own swipe.
            canStart: { navigation.overlay == nil ? stackTab == nil && navigation.hasSwipeBack : $0 <= 32 },
            began: swipeBegan, moved: swipeMoved, ended: swipeEnded)
    }

    private func swipeBegan() {
        guard navigation.overlay == nil else { return }
        // The page kept beneath, already loaded and drawn as it was left.
        backSwipe.began(revealing: beneathNavigation().map(reveal))
    }

    private func swipeMoved(_ x: CGFloat) {
        if navigation.overlay == nil { backSwipe.moved(to: x) }
    }

    private func swipeEnded(_ commit: Bool, _ width: CGFloat, _ velocity: CGFloat) {
        if navigation.overlay != nil {
            if commit { navigation.back() }
        } else if commit {
            backSwipe.finish(width: width, velocity: velocity) {
                navigation.popsQuietly = true
                verifiedSwipeBack(on: navigation)
                navigation.popsQuietly = false
            }
        } else {
            backSwipe.cancelled(width: width)
        }
    }

    #if DEBUG
    /// `--noop-script "push:strain wait:1.5 back wait:1 swipe:slow tab:Trends ..."`: drives the same push, back, back-swipe and tab
    /// code a finger does, for recording transitions on the simulator. `swipe:` takes slow (2 s to the end),
    /// half (stops at half way, then lets go), cancel (to 40 %, then back) or fast (a flick).
    private func runScript() async {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--noop-script"), i + 1 < args.count else { return }
        try? await Task.sleep(for: .seconds(3))
        let width = window.full
        for step in args[i + 1].split(separator: " ") {
            let parts = step.split(separator: ":").map(String.init)
            switch parts[0] {
            case "push": if let r = NoopRoute(rawValue: parts[1]) { navigation.push(r) }
            case "back": navigation.back()
            case "tab": if let tab = NoopTab(rawValue: parts[1]) { navigation.select(tab: tab) }
            case "wait": try? await Task.sleep(for: .seconds(Double(parts[1]) ?? 1))
            case "swipe":
                let (to, seconds, commit): (CGFloat, Double, Bool) = switch parts[1] {
                case "slow": (0.85, 2.0, true)
                case "half": (0.5, 1.2, true)
                case "cancel": (0.4, 1.0, false)
                default: (0.3, 0.15, true)
                }
                swipeBegan()
                let steps = Int(seconds * 60)
                for n in 1...steps {
                    swipeMoved(width * to * CGFloat(n) / CGFloat(steps))
                    try? await Task.sleep(for: .seconds(1.0 / 60))
                }
                if !commit {
                    for n in stride(from: steps, through: 0, by: -2) {
                        swipeMoved(width * to * CGFloat(n) / CGFloat(steps))
                        try? await Task.sleep(for: .seconds(1.0 / 60))
                    }
                }
                swipeEnded(commit, width, 0)
            default: break
            }
        }
    }
    #endif

    private func verifiedSwipeBack(on navigation: NoopNavigation) {
        switch navigation.route {
        case .labs:
            navigation.back(or: .trends)
        case .picker, .review:
            navigation.back(or: .labs)
        case .breathe:
            navigation.back(or: .today)
        case .bcatalog, .bplayer, .bsweep, .bfound:
            navigation.back(or: .breathe)
        case .data:
            navigation.back(or: .settings)
        case .importHistory, .backup:
            navigation.back(or: .data)
        case .reading, .imported, .rejected:
            // These are forward-only states and draw no back control.
            return
        case .instrumentIndex:
            navigation.back(or: .trends)
        case .instrumentMetric, .instrumentCompare, .instrumentEffects:
            navigation.back(or: .instrumentIndex)
        case .instrumentRaw:
            navigation.back(or: .instrumentIndex)
        case .instrumentCapture:
            navigation.back(or: .instrumentRaw)
        default:
            // Every other route follows the canonical back map, exactly as its chevron does.
            // This used to fall through only when the route hid the tab bar, so swiping back
            // silently did nothing on Heart, Vitals, Stress, Tonight, every You page, etc.
            if !usesCanonicalCanvas {
                // The fail-closed placeholder draws its own back control (verifiedBack).
                if navigation === self.navigation { verifiedBack() }
            } else {
                navigation.handleBackSwipe(
                    startX: 0, translation: CGSize(width: 79, height: 0))
            }
        }
    }
}

/// The shell's loads and what starts them. Its own modifier, so a data refresh, a scene change, a settings write, the
/// start and end of a sync and a saved session run this and not the shell's body, which rebuilt the page in front
/// each time. The page still redraws when the record it shows changes.
private extension NoopVerifiedAppShell {
    struct Loads: ViewModifier {
        let navigation: NoopNavigation
        let instrumentStore: NoopInstrumentLiveStore
        let restStore: NoopRestStore
        let dayStore: NoopDayStore
        let trendsStore: NoopTrendsStore
        let youStore: NoopYouStore
        let historyStore: NoopHistoryStore
        let agesStore: NoopAgesStore
        /// `fiveMinutes` as the shell last ran: a pass in a later bucket still moves Today's key.
        let minutes: Int
        @Environment(Repository.self) private var repo
        @Environment(ProfileStore.self) private var profile
        @Environment(AppModel.self) private var model
        @Environment(NoopLiveGlance.self) private var live
        @Environment(\.scenePhase) private var scenePhase
        /// A hand-set sleep need changes every sleep-debt figure, so the loads that read it key on it.
        @AppStorage(SleepNeedPrefs.key) private var sleepNeedUserMinutes = 0
        /// The key each store last finished loading under. A route change re-runs a `.task(id:)` (its id
        /// goes nil while the section is off screen), so without this every tab switch and every return to
        /// Today re-ran the whole load — largely on the main actor, under the arrival animation.
        @State private var loadedKeys: [String: String] = [:]
        /// When the strap's running sync began, for the settle felt when it ends.
        @State private var syncStartedAt: Date?

        func body(content: Content) -> some View {
            content
                .task(id: whileActive(instrumentLoadKey)) {
                    await loadOnce("instrument", whileActive(instrumentLoadKey)) { await instrumentStore.load(from: repo) }
                }
                .task(id: whileActive(restLoadKey)) {
                    await loadOnce("rest", whileActive(restLoadKey)) { await restStore.load(from: repo) }
                }
                .task(id: "\(repo.loaded)-\(Repository.localDayKey(Date()))") {
                    guard repo.loaded else { return }
                    await loadJournal()
                }
                // The strap's history landing: a quiet settle once a real sync ends (a top-up under ten
                // seconds stays silent, so the phone is not tapping every few minutes), fuller after a long backlog.
                .onChange(of: live.syncing) { _, now in
                    if now { syncStartedAt = Date(); return }
                    guard let start = syncStartedAt else { return }
                    syncStartedAt = nil
                    let took = Date().timeIntervalSince(start)
                    if took >= 10 { NoopHaptics.play(took > 60 ? .syncBig : .syncDone) }
                }
                .task(id: whileActive(youLoadKey)) {
                    guard whileActive(youLoadKey) != nil else { return }
                    await youStore.load(from: repo)
                    if navigation.route == .history { await historyStore.load(from: repo) }
                }
                .task(id: whileActive(trendsLoadKey)) { await loadTrends(whileActive(trendsLoadKey)) }
                .task(id: whileActive(agesLoadKey)) { await loadAges(whileActive(agesLoadKey)) }
                // Keyed on the scene too: the task reads this view as it stood when the key last moved. Keyed on the
                // data alone it held a launch's inactive scene, and its own check for an active one then stopped it on
                // every launch (phone log, 10 Dec 2026).
                .task(id: repo.loaded && scenePhase == .active) { await loadTrendsAhead() }
                .task(id: whileActive(dayLoadKey)) { await loadDay() }
                .task(id: whileActive(pastDayLoadKey)) {
                    let asked = navigation.todayDayAsked
                    guard asked > 0, scenePhase != .background else { return }
                    await dayStore.loadPast(daysBack: asked, from: repo, profile: profile, stamp: pastDayStamp) {
                        guard navigation.todayDayAsked == asked else { return false }
                        if navigation.todayDayOffset != asked { navigation.todayDayOffset = asked }
                        return true
                    }
                }
        }

        private func loadTrends(_ key: String?) async {
            await loadOnce("trends", key) {
                await NoopPerf.time("trends.load") { await trendsStore.load(from: repo) }
                saveTrendsSnapshot()
            }
        }

        private func loadAges(_ key: String?) async {
            await loadOnce("ages", key) {
                await NoopPerf.time("ages.load") { await agesStore.load(from: repo, profile: profile) }
                saveTrendsSnapshot()
            }
        }

        private func saveTrendsSnapshot() {
            NoopTrendsSnapshot.save(deviceId: repo.deviceId, trends: trendsStore.record(for: repo.deviceId),
                                    ages: agesStore.record)
        }

        /// Sleep, Trends and Your ages are read once ahead, shortly after launch, so the first tap on Trends shows its
        /// orb with the data in it (an empty orb first). Later refreshes run on the page as
        /// before, over the record already shown.
        private func loadTrendsAhead() async {
            guard repo.loaded, scenePhase == .active else { return }
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            // Sleep first: one tap away on the tab bar, and its record reads in one pass.
            await loadOnce("rest", restKey) { await restStore.load(from: repo) }
            NoopAutoScroll.launchMark("trends-start")
            await loadTrends(trendsKey)
            await loadAges(agesKey)
            NoopAutoScroll.launchMark("trends-ready")
            // You's wear streak, ready before the page opens: once per launch and per return to the front,
            // after Trends. Once the first reading is kept, only the days not yet final are counted.
            await WearDays.shared.make(repo: repo, syncedThrough: model.live.lastSyncedAt.map(Date.init(timeIntervalSince1970:)),
                                       backfilling: model.live.backfilling)
            // The Stress sheet's first open with its kept days and overnight model in memory, as a repeat open has.
            if !Task.isCancelled { await NoopStressSheet.prepare(repo: repo) }
        }

        private func loadDay() async {
            await loadOnce("day", whileActive(dayLoadKey)) { await dayStore.load(from: repo, profile: profile) }
            NoopAutoScroll.launchMark("day-loaded")
            // Yesterday ahead of the first step back, once Today itself is on screen.
            if navigation.route == .today, navigation.todayDayOffset == 0, !Task.isCancelled {
                await dayStore.loadAhead(from: repo, profile: profile, stamp: pastDayStamp)
            }
        }

        /// Runs `load` only when `key` differs from the one this store last finished under. A cancelled
        /// load (the wearer left before it finished) is not recorded, so it runs again next time.
        private func loadOnce(_ store: String, _ key: String?, _ load: () async -> Void) async {
            guard let key, loadedKeys[store] != key else { return }
            await load()
            if !Task.isCancelled { loadedKeys[store] = key }
        }

        /// A page's load key, or nil while Aura is in the background. A strap sync bumps `refreshSeq`
        /// every few minutes, and each bump rebuilt the open page (Today: ~1 s of CPU) on a locked phone.
        /// Coming back sets the key again, and `loadOnce` reloads only when it differs from the last load.
        private func whileActive(_ key: String?) -> String? { scenePhase == .background ? nil : key }

        private var youLoadKey: String? {
            NoopVerifiedAppShell.canonicalYouRoutes.contains(navigation.route)
                ? "\(navigation.route.rawValue)-\(repo.loaded)-\(repo.refreshSeq)-\(sleepNeedUserMinutes)" : nil
        }

        private var trendsKey: String { "\(repo.loaded)-\(repo.refreshSeq)-\(sleepNeedUserMinutes)" }

        private var trendsLoadKey: String? {
            // The Rhythm sheet reads the same record from any page.
            NoopVerifiedAppShell.canonicalPictureRoutes.contains(navigation.route) || navigation.sleepSheet == .rhythm ? trendsKey : nil
        }

        private var agesKey: String { "\(repo.loaded)-\(repo.refreshSeq)-\(profileSignature)" }

        private var agesLoadKey: String? {
            // Goals shows body-age targets, read fresh from the same load when there are any.
            NoopVerifiedAppShell.canonicalAgesRoutes.contains(navigation.route) || navigation.route == .trends
                || navigation.route == .youPage
                || (navigation.route == .fitnessGoals && !AgesTargets.shared.all.isEmpty)
                ? agesKey : nil
        }

        /// The profile facts the Day and Ages engines read; an edit to any of them must reload.
        private var profileSignature: String {
            "\(profile.age)-\(profile.sex)-\(profile.weightKg)-\(profile.heightCm)-\(smokingAnswer)-\(typicalDrinks)"
        }
        /// The smoking answer on Your ages: changing it reloads body age at once.
        @AppStorage(NoopAgesRecord.smokingKey) private var smokingAnswer = ""
        @AppStorage(AgesSetupAnswers.drinksKey) private var typicalDrinks = -1.0

        private var dayLoadKey: String? {
            NoopVerifiedAppShell.canonicalDayRoutes.contains(navigation.route)
                ? "\(repo.loaded)-\(repo.refreshSeq)-\(navigation.workoutRevision)-\(profileSignature)-\(sleepNeedUserMinutes)-\(model.armedWake?.timeIntervalSince1970 ?? 0)-\(NoopVerifiedAppShell.fiveMinutes)" : nil
        }

        private var pastDayLoadKey: String { "\(navigation.todayDayAsked)-\(pastDayStamp)" }

        /// What a past day's build depends on besides the day itself.
        private var pastDayStamp: String {
            "\(repo.loaded)-\(repo.refreshSeq)-\(navigation.workoutRevision)-\(profileSignature)"
        }

        private var restKey: String { "\(repo.loaded)-\(repo.refreshSeq)-\(sleepNeedUserMinutes)" }

        private var restLoadKey: String? {
            // The debt and alarm sheets read the same record from any page.
            NoopVerifiedAppShell.canonicalNightRoutes.contains(navigation.route) || (navigation.sleepSheet != nil && navigation.sleepSheet != .rhythm)
                ? restKey : nil
        }

        // MARK: Journal — the + sheets write the wearer's record

        /// How many things today's log already holds.
        private func loadJournal() async {
            let day = NoopCycleDay.day()
            navigation.journalAnsweredToday = await repo.logEntries(day: day)
                .filter { !LogBook.ownedElsewhere.contains($0.item) }.count
        }

        private var instrumentLoadKey: String? {
            NoopVerifiedAppShell.canonicalInstrumentRoutes.contains(navigation.route) ? "\(repo.deviceId)-\(repo.loaded)-\(repo.refreshSeq)" : nil
        }
    }
}

private struct NoopVerifiedRouteScreen: View {
    let route: NoopRoute
    var repo: Repository
    let backAction: () -> Void

    private var latest: DailyMetric? { repo.days.last }

    var body: some View {
        NoopScreen {
            VStack(alignment: .leading, spacing: 14) {
                // Every route that lands here was pushed from somewhere, so it always offers the way back.
                NoopBackHeader(label: route.hidesBottomBar ? (route.act == .effort ? "Session" : "You") : "Today",
                               action: backAction)
                NoopScreenHeader(title, eyebrow: eyebrow)

                if !repo.loaded {
                    NoopHTMLCard {
                        HStack(spacing: 12) {
                            ProgressView().tint(NoopHTMLColor.blue)
                            Text("Loading your local record…")
                                .font(NoopHTMLFont.sans(13.5, weight: .medium))
                                .foregroundStyle(NoopHTMLColor.inkSoft)
                        }
                    }
                } else if let latest {
                    recordedCard(latest)
                } else {
                    NoopHTMLCard {
                        VStack(alignment: .leading, spacing: 7) {
                            Text("No recorded measurements")
                                .font(NoopHTMLFont.sans(14.5, weight: .semibold))
                                .foregroundStyle(NoopHTMLColor.ink)
                            Text("This screen will remain empty until a measured, imported, or user-entered value is available.")
                                .font(NoopHTMLFont.sans(12.5))
                                .foregroundStyle(NoopHTMLColor.copy)
                                .lineSpacing(3)
                        }
                    }
                }
            }
        }
    }

    private func recordedCard(_ day: DailyMetric) -> some View {
        NoopHTMLCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    NoopSectionLabel("Local record")
                    Spacer()
                    Text(day.day.noopLocalized)
                        .font(NoopHTMLFont.sans(11))
                        .foregroundStyle(NoopQuietInk())
                        .monospacedDigit()
                }

                verifiedMetric("Sleep", day.totalSleepMin.map(formatMinutes), unit: "")
                verifiedMetric("Recovery", day.recovery.map { String(Int($0.rounded())) }, unit: "%")
                verifiedMetric("Strain", day.strain.map { $0.formatted(.number.precision(.fractionLength(1))) }, unit: "")
                verifiedMetric("Resting heart rate", day.restingHr.map(String.init), unit: "bpm")
                verifiedMetric("Heart-rate variability", day.avgHrv.map { String(Int($0.rounded())) }, unit: "ms")
                verifiedMetric("Breathing rate", day.respRateBpm.map { $0.formatted(.number.precision(.fractionLength(1))) }, unit: "/min")
                verifiedMetric("Blood oxygen", day.spo2Pct.map { $0.formatted(.number.precision(.fractionLength(0...1))) }, unit: "%")
                // Stored in °C; shown in the reader's unit (an absolute import reading takes +32, a deviation not).
                verifiedMetric("Skin-temperature deviation", day.skinTempDevC.map {
                    let defaults = UserDefaults.standard
                    let fahrenheit = UnitPrefs.resolveTemperature(
                        system: UnitSystem(rawValue: defaults.string(forKey: UnitPrefs.systemKey) ?? "") ?? .metric,
                        override: defaults.string(forKey: UnitPrefs.temperatureKey) ?? "") == .fahrenheit
                    return UnitFormatter.skinTempSignalPhrase($0, fahrenheit: fahrenheit, locale: AppLanguage.activeLocale)
                }, unit: "")

                Text("Values without a recorded source are omitted.")
                    .font(NoopHTMLFont.sans(11.5))
                    .foregroundStyle(NoopQuietInk())
            }
        }
    }

    @ViewBuilder
    private func verifiedMetric(_ name: String, _ value: String?, unit: String) -> some View {
        if let value {
            HStack(alignment: .firstTextBaseline) {
                Text(name.noopLocalized)
                    .font(NoopHTMLFont.sans(13))
                    .foregroundStyle(NoopHTMLColor.copy)
                Spacer()
                Text(value.noopLocalized)
                    .font(NoopHTMLFont.outfit(20, weight: .light))
                    .foregroundStyle(NoopHTMLColor.ink)
                    .monospacedDigit()
                if !unit.isEmpty {
                    Text(unit.noopLocalized)
                        .font(NoopHTMLFont.sans(10.5))
                        .foregroundStyle(NoopQuietInk())
                }
            }
        }
    }

    private func formatMinutes(_ value: Double) -> String {
        let minutes = max(0, Int(value.rounded()))
        return NoopDurationText.short(minutes: minutes, showZeroHours: true)
    }

    private var eyebrow: String {
        switch route.act {
        case .night: "The night"
        case .day: "The day"
        case .effort: "The strain"
        case .picture: "The bigger picture"
        case .plumbing: "The plumbing"
        case .ages: "Your ages"
        case .svea: "Svea"
        case .goals: "Goals and labs"
        case .instrument: "The instrument"
        case .lift: "The lift"
        case .fitness: "Fitness"
        case .nutrition: "Nutrition"
        }
    }

    private var title: String { route.screenTitle }
}

enum NoopCanonicalGlyphName {
    case today, trends, moon, you, spark
    case cup, drop, plate, glass, heart, bed
    case lungs, bolt, clock, check, bike, walk, run, weight, wave, timer
    case pause, play, stop
    case read, scale, alarm, bell, screen, watch, cloud
    case shield, download, upload, trash, globe, ruler, sparkSingle, camera
    case person, sync, link, copy, share, x, flask, search, file
    case plus, grid, key, chart, gauge, mic, ask, overlay, chat, calendar
}

/// The HTML uses one 24 × 24 stroked SVG alphabet throughout. Drawing those paths directly keeps
/// line weight, cap shape, and proportions stable instead of substituting unrelated SF Symbols.
struct NoopCanonicalGlyph: View {
    let name: NoopCanonicalGlyphName
    var size: CGFloat = 19
    var color: Color = Color(hex: 0x7F8A85)
    /// Stroke width on the 24 pt design grid.
    var lineWidth: CGFloat = 1.7

    var body: some View {
        Canvas { context, canvasSize in
            let scale = min(canvasSize.width, canvasSize.height) / 24
            let path = canonicalPath.applying(CGAffineTransform(scaleX: scale, y: scale))
            context.stroke(
                path,
                with: .color(color),
                style: StrokeStyle(
                    lineWidth: lineWidth * scale,
                    lineCap: .round,
                    lineJoin: .round
                )
            )
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private var canonicalPath: Path {
        var path = Path()
        switch name {
        case .today:
            path.move(to: CGPoint(x: 12, y: 3)); path.addLine(to: CGPoint(x: 12, y: 5))
            path.move(to: CGPoint(x: 12, y: 19)); path.addLine(to: CGPoint(x: 12, y: 21))
            path.move(to: CGPoint(x: 4.2, y: 12)); path.addLine(to: CGPoint(x: 2, y: 12))
            path.move(to: CGPoint(x: 22, y: 12)); path.addLine(to: CGPoint(x: 20, y: 12))
            path.move(to: CGPoint(x: 5.6, y: 5.6)); path.addLine(to: CGPoint(x: 4.2, y: 4.2))
            path.move(to: CGPoint(x: 19.8, y: 19.8)); path.addLine(to: CGPoint(x: 18.4, y: 18.4))
            path.move(to: CGPoint(x: 18.4, y: 5.6)); path.addLine(to: CGPoint(x: 19.8, y: 4.2))
            path.move(to: CGPoint(x: 4.2, y: 19.8)); path.addLine(to: CGPoint(x: 5.6, y: 18.4))
            path.addEllipse(in: CGRect(x: 7.5, y: 7.5, width: 9, height: 9))
        case .trends:
            path.move(to: CGPoint(x: 4, y: 18)); path.addLine(to: CGPoint(x: 4, y: 9))
            path.move(to: CGPoint(x: 9.5, y: 18)); path.addLine(to: CGPoint(x: 9.5, y: 5))
            path.move(to: CGPoint(x: 15, y: 18)); path.addLine(to: CGPoint(x: 15, y: 12))
            path.move(to: CGPoint(x: 20.5, y: 18)); path.addLine(to: CGPoint(x: 20.5, y: 9))
        case .moon:
            path.move(to: CGPoint(x: 20, y: 14.5))
            addCircularArc(&path, from: CGPoint(x: 20, y: 14.5), to: CGPoint(x: 9.5, y: 4), radius: 8.5, largeArc: false, sweep: true)
            addCircularArc(&path, from: CGPoint(x: 9.5, y: 4), to: CGPoint(x: 20, y: 14.5), radius: 8.5, largeArc: true, sweep: false)
            path.closeSubpath()
        case .you:
            path.addEllipse(in: CGRect(x: 8.8, y: 4.5, width: 6.4, height: 6.4))
            path.move(to: CGPoint(x: 5.5, y: 19.5))
            path.addCurve(to: CGPoint(x: 12, y: 14.2), control1: CGPoint(x: 5.5, y: 16.2), control2: CGPoint(x: 8.4, y: 14.2))
            path.addCurve(to: CGPoint(x: 18.5, y: 19.5), control1: CGPoint(x: 15.6, y: 14.2), control2: CGPoint(x: 18.5, y: 16.2))
        case .spark:
            path.move(to: CGPoint(x: 12, y: 3.5))
            path.addLine(to: CGPoint(x: 13.9, y: 8.6))
            path.addLine(to: CGPoint(x: 19, y: 10.5))
            path.addLine(to: CGPoint(x: 13.9, y: 12.4))
            path.addLine(to: CGPoint(x: 12, y: 17.5))
            path.addLine(to: CGPoint(x: 10.1, y: 12.4))
            path.addLine(to: CGPoint(x: 5, y: 10.5))
            path.addLine(to: CGPoint(x: 10.1, y: 8.6))
            path.closeSubpath()
            path.move(to: CGPoint(x: 18.5, y: 16.5))
            path.addLine(to: CGPoint(x: 19.3, y: 18.5))
            path.addLine(to: CGPoint(x: 21.3, y: 19.3))
            path.addLine(to: CGPoint(x: 19.3, y: 20.1))
            path.addLine(to: CGPoint(x: 18.5, y: 22.1))
            path.addLine(to: CGPoint(x: 17.7, y: 20.1))
            path.addLine(to: CGPoint(x: 15.7, y: 19.3))
            path.addLine(to: CGPoint(x: 17.7, y: 18.5))
            path.closeSubpath()
        case .watch:
            path.move(to: CGPoint(x: 8.6, y: 4.4)); path.addLine(to: CGPoint(x: 15.4, y: 4.4)); path.addLine(to: CGPoint(x: 16.1, y: 7.5))
            path.move(to: CGPoint(x: 8.6, y: 19.6)); path.addLine(to: CGPoint(x: 15.4, y: 19.6)); path.addLine(to: CGPoint(x: 16.1, y: 16.5))
            path.addEllipse(in: CGRect(x: 6.6, y: 6.6, width: 10.8, height: 10.8))
            path.move(to: CGPoint(x: 12, y: 10)); path.addLine(to: CGPoint(x: 12, y: 12.4)); path.addLine(to: CGPoint(x: 13.8, y: 13.6))
        case .cloud:
            path.move(to: CGPoint(x: 7.6, y: 18)); path.addLine(to: CGPoint(x: 16.8, y: 18))
            path.addCurve(
                to: CGPoint(x: 17.1, y: 11.6),
                control1: CGPoint(x: 19.4, y: 17.8),
                control2: CGPoint(x: 19.6, y: 13.2)
            )
            path.addCurve(
                to: CGPoint(x: 8, y: 9.7),
                control1: CGPoint(x: 14.8, y: 7.2),
                control2: CGPoint(x: 10.3, y: 7.4)
            )
            path.addCurve(
                to: CGPoint(x: 7.6, y: 18),
                control1: CGPoint(x: 3.2, y: 9.8),
                control2: CGPoint(x: 2.7, y: 17.7)
            )
            path.closeSubpath()
        case .cup:
            path.move(to: CGPoint(x: 4.5, y: 8)); path.addLine(to: CGPoint(x: 15.5, y: 8))
            path.addLine(to: CGPoint(x: 15.5, y: 13))
            addCircularArc(&path, from: CGPoint(x: 15.5, y: 13), to: CGPoint(x: 4.5, y: 13), radius: 5.5, largeArc: false, sweep: true)
            path.addLine(to: CGPoint(x: 4.5, y: 8)); path.closeSubpath()
            path.move(to: CGPoint(x: 15.5, y: 9)); path.addLine(to: CGPoint(x: 18, y: 9))
            addCircularArc(&path, from: CGPoint(x: 18, y: 9), to: CGPoint(x: 18, y: 13.8), radius: 2.4, largeArc: false, sweep: true)
            path.addLine(to: CGPoint(x: 15.5, y: 13.8))
            path.move(to: CGPoint(x: 4, y: 20)); path.addLine(to: CGPoint(x: 17, y: 20))
        case .drop:
            path.move(to: CGPoint(x: 12, y: 3.6))
            path.addCurve(to: CGPoint(x: 17, y: 12.3), control1: CGPoint(x: 15.2, y: 7.3), control2: CGPoint(x: 17, y: 9.9))
            addCircularArc(&path, from: CGPoint(x: 17, y: 12.3), to: CGPoint(x: 7, y: 12.3), radius: 5, largeArc: false, sweep: true)
            path.addCurve(to: CGPoint(x: 12, y: 3.6), control1: CGPoint(x: 7, y: 9.9), control2: CGPoint(x: 8.8, y: 7.3))
            path.closeSubpath()
        case .plate:
            path.addEllipse(in: CGRect(x: 4.6, y: 4.6, width: 14.8, height: 14.8))
            path.addEllipse(in: CGRect(x: 9.2, y: 9.2, width: 5.6, height: 5.6))
        case .glass:
            path.move(to: CGPoint(x: 7, y: 4.5)); path.addLine(to: CGPoint(x: 17, y: 4.5))
            path.addLine(to: CGPoint(x: 15.6, y: 11.6))
            addCircularArc(&path, from: CGPoint(x: 15.6, y: 11.6), to: CGPoint(x: 12, y: 14), radius: 3.9, largeArc: false, sweep: true)
            addCircularArc(&path, from: CGPoint(x: 12, y: 14), to: CGPoint(x: 8.4, y: 11.6), radius: 3.9, largeArc: false, sweep: true)
            path.addLine(to: CGPoint(x: 7, y: 4.5)); path.closeSubpath()
            path.move(to: CGPoint(x: 12, y: 14)); path.addLine(to: CGPoint(x: 12, y: 19.5))
            path.move(to: CGPoint(x: 9, y: 19.5)); path.addLine(to: CGPoint(x: 15, y: 19.5))
        case .heart:
            path.move(to: CGPoint(x: 12, y: 20))
            path.addCurve(to: CGPoint(x: 5, y: 10.6), control1: CGPoint(x: 12, y: 20), control2: CGPoint(x: 5, y: 15.4))
            addCircularArc(&path, from: CGPoint(x: 5, y: 10.6), to: CGPoint(x: 12, y: 8), radius: 3.8, largeArc: false, sweep: true)
            addCircularArc(&path, from: CGPoint(x: 12, y: 8), to: CGPoint(x: 19, y: 10.6), radius: 3.8, largeArc: false, sweep: true)
            path.addCurve(to: CGPoint(x: 12, y: 20), control1: CGPoint(x: 19, y: 15.4), control2: CGPoint(x: 12, y: 20))
            path.closeSubpath()
        case .bed:
            path.move(to: CGPoint(x: 3, y: 19)); path.addLine(to: CGPoint(x: 3, y: 13))
            path.addLine(to: CGPoint(x: 16, y: 13))
            path.addCurve(to: CGPoint(x: 20, y: 17), control1: CGPoint(x: 18.7, y: 13), control2: CGPoint(x: 20, y: 14.3))
            path.addLine(to: CGPoint(x: 20, y: 19))
            path.move(to: CGPoint(x: 3, y: 13)); path.addLine(to: CGPoint(x: 3, y: 7))
            path.addEllipse(in: CGRect(x: 5.5, y: 7.5, width: 4, height: 4))
            path.move(to: CGPoint(x: 3, y: 19)); path.addLine(to: CGPoint(x: 20, y: 19))
        case .lungs:
            path.move(to: CGPoint(x: 12, y: 4)); path.addLine(to: CGPoint(x: 12, y: 12))
            path.move(to: CGPoint(x: 8.6, y: 20))
            path.addCurve(to: CGPoint(x: 5, y: 16.6), control1: CGPoint(x: 6.6, y: 20), control2: CGPoint(x: 5, y: 18.6))
            path.addCurve(to: CGPoint(x: 7.5, y: 9.9), control1: CGPoint(x: 5, y: 13.9), control2: CGPoint(x: 5.9, y: 11.5))
            path.addCurve(to: CGPoint(x: 9.6, y: 10.8), control1: CGPoint(x: 8.3, y: 9), control2: CGPoint(x: 9.6, y: 9.6))
            path.addLine(to: CGPoint(x: 9.6, y: 17.7))
            path.addCurve(to: CGPoint(x: 8.6, y: 20), control1: CGPoint(x: 9.6, y: 19), control2: CGPoint(x: 9.1, y: 20))
            path.closeSubpath()
            path.move(to: CGPoint(x: 15.4, y: 20))
            path.addCurve(to: CGPoint(x: 19, y: 16.6), control1: CGPoint(x: 17.4, y: 20), control2: CGPoint(x: 19, y: 18.6))
            path.addCurve(to: CGPoint(x: 16.5, y: 9.9), control1: CGPoint(x: 19, y: 13.9), control2: CGPoint(x: 18.1, y: 11.5))
            path.addCurve(to: CGPoint(x: 14.4, y: 10.8), control1: CGPoint(x: 15.7, y: 9), control2: CGPoint(x: 14.4, y: 9.6))
            path.addLine(to: CGPoint(x: 14.4, y: 17.7))
            path.addCurve(to: CGPoint(x: 15.4, y: 20), control1: CGPoint(x: 14.4, y: 19), control2: CGPoint(x: 14.9, y: 20))
            path.closeSubpath()
        case .bolt:
            path.move(to: CGPoint(x: 13.2, y: 3)); path.addLine(to: CGPoint(x: 6, y: 13.6))
            path.addLine(to: CGPoint(x: 10.6, y: 13.6)); path.addLine(to: CGPoint(x: 9.8, y: 21))
            path.addLine(to: CGPoint(x: 17.4, y: 10.2)); path.addLine(to: CGPoint(x: 12.7, y: 10.2))
            path.closeSubpath()
        case .clock:
            path.move(to: CGPoint(x: 12, y: 7.6)); path.addLine(to: CGPoint(x: 12, y: 12.5)); path.addLine(to: CGPoint(x: 15, y: 14.5))
            path.addEllipse(in: CGRect(x: 4.4, y: 4.4, width: 15.2, height: 15.2))
        case .check:
            path.move(to: CGPoint(x: 5, y: 12.8)); path.addLine(to: CGPoint(x: 9.6, y: 17.4)); path.addLine(to: CGPoint(x: 19, y: 7.6))
        case .bike:
            path.addEllipse(in: CGRect(x: 3.5, y: 12.5, width: 6, height: 6))
            path.addEllipse(in: CGRect(x: 14.5, y: 12.5, width: 6, height: 6))
            path.move(to: CGPoint(x: 6.8, y: 15.5)); path.addLine(to: CGPoint(x: 11.6, y: 15.5)); path.addLine(to: CGPoint(x: 14.6, y: 8.3))
            path.move(to: CGPoint(x: 12.4, y: 8.3)); path.addLine(to: CGPoint(x: 16.5, y: 8.3)); path.addLine(to: CGPoint(x: 17.9, y: 15.5))
            path.move(to: CGPoint(x: 9.4, y: 8.3)); path.addLine(to: CGPoint(x: 13.4, y: 8.3))
        case .walk:
            path.addEllipse(in: CGRect(x: 11.8, y: 4.2, width: 2.8, height: 2.8))
            path.move(to: CGPoint(x: 12.4, y: 8.6)); path.addLine(to: CGPoint(x: 10, y: 13.2)); path.addLine(to: CGPoint(x: 12.7, y: 14.8)); path.addLine(to: CGPoint(x: 13.3, y: 20))
            path.move(to: CGPoint(x: 10, y: 13.2)); path.addLine(to: CGPoint(x: 8, y: 20))
            path.move(to: CGPoint(x: 14.4, y: 10.2)); path.addLine(to: CGPoint(x: 17.2, y: 12))
        case .calendar:
            path.addRoundedRect(in: CGRect(x: 4, y: 5.5, width: 16, height: 14.5), cornerSize: CGSize(width: 2.5, height: 2.5))
            path.move(to: CGPoint(x: 4, y: 10)); path.addLine(to: CGPoint(x: 20, y: 10))
            path.move(to: CGPoint(x: 8.5, y: 3.5)); path.addLine(to: CGPoint(x: 8.5, y: 7))
            path.move(to: CGPoint(x: 15.5, y: 3.5)); path.addLine(to: CGPoint(x: 15.5, y: 7))
        case .run:
            path.addEllipse(in: CGRect(x: 14, y: 3, width: 3, height: 3))
            path.move(to: CGPoint(x: 13.6, y: 8)); path.addLine(to: CGPoint(x: 11, y: 13))
            path.addLine(to: CGPoint(x: 14.2, y: 15.4)); path.addLine(to: CGPoint(x: 13.2, y: 20.5))
            path.move(to: CGPoint(x: 11, y: 13)); path.addLine(to: CGPoint(x: 8.6, y: 16.4)); path.addLine(to: CGPoint(x: 4.8, y: 16.8))
            path.move(to: CGPoint(x: 13.6, y: 8)); path.addLine(to: CGPoint(x: 16.4, y: 11.2)); path.addLine(to: CGPoint(x: 19.4, y: 10.6))
            path.move(to: CGPoint(x: 13.6, y: 8)); path.addLine(to: CGPoint(x: 10, y: 9)); path.addLine(to: CGPoint(x: 7.8, y: 11.8))
        case .weight:
            path.move(to: CGPoint(x: 4, y: 9)); path.addLine(to: CGPoint(x: 4, y: 15))
            path.move(to: CGPoint(x: 7, y: 6.5)); path.addLine(to: CGPoint(x: 7, y: 17.5))
            path.move(to: CGPoint(x: 17, y: 6.5)); path.addLine(to: CGPoint(x: 17, y: 17.5))
            path.move(to: CGPoint(x: 20, y: 9)); path.addLine(to: CGPoint(x: 20, y: 15))
            path.move(to: CGPoint(x: 7, y: 12)); path.addLine(to: CGPoint(x: 17, y: 12))
        case .wave:
            path.move(to: CGPoint(x: 3, y: 10))
            path.addCurve(to: CGPoint(x: 9, y: 10), control1: CGPoint(x: 5, y: 8), control2: CGPoint(x: 7, y: 12))
            path.addCurve(to: CGPoint(x: 15, y: 10), control1: CGPoint(x: 11, y: 8), control2: CGPoint(x: 13, y: 12))
            path.addCurve(to: CGPoint(x: 21, y: 10), control1: CGPoint(x: 17, y: 8), control2: CGPoint(x: 19, y: 12))
            path.move(to: CGPoint(x: 3, y: 16))
            path.addCurve(to: CGPoint(x: 9, y: 16), control1: CGPoint(x: 5, y: 14), control2: CGPoint(x: 7, y: 18))
            path.addCurve(to: CGPoint(x: 15, y: 16), control1: CGPoint(x: 11, y: 14), control2: CGPoint(x: 13, y: 18))
            path.addCurve(to: CGPoint(x: 21, y: 16), control1: CGPoint(x: 17, y: 14), control2: CGPoint(x: 19, y: 18))
        case .timer:
            path.move(to: CGPoint(x: 12, y: 7.6)); path.addLine(to: CGPoint(x: 12, y: 12.5)); path.addLine(to: CGPoint(x: 15, y: 14.5))
            path.addEllipse(in: CGRect(x: 4.4, y: 4.4, width: 15.2, height: 15.2))
            path.move(to: CGPoint(x: 9.6, y: 2.6)); path.addLine(to: CGPoint(x: 14.4, y: 2.6))
        case .pause:
            path.move(to: CGPoint(x: 9.5, y: 6)); path.addLine(to: CGPoint(x: 9.5, y: 18))
            path.move(to: CGPoint(x: 14.5, y: 6)); path.addLine(to: CGPoint(x: 14.5, y: 18))
        case .play:
            path.move(to: CGPoint(x: 8.5, y: 5.5)); path.addLine(to: CGPoint(x: 18, y: 12)); path.addLine(to: CGPoint(x: 8.5, y: 18.5)); path.closeSubpath()
        case .stop:
            path.addRect(CGRect(x: 7.5, y: 7.5, width: 9, height: 9))
        case .read:
            path.move(to: CGPoint(x: 5, y: 4.5)); path.addLine(to: CGPoint(x: 11, y: 4.5))
            path.addCurve(to: CGPoint(x: 13, y: 6.5), control1: CGPoint(x: 12.1, y: 4.5), control2: CGPoint(x: 13, y: 5.4))
            path.addLine(to: CGPoint(x: 13, y: 20))
            path.addCurve(to: CGPoint(x: 11.4, y: 18.4), control1: CGPoint(x: 13, y: 19.1), control2: CGPoint(x: 12.3, y: 18.4))
            path.addLine(to: CGPoint(x: 5, y: 18.4)); path.closeSubpath()
            path.move(to: CGPoint(x: 19, y: 4.5)); path.addLine(to: CGPoint(x: 14.6, y: 4.5))
            path.addCurve(to: CGPoint(x: 12.6, y: 6.5), control1: CGPoint(x: 13.5, y: 4.5), control2: CGPoint(x: 12.6, y: 5.4))
            path.addLine(to: CGPoint(x: 12.6, y: 20))
            path.addCurve(to: CGPoint(x: 14.2, y: 18.4), control1: CGPoint(x: 12.6, y: 19.1), control2: CGPoint(x: 13.3, y: 18.4))
            path.addLine(to: CGPoint(x: 19, y: 18.4)); path.closeSubpath()
        case .scale:
            path.move(to: CGPoint(x: 12, y: 4.5)); path.addLine(to: CGPoint(x: 12, y: 19.5))
            path.move(to: CGPoint(x: 4.5, y: 19.5)); path.addLine(to: CGPoint(x: 19.5, y: 19.5))
            path.move(to: CGPoint(x: 7, y: 8.5)); path.addLine(to: CGPoint(x: 4, y: 14)); path.addLine(to: CGPoint(x: 10, y: 14)); path.closeSubpath()
            path.move(to: CGPoint(x: 17, y: 8.5)); path.addLine(to: CGPoint(x: 14, y: 14)); path.addLine(to: CGPoint(x: 20, y: 14)); path.closeSubpath()
            path.move(to: CGPoint(x: 7, y: 8.5)); path.addLine(to: CGPoint(x: 12, y: 7)); path.addLine(to: CGPoint(x: 17, y: 8.5))
        case .alarm:
            path.move(to: CGPoint(x: 12, y: 8.6)); path.addLine(to: CGPoint(x: 12, y: 13)); path.addLine(to: CGPoint(x: 15, y: 14.7))
            path.addEllipse(in: CGRect(x: 4, y: 5.2, width: 16, height: 16))
            path.move(to: CGPoint(x: 5.4, y: 3.4)); path.addLine(to: CGPoint(x: 3.2, y: 5.2))
            path.move(to: CGPoint(x: 18.6, y: 3.4)); path.addLine(to: CGPoint(x: 20.8, y: 5.2))
        case .bell:
            path.move(to: CGPoint(x: 18, y: 15.2)); path.addLine(to: CGPoint(x: 18, y: 11))
            path.addCurve(to: CGPoint(x: 6, y: 11), control1: CGPoint(x: 18, y: 3), control2: CGPoint(x: 6, y: 3))
            path.addLine(to: CGPoint(x: 6, y: 15.2)); path.addLine(to: CGPoint(x: 4.4, y: 17.6)); path.addLine(to: CGPoint(x: 19.6, y: 17.6)); path.closeSubpath()
            path.move(to: CGPoint(x: 10, y: 20.4)); path.addCurve(to: CGPoint(x: 14, y: 20.4), control1: CGPoint(x: 10.7, y: 22.4), control2: CGPoint(x: 13.3, y: 22.4))
        case .screen:
            path.addRect(CGRect(x: 4, y: 5.5, width: 16, height: 9.5))
            path.move(to: CGPoint(x: 9.5, y: 19.5)); path.addLine(to: CGPoint(x: 14.5, y: 19.5))
            path.move(to: CGPoint(x: 12, y: 15)); path.addLine(to: CGPoint(x: 12, y: 19.5))
        case .shield:
            path.move(to: CGPoint(x: 12, y: 3.5)); path.addLine(to: CGPoint(x: 5.5, y: 6))
            path.addLine(to: CGPoint(x: 5.5, y: 12))
            path.addCurve(to: CGPoint(x: 12, y: 20.5), control1: CGPoint(x: 5.5, y: 16), control2: CGPoint(x: 8.3, y: 18.9))
            path.addCurve(to: CGPoint(x: 18.5, y: 12), control1: CGPoint(x: 15.7, y: 18.9), control2: CGPoint(x: 18.5, y: 16))
            path.addLine(to: CGPoint(x: 18.5, y: 6)); path.closeSubpath()
        case .download:
            path.move(to: CGPoint(x: 12, y: 4.6)); path.addLine(to: CGPoint(x: 12, y: 14.4))
            path.move(to: CGPoint(x: 8.2, y: 11)); path.addLine(to: CGPoint(x: 12, y: 14.8)); path.addLine(to: CGPoint(x: 15.8, y: 11))
            path.move(to: CGPoint(x: 5, y: 19.4)); path.addLine(to: CGPoint(x: 19, y: 19.4))
        case .upload:
            path.move(to: CGPoint(x: 12, y: 19.4)); path.addLine(to: CGPoint(x: 12, y: 9.6))
            path.move(to: CGPoint(x: 8.2, y: 13)); path.addLine(to: CGPoint(x: 12, y: 9.2)); path.addLine(to: CGPoint(x: 15.8, y: 13))
            path.move(to: CGPoint(x: 5, y: 4.6)); path.addLine(to: CGPoint(x: 19, y: 4.6))
        case .trash:
            path.move(to: CGPoint(x: 5.5, y: 7.5)); path.addLine(to: CGPoint(x: 18.5, y: 7.5))
            path.move(to: CGPoint(x: 9.6, y: 7.5)); path.addLine(to: CGPoint(x: 9.6, y: 5.3)); path.addLine(to: CGPoint(x: 14.4, y: 5.3)); path.addLine(to: CGPoint(x: 14.4, y: 7.5))
            path.move(to: CGPoint(x: 7.2, y: 7.5)); path.addLine(to: CGPoint(x: 8.1, y: 19.5)); path.addLine(to: CGPoint(x: 15.9, y: 19.5)); path.addLine(to: CGPoint(x: 16.8, y: 7.5))
            path.move(to: CGPoint(x: 10.6, y: 11)); path.addLine(to: CGPoint(x: 10.6, y: 16))
            path.move(to: CGPoint(x: 13.4, y: 11)); path.addLine(to: CGPoint(x: 13.4, y: 16))
        case .globe:
            path.addEllipse(in: CGRect(x: 4, y: 4, width: 16, height: 16))
            path.move(to: CGPoint(x: 4.4, y: 12)); path.addLine(to: CGPoint(x: 19.6, y: 12))
            path.move(to: CGPoint(x: 12, y: 4))
            path.addCurve(to: CGPoint(x: 15.3, y: 12), control1: CGPoint(x: 14.2, y: 6.3), control2: CGPoint(x: 15.3, y: 9))
            path.addCurve(to: CGPoint(x: 12, y: 20), control1: CGPoint(x: 15.3, y: 15), control2: CGPoint(x: 14.2, y: 17.7))
            path.addCurve(to: CGPoint(x: 8.7, y: 12), control1: CGPoint(x: 9.8, y: 17.7), control2: CGPoint(x: 8.7, y: 15))
            path.addCurve(to: CGPoint(x: 12, y: 4), control1: CGPoint(x: 8.7, y: 9), control2: CGPoint(x: 9.8, y: 6.3))
        case .ruler:
            path.move(to: CGPoint(x: 4, y: 14.6)); path.addLine(to: CGPoint(x: 14.6, y: 4)); path.addLine(to: CGPoint(x: 20, y: 9.4)); path.addLine(to: CGPoint(x: 9.4, y: 20)); path.closeSubpath()
            path.move(to: CGPoint(x: 8, y: 10.6)); path.addLine(to: CGPoint(x: 10, y: 12.6))
            path.move(to: CGPoint(x: 11, y: 7.6)); path.addLine(to: CGPoint(x: 13, y: 9.6))
        case .sparkSingle:
            path.move(to: CGPoint(x: 12, y: 3.5)); path.addLine(to: CGPoint(x: 13.6, y: 9))
            path.addLine(to: CGPoint(x: 19, y: 10.6)); path.addLine(to: CGPoint(x: 13.6, y: 12))
            path.addLine(to: CGPoint(x: 12, y: 17.5)); path.addLine(to: CGPoint(x: 10.4, y: 12))
            path.addLine(to: CGPoint(x: 5, y: 10.6)); path.addLine(to: CGPoint(x: 10.4, y: 9)); path.closeSubpath()
        case .camera:
            path.move(to: CGPoint(x: 4.5, y: 8.4)); path.addLine(to: CGPoint(x: 7.5, y: 8.4)); path.addLine(to: CGPoint(x: 8.9, y: 6.4))
            path.addLine(to: CGPoint(x: 15.1, y: 6.4)); path.addLine(to: CGPoint(x: 16.5, y: 8.4)); path.addLine(to: CGPoint(x: 19.5, y: 8.4))
            path.addLine(to: CGPoint(x: 19.5, y: 18.4)); path.addLine(to: CGPoint(x: 4.5, y: 18.4)); path.closeSubpath()
            path.addEllipse(in: CGRect(x: 8.8, y: 10.4, width: 6.4, height: 6.4))
        case .person:
            path.addEllipse(in: CGRect(x: 8.6, y: 4.2, width: 6.8, height: 6.8))
            path.move(to: CGPoint(x: 5, y: 20))
            path.addCurve(to: CGPoint(x: 12, y: 14.4), control1: CGPoint(x: 5, y: 16.5), control2: CGPoint(x: 8.1, y: 14.4))
            path.addCurve(to: CGPoint(x: 19, y: 20), control1: CGPoint(x: 15.9, y: 14.4), control2: CGPoint(x: 19, y: 16.5))
        case .sync:
            path.move(to: CGPoint(x: 19.4, y: 12))
            addCircularArc(&path, from: CGPoint(x: 19.4, y: 12), to: CGPoint(x: 6.7, y: 17.2), radius: 7.4, largeArc: false, sweep: true)
            path.move(to: CGPoint(x: 4.6, y: 12))
            addCircularArc(&path, from: CGPoint(x: 4.6, y: 12), to: CGPoint(x: 17.3, y: 6.8), radius: 7.4, largeArc: false, sweep: true)
            path.move(to: CGPoint(x: 17.3, y: 4)); path.addLine(to: CGPoint(x: 17.3, y: 7)); path.addLine(to: CGPoint(x: 14.3, y: 7))
            path.move(to: CGPoint(x: 6.7, y: 20)); path.addLine(to: CGPoint(x: 6.7, y: 17)); path.addLine(to: CGPoint(x: 9.7, y: 17))
        case .link:
            path.move(to: CGPoint(x: 10, y: 13.6))
            addCircularArc(&path, from: CGPoint(x: 10, y: 13.6), to: CGPoint(x: 15.1, y: 13.6), radius: 3.6, largeArc: false, sweep: false)
            path.addLine(to: CGPoint(x: 17.7, y: 11))
            addCircularArc(&path, from: CGPoint(x: 17.7, y: 11), to: CGPoint(x: 12.6, y: 5.9), radius: 3.6, largeArc: false, sweep: false)
            path.addLine(to: CGPoint(x: 11.6, y: 6.9))
            path.move(to: CGPoint(x: 14, y: 10.4))
            addCircularArc(&path, from: CGPoint(x: 14, y: 10.4), to: CGPoint(x: 8.9, y: 10.4), radius: 3.6, largeArc: false, sweep: false)
            path.addLine(to: CGPoint(x: 6.3, y: 13))
            addCircularArc(&path, from: CGPoint(x: 6.3, y: 13), to: CGPoint(x: 11.4, y: 18.1), radius: 3.6, largeArc: false, sweep: false)
            path.addLine(to: CGPoint(x: 12.4, y: 17.1))
        case .copy:
            path.move(to: CGPoint(x: 9, y: 9)); path.addLine(to: CGPoint(x: 9, y: 5.5)); path.addLine(to: CGPoint(x: 19, y: 5.5)); path.addLine(to: CGPoint(x: 19, y: 16)); path.addLine(to: CGPoint(x: 15.5, y: 16))
            path.addRect(CGRect(x: 5, y: 8.5, width: 10, height: 10.5))
        case .share:
            path.move(to: CGPoint(x: 12, y: 15.4)); path.addLine(to: CGPoint(x: 12, y: 4.6))
            path.move(to: CGPoint(x: 8.4, y: 8)); path.addLine(to: CGPoint(x: 12, y: 4.6)); path.addLine(to: CGPoint(x: 15.6, y: 8))
            path.move(to: CGPoint(x: 5.4, y: 13.6)); path.addLine(to: CGPoint(x: 5.4, y: 19)); path.addLine(to: CGPoint(x: 18.6, y: 19)); path.addLine(to: CGPoint(x: 18.6, y: 13.6))
        case .x:
            path.addEllipse(in: CGRect(x: 4.4, y: 4.4, width: 15.2, height: 15.2))
            path.move(to: CGPoint(x: 9.2, y: 9.2)); path.addLine(to: CGPoint(x: 14.8, y: 14.8))
            path.move(to: CGPoint(x: 14.8, y: 9.2)); path.addLine(to: CGPoint(x: 9.2, y: 14.8))
        case .flask:
            path.move(to: CGPoint(x: 9.4, y: 4)); path.addLine(to: CGPoint(x: 14.6, y: 4))
            path.move(to: CGPoint(x: 10.2, y: 4)); path.addLine(to: CGPoint(x: 10.2, y: 9.2)); path.addLine(to: CGPoint(x: 5.8, y: 18.2))
            path.addCurve(to: CGPoint(x: 7, y: 20.2), control1: CGPoint(x: 5.4, y: 19), control2: CGPoint(x: 6, y: 20.2))
            path.addLine(to: CGPoint(x: 17, y: 20.2))
            path.addCurve(to: CGPoint(x: 18.2, y: 18.2), control1: CGPoint(x: 18, y: 20.2), control2: CGPoint(x: 18.6, y: 19))
            path.addLine(to: CGPoint(x: 13.8, y: 9.2)); path.addLine(to: CGPoint(x: 13.8, y: 4))
            path.move(to: CGPoint(x: 8.4, y: 14.6)); path.addLine(to: CGPoint(x: 15.6, y: 14.6))
        case .search:
            path.addEllipse(in: CGRect(x: 4.6, y: 4.6, width: 12.8, height: 12.8))
            path.move(to: CGPoint(x: 15.6, y: 15.6)); path.addLine(to: CGPoint(x: 19.6, y: 19.6))
        case .file:
            path.move(to: CGPoint(x: 6.5, y: 4)); path.addLine(to: CGPoint(x: 13.5, y: 4)); path.addLine(to: CGPoint(x: 18, y: 8.5))
            path.addLine(to: CGPoint(x: 18, y: 20)); path.addLine(to: CGPoint(x: 6.5, y: 20)); path.closeSubpath()
            path.move(to: CGPoint(x: 13.2, y: 4)); path.addLine(to: CGPoint(x: 13.2, y: 9)); path.addLine(to: CGPoint(x: 17.8, y: 9))
        case .plus:
            path.move(to: CGPoint(x: 12, y: 5.4)); path.addLine(to: CGPoint(x: 12, y: 18.6))
            path.move(to: CGPoint(x: 5.4, y: 12)); path.addLine(to: CGPoint(x: 18.6, y: 12))
        case .grid:
            path.addRect(CGRect(x: 4.6, y: 4.6, width: 6, height: 6))
            path.addRect(CGRect(x: 13.4, y: 4.6, width: 6, height: 6))
            path.addRect(CGRect(x: 4.6, y: 13.4, width: 6, height: 6))
            path.addRect(CGRect(x: 13.4, y: 13.4, width: 6, height: 6))
        case .key:
            path.move(to: CGPoint(x: 15.4, y: 4.6))
            addCircularArc(&path, from: CGPoint(x: 15.4, y: 4.6), to: CGPoint(x: 12.2, y: 12.5), radius: 4.6, largeArc: true, sweep: false)
            path.addLine(to: CGPoint(x: 11, y: 13.7)); path.addLine(to: CGPoint(x: 9.4, y: 13.5)); path.addLine(to: CGPoint(x: 9.1, y: 15.2))
            path.addLine(to: CGPoint(x: 7.4, y: 15.4)); path.addLine(to: CGPoint(x: 7.6, y: 17.1)); path.addLine(to: CGPoint(x: 5.8, y: 17.4))
            path.addLine(to: CGPoint(x: 4.5, y: 18.7)); path.addLine(to: CGPoint(x: 4.5, y: 20.1)); path.addLine(to: CGPoint(x: 6.9, y: 20.1)); path.addLine(to: CGPoint(x: 14, y: 13))
            addCircularArc(&path, from: CGPoint(x: 14, y: 13), to: CGPoint(x: 15.4, y: 4.6), radius: 4.6, largeArc: true, sweep: false)
            path.move(to: CGPoint(x: 16.6, y: 8.2)); path.addLine(to: CGPoint(x: 16.61, y: 8.2))
        case .chart:
            path.move(to: CGPoint(x: 4.6, y: 4.6)); path.addLine(to: CGPoint(x: 4.6, y: 19.4)); path.addLine(to: CGPoint(x: 19.4, y: 19.4))
            path.move(to: CGPoint(x: 8, y: 16.4)); path.addLine(to: CGPoint(x: 8, y: 11))
            path.move(to: CGPoint(x: 12, y: 16.4)); path.addLine(to: CGPoint(x: 12, y: 7.6))
            path.move(to: CGPoint(x: 16, y: 16.4)); path.addLine(to: CGPoint(x: 16, y: 13))
        case .gauge:
            path.move(to: CGPoint(x: 4.6, y: 17.4))
            addCircularArc(&path, from: CGPoint(x: 4.6, y: 17.4), to: CGPoint(x: 19.4, y: 17.4), radius: 8, largeArc: true, sweep: true)
            path.move(to: CGPoint(x: 12, y: 12.4)); path.addLine(to: CGPoint(x: 15.4, y: 9))
        case .mic:
            path.addRoundedRect(
                in: CGRect(x: 9.2, y: 4, width: 5.6, height: 10),
                cornerSize: CGSize(width: 2.8, height: 2.8)
            )
            path.move(to: CGPoint(x: 5.8, y: 11.6))
            addCircularArc(&path, from: CGPoint(x: 5.8, y: 11.6), to: CGPoint(x: 18.2, y: 11.6), radius: 6.2, largeArc: false, sweep: true)
            path.move(to: CGPoint(x: 12, y: 17.8)); path.addLine(to: CGPoint(x: 12, y: 20.2))
            path.move(to: CGPoint(x: 9.2, y: 20.2)); path.addLine(to: CGPoint(x: 14.8, y: 20.2))
        case .ask:
            path.addEllipse(in: CGRect(x: 4.4, y: 4.4, width: 12.4, height: 12.4))
            path.move(to: CGPoint(x: 15.2, y: 15.2)); path.addLine(to: CGPoint(x: 20, y: 20))
        case .overlay:
            path.move(to: CGPoint(x: 3, y: 16.4))
            path.addCurve(to: CGPoint(x: 11.6, y: 7.4), control1: CGPoint(x: 6.4, y: 16.4), control2: CGPoint(x: 7.6, y: 7.4))
            path.addCurve(to: CGPoint(x: 20, y: 13.8), control1: CGPoint(x: 15.6, y: 7.4), control2: CGPoint(x: 16.4, y: 13.8))
            path.move(to: CGPoint(x: 3, y: 8.6))
            path.addCurve(to: CGPoint(x: 11.6, y: 17.6), control1: CGPoint(x: 6.4, y: 8.6), control2: CGPoint(x: 7.6, y: 17.6))
        case .chat:
            path.move(to: CGPoint(x: 12, y: 4.4))
            path.addCurve(to: CGPoint(x: 4.4, y: 10.4), control1: CGPoint(x: 7.7, y: 4.4), control2: CGPoint(x: 4.4, y: 7))
            path.addCurve(to: CGPoint(x: 7.4, y: 15.3), control1: CGPoint(x: 4.4, y: 12.4), control2: CGPoint(x: 5.6, y: 14.2))
            path.addLine(to: CGPoint(x: 6.6, y: 19)); path.addLine(to: CGPoint(x: 10.3, y: 17))
            path.addCurve(to: CGPoint(x: 12, y: 17.2), control1: CGPoint(x: 10.9, y: 17.1), control2: CGPoint(x: 11.5, y: 17.2))
            path.addCurve(to: CGPoint(x: 19.6, y: 11.3), control1: CGPoint(x: 16.3, y: 17.2), control2: CGPoint(x: 19.6, y: 14.6))
            path.addCurve(to: CGPoint(x: 12, y: 4.4), control1: CGPoint(x: 19.6, y: 7.9), control2: CGPoint(x: 16.3, y: 4.4))
        }
        return path
    }

    /// SVG circular-arc endpoint conversion. All canonical icon arcs are unrotated circles, so
    /// this preserves the source masks exactly while SwiftUI receives cubic path segments.
    private func addCircularArc(
        _ path: inout Path,
        from start: CGPoint,
        to end: CGPoint,
        radius requestedRadius: CGFloat,
        largeArc: Bool,
        sweep: Bool
    ) {
        let halfDX = (start.x - end.x) / 2
        let halfDY = (start.y - end.y) / 2
        let chordFactor = sqrt(halfDX * halfDX + halfDY * halfDY) / requestedRadius
        let radius = requestedRadius * max(1, chordFactor)
        let numerator = max(0, radius * radius - halfDX * halfDX - halfDY * halfDY)
        let denominator = max(.leastNonzeroMagnitude, halfDX * halfDX + halfDY * halfDY)
        let sign: CGFloat = largeArc == sweep ? -1 : 1
        let coefficient = sign * sqrt(numerator / denominator)
        let center = CGPoint(
            x: (start.x + end.x) / 2 + coefficient * halfDY,
            y: (start.y + end.y) / 2 - coefficient * halfDX
        )

        let startAngle = atan2((start.y - center.y) / radius, (start.x - center.x) / radius)
        var delta = atan2(
            (start.x - center.x) * (end.y - center.y) - (start.y - center.y) * (end.x - center.x),
            (start.x - center.x) * (end.x - center.x) + (start.y - center.y) * (end.y - center.y)
        )
        if sweep, delta < 0 { delta += 2 * .pi }
        if !sweep, delta > 0 { delta -= 2 * .pi }

        let segmentCount = max(1, Int(ceil(abs(delta) / (.pi / 2))))
        let segmentDelta = delta / CGFloat(segmentCount)
        for index in 0..<segmentCount {
            let angle0 = startAngle + CGFloat(index) * segmentDelta
            let angle1 = angle0 + segmentDelta
            let alpha = 4 / 3 * tan(segmentDelta / 4)
            let point0 = CGPoint(x: center.x + radius * cos(angle0), y: center.y + radius * sin(angle0))
            let point1 = CGPoint(x: center.x + radius * cos(angle1), y: center.y + radius * sin(angle1))
            let control0 = CGPoint(x: point0.x - alpha * radius * sin(angle0), y: point0.y + alpha * radius * cos(angle0))
            let control1 = CGPoint(x: point1.x + alpha * radius * sin(angle1), y: point1.y - alpha * radius * cos(angle1))
            path.addCurve(to: point1, control1: control0, control2: control1)
        }
    }
}

struct NoopBottomNavigation: View {
    /// Apple's floating tab bar on iOS 26 and later, measured on iOS 27: 62 pt tall, 21 pt above the bottom
    /// edge and, concentric with the screen's corner, the same 21 pt in from each side. Clear of the home
    /// indicator, as Apple's is (4 Nov 2026; was 58 pt, 26 pt up, 14 pt in).
    nonisolated static let height: CGFloat = 62
    nonisolated static let edge: CGFloat = 21
    /// Under two columns: the width it has on the widest iPhone, 440 pt, so every tab stays in reach of a thumb.
    nonisolated static let maximumWidth: CGFloat = 440 - edge * 2

    private let ageTone = NoopAgeTone.shared
    var navigation: NoopNavigation
    /// Drawn inside `NoopMorphingBottomBar`, which owns the glass.
    var bare = false
    /// Upright, as a rail beside the pages on a split window (the iPhone Duo open): tap only, no slide.
    var rail = false
    /// 0 to 1: how far the tabs have come in while the bar turns from Settings' search (1 is all there).
    var reveal: Double = 1
    var reduceMotion = false
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Namespace private var pill
    @AppStorage(NoopAISwitches.companionKey) private var companionOn = false
    @AppStorage(NoopAISwitches.biscuitKey) private var biscuitOn = false
    /// Read so the fourth tab's icon and colour follow Settings › Look › Fourth tab at once.
    @AppStorage(NoopFourthTab.key) private var fourthTabRaw = NoopFourthTab.nutrition.rawValue
    @AppStorage(NoopFood.key) private var foodOn = true
    @AppStorage(NoopHydration.key) private var waterOn = true
    @AppStorage(NoopTheme.key) private var theme = NoopHeroFamily.noop
    /// A hold has just opened Svea, so the release must not also count as the tap.
    @State private var heldPlus = false
    /// The tab under the finger while it slides along the bar (9 Nov 2026): the pill follows it, and
    /// letting go switches there, as the system Liquid Glass tab bar does.
    @State private var scrubTab: NoopTab?
    /// The finger's place along the bar while it slides: the glass lens follows it every frame, as the system's
    /// Liquid Glass tab bar does, and springs to the nearest tab on release (9 Nov 2026).
    @State private var dragX: CGFloat?
    /// A slide just ended: the tab it started on still sees its release as a tap when the finger lifts within
    /// a slot of it, and would switch straight back (11 Nov 2026). The next touch clears it, so a tap right after
    /// a slide counts; the timer is for a tap that is no touch (VoiceOver).
    @State private var slid = false
    /// How much the lens stretches along the bar with the finger's speed, 0 at rest (11 Nov 2026).
    @State private var lensStretch: CGFloat = 0
    @State private var barWidth: CGFloat = 0
    private var slotWidth: CGFloat { max(1, (barWidth - 12) / 5) }

    var body: some View {
        let _ = NoopAutoScroll.logsBodies ? Self._printChanges() : ()
        // Since 21 Oct 2026: five equal slots, icons only, so the bar never stretches to
        // fit a label; the selected tab is a tinted glass pill rather than a solid block of colour.
        // Upright, the slots keep a gap between them, so the selected pill never touches the + (Duo, 17 Dec 2026).
        let slots = rail ? AnyLayout(VStackLayout(spacing: NoopSpace.xs)) : AnyLayout(HStackLayout(spacing: 0))
        slots {
            tab(.today).modifier(slotReveal(0))
            tab(.trends).modifier(slotReveal(1))
            if !apart { biscuitSlot.modifier(slotReveal(2)) }
            tab(.fitness).modifier(slotReveal(3))
            tab(.nutrition).modifier(slotReveal(4))
            // In the middle of its own circle at the bar's end.
            if apart { biscuitSlot.modifier(slotReveal(4)).offset(x: rail ? 0 : slotWidth / 2 + 6 - Self.height / 2) }
        }
        // Biscuit's slot is taller than the row; the lens is placed from the row's own top, not Biscuit's.
        .frame(width: rail ? Self.height - 12 : nil, height: rail ? nil : Self.height - 12)
        .background(alignment: .leading) {
            if let dragX {
                // The system bar's lens (11 Nov 2026): clear glass lifted out larger than the bar, stretched
                // along it with the finger's speed and a little flatter as it does.
                let width = slotWidth + 14 + lensStretch
                lens(tint: tint(selected: true))
                    .frame(width: width, height: 58 - lensStretch * 0.25)
                    .matchedGeometryEffect(id: "pill", in: pill)
                    // The row sits 6 pt inside the bar the finger is measured on; lifted 2 pt.
                    .position(x: dragX - 6, y: 21)
                    .allowsHitTesting(false)
            }
        }
        .padding(6)
        .frame(width: rail ? Self.height : nil, height: rail ? nil : Self.height)
        .frame(maxWidth: rail ? nil : .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { barWidth = $0 }
        .simultaneousGesture(scrub, including: rail ? .subviews : .all)
        .sensoryFeedback(.selection, trigger: scrubTab)
        .noopGuideTarget(.slideTabs)
        .modifier(NoopGlassBar(reduceTransparency: reduceTransparency, enabled: !bare, tabs: !rail))
        .shadow(color: .black.opacity(bare ? 0 : 0.42), radius: 13, y: 8)
        .noopAnimation(NoopMotion.pop, value: navigation.selectedTab)
    }

    /// The tab at `x` along the bar. The middle slot is the + (or Biscuit), not a tab: over it the pill stays
    /// where it was, so sliding from Trends to Fitness passes it without a stop.
    private func tabAt(_ x: CGFloat) -> NoopTab? {
        guard barWidth > 12 else { return nil }
        let slot = Int(((x - 6) / ((barWidth - 12) / 5)).rounded(.down))
        switch (max(0, min(4, slot)), apart) {
        case (2, true): return .fitness
        case (3, true): return .nutrition
        case (4, true): return nil
        case (0, _): return .today
        case (1, _): return .trends
        case (3, _): return .fitness
        case (4, _): return .nutrition
        default: return nil
        }
    }

    /// A recipe with the + in a circle of its own, after the four tabs.
    private var apart: Bool { theme.recipe?.tab == .apart }

    /// The tab whose slot is nearest `x`; over the + it is the tab on that side of the middle.
    private func nearestTab(_ x: CGFloat) -> NoopTab {
        if let tab = tabAt(x) { return tab }
        return x < barWidth / 2 ? .trends : apart ? .nutrition : .fitness
    }

    private var scrub: some Gesture {
        // From the touch itself, which clears `slid`; the slide starts after 8 pt.
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { value in
                if dragX == nil, hypot(value.translation.width, value.translation.height) < 8 {
                    if slid { slid = false }
                    return
                }
                // A drag that starts on the + is the +'s own (its hold opens Svea).
                guard tabAt(value.startLocation.x) != nil || dragX != nil else { return }
                let x = min(max(6 + slotWidth / 2, value.location.x), barWidth - 6 - slotWidth * (apart ? 1.5 : 0.5))
                if dragX == nil {
                    slid = true
                    // The lens lifts out of the selected tab to the finger.
                    noopWithAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.8)) { dragX = x }
                } else {
                    var still = Transaction()
                    still.disablesAnimations = true
                    withTransaction(still) { dragX = x }
                }
                // Faster is longer, up to 26 pt; it eases back as the finger slows.
                let stretch = reduceMotion ? 0 : min(26, abs(value.velocity.width) / 60)
                noopWithAnimation(.spring(response: 0.22, dampingFraction: 0.75)) { lensStretch = stretch }
                let over = tabAt(x)
                if over != scrubTab, over != nil { scrubTab = over }
            }
            .onEnded { value in
                guard dragX != nil else { return }
                // Where the flick was heading, so a quick throw lands where it was aimed.
                let target = nearestTab(min(max(0, value.predictedEndLocation.x), barWidth))
                noopWithAnimation(reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.74)) {
                    dragX = nil
                    lensStretch = 0
                    scrubTab = nil
                    if target != navigation.selectedTab || navigation.route != target.root || navigation.route.act == .svea { navigation.select(tab: target) }
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { if dragX == nil { slid = false } }
            }
    }

    /// The lens a finger carries along the bar: clear Liquid Glass with a breath of the section's colour, as the
    /// system tab bar's. Where that glass is missing (before iOS 26, Reduce Transparency) it is the tinted pill.
    @ViewBuilder private func lens(tint: Color) -> some View {
        if #available(iOS 26.0, *), !reduceTransparency {
            Color.clear
                .glassEffect(.clear.tint(tint.opacity(0.12)).interactive(), in: Capsule())
                .shadow(color: .black.opacity(0.22), radius: 10, y: 4)
        } else {
            pillShape(tint: tint).scaleEffect(1.14).shadow(color: .black.opacity(0.25), radius: 8, y: 4)
        }
    }

    /// How much an icon grows as the lens passes over it: 1.3 at the lens's centre, back to 1 a slot away.
    private func magnification(_ tab: NoopTab) -> CGFloat {
        guard let dragX, !reduceMotion else { return 1 }
        let index: CGFloat = switch tab { case .today: 0; case .trends: 1; case .fitness: apart ? 2 : 3; default: apart ? 3 : 4 }
        let centre = 6 + slotWidth * (index + 0.5)
        return 1 + 0.3 * max(0, 1 - abs(dragX - centre) / slotWidth)
    }

    /// The selected tab's glass: a tinted wash, a bright top edge and a hairline rim. A recipe may have it solid, or not at all.
    @ViewBuilder private func pillShape(tint: Color) -> some View {
        switch theme.recipe?.tab ?? .glass {
        case .glass: glassPill(tint: tint)
        case .solid:
            RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous).fill(tint)
                .background { if theme.recipe?.lit == true { NoopKitEdgeLight(color: tint, corner: NoopRadius.control, strength: 0.8, inwards: false) } }
        case .plain: Color.clear
        case .named: Capsule().fill(Color(hex: theme.recipe.map { $0.tabPill ?? $0.card.raised } ?? 0x2E2C2A))
        case .apart: Capsule().fill(Color(hex: 0x0A0A0A)).padding(.horizontal, 2)
        case .inset: Capsule().fill(Color(hex: theme.recipe?.card.fill ?? 0))
        case .light: NoopKitTabLight(color: tint)
        }
    }

    private func glassPill(tint: Color) -> some View {
        RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous)
            .fill(LinearGradient(colors: [tint.opacity(0.30), tint.opacity(0.14)], startPoint: .top, endPoint: .bottom))
            .overlay(
                RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous)
                    .strokeBorder(LinearGradient(colors: [Color.white.opacity(0.28), tint.opacity(0.22)],
                                                 startPoint: .top, endPoint: .bottom), lineWidth: 0.6)
            )
            .shadow(color: tint.opacity(0.35), radius: 10, y: 2)
    }

    /// Each slot comes in a little after the one to its left, over the first 70 % of its share of the reveal.
    private func slotReveal(_ index: Int) -> NoopSlotReveal {
        let start = Double(index) * 0.075
        let local = min(1, max(0, (reveal - start) / 0.7))
        return NoopSlotReveal(amount: NoopMorphingBottomBar.ease(local), reduceMotion: reduceMotion)
    }

    @ViewBuilder private var biscuitSlot: some View {
        if companionOn && biscuitOn {
            NoopTabBiscuit(navigation: navigation)
                .frame(maxWidth: .infinity)
        } else {
            plusButton
        }
    }

    /// On Svea's page the + is the way out, as Biscuit is when it sits here.
    private var onSvea: Bool { navigation.route.act == .svea }

    private var plusButton: some View {
        let own = theme.main != nil
        // Beside a dark inset the + is a lighter grey, not a second selected thing.
        let accent = inset ? NoopAccent(fill: Color(hex: 0x3A3A3A), ink: .white) : NoopAccent.page(NoopHTMLColor.blue)
        // Beside a solid selected tab the + is a quiet box: one block in the bar says where you are.
        let box = theme.recipe.flatMap { $0.tab == .solid ? $0 : nil }
        return Button {
            if heldPlus {
                heldPlus = false
            } else if onSvea {
                NoopHaptics.play(.settle)
                navigation.closeSvea()
            } else {
                navigation.plus()
            }
        } label: {
            Text("+")
                .font(NoopHTMLFont.outfit(23, weight: .light))
                .offset(y: -1)
                .rotationEffect(.degrees(onSvea ? 45 : 0))
                .animation(NoopMotion.reveal, value: onSvea)
                .foregroundStyle(box == nil && !apart ? accent.ink : NoopHTMLColor.ink)
                .frame(width: named ? 50 : box == nil ? 44 : 58, height: named ? 50 : 44)
                .background(apart ? .clear : box.map { Color(hex: $0.card.raised) } ?? accent.fill, in: box == nil ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous)))
                .overlay { if box != nil { RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous).strokeBorder(.white.opacity(0.18), lineWidth: 1) } }
                .shadow(color: accent.fill.opacity(own ? 0 : 0.4), radius: 7, y: 4)
                .noopGuideTarget(.plus)
        }
        .buttonStyle(NoopHTMLPressStyle())
        .simultaneousGesture(LongPressGesture(minimumDuration: 0.4).onEnded { _ in
            guard companionOn, !onSvea else { return }
            heldPlus = true
            NoopHaptics.play(.settle)
            navigation.reset(to: .coach)
            navigation.askFocusRequest += 1
        })
        .frame(maxWidth: .infinity)
        .accessibilityLabel(onSvea ? "Close Svea" : "Add")
        .accessibilityHint(companionOn && !onSvea ? "Hold to talk to Svea" : "")
    }

    private func tint(selected: Bool) -> Color {
        guard selected else { return NoopHTMLColor.copy }
        if let own = theme.main { return own.words }
        // The fourth tab keeps the colour of what it holds, whatever page is in front of it.
        if navigation.selectedTab == .nutrition { return NoopFourthTab.current.tint }
        // A page lighting the tab its stack started from, not its own (Water opened from Nutrition), takes
        // that tab's colour, so the light does not change colour when a back lands (13 Nov 2026).
        let act = navigation.route.tab == navigation.selectedTab ? navigation.route.act : navigation.selectedTab.root.act
        switch act {
        case .night, .svea, .instrument: return NoopHTMLColor.night
        case .picture, .ages: return ageTone.accent
        // You and its pages stand under Today: its button keeps Today's blue.
        case .plumbing: return NoopNavigation.onYou(navigation.route) != nil ? NoopHTMLColor.blue : NoopHTMLColor.blush
        case .goals: return NoopHTMLColor.warm
        case .fitness: return NoopHTMLColor.volt
        case .nutrition: return NoopHTMLColor.aqua
        default: return NoopHTMLColor.blue
        }
    }

    /// The recipe writes every tab's name under its icon.
    private var named: Bool { theme.recipe?.tab.writes == true }
    private var inset: Bool { theme.recipe?.tab == .inset }

    /// The icon on a recipe's solid pill.
    private var ownInk: Color? { theme.recipe.flatMap { $0.tab == .solid ? Color(hex: $0.page.foot) : nil } }

    private func tab(_ tab: NoopTab) -> some View {
        // Svea has her own place in the middle of the bar, so no tab is lit while she is open.
        let lit = scrubTab.map { $0 == tab } ?? (navigation.selectedTab == tab && navigation.route.act != .svea)
        // While a finger carries the lens, the lens is drawn on its own and no tab holds it.
        let selected = dragX == nil && lit
        let tint = tint(selected: lit)

        return Button {
            guard !slid else { return }
            if navigation.selectedTab == tab, navigation.route == tab.root {
                NotificationCenter.default.post(name: NoopNavigation.tabTappedAgain, object: nil)
            }
            navigation.select(tab: tab)
        } label: {
            VStack(spacing: inset ? 3 : 2) {
                tabIcon(tab, color: inset ? NoopHTMLColor.ink : selected ? ownInk ?? tint : lit ? tint : named || apart ? NoopHTMLColor.ink : Self.unselectedIcon)
                if named {
                    Text(tab.title.noopLocalized).font(inset ? .custom("Instrument Sans", fixedSize: 12) : .system(size: theme.recipe?.tab == .light ? 12 : 11, weight: .semibold))
                        .foregroundStyle(lit && !inset ? tint : NoopHTMLColor.ink)
                        .lineLimit(1).minimumScaleFactor(inset ? 0.92 : 0.7).padding(.horizontal, inset ? 0 : 3)
                }
            }
            .scaleEffect(magnification(tab))
            .animation(reduceMotion ? nil : .spring(response: 0.2, dampingFraction: 0.8), value: magnification(tab))
            .frame(maxWidth: .infinity)
            .frame(height: named ? 50 : 46)
            .noopGuideTarget(.fourthTab, on: tab == .nutrition)
            .background {
                if selected {
                    // Glass, not paint: a tinted wash, a bright top edge, and a hairline rim.
                    pillShape(tint: tint)
                        .matchedGeometryEffect(id: "pill", in: pill)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityLabel(tab.title.noopLocalized)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// Unselected icons, a step brighter than the old 7F8A85 so they read crisply on the glass (4 Nov 2026).
    private static let unselectedIcon = Color(hex: 0x95A09A)

    /// Aura's own line glyphs, sized so the four read as one set (4 Nov 2026). Measured in the bar, the sun drew
    /// 18 x 16 pt, the bars 15 x 12, the person 12 x 14 and the solid runner 16 x 21 with the most ink, so the
    /// bars and the person are drawn larger and the runner smaller and lighter, to about 17 pt each. Every
    /// line keeps the same thickness on screen (1.67 pt) whatever its drawing size.
    @ViewBuilder private func tabIcon(_ tab: NoopTab, color: Color) -> some View {
        if tab == .fitness || tab == .nutrition {
            Image(systemName: tab.symbol)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(color)
                .frame(width: 20, height: 20)
                .accessibilityHidden(true)
        } else {
            let size: CGFloat = switch tab { case .trends: 23; default: 19 }
            NoopCanonicalGlyph(name: glyph(for: tab), size: size, color: color, lineWidth: Self.iconStroke * 24 / size)
                .frame(width: 20, height: 20)
        }
    }

    /// The icons' line thickness on screen, in points.
    private static let iconStroke: CGFloat = 2.0 * 20 / 24

    private func glyph(for tab: NoopTab) -> NoopCanonicalGlyphName {
        switch tab {
        case .today: .today
        case .trends: .trends
        case .fitness: .run
        case .nutrition: .you
        }
    }

}

// MARK: - Canonical bottom sheets

/// The + sheet. Presented from here, not from the shell's chain: there its flag, read through the binding, ran the
/// whole shell body at every open and close (body log, 11 Dec 2026).
private struct NoopAddSheetPresenter: ViewModifier {
    @Bindable var navigation: NoopNavigation

    func body(content: Content) -> some View {
        content.sheet(isPresented: $navigation.addSheetPresented) {
            NoopFitnessAddSheet(navigation: navigation)
                .noopSheet()
        }
    }
}

/// Heart, Energy, Stress and Fasting, each presented from here, not from the shell's chain: there each flag, read through the
/// binding, ran the whole shell body at every open and close, as the + sheet's flag did (body log, 11 Dec 2026). The
/// shell still hands over the same content; only the flag is read here.
private struct NoopFlagSheetPresenter<Sheet: View>: ViewModifier {
    @Bindable var navigation: NoopNavigation
    let flag: ReferenceWritableKeyPath<NoopNavigation, Bool>
    let name: String
    @ViewBuilder let sheet: () -> Sheet

    func body(content: Content) -> some View {
        let _ = NoopAutoScroll.logsBodies ? print("NoopFlagSheetPresenter(\(name)): body") : ()
        content.sheet(isPresented: $navigation[dynamicMember: flag]) {
            sheet()
        }
    }
}

private struct NoopOverlayHost: View {
    let overlay: NoopOverlay
    var navigation: NoopNavigation

    @ViewBuilder
    var body: some View {
        switch overlay {
        case .addRecord:
            NoopAddRecordSheet(navigation: navigation)
        case .deepInsightsConfirmation:
            EmptyView()
        case .destructiveConfirmation(let item):
            NoopDestructiveConfirmation(item: item, navigation: navigation)
        case .instrumentSignalPickerA:
            NoopInstrumentSignalPickerSheet(navigation: navigation, slot: .first)
        case .instrumentSignalPickerB:
            NoopInstrumentSignalPickerSheet(navigation: navigation, slot: .second)
        }
    }
}

private struct NoopAddRecordSheet: View {
    var navigation: NoopNavigation
    @Environment(\.noopWindow) private var window

    var body: some View {
        GeometryReader { proxy in
            // On a wide window the sheet keeps a reading width: after the fold where the window splits.
            let column = window.readingColumn(in: proxy)
            let viewportWidth = column.width
            ZStack(alignment: .bottom) {
                NoopBackdropBlur(style: .regular, intensity: 0.18)
                Color(hex: 0x040605, alpha: 0.66)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: navigation.dismissOverlay)

                VStack(alignment: .leading, spacing: 12) {
                    NoopSheetGrabber()
                        .frame(maxWidth: .infinity)

                    VStack(alignment: .leading, spacing: 4) {
                        Text("Add to your record")
                            .font(NoopHTMLFont.sheetTitle)
                            .tracking(-0.525)
                            .foregroundStyle(NoopHTMLColor.ink)
                        Text("The four things Aura cannot work out by watching you.")
                            .font(.custom("Instrument Sans", fixedSize: 12))
                            .foregroundStyle(Color(hex: 0x7F8A85))
                            .modifier(NoopSheetLineBox(fontSize: 12, ratio: 1.55))
                    }
                    .padding(.horizontal, 2)
                    .padding(.top, 6)
                    .padding(.bottom, 2)

                    VStack(spacing: 7) {
                        choice("Body measurements", "height, weight, and the optional waist", .ruler, "BODY", .fitnessBody)
                        choice("Profile photo", "stays on this phone, never uploaded", .camera, "PROFILE", nil)
                        choice("Date of birth and sex", "the two facts the models need", .person, "PROFILE", nil)
                        // 47-act8-goals.md §8.3: this row enters `goal/picker`, not `review`.
                        // Entering `review` handed the user a set of read values for a photograph
                        // they had never taken. The sub-line is the HTML's — it no longer promises
                        // a read, because the by-hand route does not involve one.
                        choice("A lab result to import", "photograph the sheet, or type the numbers in by hand", .file, "LABS", .picker)
                    }

                    Button(action: navigation.dismissOverlay) {
                        Text("Not now")
                            .font(.custom("Instrument Sans", fixedSize: 13.5))
                            .foregroundStyle(Color(hex: 0x7F8A85))
                            .frame(maxWidth: .infinity)
                            .frame(minHeight: 46)
                    }
                    .buttonStyle(NoopPlainHitStyle())
                }
                .frame(width: max(0, viewportWidth - 36), alignment: .leading)
                .padding(.top, 12)
                .padding(.horizontal, 18)
                .padding(.bottom, 30)
                .background(NoopHTMLColor.card, in: UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28))
                .overlay(alignment: .top) {
                    UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28)
                        .stroke(NoopHTMLColor.borderStrong, lineWidth: 0.5)
                }
                .shadow(color: .black.opacity(0.6), radius: 22, y: -14)
                .noopDragToDismiss(navigation.dismissOverlay)
                .offset(x: column.shift)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .ignoresSafeArea()
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private func choice(
        _ title: String,
        _ detail: String,
        _ symbol: NoopCanonicalGlyphName,
        _ chip: String,
        _ route: NoopRoute?
    ) -> some View {
        Button {
            if let route { navigation.dismissSheetThenPush(route) } else { navigation.openProfile() }
        } label: {
            HStack(spacing: 13) {
                NoopCanonicalGlyph(name: symbol, size: 21, color: NoopHTMLColor.blush)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title.noopLocalized)
                        .font(.custom("Instrument Sans", fixedSize: 14).weight(.semibold))
                        .foregroundStyle(NoopHTMLColor.ink)
                        .modifier(NoopSheetLineBox(fontSize: 14, ratio: 18 / 14))
                    Text(detail.noopLocalized)
                        .font(.custom("Instrument Sans", fixedSize: 11.5))
                        .foregroundStyle(Color(hex: 0x7F8A85))
                        .multilineTextAlignment(.leading)
                        .modifier(NoopSheetLineBox(fontSize: 11.5, ratio: 1.45))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(chip.noopLocalized)
                    .font(.custom("Instrument Sans", fixedSize: 10).weight(.semibold))
                    .noopCapsTracking(0.8)
                    .foregroundStyle(Color(hex: 0x8B958F))
                    .fixedSize()
            }
            // Include the reference border's layout space around its 15 × 16 px padding.
            .padding(.horizontal, 17)
            .padding(.vertical, 15)
            .frame(minHeight: 18 + 2 + 11.5 * 1.45 * (route == .review ? 2 : 1) + 32)
            .background(NoopHTMLColor.blush.opacity(0.07), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous).strokeBorder(NoopHTMLColor.blush.opacity(0.2), lineWidth: 0.5))
        }
        .buttonStyle(NoopHTMLPressStyle())
        .frame(maxWidth: .infinity)
    }
}

private struct NoopSheetLineBox: ViewModifier {
    let fontSize: CGFloat
    let ratio: CGFloat

    func body(content: Content) -> some View {
        let nativeHeight = UIFont(name: "Instrument Sans", size: fontSize)?.lineHeight ?? fontSize * 1.22
        let leading = max(0, fontSize * ratio - nativeHeight)
        content
            .lineSpacing(leading)
            .padding(.vertical, leading / 2)
            .fixedSize(horizontal: false, vertical: true)
    }
}


struct NoopDestructiveConfirmation: View {
    let item: String
    var navigation: NoopNavigation

    var body: some View {
        NoopBottomSheet(title: String(localized: "Delete \(item)?"), dismiss: navigation.dismissOverlay) {
            VStack(alignment: .leading, spacing: 16) {
                Text("This cannot be undone.")
                    .font(NoopHTMLFont.sans(13))
                    .foregroundStyle(NoopHTMLColor.copy)
                if item == "your account and data" {
                    Text("Backup files you saved are not deleted. To remove them, open the Files app and go to On My iPhone › Aura, or to the folder you chose for backups.")
                        .font(NoopHTMLFont.sans(13))
                        .foregroundStyle(NoopHTMLColor.copy)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button("Delete") {
                    navigation.dismissOverlay()
                    if item == "your account and data" {
                        NotificationCenter.default.post(name: .noopDeleteAllLocalData, object: nil)
                    }
                }
                    .buttonStyle(NoopHTMLButtonStyle(kind: .destructive, fullWidth: true))
                Button("Cancel") { navigation.dismissOverlay() }
                    .buttonStyle(NoopHTMLButtonStyle(kind: .quiet, fullWidth: true))
            }
        }
    }
}

/// Tiny wrapping layout used by the HTML chip rows. With `fill`, each row's chips share the row's spare
/// width so every row reaches both edges instead of ending ragged (the chips must accept a wider frame).
struct NoopFlowLayout: Layout {
    var spacing: CGFloat = 8
    var fill = false

    private func rows(_ subviews: Subviews, width: CGFloat) -> [[(index: Int, size: CGSize)]] {
        var rows: [[(index: Int, size: CGSize)]] = [[]]
        var x: CGFloat = 0
        // A chip wider than the row is held to it (and wraps or shrinks as it allows) instead of running past the
        // edge: a long German roadmap feature was cut (Duo review, 17 Dec 2026).
        let proposal = width > 0 ? ProposedViewSize(width: width, height: nil) : .unspecified
        for (index, subview) in subviews.enumerated() {
            let size = subview.sizeThatFits(proposal)
            if x > 0, x + size.width > width {
                rows.append([])
                x = 0
            }
            rows[rows.count - 1].append((index, size))
            x += size.width + spacing
        }
        return rows.filter { !$0.isEmpty }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 0
        let rows = rows(subviews, width: width)
        let height = rows.reduce(0) { $0 + ($1.map(\.size.height).max() ?? 0) } + spacing * CGFloat(max(0, rows.count - 1))
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(subviews, width: bounds.width) {
            let rowHeight = row.map(\.size.height).max() ?? 0
            let used = row.reduce(0) { $0 + $1.size.width } + spacing * CGFloat(row.count - 1)
            let extra = fill ? max(0, bounds.width - used) / CGFloat(row.count) : 0
            var x = bounds.minX
            for item in row {
                let w = item.size.width + extra
                subviews[item.index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(width: w, height: item.size.height))
                x += w + spacing
            }
            y += rowHeight + spacing
        }
    }
}


/// Native Liquid Glass is confined to the bar's background: Aura's selection tint and centre
/// button remain separate foreground layers. Older iOS retains the existing blur; Reduce
/// Transparency always uses the opaque surface.
private struct NoopGlassBar: ViewModifier {
    let reduceTransparency: Bool
    /// Off when a parent draws the glass.
    var enabled = true
    /// The tab bar at the page's foot, which a recipe may run across the screen.
    var tabs = false
    @AppStorage(NoopTheme.key) private var theme = NoopHeroFamily.noop

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: theme.recipe?.tab.writes == true ? NoopBottomNavigation.height / 2 : 26, style: .continuous)
        if !enabled {
            content
        } else if tabs, let recipe = theme.recipe, recipe.barWide, let bar = recipe.bar {
            // Drawn past the bar's own frame, which stays where it is for the finger.
            content.background(alignment: .top) {
                Color(hex: bar)
                    .overlay(alignment: .top) { Rectangle().fill(.white.opacity(max(0.08, recipe.card.rim))).frame(height: 1) }
                    .frame(height: NoopBottomNavigation.height + 2 * NoopBottomNavigation.edge + 40)
                    .noopPageWideBackdrop()
                    .allowsHitTesting(false)
            }
        } else if tabs, let recipe = theme.recipe, recipe.tab == .apart, let bar = recipe.bar {
            content.background {
                HStack(spacing: 9) {
                    Capsule().fill(Color(hex: bar)).overlay(Capsule().strokeBorder(.white.opacity(max(0.08, recipe.card.rim)), lineWidth: 1))
                    Circle().fill(Color(hex: bar)).overlay(Circle().strokeBorder(.white.opacity(max(0.08, recipe.card.rim)), lineWidth: 1))
                        .frame(width: NoopBottomNavigation.height)
                }
            }
        } else if let recipe = theme.recipe, let bar = recipe.bar {
            content.background(Color(hex: bar), in: shape)
                .overlay(shape.strokeBorder(recipe.tab == .light ? Color(hex: 0x3B4C57) : .white.opacity(max(0.08, recipe.card.rim)), lineWidth: 1))
        } else if reduceTransparency {
            content.background(Color(hex: 0x171C1A), in: shape)
                .overlay(shape.stroke(NoopHTMLColor.borderStrong, lineWidth: 0.5))
        } else if #available(iOS 26.0, *) {
            // Clear glass, as Today's cards, dimmed a little so the icons still read.
            content.background {
                Color.clear.glassEffect(.clear.tint(.black.opacity(0.22)), in: shape)
            }
        } else {
            content
                .background {
                    ZStack {
                        NoopBackdropBlur(style: .systemUltraThinMaterialDark, intensity: 1)
                        LinearGradient(colors: [Color(hex: 0x1C2220, alpha: 0.55), Color(hex: 0x111514, alpha: 0.70)],
                                       startPoint: .top, endPoint: .bottom)
                        // Light catching the upper lip of the glass.
                        LinearGradient(colors: [Color.white.opacity(0.10), .clear],
                                       startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.45))
                    }
                    .clipShape(shape)
                }
                .overlay(
                    shape.strokeBorder(LinearGradient(colors: [Color.white.opacity(0.22), Color.white.opacity(0.05)],
                                                      startPoint: .top, endPoint: .bottom),
                                       lineWidth: 0.6)
                )
        }
    }
}

/// The bar at the foot of the page: the tabs, or on Settings its search, in one glass shape that never moves.
/// `search` runs from 0 (tabs) to 1 (search). A back swipe scrubs it with the finger, so the bar turns from one
/// into the other as the page beneath is revealed and turns back if the swipe is let go; a tap animates it
/// with the navigation. The search drifts right and blurs away as the tabs come in from the left, one after
/// another, out of a blur, so the change reads as the glass re-forming rather than one bar swapped for another.
struct NoopMorphingBottomBar: View, Animatable {
    var navigation: NoopNavigation
    var search: Double
    /// Animated, so a tap's navigation plays the same morph a swipe scrubs.
    var animatableData: Double {
        get { search }
        set { search = newValue }
    }
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let s = min(1, max(0, search))
        // At rest each is drawn as it always was, its own glass included (the search's close button sits in
        // a glass of its own beside the field while typing). Between the two, one glass holds both; its shape
        // is the bar's own, so the hand-over at either end does not show.
        if s <= 0 {
            NoopBottomNavigation(navigation: navigation)
        } else if s >= 1 {
            NoopSettingsSearchBar(navigation: navigation)
        } else {
            ZStack {
                NoopBottomNavigation(navigation: navigation, bare: true, reveal: 1 - s, reduceMotion: reduceMotion)
                    .allowsHitTesting(false)
                NoopSettingsSearchBar(navigation: navigation, bare: true)
                    .opacity(Self.ease(s))
                    .blur(radius: reduceMotion ? 0 : (1 - s) * 8)
                    .scaleEffect(reduceMotion ? 1 : 0.96 + 0.04 * s)
                    .offset(x: reduceMotion ? 0 : (1 - s) * 28)
                    .allowsHitTesting(false)
            }
            .frame(height: NoopBottomNavigation.height)
            .frame(maxWidth: .infinity)
            .modifier(NoopGlassBar(reduceTransparency: reduceTransparency, tabs: true))
            .shadow(color: .black.opacity(0.42), radius: 13, y: 8)
        }
    }

    /// Slow at both ends, so neither layer reads as half there for long.
    static func ease(_ x: Double) -> Double { x * x * (3 - 2 * x) }
}

/// A tab slot on its way in: out of a blur, from a little to the left and a little small.
struct NoopSlotReveal: ViewModifier {
    let amount: Double
    let reduceMotion: Bool

    func body(content: Content) -> some View {
        content
            .opacity(amount)
            .blur(radius: reduceMotion ? 0 : (1 - amount) * 7)
            .scaleEffect(reduceMotion ? 1 : 0.72 + 0.28 * amount)
            .offset(x: reduceMotion ? 0 : -(1 - amount) * 16)
    }
}

/// A tapped detected-activity notification's session, as a sheet item.
private struct NoopTappedActivity: Identifiable {
    let row: WorkoutRow
    var id: String { "\(row.source):\(row.startTs)" }
}

/// Settings' search at the bottom of the screen, where the thumb is, in the bar's own
/// footprint and glass: the iOS 26 Settings pattern. It rises with the keyboard; clearing it returns the page.
struct NoopSettingsSearchBar: View {
    @Bindable var navigation: NoopNavigation
    /// Drawn inside `NoopMorphingBottomBar`, which owns the field's glass.
    var bare = false
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        HStack(spacing: 10) {
            field
            // While typing, a round close button beside the field ends the search, as iOS 26's own bottom
            // search does: the keyboard goes and the query clears (4 Nov 2026).
            if focused {
                Button {
                    NoopHaptics.play(.tick)
                    noopWithAnimation(.smooth(duration: 0.24)) { navigation.settingsQuery = "" }
                    focused = false
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.ink)
                        .frame(width: NoopBottomNavigation.height, height: NoopBottomNavigation.height)
                        .contentShape(Circle())
                        .modifier(NoopGlassBar(reduceTransparency: reduceTransparency))
                        .shadow(color: .black.opacity(0.42), radius: 13, y: 8)
                }
                .buttonStyle(NoopHTMLPressStyle())
                .accessibilityLabel("Close search")
                .transition(.scale(scale: 0.8).combined(with: .opacity))
            }
        }
        .noopAnimation(.smooth(duration: 0.24), value: focused)
    }

    private var field: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(NoopSettingsColor.secondary)
            TextField("Search every setting", text: $navigation.settingsQuery)
                .font(.body)
                .foregroundStyle(NoopHTMLColor.ink)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .focused($focused)
            if !navigation.settingsQuery.isEmpty {
                Button {
                    noopWithAnimation(.smooth(duration: 0.24)) { navigation.settingsQuery = "" }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 17))
                        .foregroundStyle(NoopSettingsColor.secondary)
                        .frame(width: 32, height: 44)
                }
                .buttonStyle(NoopPlainHitStyle())
                .accessibilityLabel("Clear search")
                .transition(.opacity.combined(with: .scale(scale: 0.8)))
            }
        }
        .padding(.leading, 20)
        .padding(.trailing, navigation.settingsQuery.isEmpty ? 20 : 10)
        .frame(height: NoopBottomNavigation.height)
        .frame(maxWidth: .infinity)
        .contentShape(Capsule())
        .onTapGesture { focused = true }
        .modifier(NoopGlassBar(reduceTransparency: reduceTransparency, enabled: !bare))
        .shadow(color: .black.opacity(bare ? 0 : 0.42), radius: 13, y: 8)
        .noopAnimation(.smooth(duration: 0.2), value: navigation.settingsQuery.isEmpty)
    }
}

/// The sleep sheet's route, as a sheet item.
private struct NoopSleepSheetItem: Identifiable {
    let route: NoopRoute
    var id: String { route.rawValue }
}

/// A page opened from a card, drawn as that card growing (11 Nov 2026): the frame moves from the card's to
/// the page's and its corners straighten, opaque all the way. The page's content scales up with it and
/// fades in once the card is about half open; going back plays it in reverse, into the same card.
private struct NoopCardGrow: ViewModifier, Animatable {
    var progress: Double
    let origin: CGRect
    let backdrop: AnyView

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let p = progress
        let reveal = min(1, max(0, (p - 0.45) / 0.4))
        let origin = origin
        // A short tile is a capsule; a larger card keeps the card radius.
        let startRadius = origin.height < 80 ? origin.height / 2 : NoopRadius.card
        content
            .opacity(reveal)
            .visualEffect { view, proxy in
                let page = proxy.frame(in: .global)
                let scale = origin.width / max(page.width, 1) * (1 - p) + p
                return view
                    .scaleEffect(scale)
                    .offset(x: (origin.midX - page.midX) * (1 - p), y: (origin.midY - page.midY) * (1 - p))
            }
            // Opaque while it moves, so nothing shows through; at rest the shell's own canvas is the same.
            .background {
                ZStack {
                    backdrop
                    NoopHTMLColor.card.opacity(1 - reveal)
                }
                .opacity(p < 1 ? 1 : 0)
                .ignoresSafeArea()
            }
            .mask {
                GeometryReader { geo in
                    let page = geo.frame(in: .global)
                    let w = origin.width + (page.width - origin.width) * p
                    let h = origin.height + (page.height - origin.height) * p
                    let x = origin.midX + (page.midX - origin.midX) * p - page.minX
                    let y = origin.midY + (page.midY - origin.midY) * p - page.minY
                    RoundedRectangle(cornerRadius: startRadius * (1 - p), style: .continuous)
                        .frame(width: w, height: h)
                        .position(x: x, y: y)
                }
                .ignoresSafeArea()
            }
    }
}

/// Content that SwiftUI skips while it stays hidden: equal to its last value whenever both are hidden, so the
/// update stops here. It updates once on the way out of sight, again when it shows, and when `data` moves:
/// the records the shell hands the page. Without that a tab built ahead kept the empty record it was built
/// with, and its first opening showed the empty page before the data.
private struct NoopHeldWhenHidden<Content: View>: View, Equatable {
    let hidden: Bool
    let data: Int
    /// Built by the shell before it gets here, never in this body: whatever a body reads redraws that body
    /// directly, so built here, every shell value the page reads (the path, a store, a setting) redrew the
    /// hidden tab past the comparison below, four times per tab switch (phone log, 8 Dec 2026).
    let content: Content

    init(hidden: Bool, data: Int, @ViewBuilder content: () -> Content) {
        self.hidden = hidden
        self.data = data
        self.content = content()
    }

    var body: some View {
        content
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.hidden && rhs.hidden && lhs.data == rhs.data
    }
}

/// One page the shell draws: the page in front, or the page a back would land on, kept beneath it.
/// A page in a tab's system stack: its place and its route, so the same route twice keeps two places.
private struct NoopStackEntry: Hashable {
    let depth: Int
    let route: NoopRoute
}

/// The stand-in navigations of the tabs' stacks, one per place, kept while that place holds the same path.
@MainActor
private final class NoopStackNavs {
    private var held: [String: NoopNavigation] = [:]

    /// `path` is the tab's own: a tab out of sight holds its root alone. Built from the path in front instead,
    /// hidden Today drew a second copy of the tab in front, loading its figures (20 Nov 2026).
    func nav(for entry: NoopStackEntry, in tab: NoopTab, path: [NoopRoute], from navigation: NoopNavigation) -> NoopNavigation {
        let key = "\(tab.rawValue)-\(entry.depth)"
        if let kept = held[key], kept.path == path { return kept }
        let nav = navigation.standIn(path: path)
        held[key] = nav
        return nav
    }
}

/// How often each tab came back to the front, counted while the shell draws. Counted after the draw, in the
/// path's `onChange`, the count reached the page one draw late: the shell and the tab's page were drawn a
/// second time for every tab switch (phone log, 8 Dec 2026). A tab's first showing does not count: its page
/// is built for it. A class, so the shell can fill it while drawing.
private final class NoopTabShows {
    private var last: NoopTab?
    private var seen: Set<NoopTab> = []
    private var counts: [NoopTab: Int] = [:]

    /// `front` is the tab in front and `atRoot` whether it shows its own page; asked many times per draw.
    func count(for tab: NoopTab, front: NoopTab?, atRoot: Bool) -> Int {
        if let front, atRoot {
            if front != last, seen.contains(front) { counts[front, default: 0] += 1 }
            seen.insert(front)
        }
        last = front
        return counts[tab] ?? 0
    }
}

private struct NoopPageLayer: Identifiable {
    let id: String
    let nav: NoopNavigation
    let front: Bool
    /// A tab's page kept while another tab is in front.
    var kept = false
}

/// The tabs that have been in front, and whether the wearer is moving a page.
private final class NoopShownTabs {
    var tabs: Set<NoopTab> = []

    /// Whether a scroll view of the window in front is under a finger or still gliding.
    @MainActor static var scrolling: Bool {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        guard let window = scene?.windows.first(where: \.isKeyWindow) else { return false }
        func moving(_ view: UIView) -> Bool {
            if let scroll = view as? UIScrollView, scroll.isDragging || scroll.isDecelerating { return true }
            return view.subviews.contains(where: moving)
        }
        return moving(window)
    }
}

/// Each tab's root page, held once it has been shown. A class, so the shell can fill it while drawing.
private final class NoopKeptTabs {
    private var held: [NoopTab: NoopNavigation] = [:]
    /// The stack change each page was kept at, to tell a page kept earlier from one built for this change.
    private var keptAt: [NoopTab: Int] = [:]
    private var changes = 0

    var pages: [NoopNavigation] { NoopTab.allCases.compactMap { held[$0] } }

    /// Drop a tab's kept page: its tab now holds another page (Settings › Look › Fourth tab).
    func forget(_ tab: NoopTab) {
        held[tab] = nil
        keptAt[tab] = nil
    }

    func keep(_ tab: NoopTab, _ make: () -> NoopNavigation) {
        guard held[tab] == nil else { return }
        held[tab] = make()
        keptAt[tab] = changes
    }

    /// Called once per stack change: whether `tab`'s page was already kept before it.
    func changed(to tab: NoopTab?) -> Bool {
        defer { changes += 1 }
        guard let tab, let at = keptAt[tab] else { return false }
        return at < changes
    }
}

/// The page beneath, worked out once per stack. A class, so the shell can fill it while drawing without
/// starting another draw.
private final class NoopBeneathPage {
    private var path: [NoopRoute]?
    private var nav: NoopNavigation?
    /// The kept page the last slide revealed, so its landing does not count it as a second visit.
    var revealed: String?

    /// The page held for `path` (nil inside when nothing lies beneath), or nil when `path` has not been worked out.
    func held(for path: [NoopRoute]) -> NoopNavigation?? {
        self.path == path ? .some(nav) : nil
    }

    func hold(_ nav: NoopNavigation?, for path: [NoopRoute]) {
        self.path = path
        self.nav = nav
    }
}

extension NoopFourthTab {
    /// The colour the fourth tab lights in: Nutrition's aqua, Water's cyan, the night's blue for Sleep, Sober's green.
    var tint: Color {
        switch self {
        case .nutrition: NoopHTMLColor.aqua
        case .water: NoopIntakeTone.water
        case .sleep: NoopHTMLColor.night
        case .sober: NoopIntakeTone.detox
        }
    }
}

/// A sheet asked Svea a question (a blood marker's "Ask Svea about this"): open a chat of its own that keeps
/// where it came from (`userInfo["origin"]`), attach the sheet's figures when it left them, and send it.
struct NoopAskSveaHandoff: ViewModifier {
    let navigation: NoopNavigation
    let coach: AICoachEngine

    func body(content: Content) -> some View {
        content.onReceive(NotificationCenter.default.publisher(for: .noopAskSvea)) { note in
            guard let question = note.object as? String, !question.isEmpty else { return }
            navigation.openSvea(configured: coach.isConfigured)
            let origin = note.userInfo?["origin"] as? String ?? coach.lastScreen?.label
            coach.newConversation(origin: origin)
            if let screen = coach.lastScreen, screen.label == origin { coach.screenContext = screen }
            coach.startSend(question)
        }
        .onReceive(NotificationCenter.default.publisher(for: .noopChangeWithSvea)) { note in
            guard let screen = note.object as? CoachScreenContext else { return }
            navigation.openSvea(configured: coach.isConfigured)
            coach.newConversation(origin: screen.label)
            coach.screenContext = screen
            coach.composerSeed = note.userInfo?["seed"] as? String
        }
        .onReceive(NotificationCenter.default.publisher(for: .noopOpenSveaNote)) { note in
            guard let pageNote = note.object as? SveaPageNote else { return }
            navigation.openSvea(configured: coach.isConfigured)
            coach.openPageNote(pageNote, label: note.userInfo?["origin"] as? String ?? pageNote.page)
        }
    }
}

/// "Your report is ready": a pill over any screen when a lab report finishes reading while the person is
/// elsewhere. Tapping opens the review; it leaves after 6 seconds.
private struct NoopLabReadyBanner: ViewModifier {
    let draft: NoopLabReviewDraft
    var navigation: NoopNavigation
    @Binding var shown: Bool

    func body(content: Content) -> some View {
        content
            .onChange(of: draft.state) { old, new in
                guard old == .reading, new == .read || new == .nothingLegible,
                      navigation.route != .labs, navigation.route != .review else { return }
                NoopHaptics.play(.tick)
                withAnimation(.smooth(duration: 0.35)) { shown = true }
            }
            .overlay(alignment: .top) {
                if shown { banner }
            }
    }

    /// The window's top inset (status bar and Dynamic Island): the shell runs edge to edge, so the overlay
    /// does not get it as a safe area.
    private static var topInset: CGFloat {
        (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.windows.first?.safeAreaInsets.top ?? 54
    }

    private var banner: some View {
        Button {
            withAnimation(.smooth(duration: 0.25)) { shown = false }
            navigation.reset(to: .labs)
            navigation.push(.review)
        } label: {
            // Compact, as X's new-posts pill: the height of Svea's pill.
            HStack(spacing: 8) {
                // A blood report: the drop is red.
                Image(systemName: "drop.fill").font(.system(size: 13)).foregroundStyle(NoopHTMLColor.red)
                Text(draft.state == .read ? "Your report is ready" : "Your report needs a look")
                    .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                Text("Review").font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.green)
            }
            .padding(.horizontal, NoopSpace.m).frame(minHeight: 40)
            .noopPopupGlass(Capsule())
        }
        .buttonStyle(NoopHTMLPressStyle())
        // Below the status bar and Dynamic Island: the shell runs edge to edge, so its top inset is added here.
        .padding(.top, Self.topInset + 6)
        .transition(.move(edge: .top).combined(with: .opacity))
        .task {
            try? await Task.sleep(for: .seconds(8))
            withAnimation(.smooth(duration: 0.3)) { shown = false }
        }
    }
}
