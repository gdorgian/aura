#if os(iOS)
import Foundation
import Combine
import HealthKit
import Observation
import WhoopProtocol
import CoreLocation
import UIKit
import WhoopStore
import StrandAnalytics
import StrandImport

/// Two-way Apple Health bridge for the iOS app.
///
/// iOS has HealthKit (macOS does not), so the iOS target can do far more than parse a static export:
/// it reads the user's own Health data live and maps it onto the **same** `WhoopStore` rows the
/// macOS importer produces (under the `apple-health` source id), and it writes NOOP-computed metrics
/// back into Apple Health. Everything stays on-device and strictly opt-in.
@MainActor
@Observable
final class HealthKitBridge {

    enum AuthState: Equatable {
        case unknown, unavailable, denied, authorized
        /// The build can't talk to HealthKit at all: it was re-signed (free Apple ID / AltStore /
        /// Sideloadly) WITHOUT the `com.apple.developer.healthkit` entitlement, so the framework is
        /// present but the app can never read/write Health and can never appear under
        /// Settings › Health › Data Access & Devices. Distinct from `.denied` (entitled build, user
        /// said no) and `.unavailable` (no HealthKit hardware) so the UI can route to the honest
        /// file/Shortcuts import path instead of giving impossible Settings instructions (#348).
        case entitlementMissing
    }

    private(set) var auth: AuthState = .unknown
    /// What iOS said the last time Aura asked for Health, for the screen and for a bug report.
    private(set) var lastAuthProblem: String?
    private(set) var lastSync: Date?
    /// What the bridge is doing. Every HealthKit pass takes this one gate, so no two passes overlap:
    /// write-backs delete this app's prior samples before saving fresh ones, and two of those
    /// interleaving can leave a day doubled or empty in Apple Health.
    enum Job: Equatable {
        case idle
        /// The two-way pass: read the recent window from Health, then write Aura's metrics back.
        case syncing
        /// Write-back only, after new strap data lands.
        case writingBack
        /// The person asked for ten years of Health history. Progress runs 0...1.
        case importingHistory(progress: Double)
        /// One-time cleanup of a heart-rate graph experiment an older build started.
        case retiringExperiment
    }
    private(set) var job: Job = .idle
    var isBusy: Bool { job != .idle }
    /// Coalesces a fresh-data notification that arrives while another HealthKit pass owns the bridge.
    /// Without this, a strap offload finishing during the foreground read/write pass was deferred until
    /// the next app open even though the newly-banked rows were already available locally.
    @ObservationIgnored private var writeBackPending = false
    /// The pending write follows a pass whose reads failed, so its success must not clear that message.
    @ObservationIgnored private var writeBackFollowsFailedRead = false
    /// The pending Tally write, restarted by each change so a burst of taps writes once.
    @ObservationIgnored private var tallyWrite: Task<Void, Never>?
    @ObservationIgnored private var tallyObserver: NSObjectProtocol?
    @ObservationIgnored private var cycleObserver: NSObjectProtocol?
    /// How many days the last COMPLETED sync covered, so an observer wake can tell whether a sync that
    /// just ran already read its window. Paired with `lastSync` (the time). Reset to 0 by a failed sync,
    /// so a failure never lets a later wake be skipped on the strength of it.
    @ObservationIgnored private var lastSyncDays = 0
    /// How long an observer wake will accept a just-completed sync instead of running its own.
    ///
    /// Six sample types carry `enableBackgroundDelivery(frequency: .hourly)`, and two of them —
    /// `.heartRate` and `.activeEnergyBurned` — get new samples continuously on a worn Apple Watch, so in
    /// practice several observers wake within moments of each other every hour. Each wake used to run a
    /// FULL sync: ~15 HealthKit aggregate queries plus a write-back, no matter which type woke it.
    ///
    /// Scoping the queries to the woken type is NOT an option: the rows are upserted with
    /// `ON CONFLICT DO UPDATE SET x = excluded.x` on every column, a full replace, so a sync that skipped
    /// a query would write NULL over that day's stored value and wipe it. Coalescing is safe instead
    /// because it changes nothing about what a sync reads — it only declines to repeat one.
    ///
    /// Skipping is lossless: `sync` re-reads AGGREGATES for a window, so a sync that already covered this
    /// wake's days has ingested its samples. The anchor exists only to name the window (see
    /// `fetchTouchedDayWindow`), which is why it is still advanced on a skip.
    ///
    /// The Android side has had this shape all along — `syncHealthConnectIfStale` gates its Health Connect
    /// import on a staleness interval. This brings iOS in line.
    private static let observerCoalesceWindow: TimeInterval = 15 * 60
    /// How soon after a finished full pass the app's own pass on opening stands down (`fullPassIsFresh`).
    private static let foregroundSkipWindow: TimeInterval = 5 * 60
    /// The most recent failure surfaced by `sync` / `writeBack`. Cleared on a successful run. UI binds
    /// here so an Apple Health auth revoke, quota hit, or invalid sample is visible instead of silent.
    private(set) var lastError: String?
    /// The newest realistic body-weight (kg) seen in the last successful sync, or nil when Health carried
    /// none. Published so the app can one-time seed an unset profile weight (see
    /// `ProfileStore.seedWeightFromHealthIfUnset`); the profile field itself stays the source of truth.
    ///
    /// The app root follows `latestImportedWeightKgChanges` to re-run the profile weight sync after each Health
    /// sync. The subject sends in the setter, before the value lands, on every write (equal values included, so
    /// every successful sync counts), and replays the current value on subscribe.
    private(set) var latestImportedWeightKg: Double? {
        get { access(keyPath: \.latestImportedWeightKg); return latestImportedWeightKgStore }
        set {
            latestImportedWeightKgChanges.send(newValue)
            withMutation(keyPath: \.latestImportedWeightKg) { latestImportedWeightKgStore = newValue }
        }
    }
    @ObservationIgnored private var latestImportedWeightKgStore: Double?
    let latestImportedWeightKgChanges = CurrentValueSubject<Double?, Never>(nil)
    /// A user-requested historical import, deliberately separate from normal foreground/background
    /// synchronisation. The app stores daily aggregates, never raw HealthKit samples.
    private(set) var lastFullHistoryImport: Date? =
        UserDefaults.standard.object(forKey: HealthKitBridge.lastFullHistoryImportKey) as? Date
    private static let lastFullHistoryImportKey = "noop.health.lastFullHistoryImport.v1"
    private(set) var lastWritebackReport: HealthWritebackReport?
    /// Set only when an older build left a heart-rate graph experiment running; the next sync retires it.
    @ObservationIgnored private var heartRateExperiment: HealthHeartRateExperiment?
    @ObservationIgnored private var fullHistoryTask: Task<Void, Never>?
    /// How long the bridge's Health queries may take (`awaitQuery`); nil while the full-history import runs,
    /// whose ten-year reads can legitimately take longer.
    @ObservationIgnored private var queryLimit: Duration? = HealthKitBridge.queryTimeLimit
    // `internal` rather than `private`: the readers in the extension files (HealthKitBridge+Food) use it.
    let store = HKHealthStore()
    private let repo: Repository
    /// Source id imported HealthKit data lands under (matches `AppModel.appleDeviceId`).
    private let appleDeviceId: String
    /// NOOP's own strap-derived source id, read back when writing into Health.
    private let noopDeviceId: String
    /// The strap behind `noopDeviceId`, named on every strap-derived sample this pass writes (heart rate,
    /// vitals, sleep, workouts), the way a strap's own app labels its data. Set at the start of `writeBack`.
    @ObservationIgnored private var strapDevice: HKDevice?
    /// NOOP's on-device COMPUTED daily scores (recovery/HRV/RHR/SpO₂/resp) live under the sibling
    /// `deviceId + "-noop"` id — mirrors `Repository.computedDeviceId` / `IntelligenceEngine.computedId`.
    /// `writeBack` must read this, not the raw import id: a Bluetooth-only WHOOP user has no imported
    /// `noopDeviceId` daily row, so those metrics exist ONLY here.
    private var computedDeviceId: String { noopDeviceId + "-noop" }

    private static let heartRateEncodingKey = "noop.health.hrSampleEncoding.v1"
    private static let heartRateExperimentKey = "noop.health.hrGraphExperiment.v1"
    private static let heartRateMigrationEndKey = "noop.health.hrEncodingMigrationEnd.v1"
    private static let heartRateMigrationFloorKey = "noop.health.hrEncodingMigrationFloor.v1"
    /// Stable across bundle ids, re-signing and reinstalls. `HKSource.default()` only identifies the
    /// currently-running build, so source-only filtering can re-import samples an older NOOP build
    /// wrote. Every new write carries this marker; the legacy `noop:` external UUID remains the
    /// fallback for samples produced before the marker existed.
    nonisolated static let originMetadataKey = "com.noop.health.origin"
    nonisolated static let originMetadataValue = "noop"
    var heartRateEncoding: HealthWriteback.HeartRateSampleEncoding {
        let raw = UserDefaults.standard.string(forKey: Self.heartRateEncodingKey)
        return HealthWriteback.HeartRateSampleEncoding(rawValue: raw ?? "") ?? .interval60Seconds
    }

    init(repo: Repository, appleDeviceId: String, noopDeviceId: String) {
        self.repo = repo
        self.appleDeviceId = appleDeviceId
        self.noopDeviceId = noopDeviceId
        // Order matters: a free-signed build with no HealthKit entitlement is dead in the water even
        // where the hardware supports Health, so surface that first. `.unavailable` (no HealthKit at
        // all, e.g. iPad without the framework) still wins where it applies because we only reach the
        // entitlement check when `isHealthDataAvailable()` is true.
        if !HKHealthStore.isHealthDataAvailable() {
            auth = .unavailable
        } else if !HealthKitBridge.hasHealthKitEntitlement {
            auth = .entitlementMissing
        }
        if let data = UserDefaults.standard.data(forKey: Self.heartRateExperimentKey),
           let saved = try? JSONDecoder().decode(HealthHeartRateExperiment.self, from: data) {
            heartRateExperiment = saved
        }
        #if DEBUG
        // Simulator check of the free-sideload state, whose signing the simulator can't reproduce.
        if CommandLine.arguments.contains("--noop-health-no-entitlement") { auth = .entitlementMissing }
        #endif
        tallyObserver = NotificationCenter.default.addObserver(forName: .noopTallyChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.tallyChanged() }
        }
        // Cycle tracking keeps its own Health permission (`CycleHealth`); this only carries its changes there.
        cycleObserver = NotificationCenter.default.addObserver(forName: .noopCycleChanged, object: nil, queue: .main) { [repo] note in
            let ids = note.userInfo?["ids"] as? [String] ?? []
            Task { @MainActor in await CycleHealth.sync(ids: ids, repo: repo) }
        }
    }

    // MARK: - Types

    private var readTypes: Set<HKObjectType> {
        var s = Set<HKObjectType>()
        for id in HealthKitBridge.quantityReadIds { if let t = HKObjectType.quantityType(forIdentifier: id) { s.insert(t) } }
        if let sleep = HKObjectType.categoryType(forIdentifier: .sleepAnalysis) { s.insert(sleep) }
        s.insert(HKObjectType.workoutType())
        // #1205: workout routes (GPS) so imported workouts can show their map. Routes are separate
        // samples associated with each HKWorkout; without this in readTypes the route query returns
        // empty and the imported workout shows distance but no map — same as today, so the addition
        // is strictly additive.
        s.insert(HKSeriesType.workoutRoute())
        // Cadence for a session's export (`SessionExport`).
        if let cadence = HKObjectType.quantityType(forIdentifier: .cyclingCadence) { s.insert(cadence) }
        // Only what Aura reads. Asking for every Health type (24 Oct 2026) roughly halved battery life
        // for testers; turning the extra types off doubled it again (two reports, 15 Nov 2026).
        return s
    }

    /// Lookback (days) for the sparse body-composition reads (weight/body-fat/lean/BMI), decoupled from
    /// the 30-day daily-vitals window. ~10 years so a monthly-or-rarer weigh-in still lands, and the
    /// history matches the all-history file importer. Cheap: sparse discrete reads yield only real days.
    private static let bodyCompositionLookbackDays = 3650

    /// What Aura writes. Food, drinks and caffeine only while their switch is on (`HealthKitBridge+Food`), and only
    /// the kinds already answered.
    private var writeTypes: Set<HKSampleType> { coreWriteTypes.union(intakeShareTypes(asking: false)) }

    private var coreWriteTypes: Set<HKSampleType> {
        var s = Set<HKSampleType>()
        for id in HealthKitBridge.quantityWriteIds + HealthKitBridge.highResQuantityWriteIds
            + HealthKitBridge.bodyMassWriteIds
            where !HealthKitBridge.writeDenied.contains(id) {
            if let t = HKObjectType.quantityType(forIdentifier: id) { s.insert(t) }
        }
        if let sleep = HKObjectType.categoryType(forIdentifier: .sleepAnalysis) { s.insert(sleep) }
        s.insert(HKObjectType.workoutType())
        s.insert(HKSeriesType.workoutRoute())
        return s
    }

    // Every id here ends up in the HealthKit permission dialog. Only request what `sync` actually
    // aggregates into `DayAgg`; adding read scopes the app never consumes makes the consent prompt
    // noisier and surfaces a privacy ask we don't honour.
    private static let quantityReadIds: [HKQuantityTypeIdentifier] = [
        .heartRate, .restingHeartRate, .heartRateVariabilitySDNN, .oxygenSaturation,
        .respiratoryRate, .bodyTemperature, .stepCount, .activeEnergyBurned,
        .basalEnergyBurned, .vo2Max,
        // Body composition. Aura also writes its own weigh-ins back (`bodyMassWriteIds`, `writeWeighIns`);
        // its own samples are never imported again. All four still import under the apple-health source.
        .bodyMass, .bodyFatPercentage, .leanBodyMass, .bodyMassIndex,
        // Water (#949), so drinks logged in a dedicated hydration app (or by a smart bottle)
        // show up without being typed in twice. Lands in the hydration source rather than apple-health,
        // because the hydration screen is what consumes it. What was read here is never written back.
        .dietaryWater,
        // Caffeine (#949). Feeds the caffeine window's decay estimate, which already stores
        // time + optional mg per intake, so a Health sample maps onto it directly. Apple exposes this as
        // its own narrow type; Health Connect has no caffeine-only scope (caffeine is a field on
        // NutritionRecord, behind READ_NUTRITION — the whole food log), which is why Android is not
        // matched here. What was read here is never written back.
        .dietaryCaffeine,

        // ── Fitness Age domain inputs — READ-ONLY ────────────────────────────────────────────────────
        // The five-domain Fitness Age scorer reads instruments a wrist strap cannot produce: the iPhone's
        // own gait and stair measurements, blood pressure and glucose from whatever device records them,
        // daylight exposure from the Watch. Every one is a HealthKit READ type; none is ever shared back,
        // and each is optional — an absent instrument lowers the reported confidence rather than being
        // scored as a bad value.
        //
        // These are added to the read set as a group so the permission sheet asks once, rather than
        // re-prompting each time another domain is filled in.
        .bloodPressureSystolic, .bloodPressureDiastolic, .bloodGlucose,
        .walkingHeartRateAverage, .height,
        .flightsClimbed, .appleStandTime, .sixMinuteWalkTestDistance,
        .stairAscentSpeed, .stairDescentSpeed,
        .appleWalkingSteadiness, .walkingAsymmetryPercentage, .walkingDoubleSupportPercentage,
        .timeInDaylight
    ]
    private static let quantityWriteIds: [HKQuantityTypeIdentifier] = [
        .restingHeartRate, .heartRateVariabilitySDNN, .oxygenSaturation, .respiratoryRate
    ]
    /// Identifiers that must NEVER enter a `requestAuthorization(toShare:)` set, filtered out of every
    /// write set below (#1366). HealthKit reserves some quantity types to Apple Watch —
    /// `.appleSleepingWristTemperature`, the only type that fits a worn wrist skin temperature, is one —
    /// and asking to SHARE such a type does not fail softly: it raises an uncatchable ObjC
    /// `NSInvalidArgumentException` ("Authorization to share the following types is disallowed") that
    /// terminates the app on launch (verified on device, iOS 27). Swift `try/catch` cannot intercept an
    /// `NSException`, so the ONLY defense is to keep read-only ids out of the share set. Filtering here
    /// makes that structural: a read-only id added to a write list by mistake is dropped from the ask
    /// instead of bricking launch, turning a ship-and-crash into a no-op.
    private static let writeDenied: Set<HKQuantityTypeIdentifier> = [
        .appleSleepingWristTemperature,
        // The Fitness Age domain inputs, all READ-ONLY by intent. Several are Apple-reserved (the gait
        // and mobility measurements are produced by the iPhone and Watch, not by third-party apps), and
        // asking to SHARE a reserved type is the uncatchable launch crash documented above. Listing every
        // one here makes the intent structural instead of remembered: if any of them is ever added to a
        // write list by mistake, it is dropped from the ask rather than bricking launch.
        .bloodPressureSystolic, .bloodPressureDiastolic, .bloodGlucose,
        .walkingHeartRateAverage, .height,
        .flightsClimbed, .appleStandTime, .sixMinuteWalkTestDistance,
        .stairAscentSpeed, .stairDescentSpeed,
        .appleWalkingSteadiness, .walkingAsymmetryPercentage, .walkingDoubleSupportPercentage,
        .timeInDaylight,
    ]
    // High-res write-back shares: the continuous 1-minute HR stream, and the energy/distance samples
    // attached to written workouts. Kept separate from the four nightly-vital ids so the permission
    // expansion and each independently-authorized writer remain explicit.
    private static let highResQuantityWriteIds: [HKQuantityTypeIdentifier] = [
        .heartRate, .activeEnergyBurned, .distanceWalkingRunning, .distanceCycling
    ]
    // Weigh-ins made in Aura (Body screen, scale): weight, and from a scale body fat and lean mass, plus BMI,
    // as a scale's own app writes them — see `writeWeighIns`. Adding them changes the share fingerprint, so
    // existing users are asked once for the three new types.
    private static let bodyMassWriteIds: [HKQuantityTypeIdentifier] = [.bodyMass, .bodyFatPercentage, .leanBodyMass, .bodyMassIndex]

    // MARK: - Authorization

    /// UserDefaults key holding the authorization set the user was last asked about.
    /// Retains the old key so an existing read-only fingerprint triggers one expanded request.
    private static let readTypeSignatureKey = "noop.health.readTypeSignature"

    /// UserDefaults key gating the one-time 90-day hourly-step backfill (see the hourly collection
    /// below). Set once the first hourly-step HealthKit query actually returns rows; every later
    /// `sync()` only walks the same window the daily collectors already use.
    private static let hourlyStepsBackfilledKey = "applehealth.hourlySteps.backfilled"

    /// What Aura asks about by itself: its reads, and its writes without food, drinks and caffeine, which are asked
    /// for only from a tap (`turnOnIntake`), so turning that switch on or off never brings the sheet up.
    /// Keep the roles distinct: adding share access for an already-readable type must change it (#2644).
    private var askedTypes: [String] {
        readTypes.map { "read:" + $0.identifier } + coreWriteTypes.map { "write:" + $0.identifier }
    }

    private func rememberAskedTypes() {
        let asked = UserDefaults.standard.string(forKey: Self.readTypeSignatureKey)
        UserDefaults.standard.setIfChanged(HealthAskedTypes.adding(askedTypes, to: asked), forKey: Self.readTypeSignatureKey)
        HealthChanges.forget(.days)
    }

    @ObservationIgnored private var askingForNewTypes = false

    /// Asks iOS again when an update added a read or share type (#949, #2644), and only then.
    ///
    /// HealthKit never reports read authorization. Without a refresh, a read type added in an update
    /// stays unrequested for everyone who granted access before it existed, and its queries return
    /// empty forever — indistinguishable from "you have no water in Health", and silent. Newly-added
    /// write types have the same gap: their writers require `.sharingAuthorized`.
    ///
    /// iOS shows its sheet whenever any asked type is still open, so asking when nothing was added (a type left the
    /// set, or food was never answered) put it over the app at every launch (22 Dec 2026). What was asked is
    /// remembered only on success, so a failed request is retried. Nothing waits for the answer: the sheet can stay
    /// open for minutes, and the next pass reads what it allowed.
    private func askForNewTypes() {
        // FOREGROUND only. `sync` is also driven by background observer wakes, and asking there would
        // spend the one request we get where no sheet can be presented — if that call reported success
        // without showing anything, the types would count as asked and the user never see them at all.
        guard auth == .authorized, !askingForNewTypes,
              UIApplication.shared.applicationState == .active,
              HealthAskedTypes.needsAsking(askedTypes, asked: UserDefaults.standard.string(forKey: Self.readTypeSignatureKey))
        else { return }
        askingForNewTypes = true
        Task {
            // Raw request, NOT requestAuthorization(): that method reclassifies a thrown error as
            // `.denied`, which must never demote a bridge that just resumed a valid grant. Not surfaced in
            // `lastError` either: the user did not ask for this.
            if (try? await store.requestAuthorization(toShare: coreWriteTypes, read: readTypes)) != nil { rememberAskedTypes() }
            askingForNewTypes = false
        }
    }

    /// Request read + write permission. HealthKit never reveals whether *read* was granted, so we
    /// treat a successful request as `.authorized` and let queries return empty if the user declined.
    func requestAuthorization() async {
        guard HKHealthStore.isHealthDataAvailable() else { auth = .unavailable; return }
        // A free-signed build (no `com.apple.developer.healthkit` entitlement) can NEVER reach Health:
        // `requestAuthorization` either throws "Missing application-identifier"/"missing entitlement"
        // or returns without ever presenting the sheet and leaves every type `.notDetermined`. Either
        // way the honest answer is "this build can't use Apple Health directly", NOT "you denied it" —
        // so never fall through to `.denied` (which tells the user to fix it in Settings, where the app
        // can never appear). Detect via the embedded provisioning profile up front (#348).
        guard HealthKitBridge.hasHealthKitEntitlement else {
            auth = .entitlementMissing
            lastAuthProblem = "This install was signed without Apple Health permission (HealthKit)."
            NSLog("[health] request skipped: no HealthKit entitlement in the signature")
            return
        }
        do {
            try await store.requestAuthorization(toShare: writeTypes.union(intakeShareTypes(asking: true)), read: readTypes)
            // The entitlement is present (the guard above proved it via the embedded profile, or there's
            // no profile = App Store build), so a successful request means the bridge is usable. We do
            // NOT reclassify to `.entitlementMissing` off the post-request `.notDetermined` heuristic
            // here: on a genuinely-entitled build the user could grant only reads (writes stay
            // `.notDetermined`) or dismiss the share sheet, and that must stay `.authorized` with the
            // normal Settings guidance — never the file-import reroute. The provisioning-profile check is
            // the authoritative signal; the `.notDetermined` fallback only matters when that check can't
            // run, which on iOS means an App Store build that by definition has the entitlement.
            auth = .authorized
            // Record the current read and share sets — see `askForNewTypes`.
            rememberAskedTypes()
        } catch {
            // The profile lists HealthKit (guarded above), but a signer can keep the profile and leave the
            // entitlement out of the signature. iOS then refuses with "Missing com.apple.developer.healthkit
            // entitlement", under the same code as a denial: only its text tells the two apart.
            let ns = error as NSError
            auth = Self.saysEntitlementMissing(ns) ? .entitlementMissing : .denied
            lastAuthProblem = "iOS refused: \(ns.localizedDescription) (\(ns.domain) \(ns.code))"
            NSLog("[health] request failed: %@ %ld %@", ns.domain, ns.code, ns.localizedDescription)
        }
        if auth == .authorized { lastAuthProblem = nil }
        // First successful grant in this process: arm the live HealthKit stream so a watch-only user
        // gets continuous ingestion (new SDNN/RHR/sleep/etc. land within the hour) instead of only on
        // app foreground. Guarded inside enableLiveDelivery on auth == .authorized, so the .denied path
        // above is a no-op.
        enableLiveDelivery()
    }

    /// Resume a prior grant on launch without re-prompting. `auth` is a fresh `.unknown` every
    /// process (the bridge isn't persisted), so a user who already enabled Apple Health would
    /// otherwise have to re-tap "Enable" each session before the scenePhase sync runs. HealthKit
    /// never reveals *read* status, but *write*/share status is observable — if the user already
    /// authorized all of our write types, treat the bridge as `.authorized`. This only reads
    /// status, so no system permission sheet is shown.
    func refreshAuthIfPreviouslyGranted() {
        settleIntakeSwitch()
        guard auth == .unknown, HKHealthStore.isHealthDataAvailable() else { return }
        // Share authorization is per type. Resume when at least one write type is granted so a person
        // who intentionally declined (for example) workouts still gets sleep/vitals exported after a
        // relaunch. Requiring every legacy type made partial grants look wholly disconnected.
        let granted = writeTypes.contains { store.authorizationStatus(for: $0) == .sharingAuthorized }
        if granted {
            auth = .authorized
            // A returning user who already granted access should get the live stream re-armed for this
            // process. enableLiveDelivery is idempotent (HealthKit dedups observers + background
            // delivery per type), so calling it here as well as after a fresh requestAuthorization is safe.
            enableLiveDelivery()
            askForNewTypes()
        }
    }

    // MARK: - Live delivery (continuous ingestion)

    /// The QUANTITY types we want a live observer + hourly background delivery on. This is the subset of
    /// `quantityReadIds` that actually feeds Charge/Rest/Effort/Fitness Age, so a watch-only user's numbers
    /// refresh on their own rather than only when the app is foregrounded. `enableLiveDelivery` observes
    /// these plus sleep, workouts and water; this list is not the whole observed set. Water is not here
    /// because its wakes take their own lighter path (`syncWaterFromObserver`), not the full pass.
    /// We deliberately do NOT observe the body-composition reads (weight/BMI/etc.) — those don't move a
    /// score and a manual weigh-in shouldn't wake the app every hour.
    private static let liveQuantityIds: [HKQuantityTypeIdentifier] = [
        .heartRateVariabilitySDNN, .restingHeartRate, .activeEnergyBurned, .heartRate, .vo2Max
    ]

    /// Long-lived observer queries, retained so HealthKit doesn't tear them down. Keyed by the sample
    /// type's identifier so a second `enableLiveDelivery()` call replaces rather than duplicates.
    @ObservationIgnored private var observerQueries: [String: HKObserverQuery] = [:]

    /// Register one `HKObserverQuery` per scored read type and turn on hourly background delivery, so
    /// new Apple Watch data is ingested continuously. Each observer's update handler runs an anchored
    /// delta sync of just the affected window and then calls HealthKit's completion handler (required —
    /// HealthKit stops delivering to an observer that never acknowledges). Idempotent and guarded behind
    /// `auth == .authorized`; safe to call from several entry points.
    func enableLiveDelivery() {
        guard auth == .authorized, HKHealthStore.isHealthDataAvailable() else { return }

        var types: [HKSampleType] = []
        for id in HealthKitBridge.liveQuantityIds {
            if let t = HKObjectType.quantityType(forIdentifier: id) { types.append(t) }
        }
        if let sleep = HKObjectType.categoryType(forIdentifier: .sleepAnalysis) { types.append(sleep) }
        // Workouts, for the same reason the scored reads are here: without an observer a Watch workout
        // reached NOOP only at the next foreground open, or whenever an unrelated type happened to wake
        // the app, so up to an hour late and sometimes longer (#2265).
        //
        // The lag is not only cosmetic. A strap offload can score, detect a bout and write it to Apple
        // Health entirely in the background while the Watch workout covering the same session is still
        // unknown here, so the overlap check that would have suppressed that bout has nothing to compare
        // against, and the wearer is asked to confirm a session the Watch already recorded.
        //
        // Nothing else needs widening: the loop below is already over `HKSampleType`, and
        // `collectWorkouts` already filters on `notNoopAuthored`, so a workout THIS app wrote cannot wake
        // it into re-importing its own row.
        //
        // This NARROWS the race rather than closing it. An observer wake is not instantaneous, so an
        // offload that completes inside the wake latency still sees no Apple workout. Whether HealthKit
        // honours background delivery on `workoutType` at the quantity-type cadence is also unverified,
        // and unverifiable off-device: HealthKit has no simulator support.
        types.append(HKObjectType.workoutType())
        // Water from other apps (a LARQ bottle's app): without an observer it reached the water page only at
        // the next open or another type's wake. Its wakes import water alone (`syncWaterFromObserver`), not
        // the full pass, so a bottle that logs every sip never costs the ~15 reads and the write-back.
        if let water = HKObjectType.quantityType(forIdentifier: .dietaryWater) { types.append(water) }
        // Meals from other apps, so a fast ends at the time you ate without opening Aura first. Every meal has
        // calories, so one type stands for all; its wakes read food alone.
        if OtherAppFood.asked, let food = HKObjectType.quantityType(forIdentifier: .dietaryEnergyConsumed) { types.append(food) }

        for type in types {
            let key = type.identifier
            // Tear down a prior observer for this type before re-registering, so a re-arm (e.g. a
            // returning user hitting both requestAuthorization and refreshAuthIfPreviouslyGranted) can
            // never leave two live observers fighting over the same completion handler.
            if let existing = observerQueries[key] {
                store.stop(existing)
                observerQueries[key] = nil
            }
            let observer = HKObserverQuery(sampleType: type, predicate: nil) { [weak self] _, completion, _ in
                // HealthKit invokes this on a background queue. Hop to the main actor (the bridge is
                // @MainActor and `sync` mutates published state), run the incremental catch-up, then
                // ALWAYS call completion so HealthKit keeps delivering. We don't tie completion to sync
                // success: a transient store error shouldn't make HealthKit think we never handled the
                // update and back off — the next foreground catch-up will reconcile.
                guard let self else { completion(); return }
                Task { @MainActor in
                    if type.identifier == HKQuantityTypeIdentifier.dietaryWater.rawValue {
                        await self.syncWaterFromObserver(type: type)
                    } else if type.identifier == HKQuantityTypeIdentifier.dietaryEnergyConsumed.rawValue {
                        await self.syncFoodFromObserver(type: type)
                    } else {
                        await self.syncFromObserver(type: type)
                    }
                    completion()
                }
            }
            store.execute(observer)
            observerQueries[key] = observer

            // Hourly is the finest cadence HealthKit honours for most types and is plenty for daily
            // aggregate scores. Failure here is non-fatal: the foreground catch-up still backfills.
            store.enableBackgroundDelivery(for: type, frequency: .hourly) { _, _ in }
        }
    }

    /// Drive an incremental sync off an observer wake. We use an `HKAnchoredObjectQuery` per type to
    /// learn the span of days touched since we last looked (persisting the anchor so the same samples
    /// aren't walked twice and nothing between wakes is missed), then re-aggregate just that day window
    /// via the existing `sync(days:)` path. Re-aggregating the window (rather than the deltas alone)
    /// keeps every per-day average correct and idempotent — `sync` upserts are keyed by day.
    private func syncFromObserver(type: HKSampleType) async {
        guard auth == .authorized else { return }
        // #1578: counted before any early return, so the ratio of wakes to syncs is honest. Coalescing
        // cuts the work per wake, not the wakes — this is what shows whether the wake itself is the cost.
        HealthSyncStats.recordWake()
        let (touched, newAnchor) = await fetchTouchedDayWindow(type: type)
        // No new samples since the last anchor (a spurious wake): nothing to ingest, so advancing the
        // anchor now loses nothing and skips a redundant re-query next wake.
        guard let touched else {
            HealthSyncStats.recordEmptyWake()
            if let newAnchor { persistAnchor(newAnchor, for: type) }
            return
        }
        let cal = Calendar.current
        let daysBack = cal.dateComponents([.day], from: cal.startOfDay(for: touched),
                                          to: cal.startOfDay(for: Date())).day ?? 0
        // Clamp to a sane window: at least today, and never re-walk more than a month from one wake.
        let window = max(1, min(31, daysBack + 1))
        // A sync completed moments ago and covered at least this wake's window, so a second full pass
        // would burn ~15 HealthKit aggregate queries and a write-back to re-derive rows that sync just
        // wrote. Stand down. This is what collapses the hourly burst of observers into one sync (seven of
        // them since workouts joined the set, #2265 — a count worth not restating as a literal again).
        // FOREGROUND catch-up does not consult this; it has its own, shorter window (`fullPassIsFresh`).
        // `age >= 0` is not defensive noise. This is WALL-CLOCK time, and it can move backwards — an NTP
        // correction, or a user changing the date. A negative age satisfies `< window`, so every wake would
        // skip; and because `lastSync` is only written by a sync that RAN, the skipping would keep it stale
        // and background Health ingestion would stay dead until a foreground catch-up (which ignores this
        // gate) broke the loop. Cheap to exclude, so exclude it.
        let sinceLastSync = lastSync.map { Date().timeIntervalSince($0) }
        if let age = sinceLastSync, age >= 0, age < Self.observerCoalesceWindow,
           window <= lastSyncDays {
            HealthSyncStats.recordCoalesced()
            // Deliberately do NOT advance the anchor here. Samples that landed AFTER that sync's reads but
            // before this wake are not in the store yet, and advancing past them would leave them to be
            // picked up only incidentally — by whatever later sync happens to re-read the same day. Leaving
            // the anchor put means the next wake sees the same window and syncs it for certain. The cost is
            // one more delta query on that wake, which is the cheap half; the ~15 aggregate reads and the
            // write-back are what this is avoiding.
            return
        }
        // Advance the anchor ONLY after the ingestion commits (@bhelm). If sync() bails (another pass holds
        // the bridge's `job`, or the store is unavailable), the anchor stays put so the next wake re-fetches this
        // window and re-ingests — sync re-reads aggregates, so the replay is idempotent.
        if await sync(days: window), let newAnchor {
            persistAnchor(newAnchor, for: type)
        }
    }

    /// Advance this type's stored anchor over any new samples and return the OLDEST sample date seen,
    /// or nil when there were no new samples. Anchors are persisted in UserDefaults per type so live
    /// deltas are neither re-ingested nor missed across launches. We don't consume the samples here —
    /// `sync(days:)` re-reads the aggregate for the affected window — the anchor's only job is to tell
    /// us how far back the change reached.
    private func fetchTouchedDayWindow(type: HKSampleType) async -> (oldest: Date?, newAnchor: HKQueryAnchor?) {
        let key = HealthKitBridge.anchorDefaultsKey(for: type)
        let priorAnchor: HKQueryAnchor? = {
            guard let data = HealthWriteLedger.store.data(forKey: key) else { return nil }
            return try? NSKeyedUnarchiver.unarchivedObject(ofClass: HKQueryAnchor.self, from: data)
        }()

        // Observer ingestion already caps its re-aggregation window at 31 days. Match that bound
        // here so a fresh anchor does not decode years of Watch samples that cannot be ingested by
        // this path. Explicit historical imports keep their existing query windows, and anchors
        // still advance only after the corresponding aggregate sync commits.
        let cal = Calendar.current
        guard let oldestRelevant = cal.date(byAdding: .day, value: -31,
                                            to: cal.startOfDay(for: Date())) else { return (nil, nil) }
        let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
            HKQuery.predicateForSamples(withStart: oldestRelevant, end: nil, options: []),
            Self.notNoopAuthored,
        ])
        let read: (Date?, HKQueryAnchor?)? = try? await awaitQuery { finish in
            HKAnchoredObjectQuery(
                type: type, predicate: predicate,
                anchor: priorAnchor, limit: HKObjectQueryNoLimit
            ) { _, samples, _, newAnchor, _ in
                // Return the advanced anchor but do NOT persist it here: the caller commits it only after
                // the ensuing sync has actually stored the window (@bhelm). Persisting in this callback,
                // before ingestion was known to run, advanced the cursor past samples a later-bailed
                // sync() never stored — silently losing days for the background/watch-only path.
                //
                // The query predicate excludes the current source and the stable origin marker. HealthKit
                // does not support `.beginsWith` for HKExternalUUID in object-query predicates (it raises
                // an Objective-C exception rather than returning an error), so legacy `noop:` external ids
                // are deliberately excluded only by this client-side check.
                let oldest = (samples ?? [])
                    .filter { !Self.isNoopAuthored($0) }
                    .map { $0.startDate }
                    .min()
                finish((oldest, newAnchor))
            }
        }
        return read ?? (nil, nil)
    }

    /// Commit a type's advanced HealthKit anchor to UserDefaults. Called only once the sync that consumes
    /// the window has committed (or when there was nothing to ingest), so a bailed sync leaves the prior
    /// anchor in place for the next observer wake to re-fetch. Skips a nil-archive rather than clobber a
    /// good cursor. (@bhelm)
    private func persistAnchor(_ anchor: HKQueryAnchor, for type: HKSampleType) {
        guard let data = try? NSKeyedArchiver.archivedData(withRootObject: anchor, requiringSecureCoding: true) else { return }
        HealthWriteLedger.store.set(data, forKey: HealthKitBridge.anchorDefaultsKey(for: type))
    }

    /// UserDefaults key for a type's persisted HealthKit anchor. Namespaced so it can't collide with
    /// other app defaults, and keyed by the stable HK identifier so it survives across launches.
    private static func anchorDefaultsKey(for type: HKSampleType) -> String {
        "hkAnchor.v1.\(type.identifier)"
    }

    // MARK: - Read → store

    /// Whether a full pass (`sync`'s 30 days) ended moments ago in this run of the app. Opening the app again
    /// within that time skips its own pass, which would read the same days again: about 15 Health reads and
    /// a write-back, also on a reopen after 10 s. Strap data does not come through here.
    /// The oldest day the last pass wrote a day row for (`yyyy-MM-dd`), nil when it wrote none. Weight and body
    /// composition reach years back, past the 30-day window; the refresh after the pass reads all history then.
    @ObservationIgnored private(set) var lastPassOldestDay: String?

    var fullPassIsFresh: Bool {
        guard let lastSync, lastSyncDays >= 30 else { return false }
        let age = Date().timeIntervalSince(lastSync)
        return age >= 0 && age < Self.foregroundSkipWindow
    }

    /// Pull the last `days` of Apple Health into the on-device store under the `apple-health` source,
    /// then write NOOP's own computed metrics back into Health. Safe to call repeatedly (idempotent
    /// upserts keyed by day). `onlyChanges` reads just the days that changed since the last pass, for the pass each
    /// time Aura opens (`HealthChanges`); a sync the wearer asks for reads them all.
    @discardableResult
    func sync(days: Int = 30, onlyChanges: Bool = false) async -> Bool {
        guard auth == .authorized else { return false }
        await retireLeftoverHeartRateExperiment()
        guard job == .idle else {
            // A full sync includes write-back. If new strap data is landing concurrently, guarantee one
            // final write-only reconciliation after the current owner releases the bridge.
            writeBackPending = true
            return false
        }
        job = .syncing
        return await syncPass(days: days, importingFullHistory: false, onlyChanges: onlyChanges)
    }

    /// Everything a pass reads by day: a change in any of them moves how far back the next one goes.
    private var dayTypes: [HKSampleType] {
        readTypes.compactMap { $0 as? HKSampleType }.filter {
            $0 != HKSeriesType.workoutRoute() && $0.identifier != HKQuantityTypeIdentifier.dietaryCaffeine.rawValue
        }
    }
    private static func bodyStart(_ now: Date) -> Date {
        let today = Calendar.current.startOfDay(for: now)
        return Calendar.current.date(byAdding: .day, value: -bodyCompositionLookbackDays, to: today) ?? today
    }
    /// A read of this pass that hands over nothing when it fails did fail.
    @ObservationIgnored private var quietReadFailed = false

    /// Drinks logged in other apps (#949) from the day of `start` to `end`, each with its time and kind. The days'
    /// drinks and sums are replaced whole (`replaceImportedDrinks`), the empty days too, so a drink deleted in the
    /// source app goes here too. Aura's own drinks are left out, and so is another app's copy of one
    /// (`ImportedDrinks`). The names of the apps behind the current day ride along for the water page's Apple Health row.
    ///
    /// Gated on the Water switch (on by default): an import must not fill a feature the user turned off.
    /// A failed read writes nothing, so it is never mistaken for an authoritative zero.
    /// Returns false only when the read failed.
    @discardableResult
    private func importWater(from start: Date, to end: Date) async -> Bool {
        guard NoopHydration.on else { return true }
        guard let type = HKQuantityType.quantityType(forIdentifier: .dietaryWater) else { return true }
        let first = Calendar.current.startOfDay(for: start)
        guard let read = await readWater(type, from: first, to: end) else { return false }
        let defaults = HydrationStore.importedSourcesDefaults
        let links = defaults.dictionary(forKey: HydrationStore.copiedDrinksKey) as? [String: String] ?? [:]
        let counted = ImportedDrinks.counted(read.others, own: read.own, links: links)
        // A short read knows nothing about older copies: their links stay until a full pass finds them gone.
        let inWindow = Set(read.others.map(\.id))
        let days = Calendar.current.dateComponents([.day], from: first, to: end).day ?? 0
        let older = days >= 30 ? [:] : links.filter { !inWindow.contains($0.key) }
        let next = older.merging(counted.links) { _, new in new }
        if next != links { defaults.set(next, forKey: HydrationStore.copiedDrinksKey) }
        // Names first, then the drinks, so the row never shows the new sum with no names.
        let recent = Int(max(start, NoopCycleDay.dayStart(for: end)).timeIntervalSince1970)
        let byDay = Dictionary(grouping: counted.drinks.filter { $0.at >= recent }) {
            Repository.localDayKey(Date(timeIntervalSince1970: TimeInterval($0.at)))
        }
        repo.setImportedHydrationSources(byDay.mapValues { HydrationStore.sourceNames($0.map { (name: $0.app, ml: $0.ml) }) })
        await repo.replaceImportedDrinks(counted.drinks, from: Repository.localDayKey(first), to: Repository.localDayKey(end))
        return true
    }

    /// Every water sample in the window: other apps' drinks, and the ones Aura wrote. nil when the read failed.
    private func readWater(_ type: HKQuantityType, from start: Date, to end: Date) async
        -> (others: [ImportedDrinks.Drink], own: [ImportedDrinks.Own])? {
        let window = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
        let read: [HKQuantitySample]?? = try? await awaitQuery { finish in
            HKSampleQuery(sampleType: type, predicate: window, limit: HKObjectQueryNoLimit, sortDescriptors: nil) { _, found, error in
                finish(error == nil ? found as? [HKQuantitySample] : nil)
            }
        }
        // A read that timed out is a failed read.
        guard let samples = read ?? nil else { return nil }
        var others: [ImportedDrinks.Drink] = [], own: [ImportedDrinks.Own] = []
        for s in samples {
            let at = Int(s.startDate.timeIntervalSince1970), ml = s.quantity.doubleValue(for: .literUnit(with: .milli))
            if Self.isNoopAuthored(s) {
                own.append(.init(key: s.metadata?[HKMetadataKeyExternalUUID] as? String ?? s.uuid.uuidString, at: at, ml: ml))
            } else {
                others.append(.init(id: s.uuid.uuidString, at: at, ml: ml, app: s.sourceRevision.source.name,
                                    kind: ImportedDrinks.kind(named: s.metadata?[HKMetadataKeyFoodType] as? String)))
            }
        }
        return (others, own)
    }

    /// When the last water-only import ran, so a page that opens again within a minute does not read again.
    @ObservationIgnored private var lastWaterImport: Date?

    /// A food, drink and caffeine write is running (`syncIntake`).
    @ObservationIgnored var intakeSyncing = false

    /// Water only, for the water page as it comes into view: today's sum and its apps, without the full pass.
    /// Stands down while another pass holds the bridge (that pass imports water itself), right after a full
    /// pass, and within a minute of the last one.
    func refreshWater() async {
        guard auth == .authorized, job == .idle, !fullPassIsFresh else { return }
        let now = Date()
        if let last = lastWaterImport, now.timeIntervalSince(last) >= 0, now.timeIntervalSince(last) < 60 { return }
        lastWaterImport = now
        await importWater(from: NoopCycleDay.dayStart(for: now), to: now)
    }

    /// A water observer wake: imports only the days the new water touched, not the full pass. Aura's own
    /// drinks (`syncIntake`) are left out by the anchored read, so logging in Aura wakes this for nothing.
    /// The anchor moves only after the import ran.
    private func syncWaterFromObserver(type: HKSampleType) async {
        guard auth == .authorized else { return }
        HealthSyncStats.recordWake()
        let (touched, newAnchor) = await fetchTouchedDayWindow(type: type)
        guard let touched else {
            HealthSyncStats.recordEmptyWake()
            if let newAnchor { persistAnchor(newAnchor, for: type) }
            return
        }
        // A pass in progress reads water too; leave the anchor so the next wake sees this window again.
        guard job == .idle else { return }
        let now = Date()
        lastWaterImport = now
        if await importWater(from: Calendar.current.startOfDay(for: touched), to: now), let newAnchor {
            persistAnchor(newAnchor, for: type)
        }
    }

    private func syncFoodFromObserver(type: HKSampleType) async {
        guard auth == .authorized else { return }
        HealthSyncStats.recordWake()
        let (touched, newAnchor) = await fetchTouchedDayWindow(type: type)
        guard touched != nil else {
            HealthSyncStats.recordEmptyWake()
            if let newAnchor { persistAnchor(newAnchor, for: type) }
            return
        }
        // A pass in progress reads food too; leave the anchor so the next wake sees this again.
        guard job == .idle else { return }
        if await OtherAppFood.refresh(repo: repo, changed: true), let newAnchor { persistAnchor(newAnchor, for: type) }
    }

    /// The two-way pass behind `sync` and the history import. The caller has already taken the gate
    /// (`job` is not idle); this releases it when the pass ends, however it ends.
    private func syncPass(days: Int, importingFullHistory: Bool, onlyChanges: Bool = false) async -> Bool {
        // #1578: time the whole pass — the ~15 aggregate reads, the upserts and the write-back. Recorded in
        // `defer` so an early or thrown exit still contributes; a pass that cost time and then failed is
        // exactly the one a drain report needs to show.
        let passStart = Date()
        lastPassOldestDay = nil
        quietReadFailed = false
        if importingFullHistory { queryLimit = nil }
        defer {
            HealthSyncStats.recordSync(millis: Int(Date().timeIntervalSince(passStart) * 1000))
            queryLimit = Self.queryTimeLimit
            finishHealthPass()
        }
        // Pick up any read or share type this version added (#949, #2644).
        askForNewTypes()
        guard let store = await repo.storeHandle() else { return false }

        func progress(_ value: Double) {
            guard importingFullHistory else { return }
            job = .importingHistory(progress: min(1, max(0, value)))
        }

        let cal = Calendar.current
        let end = Date()
        guard let windowStart = cal.date(byAdding: .day, value: -days, to: cal.startOfDay(for: end)) else { return false }
        // A Fitbit's data, written by the Google Health app, is its own source (`fitbitHealthSource`), not
        // "Apple Health". The general reads below leave it out and the Fitbit reads after them take its
        // nights and day figures, so nothing is counted twice. Heart rate, VO₂ max and workouts stay general.
        let fitbit = await fitbitSources()
        // What changed is looked up before anything is read. A shorter pass (a Health wake) reads its own window and
        // leaves the changes to the next full one. A Fitbit's nights are replaced window by window: always whole.
        let look = days >= 30 && !importingFullHistory
            ? await HealthChanges.look(.days, types: dayTypes, windowStart: windowStart, oldestKept: Self.bodyStart(end),
                                       in: self.store, store: store, now: end) : nil
        var start = windowStart
        var firstWritten: String?
        if onlyChanges, fitbit.isEmpty, case .days(let read, let write)? = look?.reach {
            start = read
            firstWritten = Self.dayString(write)
        }
        // Body composition (weight/body-fat/lean/BMI) is SPARSE and slow-moving — a weigh-in can be weeks
        // or months apart — so the 30-day vitals window frequently holds no sample at all and the metric
        // silently never imports (the daily HR/steps/sleep reads are unaffected). Give these four types a
        // long lookback so the latest value AND the full history land, matching the all-history file
        // importer. A pass that reads only changes needs no lookback: an older weigh-in makes it a whole one.
        let bodyStart = firstWritten == nil ? Self.bodyStart(end) : start

        var byDay: [String: DayAgg] = [:]
        func agg(_ day: String) -> DayAgg { byDay[day] ?? DayAgg() }
        // #2561 follow-up: a nil from a FAILED read is no absence. Each read records its own outcome here and the
        // whole write is held back if any of them failed.
        var failedReads: [String] = []
        func note(_ outcome: HealthRead, _ label: String) {
            if outcome == .failed { failedReads.append(label) }
        }

        let fitbitOnly: NSPredicate? = fitbit.isEmpty ? nil : HKQuery.predicateForObjects(from: fitbit)
        let notFitbit: NSPredicate? = fitbitOnly.map { NSCompoundPredicate(notPredicateWithSubpredicate: $0) }

        // Quantity aggregates per day.
        let restingHeartRateRead = await collect(.restingHeartRate, unit: HKUnit.count().unitDivided(by: .minute()), start: start, end: end, op: .discreteAverage, scope: notFitbit) { day, v in
            var a = agg(day); a.restingHr = v; byDay[day] = a
        }
        note(restingHeartRateRead, "restingHeartRate")
        let heartRateAvgRead = await collect(.heartRate, unit: HKUnit.count().unitDivided(by: .minute()), start: start, end: end, op: .discreteAverage) { day, v in
            var a = agg(day); a.avgHr = v; byDay[day] = a
        }
        note(heartRateAvgRead, "heartRateAvg")
        let heartRateMaxRead = await collect(.heartRate, unit: HKUnit.count().unitDivided(by: .minute()), start: start, end: end, op: .discreteMax) { day, v in
            var a = agg(day); a.maxHr = v; byDay[day] = a
        }
        note(heartRateMaxRead, "heartRateMax")
        let heartRateVariabilitySDNNRead = await collect(.heartRateVariabilitySDNN, unit: .secondUnit(with: .milli), start: start, end: end, op: .discreteAverage) { day, v in
            var a = agg(day); a.hrv = v; byDay[day] = a
        }
        note(heartRateVariabilitySDNNRead, "heartRateVariabilitySDNN")
        let oxygenSaturationRead = await collect(.oxygenSaturation, unit: .percent(), start: start, end: end, op: .discreteAverage, scope: notFitbit) { day, v in
            var a = agg(day); a.spo2 = v * 100; byDay[day] = a   // 0…1 → percent
        }
        note(oxygenSaturationRead, "oxygenSaturation")
        let respiratoryRateRead = await collect(.respiratoryRate, unit: HKUnit.count().unitDivided(by: .minute()), start: start, end: end, op: .discreteAverage, scope: notFitbit) { day, v in
            var a = agg(day); a.respRate = v; byDay[day] = a
        }
        note(respiratoryRateRead, "respiratoryRate")
        let stepsReadOk = await collect(.stepCount, unit: .count(), start: start, end: end, op: .cumulativeSum, scope: notFitbit) { day, v in
            var a = agg(day); a.steps = v; byDay[day] = a
        }
        // Steps is in the ledger as well as behind its own guard below. The guard returns first and so
        // wins the message, but recording it here is what keeps steps covered if that early return is
        // ever removed: the general guard then catches it instead of it silently losing its protection.
        note(stepsReadOk, "stepCount")
        // A failed query is not an empty step history. The next foreground or observer sync can retry.
        guard stepsReadOk != .failed else {
            lastSyncDays = 0
            lastError = String(localized: "Apple Health sync failed: \(String(localized: "Steps"))")
            writeDespiteFailedRead()
            return false
        }
        let activeEnergyBurnedRead = await collect(.activeEnergyBurned, unit: .kilocalorie(), start: start, end: end, op: .cumulativeSum, scope: notFitbit) { day, v in
            var a = agg(day); a.activeKcal = v; byDay[day] = a
        }
        note(activeEnergyBurnedRead, "activeEnergyBurned")
        let basalEnergyBurnedRead = await collect(.basalEnergyBurned, unit: .kilocalorie(), start: start, end: end, op: .cumulativeSum) { day, v in
            var a = agg(day); a.basalKcal = v; byDay[day] = a
        }
        note(basalEnergyBurnedRead, "basalEnergyBurned")
        let vo2MaxRead = await collect(.vo2Max, unit: HKUnit(from: "ml/kg*min"), start: start, end: end, op: .discreteAverage) { day, v in
            var a = agg(day); a.vo2max = v; byDay[day] = a
        }
        note(vo2MaxRead, "vo2Max")
        progress(0.40)
        guard !Task.isCancelled else { return false }

        // Body composition — READ-ONLY import under the apple-health source (#20). Weight, lean mass
        // and BMI are point-in-time readings, so take the latest-of-day; body-fat reads fine as a
        // daily average. Body-fat HealthKit gives a 0…1 fraction, scaled to percent like spo2 above.
        // These use `bodyStart` (long lookback), NOT the 30-day vitals `start`, because they're sparse.
        let bodyMassRead = await collect(.bodyMass, unit: .gramUnit(with: .kilo), start: bodyStart, end: end, op: .discreteMostRecent) { day, v in
            var a = agg(day); a.weightKg = v; byDay[day] = a
        }
        note(bodyMassRead, "bodyMass")
        let bodyFatPercentageRead = await collect(.bodyFatPercentage, unit: .percent(), start: bodyStart, end: end, op: .discreteAverage) { day, v in
            var a = agg(day); a.bodyFatPct = v * 100; byDay[day] = a   // 0…1 → percent
        }
        note(bodyFatPercentageRead, "bodyFatPercentage")
        let leanBodyMassRead = await collect(.leanBodyMass, unit: .gramUnit(with: .kilo), start: bodyStart, end: end, op: .discreteMostRecent) { day, v in
            var a = agg(day); a.leanMassKg = v; byDay[day] = a
        }
        note(leanBodyMassRead, "leanBodyMass")
        let bodyMassIndexRead = await collect(.bodyMassIndex, unit: .count(), start: bodyStart, end: end, op: .discreteMostRecent) { day, v in
            var a = agg(day); a.bmi = v; byDay[day] = a
        }
        note(bodyMassIndexRead, "bodyMassIndex")
        progress(0.60)
        guard !Task.isCancelled else { return false }

        // Sleep minutes per day (asleep stages summed; attributed to wake day).
        await collectSleep(start: start, end: end, scope: notFitbit) { day, asleepMin, deepMin, remMin, coreMin in
            var a = agg(day)
            a.asleepMin = asleepMin; a.deepMin = deepMin; a.remMin = remMin; a.coreMin = coreMin
            byDay[day] = a
        }
        let sleepRead = !quietReadFailed

        // The Fitbit's own day figures and nights. Its resting HR, SpO₂ and breathing come as one sample
        // per day, stamped at the start of the day whose night they describe; its sleep comes as stage
        // blocks, joined here into nights. The read starts a day early so the window's first night is read
        // whole, and only nights starting inside the window are stored, matching the reconcile below.
        var fitbitByDay: [String: DayAgg] = [:]
        var fitbitMainNights: [String: WearableSleepSession] = [:]
        var fitbitNights: [WearableSleepSession] = []
        var fitbitHeartRate: [HRSample] = []
        // With Google signed in for sleep and activity, the Google Health API carries the Fitbit's whole record
        // (`GoogleHealthLink`), so Apple Health's copy of it is neither read nor written here.
        let fitbitThroughHealth = !GoogleHealthLink.carriesFitbit
        if let fitbitOnly, fitbitThroughHealth {
            // Its heart rate, for the Effort of a day without the strap: the whole window once, then the last
            // two days on each sync, so a long read does not run on every Health wake.
            let hrFrom = UserDefaults.standard.bool(forKey: Self.fitbitHeartRateBackfilledKey)
                ? max(start, end.addingTimeInterval(-2 * 86_400)) : start
            if let samples = await heartRateSamples(start: hrFrom, end: end, scope: fitbitOnly) {
                fitbitHeartRate = samples
            } else {
                failedReads.append("fitbitHeartRate")
            }
            func fit(_ day: String) -> DayAgg { fitbitByDay[day] ?? DayAgg() }
            let bpm = HKUnit.count().unitDivided(by: .minute())
            note(await collect(.restingHeartRate, unit: bpm, start: start, end: end, op: .discreteAverage,
                               scope: fitbitOnly) { day, v in var a = fit(day); a.restingHr = v; fitbitByDay[day] = a },
                 "fitbitRestingHeartRate")
            note(await collect(.oxygenSaturation, unit: .percent(), start: start, end: end, op: .discreteAverage,
                               scope: fitbitOnly) { day, v in var a = fit(day); a.spo2 = v * 100; fitbitByDay[day] = a },
                 "fitbitOxygenSaturation")
            note(await collect(.respiratoryRate, unit: bpm, start: start, end: end, op: .discreteAverage,
                               scope: fitbitOnly) { day, v in var a = fit(day); a.respRate = v; fitbitByDay[day] = a },
                 "fitbitRespiratoryRate")
            note(await collect(.stepCount, unit: .count(), start: start, end: end, op: .cumulativeSum,
                               scope: fitbitOnly) { day, v in var a = fit(day); a.steps = v; fitbitByDay[day] = a },
                 "fitbitStepCount")
            note(await collect(.activeEnergyBurned, unit: .kilocalorie(), start: start, end: end, op: .cumulativeSum,
                               scope: fitbitOnly) { day, v in var a = fit(day); a.activeKcal = v; fitbitByDay[day] = a },
                 "fitbitActiveEnergyBurned")
            let readFrom = cal.date(byAdding: .day, value: -1, to: start) ?? start
            if let samples = await sleepSamples(start: readFrom, end: end, scope: fitbitOnly) {
                let nights = HealthSleepNights.sessions(samples.map {
                    HealthSleepNights.Sample(start: $0.startDate, end: $0.endDate, value: $0.value)
                })
                let firstDay = HealthKitBridge.dayString(start)
                fitbitMainNights = HealthSleepNights.mainNights(nights).filter { $0.key >= firstDay }
                fitbitNights = nights.filter { $0.start >= start }
                if let model = samples.lazy.compactMap({ $0.device?.model }).first(where: { !$0.isEmpty }) {
                    UserDefaults.standard.setIfChanged(model, forKey: Repository.fitbitModelKey)
                }
            } else {
                failedReads.append("fitbitSleep")
            }
        }
        progress(0.75)
        guard !Task.isCancelled else { return false }

        // #2561 follow-up: hold the whole write back if ANY aggregate read failed. A held pass loses nothing,
        // since the next foreground or observer sync re-reads the same window.
        guard failedReads.isEmpty else {
            lastSyncDays = 0
            lastError = String(localized: "Apple Health sync failed: \(failedReads.joined(separator: ", "))")
            writeDespiteFailedRead()
            return false
        }

        // What the window's own days may lose (`mergeHealthDays`). A read says nothing about a missing value alone: the
        // type may be switched off for Aura, or Health on a new phone may still be filling up. So Health has to have
        // reported a deletion, and the type has to have given at least one value. A Fitbit's days are the Fitbit's own.
        var gone: HealthDayFields = []
        // A day that lost its last value is not in `byDay`. It is looked for from the first day that Health still has
        // more than body data for, since a new phone's Health can start later than Aura's rows.
        var emptyDaysFrom: String?
        if look?.removed == true {
            if fitbitOnly == nil {
                let first = Self.dayString(windowStart)
                emptyDaysFrom = byDay.filter { day, a in
                    day >= first && (a.steps != nil || a.activeKcal != nil || a.avgHr != nil || a.restingHr != nil
                                     || a.asleepMin != nil)
                }.keys.min()
            }
            func readable(_ field: HealthDayFields, _ value: KeyPath<DayAgg, Double?>) {
                if byDay.values.contains(where: { $0[keyPath: value] != nil }) { gone.insert(field) }
            }
            readable(.steps, \.steps); readable(.activeKcal, \.activeKcal); readable(.basalKcal, \.basalKcal)
            readable(.vo2max, \.vo2max); readable(.avgHr, \.avgHr); readable(.maxHr, \.maxHr)
            readable(.weight, \.weightKg); readable(.restingHr, \.restingHr); readable(.hrv, \.hrv)
            readable(.spo2, \.spo2); readable(.respRate, \.respRate)
            if sleepRead { readable(.sleep, \.asleepMin) }
        }
        if fitbitOnly != nil, !importingFullHistory {
            gone.formUnion([.steps, .activeKcal, .restingHr, .spo2, .respRate])
            if sleepRead { gone.insert(.sleep) }
        }

        // The day before the first one to write was read only for what runs over midnight.
        if let firstWritten { byDay = byDay.filter { $0.key >= firstWritten } }

        // Build + upsert the store rows under the apple-health source.
        let appleRows = byDay.map { (day, a) in
            AppleDaily(day: day, steps: a.steps.map { Int($0) },
                       activeKcal: a.activeKcal, basalKcal: a.basalKcal, vo2max: a.vo2max,
                       avgHr: a.avgHr.map { Int($0.rounded()) }, maxHr: a.maxHr.map { Int($0.rounded()) },
                       walkingHr: nil, weightKg: a.weightKg)
        }
        let dmRows = byDay.map { (day, a) in
            DailyMetric(day: day, totalSleepMin: a.asleepMin, efficiency: nil,
                        deepMin: a.deepMin, remMin: a.remMin, lightMin: a.coreMin, disturbances: nil,
                        restingHr: a.restingHr.map { Int($0.rounded()) }, avgHrv: a.hrv,
                        recovery: nil, strain: nil, exerciseCount: nil,
                        spo2Pct: a.spo2, skinTempDevC: nil, respRateBpm: a.respRate,
                        avgSdnn: a.hrv)   // Apple's HRV IS SDNN — mirror it into the SDNN field too
        }
        // Flatten to the generic metricSeries the shared Apple Health screen, the Today apple-health
        // sparklines, and the Metric Explorer read from — repo.series(key:source:"apple-health")
        // queries ONLY metricSeries, so without this every tile/chart renders "—" after a successful
        // sync. Reuse the importer's canonical key mapping so the keys match the macOS path exactly.
        // Body composition (weight/body_fat/lean_mass/bmi) now reads live on iOS (#20) and flows
        // through the same metricPoints keys as the file importer. iOS still doesn't collect
        // awake/in-bed minutes, so those stay nil and emit no points — correct.
        let aggregates = byDay.map { (day, a) in
            AppleDailyAggregate(
                day: day,
                restingHr: a.restingHr,
                hrvSDNN: a.hrv,
                spo2Pct: a.spo2,
                respRate: a.respRate,
                avgHr: a.avgHr,
                maxHr: a.maxHr,
                steps: a.steps,
                activeKcal: a.activeKcal,
                basalKcal: a.basalKcal,
                vo2max: a.vo2max,
                weightKg: a.weightKg,
                bodyFatPct: a.bodyFatPct,
                leanMassKg: a.leanMassKg,
                bmi: a.bmi,
                asleepMin: a.asleepMin,
                deepMin: a.deepMin,
                remMin: a.remMin,
                coreMin: a.coreMin
            )
        }
        let points = AppleHealthAggregator.metricPoints(aggregates)
            .map { MetricPoint(day: $0.day, key: $0.key, value: $0.value) }

        // Workouts the user logged in Apple Health (Apple Watch rings, gym apps, etc.). macOS already
        // imports these from a static Health export and Android reads them from Health Connect; iOS now
        // reads them live on-device too, so the platforms reach parity. ON-DEVICE ONLY: this is a plain
        // HealthKit read of workouts NOOP did NOT author, never any cloud/3rd-party API. (#835)
        let workoutRows = await collectWorkouts(start: start, end: end)
        progress(0.85)
        guard !Task.isCancelled else { return false }

        // Persist all the apple-health rows AND write back, advancing lastSync only when the WHOLE
        // round-trip succeeds. The three read-side upserts used to be swallowed by `try?`, so a failed
        // import (e.g. a disk-full GRDB write) dropped rows yet still cleared lastError and advanced
        // lastSync — a false "success", and the next delta sync skipped the window. (Reimplemented
        // from @vulnix0x4's PR #375.)
        lastPassOldestDay = byDay.keys.min()
        do {
            try await store.mergeHealthDays(apple: appleRows, daily: dmRows, gone: gone,
                                            goneFrom: Self.dayString(windowStart), emptyDaysFrom: emptyDaysFrom,
                                            deviceId: appleDeviceId)
            try await store.upsertMetricSeries(points, deviceId: appleDeviceId)
            if !workoutRows.isEmpty { try await store.upsertWorkouts(workoutRows, deviceId: appleDeviceId) }
            if fitbitOnly != nil {
                if fitbitThroughHealth {
                    try await FitbitStore.store(
                        days: fitbitByDay.mapValues { FitbitStore.Day(restingHr: $0.restingHr, spo2: $0.spo2,
                                                                      respRate: $0.respRate, steps: $0.steps,
                                                                      activeKcal: $0.activeKcal) },
                        mainNights: fitbitMainNights, nights: fitbitNights, start: start, end: end, store: store)
                    if !fitbitHeartRate.isEmpty {
                        _ = try await store.insert(Streams(hr: fitbitHeartRate), deviceId: Repository.fitbitHealthSource)
                        UserDefaults.standard.setIfChanged(true, forKey: Self.fitbitHeartRateBackfilledKey)
                    }
                }
                // Syncs before the Fitbit had its own source wrote its values into "Apple Health" series;
                // those days now come from the Fitbit, so the old Apple Health points for them go. Skipped
                // on a full-history import, whose window reaches days live Health may no longer hold.
                if !importingFullHistory {
                    try await dropStaleApplePoints(points, from: start, to: end, store: store)
                }
            }
            // Imported water (#949), after the rows above have landed (`importWater`).
            let waterRead = await importWater(from: start, to: end)
            // Imported caffeine (#949) — only the last `CaffeineLogStore.retentionHours`, because the
            // store prunes past that on load and the decay estimate is long dead by then. Reading the
            // full 30-day sync window would hand over hundreds of samples for them all to be dropped.
            //
            // The caffeine card is manual-first and shows nothing until something is logged, so unlike
            // hydration there is no separate opt-in toggle to gate on: an empty Health cupboard still
            // leaves the card exactly as quiet as it is today.
            if let caffeineStart = cal.date(byAdding: .hour,
                                            value: -Int(CaffeineLogStore.retentionHours), to: end) {
                // nil means the READ failed; only an actual empty result is allowed to clear the set.
                if let imported = await collectCaffeine(start: caffeineStart, end: end) {
                    LogBook.$source.withValue(.health) { CaffeineLogStore.shared.replaceImported(imported) }
                }
            }
            // Meals other apps logged, so a fast ends at them too. Read-only, never stored as food.
            await OtherAppFood.refresh(repo: repo)
            // Hourly step counts (v41-apple-step-hour). `appleDaily.steps` above flattens a whole day to
            // one total, so an hour the phone spent dead/on a desk is invisible — the day just reads low.
            // Walk the same window at HOURLY granularity into `appleStepHour` so a UI can show the shape
            // of the day. First run ever (flag unset) widens to 90 days back: HealthKit keeps hourly
            // statistics historically, so this answers PAST days retroactively rather than only from the
            // day it ships; later syncs re-cover the normal start...end window like the daily collectors.
            //
            // Collected HERE (not earlier) so a transient HealthKit error throws into the existing catch
            // below and the backfill flag is never set — a failed first run retries next sync instead of
            // permanently skipping the one-time 90-day widen.
            let hourlyStepsBackfilled = UserDefaults.standard.bool(forKey: Self.hourlyStepsBackfilledKey)
            let hourlyStepsStart: Date = hourlyStepsBackfilled ? start
                : (cal.date(byAdding: .day, value: -90, to: cal.startOfDay(for: end)) ?? start)
            var hourlySteps = try await collectHourlySteps(start: hourlyStepsStart, end: end)
            if hourlyStepsBackfilled, let firstWritten {
                hourlySteps.removeAll { Self.dayString(Date(timeIntervalSince1970: TimeInterval($0.ts))) < firstWritten }
            }
            // Only mark the backfill done once hourly data actually lands. HealthKit returns EMPTY (not
            // an error) when step read-access is denied, and users grant Health scopes incrementally — so
            // gating on non-empty, not merely on no-throw, stops a deny-then-grant sequence from burning
            // the one-time 90-day widen before the user ever authorises steps. A genuinely step-less
            // window just re-scans next sync: cheap, bounded, self-healing.
            if !hourlySteps.isEmpty {
                try await store.upsertAppleStepHours(hourlySteps, deviceId: appleDeviceId)
                if !hourlyStepsBackfilled {
                    UserDefaults.standard.set(true, forKey: Self.hourlyStepsBackfilledKey)
                }
            }
            if let look, waterRead, !quietReadFailed {
                await HealthChanges.landed(look, whole: firstWritten == nil, store: store, now: end)
            }
            // A weigh-in deleted in Health goes here too, when it is known to be the one stored.
            if look != nil {
                await HealthChanges.takeBackDeletedBody(deviceId: appleDeviceId, oldestKept: Self.bodyStart(end),
                                                        in: self.store, store: store)
            }
            // Days an old weigh-in emptied before `mergeHealthDays`, once and piece by piece, beside this pass.
            if look != nil {
                let device = appleDeviceId, before = Self.dayString(windowStart)
                Task(priority: .utility) {
                    while (try? await store.repairEmptiedHealthDays(deviceId: device, before: before)) == true {
                        await Task.yield()
                    }
                }
            }
            try await writeBack(whoopStore: store)
            await rescoreImportedWorkoutsIfNeeded(store: store)
            await calibrateStrapSteps(repo: repo)
            // The Fitbit from the Google Health API: its whole record, or its HRV and skin temperature on a sign-in
            // from before sleep and activity were asked for (at most half-hourly).
            if GoogleHealthLink.isConfigured { await GoogleHealthLink.shared.sync(repo: repo) }
            lastSync = Date()
            // Record the window alongside the time: an observer wake may only stand down for a sync that
            // actually covered ITS days (see `observerCoalesceWindow`). Set on the success path only.
            lastSyncDays = days
            if importingFullHistory, !Task.isCancelled {
                lastFullHistoryImport = lastSync
                UserDefaults.standard.set(lastSync, forKey: Self.lastFullHistoryImportKey)
            }
            lastError = nil
            // Newest realistic weigh-in from this sync, for the one-time profile seed. Latest = the
            // highest day key carrying a >10 kg reading; nil when Health held none.
            let newestWeight = appleRows
                .filter { ($0.weightKg ?? 0) > 10 }
                .max { $0.day < $1.day }?
                .weightKg
            // A pass over the last days alone cannot say that Health holds no weight.
            if newestWeight != nil || firstWritten == nil { latestImportedWeightKg = newestWeight }
            progress(1)
            return true
        } catch {
            // A failed sync must never let a later wake skip on the strength of it — the rows it would
            // have written are not there. Clearing the window means `window <= lastSyncDays` cannot hold.
            lastSyncDays = 0
            lastError = String(localized: "Apple Health sync failed: \(error.localizedDescription)")
            return false
        }
    }

    /// Build the local Apple-Health history used by long-range Coach questions. This is an explicit
    /// action because a multi-year HealthKit query can take noticeable time; subsequent normal syncs
    /// remain incremental/short-window. Ten years matches the existing sparse body-composition lookback.
    func startFullHistoryImport() {
        guard auth == .authorized, job == .idle else { return }
        // Publish synchronously so the view cannot mistake the scheduling gap for a completed import.
        job = .importingHistory(progress: 0)
        fullHistoryTask = Task { [weak self] in
            guard let self else { return }
            _ = await self.syncPass(days: Self.bodyCompositionLookbackDays, importingFullHistory: true)
            self.fullHistoryTask = nil
        }
    }

    /// HealthKit queries are cooperative: the current aggregate query may finish, but no later category
    /// or database write is started after cancellation. A later tap safely starts the full, idempotent
    /// import again; day-keyed upserts prevent duplicates.
    func cancelFullHistoryImport() {
        fullHistoryTask?.cancel()
        fullHistoryTask = nil
    }

    /// Write-back only, for when fresh strap data lands (#1021).
    ///
    /// `sync` is the two-way pass and runs on foreground entry, which is the wrong moment: the same
    /// scenePhase block kicks the strap offload, so the write raced the data it was meant to publish and
    /// last night's sleep only reached Health on the NEXT app open. `AppModel.refreshAfterCompletedBackfill`
    /// is the real "new data landed" signal - the same one #980 already publishes the widget from - and it
    /// also fires for a backfill that completes while the app is backgrounded.
    ///
    /// Deliberately not `sync()`: that would re-read 30 days out of Health and re-run the hydration /
    /// caffeine imports on every offload, to write the same rows. The Android twin is the same shape -
    /// `WhoopBleClient` calls `HealthConnectWriter.write` after the backfill, not a full re-sync.
    ///
    /// `lastSync` is left alone: it marks the last full two-way pass, and a write-only run advancing it
    /// would misreport when NOOP last READ from Health.
    ///
    /// Shares the `syncing` flag with `sync()` on purpose: two write-backs must never interleave, because
    /// the vitals dedup deletes our prior samples for a key before saving the fresh batch. A call that
    /// arrives while another pass owns the bridge is coalesced into one final reconciliation rather than
    /// being dropped until the next app open.
    @discardableResult
    func writeBackAfterNewData() async -> Bool {
        // A backfill routinely completes in a process that was never foregrounded (a background offload,
        // or a BLE relaunch) - the case this exists for. `auth` is still `.unknown` there, because the
        // only resume runs on scenePhase == .active, so without this the guard below would silently drop
        // exactly the writes this is meant to deliver. Idempotent, and never prompts: it reads share
        // status, and its re-request for new types is foreground-gated.
        refreshAuthIfPreviouslyGranted()
        // No authorization is a successful no-op for a background task. The scheduler is cancelled by
        // its app-owned operation after observing this state, so it does not keep waking unnecessarily.
        guard auth == .authorized else { return true }
        // Health refuses reads and writes while the phone is locked, and offloads keep landing overnight, so a
        // locked pass read two weeks from the store only to fail. Owe it and run it once the phone is unlocked.
        guard UIApplication.shared.isProtectedDataAvailable else {
            writeBackOwedUntilUnlock = true
            observeUnlockOnce()
            return true
        }
        guard job == .idle else {
            writeBackPending = true
            return true
        }
        job = .writingBack
        let afterFailedRead = writeBackFollowsFailedRead
        writeBackFollowsFailedRead = false
        defer { finishHealthPass() }
        guard let store = await repo.storeHandle() else { return false }
        do {
            try await writeBack(whoopStore: store)
            if !afterFailedRead { lastError = nil }
            return true
        } catch {
            lastError = String(localized: "Apple Health sync failed: \(error.localizedDescription)")
            return false
        }
    }

    /// A write-back arrived while the phone was locked and has not run yet.
    @ObservationIgnored private var writeBackOwedUntilUnlock = false
    @ObservationIgnored private var unlockObserver: NSObjectProtocol?

    /// Runs the owed write-back once protected data is available again.
    private func observeUnlockOnce() {
        guard unlockObserver == nil else { return }
        unlockObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if let observer = self.unlockObserver { NotificationCenter.default.removeObserver(observer) }
                self.unlockObserver = nil
                guard self.writeBackOwedUntilUnlock else { return }
                self.writeBackOwedUntilUnlock = false
                Task { await self.writeBackAfterNewData() }
            }
        }
    }

    /// A pass that could not read Health still writes the strap's own values: the two have nothing to do with
    /// each other, and a read that keeps failing must not keep the strap's data out of Health.
    private func writeDespiteFailedRead() {
        writeBackPending = true
        writeBackFollowsFailedRead = true
    }

    /// Release the single-flight gate and service one coalesced fresh-data signal. Scheduling a new task
    /// (rather than recursing in the defer) guarantees the current pass has fully returned first.
    private func finishHealthPass() {
        job = .idle
        guard writeBackPending else { return }
        writeBackPending = false
        Task { await writeBackAfterNewData() }
    }

    // MARK: - Write back (NOOP → Health)

    /// Write NOOP's strap-derived data into Apple Health: sleep sessions with full stage segments,
    /// the continuous 1-minute heart-rate stream, strap/manual workouts, and the nightly vitals
    /// (resting HR, HRV, SpO₂, respiratory rate) stamped at that day's wake time.
    ///
    /// Each feature saves independently and guards on ITS OWN type's share status, so one declined
    /// Health checkbox (or a save error) skips that feature without sinking the rest; the first error
    /// is rethrown at the end so `sync` still surfaces it in `lastError` without advancing `lastSync`.
    ///
    /// Dedup model (vitals): each emitted sample carries a deterministic `HKMetadataKeyExternalUUID`
    /// from `noopDeviceId + metric + day`. Before saving, we delete any of *our* prior samples that
    /// carry the same key (scoped to `HKSource.default()` so we never touch another app's data) and
    /// then save the fresh batch. HealthKit assigns a new UUID per save, so the previous strategy
    /// (no metadata, no delete) flooded Health with duplicates on every `sync()`.
    ///
    /// Throws on save failure so the caller can decide whether to advance `lastSync`.
    private func writeBack(whoopStore: WhoopStore) async throws {
        guard auth == .authorized else { return }
        try await HealthChanges.duringOwnWrite(.days, types: dayTypes, oldestKept: Self.bodyStart(Date()), in: store) {
            try await writeOwnData(whoopStore: whoopStore)
        }
    }

    private func writeOwnData(whoopStore: WhoopStore, days: Int = 14) async throws {
        strapDevice = Self.healthDevice(
            (try? DeviceRegistryStore(dbQueue: whoopStore.registryWriter).all())?.first { $0.id == noopDeviceId })
        let now = Date()
        // Most passes send only what is new or changed (`HealthWriteLedger`); once a day one sends it all.
        let full = HealthWriteLedger.fullPassDue(now: now)
        guard let fromDate = Calendar.current.date(byAdding: .day, value: -days, to: now) else { return }
        let fromTs = Int(fromDate.timeIntervalSince1970)
        let nowTs = Int(now.timeIntervalSince1970)

        // Sleep sessions drive both the sleep write and the vitals' wake-time stamps: computed
        // sessions (deviceId + "-noop") first, imported rows override on startTs collision — the
        // same source precedence as the dailies union below and IntelligenceEngine's sleep reads.
        // Read a night wider than the window, so a night split on a mid-night wake is planned whole.
        let sleepFrom = max(0, fromTs - HealthWriteback.sleepReadLeadSeconds)
        let computedSleeps = (try? await whoopStore.sleepSessions(deviceId: computedDeviceId, from: sleepFrom, to: nowTs, limit: 200)) ?? []
        let importedSleeps = (try? await whoopStore.sleepSessions(deviceId: noopDeviceId, from: sleepFrom, to: nowTs, limit: 200)) ?? []
        var sleepsByStart: [Int: CachedSleepSession] = [:]
        for s in computedSleeps { sleepsByStart[s.startTs] = s }
        for s in importedSleeps { sleepsByStart[s.startTs] = s }
        // A night the strap may still be recording is held back, with its day's vitals, until it closes
        // (`HealthWriteback.nightIsStillOpen`).
        // The strap's own heart rate, the same stream the HR write reads, so an Apple Watch still recording
        // cannot make a strap night that stopped at its sync frontier look finished.
        let newestHeartRateTs = (try? await whoopStore.hrFingerprint(deviceId: noopDeviceId, from: nowTs - 2 * 86_400,
                                                                     to: nowTs).maxTs) ?? 0
        let openStarts = Set(computedSleeps.filter {
            HealthWriteback.nightIsStillOpen(endTs: $0.endTs, newestHeartRateTs: newestHeartRateTs, now: nowTs)
        }.map(\.startTs))
        let sessions = sleepsByStart.keys.sorted().filter { !openStarts.contains($0) }.map { sleepsByStart[$0]! }
        let openDays = Set(computedSleeps.filter { openStarts.contains($0.startTs) }
            .map { HealthKitBridge.dayString(Date(timeIntervalSince1970: TimeInterval($0.endTs))) })

        var firstError: Error?
        var reportEntries: [HealthWritebackReport.Entry] = []
        func attempt(_ id: String, types: [HKObjectType], _ op: () async throws -> Int) async {
            let authorized = types.filter { store.authorizationStatus(for: $0) == .sharingAuthorized }.count
            do {
                let count = try await op()
                reportEntries.append(.init(id: id, count: count,
                                           authorizedTypes: authorized, totalTypes: types.count,
                                           detail: count == 0
                                            ? String(localized: "No data")
                                            : String(localized: "Saved")))
            } catch {
                reportEntries.append(.init(id: id, count: 0,
                                           authorizedTypes: authorized, totalTypes: types.count,
                                           detail: error.localizedDescription))
                if firstError == nil { firstError = error }
            }
        }
        let vitalTypes: [HKObjectType] = [
            HKQuantityType.quantityType(forIdentifier: .restingHeartRate),
            HKQuantityType.quantityType(forIdentifier: .heartRateVariabilitySDNN),
            HKQuantityType.quantityType(forIdentifier: .oxygenSaturation),
            HKQuantityType.quantityType(forIdentifier: .respiratoryRate),
        ].compactMap { $0 }
        // #1503: one-off sweep to clear records stranded under the OLD device-id-keyed scheme.
        // The old keys embedded the active strap id (`noop:<deviceId>:<kind>:<identity>`), which
        // became unreachable after a re-pair. The new keys drop the id segment, so the normal
        // delete-then-write can never find the old records. This sweep deletes ALL of our prior
        // records in the write-back window by `HKSource.default()` + date range (the same pattern
        // the HR path uses), then the normal writes re-add them under the new keys. Runs once,
        // gated by a UserDefaults flag, BEFORE the new-key writes so nothing is lost.
        do {
            try await migrateStrandedHealthRecords(fromTs: fromTs, nowTs: nowTs)
        } catch {
            if firstError == nil { firstError = error }
        }
        await attempt("Vitals", types: vitalTypes) {
            try await writeVitals(whoopStore: whoopStore, days: days, sessions: sessions, holdingDays: openDays, full: full)
        }
        await attempt("Sleep", types: [HKObjectType.categoryType(forIdentifier: .sleepAnalysis)].compactMap { $0 }) {
            let count = try await writeSleep(sessions: sessions, fromTs: fromTs, toTs: nowTs, full: full)
            try await retireUntimedSleepOnce(whoopStore: whoopStore, before: sleepFrom)
            return count
        }
        await attempt("Heart rate", types: [HKQuantityType.quantityType(forIdentifier: .heartRate)].compactMap { $0 }) {
            let current = try await writeHeartRate(whoopStore: whoopStore, fromTs: fromTs, nowTs: nowTs, full: full)
            let migrated = try await continueHeartRateEncodingMigration(whoopStore: whoopStore)
            return current + migrated
        }
        if Self.beatsOn {
            let nights = HealthWriteback.sleepEntriesOwned(Self.sleepPlan(sessions: sessions), fromTs: fromTs, toTs: nowTs).write
                .map { (key: $0.keyStartTs, from: $0.spanStart, to: $0.spanEnd) }
            await attempt("Heartbeats", types: [HKSeriesType.heartbeat()]) {
                try await writeHeartbeats(nights: nights, device: strapDevice, repo: repo, now: now)
            }
        }
        await attempt("Workouts", types: [.workoutType()]) {
            let workouts = try await writeWorkouts(whoopStore: whoopStore, fromTs: fromTs, toTs: nowTs, full: full)
            return workouts + (try await writeTallyWorkouts(whoopStore: whoopStore, fromTs: fromTs, toTs: nowTs))
        }
        lastWritebackReport = .init(completedAt: Date(), entries: reportEntries)
        if let firstError { throw firstError }
        if full { HealthWriteLedger.fullPassDone(now: now) }
    }

    /// Imported values win field-by-field; computed rows fill only values the import did not carry.
    static func mergeVitalRows(computed: [DailyMetric], imported: [DailyMetric]) -> [DailyMetric] {
        var byDay: [String: DailyMetric] = [:]
        for row in computed { byDay[row.day] = row }
        for row in imported {
            byDay[row.day] = byDay[row.day].map { row.fillingNilFields(from: $0) } ?? row
        }
        return byDay.keys.sorted().map { byDay[$0]! }
    }

    /// UserDefaults key for the #1503 stranded-records sweep completion set. Stores the set of
    /// type ids whose sweep delete has SUCCEEDED, so a type that was unauthorized or whose delete
    /// failed is retried on a later write-back run rather than abandoned. Per-type (not a single
    /// boolean) because partial authorization is a supported state: a user who granted sleep but
    /// declined workouts must still get the stranded workouts swept once they later grant workouts,
    /// and a `deleteObjects` that threw must not read as "already done".
    private static let strandedRecordsSweptKey = "hkStrandedRecordsSweptTypes.v1"

    /// Stable type ids used in the per-type swept set. The quantity identifiers are the
    /// `HKQuantityTypeIdentifier` raw values; sleep and workout use fixed labels so the set is
    /// round-trippable through UserDefaults without depending on HealthKit type object identity.
    private static let sleepSweepTypeId = "sleepAnalysis"
    private static let workoutSweepTypeId = "workout"

    /// One-off migration (#1503): delete ALL of our prior Apple Health records in the write-back
    /// window that were written under the old device-id-keyed scheme. The old keys embedded the
    /// active strap id, which became unreachable after a re-pair; the new keys drop the id segment.
    /// This sweep uses `HKSource.default()` + date range (like the HR path) to reach records the
    /// new key-based delete predicate can never find. Runs BEFORE the new-key writes so the fresh
    /// batch re-adds everything under the stable keys.
    ///
    /// Completion is tracked PER-TYPE (not a single boolean): a type is marked swept only when its
    /// `deleteObjects` call returned a result (succeeded, even if it deleted zero records). A type
    /// that was unauthorized or whose delete threw is left un-swept, so a later authorization grant
    /// or a successful retry finishes the migration instead of abandoning the stranded records.
    /// The decision helpers live in `HealthWriteback` so they are unit-tested without HealthKit.
    private func migrateStrandedHealthRecords(fromTs: Int, nowTs: Int) async throws {
        let defaults = UserDefaults.standard
        let swept: Set<String> = Set(defaults.stringArray(forKey: Self.strandedRecordsSweptKey) ?? [])
        let bySource = HKQuery.predicateForObjects(from: HKSource.default())
        let byDate = HKQuery.predicateForSamples(
            withStart: Date(timeIntervalSince1970: TimeInterval(fromTs)),
            end: Date(timeIntervalSince1970: TimeInterval(nowTs) + 60),
            options: [])
        let pred = NSCompoundPredicate(andPredicateWithSubpredicates: [bySource, byDate])
        var succeededThisRun: Set<String> = []
        // Vitals: each quantity type that carried an id-keyed external UUID.
        for id in Self.quantityWriteIds {
            let typeId = id.rawValue
            guard !swept.contains(typeId),
                  let type = HKQuantityType.quantityType(forIdentifier: id),
                  store.authorizationStatus(for: type) == .sharingAuthorized else { continue }
            // `try?` returns nil on throw — a failure is NOT recorded as swept, so it retries next run.
            if (try? await store.deleteObjects(of: type, predicate: pred)) != nil {
                succeededThisRun.insert(typeId)
            }
        }
        // Sleep.
        if !swept.contains(Self.sleepSweepTypeId),
           let sleep = HKObjectType.categoryType(forIdentifier: .sleepAnalysis),
           store.authorizationStatus(for: sleep) == .sharingAuthorized {
            if (try? await store.deleteObjects(of: sleep, predicate: pred)) != nil {
                succeededThisRun.insert(Self.sleepSweepTypeId)
            }
        }
        // Workouts.
        if !swept.contains(Self.workoutSweepTypeId),
           store.authorizationStatus(for: .workoutType()) == .sharingAuthorized {
            if (try? await store.deleteObjects(of: .workoutType(), predicate: pred)) != nil {
                succeededThisRun.insert(Self.workoutSweepTypeId)
            }
        }
        // Persist only the types that actually succeeded this run; the rest stay pending.
        if !succeededThisRun.isEmpty {
            let updated = HealthWriteback.strandedSweepResult(swept: swept, succeededThisRun: succeededThisRun)
            defaults.set(Array(updated), forKey: Self.strandedRecordsSweptKey)
        }
    }

    /// The nightly vitals write (the original write-back), now stamped at the day's wake time when
    /// that day has a sleep session — a real timestamp inside the night the value describes, instead
    /// of a fabricated noon. Keys are unchanged, so re-stamped samples replace their noon ancestors.
    private func writeVitals(whoopStore: WhoopStore, days: Int, sessions: [CachedSleepSession],
                             holdingDays: Set<String> = [], full: Bool = true) async throws -> Int {
        let cal = Calendar.current
        let to = HealthKitBridge.dayString(Date())
        guard let fromDate = cal.date(byAdding: .day, value: -days, to: Date()) else { return 0 }
        let from = HealthKitBridge.dayString(fromDate)

        // day (of wake) → mid-night instant of that day's longest bridged night, attributed by wake like
        // collectSleep's end-date attribution, from the same night plan the sleep write exports.
        let instantByDay = HealthWriteback.vitalsInstantByDay(Self.sleepPlan(sessions: sessions)) {
            HealthKitBridge.dayString(Date(timeIntervalSince1970: TimeInterval($0)))
        }
        // Read NOOP's COMPUTED dailies (deviceId + "-noop"), which is the only place a strap-only
        // user's recovery/HRV/RHR/SpO₂/resp lives, then union with any imported `noopDeviceId` rows so
        // a user who ALSO imported a WHOOP export still gets the imported values. Imported overrides
        // computed per day, matching the dashboard's source precedence.
        let computed = (try? await whoopStore.dailyMetrics(deviceId: computedDeviceId, from: from, to: to)) ?? []
        let imported = (try? await whoopStore.dailyMetrics(deviceId: noopDeviceId, from: from, to: to)) ?? []
        // A day whose night is still open is held back until it closes (upstream 12.0).
        let rows = HealthKitBridge.mergeVitalRows(computed: computed, imported: imported)
            .filter { !holdingDays.contains($0.day) }
        // The #103 candidate lives in metricSeries rather than on the daily row, because it is
        // instrumentation and deliberately not a `DailyMetric` field. Read once, keyed by day.
        var spo2CandidateByDay: [String: Int] = [:]
        if PuffinExperiment.spo2CandidateHealthWriteEnabled {
            let points = (try? await whoopStore.metricSeries(
                deviceId: noopDeviceId + "-noop", key: "spo2_candidate",
                from: "0000-01-01", to: "9999-12-31")) ?? []
            for point in points { spo2CandidateByDay[point.day] = Int(point.value.rounded()) }
        }

        // HealthKit's HRV identifier is SDNN, while DailyMetric.avgHrv is NOOP's RMSSD. The SDNN this
        // exports is `DailyMetric.avgSdnn`, computed and stored by the analytics pass; nothing is
        // recomputed here. This used to derive its own whole-night SDNN from the longest sleep block,
        // which was the right REFUSAL (untrustworthy R-R spread is rejected) applied to the wrong
        // QUANTITY — see the export site below.
        struct Candidate { let type: HKQuantityType; let key: String; let sample: HKQuantitySample }
        var candidates: [Candidate] = []
        func add(_ id: HKQuantityTypeIdentifier, _ unit: HKUnit, _ value: Double, _ day: String,
                 _ at: Date, algorithmVersion: Int? = nil, keyMetric: String? = nil) {
            guard let type = HKQuantityType.quantityType(forIdentifier: id),
                  store.authorizationStatus(for: type) == .sharingAuthorized else { return }
            // #1503: the key carries NO device-id segment. The previous scheme embedded the active
            // strap id, which is not durable — a re-pair changed it and stranded every prior record
            // in Apple Health as unreachable duplicates. The natural key (`noop:<metric>:<day>`)
            // matches the Android twin and is stable across strap lifecycle changes.
            let key = HealthWriteback.appleHealthVitalKey(metricId: keyMetric ?? id.rawValue, day: day)
            var metadata: [String: Any] = [
                HKMetadataKeyExternalUUID: key,
                Self.originMetadataKey: Self.originMetadataValue,
            ]
            if let algorithmVersion {
                metadata[HKMetadataKeyAlgorithmVersion] = NSNumber(value: algorithmVersion)
            }
            let sample = HKQuantitySample(
                type: type,
                quantity: .init(unit: unit, doubleValue: value),
                start: at, end: at,
                device: strapDevice,
                metadata: metadata
            )
            candidates.append(Candidate(type: type, key: key, sample: sample))
        }
        // Keys of OUR earlier samples to delete with no replacement: a value this build no longer writes
        // must not survive from a build that did.
        var retracted: [HKQuantityType: [String]] = [:]
        func retract(_ id: HKQuantityTypeIdentifier, _ day: String, keyMetric: String? = nil) {
            guard let type = HKQuantityType.quantityType(forIdentifier: id),
                  store.authorizationStatus(for: type) == .sharingAuthorized else { return }
            retracted[type, default: []].append(HealthWriteback.appleHealthVitalKey(metricId: keyMetric ?? id.rawValue, day: day))
        }
        // Daytime HRV (`DaytimeHRV`): up to one SDNN reading per two-hour stretch awake, each under its own key
        // so the night's sample and the day's never replace each other. A stretch that lost its reading on a
        // rescore takes its old sample back out.
        var daytimeByDay: [String: [Int: (sdnn: Double, start: Int)]] = [:]
        for slot in 0..<12 {
            let sdnn = (try? await whoopStore.metricSeries(deviceId: computedDeviceId, key: DaytimeHRV.sdnnKey(slot),
                                                           from: from, to: to)) ?? []
            let starts = (try? await whoopStore.metricSeries(deviceId: computedDeviceId, key: DaytimeHRV.startKey(slot),
                                                             from: from, to: to)) ?? []
            let startByDay = Dictionary(starts.map { ($0.day, Int($0.value)) }, uniquingKeysWith: { a, _ in a })
            for p in sdnn { if let s = startByDay[p.day] { daytimeByDay[p.day, default: [:]][slot] = (p.value, s) } }
        }

        for row in rows {
            guard let date = HealthKitBridge.date(from: row.day) else { continue }
            let noon = cal.date(bySettingHour: 12, minute: 0, second: 0, of: date) ?? date
            let at = instantByDay[row.day].map { Date(timeIntervalSince1970: TimeInterval($0)) } ?? noon
            if let rhr = row.restingHr {
                add(.restingHeartRate, HKUnit.count().unitDivided(by: .minute()), Double(rhr), row.day, at)
            }
            // Export only the GENUINE SDNN (v31). `avgSdnn` is the 5-min SDNN index, deliberately
            // window-matched to Apple's own short-window SDNN samples so the written values sit consistently
            // in the user's Health SDNN history (a whole-night SD would land 2-3× high).
            //
            // No `avgHrv` fallback (#2264). Every row here is a strap-computed or WHOOP-imported daily (rows
            // imported FROM Apple Health live under `appleDeviceId` and are never read back out), so `avgHrv` is always
            // RMSSD — a different magnitude, with its own type only from iOS 27 (`rmssdId`). Writing it under
            // `.heartRateVariabilitySDNN` put a step into the series that no physiology produced, and a
            // Health reader that scores off SDNN took it at face value. A night without an SDNN (not yet
            // re-scored from raw R-R, or a summary-only source such as Oura) exports no HRV instead, and any
            // mislabelled sample an earlier build wrote for that day is retracted.
            if let sdnn = row.avgSdnn {
                add(.heartRateVariabilitySDNN, .secondUnit(with: .milli), sdnn, row.day, at,
                    algorithmVersion: 1)
            } else {
                retract(.heartRateVariabilitySDNN, row.day)
            }
            // Health's own RMSSD type (iOS 27) takes the night's HRV as Aura shows it.
            if Self.beatsOn, let rmssd = Self.rmssdId, let hrv = row.avgHrv {
                add(rmssd, .secondUnit(with: .milli), hrv, row.day, at)
            }
            for slot in 0..<12 {
                let keyMetric = HKQuantityTypeIdentifier.heartRateVariabilitySDNN.rawValue + ".day\(slot)"
                if let r = daytimeByDay[row.day]?[slot] {
                    add(.heartRateVariabilitySDNN, .secondUnit(with: .milli), r.sdnn, row.day,
                        Date(timeIntervalSince1970: TimeInterval(r.start)), algorithmVersion: 1, keyMetric: keyMetric)
                } else {
                    retract(.heartRateVariabilitySDNN, row.day, keyMetric: keyMetric)
                }
            }
            if let spo2 = row.spo2Pct {
                add(.oxygenSaturation, .percent(), spo2 / 100, row.day, at)
            } else if PuffinExperiment.spo2CandidateHealthWriteEnabled,
                      let candidate = spo2CandidateByDay[row.day] {
                // #103: the WHOOP 5/MG strap-computed SpO₂ candidate at byte @82. `spo2Pct` is nil for
                // every WHOOP row by design — NOOP does not derive a saturation percentage from raw
                // red/IR, because that needs a calibration curve nobody has and guessing it manufactures
                // a clinical-looking number. This is not derived: it is a value the strap itself banked,
                // read out of the record.
                //
                // It is still not settled evidence, which is why it takes its own opt-in and never
                // overrides a real `spo2Pct`. Both toggles have to be on to reach this line.
                add(.oxygenSaturation, .percent(), Double(candidate) / 100, row.day, at)
            }
            if let rr = row.respRateBpm {
                add(.respiratoryRate, HKUnit.count().unitDivided(by: .minute()), rr, row.day, at)
            }
        }
        // The one-time RMSSD→SDNN semantic migration used to live HERE, and deleted every NOOP-authored
        // sample of this type across ALL dates before writing this pass's candidates. That is a
        // data-loss shape: the delete was unbounded while `rows` above spans only `days` (14 by
        // default, and every caller uses the default), so a multi-year Apple Health HRV series
        // collapsed to the last two weeks on the first launch after the upgrade. It also blocked the
        // launch path, because this `await` runs inside the scenePhase == .active task.
        //
        // The chunked repair that later rebuilt older history was removed from Aura on 16 Nov 2026; it
        // had no screen. Nothing about the regular write-back changed: the dedup below is still key-scoped, so this
        // pass keeps overwriting its own last-14-days samples exactly as before.

        // Only what changed since the last pass, unless this is the daily full pass. A retraction is only
        // needed for a key an earlier pass wrote.
        let ledger = HealthWriteLedger(kind: "vitals")
        let window = Set(candidates.map(\.key))
        func fingerprint(_ c: Candidate) -> String {
            "\(c.sample.quantity)|\(Int(c.sample.startDate.timeIntervalSince1970))"
        }
        if !full {
            candidates = candidates.filter { ledger.changed($0.key, fingerprint($0)) }
            retracted = retracted.mapValues { $0.filter(ledger.wrote) }.filter { !$0.value.isEmpty }
        }
        guard !candidates.isEmpty || !retracted.isEmpty else { return 0 }

        // Delete any of OUR prior samples that carry the same metadata keys, then write the fresh
        // batch. Scoped to HKSource.default() so we never touch a sample written by another app
        // that happens to use the same external UUID. Delete failures are non-fatal (e.g., nothing
        // to delete on first run) — only the save throws.
        let bySource = HKQuery.predicateForObjects(from: HKSource.default())
        var keysByType = Dictionary(grouping: candidates, by: { $0.type }).mapValues { $0.map { $0.key } }
        for (type, keys) in retracted { keysByType[type, default: []] += keys }
        for (type, allKeys) in keysByType {
            let keys = Array(Set(allKeys))
            let byKey = HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeyExternalUUID,
                                                    allowedValues: keys)
            let pred = NSCompoundPredicate(andPredicateWithSubpredicates: [bySource, byKey])
            _ = try? await self.store.deleteObjects(of: type, predicate: pred)
        }
        guard !candidates.isEmpty else {
            ledger.record([:], keeping: window)
            return 0
        }
        try await self.store.save(candidates.map { $0.sample })
        ledger.record(Dictionary(candidates.map { ($0.key, fingerprint($0)) }, uniquingKeysWith: { _, b in b }),
                      keeping: window)
        return candidates.count
    }

    /// Writes every weigh-in made in Aura (Body screen, scale, log) since `since` into Apple Health, the way a
    /// scale's own app does: weight, and with it BMI, body fat and lean body mass when there are such values,
    /// each at the weigh-in's own time, keyed `noop:<noopDeviceId>:<type>:<row id>`, with the scale as the
    /// sample's device and typed values marked as entered by you. It is not called from the periodic
    /// `writeBack(whoopStore:days:)` loop; `NoopProfileWeight.writeToHealth` runs it when a weigh-in is saved
    /// and when the app opens. In the window, Aura's own samples that match no value are removed: a deleted or
    /// changed weigh-in (also when it was the day's only one) and, for weight, the old one-per-day samples stamped
    /// 12:00 on a day that now has its real weigh-ins. Days before `since` are left as they are. A type the person has not allowed is skipped.
    func writeWeighIns(_ samples: [NoopProfileWeight.HealthSample], since: Date) async throws {
        for kind in NoopProfileWeight.HealthSample.Kind.allCases {
            try await writeBody(kind, samples.filter { $0.kind == kind }, since: since)
        }
    }

    private func writeBody(_ kind: NoopProfileWeight.HealthSample.Kind, _ samples: [NoopProfileWeight.HealthSample],
                           since: Date) async throws {
        let id: HKQuantityTypeIdentifier = switch kind {
        case .weight: .bodyMass
        case .bodyFat: .bodyFatPercentage
        case .leanMass: .leanBodyMass
        case .bmi: .bodyMassIndex
        }
        guard let type = HKQuantityType.quantityType(forIdentifier: id),
              store.authorizationStatus(for: type) == .sharingAuthorized else { return }
        // Health keeps body fat as a fraction: 18.2 % is 0.182.
        let (unit, scale): (HKUnit, Double) = switch kind {
        case .weight, .leanMass: (.gramUnit(with: .kilo), 1)
        case .bodyFat: (.percent(), 0.01)
        case .bmi: (.count(), 1)
        }
        let key = { (sample: NoopProfileWeight.HealthSample) in "noop:\(self.noopDeviceId):\(kind.rawValue):\(sample.rowId)" }
        let wanted = Dictionary(samples.map { (key($0), $0) }, uniquingKeysWith: { a, _ in a })
        let rowDays = Set(samples.map { Self.dayString(Date(timeIntervalSince1970: TimeInterval($0.ts))) })

        let own = NSCompoundPredicate(andPredicateWithSubpredicates: [
            HKQuery.predicateForObjects(from: HKSource.default()),
            HKQuery.predicateForSamples(withStart: since, end: nil, options: [])
        ])
        // A read that timed out throws: an empty list here would save every wanted sample again.
        let existing: [HKQuantitySample] = try await awaitQuery { finish in
            HKSampleQuery(sampleType: type, predicate: own, limit: HKObjectQueryNoLimit,
                          sortDescriptors: nil) { _, samples, _ in
                finish((samples as? [HKQuantitySample]) ?? [])
            }
        }
        var kept = Set<String>()
        var stale: [HKQuantitySample] = []
        for s in existing {
            let k = s.metadata?[HKMetadataKeyExternalUUID] as? String ?? ""
            if let w = wanted[k], Int(s.startDate.timeIntervalSince1970) == w.ts,
               abs(s.quantity.doubleValue(for: unit) - w.value * scale) < 0.0005 * scale,
               (s.metadata?[HKMetadataKeyWasUserEntered] as? Bool ?? false) == w.userEntered,
               s.device?.model == w.scale?.model {
                kept.insert(k)
            } else if kind != .weight || k.hasPrefix("noop:\(noopDeviceId):bodyMass:")
                        || rowDays.contains(Self.dayString(s.startDate)) {
                stale.append(s)
            }
        }
        if !stale.isEmpty { try await store.delete(stale) }
        let new = wanted.filter { !kept.contains($0.key) }.map { k, w in
            let at = Date(timeIntervalSince1970: TimeInterval(w.ts))
            var metadata: [String: Any] = [HKMetadataKeyExternalUUID: k, Self.originMetadataKey: Self.originMetadataValue]
            if w.userEntered { metadata[HKMetadataKeyWasUserEntered] = true }
            let device = w.scale.map {
                HKDevice(name: "\($0.manufacturer) \($0.model)", manufacturer: $0.manufacturer, model: $0.model,
                         hardwareVersion: nil, firmwareVersion: nil, softwareVersion: nil, localIdentifier: nil,
                         udiDeviceIdentifier: nil)
            }
            return HKQuantitySample(type: type, quantity: .init(unit: unit, doubleValue: w.value * scale), start: at, end: at,
                                    device: device, metadata: metadata)
        }
        if !new.isEmpty { try await store.save(new) }
    }

    /// A paired strap as Health's device: "WHOOP 4.0" by WHOOP. The user's nickname stays out of Health.
    nonisolated static func healthDevice(_ device: PairedDevice?) -> HKDevice? {
        guard let device, !device.brand.isEmpty else { return nil }
        let model = device.model.isEmpty ? device.brand : device.model
        let name = model.localizedCaseInsensitiveContains(device.brand) ? model : "\(device.brand) \(model)"
        return HKDevice(name: name, manufacturer: device.brand, model: model, hardwareVersion: nil,
                        firmwareVersion: nil, softwareVersion: nil, localIdentifier: nil, udiDeviceIdentifier: nil)
    }

    /// The bridged nights (#364) the write-back exports, shared by the sleep write and the vitals stamps so
    /// both describe the same night.
    private static func sleepPlan(sessions: [CachedSleepSession]) -> [HealthWriteback.MergedSleepEntry] {
        let blocks = sessions.map { SleepStageTotals.NightBlock(start: $0.effectiveStartTs, end: $0.endTs) }
        let groups = SleepStageTotals.bridgedNightGroups(blocks, offsetSec: TimeZone.current.secondsFromGMT())
            .map { g in
                g.indices.map { i -> HealthWriteback.SleepFragment in
                    let s = sessions[i]
                    return .init(startTs: s.startTs, effectiveStartTs: s.effectiveStartTs,
                                 endTs: s.endTs, stagesJSON: s.stagesJSON)
                }
            }
        return HealthWriteback.mergedSleepPlan(groups: groups)
    }

    /// Write each BRIDGED NIGHT (#364) as one `.inBed` sample plus one category sample per stage
    /// segment (`deep → .asleepDeep`, `rem → .asleepREM`, `light → .asleepCore`, `wake → .awake`) —
    /// the same shape Oura and Apple Watch write, so Health renders the full hypnogram. A night the
    /// detector split on a brief mid-night wake exports as ONE entry whose gap is an explicit
    /// `.awake` segment (grouped by `SleepStageTotals.bridgedNightGroups`, the SAME bridge the daily
    /// totals score with, #561); naps never bridge and stay their own entries. Fragments whose
    /// `stagesJSON` carries no timing (the legacy aggregate-minutes shapes) get one honest
    /// `.asleepUnspecified` block instead of fabricated stage placement.
    ///
    /// Dedup: every sample of a night carries `HKMetadataKeyExternalUUID =
    /// noop:sleep:<startTs>` keyed by the group's EARLIEST fragment's immutable detected
    /// onset (a user edit moves the span, never the key). The delete predicate carries EVERY
    /// fragment's key, so a night previously written as two entries fully clears when it becomes
    /// one; delete-then-write scoped to our own `HKSource`, like the vitals. The key carries NO
    /// device-id segment (#1503): the active strap id is not durable, and embedding it stranded
    /// every prior record as unreachable duplicates after a re-pair.
    private func writeSleep(sessions: [CachedSleepSession], fromTs: Int, toTs: Int, full: Bool = true) async throws -> Int {
        guard let type = HKObjectType.categoryType(forIdentifier: .sleepAnalysis),
              store.authorizationStatus(for: type) == .sharingAuthorized else { return 0 }
        var samples: [HKCategorySample] = []
        var keys: [String] = []
        // Only nights that are new or changed since the last pass, unless this is the daily full pass.
        let ledger = HealthWriteLedger(kind: "sleep")
        var window = Set<String>()
        var written: [String: String] = [:]
        // Only the nights this window owns are written; every fragment key stays claimed for the delete.
        let owned = HealthWriteback.sleepEntriesOwned(Self.sleepPlan(sessions: sessions), fromTs: fromTs, toTs: toTs)
        // A night with no stage times (a WHOOP export keeps minutes, not times) is not written: one asleep
        // block over its time in bed counted every minute in bed as sleep. A copy written before is removed.
        var retire: [String] = []
        for entry in owned.write {
            let key = HealthWriteback.appleHealthSleepKey(startTs: entry.keyStartTs)
            let fingerprint = entry.timed ? "\(entry.spanStart)-\(entry.spanEnd)|"
                + entry.intervals.map { "\($0.start)-\($0.end)-\($0.kind)" }.joined(separator: ",") : "untimed"
            window.insert(key)
            guard full || ledger.changed(key, fingerprint) else { continue }
            written[key] = fingerprint
            guard entry.timed else {
                retire.append(contentsOf: entry.allKeyStartTs.map { HealthWriteback.appleHealthSleepKey(startTs: $0) })
                continue
            }
            let meta: [String: Any] = [
                HKMetadataKeyExternalUUID: key,
                Self.originMetadataKey: Self.originMetadataValue,
            ]
            keys.append(contentsOf: entry.allKeyStartTs.map { HealthWriteback.appleHealthSleepKey(startTs: $0) })
            samples.append(HKCategorySample(type: type, value: HKCategoryValueSleepAnalysis.inBed.rawValue,
                                            start: Date(timeIntervalSince1970: TimeInterval(entry.spanStart)),
                                            end: Date(timeIntervalSince1970: TimeInterval(entry.spanEnd)),
                                            device: strapDevice, metadata: meta))
            for seg in entry.intervals {
                let value: HKCategoryValueSleepAnalysis
                switch seg.kind {
                case .awake:       value = .awake
                case .light:       value = .asleepCore
                case .deep:        value = .asleepDeep
                case .rem:         value = .asleepREM
                case .unspecified: value = .asleepUnspecified
                }
                samples.append(HKCategorySample(
                    type: type, value: value.rawValue,
                    start: Date(timeIntervalSince1970: TimeInterval(seg.start)),
                    end: Date(timeIntervalSince1970: TimeInterval(seg.end)),
                    device: strapDevice, metadata: meta))
            }
        }
        if !retire.isEmpty { try await deleteOwnSleep(keys: retire, type: type) }
        guard !samples.isEmpty else {
            ledger.record(written, keeping: window)
            return 0
        }
        try await deleteOwnSleep(keys: keys, type: type)
        try await store.save(samples)
        ledger.record(written, keeping: window)
        return samples.count
    }

    /// Removes Aura's own sleep samples carrying these night keys.
    private func deleteOwnSleep(keys: [String], type: HKCategoryType) async throws {
        let pred = NSCompoundPredicate(andPredicateWithSubpredicates: [
            HKQuery.predicateForObjects(from: HKSource.default()),
            HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeyExternalUUID, allowedValues: keys),
        ])
        _ = try? await store.deleteObjects(of: type, predicate: pred)
    }

    /// Set once the nights written before as one asleep block have been looked for over the whole history.
    private static let untimedSleepRetiredKey = "hkSleepUntimedRetired.v1"

    /// Once per install: every night before this pass's window with no stage times loses the one asleep
    /// block an earlier version wrote over its whole time in bed. Marked done only after it ran with sleep
    /// sharing allowed, so a pass that could not delete tries again next time.
    private func retireUntimedSleepOnce(whoopStore: WhoopStore, before sleepFrom: Int) async throws {
        guard !UserDefaults.standard.bool(forKey: Self.untimedSleepRetiredKey),
              let type = HKObjectType.categoryType(forIdentifier: .sleepAnalysis),
              store.authorizationStatus(for: type) == .sharingAuthorized, sleepFrom > 0 else { return }
        let computed = (try? await whoopStore.sleepSessions(deviceId: computedDeviceId, from: 0, to: sleepFrom, limit: 20_000)) ?? []
        let imported = (try? await whoopStore.sleepSessions(deviceId: noopDeviceId, from: 0, to: sleepFrom, limit: 20_000)) ?? []
        var byStart: [Int: CachedSleepSession] = [:]
        for s in computed { byStart[s.startTs] = s }
        for s in imported { byStart[s.startTs] = s }
        let plan = Self.sleepPlan(sessions: byStart.keys.sorted().map { byStart[$0]! })
        let keys = plan.filter { !$0.timed }.flatMap { $0.allKeyStartTs.map { HealthWriteback.appleHealthSleepKey(startTs: $0) } }
        // In batches: a long imported history can hold a thousand nights, too many for one predicate.
        for start in stride(from: 0, to: keys.count, by: 200) {
            try await deleteOwnSleep(keys: Array(keys[start..<min(start + 200, keys.count)]), type: type)
        }
        UserDefaults.standard.set(true, forKey: Self.untimedSleepRetiredKey)
    }

    /// UserDefaults key for the HR write cursor (the newest bucket ts we've written). Per-strap so a
    /// device switch restarts the backfill for the new strap instead of resuming mid-stream.
    private var hrWriteCursorKey: String { "hkHRWriteCursor.v1.\(noopDeviceId)" }

    /// Write the strap's continuous heart rate as 1-minute mean samples — the same `hrBuckets` SQL
    /// the charts read (measured-first, PPG fallback), so Health sees exactly what NOOP plots. Raw
    /// ~1 Hz is deliberately downsampled: a fully-worn day is ~86k samples, which bloats the Health
    /// store; 1/min matches Apple Watch's background cadence.
    ///
    /// Dedup: forward-only cursor plus a 48 h rewrite window. Each run deletes OUR OWN prior HR
    /// samples in `[windowStart, now]` (source-scoped, date-range predicate — far cheaper than per-
    /// sample external-UUID keys at this volume) and rewrites the window, so a strap offload that
    /// backfills a recent night reconciles. Offloads older than 48 h behind the cursor are missed
    /// until the cursor is cleared — accepted trade-off for not re-walking 14 days every sync.
    private func writeHeartRate(whoopStore: WhoopStore, fromTs: Int,
                                nowTs: Int, forceFromTs: Int? = nil, full: Bool = true) async throws -> Int {
        guard let type = HKQuantityType.quantityType(forIdentifier: .heartRate),
              store.authorizationStatus(for: type) == .sharingAuthorized else { return 0 }
        let cursor = HealthWriteLedger.store.integer(forKey: hrWriteCursorKey)
        // Most passes send only the minutes after the last one written, with ten minutes of overlap for a
        // bucket that was still filling. The daily full pass reaches back 48 hours for history that arrived late.
        let overlap = full ? 48 * 3600 : 10 * 60
        let windowStart = forceFromTs ?? (cursor > 0 ? max(fromTs, cursor - overlap) : fromTs)
        // The same active/registered/canonical union as the charts (#2644): re-pairing banks HR under a
        // registry id, so reading only `noopDeviceId` silently missed it.
        let buckets = await repo.hrBuckets(from: windowStart, to: nowTs, bucketSeconds: 60)
        guard !buckets.isEmpty else { return 0 }

        let pred = NSCompoundPredicate(andPredicateWithSubpredicates: [
            HKQuery.predicateForObjects(from: HKSource.default()),
            HKQuery.predicateForSamples(withStart: Date(timeIntervalSince1970: TimeInterval(windowStart)),
                                        end: Date(timeIntervalSince1970: TimeInterval(nowTs) + 60),
                                        options: [.strictStartDate, .strictEndDate]),
        ])
        _ = try? await store.deleteObjects(of: type, predicate: pred)

        let unit = HKUnit.count().unitDivided(by: .minute())
        let descriptors = HealthWriteback.heartRateSamples(
            buckets: buckets.map { .init(startTs: $0.ts, bpm: $0.bpm) },
            encoding: heartRateEncoding,
            nowTs: nowTs)
        let samples = descriptors.map { descriptor in
            let key = "noop:\(noopDeviceId):hr:\(descriptor.bucketTs)"
            return HKQuantitySample(type: type,
                                    quantity: .init(unit: unit, doubleValue: descriptor.bpm),
                                    start: Date(timeIntervalSince1970: TimeInterval(descriptor.startTs)),
                                    end: Date(timeIntervalSince1970: TimeInterval(descriptor.endTs)),
                                    device: strapDevice,
                                    metadata: [HKMetadataKeyExternalUUID: key,
                                               Self.originMetadataKey: Self.originMetadataValue,
                                               HKMetadataKeyAlgorithmVersion: NSNumber(value: 1)])
        }
        // First run backfills ~20k samples (14 d × 1440/day); chunk the saves so no single HealthKit
        // transaction is oversized. Cursor only advances past what actually saved.
        var lastSaved = cursor
        var pending = samples[...]
        var pendingTs = descriptors.map(\.bucketTs)[...]
        while !pending.isEmpty {
            let chunk = Array(pending.prefix(5000))
            let chunkTs = Array(pendingTs.prefix(5000))
            pending = pending.dropFirst(chunk.count)
            pendingTs = pendingTs.dropFirst(chunk.count)
            try await store.save(chunk)
            lastSaved = max(lastSaved, chunkTs.last ?? lastSaved)
            HealthWriteLedger.store.set(lastSaved, forKey: hrWriteCursorKey)
        }
        return samples.count
    }

    /// Retire a heart-rate graph experiment an older build started. Aura has no screen for it, so it
    /// keeps the safer interval encoding and rewrites both experiment windows in it, which is what
    /// finishing the experiment without a points-only result did.
    private func retireLeftoverHeartRateExperiment() async {
        guard heartRateExperiment != nil, job == .idle else { return }
        job = .retiringExperiment
        defer { finishHealthPass() }
        do {
            guard let whoopStore = await repo.storeHandle() else { return }
            UserDefaults.standard.set(HealthWriteback.HeartRateSampleEncoding.interval60Seconds.rawValue,
                                      forKey: Self.heartRateEncodingKey)

            // Re-encode the complete normal lookback now, including both experiment windows. Older
            // history migrates in bounded 14-day chunks on this and later syncs; the persisted bounds
            // make the operation resumable after termination and work in either direction.
            let nowTs = Int(Date().timeIntervalSince1970)
            let lookbackStart = nowTs - 14 * 86_400
            _ = try await writeHeartRate(whoopStore: whoopStore,
                                         fromTs: lookbackStart,
                                         nowTs: nowTs,
                                         forceFromTs: lookbackStart)
            try await prepareHeartRateEncodingMigration(whoopStore: whoopStore,
                                                        beforeTs: lookbackStart)
            _ = try await continueHeartRateEncodingMigration(whoopStore: whoopStore)
            UserDefaults.standard.removeObject(forKey: Self.heartRateExperimentKey)
            heartRateExperiment = nil
            lastError = nil
        } catch {
            lastError = String(localized: "Apple Health sync failed: \(error.localizedDescription)")
        }
    }

    private func prepareHeartRateEncodingMigration(whoopStore: WhoopStore,
                                                    beforeTs: Int) async throws {
        let earliest = try await whoopStore.hrSamples(deviceId: noopDeviceId,
                                                       from: 0, to: beforeTs - 1, limit: 1).first?.ts
        guard let earliest else {
            UserDefaults.standard.removeObject(forKey: Self.heartRateMigrationEndKey)
            UserDefaults.standard.removeObject(forKey: Self.heartRateMigrationFloorKey)
            return
        }
        UserDefaults.standard.set(beforeTs, forKey: Self.heartRateMigrationEndKey)
        UserDefaults.standard.set(earliest, forKey: Self.heartRateMigrationFloorKey)
    }

    /// Migrate one bounded historical chunk per sync. This keeps HealthKit transactions predictable
    /// even for multi-year archives, while every completed chunk is durable and idempotent.
    private func continueHeartRateEncodingMigration(whoopStore: WhoopStore) async throws -> Int {
        let end = UserDefaults.standard.integer(forKey: Self.heartRateMigrationEndKey)
        let floor = UserDefaults.standard.integer(forKey: Self.heartRateMigrationFloorKey)
        guard let chunk = HealthWriteback.heartRateMigrationChunk(endTs: end, floorTs: floor) else {
            return 0
        }
        let count = try await replaceOwnHeartRateWindow(whoopStore: whoopStore,
                                                        window: chunk.window,
                                                        encoding: heartRateEncoding,
                                                        experimentId: nil)
        if chunk.completesMigration {
            UserDefaults.standard.removeObject(forKey: Self.heartRateMigrationEndKey)
            UserDefaults.standard.removeObject(forKey: Self.heartRateMigrationFloorKey)
        } else {
            UserDefaults.standard.set(chunk.window.startTs, forKey: Self.heartRateMigrationEndKey)
        }
        return count
    }

    private func replaceOwnHeartRateWindow(whoopStore: WhoopStore,
                                           window: HealthWriteback.HeartRateExperimentWindow,
                                           encoding: HealthWriteback.HeartRateSampleEncoding,
                                           experimentId: String?) async throws -> Int {
        guard let type = HKQuantityType.quantityType(forIdentifier: .heartRate) else { return 0 }
        let pred = NSCompoundPredicate(andPredicateWithSubpredicates: [
            HKQuery.predicateForObjects(from: HKSource.default()),
            HKQuery.predicateForSamples(
                withStart: Date(timeIntervalSince1970: TimeInterval(window.startTs)),
                end: Date(timeIntervalSince1970: TimeInterval(window.endTs)),
                options: [.strictStartDate, .strictEndDate]),
        ])
        _ = try await store.deleteObjects(of: type, predicate: pred)
        let buckets = try await whoopStore.hrBuckets(deviceId: noopDeviceId,
                                                      from: window.startTs,
                                                      to: window.endTs - 1,
                                                      bucketSeconds: 60)
        let descriptors = HealthWriteback.heartRateSamples(
            buckets: buckets.map { .init(startTs: $0.ts, bpm: $0.bpm) },
            encoding: encoding,
            nowTs: window.endTs)
        let unit = HKUnit.count().unitDivided(by: .minute())
        let samples = descriptors.map { descriptor in
            let key = experimentId.map { "noop:diag:\($0):\(descriptor.bucketTs)" }
                ?? "noop:\(noopDeviceId):hr:\(descriptor.bucketTs)"
            return HKQuantitySample(
                type: type,
                quantity: .init(unit: unit, doubleValue: descriptor.bpm),
                start: Date(timeIntervalSince1970: TimeInterval(descriptor.startTs)),
                end: Date(timeIntervalSince1970: TimeInterval(descriptor.endTs)),
                device: strapDevice,
                metadata: [HKMetadataKeyExternalUUID: key,
                           Self.originMetadataKey: Self.originMetadataValue,
                           HKMetadataKeyAlgorithmVersion: NSNumber(value: 1)])
        }
        var pending = samples[...]
        while !pending.isEmpty {
            let chunk = Array(pending.prefix(5_000))
            try await store.save(chunk)
            pending = pending.dropFirst(chunk.count)
        }
        return samples.count
    }

    /// Read only the HR samples authored by this app in a workout window. These objects are already in
    /// HealthKit; associating them with a workout adds detail without creating a duplicate HR series.
    private func ownHeartRateSamples(start: Date, end: Date) async -> [HKQuantitySample] {
        guard let type = HKQuantityType.quantityType(forIdentifier: .heartRate) else { return [] }
        let pred = NSCompoundPredicate(andPredicateWithSubpredicates: [
            HKQuery.predicateForObjects(from: HKSource.default()),
            HKQuery.predicateForSamples(withStart: start, end: end,
                                        options: [.strictStartDate, .strictEndDate]),
        ])
        return (try? await awaitQuery { finish in
            HKSampleQuery(sampleType: type, predicate: pred,
                          limit: HKObjectQueryNoLimit, sortDescriptors: nil) { _, samples, _ in
                finish(samples as? [HKQuantitySample] ?? [])
            }
        }) ?? []
    }

    // MARK: Tally sets → Health

    /// A Tally set was logged, edited or removed: write today's bouts to Health a few seconds later, once the
    /// taps have settled. Only the Tally workouts are touched, so it costs one small Health read and at most a
    /// couple of saves; when another Health pass is running, that pass is asked to run again and covers it.
    func tallyChanged() {
        tallyWrite?.cancel()
        tallyWrite = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, let self else { return }
            await self.writeTallyNow()
        }
    }

    private func writeTallyNow() async {
        refreshAuthIfPreviouslyGranted()
        guard auth == .authorized else { return }
        guard job == .idle else { writeBackPending = true; return }
        job = .writingBack
        defer { finishHealthPass() }
        guard let whoopStore = await repo.storeHandle() else { return }
        let now = Int(Date().timeIntervalSince1970)
        do {
            _ = try await writeTallyWorkouts(whoopStore: whoopStore, fromTs: now - 2 * 86_400, toTs: now)
        } catch {
            lastError = String(localized: "Apple Health sync failed: \(error.localizedDescription)")
        }
    }

    /// Write the Tally sets of `[fromTs, toTs]` into Health as strength workouts, one per bout
    /// (`HealthWriteback.tallyBouts`), keyed `noop:tally:<start>`. Health is read back first: a bout already
    /// there with the same times is left alone, a changed one is replaced, and one of ours whose sets are gone
    /// is deleted. Bouts inside a recorded workout are skipped, since that workout already carries the effort.
    @discardableResult
    private func writeTallyWorkouts(whoopStore: WhoopStore, fromTs: Int, toTs: Int) async throws -> Int {
        guard store.authorizationStatus(for: .workoutType()) == .sharingAuthorized else { return 0 }
        let fromDay = Self.dayString(Date(timeIntervalSince1970: TimeInterval(fromTs)))
        let toDay = Self.dayString(Date(timeIntervalSince1970: TimeInterval(toTs)))
        guard let entries = try? await whoopStore.logEntries(deviceId: LogBook.deviceId, from: fromDay, to: toDay) else { return 0 }
        let sets: [HealthWriteback.TallySet] = entries.compactMap { row in
            guard let e = Tally.exercise(itemID: row.item), let ts = row.start, let amount = row.amount,
                  ts >= fromTs, ts <= toTs else { return nil }
            return .init(ts: ts, end: row.end, amount: amount, seconds: e.seconds)
        }
        let recorded = ((try? await whoopStore.workouts(deviceId: noopDeviceId, from: fromTs, to: toTs, limit: Self.workoutReadLimit)) ?? [])
            + ((try? await whoopStore.workouts(deviceId: computedDeviceId, from: fromTs, to: toTs, limit: Self.workoutReadLimit)) ?? [])
        let bouts = HealthWriteback.tallyBouts(sets, workouts: recorded.map { (start: $0.startTs, end: $0.endTs) })

        // What of ours is already in Health over the window, by key.
        let window = NSCompoundPredicate(andPredicateWithSubpredicates: [
            HKQuery.predicateForObjects(from: HKSource.default()),
            HKQuery.predicateForSamples(withStart: Date(timeIntervalSince1970: TimeInterval(fromTs - 3600)),
                                        end: Date(timeIntervalSince1970: TimeInterval(toTs + 3600)), options: []),
            HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeyExternalUUID),
        ])
        // A read that timed out throws: an empty list here would write every bout again.
        let existing: [HKWorkout] = try await awaitQuery { finish in
            HKSampleQuery(sampleType: .workoutType(), predicate: window, limit: HKObjectQueryNoLimit,
                          sortDescriptors: nil) { _, samples, _ in
                finish((samples as? [HKWorkout]) ?? [])
            }
        }
        var ours: [String: HKWorkout] = [:]
        for w in existing {
            if let key = w.metadata?[HKMetadataKeyExternalUUID] as? String, key.hasPrefix(HealthWriteback.tallyBoutKeyPrefix) {
                ours[key] = w
            }
        }
        let wanted = Dictionary(bouts.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        let stale = ours.filter { key, w in
            guard let bout = wanted[key] else { return true }
            return Int(w.startDate.timeIntervalSince1970) != bout.start || Int(w.endDate.timeIntervalSince1970) != bout.end
        }
        if !stale.isEmpty { try await store.delete(Array(stale.values)) }

        var written = 0
        for bout in bouts where ours[bout.key] == nil || stale[bout.key] != nil {
            let start = Date(timeIntervalSince1970: TimeInterval(bout.start))
            let end = Date(timeIntervalSince1970: TimeInterval(bout.end))
            let config = HKWorkoutConfiguration()
            config.activityType = .functionalStrengthTraining
            config.locationType = .unknown
            let builder = HKWorkoutBuilder(healthStore: store, configuration: config, device: .local())
            do {
                try await builder.beginCollection(at: start)
                try await builder.addMetadata([HKMetadataKeyExternalUUID: bout.key,
                                               Self.originMetadataKey: Self.originMetadataValue])
                let heartRate = await ownHeartRateSamples(start: start, end: end)
                if !heartRate.isEmpty { try await builder.addSamples(heartRate) }
                try await builder.endCollection(at: end)
                if try await builder.finishWorkout() != nil { written += 1 }
            } catch {
                builder.discardWorkout()
                throw error
            }
        }
        return written
    }

    /// Write strap-detected and manual workouts into Health via `HKWorkoutBuilder`, with an
    /// `activeEnergyBurned` sample when the row has energy and a distance sample for distance
    /// sports. Workouts whose source is `apple-health` are EXCLUDED — those were imported FROM
    /// Health, and writing them back would duplicate the user's own Apple Watch/gym-app workouts.
    ///
    /// Dedup: `HKMetadataKeyExternalUUID = noop:workout:<startTs>` in the workout
    /// metadata; delete-then-write scoped to our own source, like sleep and the vitals. The key
    /// carries NO device-id segment (#1503): the active strap id is not durable, and embedding it
    /// stranded every prior workout as unreachable duplicates after a re-pair. Matches the Android
    /// twin's `noop-workout-<startTs>` `clientRecordId`.
    /// How many workout rows each write-back read asks the store for, per source.
    ///
    /// Named rather than inline because [deleteOrphanedWorkouts] has to compare against it: a read that
    /// comes back holding exactly this many rows may have been truncated, and a truncated read cannot be
    /// used to decide that a Health workout has no counterpart. (#2210)
    private static let workoutReadLimit = 500

    /// Delete the workouts we wrote into [fromTs, toTs] whose key is no longer among [keeping].
    ///
    /// Reads the window back from Health and deletes only objects that are ours by source AND carry a
    /// `noop:workout:` external UUID, so a workout written by another app, or by us under some future
    /// scheme, is never touched. Everything removed was observed first; nothing is deleted by range.
    ///
    /// A workout of ours with no external UUID at all is LEFT ALONE. It cannot be matched against the
    /// store, so deleting it would be guessing, and the #1503 sweep already exists for that class.
    ///
    /// ONE assumption this rests on, and it is newly load-bearing: that deleting an `HKWorkout` also
    /// removes the energy and distance samples `writeWorkouts` attached through its `HKWorkoutBuilder`.
    /// The key-based delete already assumed it, but harmlessly, because every delete there is followed
    /// immediately by a rewrite of the same key, so a surviving child is replaced rather than stranded.
    /// An orphan is deleted and NOT rewritten, so if the assumption is wrong its children are left in
    /// Health attributed to us with no workout above them, and nothing here will ever collect them.
    ///
    /// There is no fallback handle. `builder.addMetadata` puts the external UUID on the WORKOUT; the
    /// samples go through `builder.addSamples` carrying no metadata at all, so they cannot be found by
    /// key. Finding them by type and range instead would sweep `activeEnergyBurned` written by our own
    /// vitals path and by every other source, which is precisely the blind range delete this function
    /// exists to avoid. Verifying the assumption needs a device (#2210).
    ///
    /// Note also that this reads. `authorizationStatus` reports SHARE permission only, and HealthKit
    /// does not let an app ask whether it may read. With write granted and read withheld the query
    /// returns nothing rather than failing, so reconciliation quietly does nothing and the duplicates
    /// stay. That fails safe, but it fails silent.
    private func deleteOrphanedWorkouts(fromTs: Int, toTs: Int, keeping: Set<String>) async {
        let pred = NSCompoundPredicate(andPredicateWithSubpredicates: [
            HKQuery.predicateForObjects(from: HKSource.default()),
            // `.strictStartDate`, and it is load-bearing. A workout is an INTERVAL, and the default
            // options match anything overlapping the window, while the store read this is compared
            // against filters `startTs >= from AND startTs <= to`. Without strict matching, a workout
            // that began before `fromTs` and was still running at it is matched here, is absent from the
            // store read, and would therefore be deleted as an orphan. `fromTs` is a rolling 14-day
            // boundary recomputed on every write-back, so it lands mid-workout sooner or later.
            //
            // The heart-rate writer this reconciliation is modelled on uses the default options, and is
            // right to: its samples are instantaneous, so overlapping the window and starting inside it
            // are the same question. For an interval type they are not.
            HKQuery.predicateForSamples(withStart: Date(timeIntervalSince1970: TimeInterval(fromTs)),
                                        end: Date(timeIntervalSince1970: TimeInterval(toTs)),
                                        options: [.strictStartDate]),
        ])
        let orphans: [HKWorkout] = (try? await awaitQuery { finish in
            HKSampleQuery(sampleType: HKObjectType.workoutType(), predicate: pred,
                          limit: HKObjectQueryNoLimit, sortDescriptors: nil) { _, samples, _ in
                var out: [HKWorkout] = []
                for case let workout as HKWorkout in samples ?? [] {
                    guard let uuid = workout.metadata?[HKMetadataKeyExternalUUID] as? String,
                          uuid.hasPrefix(HealthWriteback.appleHealthWorkoutKeyPrefix) else { continue }
                    if !keeping.contains(uuid) { out.append(workout) }
                }
                finish(out)
            }
        }) ?? []
        guard !orphans.isEmpty else { return }
        _ = try? await store.delete(orphans)
    }

    private func writeWorkouts(whoopStore: WhoopStore, fromTs: Int, toTs: Int, full: Bool = true) async throws -> Int {
        guard store.authorizationStatus(for: .workoutType()) == .sharingAuthorized else { return 0 }
        // Read result kept OPTIONAL rather than collapsed with `?? []`, because the reconciliation below
        // has to tell "the store holds no workouts here" apart from "the read failed". Collapsed, a
        // transient read error would look like an empty window and delete every workout we had written
        // into it. (#2210)
        let mineRead = try? await whoopStore.workouts(deviceId: noopDeviceId, from: fromTs, to: toTs,
                                                      limit: Self.workoutReadLimit)
        let computedRead = try? await whoopStore.workouts(deviceId: computedDeviceId, from: fromTs, to: toTs,
                                                         limit: Self.workoutReadLimit)
        let mine = mineRead ?? []
        let computed = computedRead ?? []
        var byKey: [String: WorkoutRow] = [:]
        for w in computed + mine where w.source != HealthKitBridge.appleWorkoutSource {
            byKey["\(w.startTs):\(w.sport)"] = w
        }
        let all = byKey.values.sorted { $0.startTs < $1.startTs }

        func key(_ row: WorkoutRow) -> String { HealthWriteback.appleHealthWorkoutKey(startTs: row.startTs) }
        func fingerprint(_ row: WorkoutRow) -> String {
            "\(row.endTs)|\(row.sport)|\(row.energyKcal ?? -1)|\(row.avgHr ?? -1)|\(row.maxHr ?? -1)|\(row.distanceM ?? -1)|\(row.steps ?? -1)"
        }
        // Only workouts that are new or changed since the last pass, unless this is the daily full pass.
        let ledger = HealthWriteLedger(kind: "workouts")
        let window = Set(all.map(key))
        let setPrint = window.sorted().joined(separator: ",")

        // #2210: remove workouts we wrote that the store no longer holds. The delete below only ever
        // names the keys it is about to rewrite, so a row that LEFT the store keeps its Health copy for
        // good: a detected bout dropped for overlapping an Apple workout, a bout whose startTs drifted
        // and was rewritten under a new key, or a workout deleted, dismissed or merged in the app.
        //
        // Deliberately NOT a range delete. This reads the window back, keeps only what carries our own
        // key, and deletes the ones absent from `rows`, so nothing is removed that was not first
        // observed and identified as ours. A blind range delete would also have to trust that the store
        // read returned everything, and the two guards below are exactly the cases where it did not.
        //
        // Runs BEFORE the empty-rows return: a window whose last workout was deleted in the app is the
        // case where every Health copy is an orphan, and returning early would leave all of them.
        //
        // Only when the set of workouts changed since the last pass, or on the daily full pass: reading the
        // window back from Health on every strap sync was most of this write's cost when nothing had moved.
        if full || ledger.changed("set", setPrint), mineRead != nil, computedRead != nil,
           mine.count < Self.workoutReadLimit, computed.count < Self.workoutReadLimit {
            await deleteOrphanedWorkouts(fromTs: fromTs, toTs: toTs, keeping: window)
        }
        let rows = full ? all : all.filter { ledger.changed(key($0), fingerprint($0)) }
        var recorded = Dictionary(rows.map { (key($0), fingerprint($0)) }, uniquingKeysWith: { _, b in b })
        recorded["set"] = setPrint

        guard !rows.isEmpty else {
            ledger.record(recorded, keeping: window.union(["set"]))
            return 0
        }
        let pred = NSCompoundPredicate(andPredicateWithSubpredicates: [
            HKQuery.predicateForObjects(from: HKSource.default()),
            HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeyExternalUUID,
                                        allowedValues: rows.map(key)),
        ])
        _ = try? await store.deleteObjects(of: .workoutType(), predicate: pred)

        var written = 0
        var rewritten: Set<[Int]> = []
        let person = ProfileStore.persistedUserProfile
        // One version per pass, above every earlier pass, so a keyed child always replaces its old copy.
        let syncVersion = NSNumber(value: Int64(Date().timeIntervalSince1970 * 1000))
        func childMetadata(_ row: WorkoutRow, _ kind: String) -> [String: Any] {
            [Self.originMetadataKey: Self.originMetadataValue,
             HKMetadataKeySyncIdentifier: HealthWriteback.appleHealthWorkoutChildSyncId(workoutKey: key(row), kind: kind),
             HKMetadataKeySyncVersion: syncVersion]
        }
        // The route map is decoded once for the pass, the first time a session needs it.
        var routes: [String: WorkoutRoute]?
        func routeMap() -> [String: WorkoutRoute] {
            let map = routes ?? RouteStore.loadMap()
            routes = map
            return map
        }
        for row in rows {
            let start = Date(timeIntervalSince1970: TimeInterval(row.startTs))
            let end = Date(timeIntervalSince1970: TimeInterval(row.endTs))
            guard end > start else { continue }
            let config = HKWorkoutConfiguration()
            config.activityType = Self.activityType(forSport: row.sport)
            // Indoor or not, and for a swim which water: a treadmill run used to reach Health and Strava as
            // an outdoor "Other" (upstream issue #2928).
            let indoor = Self.isIndoor(sport: row.sport)
            if let indoor { config.locationType = indoor ? .indoor : .outdoor }
            if config.activityType == .swimming {
                config.swimmingLocationType = row.sport.lowercased() == "pool swim" ? .pool
                    : row.sport.lowercased() == "open-water swim" ? .openWater : .unknown
            }
            // The strap, when the session carries its heart rate; a session typed in without it names no device.
            let builder = HKWorkoutBuilder(healthStore: store, configuration: config,
                                           device: row.avgHr != nil ? strapDevice ?? .local() : nil)
            do {
                try await builder.beginCollection(at: start)
                var workoutMetadata: [String: Any] = [HKMetadataKeyExternalUUID: key(row),
                                                      Self.originMetadataKey: Self.originMetadataValue]
                if let indoor { workoutMetadata[HKMetadataKeyIndoorWorkout] = indoor }
                try await builder.addMetadata(workoutMetadata)
                var extras: [HKSample] = []
                // Active energy without the resting part: Aura's own session figure counts resting energy too.
                if let kcal = WorkoutSource.healthActiveEnergyKcal(row, profile: person), kcal > 0,
                   let t = HKQuantityType.quantityType(forIdentifier: .activeEnergyBurned),
                   store.authorizationStatus(for: t) == .sharingAuthorized {
                    extras.append(HKQuantitySample(type: t, quantity: .init(unit: .kilocalorie(), doubleValue: kcal),
                                                   start: start, end: end,
                                                   metadata: childMetadata(row, "energy")))
                }
                if let meters = row.distanceM, meters > 0,
                   let id = Self.distanceTypeId(forSport: row.sport),
                   let t = HKQuantityType.quantityType(forIdentifier: id),
                   store.authorizationStatus(for: t) == .sharingAuthorized {
                    extras.append(HKQuantitySample(type: t, quantity: .init(unit: .meter(), doubleValue: meters),
                                                   start: start, end: end,
                                                   metadata: childMetadata(row, "distance")))
                }
                let heartRate = await ownHeartRateSamples(start: start, end: end)
                extras.append(contentsOf: heartRate.map { $0 as HKSample })
                if !extras.isEmpty { try await builder.addSamples(extras) }
                try await builder.endCollection(at: end)
                guard let workout = try await builder.finishWorkout() else { continue }
                written += 1
                rewritten.insert([row.startTs, row.endTs])

                // #2340: workout route write-back. Load the encoded polyline and its original point
                // measurements from the Apple-only side-store and attach them to the finished workout.
                // We only do this if the workout type supports a distance (GPS) route.
                if Self.distanceTypeId(forSport: row.sport) != nil,
                   store.authorizationStatus(for: HKSeriesType.workoutRoute()) == .sharingAuthorized,
                   let route = RouteStore.loadWithPoints(startTs: row.startTs, sport: row.sport, in: routeMap()),
                   !route.polyline.isEmpty,
                   route.hasExportableMeasurements,
                   let points = route.points {
                    let routeBuilder = HKWorkoutRouteBuilder(healthStore: store, device: .local())
                    do {
                        let locs = points.map { point in
                            CLLocation(coordinate: CLLocationCoordinate2D(latitude: point.lat, longitude: point.lon),
                                       altitude: 0, horizontalAccuracy: point.accuracyM, verticalAccuracy: -1,
                                       timestamp: Date(timeIntervalSince1970: Double(point.tMs) / 1000))
                        }
                        try await routeBuilder.insertRouteData(locs)
                        try await routeBuilder.finishRoute(with: workout, metadata: nil)
                    } catch {
                        // Route is optional enrichment. Discard its uncommitted series and retain the workout.
                        routeBuilder.discard()
                        // HealthKit route attachment failures are intentionally silent: writeBack's
                        // lastError describes workout/sync failures, while this enrichment can safely be retried.
                    }
                }
            } catch {
                builder.discardWorkout()
                throw error
            }
        }
        await deleteStaleKeylessWorkoutChildren(fromTs: fromTs, toTs: toTs, rewritten: rewritten)
        // Recorded only once every workout saved: a throw above leaves them all to be retried next pass.
        ledger.record(recorded, keeping: window.union(["set"]))
        return written
    }

    /// Older builds attached workout calories and distance with no sync identifier, so every sync left
    /// one more copy in Health. Deletes those keyless copies, but only ours and only for workouts this
    /// pass has just rewritten with keyed samples (`HealthWriteback.isStaleKeylessWorkoutChild`).
    private func deleteStaleKeylessWorkoutChildren(fromTs: Int, toTs: Int, rewritten: Set<[Int]>) async {
        guard !rewritten.isEmpty else { return }
        let ids: [HKQuantityTypeIdentifier] = [.activeEnergyBurned, .distanceWalkingRunning, .distanceCycling]
        let pred = NSCompoundPredicate(andPredicateWithSubpredicates: [
            HKQuery.predicateForObjects(from: HKSource.default()),
            HKQuery.predicateForSamples(withStart: Date(timeIntervalSince1970: TimeInterval(fromTs)),
                                        end: Date(timeIntervalSince1970: TimeInterval(toTs)),
                                        options: [.strictStartDate]),
        ])
        for id in ids {
            guard let type = HKQuantityType.quantityType(forIdentifier: id),
                  store.authorizationStatus(for: type) == .sharingAuthorized else { continue }
            let samples: [HKSample] = (try? await awaitQuery { finish in
                HKSampleQuery(sampleType: type, predicate: pred,
                              limit: HKObjectQueryNoLimit, sortDescriptors: nil) { _, samples, _ in
                    finish(samples ?? [])
                }
            }) ?? []
            let stale = samples.filter {
                HealthWriteback.isStaleKeylessWorkoutChild(
                    syncId: $0.metadata?[HKMetadataKeySyncIdentifier] as? String,
                    isOurs: $0.metadata?[Self.originMetadataKey] as? String == Self.originMetadataValue,
                    startTs: Int($0.startDate.timeIntervalSince1970),
                    endTs: Int($0.endDate.timeIntervalSince1970),
                    rewritten: rewritten)
            }
            if !stale.isEmpty { _ = try? await store.delete(stale) }
        }
    }

    /// Reverse of `sportName`: NOOP's sport label → the `HKWorkoutActivityType` written to Health.
    /// Labels the forward map collapses (e.g. boxing/kickboxing → "Boxing") reverse to the first
    /// member; unknown labels fall back to `.other`, never dropped.
    static func activityType(forSport sport: String) -> HKWorkoutActivityType {
        if sport == LiftingImporter.sport { return .traditionalStrengthTraining }
        return HealthWorkoutType.activityType(forSport: sport)
    }

    /// Whether a sport happens indoors, so Apple Health (and Strava from it) does not show a treadmill run or
    /// a spin class as an outdoor workout. Nil where the sport says nothing either way.
    static func isIndoor(sport: String) -> Bool? {
        switch sport.lowercased() {
        case "treadmill run", "treadmill walk", "indoor cycle", "spinning", "row machine", "elliptical",
             "stair climber", "pool swim", "climbing": return true
        case "running", "walking", "hiking", "cycling", "rowing", "open-water swim", "outdoor climbing",
             "skiing", "snowboarding", "surfing", "paddling": return false
        default: return nil
        }
    }

    /// Which distance quantity a sport's `distanceM` maps to; nil for sports whose Health distance
    /// type NOOP doesn't request share access for (e.g. swimming).
    private static func distanceTypeId(forSport sport: String) -> HKQuantityTypeIdentifier? {
        switch sport.lowercased() {
        case "running", "walking", "hiking": return .distanceWalkingRunning
        case "cycling":                      return .distanceCycling
        default:                             return nil
        }
    }

    private struct DayAgg {
        var restingHr: Double?; var avgHr: Double?; var maxHr: Double?; var hrv: Double?
        var spo2: Double?; var respRate: Double?; var steps: Double?
        var activeKcal: Double?; var basalKcal: Double?; var vo2max: Double?
        var weightKg: Double?; var bodyFatPct: Double?; var leanMassKg: Double?; var bmi: Double?
        var asleepMin: Double?; var deepMin: Double?; var remMin: Double?; var coreMin: Double?
    }

    /// Excludes NOOP's own write-back samples from reads, so the two-way sync never reads its own
    /// output back in as "apple-health" data — which would make the strap and "Apple Health" plot the
    /// same line for a strap-only user, and bias the apple-health average for someone who also has a
    /// watch. `HKSource.default()` is this app's own source. (Reimplemented from @vulnix0x4's PR #375.)
    nonisolated static var notNoopAuthored: NSPredicate {
        let currentSource = HKQuery.predicateForObjects(from: [HKSource.default()])
        let stableOrigin = HKQuery.predicateForObjects(
            withMetadataKey: originMetadataKey,
            allowedValues: [originMetadataValue])
        return NSCompoundPredicate(andPredicateWithSubpredicates: [
            NSCompoundPredicate(notPredicateWithSubpredicate: currentSource),
            NSCompoundPredicate(notPredicateWithSubpredicate: stableOrigin),
        ])
    }

    /// Client-side superset of `notNoopAuthored`. The prefix fallback must remain here because
    /// HealthKit rejects `.beginsWith` for `HKMetadataKeyExternalUUID` at query execution time.
    nonisolated static func isNoopAuthored(_ object: HKObject) -> Bool {
        isNoopAuthored(currentSource: object.sourceRevision.source == HKSource.default(),
                       origin: object.metadata?[originMetadataKey] as? String,
                       externalUUID: object.metadata?[HKMetadataKeyExternalUUID] as? String)
    }

    /// Pure seam for the three generations of write-back identity. Kept internal so the iOS test target
    /// can prove that current-source, stable-origin and legacy UUID samples are rejected independently.
    nonisolated static func isNoopAuthored(currentSource: Bool, origin: String?, externalUUID: String?) -> Bool {
        currentSource || origin == originMetadataValue || externalUUID?.hasPrefix("noop:") == true
    }

    /// Returns TRUE when the query completed, FALSE when HealthKit handed back an error.
    ///
    /// Every aggregate caller ignores this: a failed type simply contributes nothing to `DayAgg` and the
    /// affected fields stay nil, so no row is written for them. It matters only for a caller whose write
    /// REPLACES rather than adds (#949 imported water), where "read nothing" and "there is nothing" are
    /// the same empty result — and treating a failed query as an authoritative zero would wipe the
    /// stored figure for the whole window.
    @discardableResult
    /// Hourly cumulative step counts over `[start, end)`, mirroring `collect()`'s
    /// `HKStatisticsCollectionQuery` shape but bucketed by HOUR instead of day, so a backfill can show
    /// the shape of a day rather than one flattened total. `anchorDate` is local midnight — the same
    /// anchor `collect()` uses for its daily buckets — so hour buckets fall on local-clock hour
    /// boundaries, not UTC ones.
    ///
    /// WHAT A MISSING HOUR MEANS. Only hours with at least one step sample produce a row (HealthKit's
    /// `sumQuantity()` is nil for an empty bucket). So an absent hour means "no steps were recorded" —
    /// which covers a dead/left-behind phone AND an hour the wearer simply sat still. Step data carries
    /// no separate "was recording" signal, so a consumer must not label a gap as "phone off" on its own;
    /// it is evidence, not proof. Rows are never fabricated for empty hours.
    ///
    /// Throws on a HealthKit query error (distinguished from a genuinely-empty window, which returns
    /// zero rows) so a transient failure propagates to `sync()`'s existing `catch` instead of being
    /// mistaken for "no data".
    private func collectHourlySteps(start: Date, end: Date) async throws -> [(ts: Int, steps: Int)] {
        guard let type = HKQuantityType.quantityType(forIdentifier: .stepCount) else { return [] }
        let cal = Calendar.current
        let anchor = cal.startOfDay(for: start)
        let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
            HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate),
            Self.notNoopAuthored,
        ])
        let read: Result<[(ts: Int, steps: Int)], Error> = try await awaitQuery { finish in
            let q = HKStatisticsCollectionQuery(quantityType: type, quantitySamplePredicate: predicate,
                                                options: .cumulativeSum, anchorDate: anchor,
                                                intervalComponents: DateComponents(hour: 1))
            q.initialResultsHandler = { _, results, error in
                if let error {
                    finish(.failure(error))
                    return
                }
                var rows: [(ts: Int, steps: Int)] = []
                results?.enumerateStatistics(from: start, to: end) { stats, _ in
                    if let sum = stats.sumQuantity() {
                        let steps = Int(sum.doubleValue(for: .count()).rounded())
                        rows.append((ts: Int(stats.startDate.timeIntervalSince1970), steps: steps))
                    }
                }
                finish(.success(rows))
            }
            return q
        }
        return try read.get()
    }

    /// What one HealthKit aggregate read is worth to a caller that will WRITE the result.
    ///
    /// `appleDaily`, `dailyMetric` and `metricSeries` all upsert with `column = excluded.column`, so a
    /// nil carried into a write REPLACES a stored value. A nil that came from a failed query therefore
    /// erases a good reading rather than recording an absence, which is #2561.
    ///
    /// `unavailable` is deliberately NOT a failure. A quantity type this device does not have will never
    /// have one, so absence IS the true answer and writing it is correct. Folding the two together would
    /// let one missing type abort every Health sync forever on that device.
    enum HealthRead {
        /// The query ran. Whatever it found, including nothing, is authoritative.
        case read
        /// The quantity type does not exist on this device. Nothing to read, now or later.
        case unavailable
        /// The query failed. The result says nothing about the metric and must not be written.
        case failed
    }

    private func collect(_ id: HKQuantityTypeIdentifier, unit: HKUnit, start: Date, end: Date,
                         op: HKStatisticsOptions, scope: NSPredicate? = nil,
                         sink: @escaping (String, Double) -> Void) async -> HealthRead {
        guard let type = HKQuantityType.quantityType(forIdentifier: id) else { return .unavailable }
        let cal = Calendar.current
        let anchor = cal.startOfDay(for: start)
        let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
            HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate),
            Self.notNoopAuthored,
        ] + (scope.map { [$0] } ?? []))
        // The day values are handed to `sink` here, after the wait, so a callback that comes after a time-out
        // touches nothing of the caller's.
        let read: [(day: String, value: Double)]?? = try? await awaitQuery { finish in
            let q = HKStatisticsCollectionQuery(quantityType: type, quantitySamplePredicate: predicate,
                                                options: op, anchorDate: anchor,
                                                intervalComponents: DateComponents(day: 1))
            q.initialResultsHandler = { _, results, error in
                // A nil `results` with an error is a FAILED read, not an empty one: it says nothing
                // about the metric, so a caller that writes must not write it. A query that RAN and
                // found nothing resumes `.read`, because absence is then a real answer.
                guard error == nil, let results else { finish(nil); return }
                var values: [(day: String, value: Double)] = []
                results.enumerateStatistics(from: start, to: end) { stats, _ in
                    let q: HKQuantity?
                    switch op {
                    case .cumulativeSum:     q = stats.sumQuantity()
                    case .discreteAverage:   q = stats.averageQuantity()
                    case .discreteMax:       q = stats.maximumQuantity()
                    case .discreteMostRecent: q = stats.mostRecentQuantity()
                    default:                 q = stats.averageQuantity()
                    }
                    if let q { values.append((day: HealthKitBridge.dayString(stats.startDate), value: q.doubleValue(for: unit))) }
                }
                finish(values)
            }
            return q
        }
        // A read that timed out is a failed read, like one that returned an error.
        guard let values = read ?? nil else { return .failed }
        for v in values { sink(v.day, v.value) }
        return .read
    }

    private func collectSleep(start: Date, end: Date, scope: NSPredicate? = nil,
                              sink: @escaping (String, Double?, Double?, Double?, Double?) -> Void) async {
        guard let type = HKObjectType.categoryType(forIdentifier: .sleepAnalysis) else { return }
        let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
            HKQuery.predicateForSamples(withStart: start, end: end, options: []),
            Self.notNoopAuthored,
        ] + (scope.map { [$0] } ?? []))
        // Collected in the handler and handed to `sink` after the wait. This read has no failure value: a read
        // that errs or times out hands over nothing, as an error did before.
        typealias Night = (day: String, asleep: Double?, deep: Double?, rem: Double?, core: Double?)
        let read: [Night]?? = try? await awaitQuery { finish in
            HKSampleQuery(sampleType: type, predicate: predicate, limit: HKObjectQueryNoLimit, sortDescriptors: nil) { _, samples, error in
                guard error == nil else { return finish(nil) }
                var asleep: [String: Double] = [:], deep: [String: Double] = [:]
                var rem: [String: Double] = [:], core: [String: Double] = [:]
                for case let s as HKCategorySample in samples ?? [] where !Self.isNoopAuthored(s) {
                    let mins = s.endDate.timeIntervalSince(s.startDate) / 60
                    let day = HealthKitBridge.dayString(s.endDate)
                    switch s.value {
                    case HKCategoryValueSleepAnalysis.asleepDeep.rawValue:
                        deep[day, default: 0] += mins; asleep[day, default: 0] += mins
                    case HKCategoryValueSleepAnalysis.asleepREM.rawValue:
                        rem[day, default: 0] += mins; asleep[day, default: 0] += mins
                    case HKCategoryValueSleepAnalysis.asleepCore.rawValue, HKCategoryValueSleepAnalysis.asleepUnspecified.rawValue:
                        core[day, default: 0] += mins; asleep[day, default: 0] += mins
                    default:
                        break
                    }
                }
                finish(Set(asleep.keys).map { day in
                    (day: day, asleep: asleep[day], deep: deep[day], rem: rem[day], core: core[day])
                })
            }
        }
        guard let nights = read ?? nil else { quietReadFailed = true; return }
        for n in nights { sink(n.day, n.asleep, n.deep, n.rem, n.core) }
    }

    // MARK: - Fitbit through Apple Health

    /// The app that writes a Fitbit's data to Apple Health: Google Health, which kept the Fitbit app's id.
    nonisolated static let fitbitBundleIds: Set<String> = ["com.fitbit.FitbitMobile"]

    /// The Health sources that are the Fitbit app, found from who wrote the types it takes over.
    /// Empty when no Fitbit has written to Health, and then every read stays as it was.
    private func fitbitSources() async -> Set<HKSource> {
        let types: [HKSampleType?] = [
            HKObjectType.categoryType(forIdentifier: .sleepAnalysis),
            HKQuantityType.quantityType(forIdentifier: .restingHeartRate),
            HKQuantityType.quantityType(forIdentifier: .oxygenSaturation),
            HKQuantityType.quantityType(forIdentifier: .respiratoryRate),
            HKQuantityType.quantityType(forIdentifier: .stepCount),
            HKQuantityType.quantityType(forIdentifier: .activeEnergyBurned),
        ]
        var found = Set<HKSource>()
        for type in types.compactMap({ $0 }) {
            let sources: Set<HKSource> = (try? await awaitQuery { finish in
                HKSourceQuery(sampleType: type, samplePredicate: nil) { _, sources, _ in
                    finish(sources ?? [])
                }
            }) ?? []
            found.formUnion(sources.filter { Self.fitbitBundleIds.contains($0.bundleIdentifier) })
        }
        return found
    }

    /// The "Apple Health" series a Fitbit's own source takes over.
    private static let fitbitTakenKeys = ["resting_hr", "spo2", "resp_rate", "steps", "active_kcal",
                                          "asleep_min", "deep_min", "rem_min", "core_min"]

    /// Removes "Apple Health" points in the window that this sync's reads no longer produce, for the keys a
    /// Fitbit takes over. The reads ran without failing (the pass holds its write otherwise), so a day they
    /// left empty is empty in Health for every app but the Fitbit.
    private func dropStaleApplePoints(_ fresh: [MetricPoint], from: Date, to: Date,
                                      store: WhoopStore) async throws {
        let first = Self.dayString(from), last = Self.dayString(to)
        for key in Self.fitbitTakenKeys {
            let kept = Set(fresh.filter { $0.key == key }.map(\.day))
            let stored = try await store.metricSeries(deviceId: appleDeviceId, key: key, from: first, to: last)
            for point in stored where !kept.contains(point.day) {
                _ = try await store.deleteMetricSeriesPoint(deviceId: appleDeviceId, day: point.day, key: key)
            }
        }
    }

    private static let fitbitHeartRateBackfilledKey = "noop.health.fitbitHeartRateBackfilled"

    /// The heart-rate readings `scope` allows in the window, oldest first, or nil when the read failed.
    private func heartRateSamples(start: Date, end: Date, scope: NSPredicate) async -> [HRSample]? {
        guard let type = HKQuantityType.quantityType(forIdentifier: .heartRate) else { return [] }
        let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
            HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate),
            Self.notNoopAuthored,
            scope,
        ])
        let bpm = HKUnit.count().unitDivided(by: .minute())
        let sort = NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: true)
        let read: [HRSample]?? = try? await awaitQuery { finish in
            HKSampleQuery(sampleType: type, predicate: predicate, limit: HKObjectQueryNoLimit,
                          sortDescriptors: [sort]) { _, samples, error in
                guard error == nil else { finish(nil); return }
                finish((samples ?? []).compactMap { sample -> HRSample? in
                    guard let q = sample as? HKQuantitySample else { return nil }
                    let value = Int(q.quantity.doubleValue(for: bpm).rounded())
                    return value > 0 ? HRSample(ts: Int(q.startDate.timeIntervalSince1970), bpm: value) : nil
                })
            }
        }
        return read ?? nil
    }

    /// The sleep-stage samples `scope` allows in the window, or nil when the read failed.
    private func sleepSamples(start: Date, end: Date, scope: NSPredicate) async -> [HKCategorySample]? {
        guard let type = HKObjectType.categoryType(forIdentifier: .sleepAnalysis) else { return [] }
        let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
            HKQuery.predicateForSamples(withStart: start, end: end, options: []),
            Self.notNoopAuthored,
            scope,
        ])
        let read: [HKCategorySample]?? = try? await awaitQuery { finish in
            HKSampleQuery(sampleType: type, predicate: predicate, limit: HKObjectQueryNoLimit,
                          sortDescriptors: nil) { _, samples, error in
                finish(error == nil ? (samples ?? []).compactMap { $0 as? HKCategorySample } : nil)
            }
        }
        return read ?? nil
    }

    // MARK: - Workouts (#835)

    /// Read the workouts the user logged in Apple Health over `[start, end)` and map each to a
    /// `WorkoutRow` under the apple-health source. ON-DEVICE ONLY: a straight HealthKit `HKWorkout` query,
    /// no cloud or third-party API. NOOP-authored workouts are excluded (the same `notNoopAuthored`
    /// predicate the metric reads use) so our own write-back never re-imports as "Apple Health". Mirrors
    /// the macOS export importer and the Android Health Connect importer, which already ingest workouts,
    /// closing the iOS gap. The upsert is idempotent on (deviceId, startTs), so re-running a sync window
    /// refreshes rather than duplicates.
    /// Individual caffeine samples in the window, newest first (#949).
    ///
    /// A SAMPLE query, not the day-bucketed `collect`: the caffeine card estimates what is still active
    /// from a half-life decay, so it needs each intake's own timestamp. A day total would collapse a 7am
    /// coffee and a 9pm one into a single number that answers no question the card asks.
    ///
    /// Each sample keeps its HealthKit UUID as `externalId` so a re-import can tell an intake it already
    /// has from a new one. `notNoopAuthored` keeps Aura's own caffeine (`syncIntake`) out.
    ///
    /// Returns nil when the read FAILED, as distinct from an empty array meaning "no caffeine logged".
    /// The caller replaces the imported set wholesale, so collapsing those two cases would let a failed
    /// query silently delete every imported intake.
    private func collectCaffeine(start: Date, end: Date) async -> [CaffeineIntake]? {
        guard let type = HKQuantityType.quantityType(forIdentifier: .dietaryCaffeine) else { return nil }
        let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
            HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate),
            Self.notNoopAuthored,
        ])
        let read: [CaffeineIntake]?? = try? await awaitQuery { finish in
            let sort = NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: false)
            let q = HKSampleQuery(sampleType: type, predicate: predicate,
                                  limit: HKObjectQueryNoLimit, sortDescriptors: [sort]) { _, samples, error in
                // The CAST is part of the failure test, not a fallback. `?? []` here would turn an
                // unexpected sample type into "no caffeine tonight", and the caller replaces the imported
                // set wholesale — so a cast that ever failed would silently delete every imported intake.
                // Same reasoning as the error check beside it.
                guard error == nil, let samples = samples as? [HKQuantitySample] else {
                    finish(nil); return
                }
                let out: [CaffeineIntake] = samples.compactMap { s in
                    guard !Self.isNoopAuthored(s) else { return nil }
                    let mg = s.quantity.doubleValue(for: .gramUnit(with: .milli))
                    // A zero or non-finite sample carries no dose worth showing; skip it rather than log
                    // a 0 mg intake, which would pad the "intakes still active" count with nothing.
                    guard mg.isFinite, mg > 0 else { return nil }
                    // The sample's OWN uuid as the intake id, not a fresh one. `CaffeineIntake` defaults
                    // `id` to `UUID()`, so minting one here would give the same coffee a different
                    // identity on every sync: `replaceImported`'s no-op guard would never match (a
                    // pointless JSON rewrite + republish each time), and `ForEach` would see the whole
                    // logged list as new rows and rebuild it. HealthKit sample uuids are stable.
                    return CaffeineIntake(id: s.uuid, at: s.startDate, mg: mg,
                                          externalId: s.uuid.uuidString)
                }
                finish(out)
            }
            return q
        }
        // A read that timed out is a failed read: nil, so the imported set is not replaced.
        return read ?? nil
    }

    /// Once: imports scored before 13 Nov 2026 used a default resting rate and the day method, and could mix the
    /// watch's average with the strap's Effort. Every imported workout is read again under `WorkoutHeartRate`
    /// (heart rate only; routes and legs stay as stored). A failed pass retries on the next sync.
    static let workoutHeartRateRescoreKey = "applehealth.workoutHeartRate.v2.done"

    private func rescoreImportedWorkoutsIfNeeded(store: WhoopStore) async {
        guard !UserDefaults.standard.bool(forKey: Self.workoutHeartRateRescoreKey) else { return }
        let fresh = await collectWorkouts(start: Date(timeIntervalSince1970: 0), end: Date(), withRoutes: false)
        // Only the heart-rate fields change; a stored row keeps everything else (sport, notes, steps) as it is.
        let reading = Dictionary(fresh.map { ("\($0.startTs)|\($0.sport)", $0) }, uniquingKeysWith: { a, _ in a })
        guard let stored = try? await store.workouts(deviceId: appleDeviceId, from: 0,
                                                     to: Int(Date().timeIntervalSince1970), limit: 100_000) else { return }
        let rows = stored.compactMap { old -> WorkoutRow? in
            guard let new = reading["\(old.startTs)|\(old.sport)"],
                  (new.avgHr, new.maxHr, new.strain) != (old.avgHr, old.maxHr, old.strain) else { return nil }
            return WorkoutRow(startTs: old.startTs, endTs: old.endTs, sport: old.sport, source: old.source,
                              durationS: old.durationS, energyKcal: old.energyKcal, avgHr: new.avgHr,
                              maxHr: new.maxHr, strain: new.strain, distanceM: old.distanceM,
                              zonesJSON: old.zonesJSON, notes: old.notes, steps: old.steps, kcalTyped: old.kcalTyped, avgHrTyped: old.avgHrTyped)
        }
        do {
            if !rows.isEmpty { try await store.upsertWorkouts(rows, deviceId: appleDeviceId) }
            UserDefaults.standard.set(true, forKey: Self.workoutHeartRateRescoreKey)
        } catch {
            // Left unset: the next successful sync tries again.
        }
    }

    /// `withRoutes: false` reads heart rate only and leaves stored routes and legs untouched (the one-time rescore).
    private func collectWorkouts(start: Date, end: Date, withRoutes: Bool = true) async -> [WorkoutRow] {
        let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
            HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate),
            Self.notNoopAuthored,
        ])
        // #1205: collect the HKWorkout objects alongside the rows so we can fetch their GPS routes
        // after the sample query completes. Routes are separate HKWorkoutRoute samples associated
        // with each workout; they cannot be read inside the sample query's completion handler
        // (HealthKit does not allow nested queries on the same store), so we hold the workouts and
        // fetch routes in a second pass below.
        let sort = NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: true)
        let read: [HKWorkout]?? = try? await awaitQuery { finish in
            HKSampleQuery(sampleType: HKObjectType.workoutType(), predicate: predicate,
                          limit: HKObjectQueryNoLimit, sortDescriptors: [sort]) { _, samples, error in
                finish(error == nil ? (samples ?? []).compactMap { $0 as? HKWorkout } : nil)
            }
        }
        if (read ?? nil) == nil { quietReadFailed = true }
        let workoutsAndRows = (read ?? nil) ?? []
        // #1205: fetch and store GPS routes for each workout. Best-effort — a route read failure
        // (permission not granted, no route data, HealthKit error) leaves the workout intact with
        // no map, which is exactly the pre-change behaviour. Stored via RouteStore under the same
        // (startTs, sport) key WorkoutDetailView loads from, so no UI change is needed.
        // Collected first and written ONCE. `RouteStore.store` rewrites the entire capped map on every
        // call, which is right for the recorder's single call at workout end but quadratic here: a
        // 500-workout first import would decode and re-encode a 400-entry map 500 times, on the order of
        // a gigabyte of JSON through UserDefaults. `storeAll` applies the same eviction, once.
        var importedRoutes: [(route: WorkoutRoute, startTs: Int, sport: String)] = []
        for workout in workoutsAndRows where withRoutes {
            if let route = await Self.fetchWorkoutRoute(for: workout, store: store),
               route.count >= 2 {
                let latLngs = route.map { RouteMath.LatLng($0.lat, $0.lon) }
                let polyline = RouteMath.encode(latLngs)
                let distanceM = RouteMath.totalMeters(latLngs)
                importedRoutes.append((WorkoutRoute(polyline: polyline, distanceM: distanceM, points: route),
                                       Int(workout.startDate.timeIntervalSince1970),
                                       Self.sportName(workout.workoutActivityType)))
            }
        }
        if withRoutes { RouteStore.storeAll(importedRoutes, keepExisting: true) }
        // A Watch triathlon or brick carries one activity per leg; keep them so its exported file can
        // carry one session per leg. A transition gets its own name, since `sportName` calls it "Workout".
        if withRoutes { WorkoutLegStore.storeAll(workoutsAndRows.map { workout in
            let legs = workout.workoutActivities.map { activity in
                let type = activity.workoutConfiguration.activityType
                return RouteExporter.Leg(startTs: Int(activity.startDate.timeIntervalSince1970),
                                         endTs: Int((activity.endDate ?? workout.endDate).timeIntervalSince1970),
                                         sport: type == .transition ? "Transition" : Self.sportName(type))
            }
            return (legs, Int(workout.startDate.timeIntervalSince1970), Self.sportName(workout.workoutActivityType))
        }) }
        let profile = repo.strainProfile
        var rows: [WorkoutRow] = []
        rows.reserveCapacity(workoutsAndRows.count)
        // Each session's Effort is scored against its own day's resting rate (WorkoutHeartRate).
        let restingByDay = await repo.restingHeartRateByDay(
            from: Repository.localDayKey(start.addingTimeInterval(-Double(WorkoutHeartRate.restingWindowDays) * 86_400)),
            to: Repository.localDayKey(end.addingTimeInterval(Double(WorkoutHeartRate.restingWindowDays) * 86_400)))
        for workout in workoutsAndRows {
            let startTs = Int(workout.startDate.timeIntervalSince1970)
            let endTs = max(Int(workout.endDate.timeIntervalSince1970), startTs)
            let watchSamples = await Self.fetchWorkoutHeartRate(for: workout, store: store)
            let steps = await Self.fetchWorkoutSteps(for: workout, store: store)
            // One rule for every workout its source brought without the strap's heart rate (WorkoutHeartRate):
            // the strap's trace when it covers 80 % of the minutes, else the watch's beats under the same
            // coverage, never a mix; Effort with the workout method against the day's own resting rate.
            let strapSamples = await repo.hrSamples(
                deviceIds: Repository.workoutHrDeviceIds(source: Self.appleWorkoutSource, activeStrapId: repo.deviceId,
                                                        importedIds: repo.importedReadIds),
                from: startTs, to: endTs, limit: 20_000)
            let reading = WorkoutHeartRate.read(
                strap: strapSamples, watch: watchSamples, start: startTs, end: endTs,
                resting: WorkoutHeartRate.restingRate(
                    day: Repository.localDayKey(workout.startDate), byDay: restingByDay),
                maxHR: profile?.hrMax, method: PuffinExperiment.effortMethod, sex: profile?.sex ?? "male")
            // Neither stream covers the session: the watch's beats still answer its average and peak, which are
            // honest at any count; only Effort, which integrates time in zones, needs the coverage.
            let heartRate: (avg: Int, peak: Int)? = reading.map { ($0.avg, $0.peak) } ?? {
                guard !watchSamples.isEmpty else { return nil }
                let mean = Int((Double(watchSamples.reduce(0) { $0 + $1.bpm }) / Double(watchSamples.count)).rounded())
                return (mean, watchSamples.map(\.bpm).max() ?? mean)
            }()
            let effort = reading?.effort
            rows.append(WorkoutRow(
                startTs: startTs, endTs: endTs,
                sport: Self.sportName(workout.workoutActivityType),
                source: HealthKitBridge.appleWorkoutSource,
                durationS: workout.duration > 0 ? workout.duration : Double(endTs - startTs),
                energyKcal: workout.totalEnergyBurned?.doubleValue(for: .kilocalorie()),
                avgHr: heartRate?.avg, maxHr: heartRate?.peak, strain: effort,
                distanceM: workout.totalDistance?.doubleValue(for: .meter()),
                zonesJSON: nil, notes: nil, steps: steps, kcalTyped: nil, avgHrTyped: nil))
        }
        return rows
    }

    /// HealthKit has no direct step-count property on HKWorkout; query step samples for its time window.
    /// Return nil on query failure or no usable samples, preserving "unknown" rather than reporting zero.
    nonisolated private static func fetchWorkoutSteps(for workout: HKWorkout,
                                                       store: HKHealthStore) async -> Int? {
        guard let type = HKQuantityType.quantityType(forIdentifier: .stepCount) else { return nil }
        let predicate = HKQuery.predicateForSamples(withStart: workout.startDate, end: workout.endDate,
                                                     options: .strictStartDate)
        let read: Int?? = try? await awaitQuery(on: store) { finish in
            HKStatisticsQuery(quantityType: type, quantitySamplePredicate: predicate,
                              options: .cumulativeSum) { _, statistics, error in
                guard error == nil,
                      let total = statistics?.sumQuantity()?.doubleValue(for: .count()),
                      total.isFinite, total >= 0 else {
                    finish(nil); return
                }
                finish(Int(total.rounded()))
            }
        }
        return read ?? nil
    }

    /// Read only HR samples associated with this HealthKit workout, excluding samples authored by NOOP.
    /// The workout association prevents same-window samples from unrelated sessions being counted.
    private static func fetchWorkoutHeartRate(for workout: HKWorkout,
                                               store: HKHealthStore) async -> [HRSample] {
        guard let type = HKQuantityType.quantityType(forIdentifier: .heartRate) else { return [] }
        let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
            HKQuery.predicateForObjects(from: workout),
            Self.notNoopAuthored,
        ])
        let sort = NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: true)
        return (try? await awaitQuery(on: store) { finish in
            HKSampleQuery(sampleType: type, predicate: predicate,
                          limit: HKObjectQueryNoLimit, sortDescriptors: [sort]) { _, samples, error in
                guard error == nil, let samples = samples as? [HKQuantitySample] else {
                    finish([]); return
                }
                let unit = HKUnit.count().unitDivided(by: .minute())
                let result = samples.compactMap { sample -> HRSample? in
                    let bpm = sample.quantity.doubleValue(for: unit)
                    guard bpm.isFinite, bpm >= 25, bpm <= 240 else { return nil }
                    return HRSample(ts: Int(sample.startDate.timeIntervalSince1970), bpm: Int(bpm.rounded()))
                }
                finish(result)
            }
        }) ?? []
    }

    /// #1205: fetch the GPS route and its original timing/accuracy for a single `HKWorkout`.
    /// Queries the `HKWorkoutRoute` samples attached to this workout, then collects all `CLLocation`
    /// waypoints from each route via `HKWorkoutRouteQuery`. Returns `nil` when there is no route, the
    /// user has not granted route read access, or HealthKit reports an error — all of which are graceful
    /// skips (the workout imports without a map). Only the workout's own routes: matching by time picked up
    /// every route in the window, including the one Aura wrote for its own run of the same session.
    nonisolated static func fetchWorkoutRoute(for workout: HKWorkout, store: HKHealthStore) async -> [WorkoutRoutePoint]? {
        let routeType = HKSeriesType.workoutRoute()
        let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
            HKQuery.predicateForObjects(from: workout),
            notNoopAuthored,
        ])
        // First: query for HKWorkoutRoute samples associated with this workout.
        let routes: [HKWorkoutRoute] = (try? await awaitQuery(on: store) { finish in
            HKSampleQuery(sampleType: routeType, predicate: predicate,
                          limit: HKObjectQueryNoLimit, sortDescriptors: nil) { _, samples, _ in
                finish((samples as? [HKWorkoutRoute]) ?? [])
            }
        }) ?? []
        guard !routes.isEmpty else { return nil }
        // Second: collect CLLocation waypoints from each route. HKWorkoutRouteQuery calls its
        // handler repeatedly with batches of locations; `done: true` marks the end of one route. Each route's
        // points are gathered in the handler's own list and handed over once, so a route that times out (no
        // map, as on an error) leaves nothing half-written for a late batch to add to.
        var points: [WorkoutRoutePoint] = []
        for route in routes {
            var batch: [WorkoutRoutePoint] = []
            guard let routePoints: [WorkoutRoutePoint] = try? await awaitQuery(on: store, { finish in
                HKWorkoutRouteQuery(route: route) { _, locations, done, _ in
                    for loc in locations ?? [] {
                        batch.append(WorkoutRoutePoint(lat: loc.coordinate.latitude,
                                                       lon: loc.coordinate.longitude,
                                                       accuracyM: loc.horizontalAccuracy,
                                                       tMs: Int64(loc.timestamp.timeIntervalSince1970 * 1000),
                                                       altM: loc.verticalAccuracy > 0 ? loc.altitude : nil))
                    }
                    if done { finish(batch) }
                }
            }) else { return nil }
            points += routePoints
        }
        return points.isEmpty ? nil : points
    }

    /// Source tag stamped on workouts imported from Apple Health. Matches the macOS importer's
    /// `WorkoutSource.appleHealthSource` ("apple-health") and `appleDeviceId`, so the workout list and
    /// source filters treat an iOS-read workout exactly like a macOS-imported one.
    static let appleWorkoutSource = "apple-health"

    /// Map an `HKWorkoutActivityType` to NOOP's human sport label. Strength training routes to the
    /// shared lifting sport so a gym session lands in the Lifting lane; anything we don't name explicitly
    /// falls back to a generic "Workout" rather than an opaque numeric type.
    private static func sportName(_ type: HKWorkoutActivityType) -> String {
        switch type {
        case .running:                    return "Running"
        case .walking:                    return "Walking"
        case .hiking:                     return "Hiking"
        case .cycling:                    return "Cycling"
        case .traditionalStrengthTraining,
             .functionalStrengthTraining: return LiftingImporter.sport
        case .highIntensityIntervalTraining: return "HIIT"
        case .coreTraining:               return "Core training"
        case .yoga:                       return "Yoga"
        case .pilates:                    return "Pilates"
        case .rowing:                     return "Rowing"
        case .elliptical:                 return "Elliptical"
        case .stairClimbing, .stairs:     return "Stairs"
        case .jumpRope:                   return "Jump rope"
        case .boxing, .kickboxing:        return "Boxing"
        case .basketball:                 return "Basketball"
        case .soccer:                     return "Soccer"
        case .americanFootball:           return "Football"
        case .baseball:                   return "Baseball"
        case .badminton:                  return "Badminton"
        case .tennis:                     return "Tennis"
        case .tableTennis:                return "Table tennis"
        case .volleyball:                 return "Volleyball"
        case .squash, .racquetball:       return "Squash"
        case .martialArts, .taiChi:       return "Martial arts"
        case .dance, .cardioDance, .socialDance: return "Dancing"
        case .golf:                       return "Golf"
        case .climbing:                   return "Climbing"
        case .downhillSkiing, .crossCountrySkiing: return "Skiing"
        case .snowboarding:               return "Snowboarding"
        case .swimming:                   return "Swimming"
        case .surfingSports:              return "Surfing"
        case .paddleSports:               return "Paddling"
        default:                          return "Workout"
        }
    }

    // MARK: - Entitlement detection (#348)

    nonisolated static func saysEntitlementMissing(_ error: NSError) -> Bool {
        error.localizedDescription.localizedCaseInsensitiveContains("entitlement")
    }

    /// True when this running build actually carries the `com.apple.developer.healthkit` entitlement —
    /// i.e. it can genuinely reach Apple Health. False for a free-Apple-ID / AltStore / Sideloadly
    /// re-sign, which strips the HealthKit capability: the framework links and `isHealthDataAvailable()`
    /// is still true, but `requestAuthorization` is a dead-end and the app can never appear under
    /// Settings › Health › Data Access & Devices.
    ///
    /// Resolution order (most authoritative first), mirroring `IOSDiagnostics`'s profile parse:
    ///  1. If an `embedded.mobileprovision` is present (every dev / sideloaded / TestFlight build ships
    ///     one), slice the wrapped XML plist and look for `com.apple.developer.healthkit` in its
    ///     `Entitlements` dict. A free re-sign re-writes this profile WITHOUT that key. This is the
    ///     definitive signal and is unaffected by whether the user later granted/denied permission.
    ///  2. No embedded profile → an App Store install (App Store strips it). Those are properly signed
    ///     with whatever capabilities the app declares, so treat the entitlement as PRESENT. This is the
    ///     conservative default: it never down-routes a legitimately-signed build, so a user who simply
    ///     denied permission keeps the normal Settings guidance rather than the file-import reroute.
    ///
    /// Computed once and cached: the bundle's profile can't change within a process lifetime.
    static let hasHealthKitEntitlement: Bool = {
        #if DEBUG
        // Sample data never reaches Apple Health.
        if CommandLine.arguments.contains("--demo-seed") { return false }
        #endif
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url) else {
            // No embedded profile = App Store build = properly signed. Assume present.
            return true
        }
        guard let xmlStart = data.range(of: Data("<?xml".utf8)),
              let xmlEnd = data.range(of: Data("</plist>".utf8)) else {
            // Profile present but unparseable — don't claim a missing entitlement off a parse failure;
            // assume present so we never wrongly down-route a real build.
            return true
        }
        let plistData = data.subdata(in: xmlStart.lowerBound..<xmlEnd.upperBound)
        guard let plist = try? PropertyListSerialization.propertyList(from: plistData, options: [], format: nil) as? [String: Any],
              let entitlements = plist["Entitlements"] as? [String: Any] else {
            return true
        }
        // The key is present (and truthy) on an entitled build; a free re-sign omits it entirely.
        return entitlements["com.apple.developer.healthkit"] != nil
    }()

    // MARK: - Date helpers

    // LOCAL civil day: the rest of the store keys days by the device-local civil day —
    // AppleHealthAggregator.localDay shifts each sample into its own offset, and
    // Repository.dayFormatter leaves timeZone at the default (local) zone. The
    // HKStatisticsCollectionQuery here already buckets in Calendar.current (anchor =
    // startOfDay, interval = 1 day), so labelling those local-midnight bucket starts with a
    // matching local formatter is strictly 1:1; using UTC instead mislabelled a full local day
    // under the previous UTC date for users east of UTC, so apple-health rows never merged with
    // the strap-computed/imported rows for the same civil day.
    // `nonisolated` so the HealthKit query completion handlers — which HealthKit invokes on a private
    // background queue (a nonisolated context) — can label day buckets without a main-actor-isolation
    // warning. They only read a thread-safe DateFormatter, so this is safe off the main actor.
    nonisolated private static let dayFormatter: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX")
        // The zone in use now, not the one the app started in: after a flight the buckets (`Calendar.current`
        // at query time) are in the new zone, and a formatter fixed at launch labelled them a day off.
        f.dateFormat = "yyyy-MM-dd"; f.timeZone = .autoupdatingCurrent; return f
    }()
    nonisolated static func dayString(_ date: Date) -> String { dayFormatter.string(from: date) }
    nonisolated private static func date(from day: String) -> Date? { dayFormatter.date(from: day) }
}
// MARK: - Query waits

/// A Health query that did not call back within the bridge's time limit.
struct HealthQueryTimedOut: Error {}

/// The wait for one Health query. HealthKit calls a query's handler on its own queue, and a handler that never
/// runs used to hold its caller (and with it the bridge's `job`) until the app was killed. The first of the
/// handler and the time limit ends the wait; anything after it is ignored, so a late or repeated callback can
/// never resume the continuation a second time.
private final class HealthQueryWait<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Error>?
    private var timer: Task<Void, Never>?

    init(_ continuation: CheckedContinuation<T, Error>) { self.continuation = continuation }

    /// Ends the wait with `result`. False when it had already ended.
    @discardableResult
    func finish(_ result: Result<T, Error>) -> Bool {
        lock.lock()
        let waiting = continuation
        let pending = timer
        continuation = nil
        timer = nil
        lock.unlock()
        pending?.cancel()
        waiting?.resume(with: result)
        return waiting != nil
    }

    /// Keeps the time-limit task, so a handler that wins cancels it and nothing wakes later.
    func arm(_ task: Task<Void, Never>) {
        lock.lock()
        let ended = continuation == nil
        if !ended { timer = task }
        lock.unlock()
        if ended { task.cancel() }
    }
}

extension HealthKitBridge {
    /// How long one Health query may take before its wait ends as a failure.
    nonisolated static let queryTimeLimit: Duration = .seconds(120)

    /// Runs the query that `make` builds on `store` and returns the value its handler passes to `finish`.
    /// When `limit` passes first, the query is stopped and the wait throws `HealthQueryTimedOut`. A nil
    /// `limit` waits as long as HealthKit takes.
    nonisolated static func awaitQuery<T>(on store: HKHealthStore, limit: Duration? = queryTimeLimit,
                                          _ make: (_ finish: @escaping @Sendable (T) -> Void) -> HKQuery) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            let wait = HealthQueryWait(continuation)
            let query = make { wait.finish(.success($0)) }
            store.execute(query)
            guard let limit else { return }
            wait.arm(Task.detached {
                try? await Task.sleep(for: limit)
                guard !Task.isCancelled else { return }
                if wait.finish(.failure(HealthQueryTimedOut())) { store.stop(query) }
            })
        }
    }

    /// `awaitQuery` on the bridge's own store, with the bridge's current limit.
    func awaitQuery<T>(_ make: (_ finish: @escaping @Sendable (T) -> Void) -> HKQuery) async throws -> T {
        try await Self.awaitQuery(on: store, limit: queryLimit, make)
    }
}
#endif
