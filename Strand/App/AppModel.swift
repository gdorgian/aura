import SwiftUI
import Combine
import Observation
import WhoopProtocol
import WhoopStore
import StrandAnalytics
import StrandImport
#if os(iOS)
import UserNotifications
#if os(iOS)
import WidgetKit
#endif
#endif

/// Single wrist-output arbiter for the HR coaching layers. Keeping the precedence pure makes the
/// health ceiling's ownership testable instead of relying on call order alone.
enum HRCoachingHapticOwner: Equatable {
    case ceiling
    case zoneTraining
    case none

    static func resolve(ceilingActive: Bool, zoneTrainingActive: Bool) -> Self {
        if ceilingActive { return .ceiling }
        if zoneTrainingActive { return .zoneTraining }
        return .none
    }
}

/// Root app state: owns the live BLE connection state and the CoreBluetooth engine.
/// More subsystems (Repository, AnalyticsEngine, ImportCoordinator) get wired in here
/// in later milestones.
@MainActor
@Observable
final class AppModel {
    /// How long after launch the analysis backstop first runs (see its loop).
    static let backstopLaunchDelayNs: UInt64 = 60_000_000_000

    /// The live instance, so an AppIntent (Shortcuts) can reach the bonded strap rather than spinning
    /// up a dead second AppModel (which would start a duplicate BLE engine and never buzz). Set in
    /// init(); `weak` so an intent fired while NOOP is closed sees nil and asks the user to open it. (#42)
    static weak var shared: AppModel?

    /// Timestamp formatter for the generic-HR strap-log lines routed through `straplog` into the shared
    /// log (issue #421). Mirrors `StrapLogLines`'s `HH:mm:ss` so WHOOP and HR-strap lines
    /// read identically in the exported strap log.
    static let logTimeFormatter: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "HH:mm:ss"; return f
    }()

    /// One of our own strap-log lines, stamped like the lines around it. NOOP's log takes each line's time from
    /// whoever writes it, and the Lift Log's lines arrived without one: all 98 of them in Utku's 22 Sep session,
    /// so the moment a tap or a step happened had to be inferred from the neighbouring lines. A diagnostic says
    /// when it happened.
    static func stamped(_ line: String) -> String {
        "[\(logTimeFormatter.string(from: Date()))] \(line)"
    }

    /// The CANONICAL imported/computed id ("my-whoop"). The WHOOP-IMPORT target (`WhoopImporter`), the
    /// FusionSource `.whoopImport` mapping, and a manually-saved workout all land under THIS stable id, and
    /// the engine writes its computed scores under the matching `-noop` sibling. It must NOT follow the
    /// active strap (#814 union-model follow-up): a remove+re-add gives the strap a fresh "whoop-<uuid>" id,
    /// but if the import/computed target drifted to it, history banked earlier under "my-whoop" would be
    /// orphaned. The Repository's ACTIVE-strap read id follows the registry instead (`adoptActiveDevice`),
    /// and the dashboard reads the UNION of the two, so the re-added strap's live data AND the canonical
    /// history both surface. `let` because nothing moves it.
    let deviceId = "my-whoop"
    /// Source id for imported Apple Health data (stored beside Whoop for per-source pages + consensus).
    let appleDeviceId = "apple-health"
    /// Observable snapshot driven by the BLE engine (connection, HR, battery, log).
    let live: LiveState
    /// CoreBluetooth engine , scans, connects, bonds, streams.
    let ble: BLEManager
    /// Read model over the on-device store (dashboard + detail screens).
    let repo: Repository
    /// User profile (age/sex/body/HR-max) for zones, calories, baselines.
    let profile = ProfileStore()
    /// The measured zone anchors: resting floor and held peaks (`PersonalZonesModel`).
    let personalZones = PersonalZonesModel()
    /// Behaviour settings: double-tap action, wear automation, zone coaching, smart alarm, illness watch.
    let behavior = BehaviorStore()
    // MARK: HR coaching engines (heart-rate ceiling and target-zone coaching during a workout)
    @ObservationIgnored private var hrCeilingEngine = HRCeilingAlertEngine()
    @ObservationIgnored private var lastHRCeilingBPM: Double?
    @ObservationIgnored private var lastHRCeilingGate = false
    @ObservationIgnored private var lastHRCeilingReminderMode: HRCeilingReminderMode?
    @ObservationIgnored private var zoneTrainingEngine = HRZoneTrainingEngine()
    /// Decides when a session guarded by today's recovery buzzes.
    @ObservationIgnored private var recoveryBandCoach = RecoveryBandCoach()
    @ObservationIgnored private var zoneHapticGeneration = 0
    @ObservationIgnored private var zoneHapticActiveUntil = Date.distantPast
    /// On-device recovery/strain/sleep computation from raw strap streams.
    let intelligence: IntelligenceEngine

    /// Opt-in AI coach (bring-your-own-key) , the one networked feature, off until the user enables it.
    let coach: AICoachEngine

    /// Observable cache over the paired-device registry; `activeDeviceId` drives the source coordinator.
    /// Built lazily once the store opens (see `wireSourceCoordinator`). nil until then , with no generic
    /// strap paired the active id stays "my-whoop", so this never affects the WHOOP startup path.
    /// `@Published` so the Devices screen re-renders the moment the registry is wired in (it observes
    /// `model.deviceRegistry`); nested `registry.$devices` changes are observed by the screen directly.
    private(set) var deviceRegistry: DeviceRegistry? { didSet { deviceRegistrySubject.send(deviceRegistry) } }
    /// `deviceRegistry` as a stream, emitting the current value on subscribe as `@Published` did.
    @ObservationIgnored private let deviceRegistrySubject = CurrentValueSubject<DeviceRegistry?, Never>(nil)
    var deviceRegistryPublisher: AnyPublisher<DeviceRegistry?, Never> { deviceRegistrySubject.eraseToAnyPublisher() }
    /// Runs exactly one device's live BLE at a time. DORMANT whenever WHOOP is active (the default and
    /// every no-strap case): it only acts when a non-WHOOP generic strap becomes the active device,
    /// pausing WHOOP and running the isolated `StandardHRSource`. nil until wired (post store-open).
    @ObservationIgnored private(set) var sourceCoordinator: SourceCoordinator?

    /// Timestamps of moments marked via a double-tap (persisted).
    var moments: [Date] = []

    /// Timestamps of "sleep marks" tapped on the strap (#461) , bedtime / wake / mid-night marks the
    /// user double-taps without screenshots or remembering the time. Persisted; each also writes a
    /// greppable "Sleep mark @ HH:mm" line into the strap log. Phase-1 foundation for tap-driven sleep
    /// bounds + personal sleep-stage calibration.
    var sleepMarks: [Date] = []

    /// An in-progress manually-tracked workout (requested by users who want to start a session
    /// themselves rather than rely on auto-detection). Holds the start time + the live HR collected
    /// since; on End the window is scored via `StrainScorer` and saved as a `WorkoutRow` (source
    /// "manual"), which then shows in the Workouts view. The day's strain already counts this HR (it's
    /// the same live stream the store persists), so this is a per-session annotation, not a double-count.
    var activeWorkout: ActiveWorkout? {
        didSet {
            Repository.sessionsUnderWay["cardio"] = activeWorkout.map { Int($0.start.timeIntervalSince1970) }
            activeWorkoutSubject.send(activeWorkout)
            if workoutStart != activeWorkout?.start { workoutStart = activeWorkout?.start }
        }
    }
    /// When the cardio session under way began, nil with none. It changes only at start and end, so the app
    /// root and the shell read this: `activeWorkout` gains a sample every second and redrew both each time.
    private(set) var workoutStart: Date?
    /// `activeWorkout` as a stream, emitting the current value on subscribe as `@Published` did.
    @ObservationIgnored private let activeWorkoutSubject = CurrentValueSubject<ActiveWorkout?, Never>(nil)
    var activeWorkoutPublisher: AnyPublisher<ActiveWorkout?, Never> { activeWorkoutSubject.eraseToAnyPublisher() }
    /// The profile-zone target currently owning workout coaching haptics, if any. Not published: no
    /// screen draws it, and a published write here redrew every observer of the model mid-workout.
    @ObservationIgnored private var zoneTrainingTargetZone: Int?
    /// The just-ended workout, for a brief inline confirmation on Live (cleared on the next start).
    var lastWorkout: WorkoutRow?

    /// Records the GPS route of an in-flight distance-type workout (run / ride / walk / hike) from
    /// CoreLocation (#524) , the Apple analogue of Android's `GpsSession` + foreground `LocationManager`.
    /// Fails safe: on a Mac with no GPS, or when location permission is denied, it records nothing and
    /// the session still banks HR + Effort without a route. Observed by the live workout card for live
    /// distance/pace; its final route is persisted on End via `RouteStore`, keyed by the saved row's
    /// natural key (the shared `WorkoutRow` has no route column on Apple). Default behaviour is opt-in by
    /// sport: it only arms for a `WorkoutCatalog.Sport.isDistanceSport`, and only actually captures once
    /// the user grants When-In-Use location.
    let gpsRecorder = GpsWorkoutRecorder()
    let autoPause = WorkoutAutoPause()
    /// Built on first use (a workout start, a route cue or the voice picker): its speech synthesizer and
    /// audio engine are not needed at launch.
    @ObservationIgnored private(set) lazy var voiceCues = WorkoutVoiceCues()
    /// True while the active workout is a GPS-type session (drives the End-time route persist). Mirrors
    /// Android's `ActiveWorkout.gpsEnabled`.
    @ObservationIgnored private var activeWorkoutIsGps = false
    /// The active workout's strain so far, so each second adds one reading instead of scoring them all again.
    @ObservationIgnored private var runningStrain = RunningStrain()

    /// A manual workout in progress. `samples` accumulate from the smoothed live `bpm`; `liveStrain`
    /// is recomputed as the window grows so the active card can show strain building in real time.
    struct ActiveWorkout: Equatable {
        let start: Date
        /// The named sport chosen at start (e.g. "Tennis", "Padel") , persisted as the saved row's
        /// `sport` so a live-tracked session keeps its label instead of the old generic "Workout".
        /// Defaults to the catalogue default ("Other") when started without a pick. (#519)
        var sport: String = WorkoutCatalog.defaultSportName
        var samples: [HRSample] = []
        /// Sum of `samples`' bpm, kept as they are recorded so the live average is not re-added each second.
        var bpmSum = 0
        var liveStrain: Double = 0
        var avgHr: Int = 0
        var peakHr: Int = 0
        /// The profile zone the wearer chose to train in for this session, if any.
        var targetZone: Int? = nil
        /// The band today's recovery sets, while the wearer has the session guarded. Never with a target zone.
        var recoveryBand: RecoveryBand? = nil
        var pausedAt: Date?
        var pausedDuration: TimeInterval = 0
        /// A time or distance to reach, when the wearer set one.
        var goal: CardioGoal? = nil
        /// Set once the goal was reached and announced, so it buzzes once.
        var goalReached = false

        var isPaused: Bool { pausedAt != nil }

        /// Adds a heart-rate sample unless this second already has one, and says whether it did.
        ///
        /// `captureWorkoutSample` runs from two `LiveState` sinks (`heartRate` and `rr`), so a strap sends
        /// it one call per R-R packet plus another whenever the rate itself moves, which during exercise is
        /// most seconds: two samples with one `ts`. Effort credits each sample with the gap to the next and a
        /// zero gap with a full second (`StrainScorer.sampleDurationsMinutes`), so every repeat counted as
        /// another second of effort, live and in the saved workout. The stream is one reading a second.
        ///
        /// A refused reading still reaches `peakHr`: the sinks fire because the rate moved, so a repeat is often a
        /// different bpm for that second, and a within-second high is part of the workout's peak. Only the last
        /// sample is compared, so this drops a repeat of the current second, not an out-of-order arrival; the live
        /// stream is monotonic.
        mutating func recordSample(_ sample: HRSample) -> Bool {
            if let last = samples.last, last.ts == sample.ts {
                peakHr = max(peakHr, sample.bpm)
                return false
            }
            samples.append(sample)
            bpmSum += sample.bpm
            return true
        }

        /// Mean of `samples`, rounded; 0 with none. Integer sums are exact, so this equals the old re-added mean.
        var runningAvgHr: Int {
            samples.isEmpty ? 0 : Int((Double(bpmSum) / Double(samples.count)).rounded())
        }

        /// The maximum heart rate the workout is saved with: the highest sample, or a higher reading a repeated
        /// second folded into `peakHr` (`recordSample`). Nil with no samples.
        var savedPeak: Int? { samples.map(\.bpm).max().map { max($0, peakHr) } }

        /// Delegates to `ActiveWorkoutClock` so this and the two card surfaces cannot drift apart again.
        func elapsed(at now: Date = Date()) -> TimeInterval {
            ActiveWorkoutClock.activeElapsed(start: start, pausedAt: pausedAt,
                                             pausedDuration: pausedDuration, now: now)
        }
    }
    struct HealthAlert: Equatable {
        let message: IllnessSignalEngine.Message
        let firedSignals: [String]
    }
    /// Illness/strain early-warning (recent RHR up + HRV down + skin-temp up vs baseline). nil = clear.
    var healthAlert: HealthAlert?

    // MARK: - v5 pillar snapshot (engines run in the analytics pass; the views read these)
    //
    // The Insights / skin-temp Health-hub cards take pure engine RESULTS by value. The analytics pass
    // (IntelligenceEngine.analyzeRecent → refreshV5Signals) computes them once from the stores and
    // publishes them here; AppModel exposes them so HealthView / InsightsHubView read a snapshot rather
    // than re-deriving. All opt-in / honest-nil , a nil result means "not enough data / not enabled".
    var illnessSignal: IllnessSignalEngine.Result?
    /// Parallel Mahalanobis illness-distance read (IllnessDistance), computed on the SAME illness-ward
    /// z-vector as illnessSignal but NEVER gating the alert. The shipped IllnessSignalEngine stays the
    /// sole fire gate; this only surfaces a "how strong" confidence readout in the Heads-Up card when
    /// the engine has already raised. nil = not computed this pass. (Augment-only, Option A.)
    var illnessDistance: IllnessDistance.Result?
    /// Cycle-phase awareness (only computed when the user has opted in; else nil). Awareness only.
    var cyclePhase: CyclePhaseEngine.Result?
    /// The nightly fused-index curve (oldest→newest) feeding the cycle card's sparkline.
    var cycleCurve: [Double] = []
    /// Where today sits in the cycle, from the logged periods and the phase above (`CycleTracking.status`): the
    /// Cycle tile and page both read it. Nil while cycle tracking is off.
    var cycleStatus: CycleTracking.Status?

    /// The L3 passive-nudge surface (haptic biofeedback "stress check-in"). The detector fires onto this
    /// from `evaluateStress`; both app roots inject it into the environment so the Breathe screen's card
    /// (and any host) surfaces the pending nudge. Owned here so the central hook can reach it. (v5 L3)
    let stressNudgeCenter = StressNudgeCenter()

    @ObservationIgnored private var lastDoubleTapAt: Date = .distantPast
    @ObservationIgnored private var lastCoachZone: Int = -1
    // L3 stress-onset detector state: a rolling R-R buffer + the replay-safe detector state (persisted
    // via BiofeedbackPrefs so a relaunch can't re-fire), carried verbatim between evaluations.
    @ObservationIgnored private var rrBuf: [Int] = []
    /// Which live R-R packet `rrBuf` last took, so each packet enters it once (`RRPacketCursor`).
    @ObservationIgnored private var stressPackets = RRPacketCursor()
    @ObservationIgnored private var stressState = BiofeedbackPrefs.loadStressState()

    /// Smoothed, display-ready live heart rate , median over a short window, spike-filtered.
    /// Every screen should show THIS, not the raw per-beat value (which swings with HRV).
    ///
    /// On iOS a change does not rebuild this model's observers: every one of them (the root, the tab
    /// shell, Today) rebuilt on each beat, and a strap that streams heart rate all day (a WHOOP 4.0
    /// broadcasting it) cost flOw's 12.1.5 ~20 % of a core. iOS screens read live heart rate through
    /// `NoopLiveBPMReader` or a 1 s timeline; `bpmUpdates` carries every value, foreground or not, to
    /// the Live Activity, widgets and coaching. macOS keeps the foreground signal for its menu bar and
    /// classic screens, which read `bpm` in their bodies.
    @ObservationIgnored var bpm: Int? {
        willSet {
        }
        didSet { bpmUpdates.send(bpm) }
    }
    let bpmUpdates = CurrentValueSubject<Int?, Never>(nil)
    @ObservationIgnored private var hrWindow: [(t: Date, v: Double)] = []
    @ObservationIgnored private var hrCancellables = Set<AnyCancellable>()
    /// When live heart rate last triggered a detected-activity scan, and how often it may.
    @ObservationIgnored private var lastActivityScan = Date.distantPast
    private static let activityScanIntervalS: TimeInterval = 4 * 60
    /// Drives the READ spine off the registry's active device (#814 HIGH-1). A Devices-screen
    /// switch/remove/re-add calls `registry.setActive` DIRECTLY (not through `registerDevice`), so without
    /// this subscription the reads stayed pinned to whatever id was active at wiring time for the whole
    /// session. Mirrors how `SourceCoordinator` drives the WRITE side off the same publisher. Retained for
    /// the app's lifetime (the registry outlives the session); `removeDuplicates` collapses redundant emits.
    @ObservationIgnored private var readSpineCancellable: AnyCancellable?
    /// Daily re-arm timer for the single-instant firmware smart alarm (see scheduleDailySmartAlarmRearm).
    @ObservationIgnored private var smartAlarmRearmTimer: Timer?
    /// The raw data as of the last sync that was acted on.
    @ObservationIgnored private var lastSyncFingerprint: String?
    /// An alarm stored before this launch, read before the wearer can save one (the one-time alarm move).
    private let alarmStoredAtLaunch = WakeTiming.alarmStored()

    init() {
        // Launch marks (only in a self-driving recording): they split `AppModel()` by its heavy parts.
        // `model-fields` follows the stored-property initializers, which run before this body.
        NoopAutoScroll.launchMark("model-fields")
        let live = LiveState()
        self.live = live
        // The strain model this build carries, if any; without one Aura's own scale scores the day.
        InstalledStrain.model = InstalledStrain.load(from: .main)
        AlarmWakeOverrides.cancelRemovedWindDownReminderOnce()
        // SEED every subsystem with the same id (`deviceId`, "my-whoop" at launch). The store/registry
        // aren't open yet here, so the registry's active id can't be read synchronously; `bootstrapStore`
        // (write side) and `wireSourceCoordinator → adoptActiveDevice` (read spine, #814) re-point them to
        // the registry active id once the store opens. Single-device install keeps "my-whoop" throughout.
        NoopAutoScroll.launchMark("model-tables")
        self.ble = BLEManager(state: live, deviceId: deviceId)
        NoopAutoScroll.launchMark("model-ble")
        self.repo = Repository(deviceId: deviceId)
        EcgRecorder.shared.attach(ble: ble, repo: repo)
        self.repo.startLogBook()
        NoopAutoScroll.launchMark("model-repo")
        self.coach = AICoachEngine(repo: repo)
        NoopAutoScroll.launchMark("model-coach")
        self.intelligence = IntelligenceEngine(repo: repo, profile: profile, deviceId: deviceId)
        NoopAutoScroll.launchMark("model-intelligence")
        // Route the engine's per-day scoring diagnostic into the SAME shareable strap log every other
        // subsystem writes to (PII-scrubbed by `live.append(log:)`), so a bug report ships proof of what
        // was computed per day. `live` is captured strongly (created just above) , the engine outlives the
        // app session, so there's no retain-cycle risk worth a weak dance here. (Sleep overhaul §2.5.)
        self.intelligence.diagnosticSink = { [live] line, domain in live.append(log: line, domain: domain) }
        // Wire the GPS recorder's route lines to the SAME shareable strap log. `live` is captured strongly,
        // as above.
        self.gpsRecorder.workoutsLog = { [live] line in live.append(log: line, domain: .workouts) }
        // #961: give the read model the user's HRmax + sex so it can backfill a strap-native workout's
        // Effort on display when the stored value is nil (a live/manual session that ended with sparse HR).
        // Seed it now and keep it in step with any profile edit (objectWillChange fires just before a
        // @Published setter lands, so read the CURRENT values , they're already committed by the time the
        // next reconcile reads `strainProfile`). Display-only; the score itself is unchanged.
        self.repo.strainProfile = Repository.StrainProfile(hrMax: Double(profile.hrMax), sex: profile.sex)
        followStrainProfile()
        // Smooth HR centrally so it's solid everywhere it's shown.
        // A `LiveState` `…Changes` sink runs before the value lands, so each hands `ingestHR` the value being
        // written and reads the other from `live`, where it is current. Reading both from `live` meant clearing the
        // heart rate (a disconnect, the strap off the wrist) found the old values still there and kept the median.
        live.heartRateChanges.sink { [weak self] hr in
            guard let self else { return }
            self.ingestHR(heartRate: hr, rr: self.live.rr)
        }.store(in: &hrCancellables)
        live.rrChanges.sink { [weak self] rr in
            guard let self else { return }
            self.ingestHR(heartRate: self.live.heartRate, rr: rr)
        }.store(in: &hrCancellables)

        // #2117: bank the device's R-R transport facts whenever a link comes up. Shell-independent on
        // purpose: the classic Today already reads these three for its own note, but the Liquid shell is
        // the iOS default, and the wearer this explains is the one whose HRV silently went blank there.
        // Two indexed MINs plus one registry read, once per connect, so it is cheap enough not to gate.
        live.connectedChanges.sink { [weak self] isConnected in
            // The disconnect path clears via `clearBiometrics`, so only a link coming UP refreshes.
            guard isConnected, let self else { return }
            Task { await self.refreshRRTransportFacts() }
        }.store(in: &hrCancellables)

        // Physical-input + wear hooks (fired live by FrameRouter).
        live.onDoubleTap = { [weak self] in self?.handleDoubleTap() }
        live.onWristChange = { [weak self] worn in self?.handleWristChange(worn) }
        // On the charger is not "forgot to put it back on": withdraw a pending off-wrist reminder.
        live.chargingChanges.removeDuplicates().sink { charging in
            if charging == true { WearNotifier.withdraw() }
        }.store(in: &hrCancellables)
        // Re-arm the next day's firmware alarm the moment the strap reports it fired (if/when the
        // firmware pushes STRAP_DRIVEN_ALARM_EXECUTED). Gated on enabled inside applySmartAlarm.
        live.onSmartAlarmFired = { [weak self] in
            self?.ble.doubtStrapAlarm(rewrite: false)   // it rang; the next one is planned below
            // A snoozed wake fires with no schedule left when it snoozed the only one-off.
            guard let self, self.wakeAlarmActive || self.alarmSnoozedUntil != nil else { return }
            self.wakeStarted()
            // iOS: the wake also gets a silent notice (`postsWakeNotice`).
            AppModel.postSmartAlarm()
            self.applySmartAlarm()
        }
        // Strap battery alerts (#368): low-battery warning + full-charge note. The notifier self-gates
        // on the user's setting and the OS authorization, and carries its own persisted once-per-
        // crossing state, so feeding it every battery reading is safe.
        live.onBatteryUpdate = { [weak self] pct in
            guard let self else { return }
            #if os(iOS)
            let wearStreakDays = NoopProgressStore.shared.streakDays
            #else
            let wearStreakDays = 0
            #endif
            BatteryNotifier.onBatteryUpdate(pct: Int(pct.rounded()),
                                            charging: self.live.charging,
                                            enabled: self.behavior.batteryAlerts,
                                            wearStreakDays: wearStreakDays)
            // Predictive runtime alert: the same reading just banked into the SoC buffer, so
            // batteryEstimate is fresh here. Nil estimate (no readings yet) is a no-op — the 15%
            // alert above remains the safety net.
            BatteryNotifier.onRuntimeEstimate(remainingHours: self.live.batteryEstimate?.remainingHours,
                                              charging: self.live.charging,
                                              enabled: self.behavior.batteryAlerts
                                                    && self.behavior.batteryPredictiveAlerts)
            // ESCALATION (both independent of the two latching gates above). The 15% alert and the
            // 24 h predictive alert each fire ONCE per discharge cycle and then latch, so a strap that
            // keeps draining goes silent exactly when the news gets worse — measured: a user got both
            // alerts, then nothing across the final ~3 h to the ~10% cutoff, and lost the night.
            //
            // 1. Critical SoC: a second, lower crossing with its own persisted gate.
            BatteryNotifier.onCriticalBattery(pct: Int(pct.rounded()),
                                              charging: self.live.charging,
                                              enabled: self.behavior.batteryAlerts)
            // 2. Bedtime night-guard: near the LEARNED habitual bedtime, does the strap actually clear
            //    tonight? Uses the cutoff-aware runtime (the raw estimate is time-to-0%, and the strap
            //    dies ~10% above that — ~6 h of phantom runway at this user's drain). Cold-start (no
            //    learned midsleep / too few nights) → the policy returns silent, no fabricated bedtime.
            //    Rides the predictive toggle: it IS a prediction.
            BatteryNotifier.onBedtimeRunway(
                nowSecOfDay: Self.localSecOfDayNow(),
                habitualMidsleepSec: self.habitualMidsleepCache,
                typicalSleepHours: BatteryEstimator.typicalSleepHours(
                    nightlyHours: self.repo.days.compactMap { $0.totalSleepMin.map { $0 / 60.0 } }),
                usableRemainingHours: self.live.batteryEstimate.map(BatteryEstimator.usableRemainingHours),
                charging: self.live.charging,
                enabled: self.behavior.batteryAlerts && self.behavior.batteryPredictiveAlerts)
        }
        // HR-zone haptic coaching watches the smoothed bpm.
        bpmUpdates.sink { [weak self] hr in
            guard let self else { return }
            #if os(iOS)
            NoopMedicinesStore.shared.heartbeat()
            #endif
            self.coachZone(hr)
            // The ceiling and target-zone layers ride the same tick, and the ceiling resolves FIRST so
            // its cue can claim the wrist before zone training asks for it.
            let ceilingCue = self.evaluateHRCeiling(hr, at: Date())
            self.evaluateHRZoneTraining(hr, at: Date(), ceilingCue: ceilingCue)
            self.evaluateRecoveryBand(hr, at: Date())
            // Live heart rate is the moment an unstarted session shows up: scan for one every few
            // minutes rather than waiting for the next analysis pass.
            if Date().timeIntervalSince(self.lastActivityScan) >= Self.activityScanIntervalS {
                self.lastActivityScan = Date()
                Task { @MainActor in
                    if await self.repo.autoLogDetectedActivities() > 0 { await self.repo.refresh(changedSince: Date().addingTimeInterval(-Double(Repository.autoLogLookbackS))) }
                }
            }
        }.store(in: &hrCancellables)
        // Illness/strain early-warning recomputes when the daily history changes.
        repo.daysPublisher.sink { [weak self] days in
            self?.evaluateIllness(days)
            self?.evaluateStrainTarget()
            // Keep the battery night-guard's learned bedtime warm off the same signal (throttled inside).
            self?.refreshHabitualMidsleep()
        }.store(in: &hrCancellables)
        #if os(iOS)
        // Aura's own notifications re-plan from the settled days: the morning read, a week of bedtime
        // nudges, a new best, the week and the backup reminder (`AuraNotices`).
        repo.daysPublisher.debounce(for: .seconds(3), scheduler: DispatchQueue.main).sink { [weak self] _ in
            guard let self else { return }
            Task { await AuraNotices.refresh(repo: self.repo) }
        }.store(in: &hrCancellables)
        #endif
        // Re-arm the strap's firmware alarm once the connection has SETTLED — not the instant it (re)bonds.
        // A smart-alarm time changed while the strap was away never reached it , the send is gated on bond
        // , so the strap kept the OLD time and fired at it (#59).
        //
        // #34: keyed off `connectSettled` (a monotonic counter BLEManager bumps once the connect handshake
        // has both run AND the cmd-notify characteristic has confirmed subscribed — see LiveState.swift /
        // BLEManager.maybeSignalConnectSettled), NOT off raw `bonded`. `state.bonded` publishes from
        // INSIDE BLEManager's connect-handshake continuation (the bonding-confirm write's
        // didWriteValueFor), and Combine delivered to a `bondedChanges` sink SYNCHRONOUSLY on that same call
        // stack — arming there nested the alarm's SET_CLOCK/SET_ALARM_TIME/GET_ALARM_TIME burst in the
        // MIDDLE of the handshake, ahead of its own clock-set and before the cmd-notify channel was
        // confirmed subscribed. A strap log (#34 v8.6.2) confirmed the result: the alarm's GET_ALARM_TIME
        // readback got no reply at all — the strap's answer had nowhere confirmed-subscribed to land.
        // `connectSettled` only bumps once that channel is confirmed live, so the readback (and the arm
        // itself) always goes out on a link that's actually ready. `dropFirst()` skips the initial
        // published value (0) at subscribe time, so this doesn't fire on app launch before any connection.
        // #730: ALSO re-run when a DISARM was dropped. `applySmartAlarm()` branches internally (enabled →
        // arm, disabled → disarm), but gating purely on `smartAlarmEnabled` meant a user who turned the
        // alarm OFF while disconnected had the disarm swallowed by `send` and never retried — the strap
        // kept the old firmware alarm and still buzzed, while the app logged "Alarm: disarmed".
        // `disarmPending` latches exactly that dropped write, so this stays a no-op for the many users who
        // never armed one (re-running unconditionally would put a DISABLE_ALARM on every connect).
        live.connectSettledChanges.dropFirst().sink { [weak self] _ in
            guard let self, self.wakeAlarmActive || self.snoozeToCome || self.ble.disarmPending else { return }
            self.applySmartAlarm()
        }.store(in: &hrCancellables)
        // The firmware alarm is a single absolute instant with no recurrence, and was re-armed ONLY on
        // a (re)bond or a settings change. A strap that stays continuously bonded (a Mac in range) would
        // fire once and never re-arm , silent from day two. Re-arm daily so an always-on session keeps
        // waking the user.
        scheduleDailySmartAlarmRearm()
        // After a flight, or a change of the phone's clock, the same wall time is another instant.
        NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)
            .merge(with: NotificationCenter.default.publisher(for: .NSSystemClockDidChange))
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, self.wakeAlarmActive || self.snoozeToCome else { return }
                self.applySmartAlarm()
            }
            .store(in: &hrCancellables)
        // Re-apply "Continuous HRV capture" on every (re)bond: if on, the strap should hold the dense
        // realtime stream armed even with no Live screen open, so it banks beat-to-beat R-R 24/7 for
        // better overnight HRV/recovery/sleep. The BLE reconciler arms it on the off→on edge; pushing it
        // here (and at the init tail) covers a fresh launch and every reconnect. (See PuffinExperiment.)
        live.bondedChanges.removeDuplicates().sink { [weak self] _ in
            guard let self else { return }
            self.ble.setKeepRealtimeForData(PuffinExperiment.keepRealtimeForDataEnabled)
            self.applyPowerSaving()
        }.store(in: &hrCancellables)
        // A completed backfill has just written strap history. Refresh the dashboard cache,
        // but leave heavyweight analysis to its own guarded/background-friendly path.
        //
        // #755 COALESCE: a strap whose firmware segments a deep offload into many small HISTORY_COMPLETE
        // slices stamps `lastSyncedAt` once PER slice (BLEManager.exitBackfilling), seconds apart, for the
        // whole multi-minute download. Without coalescing each slice fired refreshAfterCompletedBackfill()
        // , a full repo.refresh (~50 store reads) + analyzeRecent , and every one re-fired TodayView's
        // ~50-read loadAll, all contending with the backfill's bulk writes on the single-connection store.
        // On a heavy + actively-syncing history that stacked into a ~10s freeze. `.debounce` collapses the
        // slice storm: it suppresses the intermediate emissions and fires ONCE, 2s after the stream goes
        // quiet , i.e. after the LAST slice lands (the backfill is done). Crucially it ALWAYS delivers the
        // trailing edge, so the dashboard still refreshes with the newly-synced data , freshness is kept,
        // we just stop re-doing it dozens of times mid-download. removeDuplicates() still drops a slice that
        // stamped an identical second; the trailing refresh after a real change is never dropped.
        live.lastSyncedAtChanges
            .dropFirst()
            .compactMap { $0 }
            .removeDuplicates()
            .debounce(for: .seconds(2), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in
                Task { [weak self] in await self?.refreshAfterCompletedBackfill() }
            }
            .store(in: &hrCancellables)
        #if os(iOS)
        // Every completed sync moves the "strap hasn't synced" reminder three hours on, at the moment the
        // strap says it is done rather than after the re-score, which iOS may suspend in the background.
        live.lastSyncedAtChanges
            .compactMap { $0 }
            .removeDuplicates()
            .sink { [weak self] _ in self?.rearmSyncReminder() }
            .store(in: &hrCancellables)
        #endif

        moments = (UserDefaults.standard.array(forKey: "moments") as? [Double] ?? [])
            .map { Date(timeIntervalSince1970: $0) }
        sleepMarks = (UserDefaults.standard.array(forKey: "sleepMarks") as? [Double] ?? [])
            .map { Date(timeIntervalSince1970: $0) }
        // Rehydrate a manual workout that was in flight when iOS killed the app, so it can still be ended
        // + saved on relaunch (#529). Restored here alongside the other UserDefaults-backed state.
        rehydrateActiveWorkout()
        // A session whose save never landed (the store was unavailable, or the write threw) is retried.
        if !PendingWorkoutSaves.all().isEmpty {
            Task { [weak self] in await self?.savePendingWorkouts() }
        }

        AppModel.shared = self   // publish for App Intents (Shortcuts) , see the static above (#42)

        // Seed the BLE client with the persisted "Continuous HRV capture" intent so `wantsRealtime`
        // reflects it from launch , the reconciler then arms the dense stream as soon as the strap bonds
        // (and the bond sink above re-applies it on every reconnect).
        ble.setKeepRealtimeForData(PuffinExperiment.keepRealtimeForDataEnabled)
        applyPowerSaving()

        // Turn the strap's offloaded raw data into dashboard scores on launch and every 15
        // minutes, so recovery / strain / sleep populate from the strap itself with no import.
        // IntelligenceEngine computes, persists under "my-whoop-noop", and refreshes the dashboard.
        // One-shot reclaim of any stale Documents/Inbox picker drops a previous build left behind
        // before cleanup() reclaimed the original, PLUS any stranded `noop-*` temp scratch (e.g. the
        // multi-GB `noop-health-*` export.xml an interrupted import leaves behind , #590). Off the main
        // actor; no-op on macOS for the Inbox part.
        Task.detached { AppModel.purgeImportInbox(); AppModel.purgeImportTemp() }

        // FIX 2(b): the launch sequence runs at `.utility` so its heavy one-shot 4000-day heal/rescore
        // yields to UI rendering instead of contending at the inherited user-initiated QoS. The reads are
        // already off the main actor (analyzeRecent , FIX 1), and at `.utility` the scheduler keeps the
        // main thread free for SwiftUI during the deep-history pass right after an import / first launch.
        Task(priority: .utility) { [weak self] in
            guard let self else { return }
            #if DEBUG
            // DEBUG-only: when launched with `--demo-seed`, populate a deterministic synthetic
            // dataset so an empty simulator/dev build can walk every screen (verification + marketing
            // screenshots). No-op in Release (whole seeder is #if DEBUG) and once data already exists.
            if AppleDemoSeeder.requested, let store = await self.repo.storeHandle() {
                await AppleDemoSeeder.seedIfRequested(into: store)
                // Give the demo a plausible strap battery so the Today header badge renders (the live
                // battery is runtime-only and nil without a connected strap).
                self.live.batteryPct = 68
            }
            #endif
            // The screens wait for the first refresh, so it reads only the recent past (the window a finished
            // sync already refreshes over) and the full history follows it.
            let refreshStarted = Date()
            // At user-initiated priority, unlike the rest of this sequence: the first page waits for it.
            await Task(priority: .userInitiated) { await self.repo.refresh(days: 120) }.value
            self.live.append(log: Self.stamped(String(format: "Launch: first data ready in %.1f s",
                                                      Date().timeIntervalSince(refreshStarted))))
            await self.repo.refresh()                          // surface any imported data at once
            await self.wireSourceCoordinator()                 // dormant unless a generic strap is active
            await self.recordAppVersionChangeIfNeeded()        // #1410: stamp an update transition once
            // One-shot repair of stored inputs: WHOOP rows imported before `skinTempC` was filled carry the
            // export's absolute °C in the deviation column.
            if let store = await self.repo.storeHandle(),
               await WhoopImporter.repairAbsoluteSkinTempIfNeeded(store: store, deviceId: self.deviceId) {
                await self.repo.refresh()
            }
            try? await Task.sleep(nanoseconds: 6_000_000_000)  // give the first offload a moment
            // FIX 2(a): DEFER the heavy one-shot 4000-day heal/rescore while an import is in flight. A
            // large Apple Health import is the worst-case launch overlap , running a 4000-iteration heal
            // + rescore concurrently with the import's parse+writes is what produced the ~1-minute app-wide
            // lag. The import refreshes the dashboard itself on completion, and the steady-state cadence
            // loop below still runs, so deferring the ONE-SHOT passes until the import finishes costs
            // nothing but removes the contention. Bounded poll (respects cancellation); typical imports
            // clear in seconds, so this almost always passes through immediately.
            // CAP the wait (#review): an import's reading phase ends only when the import returns, which a true
            // non-throwing import HANG would never reach, permanently starving the one-shot passes AND the
            // cadence loop below for the whole session. Bound it so a wedged import can't disable analysis;
            // the merge reads are off-actor now, so proceeding under a still-flagged import is safe.
            var importWaited = 0
            while NoopDataFlow.shared.isReading && !Task.isCancelled && importWaited < 180 {
                try? await Task.sleep(nanoseconds: 1_000_000_000)  // 1 s, re-check; ~3 min cap then proceed
                importWaited += 1
            }
            // One-shot on-upgrade heal (#547): purge rows a bad-clock strap dated to scattered garbage
            // (far-past / bogus-2027 / FUTURE) from an older build, then rescore the real days. Runs
            // BEFORE the Effort rescore + analyzeRecent loop so both operate on a cleaned DB. Persisted
            // flag → no-op on every subsequent launch; idempotent on a clean DB.
            await self.intelligence.runTimestampHealIfNeeded()
            // One-shot on-upgrade Effort rescore (#313): recompute strain from source across the FULL
            // history and repair sleep rejected by unmatched WRIST_OFF in one pass. Both persisted flags
            // describe that shared pass; either pending flag triggers it.
            await self.intelligence.runEffortRescoreIfNeeded()
            // The backstop's first tick waits a minute. At launch the strap's own sync re-scores the
            // new data straight away (a forced pass), and earlier scores are already stored, so an
            // immediate backstop only scored the same 21 days a second time while the app was opening:
            // half of a cold start's CPU on device (profiled 25 Oct 2026). Nothing is skipped; it runs
            // a minute later, then on its usual cadence.
            // The cheap signals that follow each pass read the scores already stored, so You has them
            // from the start rather than after the wait.
            await self.refreshV5Signals()
            try? await Task.sleep(nanoseconds: Self.backstopLaunchDelayNs)
            while !Task.isCancelled {
                // #547 RE-POLLUTION: a sync since the last tick may have armed a re-heal (its ingest gate
                // dropped bad-clock records). `runTimestampHealIfNeeded` honours the pending flag even after
                // the one-shot done flag is set, purges any pollution, and rescores the affected days , so a
                // wandering-clock strap can't keep re-polluting. A no-op when nothing's pending.
                await self.intelligence.runTimestampHealIfNeeded()
                // #836: the steady-state tick is a BACKSTOP, not a data-driven refresh — every real update
                // (sync backfill, import, edit, recalibrate, heal) already rescores via its own forced call.
                // `force: false` skips the heavy 21-day rescore when the raw HR stream is unchanged since the
                // last run, instead of re-reading ~21×54 h of HR every 15 min on a big-import library. A new
                // sample (the heal above, or a sync) moves the fingerprint and the tick rescores as before.
                // #1538: the backstop is subject to the same background reality as the post-offload pass,
                // and it was the LAST way the livelock could survive. This loop lives as long as the
                // process, so it keeps ticking while backgrounded as a bluetooth-central, and its own
                // `force: false` watermark gate cannot save it: a killed pass never advances the
                // watermark, so the tick still reads the data as new and starts another full pass. The
                // comment above says the gate also can't skip while the strap streams live HR. Wrapping
                // it means a tick that cannot finish here does not start.
                //
                // `owesOnDefer: false` — a skipped BACKSTOP owes nothing. Every real update forces its
                // own pass, so conjuring a debt here would send a processing task off to run a forced
                // full pass when most likely nothing changed. A debt a real pass already recorded is
                // untouched.
                // `live = self.live` spelled out: this is nested inside the cadence `Task`, which
                // requires explicit `self`, so the bare-name capture shorthand used elsewhere in this
                // type would not resolve here.
                await RescoreBackgroundScheduler.run(owesOnDefer: false,
                                                     log: { [live = self.live] line in
                                                         live.append(log: line)
                                                     }) {
                    await self.intelligence.analyzeRecent(force: false)
                }
                // After the pass: a changed date of birth recomputes the saved weekly age rows once. A launch
                // with `--noop-redo-weekly-ages` forces one rewrite; the flag lives only in this process.
                if await self.intelligence.runWeeklyAgeRowsIfNeeded(force: self.redoWeeklyAges) { self.redoWeeklyAges = false }
                // v5: recompute the skin-temp suite snapshot (cycle phase) from the
                // freshly-scored history so the Health hub cards read a ready result.
                await self.refreshV5Signals()
                // #836 battery: 30-min BACKSTOP cadence (twin of Android ANALYZE_INTERVAL_MS). The
                // `force: false` gate above can't skip while the strap streams live HR — the fingerprint
                // advances every second — so this re-scored the whole 21-day window every 15 min even though
                // only today's daytime HR changed. It's a pure backstop (every real update rescores via its
                // own forced call above), so halving the cadence only delays the idle refresh of today's
                // live Effort/steps; recovery/sleep are night-computed and unaffected.
                try? await Task.sleep(nanoseconds: 1_800_000_000_000)  // 30 min backstop (#836 battery)
            }
        }
    }

    /// Build the device registry + source coordinator once the store is open, then start observing.
    /// #477: push the persisted Power-saving prefs to the BLE manager (parity with Android
    /// `AppViewModel.applyPowerSaving`). Offload-cadence stretch uses the battery-% threshold (0 = off
    /// when the master is off); the HRV pause is a sub-option, only effective while the master is on.
    /// The riskier connection-priority idle throttle is intentionally not wired (Android-only, and dormant).
    func applyPowerSaving() {
        let on = PuffinExperiment.powerSavingEnabled
        // Sub-option: only in effect while the Power-saving master is on, like the HRV-pause lever below.
        ble.setLowRefreshMode(on && PuffinExperiment.lowRefreshEnabled)
        ble.setLowBatteryOffloadThrottle(on ? PuffinExperiment.powerSavingBatteryPct : 0)
        // HRV pause is battery-%-aware like the offload lever — pass the same threshold.
        ble.setPauseCaptureOnPowerSave(on && PuffinExperiment.pauseHrvOnPowerSaveEnabled,
                                       thresholdPct: PuffinExperiment.powerSavingBatteryPct)
    }
    /// #2117: resolve what this device has banked versus what its unit policy can score, and hand the
    /// facts to `LiveState` so every Test Centre export carries the universal `rrTransport` line.
    ///
    /// Facts only. The judgement is `UniversalTrace.rrTransportLine`, shared byte for byte with Android.
    /// Silent on failure: a diagnostic that cannot read its inputs says nothing rather than guessing, and
    /// the line is simply absent from the export.
    private func refreshRRTransportFacts() async {
        // No store to ask: drop whatever was banked rather than leaving a previous answer standing. A
        // diagnostic may only assert what it can attribute, and stale facts would be attributed to now.
        guard let store = await repo.storeHandle() else {
            live.clearRRTransport()
            return
        }
        let owner = repo.deviceId
        let strict = (try? await store.isWhoop5RRSource(deviceId: owner)) ?? false
        // The two MINs are only ever read by a line the formatter suppresses unless this is strict, so a
        // device the policy does not govern stops after the one registry read. That case is not
        // hypothetical: a 4.0 in a reconnect burst (#1120) runs this repeatedly, and the timestamps would
        // be fetched from the store queue the backfill is writing through, to be discarded every time.
        guard strict else {
            live.setRRTransport(strictWhoop5: false, firstRecordedUnix: nil, firstScorableUnix: nil)
            return
        }
        let firstRecorded = (try? await store.firstRecordedRRTimestamp(deviceId: owner)) ?? nil
        let firstScorable = (try? await store.firstScorableWhoop5RRTimestamp(deviceId: owner)) ?? nil
        // AppModel is @MainActor, so this resumes on the main actor: no hop needed.
        live.setRRTransport(strictWhoop5: strict, firstRecordedUnix: firstRecorded,
                            firstScorableUnix: firstScorable)
    }


    /// Tiny and guarded: with no generic strap paired the active id is "my-whoop", so the coordinator
    /// observes WHOOP-active and stays a NO-OP , the existing `scan()`/`disconnect()` WHOOP flow is
    /// untouched. The coordinator only acts if/when a non-WHOOP strap becomes the active device.
    /// `startWhoop`/`stopWhoop` are thin closures over BLEManager's EXISTING public methods (via the
    /// model's `scan()` / `disconnect()`), so the coordinator never references BLEManager directly.
    /// #1410: record an `APP_VERSION_CHANGED` event on the first launch after an update. UserDefaults holds
    /// the last-seen version; `"noop-app"` is a synthetic non-strap deviceId sentinel (strap ids are UUIDs,
    /// so it can't collide) — the same sentinel the Android twin uses.
    private func recordAppVersionChangeIfNeeded() async {
        let current = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let last = UserDefaults.standard.string(forKey: "noop.lastSeenVersion")
        guard AppVersionEvent.shouldRecord(lastSeen: last, current: current), let last else {
            // First launch (last == nil) or unchanged: nothing to record, just anchor the pointer.
            UserDefaults.standard.setIfChanged(current, forKey: "noop.lastSeenVersion")
            return
        }
        // A real transition: advance the pointer only once the event is durably recorded, so a not-yet-ready
        // store or a failed insert retries next launch instead of silently dropping the change.
        guard let store = await repo.storeHandle() else { return }
        let payload = AppVersionEvent.payloadJson(from: last, to: current,
                                                  schemaVersion: WhoopStoreInfo.schemaVersion)
        do {
            try await store.recordEvent(deviceId: "noop-app", ts: Int(Date().timeIntervalSince1970),
                                        kind: AppVersionEvent.kind, payloadJSON: payload)
            UserDefaults.standard.setIfChanged(current, forKey: "noop.lastSeenVersion")
        } catch {
            // insert failed — leave last-seen so the transition is retried next launch
        }
    }

    private func wireSourceCoordinator() async {
        guard sourceCoordinator == nil, let store = await repo.storeHandle() else { return }
        let registryStore = DeviceRegistryStore(dbQueue: store.registryWriter)
        // Heals an install where one strap was paired again as a second row. Off the main thread: a fold
        // moves every recording of the duplicate, which can be millions of rows. Nothing to fold is one read.
        let folded = await Task.detached { (try? registryStore.reclaimLegacyWhoop()) ?? false }.value
        guard sourceCoordinator == nil else { return }
        if folded { live.append(log: "Duplicate rows of one strap merged onto one history.") }
        let registry = DeviceRegistry(store: registryStore)
        registry.reload()
        let coordinator = SourceCoordinator(
            registry: registry,
            live: live,
            storeHandle: { [weak self] in await self?.repo.storeHandle() },
            // #1881: the flag rides the SAME two closures, so it inherits the coordinator's semantics
            // exactly — including the deliberate Apple Watch exception, which calls neither and so must
            // never stop a live WHOOP. `stopWhoop` alone was edge-triggered: it dropped the link once and
            // nothing stopped `poweredOn` / state restoration / the standing connect bringing it back.
            startWhoop: { [weak self] in self?.ble.setWhoopIsActiveDevice(true); self?.scan() },
            stopWhoop: { [weak self] in self?.ble.setWhoopIsActiveDevice(false); self?.disconnect() },
            // WHOOP targeting hooks , thin wrappers over BLEManager's existing additive setters, so the
            // coordinator never references BLEManager directly (mirrors the start/stop injection). On the
            // single-WHOOP path these are setPreferredPeripheral(nil) and (no setActiveDeviceId call),
            // i.e. the BLE engine's defaults , no behaviour change.
            setWhoopPreferredPeripheral: { [weak self] uuid in self?.ble.setPreferredPeripheral(uuid) },
            setWhoopActiveDeviceId: { [weak self] id in self?.ble.setActiveDeviceId(id) },
            // The engine's last-connected WHOOP uuid drives first-connect identity adoption.
            connectedPeripheralUUID: ble.$connectedPeripheralUUID.eraseToAnyPublisher(),
            // Generic-HR connect lifecycle → the SAME strap log BLEManager writes to (`live.append(log:)`),
            // so a "connected but no data" report (issue #421) is no longer blind to the Polar/Wahoo/etc
            // path. Timestamp matches BLEManager.log()'s "HH:mm:ss" so the lines read consistently.
            straplog: { [weak self] line in
                self?.live.append(log: "[\(AppModel.logTimeFormatter.string(from: Date()))] \(line)")
            })
        coordinator.start()
        self.deviceRegistry = registry
        #if os(iOS)
        moveLegacyAlarmTimesOnce()   // the paired devices are known now
        #endif
        self.ble.onHistoryRefused = { [weak self] in Task { await self?.repo.markHeldSteps() } }
        // #1303: adoption re-points the strap onto its stable `whoop-<serial>` id inside BLEManager (which
        // holds only the non-observable store), so mirror it onto the OBSERVABLE registry here or the
        // Devices screen and the source coordinator keep watching an id that no longer exists.
        self.ble.onSerialIdentityAdopted = { [weak registry] serialId in
            registry?.setActive(serialId)
        }
        self.sourceCoordinator = coordinator
        // #814 READ SPINE (HIGH-1): drive the read side off the registry's `activeDeviceId` for the WHOLE
        // session, exactly as SourceCoordinator drives the WRITE side off the SAME publisher. A Devices-
        // screen switch/remove/re-add calls `registry.setActive` DIRECTLY (NOT through `registerDevice`), so
        // a one-shot adopt at wiring time would leave the reads pinned to the launch-time active id all
        // session, a re-add's fresh "whoop-<uuid>" raw never surfaced until the next relaunch. The
        // subscription re-points the Repository's active-strap READ id on every change; `adoptActiveDevice`
        // is idempotent, so the initial emission (the current active id) does the first adopt and any later
        // explicit `adoptActiveDevice` call (e.g. from `registerDevice`) is safely redundant. The import +
        // computed WRITE targets stay STABLE on the canonical id (see `adoptActiveDevice`'s union-model note).
        readSpineCancellable = registry.$activeDeviceId
            .removeDuplicates()
            .sink { [weak self] id in
                Task { await self?.adoptActiveDevice(id) }
            }
    }

    /// Re-point the Repository's ACTIVE-strap READ id at `activeId` and, if it moved, refresh + re-score so a
    /// re-added strap's LIVE raw (written under its fresh "whoop-<uuid>" id) surfaces on the dashboard (#814).
    /// Centralised so the registry-active subscription and a device add/activate share one path. A no-op (no
    /// refresh) when the id is unchanged (the common single-device case).
    ///
    /// UNION MODEL (#814 follow-up): this moves ONLY the read-side active-strap id. The WHOOP-IMPORT + the
    /// engine's COMPUTED write target, and the FusionSource `.whoopImport` mapping, stay STABLE on the
    /// canonical `deviceId` ("my-whoop"), they must NOT follow the active strap, or history imported/scored
    /// earlier under the canonical id would be orphaned. The Repository reads the UNION of the active strap +
    /// the canonical id, so both the re-added strap's live data AND the canonical history surface. The engine
    /// already resolves the active strap per day via the registry's own active id (`resolveDayOwner`), so it
    /// reads + scores the re-added strap's raw and writes the computed result to the STABLE canonical
    /// `-noop` sibling, no engine re-point needed.
    private func adoptActiveDevice(_ activeId: String) async {
        let trimmed = activeId.trimmingCharacters(in: .whitespaces)
        let repoMoved = repo.adoptActiveDeviceId(trimmed)
        guard repoMoved else { return }
        live.append(log: "Read spine re-pointed to active device after registry change (#814).")
        await repo.refresh()
        await intelligence.analyzeRecent()
    }

    /// `--noop-redo-weekly-ages`: rewrite the saved weekly age rows once in this launch, even with an unchanged
    /// date of birth. Cleared after the run, never stored.
    @ObservationIgnored private var redoWeeklyAges = CommandLine.arguments.contains("--noop-redo-weekly-ages")

    #if os(iOS)
    /// Push freshly-offloaded data to Apple Health, set by `StrandiOSApp` (#1021).
    ///
    /// A closure rather than a direct reference because `HealthKitBridge` owns iOS-only HealthKit state
    /// while this type is shared with macOS, and the bridge is a `@StateObject` the app scene owns.
    @ObservationIgnored var healthWriteBack: (() async -> Void)?
    #endif

    /// Settle a re-score that is owed (#1538) — one an earlier attempt started and was killed partway
    /// through, or one a background trigger deferred rather than start where it could not finish.
    ///
    /// Called from the iOS `BGProcessingTask` handler, which gets minutes rather than the seconds a
    /// bluetooth-central background wake is worth, and from foreground entry, whichever comes first. A
    /// no-op unless something is actually owed, so both callers are safe to invoke unconditionally.
    ///
    /// Forced rather than `skipIfUnchanged`: an interrupted pass never advanced the watermark — by design,
    /// so that it cannot mark unscored data as scored — so gating on the fingerprint here would be asking
    /// a question whose answer is already known to be "yes, there is work".
    func runDeferredRescoreIfOwed() async {
        await intelligence.runSleepWearRescoreIfNeeded()
        // A pass already running here holds the owed mark itself and settles it when it finishes; forcing
        // another would only queue a second full pass behind it.
        guard RescoreBackgroundScheduler.isRescoreOwed, !intelligence.computing else { return }
        // #2238: force only when the debt is UNPROVEN — an interrupted pass, whose watermark was
        // deliberately never advanced. A pass that COMPLETED and was merely outvoted by a token recorded
        // mid-pass did advance it, so asking the fingerprint is a real question with a real answer, and a
        // "nothing changed" answer is the only thing that lets this chain stop.
        //
        // Without it a ring draining every 5 minutes re-scores 21 nights continuously while the app is
        // awake: each pass runs longer than the drain interval, so it always finishes owing a newer debt,
        // and the resume forces the next one whether or not a single row moved.
        let fromCompletedPass = RescoreBackgroundScheduler.isOwedAfterCompletedPass
        live.append(log: "re-score: resuming a pass an earlier attempt could not finish (#1538)"
                    + (fromCompletedPass ? " — debt is from a completed pass, gating on the fingerprint (#2238)" : ""))
        await intelligence.analyzeRecent(skipIfUnchanged: fromCompletedPass,
                                         triggerLabel: fromCompletedPass ? "resume-gated" : "resume-forced")
        #if os(iOS)
        // The deferred pass is the one that finally produces today's score, and it runs with no UI
        // attached — so publish the snapshot here too, for the same reason the post-offload path does.
        await WidgetSnapshot.publish(from: self)
        // Apple Health too. The post-offload write-back ran BEFORE this pass (the offload deferred its
        // re-score here), so it published the store as it stood then: last night's sleep and vitals were
        // not scored yet and only reached Health on some later foreground. This is the first moment they
        // exist. The bridge coalesces a call that lands during an in-flight write-back.
        await healthWriteBack?()
        #endif
    }

    /// A post-offload refresh is waiting out the chain or running its pass. Every slice of an auto-continued
    /// chain re-enters here; without this each would start its own wait. (Ported from DX23876 b1399282e.)
    private var postOffloadRefreshInFlight = false
    /// Uptime of the newest sync that called while the refresh was running, nil when none did. Whether its
    /// rows are already in that refresh is `PostBackfillPacing.rerunOwed`.
    private var postOffloadRefreshPendingAt: TimeInterval?

    private func refreshAfterCompletedBackfill() async {
        if postOffloadRefreshInFlight {
            postOffloadRefreshPendingAt = ProcessInfo.processInfo.systemUptime
            return
        }
        postOffloadRefreshInFlight = true
        let readStartedAt = await refreshAfterCompletedBackfillOnce()
        // Release before the follow-up, so it runs its own wait. Bounded: a re-arm needs a further slice.
        postOffloadRefreshInFlight = false
        let pendingAt = postOffloadRefreshPendingAt
        postOffloadRefreshPendingAt = nil
        if PostBackfillPacing.rerunOwed(latestCallAt: pendingAt, readStartedAt: readStartedAt,
                                        lastChunkAt: live.lastBackfillChunkAt) {
            await refreshAfterCompletedBackfill()
        } else if pendingAt != nil {
            live.append(log: "Backfill: a sync that ended during the wait is already in this refresh")
        }
    }

    /// Returns the uptime at which the wait ended and the reads began.
    private func refreshAfterCompletedBackfillOnce() async -> TimeInterval {
        // Wait for the chunks to stop arriving before scoring. `lastSyncedAt` is stamped once per offload
        // SESSION and an auto-continued chain is many sessions, so the two-second debounce that calls this
        // fired seconds into a ten-minute chain and scored a night missing hours, which then went to the
        // widget and Apple Health (DX's log, 22 Nov 2026). The wait is on the chunks (`PostBackfillPacing`).
        let waitStartedAt = ProcessInfo.processInfo.systemUptime
        while PostBackfillPacing.keepWaiting(now: ProcessInfo.processInfo.systemUptime,
                                             waitStartedAt: waitStartedAt,
                                             lastChunkAt: live.lastBackfillChunkAt) {
            try? await Task.sleep(nanoseconds: UInt64(PostBackfillPacing.pollSeconds * 1_000_000_000))
        }
        let readStartedAt = ProcessInfo.processInfo.systemUptime
        #if os(iOS)
        // A strap sync wakes the app in the background many times a day: a chance to look for a new Aura
        // build without the app being opened (six-hour gate inside).
        UpdateCheckBackgroundTask.lookIfDue()
        #endif
        // The pack often went on before this link came up; its edges are banked by now (see LiveState.chargeEdge).
        if live.connected, !live.chargeEdgeSeen {
            let since = Int(Date().timeIntervalSince1970) - 6 * 3600
            live.seedChargeEdges(await repo.chargeEdges(since: since))
        }
        // Nothing new came off the strap: the refresh, the scoring and the Health write would all repeat themselves.
        let fingerprint = try? await repo.storeHandle()?.analysisFingerprint()
        if let fingerprint, fingerprint == lastSyncFingerprint, !RescoreBackgroundScheduler.isRescoreOwed {
            live.append(log: "Backfill: nothing new, skipping refresh and scoring")
            // The counts are the same; only a new day moves the wear streak's week.
            await WearDays.shared.make(repo: repo, syncedThrough: live.lastSyncedAt.map(Date.init(timeIntervalSince1970:)),
                                       backfilling: live.backfilling,
                                       onlyIfNewDay: true)
            return readStartedAt
        }
        lastSyncFingerprint = fingerprint
        PhoneActivity.countSync()
        live.append(log: "Backfill: refreshing dashboard cache from completed sync")
        await repo.refresh(days: 120)
        // Score the freshly-offloaded raw data RIGHT NOW rather than waiting for the next 15-minute
        // analyzeRecent tick , otherwise a just-synced night's Charge / Effort / Rest can take up to
        // 15 minutes to appear on a strap-only (no-import) dashboard. analyzeRecent no-ops if a tick is
        // already running and refreshes the dashboard itself once the new scores persist. (PR #218)
        // #1196/#1146: `skipIfUnchanged` gates THIS post-offload pass on the complete raw-input fingerprint — an empty/
        // duplicate offload (nothing new banked, common on a flapping link) skips the whole-window rescore
        // instead of churning it, which was surfacing as a Trends/streak "0 days" flicker. Only this
        // post-offload caller opts in; every other analyzeRecent path still forces unconditionally.
        // #1538: this offload routinely completes while the app is BACKGROUNDED — it stays alive as a
        // bluetooth-central to receive the offload at all — and the pass is all-or-nothing, so on a heavy
        // install iOS suspends the process minutes before it can finish and every scored night is lost.
        // Worse, the watermark advances only on completion, so the next trigger still sees new data and
        // starts another doomed pass: a livelock that burned nearly eight minutes of CPU per attempt in
        // the #1538 report while never producing a score. Decide first whether this pass can finish here,
        // and hand it to a background-processing task when it cannot. A no-op on macOS, and on iOS a
        // foreground pass is never deferred.
        let todayIsScored = repo.days.last { $0.day == Repository.localDayKey(Date()) }?.recovery != nil
            || RescoreBackgroundScheduler.completedToday
        if !RescoreBackgroundScheduler.isBackgrounded,
           BackgroundWorkPolicy.skipForegroundRescore(secondsSinceLastPass: RescoreBackgroundScheduler.secondsSinceLastAttempt,
                                                      todayIsScored: todayIsScored, hot: PhoneActivity.hot) {
            // The 15-minute tick picks these readings up.
            live.append(log: "re-score: skipped, the last pass was moments ago and today is scored")
        } else if RescoreBackgroundScheduler.isBackgrounded,
                  BackgroundWorkPolicy.skipBackgroundRescore(secondsSinceLastPass: RescoreBackgroundScheduler.secondsSinceLastAttempt,
                                                             todayIsScored: todayIsScored, nightWanted: PhoneActivity.nightWanted,
                                                             hot: PhoneActivity.hot) {
            // In the background the next sync after the spacing scores these; opening the app scores at once.
            live.append(log: "re-score: background, waiting out the 15-minute spacing")
        } else {
        await RescoreBackgroundScheduler.run(passInProgress: intelligence.computing,
                                             log: { [live] line in live.append(log: line) }) {
            await intelligence.analyzeRecent(skipIfUnchanged: true)
        }
        }
        await refreshV5Signals()
        #if os(iOS)
        // #980: a strap backfill routinely completes while the app is BACKGROUNDED (it runs as a
        // bluetooth-central, so it stays alive to receive the offload). The only other widget-publish
        // sites are gated on scenePhase == .active, so a background sync would rescore today's data but
        // never rewrite the shared App-Group snapshot or call WidgetCenter.reloadAllTimelines — the
        // widget kept showing yesterday's numbers. Publishing here, on the real "new data landed"
        // signal, pushes the fresh snapshot to the home-screen widget without needing a foreground.
        await WidgetSnapshot.publish(from: self)
        // #1021: same reasoning as the widget publish above, for Apple Health. The only automatic
        // write-back ran on scenePhase == .active, in the same block that KICKS this offload - so it
        // raced the data it was meant to publish and last night's sleep reached Health an app-open late.
        // Set by StrandiOSApp; nil on macOS and in tests, where there is no bridge.
        await healthWriteBack?()
        #endif
        // Last, after the data the wearer opens Aura for: the strap page's wear streak, counted for the new days only.
        let wearBefore = WearDays.shared.revision
        await WearDays.shared.make(repo: repo, syncedThrough: live.lastSyncedAt.map(Date.init(timeIntervalSince1970:)),
                                   backfilling: live.backfilling)
        #if os(iOS)
        // The band went on (or stayed off): the evening streak warning reads the new days, after the sync returns.
        if WearDays.shared.revision != wearBefore { Task { [repo] in await AuraNotices.replanStreak(repo: repo) } }
        #endif
        return readStartedAt
    }

    #if os(iOS)
    /// New Fitbit readings came in, while Aura was closed or, for a Fitbit worn without a strap, on opening it or a
    /// pull on Today: score them now or owe the pass, as after a strap sync, and redraw the widgets.
    func scoreAfterFitbitRead() async {
        await RescoreBackgroundScheduler.run(passInProgress: intelligence.computing,
                                             log: { [live] line in live.append(log: line) }) {
            await intelligence.analyzeRecent(skipIfUnchanged: true)
        }
        await WidgetSnapshot.publish(from: self)
    }

    /// Move the "strap hasn't synced" reminder three hours on, or withdraw it when its switch is off. Called on
    /// every completed sync and whenever Noop comes on screen or leaves it (`SyncReminderPolicy`).
    func rearmSyncReminder() {
        SyncReminder.rearm(enabled: behavior.syncReminder, lastSyncedAt: live.lastSyncedAt,
                           log: { [live] line in live.append(log: AppModel.stamped(line)) })
    }
    #endif

    /// Fold a fresh reading into the smoothing window and republish a stable bpm.
    /// Prefers the strap's reported HR; falls back to 60000/R-R. Clamps to a plausible
    /// 30–220 range (rejects 0 / garbage spikes) and publishes the window MEDIAN.
    private func ingestHR(heartRate: Int?, rr: [Int]) {
        var inst: Double?
        if let hr = heartRate, hr >= 30, hr <= 220 {
            inst = Double(hr)
        } else if let rr = rr.last, rr > 0 {
            let v = 60_000.0 / Double(rr)
            if v >= 30, v <= 220 { inst = v }
        }
        guard let inst else {
            // #39: when the live source is gone (disconnect blanks heartRate AND rr), drop the stale
            // median so screens that now prefer `bpm` fall through to "," instead of freezing on the
            // last value. Mirrors Android (_bpm = null on disconnect). A transient out-of-range sample
            // with the link still up (heartRate or rr still present) keeps the last median.
            if heartRate == nil && rr.isEmpty { resetSmoothing() }
            return
        }
        let now = Date()
        hrWindow.append((now, inst))
        hrWindow.removeAll { now.timeIntervalSince($0.t) > 10 }   // ~10s window
        if hrWindow.count > 40 { hrWindow.removeFirst(hrWindow.count - 40) }
        let vals = hrWindow.map(\.v).sorted()
        // live perf: only republish when the SMOOTHED value actually changes. ingestHR fires on every
        // heartRate AND rr update (~1–3 Hz), but the median is stable across most of them , an
        // unconditional assign re-renders every bpm observer (Live, menu bar, widgets) for nothing.
        let smoothed = vals.isEmpty ? nil : Int(vals[vals.count / 2].rounded())
        if bpm != smoothed { bpm = smoothed }
        captureWorkoutSample()
        evaluateStress()
    }

    // MARK: - Manual workout tracking

    /// Begin a manually-tracked workout for the named `sport` (the picker passes the chosen catalogue
    /// name; callers that don't pick a sport get the catalogue default "Other", parity with Android's
    /// `startWorkout(sport:)`). The active card on Live then shows elapsed time, live HR and strain
    /// building; End scores + saves it under this sport. Confirms with a single buzz. (#519)
    func startWorkout(sport: String = WorkoutCatalog.defaultSportName, targetZone: Int? = nil,
                      goal: CardioGoal? = nil) {
        guard activeWorkout == nil else { return }
        lastWorkout = nil
        let name = sport.trimmingCharacters(in: .whitespaces)
        let resolved = name.isEmpty ? WorkoutCatalog.defaultSportName : name
        let started = Date()
        // Validated rather than trusted: a zone outside 1...5 is no target at all, and storing it would
        // let the live readout ask for a band the zone set does not have.
        let validatedTarget = targetZone.flatMap { (1...5).contains($0) ? $0 : nil }
        activeWorkout = ActiveWorkout(start: started, sport: resolved, targetZone: validatedTarget,
                                      goal: goal.flatMap { $0.isValid ? $0 : nil })
        zoneTrainingTargetZone = validatedTarget
        ZoneTrainingPrefs.setLastTargetZone(validatedTarget)
        // #524: arm GPS route recording for a distance-type sport (run / ride / walk / hike), mirroring
        // Android, which defaults GPS on for `isDistanceSport`. Manual-first / opt-in: only these sports
        // record a route, and the recorder still captures nothing unless the user grants When-In-Use
        // location (and on a Mac with no GPS it stays empty) , the session always banks HR + Effort
        // regardless. A non-distance sport (yoga, strength) never touches location at all.
        activeWorkoutIsGps = WorkoutCatalog.sport(named: resolved)?.isDistanceSport ?? false
        if activeWorkoutIsGps {
            gpsRecorder.start(startMs: Int64(started.timeIntervalSince1970 * 1000), sport: resolved)
            armAutoPause(sport: resolved)
        }
        // Make the session durable from the first instant (#529): persist it now so an OS kill right
        // after Start , before any HR sample lands , can still be rehydrated + ended on relaunch.
        persistActiveWorkout()
        buzz(loops: 1, gate: HapticPrefs.workout)
    }

    /// Persist the in-flight manual workout to `UserDefaults` so it survives the app being killed mid-
    /// session (#529). Called on start, pause, resume, goal and zone changes, when Aura goes to the background
    /// or is about to quit, and at most every 30 s while samples arrive, so a kill loses at most 30 s of live
    /// samples (9 Dec 2026). A no-op when nothing is running. The Apple
    /// analogue of Android's `persistNonGpsWorkout`. A distance workout records a route as well, and its
    /// fixes are banked separately by `ActiveRouteStore`: keeping them out of here is what lets this stay
    /// a small write instead of rewriting a growing route on every beat.
    func persistActiveWorkout() {
        guard let w = activeWorkout else { return }
        lastWorkoutSaveSec = Int(Date().timeIntervalSince1970)
        ActiveWorkoutPersistence.store(
            ActiveWorkoutPersistence.Snapshot(
                startSec: Int(w.start.timeIntervalSince1970),
                sport: w.sport,
                samples: w.samples,
                avgHr: w.avgHr,
                peakHr: w.peakHr,
                liveStrain: w.liveStrain,
                targetZone: w.targetZone,
                pausedAtSec: w.pausedAt.map { Int($0.timeIntervalSince1970) },
                pausedDurationSec: Int(w.pausedDuration),
                goal: w.goal, goalReached: w.goalReached ? true : nil, recoveryBand: w.recoveryBand))
    }

    /// When `persistActiveWorkout` last wrote, for the 30 s sample cadence.
    @ObservationIgnored private var lastWorkoutSaveSec: Int?

    /// If a manual workout was in flight when iOS killed the app, rebuild `activeWorkout` from the durable
    /// snapshot so reopening doesn't lose it , the session can still be ended + saved (#529). The Apple
    /// analogue of Android's `rehydrateActiveNonGpsWorkout`. No-op when a workout is already live (a live
    /// session wins over a stale snapshot) or nothing is stored. Called once from `init`.
    private func rehydrateActiveWorkout() {
        guard activeWorkout == nil, let snap = ActiveWorkoutPersistence.load() else { return }
        var w = ActiveWorkout(start: Date(timeIntervalSince1970: TimeInterval(snap.startSec)),
                              sport: snap.sport)
        w.samples = snap.samples
        w.bpmSum = snap.samples.reduce(0) { $0 + $1.bpm }
        w.avgHr = snap.avgHr
        w.peakHr = snap.peakHr
        w.liveStrain = snap.liveStrain
        w.targetZone = snap.targetZone
        w.recoveryBand = snap.recoveryBand
        w.pausedAt = snap.pausedAtSec.map { Date(timeIntervalSince1970: TimeInterval($0)) }
        w.pausedDuration = TimeInterval(snap.pausedDurationSec ?? 0)
        w.goal = snap.goal
        w.goalReached = snap.goalReached ?? false
        activeWorkout = w
        zoneTrainingTargetZone = w.targetZone

        // Rebuild the transient GPS lifecycle flag as well as the durable workout value. Without this,
        // a distance workout restored after an OS kill resumes as a non-GPS workout: Resume never
        // restarts CoreLocation and End never asks the recorder for its route. Re-arm from the original
        // start so newly captured fixes keep the workout's elapsed-time basis; leave a restored paused
        // session paused until the user explicitly resumes it.
        activeWorkoutIsGps = WorkoutCatalog.sport(named: snap.sport)?.isDistanceSport ?? false
        if activeWorkoutIsGps {
            gpsRecorder.restore(
                startMs: Int64(snap.startSec) * 1000,
                sport: snap.sport,
                pausedAtMs: snap.pausedAtSec.map { Int64($0) * 1000 },
                pausedDurationMs: Int64(snap.pausedDurationSec ?? 0) * 1000
            )
            armAutoPause(sport: snap.sport)
        }
    }

    /// Set, change or clear the running session's goal. A new goal can be reached again.
    func setWorkoutGoal(_ goal: CardioGoal?) {
        guard var w = activeWorkout else { return }
        w.goal = goal.flatMap { $0.isValid ? $0 : nil }
        w.goalReached = false
        activeWorkout = w
        persistActiveWorkout()
        checkWorkoutGoal()
    }

    /// Set or clear the zone the running session coaches toward. The zone coach takes it from the next
    /// reading, with the same push / ease-off / back-in-zone buzzes as a zone chosen at the start.
    func setWorkoutTargetZone(_ zone: Int?) {
        guard var w = activeWorkout else { return }
        w.targetZone = zone.flatMap { (1...5).contains($0) ? $0 : nil }
        if w.targetZone != nil { w.recoveryBand = nil }
        activeWorkout = w
        zoneTrainingTargetZone = w.targetZone
        ZoneTrainingPrefs.setLastTargetZone(w.targetZone)
        persistActiveWorkout()
    }

    /// Guards the running session with the band today's recovery sets, or stops guarding it. It takes the place
    /// of a target zone: two bands would buzz against each other.
    func setWorkoutRecoveryBand(_ band: RecoveryBand?) {
        guard var w = activeWorkout, w.recoveryBand != band else { return }
        w.recoveryBand = band
        if band != nil { w.targetZone = nil; zoneTrainingTargetZone = nil }
        activeWorkout = w
        persistActiveWorkout()
    }

    /// How far the running session is toward its goal, 0…1, or nil without one.
    func workoutGoalProgress(at now: Date = Date()) -> Double? {
        guard let w = activeWorkout, let goal = w.goal else { return nil }
        return goal.progress(elapsedSeconds: w.elapsed(at: now), meters: gpsRecorder.distanceM)
    }

    /// Announces a reached goal once: a long double buzz on the strap, one pulse on the Fitbit (all it has,
    /// at the wearer's own strength) and a success tap on the phone. Each band Aura can reach gets its own.
    /// Runs on every captured reading and from the live screen's clock, so it lands within a second either way.
    func checkWorkoutGoal(at now: Date = Date()) {
        guard var w = activeWorkout, !w.isPaused, !w.goalReached,
              let p = workoutGoalProgress(at: now), p >= 1 else { return }
        w.goalReached = true
        activeWorkout = w
        persistActiveWorkout()
        buzz(loops: 3, gate: HapticPrefs.workout)
        #if os(iOS)
        // Both may be worn: `buzz` above gave the Fitbit its pulse only without a strap on the wrist.
        if FitbitLiveLink.shared.strapTakesBuzz, HapticPrefs.enabled(HapticPrefs.workout),
           FitbitAlarm.buzzes(strapBuzzes: false) { FitbitAirLink.shared.buzz() }
        #endif
        NotificationCenter.default.post(name: Self.workoutGoalReached, object: nil)
    }

    static let workoutGoalReached = Notification.Name("noop.workout.goalReached")

    /// Watch a GPS session on every fix: for stops, when its sport's auto-pause switch is on, and for the
    /// next split to speak, when voice cues are on.
    private func armAutoPause(sport: String) {
        gpsRecorder.onSpeed = { [weak self] v, t in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.autoPause.speed(v, at: t)
                if let w = self.activeWorkout, !w.isPaused {
                    self.voiceCues.progress(meters: self.gpsRecorder.distanceM,
                                            activeSeconds: TimeInterval(w.elapsed(at: Date())),
                                            bpm: w.samples.last?.bpm)
                }
            }
        }
        autoPause.arm(sport: sport) { [weak self] event in self?.applyAutoPause(event) }
        voiceCues.arm()
    }

    /// Stop or restart the session's clock and route for auto-pause. A pause the wearer made is never undone.
    private func applyAutoPause(_ event: AutoPause.Event) {
        guard var w = activeWorkout, activeWorkoutIsGps else { return }
        switch event {
        case .pause:
            guard !w.isPaused else { return }
            w.pausedAt = Date()
            gpsRecorder.hold()
            voiceCues.paused(true)
        case .resume:
            guard let pausedAt = w.pausedAt, gpsRecorder.holding else { return }
            w.pausedDuration += Date().timeIntervalSince(pausedAt)
            w.pausedAt = nil
            gpsRecorder.release()
            voiceCues.paused(false)
        }
        activeWorkout = w
        persistActiveWorkout()
    }

    func toggleWorkoutPause() {
        autoPause.resetAfterManual()
        guard var w = activeWorkout else { return }
        if let pausedAt = w.pausedAt {
            w.pausedDuration += Date().timeIntervalSince(pausedAt)
            w.pausedAt = nil
            if activeWorkoutIsGps { gpsRecorder.resume(); voiceCues.paused(false) }
        } else {
            w.pausedAt = Date()
            if activeWorkoutIsGps { gpsRecorder.pause(); voiceCues.paused(true) }
        }
        activeWorkout = w
        persistActiveWorkout()
    }

    /// Abort the active session without saving a workout.
    func discardWorkout() {
        guard activeWorkout != nil else { return }
        activeWorkout = nil
        if activeWorkoutIsGps { gpsRecorder.stop() }
        autoPause.disarm()
        voiceCues.disarm()
        activeWorkoutIsGps = false
        ActiveWorkoutPersistence.clear()
        lastWorkout = nil
    }

    /// Shortest live session worth keeping. Below this a start/stop is an accident, not training (#2278).
    static let minimumWorkoutSeconds: TimeInterval = 60

    /// Whether a finished live session is too short to save.
    ///
    /// A named predicate rather than an inline comparison so the boundary is pinned by a test and so the
    /// Android twin has one thing to mirror. Exactly `minimumWorkoutSeconds` is KEPT: a wearer who logs a
    /// deliberate one-minute effort gets to keep it, and the discard is for what falls short of that.
    nonisolated static func isTooShortToSave(elapsedSeconds: TimeInterval) -> Bool {
        elapsedSeconds < minimumWorkoutSeconds
    }

    /// Finish the active workout: finalize the GPS route (#524), score the captured HR window, and save it
    /// as a `WorkoutRow`. An explicitly recorded session still saves its measured duration when the
    /// strap supplies no HR and GPS supplies no route; it must not vanish merely because sensors were
    /// unavailable. In that case physiological metrics and distance remain absent. Under a minute is an
    /// accident and is not kept (#2278). Double-buzz confirms.
    func endWorkout() {
        guard let w = activeWorkout else { return }
        activeWorkout = nil
        let wasGps = activeWorkoutIsGps
        activeWorkoutIsGps = false
        // Drop the durable snapshot the instant the session ends , whether it saves below or is discarded
        // as too-short , so a relaunch never rehydrates an already-finished session (#529).
        ActiveWorkoutPersistence.clear()
        // #524: finalize the GPS route. Stop the recorder and take its captured route , it kept
        // accumulating from CoreLocation independently of the HR window. `capturedRoute()` is nil unless
        // ≥2 points actually landed (honest: no route, no distance, when nothing was captured , e.g. a
        // Mac with no GPS, or denied permission). A non-GPS session never armed the recorder.
        var route: WorkoutRoute?
        if wasGps {
            gpsRecorder.stop()
            autoPause.disarm()
            voiceCues.disarm()
            route = gpsRecorder.capturedRoute()
        }
        let samples = w.samples
        let end = Date()
        // A session under a minute is a start/stop the wearer did not mean to keep, and it was the thing
        // that made deletion feel broken: the list filled with 5-30 second entries (#2278). Discarded HERE,
        // at save, rather than retained and pruned later, which is the whole difference between dropping
        // something that never had training data in it and deleting a wearer's history. NOOP has no server
        // and no cloud copy, so a later prune would be irreversible; this is not, because nothing with real
        // data is ever removed.
        //
        // Sits after the sample/route gate above so that gate's meaning is unchanged: a 30-second session
        // can easily carry two HR samples and would otherwise have been saved.
        let elapsed = w.elapsed(at: end)
        if Self.isTooShortToSave(elapsedSeconds: elapsed) {
            // Drop the route too: keeping a polyline for a session that was never saved would orphan it in
            // RouteStore under a natural key no row claims.
            lastWorkout = nil
            return
        }
        let avg = samples.isEmpty ? nil
            : Int((Double(samples.map(\.bpm).reduce(0, +)) / Double(samples.count)).rounded())
        let peak = w.savedPeak
        // #983: score the SAVED workout with the wearer's measured resting HR, not the hardcoded
        // default of 60. %HRR is (bpm - resting) / (max - resting), so the default moves every zone
        // boundary — at 136 bpm with maxHR 190 it is the difference between zone 1 and zone 2. Today's
        // Effort and the manual rescore (#972) already thread this, so the stored number used to
        // disagree with its own re-score. Read once here, at save time; the live readout during the
        // session is a transient running estimate and deliberately left alone.
        let restingHR = repo.today?.restingHr.map(Double.init) ?? StrainScorer.defaultRestingHR
        let strain = samples.count >= 2
            ? StrainScorer.strain(samples, maxHR: Double(profile.hrMax),
                                  restingHR: restingHR,
                                  method: PuffinExperiment.effortMethod.forWorkout, sex: profile.sex) : nil
        // Estimate calories from the captured HR window (same Keytel/Harris–Benedict model the
        // auto-detector uses) so a manual session shows energy too, not just duration/strain. (#117)
        let up = UserProfile(weightKg: profile.weightKg, heightCm: profile.heightCm,
                             age: Double(profile.age), sex: profile.sex)
        let kcal = samples.count >= 2
            // #983: same measured resting HR as the strain above, not nil. The calories model's
            // active-vs-resting threshold sits at resting + `Calories.activeHRRFraction` of the reserve, so the default silently shifts what
            // counts as active — and #972 already threads it in the rescore path, so leaving it nil here
            // meant a saved workout's kcal disagreed with its own re-score just as its Effort did.
            ? Calories.estimateBoutCalories(samples, profile: up, hrmax: Double(profile.hrMax),
                                            restingHR: restingHR).0
            : 0
        let startTs = Int(w.start.timeIntervalSince1970)
        let row = WorkoutRow(
            startTs: startTs, endTs: Int(end.timeIntervalSince1970),
            sport: w.sport, source: "manual", durationS: w.elapsed(at: end),
            energyKcal: kcal > 0 ? kcal : nil, avgHr: avg, maxHr: peak, strain: strain,
            // GPS distance rides the shared row so the Workouts list / detail show it like any other
            // distance workout; the polyline itself is persisted alongside in RouteStore (the shared
            // WorkoutRow has no route column on Apple). Only a real route sets distance , honest ",".
            distanceM: route?.distanceM, zonesJSON: nil, notes: nil, steps: nil, kcalTyped: nil, avgHrTyped: nil)
        // Persist the route polyline under the row's natural key so WorkoutDetailView can draw it. On
        // device only; mirrors the moments / sleepMarks UserDefaults persistence. (#524)
        if let route { RouteStore.store(route, startTs: startTs, sport: w.sport) }
        lastWorkout = row
        buzz(loops: 2, gate: HapticPrefs.workout)
        // Held until the store confirms it: the in-flight snapshot is already gone, so a failed write
        // used to lose the session. A row still pending is written again on the next launch.
        PendingWorkoutSaves.add(row)
        Task { [weak self] in
            await self?.savePendingWorkouts()
        }
    }

    /// Write every finished session still waiting for the store, dropping each only once its upsert
    /// succeeds. Called after a session ends and once at launch.
    func savePendingWorkouts() async {
        let pending = PendingWorkoutSaves.all()
        guard !pending.isEmpty, let store = await repo.storeHandle() else { return }
        var saved = 0
        for row in pending {
            do {
                try await store.upsertWorkouts([row], deviceId: deviceId)
                PendingWorkoutSaves.remove(row)
                saved += 1
                // Fitness re-reads on this; the name is shared with the iOS Fitness model.
                NotificationCenter.default.post(name: Notification.Name("noop.fitness.changed"), object: nil)
            } catch {
                live.append(log: "Workout save failed, kept to retry: \(row.sport) at \(row.startTs) — \(error.localizedDescription)")
            }
        }
        if saved > 0 { await repo.refresh() }
    }

    /// Append the current smoothed `bpm` to the active workout and recompute its running strain. Called
    /// from `ingestHR` on every fresh sample; a no-op when no workout is running.
    private func captureWorkoutSample() {
        guard var w = activeWorkout, !w.isPaused, let hr = bpm else { return }
        // A second that already has its sample moves only the peak: publish that, and skip the rescore and the
        // snapshot (the next snapshot carries the peak).
        let peakBefore = w.peakHr
        guard w.recordSample(HRSample(ts: Int(Date().timeIntervalSince1970), bpm: hr)) else {
            if w.peakHr != peakBefore { activeWorkout = w }
            return
        }
        w.peakHr = max(w.peakHr, hr)
        w.avgHr = w.runningAvgHr
        w.liveStrain = runningStrain.strain(w.samples, maxHR: Double(profile.hrMax),
                                            method: PuffinExperiment.effortMethod.forWorkout, sex: profile.sex) ?? 0
        activeWorkout = w
        // Re-snapshot the durable session so a kill keeps the accumulated HR window (#529), at most every 30 s.
        if ActiveWorkoutPersistence.isSampleSaveDue(lastSavedSec: lastWorkoutSaveSec,
                                                    nowSec: Int(Date().timeIntervalSince1970)) {
            persistActiveWorkout()
        }
        checkWorkoutGoal()
    }

    /// Drop the smoothing window and blank the hero number so a resume / re-attach shows ","
    /// until a genuinely fresh sample arrives, instead of republishing the stale pre-gap median.
    /// Called on Live-tab entry / manual Start HR (see `startRealtimeHR`), NOT on the 30s keep-alive
    /// re-arm , so steady-state smoothing is untouched. Fixes #46 (HR jumped to a stale ~100 on
    /// reopen, then "slowly came back down" as fresh low samples refilled the window).
    func resetSmoothing() {
        hrWindow.removeAll()
        bpm = nil
    }

    /// The unit-tested `StressOnsetDetector` decides whether to offer a 60-s guided breath. On a fresh,
    /// non-metabolic HRV dip while the user is still, it fires a single confirming buzz and posts a
    /// passive nudge to `stressNudgeCenter`. The detector carries replay-safe state (de-dup + slow
    /// baseline + rate limit), persisted via `BiofeedbackPrefs` so a relaunch can't re-fire. Honest /
    /// non-clinical: "stress" is an autonomic proxy vs the user's own baseline, never a diagnosis.
    private func evaluateStress() {
        // Once per R-R packet. `ingestHR` runs from both the heart-rate and the R-R sink, so a packet reached
        // this once or twice, its intervals entered `rrBuf` as often, and the detector's slow baseline
        // advanced on every call rather than every packet.
        guard stressPackets.isNew(live.rrSeq) else { return }
        let fresh = live.rr.filter { $0 > 300 && $0 < 2000 }   // plausible R-R (30–200 bpm)
        guard !fresh.isEmpty else { return }
        rrBuf.append(contentsOf: fresh)
        if rrBuf.count > 120 { rrBuf.removeFirst(rrBuf.count - 120) }

        // Inert unless the master toggle is on; the engine owns every gate (auto-nudge, exercise gate,
        // quiet hours, rate limit, edge).
        let cfg = BiofeedbackPrefs.stressConfig()
        guard cfg.enabled, live.bonded, live.worn else { return }
        let decision = StressOnsetDetector.evaluate(
            rrBuffer: rrBuf,
            currentHR: bpm.map(Double.init),
            recentMotionG: nil,   // wrist gravity is offloaded + lags live; the resting-HR band is the gate
            sessionActive: stressNudgeCenter.pending != nil,   // never stack a fresh nudge over a live one
            state: stressState,
            config: cfg,
            nowSec: Int(Date().timeIntervalSince1970),
            tzOffsetSec: TimeZone.current.secondsFromGMT())
        stressState = decision.nextState
        BiofeedbackPrefs.saveStressState(decision.nextState)
        guard decision.shouldNudge else { return }
        if canBuzz { buzz(loops: UInt8(clamping: decision.buzzLoops)) }
        stressNudgeCenter.present(fastRMSSD: decision.fastRMSSD, baselineRMSSD: decision.baselineRMSSD)
        live.append(log: "Stress check-in , HRV dipped while still")
    }

    /// Whether the encrypted channel is up so a confirming buzz can actually fire (the command
    /// characteristic is gated on bond; an un-encrypted live-HR-only link can't buzz).
    private var canBuzz: Bool { live.bonded && live.encryptedBond }

    /// Start scanning for the strap. When no model is given, use the one the user
    /// picked (persisted under "selectedWhoopModel"), so every scan entry point ,
    /// Live, onboarding, the menu bar, Settings , honours the same choice.
    func scan(model: WhoopModel? = nil) {
        let chosen = model
            ?? UserDefaults.standard.string(forKey: "selectedWhoopModel").flatMap(WhoopModel.init(rawValue:))
            ?? .whoop4
        ble.connect(model: chosen)
    }
    func disconnect() { ble.disconnect() }
    /// Restart the connected strap (user-initiated, confirmation-gated in DevicesView). Non-destructive —
    /// the strap keeps its data and re-advertises after boot; NOOP auto-reconnects. See BLEManager.rebootStrap().
    func rebootStrap() { ble.rebootStrap() }
    /// Send one WHOOP 4.0 reboot-probe candidate (Test Centre → Connection, 4.0 only). Confirmation-gated
    /// in DevicesView; finds the real 4.0 reboot frame when the production one is ignored (#235).
    func rebootProbe(_ variant: RebootProbeVariant) { ble.rebootProbe(variant) }

    /// #592 read-only extended-battery opcode probe (Devices → strap menu, Test Centre → Connection gated).
    func probeExtendedBatteryInfo() { ble.probeExtendedBatteryInfo() }
    func clearExtendedBatteryProbe() { ble.clearExtendedBatteryProbe() }

    // #690: read-only body-location/status probe (0x54). User-initiated, Test-Centre-gated in DevicesView.
    func probeBodyLocationAndStatus() { ble.probeBodyLocationAndStatus() }
    func clearBodyLocationProbe() { ble.clearBodyLocationProbe() }

    // #761: READ-ONLY feature-flag ENUMERATION probe (117/118) — reads the flag NAMES the strap's firmware
    // knows and writes nothing. User-initiated, Test-Centre-gated in DevicesView.
    func probeFeatureFlags() { ble.probeFeatureFlags() }
    func clearFeatureFlagProbe() { ble.clearFeatureFlagProbe() }

    // WHOOP MG ECG ("Labrador") experimental probe. Every entry point is user-initiated and
    // confirmation-gated in DevicesView, and BLEManager gates the sends again on the Experimental opt-in
    // plus a positively-identified MG. Unvalidated instrumentation, never a medical measurement.
    /// True only for a POSITIVELY identified WHOOP MG — the gate the ECG UI is offered behind.
    var isWhoop5MG: Bool { ble.isWhoop5MG }
    /// PERSISTENT strap write, deliberately its own action rather than part of the start flow.
    func ecgSelectWrist(_ wrist: Whoop5Ecg.WristSelection) { ble.ecgSelectWrist(wrist) }
    func ecgStartCapture() { ble.ecgStartCapture() }
    /// `reportsResult: false` for the Settings-toggle path, so switching the experiment off doesn't pop
    /// the Devices result sheet from another screen.
    func ecgStopCapture(reportsResult: Bool = true) { ble.ecgStopCapture(reportsResult: reportsResult) }
    func clearEcgProbe() { ble.clearEcgProbe() }
    /// True once a start has been sent this session and no stop has completed — keeps the Stop control
    /// reachable even after the opt-in has been switched back off.
    var ecgMayBeRunning: Bool { ble.ecgMayBeRunning }
    // #103: READ-ONLY device-config READ probe (121/128) — asks the strap for a key's VALUE, the
    // follow-up to #761's key-NAME enumeration. Writes nothing. User-initiated, Test-Centre-gated in
    // DevicesView.
    func probeDeviceConfigValues() { ble.probeDeviceConfigValues() }
    func clearDeviceConfigProbe() { ble.clearDeviceConfigProbe() }

    // MARK: - Add-a-device wizard (WHOOP present-scan + register/activate)
    //
    // Thin pass-throughs over BLEManager's EXISTING public present-scan surface so the wizard never
    // references BLEManager directly (mirrors `scan()` / `disconnect()`). The wizard observes
    // `ble.discoveredWhoops` for the WHOOP families and runs its own `StandardHRSource` for generic
    // straps , see AddDeviceWizard.

    /// True when the selected/connected strap is a WHOOP 5/MG. A thin window onto `BLEManager.isWhoop5`
    /// (its `selectedModel` is private) so a view can branch on the strap generation without reaching into
    /// the BLE layer. #864: the Smart-alarm card uses this to give a 5/MG owner the honest "saved but NOT
    /// armed until Experimental is on" copy, instead of hardcoding WHOOP 4.0. Mirrors the Android
    /// `LiveState.whoop5Detected` field the equivalent screen reads.
    var whoop5Detected: Bool { ble.isWhoop5 }

    /// Point the WHOOP scan at a specific family, then present nearby straps WITHOUT auto-connecting.
    /// `prepareForModelSwitch()` first clears any sticky bond/connection so the engine is idle, then
    /// `connect(model:)` selects the family + installs its framing (it sets the engine's private
    /// `selectedModel`, which `scanForWhoops()` scans for), and the immediate `scanForWhoops()` takes
    /// over the central in present-mode (it `stopScan()`s the connect's scan and re-arms a duplicate-
    /// allowing present scan). The persisted `selectedWhoopModel` is updated too, so a later real
    /// connect to the chosen strap targets the right family. All via existing public methods.
    func presentWhoopScan(model: WhoopModel) {
        UserDefaults.standard.set(model.rawValue, forKey: "selectedWhoopModel")
        ble.prepareForPresentScan(model: model) // idle for a family switch, but KEEP a live same-family bond (#74)
        ble.connect(model: model)             // select the family (sets engine selectedModel + framing)
        ble.scanForWhoops()                   // take over the central, present nearby straps only
    }

    /// End the WHOOP present-scan (idempotent). Call on leaving the wizard's pick step / on dismiss.
    func stopWhoopScan() { ble.stopWhoopScan() }

    /// Register a paired device and (optionally) make it the active one. The Add-a-device wizard's
    /// single write path: `add` upserts the row, and when `makeActive` is true `setActive` promotes it
    /// (the SourceCoordinator reacts to the active-device change and connects). No-op if the registry
    /// hasn't been wired yet (pre store-open) , the wizard is only reachable once it has.
    func registerDevice(_ device: PairedDevice, makeActive: Bool) {
        guard let registry = deviceRegistry else { return }
        // A strap the registry already knows (paired again after "Forget", or the strap the seed adopted)
        // folds onto its existing row, so activate the id `add` returns, not `device.id`.
        let id = registry.add(device)
        if makeActive {
            // `setActive` republishes `registry.$activeDeviceId`, which the read-spine subscription
            // (`readSpineCancellable`, wired in `wireSourceCoordinator`) observes and re-points the reads
            // off, so the dashboard follows a re-add without a one-shot call here. The explicit adopt below
            // is kept as a belt-and-braces immediate re-point (idempotent, so it's a safe no-op once the
            // subscription has also fired).
            let wasActive = registry.activeDeviceId
            registry.setActive(id)
            // Folded onto the row that was already active: the id did not change, so nothing republished.
            // Hand the coordinator the pairing itself, so the strap connects as a new pairing does.
            if id != device.id, wasActive == id { sourceCoordinator?.activeDeviceChanged(to: id) }
            Task { [weak self] in await self?.adoptActiveDevice(id) }
        }
    }

    #if os(iOS)
    /// Materialize Apple Health as a device and update the source that feeds Today.
    /// Only replaces the seeded WHOOP row while it is still a placeholder with no strap and no data;
    /// a physical or user-selected source always keeps priority.
    /// `changedSince`: the earliest time the pass could have written, so the refresh reads only that window
    /// (`Repository.refresh(changedSince:)`); nil reads all history.
    func refreshAfterAppleHealthSync(authorized: Bool, changedSince: Date? = nil, now: Date = Date()) async {
        func refresh() async {
            if let changedSince { await repo.refresh(changedSince: changedSince) } else { await repo.refresh() }
        }
        await wireSourceCoordinator()
        guard let registry = deviceRegistry, let store = await repo.storeHandle() else {
            await refresh()
            return
        }

        let current = registry.devices.first(where: { $0.id == registry.activeDeviceId })
        var currentHasRecentData = false
        if let current {
            let range = AppleWatchDevice.recentDayRange(now: now)
            let cutoff = Int(now.timeIntervalSince1970) - AppleWatchDevice.recentWindowDays * 86_400
            let latestHR = (try? await store.latestHRSampleTs(deviceId: current.id)) ?? nil
            let recentDaily = (try? await store.dailyMetrics(
                deviceId: current.id, from: range.from, to: range.to)) ?? []
            currentHasRecentData = (latestHR ?? 0) >= cutoff || !recentDaily.isEmpty
        }

        await AppleWatchDevice.registerIfAuthorized(
            registry: registry, store: store, authorized: authorized, now: now)
        guard registry.devices.contains(where: { $0.id == AppleWatchDevice.deviceId }) else {
            await refresh()
            return
        }

        if AppleWatchDevice.shouldAutoActivate(
            current: current, currentHasRecentData: currentHasRecentData, devices: registry.devices,
            strapLinked: UserDefaults.standard.string(forKey: BLEManager.lastConnectedPeripheralKey) != nil) {
            registry.setActive(AppleWatchDevice.deviceId)
            await adoptActiveDevice(AppleWatchDevice.deviceId)
        } else if registry.activeDeviceId == AppleWatchDevice.deviceId {
            // Covers relaunches: the row was already active, but the read spine may still be initializing.
            await adoptActiveDevice(AppleWatchDevice.deviceId)
            await refresh()
        } else {
            await refresh()
        }
    }
    #endif

    /// How many on-screen surfaces currently want the realtime HR stream (the Live tab and the
    /// in-exercise LiveWorkoutView, which can be open at the same time , the workout sheet sits over
    /// Live, or is reached straight from the Workouts tab without Live ever appearing). The stream
    /// stays armed while ANY of them is visible, so a second surface arming it never disarms it out
    /// from under the first (#681 , a WHOOP 5/MG manual workout started without first opening Live got
    /// no live HR, so every sample was dropped and the session was silently discarded). Ref-counted to
    /// match Android's `realtimeWanters` (AppViewModel.requestRealtimeHr/releaseRealtimeHr).
    @ObservationIgnored private var realtimeWanters = 0

    /// A surface that shows live HR appeared. Arms the realtime stream on the 0→1 edge , and ONLY on
    /// that edge blanks the stale smoothing window (#46) so a resume shows "," until a fresh sample
    /// lands, never re-clearing an already-live window when a second concurrent HR surface opens. The
    /// keep-alive re-arm goes through `ble.startRealtime()` directly, NOT here, so steady-state is
    /// untouched. Each surface must balance this with exactly one `stopRealtimeHR()` on disappear.
    func startRealtimeHR() {
        if realtimeWanters == 0 {
            resetSmoothing()
            ble.startRealtime()
        }
        realtimeWanters += 1
    }
    /// A live-HR surface went away. Stops the realtime stream only when the last one leaves (1→0 edge);
    /// the lightweight 0x2A37 HR keeps recording regardless. Clamped at 0 so an unbalanced extra stop
    /// can't drive the count negative and wedge the stream off.
    func stopRealtimeHR() {
        realtimeWanters = max(0, realtimeWanters - 1)
        if realtimeWanters == 0 { ble.stopRealtime() }
    }

    /// Re-issue the BLE realtime arm WITHOUT touching the ref-count , used when a fresh
    /// connection/bond lands while a surface is already showing live HR (Apple's `ble.startRealtime()`
    /// must be re-sent on a new connection). A no-op when nothing wants the stream, so a stray
    /// connection event can't arm it behind a closed Live tab. Mirrors that Android re-arms via its
    /// own keep-alive rather than re-calling `requestRealtimeHr` on reconnect.
    func rearmRealtimeIfWanted() {
        guard realtimeWanters > 0 else { return }
        ble.startRealtime()
    }
    /// Ask the strap for a fresh battery reading.
    func getBattery() { ble.refreshBattery() }

    /// Fire a haptic buzz on the strap. patternId=2 is the graduated buzz confirmed on-device;
    /// `loops` sets the length. Used by scheduled cues (coach zones, moment marks, biofeedback).
    /// Requires a bonded connection , no-op otherwise (the command characteristic is gated on bond).
    /// For a user-facing "buzz the strap now" action use `buzzStrapOnce()` instead (#921).
    func buzz(loops: UInt8 = 2) {
        ble.send(.runHapticsPattern, payload: [2, loops, 0, 0, 0])
    }

    /// #haptics (#1115): an IN-SESSION cue buzz, GATED by its per-event `HapticPrefs` toggle (default-off /
    /// opt-in, migrated-on for existing installs). Each in-session cue site passes its `gate` key so the
    /// enable check lives in ONE place rather than at every call site. The ungated `buzz` / `buzzStrapOnce`
    /// remain for ambient cues (which carry their own gates) and explicit user buzzes. Twin of Android
    /// `AppViewModel.buzz(loops, gate)`. `fitbit` is false for a cue whose time is known, which the Fitbit has already
    /// (`FitbitAirLink.plan`).
    func buzz(loops: UInt8 = 2, gate: String, fitbit: Bool = true) {
        guard HapticPrefs.enabled(gate) else { return }
        if fitbit { buzzWrist(loops: loops) } else { buzz(loops: loops) }
    }

    /// `buzz(loops:)` on the strap, or one pulse on the Fitbit when no strap is on the wrist.
    func buzzWrist(loops: UInt8) {
        buzz(loops: loops)
        #if os(iOS)
        FitbitAirLink.shared.cue()
        #endif
    }

    /// Aura reads the heart rate of a wrist it can buzz: a worn strap, or a Fitbit with no strap connected.
    var wristListens: Bool {
        if live.bonded && live.worn { return true }
        #if os(iOS)
        return !live.connected && FitbitLiveLink.shared.streaming && FitbitAlarm.buzzes(strapBuzzes: false)
        #else
        return false
        #endif
    }

    /// One-shot user buzz (#921): the on-device-confirmed pattern (patternId=2, 3 loops), followed on
    /// a WHOOP 4.0 by RUN_ALARM, all written acknowledged. A bare RUN_HAPTICS_PATTERN write can be
    /// silently ignored (WHOOP 4.0 via the Siri shortcut) or dropped unacked on a busy link, so the
    /// Live "Buzz strap" button and the Buzz Strap App Intent both route through this single sequence.
    /// On a 5/MG it is the maverick buzz alone (RUN_ALARM there would run and clear a stored alarm).
    func buzzStrapOnce() {
        ble.buzzStrapOnce()
    }


    /// Tell the strap to STOP an in-progress haptic pattern (#769). The biofeedback layers (Breathe /
    /// "Calm me" / resonance) schedule a stream of buzzes; cancelling the app-side DispatchWorkItems stops
    /// scheduling NEW pulses but cannot recall a pattern the strap is already mid-way through. If the link
    /// then drops mid-pattern, the strap's UI/haptic manager can be left wedged on that pattern with no app
    /// able to clear it. STOP_HAPTICS (cmd 122, payload [0x00]) is the documented, reversible clear for
    /// WHOOP 4.0.
    ///
    /// WHOOP 5/MG CAVEAT: the 5/MG buzz rides the maverick 0x13 path (a one-shot, not a sustained pattern),
    /// and we have NOT confirmed the 5/MG honours cmd 122 on that path. `send` does not allow-list 122 for
    /// the 5/MG family, so on a 5/MG this is a no-op (logged "skipped"), not a guessed write. So this is
    /// BEST-EFFORT: it reliably clears a wedged WHOOP 4.0; on a 5/MG the one-shot nature already limits the
    /// wedge, and we deliberately do not invent an unverified stop opcode. Safe to call always (no-op when
    /// unbonded or when the family doesn't accept it).
    func stopHaptics() {
        ble.send(.stopHaptics, payload: [0x00])
    }

    // MARK: - The strap woke you (iOS only)
    //
    // The strap's smart-alarm wake is ALSO posted as a local notification on iOS. The alarm itself is its
    // only setting: `onSmartAlarmFired` runs this for an alarm the wearer set, and nothing else posts it.

    /// The "just woke you" notice, once the strap reports its alarm fired. It makes no sound: the phone's sound is
    /// the system alarm or the backup notification, and with "Phone rings: Off" the phone stays silent. No-op on macOS.
    static func postSmartAlarm() {
        #if os(iOS)
        guard postsWakeNotice(alarmAuthorized: WakeAlarm.authorized, phoneRings: WakeTiming.phoneRings) else { return }
        let center = UNUserNotificationCenter.current()
        // Only when already allowed: a wake never asks for permission.
        center.getNotificationSettings { settings in
            guard settings.authorizationStatus == .authorized else { return }
            let content = UNMutableNotificationContent()
            content.title = String(localized: "Smart alarm")
            content.opens("alarm", from: "tonight")
            content.body = String(localized: "Good morning. Your smart alarm just woke you.")
            center.add(UNNotificationRequest(identifier: "smart-alarm-wake", content: content, trigger: nil))
        }
        #endif
    }

    /// Whether the strap's wake posts its own notice: not when the backup notification says the same wake.
    nonisolated static func postsWakeNotice(alarmAuthorized: Bool, phoneRings: Bool) -> Bool {
        !schedulesBackup(alarmAuthorized: alarmAuthorized, phoneRings: phoneRings, buzzes: true)
    }

    /// Identifier of the smart-alarm BACKUP wake notification. Kept separate from "smart-alarm-wake" (the
    /// strap-confirmed mirror) so the two never collide. The "-d<weekday>" ids are the repeating per-weekday
    /// backups of builds before 12.3.1: they are still removed, so a phone that updates drops them.
    private static let smartAlarmBackupId = "smart-alarm-wake-backup"
    private static var smartAlarmBackupIds: [String] {
        [smartAlarmBackupId] + (1...7).map { "\(smartAlarmBackupId)-d\($0)" }
    }

    /// The backup's trigger: once, at `wake`, never repeating. A repeating trigger cannot know one-offs, extra
    /// alarms, skips or a disabled main alarm, and rang the main alarm's time on mornings it should not.
    nonisolated static func smartAlarmBackupTrigger(at wake: Date, calendar: Calendar = .current) -> UNCalendarNotificationTrigger {
        UNCalendarNotificationTrigger(dateMatching: calendar.dateComponents([.year, .month, .day, .hour, .minute], from: wake),
                                      repeats: false)
    }

    /// Schedule a BEST-EFFORT backup wake notification for the next resolved wake (#4 + #6).
    ///
    /// The strap firmware alarm is one absolute instant and the mirror in `postSmartAlarm` only posts AFTER
    /// the strap reports it fired, so a failed buzz had no OS-level wake. This adds one notification at the
    /// next wake, across the main alarm, extra alarms, a one-off, a skip and a jet lag plan. It lives in the
    /// notification center, so it fires with the app killed; every change of the next wake re-arms it here.
    ///
    /// HONEST: this is NOT a guaranteed loud alarm. A sideloaded build has no critical-alert entitlement,
    /// so iOS Focus / silent mode can still suppress the sound. The UI copy says to keep a real backup.
    ///
    /// Gated on notification permission (#34). When permission is undetermined
    /// the user is prompted here (they just set an alarm) and scheduled on grant, so the FIRST night is
    /// covered. Always removes the prior requests first, so a re-arm replaces rather than stacks. `log`
    /// (optional): strap-log sink for the not-authorized bail (#401); diagnostic only. No-op on macOS.
    static func scheduleSmartAlarmBackupNotification(at wake: Date, log: ((String) -> Void)? = nil) {
        #if os(iOS)
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: smartAlarmBackupIds)
        let generation = nextBackupGeneration()

        func addRequest() {
            Task { @MainActor in
                // A later re-arm or cancel came while the settings were read: this request is out of date.
                guard isCurrentBackup(generation) else { return }
                let content = UNMutableNotificationContent()
                content.title = String(localized: "Smart alarm")
                content.opens("alarm", from: "tonight")
                content.body = String(localized: "Backup wake: your smart alarm time is here.")
                content.sound = .default
                try? await center.add(UNNotificationRequest(identifier: smartAlarmBackupId, content: content,
                                                            trigger: smartAlarmBackupTrigger(at: wake)))
            }
        }

        center.getNotificationSettings { settings in
            switch settings.authorizationStatus {
            case .authorized:
                addRequest()
            case .notDetermined:
                center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
                    if granted { addRequest() }
                    else { log?("Smart alarm: backup notification NOT scheduled (notification permission denied)") }
                }
            default:
                log?("Smart alarm: backup notification NOT scheduled (notifications not authorized)")
            }
        }
        #endif
    }

    /// Cancel the smart-alarm backup wake notification(s). Called on disarm. No-op on macOS.
    /// Whether the sounding backup notification is scheduled: only when no system alarm rings, and not when
    /// the wearer turned the phone off and something buzzes. With nothing to buzz the phone always sounds.
    nonisolated static func schedulesBackup(alarmAuthorized: Bool, phoneRings: Bool, buzzes: Bool) -> Bool {
        !alarmAuthorized && (phoneRings || !buzzes)
    }

    /// Each schedule or cancel of the backup takes a new number; a settings answer for an older one adds nothing.
    private static var backupGeneration = 0
    static func nextBackupGeneration() -> Int {
        backupGeneration += 1
        return backupGeneration
    }
    static func isCurrentBackup(_ generation: Int) -> Bool { generation == backupGeneration }

    static func cancelSmartAlarmBackupNotification() {
        _ = nextBackupGeneration()
        #if os(iOS)
        UNUserNotificationCenter.current()
            .removePendingNotificationRequests(withIdentifiers: smartAlarmBackupIds)
        #endif
    }

    /// Arm (or clear) the strap's firmware alarm from the smart-alarm settings. The firmware alarm
    /// fires even if the Mac is asleep / NOOP is closed. No-op until bonded (send is gated on bond).
    ///
    /// On iOS this ALSO (dis)arms the best-effort backup wake notification (#4 + #6): one notification at
    /// the next wake that survives suspend/relaunch, so a missed strap buzz still gets an OS-level wake.
    /// macOS keeps just the firmware alarm (the static helpers are no-ops there).
    ///
    /// #1864: the per-weekday wake-time overrides (`AlarmWakeOverrides.perDay`, #554) now flow
    /// through to BOTH the strap firmware alarm and the backup notification — so a user who sets
    /// "Tuesday 03:30" on the alarm screen is woken at 03:30 on Tuesday, not at the default time with
    /// only the wind-down reminder shifting. Before this, the overrides had exactly two readers
    /// (`wakeMinutes(forWeekday:)` → the nudge fan-out, and `SmartAlarmView` which edits them) and the
    /// alarm backup took a single time plus a day set, so the control on the alarm screen silently moved
    /// only the evening reminder. Mirrors Android's `reconcileStrapAlarm` which passes `dayOverrides`
    /// to `nextSmartAlarmEpochSec`, and `SmartAlarmScheduler.arm` which reads `targetOverrides`.
    /// Warn about a strap last seen LOW that has not been heard from since (#2556).
    ///
    /// The crossings wired into `live.onBatteryUpdate` only run when a reading ARRIVES, so a strap that
    /// drains out of range is never judged by them. This reads the last BANKED reading instead, so it works
    /// precisely when the link does not.
    ///
    /// `connected: false` is passed deliberately and is sound rather than a shortcut: a connected strap
    /// banks a reading about every minute, so its last banked value can never be old enough to clear the
    /// staleness window. The window is its own connectivity test. Kotlin twin: `StaleBatteryWorker`.
    @MainActor
    func checkStrapNotSeen() async {
        guard let last = await repo.latestBattery() else { return }
        BatteryNotifier.onStrapNotSeen(
            lastSocPct: last.soc.map { Int($0.rounded()) },
            lastTsSec: last.ts,
            lastCharging: last.charging,
            nowSec: Int(Date().timeIntervalSince1970),
            connected: false,
            enabled: behavior.batteryAlerts)
    }

    func applySmartAlarm() {
        defer { noteArmedWake() }
        #if os(iOS)
        moveLegacyAlarmTimesOnce()
        #endif
        // A buzz after the phone keeps this morning's wake open, so its one-off or skip stays until then.
        WakeSchedules.tidy(now: Date().addingTimeInterval(-Self.wakeTail))
        // A snooze stands until it fires: a re-arm on connect or foreground must not drop it. A snooze
        // brings the buzz and the phone back together. It is read first: snoozing the only one-off leaves
        // no schedule once the one-off is tidied away, and the snooze must still ring.
        let now = Date()
        let snoozed = alarmSnoozedUntil.flatMap { $0 > now ? $0 : nil }
        guard wakeAlarmActive || snoozed != nil else {
            ble.disableStrapAlarm()
            self.cancelWakeWindowSweep()
            planPhoneWake(nil)
            WakeSchedules.dropUnstarted(at: now)
            return
        }
        let scheduled = nextWakeAlarm
        guard let next = scheduled ?? snoozed else {
            // No enabled weekday in the next week (only possible from a corrupted set) , disarm rather
            // than arm a misleading time the user never asked for.
            ble.disableStrapAlarm()
            self.cancelWakeWindowSweep()
            planPhoneWake(nil)
            WakeSchedules.dropUnstarted(at: now)
            return
        }
        let wake = wakeTargets(next)
        #if os(iOS)
        // An alarm set for tomorrow, from wherever, teaches the alarm card when bedtime is.
        NoopHabitClock.noteAlarm(wake: next, now: now)
        #endif
        let ahead = snoozed.map { wakeTargets($0, offset: 0) } ?? wake
        // The strap holds one time: this wake's buzz, or once that has gone by, the next wake's.
        var buzzAt = ahead.buzz ?? ahead.alarm
        if buzzAt <= now, let after = scheduledWake(from: next) {
            buzzAt = wakeTargets(after).buzz ?? after
        }
        ble.armStrapAlarm(at: buzzAt)
        // Only a snooze left (no schedule): the snooze rings on its own, and no later wake is set.
        // The backup is one notification at the next wake that has not rung yet: a wake still in progress
        // (its phone has rung, its buzz is to come) hands it to the one after, as the strap's time does.
        let backupAt = scheduled.flatMap { $0 > now ? $0 : scheduledWake(from: $0) }
        planPhoneWake(ahead, logging: snoozed == nil ? wake : nil, backupAt: backupAt)
        // Wake window (smart wake): re-point the in-app early-fire sweep at THIS wake every time the
        // alarm (re-)arms, whether it was re-armed on connect, on foreground, at midnight, or by a
        // settings change. The strap's firmware alarm stays at `next` — the sweep only hunts for a
        // wakeable window INSIDE the last `wakeWindowMinutes` before it, and the policy never fires
        // within the final minute (`WakeWindow.firmwareHandoverSeconds`), so the last-minutes
        // firmware buzz is never doubled. Self-gates on wakeWindowEnabled inside the scheduler.
        scheduleWakeWindowSweep(wake: wake.first)
    }

    // MARK: Wake window (smart wake) sweep

    @ObservationIgnored private var wakeWindowSweepTimer: DispatchSourceTimer?
    /// Which wake instant the sweep has already fired for — one gentle buzz per alarm, decided by
    /// comparing the wake's own epoch, so a 21:00 alarm tonight and a 07:00 alarm tomorrow are both
    /// fireable while the one that fired never fires again. (The same idiom as the strain-target
    /// nudge's persisted-day dedupe, keyed on the instant rather than the day.)
    private static let wakeWindowFiredWakeKey = "wakeWindow.lastFiredWakeEpoch"

    /// A 60 s sweep tick over the wake window. In-app by necessity — the strap only accepts fixed
    /// alarm times, not stage-triggered wake; macOS keeps running so this is reliable, iOS checks
    /// while the sweep timer is alive (foreground/relaunch re-arms through `applySmartAlarm`).
    /// Best-effort, documented as such on the Settings toggle.
    ///
    /// The first tick waits for the window to open (5 s after arming when it is already open): ticking every
    /// minute from arming answered "before window" ~480 times a night (9 Dec 2026). A wall-clock deadline,
    /// because a `Timer` counts only awake time and a wait of hours would run late by the time the phone slept.
    /// Every change to the alarm or the window re-arms through `applySmartAlarm`, which replaces this timer.
    private func scheduleWakeWindowSweep(wake: Date) {
        cancelWakeWindowSweep()
        guard behavior.wakeWindowEnabled else { return }
        guard wake.timeIntervalSinceNow > 0 else { return }
        let untilWindow = wake.timeIntervalSinceNow - wakeWindowSeconds
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(wallDeadline: .now() + max(untilWindow, 5), repeating: .seconds(60))
        timer.setEventHandler { [weak self] in
            Task { @MainActor in self?.wakeWindowTick(wake: wake) }
        }
        timer.resume()
        wakeWindowSweepTimer = timer
        live.append(log: Self.stamped("Wake window: \(behavior.wakeWindowMinutes) min early-fire zone before \(AppClock.hourMinute(wake)); strap alarm stays at the wake time"))
    }

    private func cancelWakeWindowSweep() {
        wakeWindowSweepTimer?.cancel()
        wakeWindowSweepTimer = nil
    }

    /// The wake window's length, clamped as `WakeWindow` allows.
    private var wakeWindowSeconds: TimeInterval {
        TimeInterval(min(max(behavior.wakeWindowMinutes, WakeWindow.minWindowMinutes), WakeWindow.maxWindowMinutes) * 60)
    }

    /// One sweep tick: bounded, deduped, and handed to the pure `WakeWindow.evaluate` policy.
    @discardableResult
    func wakeWindowTick(wake: Date) -> WakeWindow.Decision {
        let now = Date()
        defer { if now >= wake { cancelWakeWindowSweep() } }
        guard behavior.smartAlarmEnabled, behavior.wakeWindowEnabled else {
            cancelWakeWindowSweep()
            return WakeWindow.Decision(fire: false, buzzLoops: 0, reason: "sweep disabled")
        }
        guard now < wake else {
            return WakeWindow.Decision(fire: false, buzzLoops: 0, reason: "wake passed")
        }
        // One gentle buzz per alarm: compare the wake's own epoch, not the day — two alarms in one
        // day (an evening override then tomorrow's) each get their own chance.
        let wakeEpoch = Int(wake.timeIntervalSince1970)
        guard UserDefaults.standard.object(forKey: Self.wakeWindowFiredWakeKey) as? Int != wakeEpoch else {
            return WakeWindow.Decision(fire: false, buzzLoops: 0, reason: "already fired for this alarm")
        }
        // Before the window starts (a tick that came early, or a window that shrank): keep waiting.
        if wake.timeIntervalSince(now) > wakeWindowSeconds {
            return WakeWindow.Decision(fire: false, buzzLoops: 0, reason: "before window")
        }
        // Who can buzz early: a paired strap, else a Fitbit that holds the alarm (iOS), else nobody.
        #if os(iOS)
        let buzzer = WakeWindow.buzzer(strapPaired: !NoopStraps.paired(deviceRegistry?.devices ?? []).isEmpty,
                                       fitbitBuzzes: FitbitAlarm.buzzes(strapBuzzes: alarmStrapBuzzes))
        #else
        let buzzer = WakeWindow.Buzzer.strap
        #endif
        // Not cancelled: the device list may not be loaded yet on a background relaunch, so the next tick asks again.
        guard buzzer != .nobody else {
            return WakeWindow.Decision(fire: false, buzzLoops: 0, reason: "nothing to buzz early")
        }
        // Read the last hour of HR — the OLD portion gives the overnight floor, the NEW gives the slice
        // being judged. A strap reads banked HR through `repo`, the same device-deduped read the analytics
        // funnel uses; a Fitbit reads the live heart rate Aura heard from it (Google's copy comes too late).
        Task { @MainActor in
            let nowS = Int(Date().timeIntervalSince1970)
            var hr: [HRSample] = []
            #if os(iOS)
            if buzzer == .fitbit { hr = FitbitAlarm.shared.heard.filter { $0.ts >= nowS - Int(WakeWindow.lookbackSeconds) } }
            #endif
            if buzzer == .strap {
                hr = await self.repo.hrSamples(from: nowS - Int(WakeWindow.lookbackSeconds), to: nowS, limit: 4_000)
            }
            let decision = WakeWindow.evaluate(now: Date(), wake: wake,
                                               windowMinutes: self.behavior.wakeWindowMinutes,
                                               recent: hr)
            guard decision.fire else {
                // Idle ticks stay silent in the strap log; the reason is decided every minute anyway.
                return
            }
            // Dedupe BEFORE buzzing — a crash between haptic and persist would be a one-time double
            // buzz; buzz-then-persist ordering makes the re-fire correct rather than repeated.
            UserDefaults.standard.set(wakeEpoch, forKey: Self.wakeWindowFiredWakeKey)
            #if os(iOS)
            if buzzer == .fitbit {
                // One pulse at the wearer's strength (the Buzz job), also on the ramp. The alarm-time buzz and
                // the phone ring stay planned, as the strap's firmware alarm does.
                FitbitAirLink.shared.buzz()
                self.live.append(log: Self.stamped("Wake window: early Fitbit buzz — \(decision.reason)"))
            }
            #endif
            if buzzer == .strap { self.ble.buzzStrapEarly(loops: decision.buzzLoops, reason: decision.reason) }
            self.cancelWakeWindowSweep()
        }
        return WakeWindow.Decision(fire: false, buzzLoops: 0, reason: "evaluating (async)")
    }

    /// Compute the next fire date for the smart alarm, honouring the weekday selection.
    /// - `minutes`: target wake time, minutes since local midnight.
    /// - `weekdays`: Calendar weekday numbers (1 = Sun … 7 = Sat) the alarm may fire on. Empty = every
    ///   day. Days outside 1…7 are ignored.
    /// - `overrides`: per-weekday wake-time overrides (#554 / #1864). A weekday with an override uses
    ///   ITS OWN time instead of `minutes`; a day without one falls back to `minutes`. Only valid
    ///   entries (day 1…7, minute in [0, 1440)) count. An empty map is byte-for-byte the old path.
    /// Returns the next strictly-future date matching the time on an enabled weekday, scanning today
    /// plus the next 7 days, or nil if no enabled weekday falls in that range. Pure + side-effect-free
    /// so it can be unit-tested against a fixed clock.
    nonisolated static func nextSmartAlarmDate(minutes: Int,
                                               weekdays: Set<Int>,
                                               overrides: [Int: Int] = [:],
                                               from now: Date = Date(),
                                               calendar cal: Calendar = .current) -> Date? {
        let valid = weekdays.filter { (1...7).contains($0) }
        // An empty input means "every day" (backward compatible). A non-empty selection that filters to
        // nothing (only out-of-range numbers) has no valid day to fire on, so it's nil, not a daily alarm.
        if !weekdays.isEmpty && valid.isEmpty { return nil }
        // #1864: only valid override entries (day 1…7, minute in [0, 1440)) count; a day without an
        // override uses the default `minutes`. When the map is empty this is byte-for-byte the old path.
        let cleanOverrides = overrides.filter { (1...7).contains($0.key) && (0..<24 * 60).contains($0.value) }
        // Scan today (offset 0) through +7 days so a once-a-week alarm picked for "today, already
        // passed" still resolves to the same weekday next week.
        for offset in 0...7 {
            guard let day = cal.date(byAdding: .day, value: offset, to: now) else { continue }
            // Resolve this calendar day's weekday FIRST, so the per-day override time is applied BEFORE
            // the strictly-future check — a later override time on today can make today's occurrence
            // still pending (mirrors Android's `nextSmartAlarmEpochSec`).
            let dow = cal.component(.weekday, from: day)
            if !weekdays.isEmpty && !valid.contains(dow) { continue }
            let wakeMin = cleanOverrides[dow] ?? minutes
            let hour = wakeMin / 60
            let minute = wakeMin % 60
            guard let fire = cal.date(bySettingHour: hour, minute: minute, second: 0, of: day) else { continue }
            if fire <= now { continue }
            return fire
        }
        return nil
    }

    /// Re-arms the single-instant firmware alarm once per day (just after local midnight) so a
    /// continuously-bonded strap keeps waking the user past the first fire. macOS stays running so this
    /// fires reliably; iOS additionally re-arms on foreground (it can't run timers while suspended).
    /// `applySmartAlarm` self-gates on `smartAlarmEnabled`, so this is a no-op when the alarm is off.
    private func scheduleDailySmartAlarmRearm() {
        smartAlarmRearmTimer?.invalidate()
        let cal = Calendar.current
        guard let firstFire = cal.nextDate(after: Date(),
                                           matching: DateComponents(hour: 0, minute: 1, second: 0),
                                           matchingPolicy: .nextTime) else { return }
        let timer = Timer(fire: firstFire, interval: 24 * 60 * 60, repeats: true) { [weak self] _ in
            // Timer fires on the main run loop; hop to the main actor for the @MainActor model.
            // applySmartAlarm self-gates on smartAlarmEnabled (and re-asserts the disarmed state if off).
            Task { @MainActor in self?.applySmartAlarm() }
        }
        RunLoop.main.add(timer, forMode: .common)
        smartAlarmRearmTimer = timer
    }

    // MARK: - Physical inputs / wear automation

    /// Set by a running Lift Log session to CLAIM the strap's double-tap for the duration of that
    /// session, so a set can be logged without picking the phone up — the one cue that works with the
    /// phone face-down on a bench. Cleared when the session ends, handing the gesture straight back to
    /// whatever the user has configured; nothing about their setting is read or written.
    ///
    /// A double tap rather than a single one because a strap takes knocks against bars and benches all
    /// session, and two deliberate taps are not something a rack does by accident.
    @ObservationIgnored var strapDoubleTapOverride: (@MainActor () -> Void)?

    private func noteArmedWake() {
        let next = currentWake(now: Date())
        guard next != armedWake else { return }
        let first = armedWake == nil
        armedWake = next
        #if os(iOS)
        // Tonight's bedtime notice says the alarm's bedtime. At launch the first days read plan it.
        if !(first && !repo.loaded) { Task { await AuraNotices.replanBedtime(repo: repo) } }
        #endif
    }

    /// When the strap last reported its wake alarm firing; a double tap soon after is a snooze.
    @ObservationIgnored private var alarmFiredAt: Date?
    /// Stored, so a relaunch before the snoozed wake rings keeps it.
    private var alarmSnoozedUntil: Date? {
        get { WakeSchedules.snoozedUntil }
        set { WakeSchedules.snoozedUntil = newValue }
    }
    /// A snoozed wake still to ring; it can outlive the one-off it snoozed.
    private var snoozeToCome: Bool { (alarmSnoozedUntil ?? .distantPast) > Date() }
    /// A double tap this soon after the strap buzz stops or snoozes the wake: 6 min, plus the wait for a
    /// phone set to ring after the buzz.
    private static var alarmSnoozeWindow: TimeInterval {
        let phoneAfterBuzz = WakeTiming.phoneRings ? max(0, -WakeTiming.strapOffset) : 0
        return TimeInterval((6 + phoneAfterBuzz) * 60)
    }
    /// How long a wake stays open after its alarm time: the buzz can come up to this much after the phone.
    private static var wakeTail: TimeInterval {
        WakeTiming.phoneRings ? TimeInterval(max(0, WakeTiming.strapOffset) * 60) : 0
    }
    private static var alarmSnoozeLength: TimeInterval { TimeInterval(WakeSchedules.snoozeMinutes * 60) }

    /// The next time the alarm rings (strap time), after any skip. nil when nothing is set.
    var nextWakeAlarm: Date? {
        _ = armedWake   // a view that reads this redraws when any alarm changes, one kept outside `behavior` too
        return currentWake(now: Date())
    }

    /// The wake last planned (`applySmartAlarm`, which every alarm change runs): what tells the pages, and the bedtime
    /// notice, that the alarm moved. Read `nextWakeAlarm` for the time.
    private(set) var armedWake: Date?

    /// The wake in progress (its phone has rung, its buzz is still to come, nobody stopped it) or the next
    /// one. The alarm time is when the phone rings.
    func currentWake(now: Date) -> Date? {
        WakeTiming.current(now: now, tail: Self.wakeTail, stoppedAt: WakeSchedules.lastWake?.stoppedAt,
                           next: scheduledWake(from:), targets: { self.wakeTargets($0) })
    }

    /// The first alarm time after `from`, across every schedule.
    private func scheduledWake(from: Date) -> Date? {
        WakeSchedules.next(
            main: behavior.smartAlarmEnabled
                ? (behavior.smartAlarmMinutes, behavior.smartAlarmWeekdays, AlarmWakeOverrides.perDay) : nil,
            extras: WakeSchedules.extras,
            oneOff: WakeSchedules.oneOff,
            skipped: WakeSchedules.skipped,
            planWakes: jetLagWakes,
            from: from)
    }

    /// The jet lag plan's wakes: while a plan runs, the main alarm rings at them (step C, 12 Dec 2026).
    private var jetLagWakes: [Date] { JetLagTrips.currentEffect?.sleeps.map(\.end) ?? [] }

    /// The next wake is the jet lag plan's, not the main alarm's own time: the alarm page says so.
    var wakeFollowsJetLag: Bool {
        guard behavior.smartAlarmEnabled, let next = nextWakeAlarm else { return false }
        return jetLagWakes.contains { abs($0.timeIntervalSince(next)) < 30 }
    }

    /// When the buzz and the phone reach the wearer for an alarm time.
    func wakeTargets(_ alarm: Date, offset: Int? = nil) -> WakeTiming.Targets {
        WakeTiming.targets(alarm: alarm, buzzes: alarmBuzzes, phoneRings: WakeTiming.phoneRings,
                           offset: offset ?? WakeTiming.strapOffset)
    }

    /// Skip next: the next wake does not ring, the schedules stay. Skipping a one-off removes it.
    func skipNextWake() {
        guard let next = nextWakeAlarm else { return }
        WakeSchedules.skip(next) { nextWakeAlarm }
        applySmartAlarm()
    }

    /// Undo Skip next.
    func unskipWake() {
        WakeSchedules.skipped = nil
        applySmartAlarm()
    }

    /// Tomorrow only: one alarm at `minutes` on the next occurrence of that time (nil removes it).
    func setOneOffWake(minutes: Int?) {
        WakeSchedules.oneOff = minutes.flatMap { Self.nextSmartAlarmDate(minutes: $0, weekdays: []) }
        applySmartAlarm()
    }

    /// Any alarm left to ring: the main one, an extra schedule or a one-off.
    var wakeAlarmActive: Bool {
        behavior.smartAlarmEnabled || WakeSchedules.extras.contains(where: \.enabled) || WakeSchedules.oneOff != nil
    }
    /// The first double tap on a running session asks; a second inside this wait ends it.
    @ObservationIgnored private var sessionStopAskedAt: Date?
    private static let sessionStopWait: TimeInterval = 6

    private func toggleSessionFromStrap() {
        guard activeWorkout != nil else {
            startWorkout()
            return
        }
        if let asked = sessionStopAskedAt, Date().timeIntervalSince(asked) < Self.sessionStopWait {
            sessionStopAskedAt = nil
            endWorkout()
        } else {
            sessionStopAskedAt = Date()
            buzz(loops: 2)
            live.append(log: Self.stamped("Double-tap: tap again to end the session"))
        }
    }

    private func logItemFromStrap() {
        guard let item = LogCatalog.items.first(where: { $0.id == behavior.doubleTapLogItem }) else { return }
        Task { @MainActor in
            let now = Date()
            // A Tally set has no amount to say from the wrist: a double tap is the usual set.
            if let exercise = Tally.exercise(itemID: item.id) {
                let set = await TallyLoggingHook.log(exercise, source: .strap, now: now)
                if set != nil { buzz(loops: 1) }
                live.append(log: Self.stamped(set == nil ? "Double-tap: \(item.name) did not save" : "Double-tap: logged \(item.name)"))
                return
            }
            let place = NoopCycleDay.filing(item.id, at: now)
            let added = await repo.addLogEntry(item: item.id, day: place.day, start: place.start, amount: nil, unit: nil,
                                               answer: { if case .yesNo = item.kind { return true } else { return nil } }())
            if !added.isEmpty { buzz(loops: 1) }
            live.append(log: Self.stamped(added.isEmpty ? "Double-tap: \(item.name) did not save" : "Double-tap: logged \(item.name)"))
        }
    }

    /// A double tap this soon after the strap's alarm fired stops or snoozes it.
    nonisolated static func tapAnswersAlarm(firedAt: Date?, now: Date, window: TimeInterval) -> Bool {
        firedAt.map { now.timeIntervalSince($0) < window } ?? false
    }

    private func handleDoubleTap() {
        let now = Date()
        let since = now.timeIntervalSince(lastDoubleTapAt)
        guard since > 1.2 else {   // debounce repeats
            live.append(log: Self.stamped(String(format: "Double-tap ignored: %.1f s after the previous one (debounce 1.2 s)", since)))
            return
        }
        lastDoubleTapAt = now
        // As on WHOOP: a double tap while the alarm buzzes stops it (or snoozes it, if chosen), and does
        // nothing else.
        // The firing decides, not the schedules: the one-off that just rang is already gone.
        if Self.tapAnswersAlarm(firedAt: alarmFiredAt, now: now, window: Self.alarmSnoozeWindow) {
            if behavior.doubleTapSnooze {
                snoozeWake(source: "strap", phoneRingsItself: false)
                buzz(loops: 1)
            } else {
                stopWake(source: "strap")
            }
            return
        }
        if let override = strapDoubleTapOverride {
            live.append(log: Self.stamped("Double-tap → Lift Log: next"))
            override()
            return
        }
        live.append(log: Self.stamped("Double-tap → \(behavior.doubleTapAction.label)"))
        runMacAction(behavior.doubleTapAction, shortcut: behavior.doubleTapShortcut)
    }

    #if os(iOS)
    /// The strap holds the wake alarm (a 5.0/MG only with Protocol probes on).
    var alarmStrapBuzzes: Bool {
        !NoopStraps.paired(deviceRegistry?.devices ?? []).isEmpty && (!ble.isWhoop5 || PuffinExperiment.isEnabled)
    }
    /// A strap, or with no strap a Fitbit (step 8b), buzzes the wake.
    private var alarmBuzzes: Bool { alarmStrapBuzzes || FitbitAlarm.buzzes(strapBuzzes: alarmStrapBuzzes) }

    /// Once, when the paired devices are known: older builds stored the buzz time and rang the phone after
    /// it. The alarm time now means the phone ring, so every stored alarm moves to the old phone time and
    /// the buzz keeps its old time.
    private func moveLegacyAlarmTimesOnce() {
        // An alarm never set keeps its 07:00 default and gets no offset.
        let buzzed = deviceRegistry == nil ? nil : alarmBuzzes
        guard let shift = WakeTiming.moveOnce(alarmAtLaunch: alarmStoredAtLaunch, buzzed: buzzed) else { return }
        let main = WakeTiming.shift(minutes: behavior.smartAlarmMinutes, weekdays: behavior.smartAlarmWeekdays, by: shift)
        behavior.smartAlarmMinutes = main.minutes
        behavior.smartAlarmWeekdays = main.weekdays
        AlarmWakeOverrides.perDay = WakeTiming.shift(overrides: AlarmWakeOverrides.perDay, by: shift)
        WakeSchedules.extras = WakeSchedules.extras.map { extra in
            var moved = extra
            (moved.minutes, moved.weekdays) = WakeTiming.shift(minutes: extra.minutes, weekdays: extra.weekdays, by: shift)
            return moved
        }
        let seconds = TimeInterval(shift * 60)
        WakeSchedules.oneOff = WakeSchedules.oneOff?.addingTimeInterval(seconds)
        WakeSchedules.skipped = WakeSchedules.skipped?.addingTimeInterval(seconds)
        live.append(log: Self.stamped("Alarm times now mean the phone ring: moved \(shift) min later, strap \(shift) min before"))
    }
    #endif

    /// A phone ring counts as heard only when its system alarm was booked: one the system refused never rang.
    nonisolated static func plannedLog(_ wake: WakeTiming.Targets, booked: Bool) -> WakeTiming.Targets {
        booked ? wake : WakeTiming.Targets(alarm: wake.alarm, buzz: wake.buzz, phone: nil)
    }

    /// The phone half of the wake: a system alarm at the phone time, and the Fitbit buzz (iOS only). Once the
    /// booking is known, `logging` (the wake to log for the sleep stager) and the backup notification at
    /// `backupAt` follow it, in the same order as every other change, so a late answer never undoes a newer one.
    private func planPhoneWake(_ wake: WakeTiming.Targets?, logging: WakeTiming.Targets? = nil, backupAt: Date? = nil) {
        #if os(iOS)
        // With no strap to hold the alarm, a Fitbit buzzes instead (step 8b).
        let fitbitBuzzes = FitbitAlarm.buzzes(strapBuzzes: alarmStrapBuzzes)
        FitbitAlarm.shared.plan(wake: fitbitBuzzes ? wake?.buzz : nil)
        let snooze = behavior.doubleTapSnooze ? Int(Self.alarmSnoozeLength / 60) : nil
        let buzzes = alarmBuzzes, now = Date()
        WakeAlarm.enqueue { [weak self] in
            let booked = await WakeAlarm.plan(key: wake?.first, ring: wake?.phone, snooze: snooze)
            if let logging { WakeSchedules.logPlanned(Self.plannedLog(logging, booked: booked), at: now) }
            // A booked system alarm rings for real, so the plain notification stays off; a refused one leaves
            // it on. With "Phone rings: Off" and a strap or Fitbit to buzz, the phone stays silent too.
            if let backupAt, Self.schedulesBackup(alarmAuthorized: booked, phoneRings: WakeTiming.phoneRings, buzzes: buzzes) {
                // The log sink hops to the main actor: the permission check answers off it.
                Self.scheduleSmartAlarmBackupNotification(at: backupAt, log: { line in
                    Task { @MainActor in self?.live.append(log: line) }
                })
            } else {
                Self.cancelSmartAlarmBackupNotification()
            }
        }
        let phoneAt = WakeAlarm.authorized ? wake?.phone : nil
        if WidgetAlarm(next: wake?.alarm, phoneAt: phoneAt, skipped: WakeSchedules.skipped).saveIfChanged() {
            WidgetCenter.shared.reloadTimelines(ofKind: WidgetAlarm.kind)
            if #available(iOS 18.0, *) { ControlCenter.shared.reloadControls(ofKind: WidgetAlarm.controlKind) }
        }
        #else
        if let logging { WakeSchedules.logPlanned(Self.plannedLog(logging, booked: false)) }
        #endif
    }

    /// The strap reported its wake alarm firing.
    private func wakeStarted() {
        let now = Date()
        alarmFiredAt = now
        alarmSnoozedUntil = nil
        WakeSchedules.recordFired(at: now)
    }

    /// Stop: strap and phone both, wherever it was stopped ("strap", "phone", "app").
    func stopWake(source: String) {
        alarmFiredAt = nil
        alarmSnoozedUntil = nil
        live.append(log: Self.stamped("Alarm stopped on the \(source)"))
        stopHaptics()
        WakeSchedules.recordStop(source: source)
        #if os(iOS)
        FitbitAlarm.shared.stopRinging()
        WakeAlarm.enqueue { WakeAlarm.standDown() }
        #endif
        applySmartAlarm()
    }

    /// Snooze: the strap buzzes again after the snooze. The phone either rings again by itself (its own
    /// snooze button) or is planned to follow the snoozed strap buzz.
    func snoozeWake(source: String, phoneRingsItself: Bool = false) {
        let until = Date().addingTimeInterval(Self.alarmSnoozeLength)
        alarmFiredAt = nil
        alarmSnoozedUntil = until
        live.append(log: Self.stamped("Alarm snoozed on the \(source), \(WakeSchedules.snoozeMinutes) min"))
        stopHaptics()
        WakeSchedules.recordSnooze()
        #if os(iOS)
        // A Fitbit has no tap Aura can hear, so the phone's snooze is its only one: it ends the buzz too.
        FitbitAlarm.shared.stopRinging()
        if phoneRingsItself {
            WakeAlarm.enqueue { WakeAlarm.adoptSnooze(wake: until) }
        } else {
            WakeAlarm.enqueue { WakeAlarm.standDown() }
        }
        #endif
        applySmartAlarm()
    }

    #if os(iOS)
    func wakeAlarmStopped(from source: String) { stopWake(source: source) }
    func wakeAlarmSnoozed() { snoozeWake(source: "phone", phoneRingsItself: true) }
    #endif

    /// Run a configured Mac action. In-app actions (buzz/moment) stay on-device; lock + shortcuts
    /// go through MacActions.
    func runMacAction(_ kind: MacActionKind, shortcut: String) {
        switch kind {
        case .none: break
        case .lockScreen:
            if !MacActions.lockScreen() {
                // iOS can't lock the device and .lockScreen isn't selectable there, so no stray Shortcut launch.
            }
        case .buzzBack: buzz(loops: 1)
        case .markMoment: markMoment()
        case .sleepMark: markSleep()
        case .hapticClock: ble.buzzTimeNow(is24h: Self.localeUses24HourClock)
        case .runShortcut: MacActions.runShortcut(shortcut)
        case .logItem: logItemFromStrap()
        case .sessionLap: if activeWorkout != nil { markMoment() }
        case .sessionToggle: toggleSessionFromStrap()
        case .stopBuzz: stopHaptics()
        }
    }

    /// Whether the user's locale formats time on a 24-hour clock , drives the Haptic Clock's hour
    /// encoding (#460) so a double-tap buzzes the time the way the user reads it. Derived from the
    /// locale's "j" (hour) template: a 12-hour locale includes the AM/PM ("a") symbol.
    static var localeUses24HourClock: Bool {
        let fmt = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: AppLanguage.activeLocale) ?? "h"
        return !fmt.contains("a")
    }

    /// Record a "moment" (double-tap marker) with a confirming buzz.
    func markMoment() { markMoment(at: Date()) }

    /// Record a "moment" at a specific time (used by the Siri/Shortcuts path, which captures the
    /// invocation time even though the app only drains the queue later when it becomes active).
    func markMoment(at date: Date) {
        moments.append(date)
        if moments.count > 500 { moments.removeFirst(moments.count - 500) }
        UserDefaults.standard.set(moments.map(\.timeIntervalSince1970), forKey: "moments")
        buzz(loops: 1)
        live.append(log: "Moment marked")
    }

    /// #461: record a "sleep mark" , a bedtime / wake / mid-night tap. Stored like moments (survives
    /// relaunch) and written as a distinct, greppable "Sleep mark @ HH:mm" line into the strap log so it
    /// rides along in the shared log / raw export. A single buzz confirms it registered. No start/end
    /// smarts yet (Phase 1): marks are logged in sequence; pairing into sleep bounds comes later.
    func markSleep() { markSleep(at: Date()) }
    func markSleep(at date: Date) {
        sleepMarks.append(date)
        if sleepMarks.count > 500 { sleepMarks.removeFirst(sleepMarks.count - 500) }
        UserDefaults.standard.set(sleepMarks.map(\.timeIntervalSince1970), forKey: "sleepMarks")
        buzz(loops: 1)
        let hhmm = DateFormatter()
        hhmm.locale = Locale(identifier: "en_US_POSIX")
        hhmm.dateFormat = "HH:mm"
        live.append(log: "Sleep mark @ \(hhmm.string(from: date))")
        // Persistence parity with Android's `AppViewModel.markSleep` (#461): also upsert the TYPED
        // `sleep_mark` metric-series row that the Sleep screen reads back (SleepView.logMark writes the
        // same row when the user taps a button). A physical double-tap can't choose bedtime vs wake, so
        // it defaults to `.bedtime` , the boundary the gesture most naturally marks. Idempotent by
        // (deviceId, day, key) through the repo's live store handle: no new Repository API, no schema
        // change. The UserDefaults list + buzz + freetext log line above are unchanged.
        let mark = SleepMark(type: .bedtime, at: date)
        Task { [weak self] in
            guard let self, let store = await self.repo.storeHandle() else { return }
            try? await store.upsertMetricSeries([mark.metricPoint], deviceId: self.repo.deviceId)
        }
    }

    private func handleWristChange(_ worn: Bool) {
        WearNotifier.wristChanged(worn: worn, charging: live.charging, enabled: behavior.wearAlerts)
        if worn {
            if !behavior.wristOnShortcut.isEmpty { MacActions.runShortcut(behavior.wristOnShortcut) }
        } else {
            if !behavior.wristOffShortcut.isEmpty { MacActions.runShortcut(behavior.wristOffShortcut) }
        }
    }

    /// The effective ceiling shown in Automations and consumed by the state machine. Zone mode always
    /// resolves through the profile's ONE zone set, including custom percent/BPM bands; direct BPM mode
    /// deliberately bypasses HRmax and those bands.
    var resolvedHRCeilingBPM: Double? {
        switch behavior.hrCeilingThresholdMode {
        case .zone:
            return HRCeilingAlertEngine.profileZoneCeiling(
                zoneSet: profile.hrZoneSet,
                allowedZone: behavior.hrCeilingAllowedZone)
        case .bpm:
            return Double(behavior.hrCeilingBPM)
        }
    }

    private var hrCeilingScopeActive: Bool {
        switch behavior.hrCeilingScope {
        case .always: return true
        case .workout: return activeWorkout != nil
        }
    }

    /// The Lock Screen may use amber only when the wearer enabled the ceiling and its chosen
    /// scope is active. A high heart rate alone does not authorize an attention state.
    var liveActivityCeilingBPM: Int? {
        guard behavior.zoneCoaching, hrCeilingScopeActive, wristListens,
              let threshold = resolvedHRCeilingBPM, threshold.isFinite else { return nil }
        return Int(threshold.rounded(.up))
    }

    @discardableResult
    private func evaluateHRCeiling(_ hr: Int?, at date: Date) -> HRCeilingAlertEngine.Cue? {
        let ceiling = resolvedHRCeilingBPM
        let gate = behavior.zoneCoaching && wristListens && hrCeilingScopeActive && ceiling != nil

        // Any configuration/scope transition starts a fresh episode; an old warning/reminder must never
        // carry into a newly selected profile zone, fixed BPM value, or workout-only activation.
        if lastHRCeilingBPM != ceiling || lastHRCeilingGate != gate
            || lastHRCeilingReminderMode != behavior.hrCeilingReminderMode {
            hrCeilingEngine.reset()
            lastHRCeilingBPM = ceiling
            lastHRCeilingGate = gate
            lastHRCeilingReminderMode = behavior.hrCeilingReminderMode
        }
        guard let ceiling else { return nil }
        let cue = hrCeilingEngine.update(now: Int(date.timeIntervalSince1970), bpm: hr,
                                         ceilingBPM: ceiling, enabled: gate,
                                         reminderMode: behavior.hrCeilingReminderMode)
        switch cue {
        case .warning:
            cancelZoneTrainingHaptics(stopCurrent: true)
            buzzWrist(loops: behavior.hrCeilingReminderMode == .everyTwoSeconds ? 1 : 3)
        case .recovered:
            cancelZoneTrainingHaptics(stopCurrent: true)
            buzzWrist(loops: 1)
        case nil:        break
        }
        return cue
    }

    private func evaluateHRZoneTraining(_ hr: Int?, at date: Date,
                                        ceilingCue: HRCeilingAlertEngine.Cue?) {
        let target = activeWorkout?.targetZone
        let gate = target != nil && wristListens
        let cue = zoneTrainingEngine.update(now: Int(date.timeIntervalSince1970), bpm: hr,
                                            zoneSet: profile.hrZoneSet,
                                            targetZone: target,
                                            enabled: gate)
        zoneTrainingTargetZone = gate ? target : nil

        let owner = HRCoachingHapticOwner.resolve(
            ceilingActive: ceilingCue != nil || hrCeilingEngine.episodeActive,
            zoneTrainingActive: gate)
        guard let cue, owner == .zoneTraining else { return }
        fireZoneTrainingCue(cue)
    }

    /// The guarded session's buzz. The heart-rate ceiling goes first, as it does over a target zone.
    private func evaluateRecoveryBand(_ hr: Int?, at date: Date) {
        let band = activeWorkout?.recoveryBand
        let active = activeWorkout?.isPaused == false && wristListens && !hrCeilingEngine.episodeActive
        switch recoveryBandCoach.update(now: Int(date.timeIntervalSince1970), bpm: hr, band: band, active: active) {
        case .push: fireZoneTrainingCue(.increase)
        case .easeOff: fireZoneTrainingCue(.easeOff)
        case nil: break
        }
    }

    private func fireZoneTrainingCue(_ cue: HRZoneTrainingEngine.Cue) {
        let pulses: [HapticClock.Pulse]
        switch cue {
        case .target:
            cancelZoneTrainingHaptics(stopCurrent: false)
            buzz(loops: 1, gate: HapticPrefs.workout)
            zoneHapticActiveUntil = Date().addingTimeInterval(0.2)
            return
        case .increase:
            pulses = LiveSessionHaptics.pulses(for: .push)
        case .easeOff:
            pulses = LiveSessionHaptics.pulses(for: .easeOff)
        }

        cancelZoneTrainingHaptics(stopCurrent: true)
        zoneHapticGeneration += 1
        let generation = zoneHapticGeneration
        var offsetMs = 0
        for pulse in pulses {
            let loops = pulse.isLong ? 2 : 1
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(offsetMs)) { [weak self] in
                guard let self,
                      self.zoneHapticGeneration == generation,
                      self.zoneTrainingTargetZone != nil || self.activeWorkout?.recoveryBand != nil,
                      !self.hrCeilingEngine.episodeActive else { return }
                self.buzz(loops: UInt8(clamping: loops), gate: HapticPrefs.workout)
            }
            offsetMs += pulse.durationMs + pulse.gapMs
        }
        zoneHapticActiveUntil = Date().addingTimeInterval(Double(offsetMs) / 1000)
    }

    private func cancelZoneTrainingHaptics(stopCurrent: Bool) {
        zoneHapticGeneration += 1
        if stopCurrent, Date() < zoneHapticActiveUntil { stopHaptics() }
        zoneHapticActiveUntil = .distantPast
    }

    /// HR-zone haptic coaching: buzz when crossing into the top zone (ease off) or back to recovery.
    private func coachZone(_ hr: Int?) {
        guard behavior.zoneCoaching, wristListens, let hr, hr >= 30 else { return }
        guard profile.hrMax > 0 else { return }
        // #531: route the haptic coach through the profile's effective zone set (personalized when set,
        // conventional %HRmax otherwise) instead of hardcoded percentage bands.
        let zone = profile.hrZoneSet.zoneNumber(forBPM: Double(hr))
        defer { lastCoachZone = zone }
        // A session guarded by today's recovery buzzes only on leaving its band.
        guard lastCoachZone != -1, zone != lastCoachZone, activeWorkout?.recoveryBand == nil else { return }
        if zone == 5, lastCoachZone < 5 { buzzWrist(loops: 3) }          // entered max , ease off
        else if zone <= 1, lastCoachZone > 1 { buzzWrist(loops: 1) }     // recovered
    }

    /// Illness/strain early-warning (v5): the confounder-suppressed `IllnessSignalEngine`. For the last
    /// ~2 days vs a ~28-day personal baseline it z-scores resting HR, skin-temp deviation, HRV (negated)
    /// and respiration ORIENTED illness-ward, then the engine applies its minimum-corroboration gate,
    /// composite score, and , the differentiating part , same-day journal confounder suppression
    /// (alcohol / a hard-or-late workout / etc.) so a night out doesn't cry wolf. The journal context is
    /// read asynchronously, so this kicks a Task; the published `illnessSignal` + the `healthAlert`
    /// banner both come from the engine's single decision. On-device only, APPROXIMATE , not a diagnosis.
    // MARK: - Battery night-guard: learned bedtime cache

    /// The learned habitual midsleep (local seconds-of-day), cached for the battery night-guard.
    /// `repo.habitualMidsleepSec()` is an async whole-history store read, but the battery hook runs
    /// synchronously on the BLE callback, so the value is kept warm here instead. nil = cold-start
    /// (< `SleepStageTotals.habitualMinDays` nights) → `BatteryEstimator.bedtimeAlert` stays silent.
    @ObservationIgnored private var habitualMidsleepCache: Int? = nil
    @ObservationIgnored private var habitualMidsleepCachedAt: Date? = nil

    /// Refresh the cached habitual midsleep, at most hourly. The learner reads the full sleep history
    /// and the value moves on a timescale of WEEKS, so recomputing it on every `repo.$days` republish
    /// (several per rollup) would be pure cost for a number that cannot have changed.
    private func refreshHabitualMidsleep() {
        if let at = habitualMidsleepCachedAt, Date().timeIntervalSince(at) < 3600 { return }
        habitualMidsleepCachedAt = Date()
        Task { [weak self] in
            guard let self else { return }
            self.habitualMidsleepCache = await self.repo.habitualMidsleepSec()
        }
    }

    /// Local time-of-day in seconds [0, 86400) — the clock the night-guard's bedtime window is in.
    /// Uses the CURRENT zone, so a traveller's window follows them rather than sticking to home time.
    static func localSecOfDayNow(_ now: Date = Date()) -> Int {
        let cal = Calendar.current
        let c = cal.dateComponents([.hour, .minute, .second], from: now)
        return (c.hour ?? 0) * 3600 + (c.minute ?? 0) * 60 + (c.second ?? 0)
    }

    private func evaluateIllness(_ days: [DailyMetric]) {
        guard behavior.illnessWatch, days.count >= 14,
              let latestDay = days.last?.day, latestDay == repo.today?.day else {
            healthAlert = nil; illnessSignal = nil; illnessDistance = nil; return
        }
        Task { [weak self] in
            guard let self else { return }
            // Confounder tags from the recent journal (within the last ~2 days). Read once, off the
            // engine's hot path , the engine only needs presence flags, not the rows.
            let recentDays = Set(days.suffix(2).map(\.day))
            let journal = await self.repo.journalEntries(days: 7)
            var ctxAlcohol = false, ctxHardWorkout = false, ctxAlreadyUnwell = false
            for e in journal where e.answeredYes && recentDays.contains(e.day) {
                let q = e.question.lowercased()
                if q.contains("alcohol") || q.contains("drink") { ctxAlcohol = true }
                if q.contains("workout") || q.contains("train") || q.contains("exercise") { ctxHardWorkout = true }
                if q.contains("sick") || q.contains("ill") || q.contains("unwell") { ctxAlreadyUnwell = true }
            }
            self.applyIllnessSignal(days, alcohol: ctxAlcohol, hardOrLateWorkout: ctxHardWorkout,
                                    alreadyUnwell: ctxAlreadyUnwell)
        }
    }

    /// The reader's temperature unit, resolved the way every screen resolves it. AppModel is not a View,
    /// so there is no @AppStorage — but the resolution must stay identical (explicit override when set,
    /// else derived from the unit system), or the alert banner and the Skin Temp card disagree about
    /// what unit the same number is in.
    private var displayTemperatureUnit: TemperatureUnit {
        let d = UserDefaults.standard
        let system = UnitSystem(rawValue: d.string(forKey: UnitPrefs.systemKey) ?? "") ?? .metric
        return UnitPrefs.resolveTemperature(system: system,
                                            override: d.string(forKey: UnitPrefs.temperatureKey) ?? "")
    }

    /// Run the `IllnessSignalEngine` from the day history + the journal-derived confounder context, then
    /// publish the result + the semantic `healthAlert` banner payload.
    private func applyIllnessSignal(_ days: [DailyMetric], alcohol: Bool,
                                    hardOrLateWorkout: Bool, alreadyUnwell: Bool) {
        // A newer day can arrive while the journal read is in flight. Never publish the older
        // task's alert over that day's result.
        guard days.last?.day == repo.days.last?.day, days.last?.day == repo.today?.day else { return }
        let previous = healthAlert
        let recent = Array(days.suffix(2))
        let latest = days[days.count - 1]
        let base = Array(days.suffix(31).dropLast(3))    // ~28 days ending 3 days ago
        func mean(_ vals: [Double]) -> Double? { vals.isEmpty ? nil : vals.reduce(0, +) / Double(vals.count) }
        func rm(_ kp: (DailyMetric) -> Double?) -> Double? { mean(recent.compactMap(kp)) }

        // Build each signal's illness-ward z against the personal baseline (Baselines.deviation). The
        // baseline is folded over the full pre-recent history; a trusted baseline (≥14 nights) is the
        // engine's gate for actually raising. Skin-temp is already a stored DEVIATION (°C), so it's
        // z-scored against a zero-centred personal spread; the others z-score the raw column.
        func signal(_ kp: (DailyMetric) -> Double?, cfgKey: String, illnessUp: Bool) -> (IllnessSignalEngine.SignalReading, Bool)? {
            guard let cfg = Baselines.metricCfg[cfgKey], let recentMean = rm(kp),
                  let latestValue = kp(latest) else { return nil }
            let state = Baselines.foldHistory(base.map(kp), cfg: cfg)
            guard state.usable else { return (IllnessSignalEngine.SignalReading(zIllnessward: 0, present: false), false) }
            let dev = Baselines.deviation(recentMean, state: state)
            let latestDev = Baselines.deviation(latestValue, state: state)
            // Keep the two-night smoothing, but only count a signal while the newest night
            // independently clears the same illness-ward threshold (#2533).
            let z = illnessUp ? min(dev.z, latestDev.z) : min(-dev.z, -latestDev.z)
            return (IllnessSignalEngine.SignalReading(zIllnessward: z), state.trusted)
        }

        let rhr = signal({ $0.restingHr.map(Double.init) }, cfgKey: "resting_hr", illnessUp: true)
        let hrv = signal({ $0.avgHrv }, cfgKey: "hrv", illnessUp: false)
        let resp = signal({ $0.respRateBpm }, cfgKey: "resp", illnessUp: true)
        // Skin-temp deviation: a stored °C delta. Build a small zero-centred state from its own recent
        // spread so a +0.6 °C reads as a meaningful z without needing a separate baseline column.
        var skin: (IllnessSignalEngine.SignalReading, Bool)? = nil
        if let recentSkin = rm({ VitalBands.skinTempDeviation($0.skinTempDevC) }), let latestSkin = VitalBands.skinTempDeviation(latest.skinTempDevC) {
            let z = min(recentSkin, latestSkin) / 0.3 // ~0.3 °C ≈ one personal spread
            skin = (IllnessSignalEngine.SignalReading(zIllnessward: z), true)
        }

        let inputs = IllnessSignalEngine.Inputs(
            restingHR: rhr?.0, skinTemp: skin?.0, hrv: hrv?.0, respiration: resp?.0)

        // PARALLEL Mahalanobis distance on the SAME illness-ward z-vector (RHR up, HRV negated, skin-temp
        // up, respiration up). This NEVER gates the alert: the IllnessSignalEngine above remains the sole
        // fire gate. We compute it here only so the Heads-Up card can show a "how strong" confidence band
        // when the engine has already raised. nil where a reading is absent / not present (dropped from the
        // distance). correlation: nil = identity, validated to agree ~100% with the z-sum detector.
        func zIfPresent(_ r: (IllnessSignalEngine.SignalReading, Bool)?) -> Double? {
            guard let reading = r?.0, reading.present else { return nil }
            return reading.zIllnessward
        }
        let distanceFeatures = IllnessDistance.FeatureVector(
            restingHR: zIfPresent(rhr),
            rmssd: zIfPresent(hrv),       // hrv.zIllnessward is already the NEGATED HRV z
            skinTemp: zIfPresent(skin),
            respiration: zIfPresent(resp))
        illnessDistance = IllnessDistance.evaluate(features: distanceFeatures, correlation: nil)

        // baselineTrusted: require the HRV/RHR baselines to be trusted before the engine may raise.
        let trusted = (rhr?.1 ?? false) || (hrv?.1 ?? false)
        let context = IllnessSignalEngine.Context(
            alcohol: alcohol, hardOrLateWorkout: hardOrLateWorkout,
            travelPhaseJump: JetLagTrips.travelling(JetLagTrips.currentEffect, at: Date()),
            alreadyUnwell: alreadyUnwell, baselineTrusted: trusted)

        // Caller-rendered phrases for the signals that fire (the engine surfaces only the firing ones).
        var labels: [String: String] = [:]
        if let r = latest.restingHr.map(Double.init), let b = mean(base.compactMap { $0.restingHr.map(Double.init) }), r > b {
            let delta = Int((r - b).rounded())
            labels["restingHR"] = String(localized: "RHR +\(delta)")
        }
        if let r = latest.avgHrv, let b = mean(base.compactMap { $0.avgHrv }), b > 0, r < b {
            let percent = Int(((1 - r / b) * 100).rounded())
            labels["hrv"] = String(localized: "HRV −\(percent)%")
        }
        if let r = latest.skinTempDevC, r > 0 {
            // The value is STORED in °C but must be SHOWN in the reader's unit: this label welded "°C"
            // into the translated string, so a Fahrenheit user got "+0.7 °C" from the banner while every
            // other surface rendered the same night as "+1.3 Δ°F".
            //
            // #111/#622: skinTempDevC is BIMODAL — an imported night is an ABSOLUTE wrist °C, a live one
            // a signed DEVIATION — so neither the conversion nor the unit chip may be assumed. Kind and
            // chip come from SkinTempDisplay, the same authority the Today and Health tiles use. The
            // NUMBER is formatted here rather than by SkinTempDisplay because these decimals go through
            // AppLanguage.activeLocale: a German reader sees "0,7", which the package's plain
            // String(format:) would flatten to "0.7".
            let temperature = UnitFormatter.skinTempSignalPhrase(
                r,
                fahrenheit: displayTemperatureUnit == .fahrenheit,
                locale: AppLanguage.activeLocale)
            labels["skinTemp"] = String(localized: "Skin temperature \(temperature)")
        }
        if let r = latest.respRateBpm, let b = mean(base.compactMap { $0.respRateBpm }), r > b {
            labels["respiration"] = String(localized: "Respiration up")
        }

        let result = IllnessSignalEngine.evaluate(inputs, context: context, firedLabels: labels)
        illnessSignal = result
        // The amber banner payload reflects the raised / already-unwell levels only (the calmer levels
        // surface in the Health hub's Heads-Up card, never as a scary banner).
        switch result.level {
        case .raised:
            healthAlert = HealthAlert(message: result.message ?? .raised,
                                      firedSignals: result.firedSignals)
        case .alreadyUnwell:
            healthAlert = HealthAlert(message: result.message ?? .alreadyUnwell,
                                      firedSignals: result.firedSignals)
        case .quiet, .mild, .suppressed:
            healthAlert = nil
        }
        if healthAlert != nil, previous == nil {
            // Notifications retain their established copy contract; Home renders the semantic result.
            IllnessNotifier.post(result.copy)
        }
    }

    /// #593: once-a-day "optimal strain reached" nudge. Reads the resolved today-row (the same
    /// logical-day resolution every dashboard surface uses), converts the stored 0-100 Effort to the
    /// 0-21 coupled axis with the SHIPPED formatter (so it matches every Effort read-out), and gates
    /// against the LOW end of today's recovery-derived optimal band (#43). The notifier's persisted
    /// day gate makes this safe to fire on every days republish; nil recovery (calibrating) yields a
    /// nil band → no target → no notification. Android twin: AppViewModel's days-collector call.
    func evaluateStrainTarget() {
        guard let row = repo.today else { return }
        // Aura draws its own target band on the Today ring; the notice names that band, not the classic one.
        StrainTargetNotifier.onAuraDayUpdate(
            day: row.day, effort: row.strain, recovery: row.recovery, enabled: behavior.strainTargetNudge,
            scale: UnitPrefs.resolveEffortScale(UserDefaults.standard.string(forKey: UnitPrefs.effortScaleKey) ?? ""))
    }

    /// Re-run the illness watch over the cached history. Called when the Automations toggle
    /// flips , the repo.$days sink only fires on data changes, so a flip would otherwise wait
    /// for the next refresh.
    func reevaluateIllness() {
        evaluateIllness(repo.days)
    }

    // MARK: - v5 skin-temp suite engines (cycle phase)
    //
    // Run in the analytics pass (IntelligenceEngine calls this after it persists the night's scores) so
    // the Health hub's skin-temp cards read a ready snapshot. Both are pure StrandAnalytics engines fed
    // from the merged daily history; cycle awareness is gated behind the opt-in flag (default OFF) and
    // never computes , let alone surfaces , until the user turns it on.

    /// UserDefaults key for the cycle-awareness opt-in (default OFF , the most sensitive health category,
    /// manual-first). The Settings toggle + the card's opt-in CTA both write this single key.
    static let cycleAwarenessKey = "noopCycleAwareness"
    var cycleAwarenessEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: Self.cycleAwarenessKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.cycleAwarenessKey) }
    }

    /// The user's "not for me" opt-out of cycle awareness — a respectful, USER-controlled hide, never
    /// age-based (menopause age varies too widely to infer). When true, the cycle-awareness OFFER is
    /// suppressed on Today and Health; the Automations toggle stays visible so it's reversible. Default
    /// false. Distinct from `cycleAwarenessEnabled` (active tracking): this hides the invitation itself.
    static let cycleAwarenessHiddenKey = "noopCycleAwarenessHidden"
    var cycleAwarenessHidden: Bool {
        get { UserDefaults.standard.bool(forKey: Self.cycleAwarenessHiddenKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.cycleAwarenessHiddenKey) }
    }

    /// #polar-debug: whether a connecting Polar strap logs the model NOOP identifies it as (+ its PMD/HRV
    /// capability summary) to the strap log. Default off; the Test Centre only exposes the toggle when a
    /// Polar strap is paired. Diagnostic-only — nothing gates behaviour on it. Twin of Android
    /// `NoopPrefs.KEY_POLAR_DEBUG_LOGGING`.
    static let polarDebugLoggingKey = "noopPolarDebugLogging"
    var polarDebugLogging: Bool {
        get { UserDefaults.standard.bool(forKey: Self.polarDebugLoggingKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.polarDebugLoggingKey) }
    }

    /// Recompute the v5 skin-temp suite snapshot (cycle phase) from the current history.
    /// Called from the analytics pass and when the cycle opt-in flips. nil unless opted in.
    func refreshV5Signals() async {
        await computeCyclePhase()
        await refreshCycleStatus()
    }

    /// Cycle-phase awareness from the nightly skin-temperature shift (+ luteal RHR rise / HRV drop). Each
    /// night is z-scored against the personal baseline, then `CyclePhaseEngine.classify` reads the run.
    /// Gated behind the opt-in flag; clears the published result the moment it's turned off.
    private func computeCyclePhase() async {
        guard cycleAwarenessEnabled else { cyclePhase = nil; cycleCurve = []; return }
        let days = repo.days
        // The deviation's own bounds: the absolute skin_temp cfg (20 to 42 °C) rejected every night, so the
        // baseline never became usable and the engine stayed on "learning" for everyone.
        let tempCfg = Baselines.skinTempDeviationCfg
        guard let rhrCfg = Baselines.metricCfg["resting_hr"],
              let hrvCfg = Baselines.metricCfg["hrv"] else { return }

        // The nightly absolute skin-temp mean isn't in repo.days (only the °C DEVIATION is), so z-score
        // the deviation against its own folded spread , a zero-centred personal baseline. RHR + HRV
        // z-score their raw columns. Oldest→newest.
        let sorted = days.sorted { $0.day < $1.day }
        let skinState = Baselines.foldHistory(sorted.map { $0.skinTempDevC }, cfg: tempCfg)
        let rhrState = Baselines.foldHistory(sorted.map { $0.restingHr.map(Double.init) }, cfg: rhrCfg)
        let hrvState = Baselines.foldHistory(sorted.map { $0.avgHrv }, cfg: hrvCfg)

        var nights: [CyclePhaseEngine.Night] = []
        var curve: [Double] = []
        for d in sorted {
            let tempZ = d.skinTempDevC.map { skinState.usable ? Baselines.deviation($0, state: skinState).z : $0 / 0.3 }
            let rhrZ = (rhrState.usable ? d.restingHr.map { Baselines.deviation(Double($0), state: rhrState).z } : nil)
            let hrvZ = (hrvState.usable ? d.avgHrv.map { Baselines.deviation($0, state: hrvState).z } : nil)
            nights.append(CyclePhaseEngine.Night(day: d.day, tempZ: tempZ, rhrZ: rhrZ, hrvZ: hrvZ))
            if let fused = CyclePhaseEngine.fusedIndex(tempZ: tempZ, rhrZ: rhrZ, hrvZ: hrvZ) { curve.append(fused) }
        }
        // Optional user-entered cycle-day-1 anchors live under the isolated `noop-cycle` source.
        // The pure engine cross-validates them against the temperature shift rather than trusting a
        // mistimed log blindly.
        let loggedPeriodStarts = await repo.periodStarts()
        cyclePhase = CyclePhaseEngine.classify(nights,
                                               baselineUsable: skinState.usable,
                                               loggedPeriodStarts: loggedPeriodStarts)
        cycleCurve = curve
    }

    /// Cycle tracking turned on or off: the phase and status, then the recent nights scored again, since a luteal
    /// night's skin warmth counts toward Charge only while tracking is on (`CycleTracking.recoveryTempDev`).
    func cycleTrackingChanged() async {
        await refreshV5Signals()
        await intelligence.analyzeRecent(triggerLabel: "cycle-tracking")
        await repo.refresh()
    }

    /// Recomputes `cycleStatus` from the periods logged now: after a cycle log, without re-reading the nights.
    func refreshCycleStatus() async {
        guard cycleAwarenessEnabled else { cycleStatus = nil; return }
        let periods = await repo.cyclePeriods()
        let status = CycleTracking.status(periods: periods, today: Repository.localDayKey(Date()),
                                          typicalCycle: CycleLog.cycleLength, typicalPeriod: CycleLog.periodLength,
                                          hormonal: CycleLog.mode == .hormonal, body: cyclePhase)
        if status != cycleStatus { cycleStatus = status }
    }

    /// Import a Whoop CSV export (.zip or folder) → on-device store, then refresh the dashboard.
    /// A picked import file made safe to read. On iOS the security-scoped , and possibly
    /// iCloud-placeholder , URL is coordinated and COPIED into the app's temp directory, so the
    /// importer reads a stable LOCAL file. That's what makes import work for iCloud Drive files (they
    /// arrive as un-downloaded placeholders that ZIPFoundation can't open in place) and removes the
    /// scoped-access timing fragility that blocked iPhone imports (#179). On macOS the picked URL is
    /// read in place. `cleanup()` removes the temp copy AND the original `Documents/Inbox/` copy that
    /// `UIDocumentPickerViewController(asCopy: true)` leaves behind , a multi-GB Apple Health
    /// `export.zip` parked there was the runaway "Documents & Data" growth in #590 (one import → the
    /// store rows AND a permanent ~19 GB Inbox duplicate the OS never reclaims). Sendable so it can
    /// cross the actor boundary.
    struct ImportFile: Sendable {
        let url: URL
        private let temp: URL?
        /// The picker's `asCopy:true` drop in `Documents/Inbox/`, deleted on cleanup so it can't
        /// accumulate. nil on macOS (the URL is read in place, nothing to reclaim).
        private let inboxOriginal: URL?
        init(url: URL, temp: URL?, inboxOriginal: URL? = nil) {
            self.url = url; self.temp = temp; self.inboxOriginal = inboxOriginal
        }
        func cleanup() {
            if let temp { try? FileManager.default.removeItem(at: temp) }
            if let inboxOriginal, Self.isInImportInbox(inboxOriginal) {
                try? FileManager.default.removeItem(at: inboxOriginal)
            }
        }

        /// Only ever delete files the picker placed in OUR app's `Documents/Inbox/` , never a
        /// user-chosen in-place file on macOS or an iCloud URL outside the sandbox. The guard keeps
        /// `cleanup()` from removing anything the user still owns.
        static func isInImportInbox(_ url: URL) -> Bool {
            guard let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            else { return false }
            let inbox = docs.appendingPathComponent("Inbox").standardizedFileURL.path
            let candidate = url.standardizedFileURL.path
            return candidate.hasPrefix(inbox + "/")
        }
    }

    /// Runs off the main actor (nonisolated) so copying a large export never blocks the UI; the
    /// caller holds the security scope (process-wide) for the duration.
    nonisolated static func materializeForImport(_ picked: URL) async throws -> ImportFile {
        let ext = picked.pathExtension.isEmpty ? "dat" : picked.pathExtension
        let dst = NoopScratch.file("import-\(UUID().uuidString)")
            .appendingPathExtension(ext)
        var coordError: NSError?
        var ioError: Error?
        // .forUploading materialises an iCloud placeholder and gives a stable snapshot to copy from.
        NSFileCoordinator().coordinate(readingItemAt: picked, options: [.forUploading], error: &coordError) { readURL in
            do {
                if FileManager.default.fileExists(atPath: dst.path) {
                    try FileManager.default.removeItem(at: dst)
                }
                try FileManager.default.copyItem(at: readURL, to: dst)
            } catch { ioError = error }
        }
        if let coordError { throw coordError }
        if let ioError { throw ioError }
        // The picked URL is the picker's own `asCopy:true` duplicate in Documents/Inbox; pass it
        // through so cleanup() can reclaim it (it's the original of `dst`, not a user file).
        return ImportFile(url: dst, temp: dst, inboxOriginal: picked)
    }

    /// One-shot launch sweep of `Documents/Inbox/`: deletes any stale `asCopy:true` picker drops a
    /// previous build left behind before `cleanup()` reclaimed them (#590). Best-effort, off-main, and
    /// safe , `Inbox` only ever holds picker hand-offs, never user data. Skips files newer than 60 s so
    /// it can't race an import that's mid-flight at launch.
    nonisolated static func purgeImportInbox() {
        #if os(iOS)
        let fm = FileManager.default
        guard let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        let inbox = docs.appendingPathComponent("Inbox")
        guard let items = try? fm.contentsOfDirectory(at: inbox,
                                                      includingPropertiesForKeys: [.contentModificationDateKey],
                                                      options: []) else { return }
        let cutoff = Date().addingTimeInterval(-60)
        for item in items {
            let modified = (try? item.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            if let modified, modified > cutoff { continue }   // leave an in-flight hand-off alone
            try? fm.removeItem(at: item)
        }
        #endif
    }

    // MARK: - Storage diagnostics (#590 , StorageView)

    /// A point-in-time snapshot of where the app's on-disk footprint is going, for the Storage screen.
    /// All sizes in bytes; `db` is nil only for an unopened/in-memory store.
    struct StorageReport: Equatable, Sendable {
        var db: Int64?
        var inbox: Int64
        var importTemp: Int64
        /// Backups inside Aura's own Documents, and how many (see `FolderBackup.phoneBackups`).
        var backups: Int64 = 0
        var backupCount = 0
        /// The whole container, part by part, and what a safe clean would free.
        var inventory: StorageInventory?
    }

    /// Gather the storage report off the main actor: the GRDB file (+ WAL/SHM) from the store, plus the
    /// `Documents/Inbox/` picker-drop directory and the import temp files this app writes.
    func storageReport() async -> StorageReport {
        let db = await repo.storeHandle()?.databaseFileSizeBytes()
        let inbox = Self.inboxSizeBytes()
        let temp = Self.importTempSizeBytes()
        let backups = FolderBackup.phoneBackups()
        let home = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
        let inventory = await Task.detached(priority: .utility) {
            StorageInventory.scan(home: home, record: db ?? 0, backups: backups, working: inbox + temp)
        }.value
        return StorageReport(db: db, inbox: inbox, importTemp: temp,
                             backups: backups.reduce(0) { $0 + $1.bytes }, backupCount: backups.count,
                             inventory: inventory)
    }

    /// The safe clean: working files, restore copies older than a week, and backups saved twice. Never the
    /// record or the newest backup. Returns the report after.
    func safeClean(_ inventory: StorageInventory) async -> StorageReport {
        Self.purgeImportInbox()
        Self.purgeImportTemp()
        let doomed = inventory.oldRestoreCopies + inventory.duplicateBackups
        await Task.detached(priority: .utility) {
            for url in doomed { try? FileManager.default.removeItem(at: url) }
        }.value
        if let store = await repo.storeHandle() { try? await store.checkpointWAL() }
        return await storageReport()
    }

    /// Total bytes in `Documents/Inbox/` (the picker's `asCopy:true` drops). 0 on macOS / when absent.
    nonisolated static func inboxSizeBytes() -> Int64 {
        guard let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
        else { return 0 }
        return directorySizeBytes(docs.appendingPathComponent("Inbox"))
    }

    /// Total bytes of NOOP's own temp scratch: its owned folder, plus the flat scratch earlier builds
    /// left beside it. A crash mid-import can strand a multi-GB extraction in there (#590).
    ///
    /// Recurses, because the scratch holds directories (the Xiaomi importer stages one). Scoped to what
    /// [purgeImportTemp] would actually reclaim, so the Storage screen cannot attribute another
    /// program's disk to NOOP (#2446).
    nonisolated static func importTempSizeBytes() -> Int64 {
        NoopScratch.sizeBytes { item in
            let vals = try? item.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey])
            if vals?.isDirectory == true { return directorySizeBytes(item) }
            return Int64(vals?.fileSize ?? 0)
        }
    }

    /// Sum every regular file under `dir` (one level , Inbox is flat). Best-effort; missing dir → 0.
    nonisolated private static func directorySizeBytes(_ dir: URL) -> Int64 {
        guard let items = try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: [.fileSizeKey, .isDirectoryKey], options: []) else { return 0 }
        var total: Int64 = 0
        for item in items {
            let vals = try? item.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey])
            if vals?.isDirectory == true { total += directorySizeBytes(item) }
            else { total += Int64(vals?.fileSize ?? 0) }
        }
        return total
    }

    /// Remove NOOP's stranded temp scratch: everything in the folder it owns, plus the flat scratch
    /// earlier builds wrote (the multi-GB `noop-health-*` export.xml an interrupted import leaves
    /// behind, #590). Keeps `purgeImportInbox`'s 60 s in-flight guard, so a concurrent import or
    /// export is not disturbed. See `NoopScratch` for why ownership is a folder and not a prefix.
    nonisolated static func purgeImportTemp() { NoopScratch.purge() }
}

extension AppModel {
    /// Keeps `repo.strainProfile` in step with the profile's HRmax and sex. Re-arms after each change,
    /// which is how Observation tracking works (one change per registration).
    fileprivate func followStrainProfile() {
        withObservationTracking {
            _ = profile.hrMax
            _ = profile.sex
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.repo.strainProfile = Repository.StrainProfile(hrMax: Double(self.profile.hrMax), sex: self.profile.sex)
                self.followStrainProfile()
            }
        }
    }
}
