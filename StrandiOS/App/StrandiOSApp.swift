#if os(iOS)
import SwiftUI
import StrandDesign
import UserNotifications
import UIKit
import Combine
import Biscuit

/// iOS entry point. Unlike the macOS app (which adds a `MenuBarExtra` scene), iOS uses a single
/// `WindowGroup`; the glanceable menu-bar role is filled by the Home/Lock-Screen widget instead.
///
/// The iOS shell is `RootTabView`, NOT the macOS `ContentView`. `ContentView` embeds
/// `RootView()` — the `NavigationSplitView` sidebar shell — and `RootView.swift` is excluded from the
/// iOS target in `project.yml` (the sidebar has no iPhone analogue), so `ContentView` cannot compile
/// on iOS. The first-run onboarding/pairing wizard, the Terms acknowledgment gate, and the post-update
/// "What's New" sheet that `ContentView` layers on are reproduced here as `iOSRootView`, wrapped around
/// `RootTabView` so the iOS app keeps the same gating without depending on the macOS-only shell.
@main
struct StrandiOSApp: App {
    /// UIKit bridge for Home Screen quick actions. SwiftUI keeps ownership of the scene and window.
    @UIApplicationDelegateAdaptor(HomeScreenQuickActionAppDelegate.self) private var appDelegate
    @State private var model: AppModel
    @State private var health: HealthKitBridge
    /// Shared cross-screen navigation hook (e.g. Live → Devices). The iOS shell (`RootTabView`)
    /// observes it and presents the Devices manager.
    @State private var router: NavRouter
    /// NOOP's live heart rate banner. Built in `init` and fed from there (`LiveActivityController.follow`), not from
    /// a view: a process iOS starts in the background need not build one.
    @State private var liveActivity: LiveActivityController
    /// The Lift Log session's own Live Activity. Separate from the live-HR one above: while a gym
    /// session is open this is the banner that matters (it carries the heart rate too), so the HR
    /// activity is suppressed rather than stacked beside it. Built in `init`, where the strap log it
    /// writes to exists.
    @State private var liftActivity: LiftLiveActivityController
    /// The live gym session. Owned HERE, at the app root, rather than by the screen that shows it:
    /// swiping the workout sheet away must not stop the clock, silence the strap or drop the
    /// double-tap handler. See `LiftSessionController`.
    @State private var liftSession: LiftSessionController
    /// The one import flow. The Shortcut import below runs through it, so "is an import running" has
    /// one answer everywhere.
    private let imports = NoopDataFlow.shared
    /// What the last Shortcut import did, shown once in an alert, then cleared.
    @State private var shortcutOutcome: NoopDataFlow.Phase?
    @Environment(\.scenePhase) private var scenePhase
    /// Chart data-colour style (Titanium / Classic throwback). Re-colours gauges + charts.
    @AppStorage(ChartStyle.storageKey) private var chartStyleRaw = ChartStyle.fallback.rawValue
    /// Chrome accent colour (mint / WHOOP blue / custom). Chrome only — never the data colour worlds.
    @AppStorage(AccentColor.storageKey) private var accentRaw = AccentColor.mint.rawValue
    @AppStorage(AccentColor.customHexKey) private var accentCustomHex = AccentColor.defaultCustomHex
    /// Effort's display scale is also embedded in the shared widget snapshot. Observe it here so a
    /// Settings change gets one accurate full rebuild instead of waiting for an unrelated repo refresh.
    @AppStorage(UnitPrefs.effortScaleKey) private var effortScaleRaw = EffortScale.hundred.rawValue
    /// kg vs lb for the Lift Log Live Activity's "8 x 30 kg" line — the app formats it, because the
    /// unit preference lives here and not in the widget extension.
    @AppStorage(UnitPrefs.systemKey) private var unitSystemRaw = UnitSystem.metric.rawValue

    init() {
        // `--noop-fake-zone Asia/Tokyo`, in every build (a phone check runs the Release build): the app runs in that
        // zone, so the travel card, the filled-in setup and the plan home can be checked without flying. It writes
        // real rows into the zone history.
        if let i = CommandLine.arguments.firstIndex(of: "--noop-fake-zone"), i + 1 < CommandLine.arguments.count,
           let zone = TimeZone(identifier: CommandLine.arguments[i + 1]) {
            NSTimeZone.default = zone
        }
        _ = AppLanguage.atLaunch   // snapshot the language choice before Settings can change it
        NoopSharedLanguage.publish(AppLanguage.atLaunch == .system ? nil : AppLanguage.atLaunch.rawValue)
        #if DEBUG
        // `--noop-pseudo-long`: every catalog string 40 % longer, to screenshot overflow in one pass.
        NoopPseudoLong.startIfAsked()
        #endif
        // The redesign fonts are owned by StrandDesign's resource bundle. Register them before any
        // SwiftUI text resolves a face; the widget repeats this in its own process.
        NoopSpecType.registerFonts()
        // Units follow the iPhone's region until the wearer picks (registered, never written).
        NoopDefaults.register()
        // The old tips' seen state moves into the guides' list once, and their store goes (11 Dec 2026).
        NoopGuideCenter.moveOldTips()
        // Apple's daily hang, CPU and energy reports, kept on the phone for reading back.
        NoopMetricReports.shared.start()
        #if DEBUG
        // Alternate icons are frozen exports of the same native orb drawings used by Breathe and
        // Svea. The explicit launch flag keeps asset generation out of ordinary app launches.
        NoopAppIconAssetExporter.exportIfRequested()
        #endif

        // One-time migration off the retired card/button/both Coach-entry picker onto the three
        // independent entry toggles (banner/header-icon/floating-button). No-op after the first launch
        // that has them. Must run before any Today/RootTabView reads its @AppStorage default.
        CoachEntryPrefs.migrateIfNeeded()
        // Retire the pre-Aura iPhone daily-brief scheduler before any coach instance or new Svea
        // background task starts. A saved old toggle must not cause a provider request while the
        // new proactive control is Never or Voice Off. macOS keeps its existing scheduler.
        CoachBriefScheduler.retireIOSScheduleIfNeeded()

        // Install the wearer's awake window before ANYTHING stages a night: the daytime false-sleep
        // guard (#90) and the cold-start midsleep anchor (#547) both derive from it, and a pass that
        // ran under the default schedule would have to be re-analysed to correct itself.
        SleepSchedulePrefs.apply()
        // #1008: pin the pre-change Overnight-only default for existing installs before
        // anything reads it. Idempotent; a no-op on fresh installs and after the first launch.
        PuffinExperiment.migrateContinuousHrvOvernightDefault()
        NoopLayerLog.startIfAsked()
        NoopAutoScroll.startIfAsked()
        // Debug-only canary: trips if the App Group entitlement is missing on this target before any
        // silent no-op (PendingIntents, WidgetSnapshot.publish, Live Activity) can mask the issue as
        // "the widget doesn't show anything yet." No-op in Release.
        WidgetSnapshot.assertGroupProvisioned()
        // #510: register the scheduled debug auto-export's BGTask handler BEFORE launch finishes — iOS
        // only delivers a background task whose identifier was registered at launch AND listed in the
        // target's BGTaskSchedulerPermittedIdentifiers (project.yml). Without this the overnight drop
        // never fires; the macOS timer, foreground catch-up, and "Run now" already work without it.
        ScheduledDebugExport.register()
        SveaProactiveBackgroundTask.register()
        ModelWatchBackgroundTask.register()
        UpdateCheckBackgroundTask.register()
        // Foreground presentation: without a delegate, iOS suppresses a notification's banner while the app
        // is open, so a user testing the wind-down reminder with NOOP foregrounded sees nothing. Register
        // before the first scene so any early-fired notification is presented.
        UNUserNotificationCenter.current().delegate = NotificationPresenter.shared
        // Register the check-in's action buttons before any notification can arrive — a category a
        // notification names but nobody registered simply shows no buttons, silently.
        CoachCheckIn.registerCategory()
        // K5: tapping a scheduled morning-brief notification routes to Coach via the shared NavRouter.
        let router = NavRouter()
        _router = State(initialValue: router)
        NotificationPresenter.shared.onCoachBriefTapped = { [weak router] in router?.openCoach() }
        NoopAutoScroll.launchMark("model-start")
        let model = AppModel()
        NoopAutoScroll.launchMark("model-built")
        SveaProactiveBackgroundTask.attach(coach: model.coach)
        ModelWatchBackgroundTask.attach(coach: model.coach)
        _model = State(initialValue: model)
        // Settings → "Keep screen on while syncing". Wired once here, not as another modifier on `body`.
        SyncKeepAwake.shared.attach(to: model.live)
        // The strap-sync Live Activity (Lock Screen + Dynamic Island). Same placement, same reason — and
        // it must also run in a process the Sync Strap shortcut launched with no scene.
        SyncLiveActivityController.shared.attach(to: model.live)
        // Sleep settings no longer offer the HRV window, the V2 switch or motion-aware wake (3 Nov 2026):
        // a choice made before stays invisible, so it goes back once to what every new install reads.
        if !UserDefaults.standard.bool(forKey: "noop.sleepChoicesRetired") {
            for key in [UnitPrefs.hrvWindowKey, PuffinExperiment.experimentalSleepV2Key, PuffinExperiment.motionAwareWakeKey] {
                UserDefaults.standard.removeObject(forKey: key)
            }
            UserDefaults.standard.set(true, forKey: "noop.sleepChoicesRetired")
        }
        // The Test Centre screen is gone: drop the `testcentre.*` settings older builds wrote, once.
        if !UserDefaults.standard.bool(forKey: "noop.testCentreRetired") {
            for key in UserDefaults.standard.dictionaryRepresentation().keys where key.hasPrefix("testcentre.") {
                UserDefaults.standard.removeObject(forKey: key)
            }
            UserDefaults.standard.set(true, forKey: "noop.testCentreRetired")
        }
        PhoneActivity.start()
        // The 12.1.4 sleep comparison is over: drop its planned "send a sleep report" notice.
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["noop.report.ask"])
        PhoneActivity.onLongLockEnded = { [weak model] in
            guard let model, model.repo.days.last(where: { $0.day == Repository.localDayKey(Date()) })?.recovery == nil else { return }
            model.live.append(log: AppModel.stamped("Awake: first unlock after a long lock, syncing last night"))
            PhoneActivity.nightWanted = true
            model.ble.requestSync(.foreground)
        }
        LiveSessionControl.syncStrap = { _ = await AppModel.startStrapSyncFromShortcut() }
        DrinkLoggingHook.install()
        StacksLoggingHook.install()
        TallyLoggingHook.install()
        // Siri learns the names in "Log <something> in Aura" only when told; without this no item of the log is heard.
        NOOPShortcuts.updateAppShortcutParameters()
        LiveSessionControl.toggleLiveHeartRate = {
            for _ in 0..<8 where LiveActivityController.current == nil {
                try? await Task.sleep(for: .seconds(1))
            }
            _ = await LiveActivityController.current?.applyFromShortcut(.toggle)
        }
        NotificationCenter.default.addObserver(forName: UIApplication.willTerminateNotification, object: nil, queue: .main) { [weak model] _ in
            MainActor.assumeIsolated {
                // A live workout saves its snapshot every 30 s; quitting saves the latest seconds too.
                model?.persistActiveWorkout()
                // A Fitbit with no strap records whether Aura is open or not, so its wearer needs no reminder.
                SyncReminder.armClosedNotice(enabled: (model?.behavior.syncReminder ?? false)
                                             && !NoopStraps.fitbitOnly(model?.deviceRegistry?.devices ?? []))
                StrapLogLines.finishWriting()
            }
        }
        // iOS's own daily report of NOOP's CPU, memory, disk writes, hangs and exits, and its crash/hang reports,
        // one strap-log line each. `NoopMetricReports` listens from launch; lines it had before now are written here.
        MetricKitLog.shared.attach(to: model.live)
        // The buzz and the strap-gesture claim are injected, so the controller itself knows nothing
        // about BLE and stays testable.
        let liftSession = LiftSessionController(
            buzz: { [weak model] loops in
                // The Fitbit's pulse is planned ahead, below.
                model?.buzz(loops: loops, gate: HapticPrefs.workout, fitbit: false)
            },
            planBuzz: { at in
                let on = at != nil && HapticPrefs.enabled(HapticPrefs.workout) && FitbitAlarm.buzzes(strapBuzzes: false)
                FitbitAirLink.shared.plan(.lift, at: on ? [at].compactMap { $0 } : [])
                FitbitLiveLink.shared.need(.lift, on)
            },
            setStrapHandler: { [weak model] handler in
                model?.strapDoubleTapOverride = handler
            },
            log: { [weak model] line in
                model?.live.append(log: AppModel.stamped(line))
            },
            speak: { [weak model] text, english in
                model?.voiceCues.speak(text, english: english)
            })
        // Timed sets count down and buzz from the start, before the live screen adds the lifter's own exercises.
        liftSession.holdLength = { line, slot in NoopLiftHold.seconds(line, slot) }
        _liftSession = State(initialValue: liftSession)
        let liftActivity = LiftLiveActivityController(log: { [weak model] line in
            model?.live.append(log: AppModel.stamped(line))
        })
        _liftActivity = State(initialValue: liftActivity)
        // The live heart rate banner makes room only for the Lift Log banner actually on screen, which carries the
        // heart rate itself — not for a sync (`LiveHRBannerLifecycle`).
        let liveActivity = LiveActivityController()
        liveActivity.follow(model, standsAside: { [weak liftActivity] in liftActivity?.isShowing == true },
                            lifting: { [weak liftSession] in liftSession?.engine != nil })
        _liveActivity = State(initialValue: liveActivity)
        // Aura's timer: a timer set before a relaunch still ends with a buzz, and shows in the banner.
        AuraTimer.shared.attach(model)
        NoopMedicinesStore.shared.attach(model)
        FindingLog.shared.attach(model.repo)
        FastLiveActivityController.shared.attach(model)
        LiveSessionControl.startFast = { await FastLiveActivityController.shared.startFromIntent() }
        LiveSessionControl.endFast = { await FastLiveActivityController.shared.endFromIntent() }
        LiveSessionControl.toggleFast = { await FastLiveActivityController.shared.toggleFromIntent() }
        // Held until the shell can open it (`NotificationPresenter`), so a button that launches Aura still gets there.
        LiveSessionControl.openUrge = { id in
            NotificationPresenter.shared.deliver((id.map { WidgetLink.soberUrge(open: $0) } ?? .soberUrge).url)
        }
        LiveSessionControl.passUrge = { [weak model] id in
            guard let repo = model?.repo else { return }
            await SoberUrgeActivity.shared.pass(id, repo: repo)
        }
        LiveSessionControl.addTimer = { seconds in
            AuraTimer.shared.add(seconds: seconds)
            LiveActivityController.current?.pushNow()
        }
        LiveSessionControl.stopTimer = {
            AuraTimer.shared.clear()
            LiveActivityController.current?.pushNow()
        }
        // The banner's Pause/Resume reaches the recorder even before a screen is built (the shell adds its
        // own clock to this once it appears).
        LiveSessionControl.togglePause = { [weak model] in model?.toggleWorkoutPause() }
        // A gym session keeps ONE banner on the Lock Screen, its own — as the live-HR banner already
        // stands aside for it. A sync started in the foreground mid-session starts no sync banner.
        // Held back only for a gym banner that will actually show: with its switch off, a session leaves the
        // Lock Screen to the sync, rather than to nothing.
        SyncLiveActivityController.shared.holdsBackNewBanner = { [weak liftSession] in
            liftSession?.isActive == true && UnitPrefs.liftLiveActivityEnabled()
        }
        // Before any view or publisher exists: the first push to the Lock Screen banner must find the
        // session already running, or it ends the banner iOS kept alive across the restart.
        liftSession.resumeSaved()
        // #1538: a strap offload completes while the app is BACKGROUNDED — it stays alive as a
        // bluetooth-central to receive it — and the re-score it triggers took nearly eight minutes on the
        // reporter's install, far longer than that wake survives. The pass is all-or-nothing, so being
        // suspended lost every scored night AND left the watermark unadvanced, which made the next offload
        // start the same doomed pass again. This processing task is where that work is escalated to; it is
        // the long, deferrable kind rather than the metered refresh kind the two schedulers above use.
        // Registered before launch finishes and permitted in project.yml, or iOS never delivers it.
        RescoreBackgroundScheduler.register(perform: { [weak model] in
            await model?.runDeferredRescoreIfOwed()
        }, onExpire: { [weak model] in
            model?.live.append(log: "re-score: background processing time expired before the pass finished (#1538)")
        })
        // #2556: its own wake, because every existing one is conditional on something the missing strap
        // makes false. Registered unconditionally and re-armed from inside its own handler.
        StaleBatteryBackgroundScheduler.register(enabled: { [weak model] in model?.behavior.batteryAlerts ?? false },
                                                 perform: { [weak model] in
            await model?.checkStrapNotSeen()
        })
        StaleBatteryBackgroundScheduler.sync(enabled: model.behavior.batteryAlerts)
        // The streak warning's own wake: re-reads the record before 20:00 and re-plans, so a session that
        // landed while the app was away takes the warning back. Armed by `AuraNotices` only while at risk.
        StreakCheckBackgroundScheduler.register(perform: { [weak model] in
            guard let model else { return }
            await model.repo.refresh()
            // The streak warning is about wear: count today's again before deciding.
            await WearDays.shared.make(repo: model.repo, syncedThrough: model.live.lastSyncedAt.map(Date.init(timeIntervalSince1970:)),
                                       backfilling: model.live.backfilling)
            await AuraNotices.refresh(repo: model.repo)
        })
        NoopUpdateDownloads.shared.attach()
        // Exercise videos and the log reader: a transfer still running reports to this launch.
        AuraDownloadSession.shared.attach()
        let bridge = HealthKitBridge(
            repo: model.repo,
            appleDeviceId: model.appleDeviceId,
            noopDeviceId: model.deviceId
        )
        _health = State(initialValue: bridge)
        // Register a separate, always-on-while-authorized refresh task for Apple Health write-back.
        // The operation is write-only and bounded to the bridge's recent window; fresh BLE offloads still
        // use the immediate hook below. BGTaskScheduler chooses the actual wake time.
        HealthWritebackBackgroundScheduler.register { [weak bridge, weak model] in
            guard let bridge else { return false }
            // The Fitbit first, so the write below carries what it brought. The scoring comes last: iOS may stop it.
            var fitbitNews = false
            if let model, GoogleHealthLink.shared.readsAlone {
                fitbitNews = await GoogleHealthLink.shared.sync(repo: model.repo)
                if fitbitNews { await model.repo.refresh(changedSince: Date().addingTimeInterval(-16 * 86_400)) }
            }
            let succeeded = await bridge.writeBackAfterNewData()
            // A person can revoke every write type in Settings while NOOP is closed. Stop requesting
            // wakes once the cold-launched bridge can no longer resume a prior share grant.
            HealthWritebackBackgroundScheduler.updateSchedule(isAuthorized: bridge.auth == .authorized)
            if fitbitNews { await model?.scoreAfterFitbitRead() }
            return succeeded
        }
        // #1021 + #1432: publish to Apple Health when an offload lands, not only on foreground entry —
        // the scenePhase pass below starts the offload and wrote to Health in parallel with it, so a night
        // synced on open only reached Health at the next launch. The Shortcuts drop files ride the SAME
        // hook rather than the scenePhase .background transition alone: this app runs with
        // bluetooth-central, so the process stays alive collecting while backgrounded, and without this the
        // files went stale for as long as the wearer went without opening the app. Weak so the scene owns
        // the bridge's lifetime; the bridge no-ops unless Health was authorized, and both Shortcuts writers
        // are gated on their own opt-in.
        model.healthWriteBack = { [weak bridge, weak model] in
            _ = await bridge?.writeBackAfterNewData()
            if let repo = model?.repo {
                await ShortcutHealthExport.writeIfEnabled(repo: repo)
                await ShortcutSessionExport.writeIfEnabled(repo: repo)
            }
        }
    }

    /// The Shortcut-import alert's presentation binding, hoisted OUT of the `.alert` chain.
    ///
    /// An inline `Binding(get:set:)` is two untyped closures the solver must infer in place, on a
    /// modifier chain that had already blown the type-check budget. Declaring it as a `Binding<Bool>`
    /// property replaces all of that with one known type. Hoisting the message alone was not enough —
    /// the build failed again at the same modifier, which is why this one is here too.
    private var healthImportAlertPresented: Binding<Bool> {
        // Read here, while the body runs, so an import arriving redraws it; the getter alone runs later.
        let pending = imports.pendingShortcut != nil
        return Binding(
            get: { pending },
            set: { showing in
                if !showing { imports.cancelShortcut() }
            }
        )
    }

    /// The Shortcut-import alert's buttons, hoisted for the same reason as the binding above.
    @ViewBuilder
    private var healthImportAlertButtons: some View {
        Button("Import") {
            Task {
                let outcome = await imports.confirmShortcut(model: model)
                imports.finishFlow()
                shortcutOutcome = outcome
            }
        }
        Button("Cancel", role: .cancel) { imports.cancelShortcut() }
    }

    /// The Shortcut-import alert's message, hoisted OUT of the `.alert` chain.
    ///
    /// Not a style preference. This closure — an `if let` around two interpolated `Text`s — sits on a
    /// modifier chain that grew past the Swift type-checker's budget, and the build failed with
    /// "unable to type-check this expression in reasonable time" pointing at `} message: {`. The
    /// expression did not change; the chain around it did. Hoisting a sub-expression into its own
    /// declaration gives the solver a fixed type to work from instead of one more unknown in a chain
    /// it is already struggling with.
    @ViewBuilder
    private var healthImportAlertMessage: some View {
        if let pending = imports.pendingShortcut {
            Text("A Shortcut wants to add \(pending.daysCount) days and \(pending.workoutsCount) workouts to the Apple Health import source.")
        } else {
            Text("A Shortcut wants to add data to the Apple Health import source.")
        }
    }

    /// The Shortcut result alert, hoisted out of the modifier chain for the type-check reason above.
    private var shortcutOutcomePresented: Binding<Bool> {
        Binding(
            get: { shortcutOutcome != nil },
            set: { showing in if !showing { shortcutOutcome = nil } }
        )
    }

    private var shortcutOutcomeTitle: String {
        if case .rejected = shortcutOutcome { return String(localized: "Couldn't import") }
        return String(localized: "Imported")
    }

    @ViewBuilder
    private var shortcutOutcomeMessage: some View {
        switch shortcutOutcome {
        case .imported(let written):
            let days = written.summary.countsByCategory["days"] ?? 0
            let workouts = written.summary.countsByCategory["workouts"] ?? 0
            if days + workouts == 0 {
                Text("Nothing new to add.")
            } else {
                Text("Added \(days) days and \(workouts) workouts from Apple Health.")
            }
        case .rejected(let refused):
            Text(refused.reason)
        case .idle, .reading, .none:
            EmptyView()
        }
    }

    var body: some Scene {
        WindowGroup {
            iOSRootView()
                .modifier(StoreRecoveryNotice())
                .environment(model)
                .environmentObject(model.ble)   // #334: Today pull-to-sync reads BLEManager (no HR churn)
                .environment(model.live)
                .environment(model.repo)
                .environment(model.profile)
                .environment(model.behavior)
                .environment(model.intelligence)
                .environment(model.coach)
                .onChange(of: scenePhase, initial: true) { _, phase in
                    SoberLock.shared.scene(phase)
                    if phase == .active { SoberUrgeActivity.shared.arrive() }
                    if phase == .active { AppIconRecord.atLaunch() }
                    if phase == .active { NoopPlanStore.shared.roll() }
                    // The Fitbit's live heart rate: while Aura is open, or a workout is recording behind the lock.
                    FitbitLiveLink.shared.attach(live: model.live)
                    if phase == .active { FitbitLiveLink.shared.need(.open, true) }
                    if phase == .background {
                        FitbitLiveLink.shared.need(.workout, model.activeWorkout != nil)
                        FitbitLiveLink.shared.need(.open, false)
                    }
                    // iOS may kill Aura in the background: save a live workout's latest seconds first.
                    if phase == .background { model.persistActiveWorkout() }
                    // The Fitbit alarm stays awake on the Fitbit's heart rate in the background (step 8b).
                    if phase == .active || phase == .background { FitbitAlarm.shared.scene(active: phase == .active) }
                    // Opens for the coffee asks (50th, 250th, 500th), and the thank-you after a purchase.
                    if phase == .active { NoopSupportPrompt.shared.noteActive() }
                    if phase == .background { NoopSupportPrompt.shared.noteBackground() }
                    if phase == .active {
                        Task { await model.coach.checkForNewModels() }
                        Task { await NoopProfileWeight.sync(repo: model.repo, profile: model.profile) }
                        Task { await NoopProfileWeight.writeToHealth(repo: model.repo, health: health, profile: model.profile) }
                        Task { await health.syncIntake(repo: model.repo) }
                        // The phone's zone into the history, at start and on every return (jet lag, 12 Dec 2026).
                        Task { await NoopJetLagModel.shared.noteZone(repo: model.repo) }
                    }
                    // A new build is looked for on every return to the app (six-hour gate), and the next
                    // background look is booked whenever the app leaves the screen.
                    if phase == .active { UpdateCheckBackgroundTask.lookIfDue() }
                    if phase == .background { UpdateCheckBackgroundTask.schedule() }
                    // Opening the app in the evening is the one moment iOS lets the streak countdown start.
                    if phase == .active {
                        AuraNotices.updateStreakActivity()
                        SoberReminders.opened(repo: model.repo)
                        // The same moment is the only one that can start the water glass on the Lock Screen.
                        // A new day's high first: it moves the goal the glass is drawn against.
                        Task {
                            if await DayWeather.refresh() { model.repo.noteHydrationChanged() }
                            await WaterReminders.plan(repo: model.repo, sex: model.profile.sex)
                        }
                        #if DEBUG
                        StreakLiveActivityController.shared.previewIfRequested()
                        #endif
                    }
                }
                .environment(health)
                .environment(router)
                .environment(UpdateStore.shared)
                .environment(liftSession)
                // v5 L3: the shared stress check-in nudge surface, so the Breathe screen's passive
                // card observes the SAME instance the central detector (AppModel.evaluateStress) posts to.
                .environment(\.stressNudgeCenter, model.stressNudgeCenter)
                // The canonical HTML is a fixed dark interface. Words follow the language iOS picked for the
                // bundle; dates and numbers follow the device region.
                .preferredColorScheme(.dark)
                .environment(\.locale, AppLanguage.activeLocale)
                .chartStyle(chartStyleRaw)
                // "Newest wins": after a Health sync, a weigh-in saved elsewhere, and on
                // each return to the app, the profile weight becomes the newest reading from any source.
                .onReceive(health.latestImportedWeightKgChanges) { _ in
                    Task { await NoopProfileWeight.sync(repo: model.repo, profile: model.profile) }
                }
                // iOS changed the phone's time zone (travel, or by hand): noticed at once while Aura runs.
                .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange).receive(on: DispatchQueue.main)) { _ in
                    Task { await NoopJetLagModel.shared.noteZone(repo: model.repo) }
                }
                // The reverse direction: each weigh-in made in Aura goes to Health at its own time. The profile
                // weight itself is not written: it can come from Health or Hevy.
                .onReceive(NotificationCenter.default.publisher(for: .noopWeightRecorded)) { note in
                    // A weigh-in from any screen teaches the weigh-in card's habit, when it is today's.
                    if note.isWeighInToday() { NoopHabitClock.acted(NoopWeighInReminder.card) }
                    Task { await NoopProfileWeight.sync(repo: model.repo, profile: model.profile) }
                    Task { await NoopProfileWeight.writeToHealth(repo: model.repo, health: health, profile: model.profile) }
                }
                .modifier(NoopFoodHealthSync(health: health, repo: model.repo))
                .modifier(SoberReplanning(repo: model.repo))
                .task { await NoopScaleData.rebuildPublishedWhenQuiet(repo: model.repo, profile: model.profile) }
                .noopAccent(accentRaw, customHex: accentCustomHex)
                // Text follows the iPhone's Text Size one step past standard and no further (28 Oct
                // 2026). Following it all the way (23 Oct) made larger settings wrap and crowd the
                // 402 × 874 layout; the single fixed size that replaced it gave readers who need a little more
                // nothing. Hero figures of 34 pt and up stay fixed,
                // and a line that still does not fit shrinks a little before it truncates.
                .dynamicTypeSize(.large ... .xLarge)
                .minimumScaleFactor(0.8)
                // `hr` is the value being written: this runs in willSet, when `live.heartRate` still holds the old one.
                .onReceive(model.live.heartRateChanges) { hr in
                    // The gym banner's own cheap path: no presentation is built here, and a heart rate moves
                    // the banner only when `LiftBannerPushPolicy` says it is worth a push. Everything else
                    // about the session pushes through `pushLiftActivity` below, carrying the current number.
                    liftActivity.updateHeartRate(model.live.connected || FitbitLiveLink.shared.streaming ? (model.bpm ?? hr) : nil)
                }
                // The gym session's own banner follows each change to the session once it has landed —
                // a stage, typed numbers, a rest's end — and the heart rate above; the controller decides
                // what is worth pushing, and the banner's clocks tick on their own. A strap step is pushed
                // at once, with its light-up alert, below.
                .onReceive(liftSession.changesSettled) { _ in pushLiftActivity() }
                // A workout that ends with the phone locked lets the Fitbit go.
                .onReceive(model.activeWorkoutPublisher.map { $0 == nil }.removeDuplicates()) { ended in
                    if ended { FitbitLiveLink.shared.need(.workout, false) }
                }
                // The banner's own rest buttons push straight away (`LiveSessionControl.pushLiftBanner`).
                .onAppear { LiveSessionControl.pushLiftBanner = { pushLiftActivity() } }
                // A strap double-tap lights the Lock Screen on the step it took.
                .onReceive(liftSession.strapStepTaken) { _ in pushLiftActivity(alert: true) }
                // #911/#759: republish the Home/Lock-Screen widget whenever the dashboard caches actually
                // change mid-session. The only other publish site is the scenePhase .active handler, so
                // during a long foreground session the widget froze at the last-foreground snapshot while
                // Today and the Live Activity kept updating. `refreshSeq` is diff-guarded (Repository.refresh
                // skips the bump when the merged caches are byte-identical) and refresh() assigns every cache
                // BEFORE bumping the seq, so this publish always reads fresh data. `dropFirst()` skips the
                // publisher's attach-time replay of the current value; the .active publish already covers
                // launch. BUDGET: this app runs with bluetooth-central, so the process is NOT suspended in
                // the background, and the 15-minute analyze tick + backfill-completion refreshes bump the
                // seq back there too, where WidgetKit reloads DO count against the daily budget. Hence the
                // foreground gate: publish only while .active (foreground-initiated reloads are budget
                // exempt); a background bump is covered by the widget's own 15-minute timeline policy and
                // by the .active republish on return.
                .onReceive(model.repo.refreshSeqPublisher.dropFirst()) { _ in
                    guard scenePhase == .active else { return }
                    Task { await WidgetSnapshot.publish(from: model) }
                }
                // A lift, a manual session or a routine saved outside the repository's refresh diff still
                // changes what the Workouts and Consistency widgets draw.
                // The first publish at launch can run before the store has loaded, and an empty store never
                // bumps `refreshSeq`, so the panels are published once more the moment it is ready.
                .onReceive(model.repo.loadedPublisher.removeDuplicates().filter { $0 }) { _ in
                    Task { await WidgetPanelsPublisher.publish(from: model, force: true) }
                }
                .onReceive(NotificationCenter.default.publisher(for: NoopFitnessModel.changed)) { _ in
                    Task { await WidgetPanelsPublisher.publish(from: model, force: true) }
                }
                // A food logged or a goal changed moves the Food widget's figure.
                .onReceive(NotificationCenter.default.publisher(for: FoodLog.didChange)) { _ in
                    Task { await WidgetPanelsPublisher.publish(from: model, force: true) }
                }
                // A drink logged, edited or removed moves the Water widget's figure, re-plans water reminders and
                // re-reads the water streak and quest.
                .onReceive(model.repo.hydrationSeqPublisher.removeDuplicates().dropFirst()) { _ in
                    Task {
                        await WidgetPanelsPublisher.publish(from: model, force: true)
                        await WaterReminders.plan(repo: model.repo, sex: model.profile.sex)
                        await NoopGoalsStore.shared.refreshWater(repo: model.repo)
                    }
                }
                // #114: strap battery % and connection are LIVE (model.live), not repo-cache, so they never
                // bump refreshSeq — the widget's battery would otherwise never move while the app is open
                // (the "battery not updating" report). Republish on those too, foreground-gated. Both are
                // low-frequency (battery ~every 8 min; connection flips are rare), so no throttle is needed
                // and foreground-initiated reloads are budget-exempt. dropFirst() skips the attach replay.
                .onReceive(model.live.batteryPctChanges.dropFirst()) { _ in
                    guard scenePhase == .active else { return }
                    Task { await WidgetSnapshot.publishLive(from: model) }
                }
                .onReceive(model.live.connectedChanges.dropFirst()) { _ in
                    guard scenePhase == .active else { return }
                    Task { await WidgetSnapshot.publishLive(from: model) }
                }
                // #114 (follow-up): `WidgetSnapshot.bpm` reads `model.bpm` (WidgetPublish.swift), the
                // smoothed live HR — same LIVE-not-repo-cache category as battery/connected above, so it
                // has the same gap: nothing bumped `refreshSeq` while a heart-rate stream was live, so the
                // widget's HR froze at the last foreground snapshot for the rest of the session. UNLIKE
                // battery/connection, HR is HIGH-frequency (the smoothed median moves every few seconds
                // under activity), so — unlike the ungated hooks above — this one is throttled through
                // `HRPublishThrottle` (60 s, mirroring Android's PushGate HR cadence). `publishLive` then
                // updates the saved live fields without re-reading the full Rest series, while the throttle
                // still bounds the App-Group writes + WidgetKit timeline reloads.
                .onReceive(model.bpmUpdates.dropFirst()) { _ in
                    guard scenePhase == .active else { return }
                    guard WidgetSnapshot.HRPublishThrottle.admit() else { return }
                    Task { await WidgetSnapshot.publishLive(from: model) }
                }
                .onChange(of: effortScaleRaw) { _, _ in
                    guard scenePhase == .active else { return }
                    Task { await WidgetSnapshot.publish(from: model) }
                }
                // Apple Health is explicitly opt-in. Once any write type is authorized, keep one
                // best-effort BGAppRefresh request armed; revoking all write access cancels it.
                .onChange(of: health.auth) { _, auth in
                    HealthWritebackBackgroundScheduler.updateSchedule(isAuthorized: auth == .authorized)
                }
                // #581: the `noop://import-health` deep link the iOS Shortcut opens after building the
                // HealthKit-free payload. Filter on the host so other future schemes don't trip the
                // importer; macOS never registers the scheme so this stays iOS-only.
                .onOpenURL { url in
                    if url.isFileURL {
                        // "Open in Aura" from Files, Mail or another app: read it where every import lives.
                        imports.openShared(url, model: model)
                        NotificationPresenter.shared.deliver(UNMutableNotificationContent.link(route: NoopRoute.importHistory.rawValue,
                                                                                               parent: NoopRoute.settingsData.rawValue))
                    } else if url.host == "import-health" {
                        shortcutOutcome = imports.stageShortcut(url)
                    } else if url.host == WidgetLink.host {
                        // A widget or Live Activity tap: the shell owns navigation, so hand it the link.
                        NotificationPresenter.shared.deliver(url)
                    }
                }
                .alert("Import Apple Health data?", isPresented: healthImportAlertPresented) {
                    healthImportAlertButtons
                } message: {
                    healthImportAlertMessage
                }
                .alert(shortcutOutcomeTitle, isPresented: shortcutOutcomePresented) {
                    Button("OK", role: .cancel) { shortcutOutcome = nil }
                } message: {
                    shortcutOutcomeMessage
                }
                // A HealthKit workout session runs beside each live session, so Fitness Focus follows it.
                .task { WorkoutFocusSession.shared.attach(model: model, lift: liftSession, store: health.store) }
        }
        // HealthKit authorization is intentionally NOT requested on launch. The system permission
        // dialog without prior in-app rationale violates Apple HIG / App Review guidance — the user
        // sees the prompt before any context. It is requested from an explicit user action instead:
        // the "Enable Apple Health" affordance in AppleHealthView (More → Data → Apple Health).
        // Below, `refreshAuthIfPreviouslyGranted` re-primes `auth` for users who already granted
        // access (it only reads write/share status, never prompts) so background syncs resume; and
        // HealthKitBridge.sync guards on `auth == .authorized`, so the scenePhase trigger stays a
        // safe no-op until the user opts in.
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active {
                PhoneActivity.recordOpen()
                // Before the pending intents: a question asked through Siri belongs in today's chat.
                model.coach.openTodaysChatIfNewDay()
                model.drainPendingIntents(router: router)
                // iOS starts a Lift Log banner only for an app on screen, so a banner lost while NOOP was in
                // the background comes back now, whether or not the strap is sending anything.
                pushLiftActivity()
                // Only the foreground may start the live heart rate banner: offer it now.
                liveActivity.appBecameActive()
                AuraTimer.shared.reconcile()
                // End a "Connecting…" sync island whose sync never came, rather than leave it greyed.
                SyncLiveActivityController.shared.reconcile(live: model.live)
                // Noop is running again: a reminder already shown describes a gap that is over, and the next
                // one is three hours away unless a sync moves it further.
                SyncReminder.clearDelivered()
                model.rearmSyncReminder()
                // Re-arm the strap's smart alarm on foreground: the firmware alarm is a single instant
                // and iOS can't re-arm it while suspended, so it would otherwise fire once and stop.
                model.applySmartAlarm()
                // #267: pull a reasonably fresh sync on open rather than waiting for the 900s periodic
                // timer or an incidental reconnect. Floored at 90s and never clock/empty-streak-suppressed
                // (BackfillPolicy.shouldRun's .foreground case), so this is a safe no-op on rapid re-opens.
                // A beat after the first screen has drawn, so opening the app never competes with a sync.
                Task {
                    try? await Task.sleep(for: .seconds(2))
                    if scenePhase == .active { model.ble.requestSync(.foreground) }
                }
                // Re-learn the wake-time-tracking check-in from fresh sleep on foreground. No-op unless
                // the check-in is on and set to .afterWake; keeps the repeating trigger in step with the
                // user's actual wake time rather than a clock time that drifts out of sync.
                Task { await CoachCheckIn.refreshDynamicScheduleIfNeeded(repo: model.repo) }
                // #1538: settle a re-score an earlier background attempt could not finish, rather than
                // waiting on the 15-minute idle tick now that there is a foreground with no suspension
                // deadline. A no-op unless one is genuinely outstanding.
                //
                // Its OWN task, deliberately. This pass is minutes long on the installs that need it —
                // that is the whole reason it was deferred — and the sequential block below owns Health
                // sync and the widget snapshot. Awaiting it there would leave the widget
                // showing stale numbers for the entire re-score every time the app is
                // opened, which is a worse regression than the bug being fixed. `analyzeRecent`
                // serialises itself, so overlapping with the sync this foreground also kicks off is safe.
                //
                // With a strap connected it waits for the sync this open requests (above): the pass after
                // that offload scores the new minutes and settles the debt in one go. Run first, it scored
                // stale inputs on a cold cache and a second pass then scored the offload (phone profile,
                // 5 Nov 2026: 3.8 s + 1.5 s CPU on every open). Without a strap it runs after a 3 s beat.
                Task {
                    try? await Task.sleep(for: .seconds(3))
                    var waited = 3
                    while waited < 25, model.live.connected, RescoreBackgroundScheduler.isRescoreOwed {
                        try? await Task.sleep(for: .seconds(1))
                        waited += 1
                    }
                    await model.runDeferredRescoreIfOwed()
                }
                Task {
                    health.refreshAuthIfPreviouslyGranted()
                    HealthWritebackBackgroundScheduler.updateSchedule(
                        isAuthorized: health.auth == .authorized)
                    // A reopen moments after a full pass reads nothing new from Health: skipped.
                    if !health.fullPassIsFresh {
                        // The Health pass reads its last 30 days, Google Health its last 14 once its first long
                        // read is done: the refresh after them reads only that window (two days of margin),
                        // unless the pass wrote an older day (weight and body composition reach years back).
                        let window = Date().addingTimeInterval(-32 * 86_400)
                        var changedSince: Date? = window
                        await HealthSyncRefreshCoordinator.run(
                            sync: {
                                // A pass that did not run (no Health, a failed read, a busy bridge) did not read Google.
                                let ran = await health.sync(onlyChanges: true)
                                if ran, let oldest = health.lastPassOldestDay, oldest < Repository.dayString(window) {
                                    changedSince = nil
                                }
                                if !ran, GoogleHealthLink.isConfigured {
                                    if !GoogleHealthLink.isBackfilled { changedSince = nil }
                                    await GoogleHealthLink.shared.sync(repo: model.repo)
                                }
                            },
                            refresh: {
                                await model.refreshAfterAppleHealthSync(
                                    authorized: health.auth == .authorized, changedSince: changedSince)
                            }
                        )
                        NoopAutoScroll.launchMark("health-synced")
                        // No strap sync will score what the Fitbit brought. Nothing new: the pass skips itself.
                        if NoopStraps.fitbitOnly(model.deviceRegistry?.devices ?? []) { await model.scoreAfterFitbitRead() }
                    }
                    await PlanReconciliationCoordinator.reconcile(repo: model.repo)
                    await GoalTrackingStore.shared.refresh(repo: model.repo)
                    // Resting floor and held peaks for the zones; throttled to a few times a day.
                    await model.personalZones.refresh(repo: model.repo, profile: model.profile)
                    // Hevy changes and Noop sessions to send, when connected; at most every 15 minutes.
                    await HevySync.shared.syncIfDue(repo: model.repo)
                    // Sessions finished since the last foreground go to Strava, when connected.
                    await StravaSync.shared.syncIfDue(repo: model.repo)
                    // And to Intervals.icu, when its key is set.
                    await IntervalsSync.shared.syncIfDue(repo: model.repo)
                    await WidgetSnapshot.publish(from: model)
                    // The daily folder snapshot, when automatic backup is on and a day has passed. It zips
                    // the whole store (20 s of CPU on a full one, phone profile 2 Dec 2026) and used to start
                    // while the first pages loaded. It now waits a minute and runs at the lowest priority.
                    DailyFolderBackup.startWhenQuiet { await model.repo.checkpointForBackup() }
                }
            } else if phase == .background {
                // Leaving the screen is the last moment Noop is sure to be running: a swipe away ends it here.
                model.rearmSyncReminder()
                // Re-submit on every transition because iOS may discard an old best-effort request.
                HealthWritebackBackgroundScheduler.updateSchedule(
                    isAuthorized: health.auth == .authorized)
                // #1538: same reasoning for the re-score continuation, plus one case of its own. A pass
                // can be left owed with NOTHING scheduled — a foreground pass killed by a force-quit
                // never runs the deferral path that submits the request, and iOS can discard a request
                // that was submitted. Without this the work would wait for the next offload to defer it
                // or the next launch to drain it. Re-submitting on the way out costs nothing when
                // nothing is owed, because it is skipped entirely.
                if RescoreBackgroundScheduler.isRescoreOwed {
                    RescoreBackgroundScheduler.schedule(notBefore: PhoneActivity.nextLikelyOpen?.addingTimeInterval(-20 * 60))
                }
                model.live.append(log: AppModel.stamped(PhoneActivity.ledgerLine))
                // Memory nothing off the screen uses: iOS ends the biggest waiting apps first.
                NoopLogModels.release()
                BiscuitView.releaseArt()
                // #114: capture the LAST in-app live state on the way out so the Home widget matches what
                // the user just saw — its battery/HR/score otherwise lag to the last FOREGROUND refreshSeq
                // bump. One reload per app-exit is low-frequency and well within WidgetKit's daily budget.
                Task { await WidgetSnapshot.publish(from: model) }
                // #155: refresh the Documents/noop_sync.txt drop file the user's Siri Shortcut logs
                // into Apple Health. Gated inside writeIfEnabled on the opt-in default (OFF) — a
                // no-op until the user turns on Shortcuts Export.
                Task { await ShortcutHealthExport.writeIfEnabled(repo: model.repo) }
                // …and the two SESSION sibling files (noop_sleep.txt / noop_workouts.txt) next to it,
                // so a sideloaded install without the HealthKit entitlement can get sleep stages and
                // workouts into Health too, not just the sampled HR/HRV/steps windows. Shares the same
                // opt-in toggle and the same one-way, advance-only-on-success watermark discipline.
                Task { await ShortcutSessionExport.writeIfEnabled(repo: model.repo) }
            }
        }
    }

    /// Map the running session onto the Lock Screen banner.
    ///
    /// The wording and the numbers come from `LiftSessionController.presentation`, the same
    /// resolution the in-app minimised bar renders, so the two surfaces cannot disagree. The heart
    /// rate is the app's smoothed value, and only while the strap is actually connected — a frozen
    /// last-known bpm on a Lock Screen reads as live and is not. `alert` lights the Lock Screen for this
    /// push — see `LiftLiveActivityController.update`.
    @MainActor
    private func pushLiftActivity(alert: Bool = false) {
        let system = UnitSystem(rawValue: unitSystemRaw) ?? .metric
        guard let p = liftSession.presentation(system: system) else {
            liftActivity.update(state: nil)
            return
        }
        // The set track: the exercise being worked, or at rest the one the next set belongs to, with its own
        // set count, so the banner can draw a square per set and name where the lifter walks next.
        var track: (exercise: String, set: Int, count: Int, done: Int, detail: String?)?
        var holdEnds: Date?
        if let engine = liftSession.engine {
            let slot: LiftSlot? = p.isResting ? (engine.upcomingSlot ?? engine.currentSlot) : (engine.currentSlot ?? engine.nextPendingSlot)
            if let slot, let item = engine.planItem(for: slot) {
                let slots = engine.slots(forExercise: slot.exerciseIndex)
                track = (item.exercise, slot.setIndex, slots.count, slots.filter { engine.isCompleted($0) }.count,
                         liftSession.setNumbers(for: slot, system: system))
                if !p.isResting, let hold = liftSession.holdLength(item, slot) {
                    holdEnds = p.stageStartedAt.addingTimeInterval(TimeInterval(hold))
                }
            }
        }
        // The total clock from the controller's last figure, carried to now unless paused.
        let totalSeconds = p.sessionElapsedSeconds + (p.isPaused ? 0 : max(0, LiftSessionController.unixNow - liftSession.now))
        let lightUp = liftActivity.update(
            state: LiftActivityAttributes.ContentState(
                isResting: p.isResting,
                isPaused: p.isPaused,
                isReady: p.isReady,
                programName: liftSession.programName ?? "",
                exercise: p.exercise,
                status: p.status,
                detail: p.detail,
                progress: String(localized: "\(p.setsDone) of \(p.setsPlanned) sets done"),
                setsDone: p.setsDone,
                setsPlanned: p.setsPlanned,
                bpm: model.live.connected || FitbitLiveLink.shared.streaming ? (model.bpm ?? model.live.heartRate) : nil,
                next: p.next,
                stageStartedAt: p.stageStartedAt,
                restEndsAt: p.restEndsAt,
                heldClockSeconds: p.heldClockSeconds,
                trackExercise: track?.exercise,
                trackSet: track?.set,
                trackSetCount: track?.count,
                trackSetsDone: track?.done,
                trackDetail: track?.detail,
                holdEndsAt: holdEnds,
                sessionStartedAt: p.isPaused ? nil : Date().addingTimeInterval(-Double(totalSeconds)),
                heldSessionSeconds: p.isPaused ? totalSeconds : nil,
                allDone: liftSession.engine?.allCompleted),
            alert: alert)
        // One line per strap step into NOOP's strap log: whether the Lock Screen was asked to light.
        if let lightUp { model.live.append(log: AppModel.stamped(lightUp.logLine)) }
    }
}

/// Aura started before the phone's first unlock after a restart (iOS woke it for the strap, or prewarmed it).
/// Until that unlock its database and settings cannot be read, and settings read then stay wrong for the rest of
/// the process (6 Dec 2026: the store failed with SQLite error 23 and Today showed first-run setup). So that process
/// closes itself at the unlock while it is in the background, and the next open starts clean; opened first, it
/// shows `LockedLaunchNotice` instead of screens built from empty settings.
@MainActor
enum LockedLaunch {
    private(set) static var startedLocked = false

    static func start(_ application: UIApplication) {
        guard !application.isProtectedDataAvailable else { return }
        startedLocked = true
        NotificationCenter.default.addObserver(forName: UIApplication.protectedDataDidBecomeAvailableNotification,
                                               object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                if UIApplication.shared.applicationState == .background { exit(0) }
            }
        }
    }
}

/// Shown when Aura is opened in a process that started before the phone's first unlock (`LockedLaunch`).
private struct LockedLaunchNotice: View {
    var body: some View {
        VStack(spacing: 16) {
            Text("Aura started before your phone was unlocked")
                .font(.headline)
            Text("Your data could not be read then. Close Aura and open it again to load it.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Button("Close Aura") { exit(0) }
                .buttonStyle(.borderedProminent)
        }
        .multilineTextAlignment(.center)
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(StrandPalette.surfaceBase.ignoresSafeArea())
    }
}

/// iOS root — the `RootTabView` shell with the first-run onboarding/pairing wizard overlaid until
/// complete, the Terms acknowledgment gate over everything until the current version is accepted, and
/// a "What's New" changelog sheet shown automatically after an update.
///
/// This mirrors the macOS `ContentView` (same `@AppStorage` keys, same gate ordering) but swaps the
/// excluded `RootView()` sidebar for `RootTabView()`. The shared `OnboardingWizard`, `TermsGateView`,
/// `WhatsNewView`, `AppChangelog`, and `Terms` symbols all compile into the iOS target unchanged.
private struct iOSRootView: View {
    @AppStorage("noop.onboarded") private var onboarded = false
    @AppStorage("noop.lastSeenChangelogVersion") private var lastSeenChangelog = ""
    @AppStorage("noop.acceptedTermsVersion") private var acceptedTerms = ""
    /// Local consent record. The gate promises version + time, so the iOS root must write both just
    /// like the shared desktop root does.
    @AppStorage("noop.acceptedTermsAt") private var acceptedTermsAt = ""
    @State private var showWhatsNew = false
    /// Starts false so a cold-launch external action can't race this view's onAppear decision about the
    /// automatic What's New sheet. It becomes true only when no sheet is due or its dismissal completes.
    @State private var automaticLaunchSheetResolved = false

    var body: some View {
        #if DEBUG
        // DEBUG-only: `--demo-screen <name>` renders one screen full-bleed (gates bypassed) so a
        // seeded simulator build can be screenshotted deterministically for verification + marketing.
        // No-op in Release (whole branch is #if DEBUG) and when the arg is absent.
        if let board = WidgetBoard.requested {
            return AnyView(board)
        }
        if let gallery = NoopTrophyGallery.requested {
            return AnyView(gallery)
        }
        // The reveal measures the window as the shell does, so an iPhone Duo shows it as it would in Aura.
        if let reveal = NoopProgressDemo.revealRequested {
            return AnyView(GeometryReader { reveal.environment(\.noopWindow, NoopWindowMetrics($0)) })
        }
        if let demo = DemoScreens.requested {
            // Inherit the app appearance (set via the Theme picker, or `-theme.appearance light|dark`
            // in the launch arguments) so demo/marketing shots can be taken in either scheme.
            return AnyView(
                NavigationStack {
                    demo
                        .background(StrandPalette.surfaceBase.ignoresSafeArea())
                        .navigationBarTitleDisplayMode(.inline)
                }
            )
        }
        #endif
        if LockedLaunch.startedLocked { return AnyView(LockedLaunchNotice()) }
        return AnyView(shell)
    }

    private var shell: some View {
        // The window is measured here, outside the shell, so its 470 pt decorations never widen it, and every
        // page reads the measure (`noopWindow`): on an iPhone Duo it changes while Aura runs.
        GeometryReader { proxy in
            let window = NoopWindowMetrics(proxy)
            ZStack {
                RootTabView(homeScreenQuickActionsEnabled:
                    demoBypass || (onboarded && Terms.isAccepted(acceptedTerms)
                        && automaticLaunchSheetResolved))
                    // The shell measures wider than the phone (its screens draw 470 pt decorations), and
                    // that width became the whole window's: the terms gate and onboarding above it were laid
                    // out 470 pt wide and cut off at both edges. Held to the window's width here.
                    .frame(width: window.width - window.column)
                if !onboarded && !demoBypass {
                    NoopOnboardingView(onFinished: {
                        onboarded = true
                        // A brand-new user just saw the expectations in onboarding — don't also pop the
                        // changelog at them; mark them current.
                        lastSeenChangelog = Self.updateTag
                    })
                    .transition(.opacity)
                    .zIndex(1)
                }
                // Terms acknowledgment gate — over EVERYTHING (before onboarding/pairing/Bluetooth) until
                // the current terms version is accepted; re-appears if the terms materially change.
                if !Terms.isAccepted(acceptedTerms) && !demoBypass {
                    TermsGateView(onAccept: {
                        // Keep any external action behind the gate while the accepted-terms change decides
                        // whether What's New must present next. This write must precede acceptedTerms.
                        automaticLaunchSheetResolved = false
                        acceptedTermsAt = ISO8601DateFormatter().string(from: Date())
                        acceptedTerms = Terms.currentVersion
                    })
                        .transition(.opacity)
                        .zIndex(2)
                }
            }
            .frame(width: window.width - window.column, height: proxy.size.height)
            // A window that does not split is drawn as a phone, over its side insets (`NoopWindowMetrics`), except
            // the closed iPhone Duo's status column: the tabs and the header buttons stand there, so pages keep
            // left of it; a page on the shell's canvas still runs under it.
            .ignoresSafeArea(.container, edges: window.splits || window.column > 0 ? [] : .horizontal)
            // The sheets below read the measure too, to take one side of the fold on a split window.
            .background(NoopBackupRunHost())
            .sheet(isPresented: $showWhatsNew, onDismiss: { automaticLaunchSheetResolved = true }) {
                WhatsNewView(onClose: {
                    lastSeenChangelog = Self.updateTag
                    showWhatsNew = false
                }, onFind: { route in
                    lastSeenChangelog = Self.updateTag
                    showWhatsNew = false
                    NoopSheetExit.then {
                        NotificationCenter.default.post(name: NoopNavigation.openRouteNotification, object: route)
                    }
                })
                .noopSheetPane()
            }
            .environment(\.noopWindow, window)
        }
        .animation(.easeInOut(duration: 0.35), value: onboarded)
        .animation(.easeInOut(duration: 0.35), value: acceptedTerms)
        // The Terms gate must stay "over everything" — don't pop What's New on top of it after a
        // combined terms+version update. Gate on terms being current, and re-check when they're
        // accepted (onAppear already fired before acceptance), so What's New shows right after.
        .onAppear {
            #if DEBUG
            LiveHRIslandPreview.startIfRequested()
            #endif
            showWhatsNewIfDue()
            // Seed the current What's New into the Updates inbox (idempotent per version) so the bell
            // collects it even if the user dismisses the auto sheet.
            UpdateStore.shared.seedWhatsNewIfNeeded()
            UpdateStore.shared.seedBugReportNoteIfNeeded()
            // #1659: iOS cannot auto-update a sideloaded build - no API lets an app install or re-sign an
            // .ipa - so the most NOOP can do is NOTICE a release and say so.
            //
            // Gated on the SAME condition as showWhatsNewIfDue above, and the Android hook. This matters
            // now that the check is on by default: without it a brand-new install would reach the network
            // during first run, before the Terms gate the user has not accepted yet. While the default was
            // off, nothing made that visible.
            if onboarded && Terms.isAccepted(acceptedTerms) {
                UpdateWatch.runIfDue(currentVersion: UpdateWatch.installedVersion, sideloadHint: true)
                NoopUpdateCenter.shared.clearInstalledDownloads()
            }
        }
        .onChange(of: acceptedTerms) { _, _ in showWhatsNewIfDue() }
    }

    /// DEBUG: launched with --demo-seed, skip the first-run gates (onboarding / terms / What's New) so the
    /// FULL shell with the tab bar renders populated for verification + screenshots. No-op in Release.
    private var demoBypass: Bool {
        #if DEBUG
        return CommandLine.arguments.contains("--demo-seed")
        #else
        return false
        #endif
    }

    /// Every update shows What's New once: a new build counts, not only a new version.
    private static var updateTag: String {
        "\(AppChangelog.currentVersion)-\(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "")"
    }

    private func showWhatsNewIfDue() {
        if demoBypass {
            automaticLaunchSheetResolved = true
            return
        }
        // Existing users who updated: their last-seen version is behind the current one.
        if onboarded && Terms.isAccepted(acceptedTerms)
            && lastSeenChangelog != Self.updateTag {
            automaticLaunchSheetResolved = false
            showWhatsNew = true
        } else {
            automaticLaunchSheetResolved = true
        }
    }
}

#if DEBUG
/// DEBUG-only screenshot harness. Maps `--demo-screen <name>` to a single screen so a seeded
/// simulator build can be captured deterministically (verification + marketing). Stripped from Release.
enum DemoScreens {
    /// The screen named by `--demo-screen <name>`, or nil if the arg is absent/unknown.
    static var requested: AnyView? {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--demo-screen"), i + 1 < args.count else { return nil }
        switch args[i + 1].lowercased() {
        // Aura launch surfaces. These are Debug-only full-frame capture entries: Release builds
        // can reach them only through their real gate/sheet presentation paths.
        case "release": return AnyView(WhatsNewView(presentation: .bump, onClose: {}))
        case "releasebell": return AnyView(WhatsNewView(presentation: .bell, onClose: {}))
        case "terms": return AnyView(TermsGateView(onAccept: {}))
        default:         return nil
        }
    }
}
#endif
#endif

/// What was logged follows into Health a moment after the last change: a meal is often several foods.
private struct NoopFoodHealthSync: ViewModifier {
    let health: HealthKitBridge
    let repo: Repository

    func body(content: Content) -> some View {
        content.onReceive(NotificationCenter.default.publisher(for: HealthIntakeOutbox.didChange)
            .debounce(for: .seconds(2), scheduler: RunLoop.main)) { _ in
            Task { await health.syncIntake(repo: repo) }
        }
    }
}

/// Sober's notices are planned again at once when a counter, a slip, an answer or a food changes, or the phone's zone, and
/// what its widgets say follows, wherever in Aura the change was made.
private struct SoberReplanning: ViewModifier {
    let repo: Repository

    func body(content: Content) -> some View {
        content
            .onReceive(NotificationCenter.default.publisher(for: .noopDetoxChanged).receive(on: DispatchQueue.main)) { _ in plan(); read() }
            // A drink logged as food can start the count again. With no counter on a widget there is nothing to follow.
            .onReceive(NotificationCenter.default.publisher(for: FoodLog.didChange).receive(on: DispatchQueue.main)) { _ in
                plan()
                if SoberOutside.load() != nil { read() }
            }
            .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange).receive(on: DispatchQueue.main)) { _ in plan() }
            // A counter from before Aura had these widgets, or a restored backup with its own counters and lock: checked
            // once a launch, when Aura has settled. Nothing is written unless it differs.
            .task {
                try? await Task.sleep(for: .seconds(5))
                if !Task.isCancelled { read() }
            }
    }

    private func plan() { Task { await SoberReminders.plan(repo: repo) } }
    private func read() {
        Task {
            await SoberStore.shared.reload(repo)
            await SoberUrgeActivity.shared.follow(repo)
        }
    }
}

/// The day's folder backup, started once the app has been open a while (see the foreground task).
@MainActor
private enum DailyFolderBackup {
    private static var waiting = false

    static func startWhenQuiet(checkpoint: @escaping () async -> Bool) {
        guard !waiting else { return }
        waiting = true
        Task(priority: .background) {
            try? await Task.sleep(for: .seconds(60))
            await FolderBackup.catchUpIfDue(checkpoint: checkpoint)
            await MainActor.run { waiting = false }
        }
    }
}
