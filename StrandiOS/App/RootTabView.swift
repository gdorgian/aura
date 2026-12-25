#if os(iOS)
import SwiftUI

/// iOS-only bridge from the app lifecycle into the canonical HTML-derived shell.
/// macOS keeps its existing NavigationSplitView and never compiles StrandiOS/.
struct RootTabView: View {
    let homeScreenQuickActionsEnabled: Bool

    @Environment(NavRouter.self) private var router
    @EnvironmentObject private var homeScreenQuickActions: HomeScreenQuickActionSceneDelegate
    @Environment(Repository.self) private var repo
    @Environment(AppModel.self) private var model
    @Environment(LiftSessionController.self) private var liftSession
    /// Made once: `@State` builds its default every time this view is rebuilt, and each build would register
    /// the day-change observers again (six times at launch).
    @State private var navigation = NoopNavigation.app
    /// Held, not observed: the views that show the strap observe it themselves, so a new heart rate
    /// redraws them and not the whole app.
    @State private var liveGlance = NoopLiveGlance()
    @State private var resetInProgress = false
    @State private var resetError: String?

    @Bindable private var updates = NoopUpdateCenter.shared
    @State private var widgetHelp = false

    var body: some View {
        NoopVerifiedAppShell(navigation: navigation)
            .environment(\.noopNavigation, navigation)
            .environment(liveGlance)
            .sheet(item: $updates.presented) { choice in
                NoopReleaseSheet(release: choice.release) { updates.presented = nil }.noopSheet()
            }
            .sheet(isPresented: $widgetHelp) { NoopWidgetHelpSheet { widgetHelp = false }.noopSheet() }
            .onReceive(NotificationCenter.default.publisher(for: NoopNavigation.openRouteNotification)) { note in
                if let route = note.object as? NoopRoute { navigation.push(route) }
            }
            .onAppear {
                liveGlance.bind(to: model.live)
                CoachNotifier.retireSessionSuggestions()
                // The banner's Pause/Resume does what the live screen's button does: the recorder and the
                // shell's session clock move together.
                LiveSessionControl.togglePause = { [weak model, weak navigation] in
                    guard let model, model.workoutStart != nil else { return }
                    model.toggleWorkoutPause()
                    navigation?.toggleSessionPause(at: Date())
                }
                LiveSessionControl.adjustLiftRest = { [weak liftSession] seconds in liftSession?.adjustRest(by: seconds) }
                LiveSessionControl.skipLiftRest = { [weak liftSession] in liftSession?.skipRest() }
                LiveSessionControl.advanceLift = { [weak liftSession] in liftSession?.advance() }
                LiveSessionControl.toggleLiftPause = { [weak liftSession] in liftSession?.togglePause() }
                #if DEBUG
                // `--noop-start-session <sport>`: start a recorded session at launch, so the Live Activity's
                // controls can be checked on a simulator without walking the picker.
                let args = CommandLine.arguments
                if let flag = args.firstIndex(of: "--noop-start-session"), model.workoutStart == nil {
                    let sport = args.indices.contains(flag + 1) ? args[flag + 1] : "Running"
                    model.startWorkout(sport: sport)
                    navigation.beginSession(at: model.workoutStart ?? Date())
                }
                #endif
            }
            // Follow a planned route from the moment a session starts, whether or not its live screen is open,
            // and stop when it ends, however it ends.
            .onChange(of: model.workoutStart, initial: true) { _, _ in
                NoopRouteFollower.shared.attach(model: model)
            }
            .onChange(of: router.requestedDestination) { _, destination in
                guard let destination else { return }
                route(destination)
                router.requestedDestination = nil
            }
            .onChange(of: router.quickActionsRequested) { _, requested in
                guard requested else { return }
                navigation.plus()
                router.quickActionsRequested = false
            }
            // A medicine logged anywhere: its reminder has nothing left to say.
            .onChange(of: "\(navigation.journalRevision)|\(navigation.logRevision)") { _, _ in
                guard !NoopMedicinesStore.shared.items.isEmpty else { return }
                Task { await NoopMedicinesStore.shared.plan(repo: model.repo) }
            }
            // A period or symptom logged anywhere: the Cycle tile's day and phase follow at once.
            .onReceive(NotificationCenter.default.publisher(for: .noopCycleChanged)) { _ in
                Task { await model.refreshCycleStatus() }
            }
            .onReceive(NotificationCenter.default.publisher(for: .noopOpenCoachCheckIn)) { _ in
                navigation.openSvea(configured: model.coach.isConfigured)
            }
            .onReceive(NotificationCenter.default.publisher(for: .noopOpenWidgetLink)) { note in
                guard let url = note.object as? URL else { return }
                NotificationPresenter.shared.deliver(url)
            }
            .onReceive(NotificationCenter.default.publisher(for: NotificationPresenter.linkArrived)) { _ in
                consumePendingLinkIfPossible()
            }
            .onReceive(NotificationCenter.default.publisher(for: .noopDeleteAllLocalData)) { _ in
                guard !resetInProgress else { return }
                resetInProgress = true
                Task { @MainActor in
                    let succeeded = await NoopLocalReset.perform(model: model)
                    resetInProgress = false
                    if succeeded {
                        navigation.reset(to: .today)
                    } else {
                        resetError = String(localized: "Aura could not remove the complete local record. The remaining record is still visible; try again.")
                    }
                }
            }
            .onAppear {
                consumeHomeScreenActionIfPossible()
                consumePendingLinkIfPossible()
            }
            .onChange(of: homeScreenQuickActions.pendingAction) { _, _ in
                consumeHomeScreenActionIfPossible()
            }
            .onChange(of: homeScreenQuickActionsEnabled) { _, _ in
                consumeHomeScreenActionIfPossible()
                consumePendingLinkIfPossible()
            }
            .modifier(NoopScheduleInferenceOnRefresh())
            .overlay {
                if resetInProgress {
                    ZStack {
                        NoopHTMLColor.canvas.opacity(0.9).ignoresSafeArea()
                        VStack(spacing: 13) {
                            ProgressView().tint(NoopHTMLColor.blue)
                            Text("Deleting your local record…")
                                .font(NoopHTMLFont.sans(13, weight: .semibold))
                                .foregroundStyle(NoopHTMLColor.ink)
                        }
                    }
                    .zIndex(100)
                }
            }
            .alert("Couldn’t delete everything", isPresented: Binding(
                get: { resetError != nil },
                set: { if !$0 { resetError = nil } }
            )) {
                Button("Done") { resetError = nil }
            } message: {
                Text(resetError ?? "")
            }
    }

    private func route(_ destination: NavRouter.Destination) {
        switch destination {
        case .devices:
            navigation.push(.devices)
        case .insightsHub, .trends:
            navigation.reset(to: .trends)
        case .labBook:
            navigation.push(.labs)
        case .fusedRecord:
            navigation.openProfile()
        case .rhythm:
            navigation.push(.rhythm)
        case .activeWorkout:
            navigation.push(navigation.selectedWorkout == .intervals ? .intervals : .live)
        case .liveSession:
            navigation.reset(to: .fitness)
        case .breathe:
            navigation.push(.breathe)
        case .journal:
            navigation.push(.journal)
        case .dataSources:
            navigation.push(.data)
        case .sleep:
            navigation.reset(to: .rest)
        // Upstream 12.0's Alarms entry; Aura draws the alarm as Rest → Tonight → alarm.
        case .alarms:
            navigation.enter(.alarm, from: .tonight)
        // Upstream's coach route, raised by the Today launcher sheet and the scheduled-brief
        // notification. The Aura shell answers it the same way its own coach notifications do.
        case .coach:
            navigation.openSvea(configured: model.coach.isConfigured)
        }
    }

    /// Open the screen a widget stands for, on a clean stack under its tab, so Back goes where the
    /// screen's own chevron says. The live session only exists while one is recording; a stale Live
    /// Activity tap lands on Fitness instead of an empty recorder.
    /// Waits while onboarding or the terms are up: the link stays held and opens once they are done.
    private func consumePendingLinkIfPossible() {
        guard homeScreenQuickActionsEnabled, let url = NotificationPresenter.shared.takePendingLink(),
              let link = WidgetLink(url: url) else { return }
        openWidgetLink(link)
    }

    private func openWidgetLink(_ link: WidgetLink) {
        if link.route == WidgetLink.widgetHelp.route {
            widgetHelp = true
            return
        }
        if link.route == WidgetLink.addFood.route {
            navigation.opensFoodSheet = NoopFood.on
            navigation.addSheetPresented = true
            return
        }
        if link.route == "activity" {
            navigation.openSessionStart = link.item.flatMap(Int.init)
            return
        }
        // A notification opens what it names: the stacks to tick off, Svea's note, the
        // jet lag plan. Each over Today, in the one sheet the rest of Aura opens. The last two are asked for a turn
        // later, so a tap that launched Aura finds the shell listening.
        if link.route == "stacks" {
            navigation.reset(to: .today)
            navigation.stacksSheetPresented = true
            return
        }
        if link.route == "medicines" {
            navigation.reset(to: .today)
            navigation.medicinesSheetPresented = true
            return
        }
        if link.route == "svea-note" {
            navigation.reset(to: .today)
            if let note = SveaTodayNotes.shared.notes.first(where: { $0.page == link.item }) {
                DispatchQueue.main.async {
                    NotificationCenter.default.post(name: .noopOpenSveaNote, object: note,
                                                    userInfo: ["origin": String(localized: "Today")])
                }
            }
            return
        }
        if link.route == "jetlag" {
            navigation.reset(to: .today)
            DispatchQueue.main.async { NotificationCenter.default.post(name: .noopOpenJetLag, object: nil) }
            return
        }
        // A start link from the Train widget: the same one-session rule as every start button. A session
        // already running is opened instead.
        if link.route == "start-sport" || link.route == "start-routine", let item = link.item {
            if let running = NoopRunningSession.current(app: model, lift: liftSession, navigation: navigation) {
                running.go(navigation: navigation, lift: liftSession)
                return
            }
            navigation.reset(to: .fitness)
            if link.route == "start-sport" {
                _ = NoopCardioStarter.start(item, app: model, live: liftSession, navigation: navigation)
            } else {
                Task { _ = await NoopFitnessRoutineStarter.start(routineID: item, repo: repo, live: liftSession,
                                                                   app: model, navigation: navigation) }
            }
            return
        }
        // "I have an urge", from anywhere outside Aura: over the page that is open. `item` is the counter.
        if link.route == "sober-urge" {
            navigation.openSoberUrge(link.item, repo: repo)
            return
        }
        // Its banner: the same urge, where it was left.
        if link.route == "sober-urge-open" {
            navigation.resumeSoberUrge(link.item, repo: repo)
            return
        }
        guard let route = NoopRoute(rawValue: link.route) else { return }
        // The strap, the Fitbit and the old Progress stand on You, whatever parent an older widget or notice names.
        if NoopNavigation.onYou(route) != nil { navigation.openOnYou(route); return }
        if route == .sober { navigation.soberCounter = SoberReminders.arrive(link.item) }
        // A water widget or notice from before water tracking went off opens Aura where it was.
        if route == .hydration, !NoopHydration.on { return }
        // A link to the Cycle page while cycle tracking is off opens Aura where it was.
        if route == .cycle, !CycleLog.on { return }
        if route == .live, model.workoutStart == nil {
            navigation.reset(to: .fitness)
            return
        }
        // Water, Sleep or Sober picked as the fourth tab: their widgets open the tab itself, not a copy over Today or Nutrition.
        if route != .nutrition, route == NoopFourthTab.current.route {
            navigation.select(tab: .nutrition)
            return
        }
        guard let parentName = link.parent, let parent = NoopRoute(rawValue: parentName), parent != route else {
            navigation.reset(to: route)
            return
        }
        navigation.reset(to: parent)
        navigation.enter(route, from: parent)
    }

    private func consumeHomeScreenActionIfPossible() {
        guard homeScreenQuickActionsEnabled,
              let action = homeScreenQuickActions.pendingAction else { return }
        homeScreenQuickActions.consume(action)
        switch action {
        case .liveHeartRate:
            navigation.push(.heart)
        case .startWorkout:
            if let running = NoopRunningSession.current(app: model, lift: liftSession, navigation: navigation) {
                running.go(navigation: navigation, lift: liftSession)
            } else {
                navigation.reset(to: .fitness)
                _ = NoopCardioStarter.start(WorkoutCatalog.unnamedSession, app: model, live: liftSession, navigation: navigation)
            }
        case .logJournal:
            navigation.push(.journal)
        case .breathe:
            navigation.push(.breathe)
        }
    }
}

/// The schedule inference, checked again after each data refresh. A modifier of its own: reading the refresh
/// counter in the root's body re-ran that body on every refresh, which built the shell and its 25 stores again
/// only to throw them away.
private struct NoopScheduleInferenceOnRefresh: ViewModifier {
    @Environment(Repository.self) private var repo

    func body(content: Content) -> some View {
        content.task(id: repo.refreshSeq) { await NoopScheduleInference.applyIfReady(repo: repo) }
    }
}

extension NoopNavigation {
    /// The app's one navigation (the app has a single scene). Not private: the measurement paths
    /// (`NoopAutoScroll`) switch tabs and close sheets through it.
    static let app = NoopNavigation()
}
#endif
