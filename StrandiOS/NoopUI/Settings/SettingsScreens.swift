import Foundation
import SwiftUI
import UIKit
import UserNotifications
import PhotosUI
import AVFoundation
import StrandAnalytics
import StrandDesign
import WhoopStore

// MARK: - Act 5 · You and the plumbing

struct NoopAct5Screens: View {
    @Bindable var navigation: NoopNavigation
    /// The production shell's measured hub record. Nil only in the seeded Debug shell.
    let you: NoopYouRecord
    var battery: Int? = nil
    /// The production shell's history list; read only when `you` is set.
    let history: NoopHistoryRecord
    @Environment(AppModel.self) var model
    @Environment(LiveState.self) var live
    @Environment(AICoachEngine.self) var coach
    @Environment(ProfileStore.self) var profile
    /// The window, for the hub's two columns on a wide one.
    @Environment(\.noopWindow) var window
    @AppStorage(UnitPrefs.systemKey) var unitSystemRaw = UnitSystem.metric.rawValue
    @AppStorage(ClockFormatPreference.defaultsKey) var clockRaw = ClockFormatPreference.system.rawValue
    @AppStorage(DayCycleMode.storageKey) var dayCycleModeRaw = DayCycleMode.sleepOnset.rawValue
    @AppStorage(AppLanguage.storageKey) var appLanguageRaw = AppLanguage.system.rawValue
    @AppStorage(SveaTodayNotes.notifyKey) var sveaMomentNotifications = false
    @AppStorage(CoachGhostLifetime.storageKey) var ghostLifetimeRaw = CoachGhostLifetime.untilClose.rawValue
    /// The same gate Energy uses: until the wearer confirms them, the profile's starting values are
    /// examples and are not printed as theirs.
    @AppStorage("noop.energy.profileConfirmed") var profileConfirmed = false
    @Environment(BehaviorStore.self) var behavior

    // The app's real settings, bound in the production shell. Defaults match the classic Settings
    // screen's, so an unset key reads here exactly as it does everywhere else in the app.
    @AppStorage(UnitPrefs.temperatureKey) var temperatureRaw = ""
    @AppStorage(UnitPrefs.distanceSystemKey) var distanceSystemRaw = ""
    @AppStorage(UnitPrefs.effortScaleKey) var effortScaleRaw = ""
    @AppStorage(UnitPrefs.skinTempDisplayKey) var skinTempDisplayRaw = ""
    @AppStorage(UnitPrefs.trendChartStyleKey) var trendStyleRaw = ""
    @AppStorage(NoopSleepChart.key) var sleepChart = NoopSleepChart.stepped
    @AppStorage(QuietMotionPrefs.enabledKey) var quietMotionOn = false
    @AppStorage(UnitPrefs.liveActivityKey) var liveActivityOn = true
    @AppStorage(UnitPrefs.syncLiveActivityKey) var syncActivityOn = true
    @AppStorage(ScreenIdle.strapSyncKeepAwakeKey) var syncKeepsScreenOn = false
    @AppStorage(PuffinExperiment.lowRefreshKey) var hourlySyncOn = false
    @AppStorage(PuffinExperiment.powerSavingKey) var powerSavingOn = false
    @AppStorage(PuffinExperiment.powerSavingBatteryPctKey) var powerSavingPct = 20
    @AppStorage(PuffinExperiment.pauseHrvDisabledKey) var pauseHrvDisabled = false
    @AppStorage(Repository.autoLogActivitiesKey) var autoLogOn = true
    @AppStorage(SessionWeather.enabledKey) var weatherOn = false
    @AppStorage(ProgressMedals.key) var medalsOn = true
    @AppStorage(WorkoutAutoPause.runKey) var autoPauseRunOn = false
    @AppStorage(WorkoutAutoPause.rideKey) var autoPauseRideOn = false
    @AppStorage(WorkoutVoiceCues.enabledKey) var voiceCuesOn = false
    @AppStorage(WorkoutVoiceCues.heartRateKey) var voiceCuesHeartRate = true
    @AppStorage(WorkoutVoiceCues.intervalKey) var voiceCuesIntervalRaw = VoiceCues.Interval.km.rawValue
    static let voiceIntervalChoices: [(VoiceCues.Interval, String)] = [(.halfKm, "½ km"), (.km, "1 km"), (.halfMile, "½ mi"), (.mile, "1 mi")]
    @AppStorage(DaySky.enabledKey) var weatherSkyOn = true
    @AppStorage(DaySky.themedKey) var themedSkyOn = false
    @AppStorage(NoopTheme.key) var skyTheme = NoopHeroFamily.noop
    /// The same switch as Fitness › Activity detection › Notify me.
    @AppStorage(ActivityNotifier.enabledKey) var activityNoticesOn = true
    @AppStorage("workoutKeepScreenOn") var keepScreenOn = false
    @AppStorage(HapticPrefs.workout) var workoutBuzzesOn = true
    @AppStorage(HapticPrefs.breathing) var breathingBuzzesOn = true
    @AppStorage(HapticPrefs.intervals) var timerBuzzesOn = true
    @AppStorage(UnitPrefs.liftLiveActivityKey) var liftActivityOn = true
    @AppStorage(UnitPrefs.workoutLiveActivityKey) var workoutActivityOn = true
    @AppStorage("notif.quietHoursEnabled") var quietHoursOn = false
    @AppStorage("inactivity.enabled") var inactivityOn = false
    @AppStorage("inactivity.thresholdMinutes") var inactivityMinutes = SedentaryDetector.defaultThresholdMinutes
    @AppStorage("inactivity.activeStartMinutes") var inactivityFrom = SedentaryDetector.defaultActiveStartMin
    @AppStorage("inactivity.activeEndMinutes") var inactivityUntil = SedentaryDetector.defaultActiveEndMin
    @AppStorage(PuffinExperiment.keepRealtimeForDataKey) var continuousHrvOn = false
    @AppStorage(PuffinExperiment.continuousHrvOvernightOnlyKey) var hrvOvernightOnly = true
    @AppStorage(PuffinExperiment.spo2CandidateDisplayKey) var spo2EstimateOn = false
    @AppStorage(PuffinExperiment.banisterEffortKey) var exponentialEffortOn = false
    @AppStorage(NoopAgesRecord.bodyShapeKey) var bodyShapeOn = false
    @AppStorage(PuffinExperiment.effortStrengthBonusKey) var strengthEffortOn = false
    @AppStorage(WorkoutFocusSession.enabledKey) var fitnessFocusOn = true
    @AppStorage(NoopTabBarScroll.enabledKey) var tabBarHidesOn = false
    @AppStorage(NoopRewardSound.key) var rewardSoundsOn = true
    @AppStorage(NoopTouchSound.key) var touchSoundsOn = false
    @AppStorage(NoopFourthTab.key) var fourthTabRaw = NoopFourthTab.nutrition.rawValue
    @AppStorage(NoopFood.key) var foodTrackingOn = true
    @AppStorage(NoopHydration.key) var waterTrackingOn = true
    @AppStorage(NoopEcgResult.timingsKey) var ecgTimingsOn = false
    @AppStorage(PuffinExperiment.shadowChecksKey) var shadowChecksOn = false
    @AppStorage(NoopScaleSettings.enabledKey) var smartScaleOn = false
    /// The chosen scale, for the Devices row's value.
    @AppStorage(NoopScaleSettings.modelKey) var smartScaleModel = NoopScaleSettings.s400
    @AppStorage(PuffinFrameRecorder.enabledKey) var frameRecorderOn = false

    @AppStorage(PuffinExperiment.deepDataKey) var deepDataEnabled = false
    @AppStorage(PuffinExperiment.broadcastHrKey) var broadcastHrEnabled = false
    @AppStorage(PuffinExperiment.ecgRawDataKey) var ecgRawDataEnabled = false
    @AppStorage(SleepNeedPrefs.key) var sleepNeedUserMinutes = 0
    /// The one sheet these screens show at a time. A single value instead of a switch per sheet, so two
    /// can never be asked for at once (SwiftUI then drops one without a word).
    enum Sheet: String, Identifiable {
        case deletedSleep, logItem, hevy, strava, intervals, routePrivacy, voicePicker, gymKit
        case releaseNotes, coffee, terms, guides, thanks, aiAgreement, sveaTalk, sleepReport, doctorReport, sleepNeed, shadowChecks, beatRhythm, soberNotices
        var id: String { rawValue }
    }
    @State var sheet: Sheet?
    /// Set by the Your sleep need row: opens `Sheet.sleepNeed`. No stored flag, so no body reads it.
    var choosingSleepNeed: Bool {
        get { false }
        nonmutating set { if newValue { sheet = .sleepNeed } }
    }
    /// The last Apple Health action's outcome on the strap page, shown under the row until the next one.
    @State var healthNote: String?
    /// Asking iOS for Apple Health. Sync and import state comes from the bridge's own `job`.
    @State var connectingHealth = false
    /// The note under the Sync button reports a problem, so it is drawn warm, not green.
    @State var healthNoteWarns = false

    @SceneStorage("noop.act5.history-filter") var historyFilter = "All"
    @State var dailyLogOn = ScheduledDebugExport.isEnabled
    @Environment(HealthKitBridge.self) var health
    /// Devices shows Google Health's state (`googleHealthStateValue`) and the Fitbit's battery, which a Google sync
    /// writes to UserDefaults just before `lastSync`. The Health sync runs the Google sync, and this screen used to
    /// redraw on every bridge change, so the row followed it; the body reads `lastSync` so it still does.
    var google = GoogleHealthLink.shared
    /// The Fitbit model a Health sync finds, which `NoopStraps.hasFitbit` reads for the Fitbit rows. Watched here for
    /// the same reason as `google`.
    @AppStorage(Repository.fitbitModelKey) var fitbitModelSeen = ""
    @State var sex = "Male"
    @State var birthDay = 12
    @State var birthMonth = 1
    @State var birthYear = 1997
    @State var height = 178
    @State var weight = 74.0
    @State var waist = 0
    @State var stepScale = 1.0
    /// A paired strap with a step counter is in use, so Strap lists Steps and placement (`StrapSteps.activeStrap`).
    @State var strapCountsSteps = false

    @State var connected = true
    @State var buzz = "Normal"
    @State var enabled: Set<String> = [
        "Apple Health", "Bedtime nudge", "Session offer", "Battery alerts", "Off-wrist reminder", "Sync reminder",
        "Day-cycle sky", "Sky behind cards", "Pause the HRV stream when low",
        "Overnight only", "Messages", "Phone calls", "Calendar", "WhatsApp", "Reminders",
        "Only when the phone is locked", "Follow iPhone Focus", "Hold them during quiet hours",
        "Quiet hours", "Live heart rate in the Dynamic Island", "Illness early warning",
        "Buzz if I go over"
    ]
    @State var healthAccessFixed = false
    @State var ceilingBPM = 162

    @State var renameDraft = ""
    @State var deviceNotice: String?
    /// The strap row the wearer asked to merge into another row (Manage straps, aura#10).
    @State var mergeAsk: PairedDevice?

    @State var preferences: [String: String] = [
        "Units": "Metric", "Distance": "Kilometres", "Temperature": "°C", "Clock": "iPhone", "Strain": "0–100", "Appearance": "Dark",
        "Chart colours": "Titanium", "Card surface": "Frosted",
        "App icon": "Aura", "Power saving at": "20%"
    ]
    @State var baselinesRestarting = false
    @State var settingsGlowID: String?
    /// The not-yet option whose explanation is open.
    @State var settingsEntered = false
    @State var confirmingSettingsReset = false
    /// True while a page reset runs: the reset plays its own haptic, so the per-switch tick stays quiet.
    @State var settingsResetting = false
    /// Hub rows and search results share it, so a page's name moves from its row to its results heading.
    @Namespace var settingsSearchSpace
    @Environment(\.accessibilityReduceMotion) var systemReduceMotion
    @Environment(\.noopSettingsSurface) var settingsSurface
    /// iOS notification permission, read when Notifications opens and again on return from iOS Settings.
    @State var notificationAuth: UNAuthorizationStatus?
    @State var actionNotice: String?
    @State var labExportBusy = false
    /// True while Back up now writes to the backup folder, so a second tap starts nothing.
    @State var backupNowBusy = false
    /// The export waiting for its range (last night, 24 hours, 7, 14 or 30 days, or everything).
    @State var exportRangeFor: String?
    @State var showPhasePicker = false
    /// The morning stack's after-waking reminder, also in Notifications (5 Nov 2026).
    var stacks = NoopStacksStore.shared
    @AppStorage(NoopAISwitches.companionKey) var companionOn = false
    @AppStorage(NoopAISwitches.biscuitKey) var biscuitOn = false
    var goalsStore = NoopGoalsStore.shared
    /// Which switch is waiting on its warning before it goes off.
    @State var turningOff: GoalsSwitch?
    enum GoalsSwitch { case goals, streaks }
    @State var selectedAppIcon = NoopAppIconChoice.current

    @State var paired = false
    @State var labFlagToClear: String?

    var body: some View {
        let _ = fitbitModelSeen
        let _ = google.lastSync
        Group {
            switch navigation.route {
            case .history: historyScreen
            case .strap: NoopStrapControlsPage(navigation: navigation)
            case .devices: devicesScreen
            case .apple: appleHealthScreen
            // Google Health joined the Fitbit's page (12 Dec 2026); navigation redirects it, this catches a path set directly.
            case .googleHealth, .fitbit: NoopFitbitControlsPage(navigation: navigation)
            case .fitbitLink: NoopFitbitLinkPage(navigation: navigation)
            case .sources: sourcesScreen
            case .data, .importHistory, .reading, .imported, .rejected, .backup:
                NoopDataScreen(navigation: navigation)
            case .settings: settingsScreen
            case .settingsBattery: NoopBatteryHeatScreen(navigation: navigation)
            case .settingsScale: scaleScreen
            case .settingsStrapSteps: strapStepsScreen
            case .settingsLater: NoopRoadmapScreen(navigation: navigation)
            case .settingsUpdates:
                if window.splits {
                    // A split window (the iPhone Duo open): Settings' pages before the fold, About lit, as on every
                    // page under Settings; after the fold alone the other side sat empty (Duo review, 17 Dec 2026).
                    NoopScreen(topInset: 56, columns: true) {
                        NoopSpreadStack(spacing: 12) {
                            act5BackHeader("Settings") { navigation.back(or: .settings) }
                            settingsSidebar(current: .updates)
                        } content: {
                            NoopUpdatesRows()
                        }
                    }
                } else {
                    NoopUpdatesSheet(close: { navigation.back(or: .settings) }, back: { navigation.back(or: .settings) })
                }
            case .settingsSleep, .settingsFitness, .settingsScores, .settingsStrap,
                 .settingsAlerts, .settingsSvea, .settingsData, .settingsLook, .settingsAbout, .settingsDevices:
                if let page = NoopSettingsPage(route: navigation.route) { settingsPageScreen(page) }
            // Pages that left on 12 Dec 2026; navigation redirects them, this only catches a path set directly.
            case .settingsToday: settingsPageScreen(.look)
            case .settingsYou: settingsScreen
            case .widgets: widgetsScreen
            case .appIcon: appIconScreen
            case .doubleTap: doubleTapScreen
            case .shortcuts: NoopShortcutsGuide(navigation: navigation)
            case .lab: settingsPageScreen(.lab)
            case .companion: NoopCompanionLab(navigation: navigation)
            case .biscuitStyle: NoopBiscuitStylePage(navigation: navigation)
            case .automations: automationsScreen
            case .pair: NoopLivePairScreen(navigation: navigation)
            case .howItWorks, .limitations, .siri, .shortcutExport, .storage, .digest, .report:
                NoopUtilityScreens(navigation: navigation)
            // You was taken apart (9 Nov 2026); the old route lands on Nutrition, so nothing reaches here but Settings.
            default: settingsScreen
            }
        }
        .task(id: navigation.route) {
            let counts = await StrapSteps.activeStrap(model.deviceRegistry, store: model.repo.storeHandle()) != nil
            if strapCountsSteps != counts { strapCountsSteps = counts }
        }
        .sheet(item: $sheet, onDismiss: { DeveloperReport.sheetClosed() }) { sheetContent($0) }
        // `--noop-auto-shots` only: the walk opens a sheet by its `Sheet` name, as its row does, and closes it with nil.
        .onReceive(NoopAutoScroll.shotSheets) { if $0 == "sleepNeed" { choosingSleepNeed = true } else { sheet = $0.flatMap(Sheet.init(rawValue:)) } }
        .alert(turningOff == .goals ? "Turn off Goals?" : "Turn off Streaks?", isPresented: Binding(
            get: { turningOff != nil }, set: { if !$0 { turningOff = nil } }
        )) {
            Button("Turn off", role: .destructive) {
                if turningOff == .goals { goalsStore.setGoals(false) } else { goalsStore.setStreaks(false) }
                turningOff = nil
                goalsChanged()
            }
            Button("Keep", role: .cancel) { turningOff = nil }
        } message: {
            Text(goalsOffWarning.noopLocalized)
        }
        .alert("Clear the stored strap flag?", isPresented: Binding(
            get: { labFlagToClear != nil },
            set: { if !$0 { labFlagToClear = nil } }
        )) {
            Button("Clear on strap", role: .destructive) {
                if let flag = labFlagToClear { clearStoredLabFlag(flag) }
                labFlagToClear = nil
            }
            Button("Leave it stored", role: .cancel) { labFlagToClear = nil }
        } message: {
            Text("Turning the switch off only stops Aura sending it. Clear the value already stored on the strap as well?")
        }
        // Your data starts restores and backups: their questions and notices show here.
        .modifier(NoopImportAlerts(active: navigation.route == .settingsData,
                                   openStorage: { navigation.enter(.storage, from: .settingsData) }))
        .confirmationDialog("How much to export?", isPresented: Binding(get: { exportRangeFor != nil },
                                                                       set: { if !$0 { exportRangeFor = nil } }),
                            titleVisibility: .visible) {
            ForEach(NoopDataExports.ranges, id: \.self) { range in
                Button(range.noopLocalized) {
                    if let title = exportRangeFor { runRawExport(title, range: range) }
                    exportRangeFor = nil
                }
            }
            Button("Cancel", role: .cancel) { exportRangeFor = nil }
        } message: { Text("Last night is usually enough, and the smallest to send.") }
        .confirmationDialog("Mark an experiment phase", isPresented: $showPhasePicker, titleVisibility: .visible) {
            ForEach(PuffinOpticalExperimentPhase.allCases, id: \.self) { phase in
                Button(phase.displayName) {
                    actionNotice = model.ble.markWhoop5OpticalPhase(phase)
                        ? String(localized: "\(phase.displayName.noopLocalized) marked in the local capture file.")
                        : String(localized: "Nothing was marked: turn on Record protocol frames first, so there is a capture file to mark.")
                }
            }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Aura", isPresented: Binding(
            get: { actionNotice != nil },
            set: { if !$0 { actionNotice = nil } }
        )) {
            Button("Done") { actionNotice = nil }
        } message: {
            Text(actionNotice ?? "")
        }
    }
}
