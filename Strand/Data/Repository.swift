import Foundation
import Combine
import Observation
import WhoopStore
import WhoopProtocol
import StrandAnalytics
import StrandDesign   // TrendPoint , the shared chart point type the Deep Timeline series uses

/// Per-day sleep figures the WHOOP export carried verbatim (metricSeries rows written by
/// WhoopImporter under the imported deviceId). SleepView prefers these over its on-device
/// APPROXIMATE recomputations.
struct ImportedSleepFigures: Equatable, Codable {
    var performancePct: Double?   // "sleep_performance", 0–100
    var consistencyPct: Double?   // "sleep_consistency", 0–100
    var needMin: Double?          // "sleep_need_min", minutes
    var debtMin: Double?          // "sleep_debt_min", minutes
}

// MARK: - Cross-source resolver model (PR#196 , fresher live charts/metrics)
//
// Product surfaces (Compare, Insights, Stress, Explore, Today) historically read rows under the EXACT
// requested source. That hid freshly-computed and Apple-compatible data that sat under a different
// device id. `Repository.resolvedSeries` resolves a metric over an explicit source PRECEDENCE , imported
// WHOOP wins, NOOP-computed fills the days it doesn't cover, and Apple Health only fills declared-
// compatible vitals on days neither strap source has. These types model that resolution; the exact-source
// reads (`series(key:source:)`) stay available for surfaces that must not mix sources.

/// One day's resolved value plus the source that actually supplied it (so a caption can name it).
struct ResolvedMetricPoint: Equatable, Sendable {
    let day: String
    let value: Double
    let source: String
    let sourceKey: String
}

/// A candidate (source, key) pair the resolver will try, in precedence order.
struct MetricSourceCandidate: Equatable, Hashable, Sendable {
    let source: String
    let key: String
}

/// The full result of resolving one metric: which sources were tried, and the merged per-day points.
struct MetricSeriesResolution: Equatable, Sendable {
    let requestedSource: String
    let candidates: [MetricSourceCandidate]
    let points: [ResolvedMetricPoint]
    /// Some source reads failed. Available fallback points remain valid but are not complete coverage.
    var readFailed = false

    /// Plain `(day, value)` rows , the shape the chart/correlation code already consumes.
    var values: [(day: String, value: Double)] { points.map { ($0.day, $0.value) } }

    /// Distinct sources that actually contributed a point, in first-seen order (for a caption).
    var usedSources: [String] {
        var seen = Set<String>()
        var ordered: [String] = []
        for point in points where !seen.contains(point.source) {
            seen.insert(point.source)
            ordered.append(point.source)
        }
        return ordered
    }
}

/// Source provenance for daily rows before product surfaces merge them. The UI uses this to say
/// where a vital came from without changing the stored data.
enum DailyMetricSource: Equatable {
    case whoopImport
    case noopComputed
    case appleHealth
    case localCache

    var vitalPriority: Int {
        switch self {
        case .whoopImport:  return 0
        case .noopComputed: return 1
        case .appleHealth:  return 2
        case .localCache:   return 3
        }
    }
}

struct SourcedDailyMetric: Equatable {
    let metric: DailyMetric
    let source: DailyMetricSource
}

/// What `deleteSleepSession` hands back so a transient UNDO can restore the night (#65). Carries the
/// deleted row VERBATIM (stagesJSON, motion via the row's own fields, `userEdited`, the effective onset)
/// plus the deviceId of the namespace that OWNED it (computed vs imported), so undo re-inserts it exactly
/// where it came from. A `userEdited` night restored into computed keeps its flag and is not re-scored
/// as a detected twin.
struct SleepDeletionSnapshot: Equatable {
    let session: CachedSleepSession
    let ownerDeviceId: String
    /// The night's wake span used in the tombstone token (== `session.endTs`).
    let endTs: Int
    /// The per-epoch Deep Timeline motion series (`motionJSON`), captured at delete time. Not carried on
    /// `CachedSleepSession`, so undo must re-persist it after the upsert or a `userEdited` night's motion
    /// track vanishes (a detected night self-heals via `analyzeRecent`; a hand-edited one is never
    /// re-detected). nil when the column was NULL. (#65 Android parity.)
    var motion: [Double]?
    /// The per-epoch banked band sleep-state series (`sleepStateJSON`), captured at delete time. Same
    /// reason as `motion`: undo re-persists it so a `userEdited` night keeps its Band Sleep State track.
    var sleepState: [Int]?
}

/// Read model over the on-device WhoopStore. Opens its own handle (WAL + busy-timeout makes the
/// two-handle BLEManager+Repository pattern safe) and publishes the dashboard caches the screens bind to.
@MainActor
@Observable
final class Repository {
    /// The id of the strap whose recordings this read model surfaces. SEEDED at construction with the
    /// legacy "my-whoop", then RE-POINTED to the device registry's `activeDeviceId` once the store opens
    /// (see `adoptActiveDeviceId`), exactly as `BLEManager.bootstrapStore` re-points the WRITE side.
    /// #814: a remove+re-add gives the strap a fresh id ("whoop-<uuid>"), so the Collector writes today's
    /// raw under THAT id while the dashboard kept reading "my-whoop" and snapped to a stale day. Now the
    /// read side follows the same active id the write side does. NOT a `let` for that reason; `private(set)`
    /// so only `adoptActiveDeviceId` can move it.
    @ObservationIgnored private(set) var deviceId: String
    /// Source id for on-device computed scores (recovery/strain/sleep derived from the raw strap
    /// streams by IntelligenceEngine). Merged UNDER the imported `deviceId` rows at read time, so a
    /// real WHOOP import always wins and the strap-only user still gets a populated dashboard.
    var computedDeviceId: String { deviceId + "-noop" }

    /// The CANONICAL imported/computed id ("my-whoop" + its "-noop" sibling). The WHOOP-IMPORT and the
    /// engine's computed write target stay STABLE here forever (they never follow the active strap), so a
    /// remove+re-add never orphans the history a prior import/score banked. `deviceId` follows the active
    /// strap so today's LIVE raw under a re-added strap's "whoop-<uuid>" id still surfaces (#814); reads
    /// take the UNION of the two so BOTH the live strap AND the canonical history reach the dashboard.
    /// When the active strap IS the canonical id (single-device install) the union collapses to one id and
    /// is byte-identical to the pre-union behaviour.
    private var canonicalDeviceId: String { Self.whoopSource }
    private var canonicalComputedId: String { Self.whoopSource + "-noop" }

    /// The distinct IMPORTED/MEASURED source ids to union for a dashboard read: the active strap (live raw,
    /// #814) and the canonical imported id. Active strap FIRST so per-day dedup lets the measured/live row
    /// win over the imported one. Deduped, so a single-device install (active id == canonical) reads one id.
    var importedReadIds: [String] {
        deviceId == canonicalDeviceId ? [deviceId] : [deviceId, canonicalDeviceId]
    }
    /// The distinct COMPUTED ("-noop") source ids to union: the active strap's computed sibling and the
    /// canonical computed sibling. Same dedup rule as `importedReadIds`.
    var computedReadIds: [String] {
        computedDeviceId == canonicalComputedId ? [computedDeviceId] : [computedDeviceId, canonicalComputedId]
    }

    /// Every namespace that can own a sleep row the Sleep tab currently shows: computed sources first
    /// (they keep precedence over imported), the active id ahead of the canonical one on each side.
    /// `CachedSleepSession` deliberately carries no device id, so a write that starts from a merged
    /// Sleep-tab row must resolve its owner against this same union the reads use — otherwise a
    /// historical night sitting under the CANONICAL source (after a strap re-add) looks editable but its
    /// save silently matches nothing.
    private var sleepOwnerIds: [String] { computedReadIds + importedReadIds }

    /// True when the ACTIVE strap is an Oura ring, resolved from its registry id prefix against the canonical
    /// brand table (`DeviceBrandCatalog.idPrefix`) rather than an ad-hoc "oura" literal. The device registry
    /// mints every non-WHOOP id as "<idPrefix>-<uuid>", so the stored id's prefix IS its brand key. Read/UI
    /// side only — it lets the sleep surfaces name an Oura night's provenance "Oura" (a ring-PROVIDED
    /// hypnogram) instead of the generic "On-device", and flag the split as the ring's RAW on-device stages.
    /// Not a stored value and never crosses `.noopbak`, so no Android twin is required.
    var activeDeviceIsOura: Bool { DeviceBrandCatalog.isOura(deviceId) }
    @ObservationIgnored private var store: WhoopStore?
    /// Day fingerprints already read, each with the raw-change check it was read under (`keptFingerprint`).
    @ObservationIgnored private var keptFingerprints: [String: (seq: Int, value: String)] = [:]

    /// Daily metrics (recovery/strain/sleep/HRV/RHR…) over the recent window, oldest→newest.
    var days: [DailyMetric] = [] { didSet { daysSubject.send(days) } }
    /// For each Sources measure, the device each day of `days` takes it from (`measureOwners`).
    @ObservationIgnored private(set) var measureOwnersByDay: [SourceOrder.Measure: [String: String]] = [:]
    /// The device each day of `days` takes its steps, calories and Effort from (`dayOwners`).
    @ObservationIgnored private(set) var dayOwnersByDay: [String: String] = [:]
    /// The strap's days whose history it kept locked (`HeldSteps`), with its count when it last refused.
    @ObservationIgnored private(set) var heldStepDays: [String: Double] = [:]
    /// The phone's steps in the hours the strap recorded nothing, by day, for the days `StepsSource.apply` added them to.
    @ObservationIgnored private(set) var stepGapDays: [String: Int] = [:]
    /// `days` as a stream, for code that is not a view (a view reads `days` and is tracked). Emits the current
    /// value on subscribe, as `@Published` did.
    @ObservationIgnored private let daysSubject = CurrentValueSubject<[DailyMetric], Never>([])
    var daysPublisher: AnyPublisher<[DailyMetric], Never> { daysSubject.eraseToAnyPublisher() }
    /// Days in `days` whose `activeKcalEst` is a wearable import's measured ACTIVE energy. On every other
    /// day it is the strap's worn-time TOTAL (basal included). `DayEnergy` reads the two correctly.
    private(set) var activeKcalDays: Set<String> = []
    /// Worn seconds behind each strap day's calorie total; with it `DayEnergy` splits resting from active.
    private(set) var strapWornSecondsByDay: [String: Double] = [:]
    /// The Charge baselines (HRV, resting HR, respiration) resolved from the imported and own daily rows
    /// with the engine's own rule (#2525), recomputed on every `refresh()`. The single funnel every Charge
    /// readout below the headline reads (the "What shaped it" rows, the calibration count, the confidence
    /// tier), so none of them can fold a different history than the score was computed against. nil until
    /// the first refresh.
    private(set) var chargeBaselines: ChargeBaselines.Resolved?
    /// Cached sleep sessions over the recent window, oldest→newest.
    var sleeps: [CachedSleepSession] = [] {
        didSet { NoopCycleDay.hold(sleeps); Task { await refileIntakeAfterNights() } }
    }
    /// Imported (export-verbatim) sleep figures by day. Empty until a WHOOP import lands.
    var importedSleep: [String: ImportedSleepFigures] = [:]
    var loaded = false { didSet { loadedSubject.send(loaded) } }
    @ObservationIgnored private let loadedSubject = CurrentValueSubject<Bool, Never>(false)
    var loadedPublisher: AnyPublisher<Bool, Never> { loadedSubject.eraseToAnyPublisher() }
    /// Daily metric rows with source provenance, used by vital-sign surfaces that need honest
    /// "WHOOP import / NOOP computed / Apple Health" captions instead of a silent merged row.
    private(set) var vitalRows: [SourcedDailyMetric] = []
    /// Monotonic counter bumped on every successful `refresh()`. Intraday-updating views key their
    /// data load on this so they reload when fresh strap data lands , `today?.day` alone is a stable
    /// date string within a day and would freeze e.g. the Today HR trend until the date rolls over.
    private(set) var refreshSeq = 0 { didSet { refreshSeqSubject.send(refreshSeq) } }
    @ObservationIgnored private let refreshSeqSubject = CurrentValueSubject<Int, Never>(0)
    var refreshSeqPublisher: AnyPublisher<Int, Never> { refreshSeqSubject.eraseToAnyPublisher() }
    /// For the `--noop-auto-bump` measuring run only: tells every reader the data changed.
    func bumpForMeasure() { refreshSeq += 1 }

    /// #989: bumped by every hydration mutation (log / edit / delete). Today's hydration card re-reads on
    /// this instead of waiting for a full `refreshSeq` data refresh, which a hydration write never causes,
    /// so the card sat stale until an unrelated sync landed. Race-free: Repository is @MainActor.
    private(set) var hydrationSeq = 0 { didSet { hydrationSeqSubject.send(hydrationSeq) } }
    @ObservationIgnored private let hydrationSeqSubject = CurrentValueSubject<Int, Never>(0)
    var hydrationSeqPublisher: AnyPublisher<Int, Never> { hydrationSeqSubject.eraseToAnyPublisher() }
    func noteHydrationChanged() { hydrationSeq += 1 }

    /// Bumped by every body measurement saved, edited or deleted, and when a scan or formula works the scale's
    /// series out again. None of it is in `refresh()`'s caches, so `refreshSeq` can stay put; what draws weight or
    /// body composition keys its load on this too.
    private(set) var bodySeq = 0
    func noteBodyChanged() { bodySeq += 1 }

    /// The user's HRmax + sex, injected once by AppModel so the read path can BACKFILL a strap-native
    /// workout's Effort (strain) on display when its stored value is nil (#961). Default nil (inert): tests
    /// and non-prod inits skip the fill and take the byte-identical untraced path. A live/manual session can
    /// end with strain nil (sparse live HR at save time on a 5/MG) while the DAY total already counted the
    /// bout from the raw stream; the backend rescore (IntelligenceEngine.rescoreManualWorkouts) fills it on
    /// the next analyze tick, but that can be up to a tick away. This lets the row show a real Effort the
    /// instant the strap trace covers the window, recomputed from the SAME samples the graph/zones use, so
    /// per-workout Effort can never read blank while the day total counted it. Honest: only filled when the
    /// window is genuinely dense (the same minSamples gate the HR reconcile uses); never fabricated.
    struct StrainProfile: Sendable { let hrMax: Double; let sex: String }
    @ObservationIgnored var strainProfile: StrainProfile?

    init(deviceId: String) {
        self.deviceId = deviceId
        restoreSavedCaches()
    }

    // MARK: Saved caches

    /// The recent past as last read, so every screen has something true to draw the moment the app opens and the
    /// real read replaces it. Written only after a recent-window refresh, which is the size that loads at once.
    private struct SavedCaches: Codable {
        let days: [DailyMetric]
        let sleeps: [CachedSleepSession]
        let importedSleep: [String: ImportedSleepFigures]
    }

    nonisolated private static var savedCachesURL: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("com.noopapp.noop/recent-caches.json")
    }

    /// For a reset or a restore: what is saved no longer describes this phone's record.
    nonisolated static func clearSavedCaches() {
        if let url = savedCachesURL { try? FileManager.default.removeItem(at: url) }
        NoopTrendsSnapshot.forget()
    }

    private func restoreSavedCaches() {
        guard let url = Self.savedCachesURL, let data = try? Data(contentsOf: url),
              let saved = try? JSONDecoder().decode(SavedCaches.self, from: data), !saved.days.isEmpty else { return }
        days = saved.days
        sleeps = Self.shownSleeps(saved.sleeps)
        importedSleep = saved.importedSleep
        loaded = true
    }

    private func saveCaches(_ saved: SavedCaches) {
        guard let url = Self.savedCachesURL else { return }
        Task.detached(priority: .utility) {
            guard let data = try? JSONEncoder().encode(saved) else { return }
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
    }

    /// Re-point the read model's ACTIVE-strap id at the device registry's active device, so a re-added
    /// strap's LIVE raw (written under its fresh "whoop-<uuid>" id) surfaces on the dashboard (#814).
    /// Called by AppModel on every registry active-id change. Idempotent + best-effort: an empty/unchanged
    /// id is a no-op, so a single-device install (active id still "my-whoop") never moves and is byte-
    /// identical to the pre-#814 behaviour. This moves only the ACTIVE-strap read id; the dashboard reads
    /// the UNION of it and the canonical "my-whoop" (see `importedReadIds`), so the canonical imported/
    /// computed history a prior import banked still surfaces too (it is NOT orphaned by the move). The
    /// import + computed WRITE targets stay STABLE on the canonical id elsewhere, this is read-side only.
    /// Returns true when the id actually changed (so the caller can `refresh()` the now-restapped caches).
    @discardableResult
    func adoptActiveDeviceId(_ id: String) -> Bool {
        let trimmed = id.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, trimmed != deviceId else { return false }
        deviceId = trimmed
        return true
    }

    #if DEBUG
    /// Inject a pre-opened store so unit tests can exercise the read facades (e.g. `timelineSeries`)
    /// against an in-memory `WhoopStore` without touching the on-disk path. DEBUG-only test seam.
    func setStoreForTesting(_ s: WhoopStore) { self.store = s }
    #endif

    // MARK: - Union reads (active strap + canonical)
    //
    /// Raw physiological streams are a worn timeline, not a property of whichever strap is active now.
    /// Resolve every registered physical WHOOP, active first, and keep the canonical import namespace as
    /// the final fallback. Archived devices intentionally remain: archive means "stop connecting, keep
    /// data", and historical timelines must not orphan their retained samples. The active id remains first
    /// even for a non-WHOOP provider, preserving the pre-multi-strap cross-provider path.
    private func rawPhysiologyReadIds(store: WhoopStore) -> [String] {
        let paired = pairedDevices(store: store)
        let registeredWhoops = paired.filter {
            $0.brand.caseInsensitiveCompare("WHOOP") == .orderedSame
        }.map(\.id)
        return Self.rawWhoopSourceIds(activeDeviceId: deviceId, registeredWhoopIds: registeredWhoops)
    }

    /// The registry rows as last read, with the store and the registry number they were read under.
    @ObservationIgnored private var pairedCache: (store: WhoopStore, generation: Int, devices: [PairedDevice])?

    /// The device registry, read again only after it changed (`registryGeneration`) instead of on every call:
    /// this runs on the main thread many times per refresh. A failed read is not kept.
    private func pairedDevices(store: WhoopStore) -> [PairedDevice] {
        let generation = store.registryGeneration
        if let pairedCache, pairedCache.store === store, pairedCache.generation == generation {
            return pairedCache.devices
        }
        guard let devices = try? DeviceRegistryStore(dbQueue: store.registryWriter).all() else { return [] }
        pairedCache = (store, generation, devices)
        return devices
    }

    /// Every namespace the Workouts list reads a row out of, in read order, duplicates collapsed.
    ///
    /// Why this exists: the list unions many device ids while `deleteWorkout` deleted from exactly ONE,
    /// the active strap. A row banked under any other namespace (a retained strap, a computed `-noop`
    /// sibling, Apple Health, an imported lifting session or activity file) was therefore VISIBLE BUT
    /// UNDELETABLE: the delete reported nothing, the reload re-read the row from the namespace the delete
    /// never touched, and it came straight back. Reported as workouts that ignore the delete button
    /// (#2278).
    ///
    /// Deriving both sides from one function is the point. Spelling the union out twice is what let them
    /// disagree, and a future namespace added to the read alone would reintroduce exactly this bug.
    nonisolated static func workoutNamespaces(rawIds: [String]) -> [String] {
        deletableWorkoutNamespaces(rawIds: rawIds)
            + [WorkoutSource.appleHealthSource, "lifting", "activity-file", WorkoutSource.stravaSource]
            + ["google-health-import", "samsung-import", "withings-import", "zepp-import", "polar-import", "strava-import", xiaomiBandSource, fitbitHealthSource]
    }

    /// The subset of [workoutNamespaces] a DELETE may touch: the strap namespaces only.
    ///
    /// Imported history is read-only, and that is enforced everywhere else: the row menu offers only
    /// "Duplicate as manual…" for an imported row, `bulkDeleteWorkouts` skips those classes outright, and
    /// `mergeWorkouts` refuses them with "never rewrite imported history". A delete that swept the import
    /// namespaces would reach underneath all three guards and destroy a wearer's imported Apple Health,
    /// Hevy/Liftosaur or FIT/GPX/TCX row, which nothing in the UI ever offers to remove.
    ///
    /// That a cross-source twin is COLLAPSED into one row at display time does not license deleting the
    /// imported half of the pair: the dedup is a presentation decision, and the surviving import is
    /// exactly the history this repository promises not to rewrite.
    ///
    /// A `.manual` row, the only class the delete button is offered for, is written under a strap id, so
    /// this set is what a delete actually needs.
    nonisolated static func deletableWorkoutNamespaces(rawIds: [String]) -> [String] {
        (rawIds + rawIds.map { $0.hasSuffix("-noop") ? $0 : $0 + "-noop" })
            .reduce(into: [String]()) { acc, id in
                if !acc.contains(id) { acc.append(id) }
            }
    }

    /// Pure ordering contract shared with Android's parity guard: current active source first, every other
    /// registered WHOOP in stable registry order, canonical history last; duplicates collapse.
    nonisolated static func rawWhoopSourceIds(activeDeviceId: String,
                                             registeredWhoopIds: [String]) -> [String] {
        let canonical = Self.whoopSource
        let middle = registeredWhoopIds.filter { $0 != activeDeviceId && $0 != canonical }
        return ([activeDeviceId] + middle + [canonical]).reduce(into: [String]()) {
            if !$0.contains($1) { $0.append($1) }
        }
    }

    private func rawComputedReadIds(store: WhoopStore) -> [String] {
        rawPhysiologyReadIds(store: store).map { $0.hasSuffix("-noop") ? $0 : $0 + "-noop" }
    }

    // Each helper reads the SAME store query across `importedReadIds` (active strap + canonical "my-whoop")
    // and concatenates the rows, ACTIVE STRAP FIRST. The callers feed the concatenated rows into the SAME
    // per-day dedup they already used (mergeDaily/mergeSleep key by day; the daily/series facades dedup
    // explicitly below), so per local-day the active-strap (live/measured) row wins over the canonical
    // (imported) one and nothing double-counts. A single-device install reads one id (the union collapses).

    /// Daily-metric rows across the imported union for a day range, DEDUPED per day with the ACTIVE STRAP
    /// winning over the canonical import (a live/measured row beats an imported one for the same day). The
    /// single returned row per day feeds the existing imported-vs-computed `mergeDaily` unchanged.
    /// Resting heart rate by day over `from...to` from the stored rows, an import's day winning over the
    /// computed one as on the dashboard. What a past session's Effort is scored against (WorkoutHeartRate).
    func restingHeartRateByDay(from: String, to: String) async -> [String: Double] {
        guard let store = await ensureStore() else { return [:] }
        var out: [String: Double] = [:]
        for d in await unionComputedDailyMetrics(store: store, from: from, to: to) {
            if let r = d.restingHr { out[d.day] = Double(r) }
        }
        for d in await unionDailyMetrics(store: store, from: from, to: to) {
            if let r = d.restingHr { out[d.day] = Double(r) }
        }
        return out
    }

    private func unionDailyMetrics(store: WhoopStore, from: String, to: String) async -> [DailyMetric] {
        await Self.unionDailyMetrics(store: store, ids: importedReadIds, from: from, to: to)
    }

    /// Daily rows of `ids` for a day range, one per day: the first id holding a day claims each column it
    /// carries and the later ids fill its gaps (`coalesceDay`).
    nonisolated private static func unionDailyMetrics(store: WhoopStore, ids: [String], from: String,
                                                      to: String) async -> [DailyMetric] {
        var byDay: [String: DailyMetric] = [:]
        for id in ids {   // active strap FIRST → it claims each column, canonical fills its gaps
            for m in (try? await store.dailyMetrics(deviceId: id, from: from, to: to)) ?? [] {
                byDay[m.day] = byDay[m.day].map { Self.coalesceDay($0, m) } ?? m
            }
        }
        return byDay.values.sorted { $0.day < $1.day }
    }

    /// Gravity samples across the imported union, deduped by timestamp with the ACTIVE STRAP winning.
    ///
    /// #1643: the Steps calibration screen read a SINGLE id and so disagreed with the estimator, which
    /// resolves an owner per day before reading gravity. Android hit the canonical half of this (it
    /// hardcoded "my-whoop" and missed a re-added strap's live motion, @kavemang's #1644); the Swift
    /// screen had the mirror half — it read the ACTIVE id and so missed the canonical history a prior
    /// import or an earlier strap identity had banked.
    ///
    /// Twin of Kotlin `WhoopRepository.gravitySamplesUnion`. It takes the active id as a parameter
    /// because its repository is not device-scoped; this one already knows `importedReadIds`.
    func gravitySamplesUnion(from: Int, to: Int, limit: Int = 200_000) async -> [GravitySample] {
        guard let store = await storeHandle() else { return [] }
        var lists: [[GravitySample]] = []
        for id in rawPhysiologyReadIds(store: store) {   // active strap FIRST → it wins any shared timestamp
            lists.append((try? await store.gravitySamples(deviceId: id, from: from, to: to, limit: limit)) ?? [])
        }
        return Self.mergeGravityByTs(lists)
    }

    /// Merge gravity lists into one time-ordered stream, deduped by timestamp with the FIRST list (the
    /// active strap) winning a tie. A single-id read is returned UNCHANGED, so a single-device install
    /// performs exactly the read it did before the union existed.
    ///
    /// Byte-identical rule to Kotlin `mergeGravityByTs`. Pure + static so the dedup is unit-tested
    /// without a store — the property that actually matters here is "active wins, nothing double-counts".
    nonisolated static func mergeGravityByTs(_ lists: [[GravitySample]]) -> [GravitySample] {
        if lists.count == 1 { return lists[0] }
        var byTs: [Int: GravitySample] = [:]
        for list in lists {
            for s in list where byTs[s.ts] == nil { byTs[s.ts] = s }
        }
        return byTs.values.sorted { $0.ts < $1.ts }
    }

    /// Merge R-R reads without treating a timestamp as a beat identity. Several real beats can share a
    /// one-second timestamp; only the complete storage identity `(ts, rrMs, seq)` is a duplicate across
    /// namespaces. The first list is the active strap and therefore wins exact duplicates.
    nonisolated static func mergeRRByIdentity(_ lists: [[RRInterval]]) -> [RRInterval] {
        if lists.count == 1 { return lists[0] }
        struct BeatKey: Hashable { let ts: Int; let rrMs: Int; let seq: Int }
        var seen = Set<BeatKey>()
        var out: [RRInterval] = []
        for list in lists {
            for beat in list where seen.insert(BeatKey(ts: beat.ts, rrMs: beat.rrMs, seq: beat.seq)).inserted {
                out.append(beat)
            }
        }
        if out.contains(where: { $0.srcChannel?.isWhoop5Transport == true || $0.srcChannel == .whoop4Historical }) {
            // Retain the selected stream's emission order within a second. Value sorting corrupts
            // successive differences; original offsets also keep owner precedence deterministic.
            return out.enumerated().sorted {
                $0.element.ts != $1.element.ts ? $0.element.ts < $1.element.ts : $0.offset < $1.offset
            }.map(\.element)
        }
        return out.sorted {
            if $0.ts != $1.ts { return $0.ts < $1.ts }
            if $0.seq != $1.seq { return $0.seq < $1.seq }
            if $0.rrMs != $1.rrMs { return $0.rrMs < $1.rrMs }
            return ($0.ord ?? Int.min) < ($1.ord ?? Int.min)
        }
    }

    /// One day held by two source ids in the SAME bucket, folded into `winner`'s row: `winner` keeps every
    /// column it carries (NON-nil — a measured zero is a reading) and `filler` supplies only the ones it
    /// left nil. Whole-row first-wins let a hollow row (steps and nothing else) discard a complete one, and
    /// nothing downstream healed it — `mergeDaily` only bridges imported/computed/phone, never two straps.
    /// Columns that only mean something together move as a GROUP, whole and from one row, so a sleep total
    /// never sits beside another strap's stage minutes: the sleep block, and the raw red/IR PPG pair.
    /// Across-bucket precedence (`mergeDaily`) is untouched. Ported from tanarchytan/noop @de370b85, reduced
    /// to the columns this DailyMetric carries. Byte-identical twin of Kotlin WhoopRepository.coalesceDay.
    nonisolated static func coalesceDay(_ winner: DailyMetric, _ filler: DailyMetric) -> DailyMetric {
        let sleepFromFiller = winner.totalSleepMin == nil && winner.efficiency == nil &&
            winner.deepMin == nil && winner.remMin == nil && winner.lightMin == nil &&
            winner.disturbances == nil
        let rawSpo2FromFiller = winner.spo2Red == nil && winner.spo2Ir == nil
        return DailyMetric(
            day: winner.day,
            totalSleepMin: sleepFromFiller ? filler.totalSleepMin : winner.totalSleepMin,
            efficiency: sleepFromFiller ? filler.efficiency : winner.efficiency,
            deepMin: sleepFromFiller ? filler.deepMin : winner.deepMin,
            remMin: sleepFromFiller ? filler.remMin : winner.remMin,
            lightMin: sleepFromFiller ? filler.lightMin : winner.lightMin,
            disturbances: sleepFromFiller ? filler.disturbances : winner.disturbances,
            restingHr: winner.restingHr ?? filler.restingHr,
            avgHrv: winner.avgHrv ?? filler.avgHrv,
            recovery: winner.recovery ?? filler.recovery,
            strain: winner.strain ?? filler.strain,
            exerciseCount: winner.exerciseCount ?? filler.exerciseCount,
            spo2Pct: winner.spo2Pct ?? filler.spo2Pct,
            skinTempDevC: winner.skinTempDevC ?? filler.skinTempDevC,
            respRateBpm: winner.respRateBpm ?? filler.respRateBpm,
            steps: winner.steps ?? filler.steps,
            activeKcalEst: winner.activeKcalEst ?? filler.activeKcalEst,
            spo2Red: rawSpo2FromFiller ? filler.spo2Red : winner.spo2Red,
            spo2Ir: rawSpo2FromFiller ? filler.spo2Ir : winner.spo2Ir,
            // Strap-only, like raw SpO2: an imported winner carries no absolute skin temp, so take the
            // filler's rather than let the union blank a value the strap did record (#1636).
            skinTempC: winner.skinTempC ?? filler.skinTempC,
            // Part of the SLEEP GROUP, not an independent column (#1801): it describes how the stage
            // figures above were derived, so it has to come from whichever row supplied them. A plain
            // `winner ?? filler` would caption the winner's own hypnogram with the filler's staging.
            sleepHrOnly: sleepFromFiller ? filler.sleepHrOnly : winner.sleepHrOnly
        )
    }

    /// metricSeries points across the imported union for a key + day range, DEDUPED per day with the active
    /// strap winning (same precedence as `unionDailyMetrics`).
    private func unionMetricSeries(store: WhoopStore, key: String, from: String, to: String) async -> [MetricPoint] {
        var lists: [[MetricPoint]] = []
        for id in importedReadIds {
            lists.append((try? await store.metricSeries(deviceId: id, key: key, from: from, to: to)) ?? [])
        }
        return Self.firstListWinsByDay(lists)
    }

    /// One point per day from lists in precedence order (the first list holding a day wins), oldest day first.
    nonisolated static func firstListWinsByDay(_ lists: [[MetricPoint]]) -> [MetricPoint] {
        var byDay: [String: MetricPoint] = [:]
        for list in lists {
            for p in list where byDay[p.day] == nil { byDay[p.day] = p }
        }
        return byDay.values.sorted { $0.day < $1.day }
    }

    /// Sleep sessions across every registered WHOOP source for a ts range, keeping ALL sessions per day (a nap + a main
    /// night both survive) and collapsing near-identical nights recorded under different union ids.
    /// The downstream `mergeSleep`/`userEditedDays` do the per-day collapse, exactly as before.
    private func unionSleepSessions(store: WhoopStore, from: Int, to: Int, limit: Int = 4000) async -> [CachedSleepSession] {
        Self.dedupBlocks(await unionRawSleepBlocks(store: store, ids: rawPhysiologyReadIds(store: store), from: from, to: to, limit: limit))
    }

    /// Computed ("-noop") daily-metric rows across the computed union, DEDUPED per day (active strap's
    /// computed sibling wins over the canonical computed sibling).
    private func unionComputedDailyMetrics(store: WhoopStore, from: String, to: String) async -> [DailyMetric] {
        await Self.unionDailyMetrics(store: store, ids: computedReadIds, from: from, to: to)
    }

    /// Computed ("-noop") sleep sessions across every registered WHOOP source, keeping ALL sessions per day
    /// and collapsing near-identical nights recorded under different computed siblings.
    private func unionComputedSleepSessions(store: WhoopStore, from: Int, to: Int, limit: Int = 4000) async -> [CachedSleepSession] {
        Self.dedupBlocks(await unionRawSleepBlocks(store: store, ids: rawComputedReadIds(store: store), from: from, to: to, limit: limit))
    }

    /// ALL sleep blocks across `ids` for a ts range, concatenated (NOT collapsed to one per day, used by
    /// `allSleepSessions`, which expands split sleeps). Active strap first.
    private func unionRawSleepBlocks(store: WhoopStore, ids: [String], from: Int, to: Int, limit: Int = 4000) async -> [CachedSleepSession] {
        var blocks: [CachedSleepSession] = []
        for id in ids {
            blocks += (try? await store.sleepSessions(deviceId: id, from: from, to: to, limit: limit)) ?? []
        }
        return blocks
    }

    /// One copy of each night recorded by several sources, the first (active) source's (`SleepSessionDedup.oneSourcePerNight`).
    nonisolated static func dedupBlocks(_ blocks: [CachedSleepSession]) -> [CachedSleepSession] {
        SleepSessionDedup.oneSourcePerNight(blocks)
    }

    /// Drop workout rows that share a (startTs, endTs, sport, source) key, the same session recorded under
    /// both union device ids, keeping the first (active strap). Distinct sessions are preserved; the
    /// downstream `dedupCrossSource` still collapses strap-vs-Apple twins by time.
    nonisolated private static func dedupWorkoutsByNaturalKey(_ rows: [WorkoutRow]) -> [WorkoutRow] {
        var seen = Set<String>()
        var out: [WorkoutRow] = []
        for r in rows {
            let key = "\(r.startTs)-\(r.endTs)-\(r.sport)-\(r.source)"
            if seen.insert(key).inserted { out.append(r) }
        }
        return out
    }

    /// Latest HR-sample ts across the imported union, or nil. The auto-land Today anchor (#597) uses this,
    /// so a re-added strap's live raw AND the canonical history both count toward "the most recent data day".
    func unionLatestHRSampleTs(store: WhoopStore) async -> Int? {
        var latest: Int?
        for id in importedReadIds {
            if let ts = (try? await store.latestHRSampleTs(deviceId: id)) ?? nil {
                latest = max(latest ?? ts, ts)
            }
        }
        return latest
    }

    /// Today's row, by the device's LOGICAL local day , NOT just the newest stored row, which after a
    /// historical import was months-old data shown as today's hero (issue #23). The logical day rolls at
    /// 04:00 local (see `logicalDayKey`), so between midnight and 4am we keep resolving the prior logical
    /// day's row instead of an empty new-calendar-day row that blanks the dashboard (#144). nil if no row
    /// for that day yet (the dashboard then shows its empty/pending state). Presentation-only , stored
    /// row keys are untouched.
    ///
    /// Non-UTC pre-04:00 carve-out (#304): a user who falls asleep before midnight and wakes before the
    /// 04:00 rollover has the just-finished night banked under the NEW local calendar day (sleep is keyed
    /// by the local wake-day , `mergeSleep` / IntelligenceEngine), while `logicalDayKey` still points at
    /// yesterday. Resolving strictly by logical day would then surface the PREVIOUS night. So: if the
    /// local calendar day differs from the logical day AND a row for the local day has a banked night
    /// (`totalSleepMin != nil`), prefer that row. Otherwise fall back to the logical-day row , which keeps
    /// the #144 anti-blank guard (no night banked yet ⇒ keep yesterday's logical row, never blank).
    var today: DailyMetric? {
        let now = Date()
        return Repository.resolveToday(days: days,
                                       logicalKey: Repository.logicalDayKey(now),
                                       localKey: Repository.localDayKey(now))
    }

    /// Pure resolver behind `today` (extracted so the #304 boundary is testable without a live clock):
    /// prefer the LOCAL-calendar-day row when it differs from the logical day AND has a banked night
    /// (`totalSleepMin != nil`); otherwise the logical-day row (preserving the #144 anti-blank guard).
    /// `localKey == logicalKey` (the common daytime case) collapses to the plain logical-day lookup.
    nonisolated static func resolveToday(days: [DailyMetric], logicalKey: String, localKey: String) -> DailyMetric? {
        if localKey != logicalKey,
           let localRow = days.last(where: { $0.day == localKey && $0.totalSleepMin != nil }) {
            return localRow
        }
        return days.last(where: { $0.day == logicalKey })
    }

    /// #911: the SINGLE anchor every off-dashboard surface (Home/Lock widget, the watch snapshot AND the
    /// iOS Live Activity) resolves the row it describes through, so a fourth surface can never drift its
    /// own way again. Pure + injectable so the boundary is testable without a live clock.
    ///
    /// It is exactly what Today does: resolve today's row (`resolveToday`, which carries the #304 pre-04:00
    /// local-day carve-out and the #144 anti-blank guard), then use that row when it's scored, else carry
    /// over the freshest STRICTLY-PRIOR scored day for the recovery-derived fields. Anchoring on today's
    /// row (not "the newest row with any recovery score") is what fixes the rollover drift: the new logical
    /// day exists but isn't scored yet, and the old `days.last(where: recovery != nil)` still pointed at
    /// yesterday's scored row, so the widget/wrist/Live Activity showed the older day while Today had moved
    /// on. The `$0.day < carriedKey` bound (`carriedKey` = today's own key) mirrors
    /// `TodayView.lastScoredRecoveryDay` + its #547 future-day guard, so a stale or stray future-dated
    /// scored row can never re-surface AS today.
    nonisolated static func widgetAnchor(days: [DailyMetric], logicalKey: String, localKey: String) -> DailyMetric? {
        let todayRow = resolveToday(days: days, logicalKey: logicalKey, localKey: localKey)
        if todayRow?.recovery != nil { return todayRow }
        let carriedKey = todayRow?.day ?? logicalKey
        return days.last(where: { $0.recovery != nil && $0.day < carriedKey })
    }

    /// Live-clock convenience over the pure `widgetAnchor`: resolves the anchor for `now` (defaults to the
    /// current instant) so every surface's call site reads as one line and can never partially re-derive
    /// the keys and drift. Inherits `Repository`'s MainActor isolation (like the `today` computed var)
    /// because it reads the MainActor-isolated `logicalDayKey` / `localDayKey`; every caller (the widget
    /// publish, the watch snapshot build, the Live Activity onReceive closures) already runs on the
    /// MainActor. Tests call the pure 3-arg overload above instead.
    static func widgetAnchor(days: [DailyMetric], now: Date = Date()) -> DailyMetric? {
        widgetAnchor(days: days, logicalKey: logicalDayKey(now), localKey: localDayKey(now))
    }

    /// The row the widget's Strain and Rest describe: the present cycle's row (`cycleKey`, the day Today
    /// shows), scored or not. Only Recovery waits for a score (`widgetAnchor`). Gating all three on it
    /// blanked every ring for a wearer with no recovery yet (a new strap still calibrating, a Fitbit or an
    /// Apple Watch alone) while Today showed their strain and sleep. With no row for the cycle yet, the
    /// recovery anchor stands in, as before.
    nonisolated static func widgetDayRow(days: [DailyMetric], cycleKey: String,
                                         logicalKey: String, localKey: String) -> DailyMetric? {
        days.last(where: { $0.day == cycleKey })
            ?? widgetAnchor(days: days, logicalKey: logicalKey, localKey: localKey)
    }

    /// #1051-shaped memo for the anchor resolve on the high-frequency live surfaces. Not @Published — pure
    /// bookkeeping, never drives the UI (like `todayHistoryWideLoadedSeq`).
    @ObservationIgnored private var widgetAnchorMemo = WidgetAnchorMemo()

    /// Memoized `widgetAnchor(days: self.days)` for the Live Activity's ~1-3 Hz `onReceive` closures, which
    /// otherwise re-derive the anchor (two `DateFormatter` formats + up to two full-history scans) on every
    /// live-HR tick. Recomputes only when `days` changes (`refreshSeq`) or the day rolls — byte-identical to
    /// the static overload. Call THIS from the per-tick live surfaces; tests use the pure 3-arg overload.
    func cachedWidgetAnchor(now: Date = Date()) -> DailyMetric? {
        widgetAnchorMemo.resolve(
            days: days,
            seq: refreshSeq,
            logicalKey: Self.logicalDayKey(now),
            localKey: Self.localDayKey(now)
        ) { Repository.widgetAnchor(days: $0, logicalKey: $1, localKey: $2) }
    }

    /// The recovery-INDEPENDENT overnight-vitals carry (the durable fix for the v8 Today rollover blank):
    /// the freshest strictly-prior day that recorded any of HRV / resting HR / respiratory, so the recovery
    /// VITALS keep reading through the post-04:00 window before tonight's sleep is scored, WITHOUT being
    /// gated on the prior night's recovery (a night with real HRV/RHR but null recovery is a valid source
    /// here, unlike `widgetAnchor`/`lastScoredRecoveryDay`). It is only the fallback — call sites read each
    /// vital today-first (`displayDay?.field ?? vitalsDay?.field`), so today's own value always wins.
    ///
    /// `todayKey` is the future-clock-safe today key — the LATER of the logical/local day key, exactly like
    /// `widgetAnchor`'s `carriedKey` — so a device whose local calendar has already ticked past the logical
    /// day still bounds the carry at true "today" and can't pick up today's own still-forming row. The pure
    /// filter lives on `DailyMetric` (package-side, unit-tested headlessly via `swift test`). Strictly a
    /// vitals selector: it must NEVER feed Charge/Effort/Rest or any recovery/strain-derived surface.
    static func lastVitalsDay(days: [DailyMetric], now: Date = Date()) -> DailyMetric? {
        lastVitalsDay(days: days, todayKey: max(logicalDayKey(now), localDayKey(now)))
    }

    /// Explicit-`todayKey` overload for call sites that already hold the resolved today key (e.g. Today,
    /// which passes `displayDay?.day ?? selectedDayKey`). Forwards to the pure package selector. Pass the
    /// future-clock-safe key (the later of logical/local) so the `< todayKey` bound is honest.
    nonisolated static func lastVitalsDay(days: [DailyMetric], todayKey: String) -> DailyMetric? {
        DailyMetric.lastVitalsDay(days: days, todayKey: todayKey)
    }

    /// PER-FIELD SpO₂ carry — the twin of `lastVitalsDay(days:todayKey:)` for the field its predicate does
    /// NOT check. The engine writes `spo2Pct = nil` on computed rows (only imported rows carry a percentage),
    /// so a whole-row carry lands on a null `spo2Pct`; this resolves the freshest strictly-prior row that
    /// actually has one. Forwards to the pure package selector — pass the future-clock-safe key (the later of
    /// logical/local) so the `< todayKey` bound is honest. See `DailyMetric.lastSpo2Day`.
    nonisolated static func lastSpo2Day(days: [DailyMetric], todayKey: String) -> DailyMetric? {
        DailyMetric.lastSpo2Day(days: days, todayKey: todayKey)
    }

    /// PER-FIELD skin-temperature-deviation carry — twin of the above. See `DailyMetric.lastSkinTempDay`.
    nonisolated static func lastSkinTempDay(days: [DailyMetric], todayKey: String) -> DailyMetric? {
        DailyMetric.lastSkinTempDay(days: days, todayKey: todayKey)
    }

    /// The freshest strictly-prior row with EITHER skin-temp number (#1844), for the surfaces that lead
    /// with the absolute. See `DailyMetric.lastSkinTempReadingDay`.
    nonisolated static func lastSkinTempReadingDay(days: [DailyMetric], todayKey: String) -> DailyMetric? {
        DailyMetric.lastSkinTempReadingDay(days: days, todayKey: todayKey)
    }

    /// PER-FIELD HRV carry — twin of the above, for a field `lastVitalsDay`'s OR predicate DOES check but
    /// can still resolve nil on (#1842). See `DailyMetric.lastHrvDay`.
    nonisolated static func lastHrvDay(days: [DailyMetric], todayKey: String) -> DailyMetric? {
        DailyMetric.lastHrvDay(days: days, todayKey: todayKey)
    }

    /// PER-FIELD resting-HR carry — twin of `lastHrvDay`. See `DailyMetric.lastRestingHrDay`.
    nonisolated static func lastRestingHrDay(days: [DailyMetric], todayKey: String) -> DailyMetric? {
        DailyMetric.lastRestingHrDay(days: days, todayKey: todayKey)
    }

    /// PER-FIELD respiratory carry — twin of `lastSpo2Day`, but STALENESS-BOUNDED to `Baselines.vitalCarryDays`.
    /// SpO₂/skin-temp are sparse/imported so last-known-of-any-age is expected; respiratory is nightly, so a
    /// weeks-old value shown as the current number is the "Respiratory 15.6 a fortnight later" bug that
    /// `vitalCarryDays` exists to prevent. Byte-twin of the Android `lastRespRow` (#1331).
    nonisolated static func lastRespDay(days: [DailyMetric], todayKey: String) -> DailyMetric? {
        guard let newest = days.last(where: { $0.respRateBpm != nil && $0.day < todayKey }) else { return nil }
        return newest.day >= Baselines.cutoffKey(todayKey: todayKey) ? newest : nil
    }
    /// The trailing 7 CALENDAR days ending today (for the week strip), oldest→newest , not the last 7
    /// stored rows, which on a stale import were old data. ISO yyyy-MM-dd compares chronologically.
    var week: [DailyMetric] {
        let cutoff = Repository.localDayKey(Calendar.current.date(byAdding: .day, value: -6, to: Date()) ?? Date())
        return days.filter { $0.day >= cutoff }
    }

    /// Source-aware rows for vital-sign cards. During previews/tests that set `days` directly,
    /// fall back to the merged local cache so the component still renders.
    var vitalMetricRows: [SourcedDailyMetric] {
        vitalRows.isEmpty ? days.map { SourcedDailyMetric(metric: $0, source: .localCache) } : vitalRows
    }

    /// Canonical source ids the resolver knows how to cross-reference. The strap's actual id is
    /// `deviceId` (and its computed sibling `deviceId + "-noop"`); these are the FIXED ids.
    // `nonisolated` because the pure static decision helpers below take it as a DEFAULT ARGUMENT, and a
    // default value is evaluated in the caller's context — which for a `nonisolated static func` is not
    // the main actor. Without this the constant is main-actor isolated and those defaults do not compile.
    // MARK: - Pure helpers restored from the fork's own line
    //
    // Dropped when the v11.7 merge resolved this file to upstream. All three are `nonisolated`
    // and pure, which is what lets them be unit-tested with no store and no app.

    /// Rebuild the sleep-only fields for days with a manually corrected session. Historical imports have no
    /// raw streams, so `IntelligenceEngine` cannot always create a computed daily row after an edit; deriving
    /// this overlay from the stored, re-clipped stages makes the edited duration immediately authoritative.
    nonisolated static func applyingEditedSleepSessions(_ sessions: [CachedSleepSession],
                                                        to days: [DailyMetric]) -> [DailyMetric] {
        guard sessions.contains(where: \.userEdited) else { return days }
        let offsetSec = TimeZone.current.secondsFromGMT()
        let habitualBlocks = sessions.compactMap { session -> SleepStageTotals.HistoryBlock? in
            let start = session.effectiveStartTs, end = session.endTs
            guard end > start else { return nil }
            let midpoint = start + (end - start) / 2
            return SleepStageTotals.HistoryBlock(
                start: start,
                end: end,
                dayKey: AnalyticsEngine.dayString(midpoint, offsetSec: offsetSec)
            )
        }
        let habitualMidsleepSec = SleepStageTotals.habitualMidsleepSec(habitualBlocks, offsetSec: offsetSec)
        let sessionsByDay = Dictionary(grouping: sessions) { session in
            AnalyticsEngine.dayString(session.endTs, offsetSec: offsetSec)
        }

        return days.map { daily in
            guard let daySessions = sessionsByDay[daily.day], daySessions.contains(where: \.userEdited) else {
                return daily
            }
            let editedStages = Dictionary(
                daySessions.filter(\.userEdited).map { ($0.startTs, $0.stagesJSON) },
                uniquingKeysWith: { first, _ in first }
            )
            let onsets = Dictionary(
                daySessions.map { ($0.startTs, $0.effectiveStartTs) },
                uniquingKeysWith: { first, _ in first }
            )
            guard let aggregate = SleepStageTotals.dailyAggregateHonoringEdits(
                detected: daySessions.map { (startTs: $0.startTs, stagesJSON: $0.stagesJSON) },
                edited: editedStages,
                onsetByStart: onsets,
                offsetSec: offsetSec,
                habitualMidsleepSec: habitualMidsleepSec
            ), aggregate.editApplied else {
                return daily
            }
            return daily.takingEditedSleepFields(from: aggregate.sleep)
        }
    }

    /// Fold Mi Band days into the dashboard as the LOWEST-priority source.
    ///
    /// The Mi Fitness import has always landed in the same tables under `xiaomi-band`, but `refresh()`
    /// only ever asked for the strap, its computed sibling, Apple Health and activity files — so a year of
    /// imported history was visible on the Mi Band screen and nowhere else. It was never a separate store;
    /// the dashboard was simply one query short.
    ///
    /// Precedence is strap-wins, field by field:
    ///   • a day the strap covers keeps every value it has, and Mi Band fills only the fields it left nil;
    ///   • a day the strap never saw (anything before the WHOOP) is taken from Mi Band whole.
    ///
    /// This is the same shape as `mergeActivityFileSteps`, expressed through `fillingNilFields` rather
    /// than a hand-written field list, so a field added to `DailyMetric` later cannot be silently dropped.
    ///
    /// What this DOESN'T do, and can't: give those days a Recovery or an Effort. Recovery is scored from
    /// HRV over R-R intervals against a personal baseline, and Effort from a per-second heart-rate series
    /// through the HRR zones — the Mi Fitness export contains neither (it carries daily avg/min/max HR and
    /// no beat-to-beat data at all). So Mi Band days fill in sleep, steps, resting HR and SpO2 and stay
    /// honestly blank on the two scores, rather than being handed a number derived from nothing.
    /// The days whose calories came from a history-fill import (`historyFillSources`), not the strap.
    /// A day whose figures another device owns (`dayOwners`) takes that device's calories when it has them.
    nonisolated static func activeKcalDays(strap: [DailyMetric], merged: [DailyMetric],
                                           imports: [(String, [DailyMetric])] = [],
                                           dayOwners: [String: String] = [:]) -> Set<String> {
        let strapKcalDays = Set(strap.filter { $0.activeKcalEst != nil }.map(\.day))
        let wearableKcalDays = Dictionary(imports.map { ($0.0, Set($0.1.filter { $0.activeKcalEst != nil }.map(\.day))) },
                                          uniquingKeysWith: { first, _ in first })
        return Set(merged.filter { row in
            guard row.activeKcalEst != nil else { return false }
            if let owner = dayOwners[row.day], owner != SourceOrder.strap,
               wearableKcalDays[owner]?.contains(row.day) == true { return true }
            return !strapKcalDays.contains(row.day)
        }.map(\.day))
    }

    nonisolated static func mergeXiaomi(into base: [DailyMetric], _ xiaomi: [DailyMetric]) -> [DailyMetric] {
        guard !xiaomi.isEmpty else { return base }
        // Last-wins on a duplicate day rather than `uniqueKeysWithValues`, which TRAPS if `base` ever
        // carries two rows for one day — same safe convention as the other builders here.
        var byDay = Dictionary(base.map { ($0.day, $0) }, uniquingKeysWith: { _, last in last })
        for row in xiaomi {
            if let existing = byDay[row.day] {
                // The strap wins and the import fills the gaps, but a night's core is never stitched from
                // two devices: when the strap has the night, the import's sleep, HRV, resting
                // HR and skin temperature stay out; when it has none, the import's night comes in whole.
                // SpO₂ and breathing the strap did not record still come from the import.
                byDay[row.day] = existing.hasNight
                    ? existing.fillingNilFields(from: row.withoutNightCore())
                    : existing.fillingNilFields(from: row)
            } else {
                byDay[row.day] = row                                   // a day the strap never saw
            }
        }
        return byDay.values.sorted { $0.day < $1.day }
    }

    /// `sessions` marked as read from `deviceId`, so a night can say which device recorded it.
    nonisolated static func stamped(_ sessions: [CachedSleepSession], deviceId: String) -> [CachedSleepSession] {
        sessions.map {
            CachedSleepSession(startTs: $0.startTs, endTs: $0.endTs, efficiency: $0.efficiency,
                               restingHr: $0.restingHr, avgHrv: $0.avgHrv, stagesJSON: $0.stagesJSON,
                               userEdited: $0.userEdited, startTsAdjusted: $0.startTsAdjusted,
                               stagingSparse: $0.stagingSparse, deviceId: deviceId)
        }
    }

    /// The device a night from another source than the strap is shown under, or nil for the strap's own.
    nonisolated static func nightSourceName(_ deviceId: String) -> String? {
        switch deviceId {
        case fitbitHealthSource: return fitbitHealthName
        case "fitbit-import", "google-health-import": return "Fitbit"
        case "oura-import", "oura-api": return "Oura"
        case "garmin-import": return "Garmin"
        case xiaomiBandSource: return "Mi Band"
        default: return nil
        }
    }

    /// `rows` from another device with their HRV and resting HR brought onto the main device's scale (`strap`
    /// here is whichever device leads), learned from the nights both recorded (`DeviceMatch`). Rows stay as
    /// measured while the two share too few nights.
    nonisolated static func matched(_ rows: [DailyMetric], to strap: [DailyMetric]) -> [DailyMetric] {
        guard !rows.isEmpty, !strap.isEmpty else { return rows }
        func values(_ list: [DailyMetric], _ value: (DailyMetric) -> Double?) -> [String: Double] {
            Dictionary(list.compactMap { row in value(row).map { (row.day, $0) } }, uniquingKeysWith: { _, last in last })
        }
        let hrv = DeviceMatch.fit(main: values(strap, \.avgHrv), other: values(rows, \.avgHrv), kind: .ratio)
        let rhr = DeviceMatch.fit(main: values(strap) { $0.restingHr.map(Double.init) },
                                  other: values(rows) { $0.restingHr.map(Double.init) }, kind: .offset)
        guard hrv != nil || rhr != nil else { return rows }
        return rows.map { row in
            DailyMetric(day: row.day, totalSleepMin: row.totalSleepMin, efficiency: row.efficiency, deepMin: row.deepMin,
                        remMin: row.remMin, lightMin: row.lightMin, disturbances: row.disturbances,
                        restingHr: row.restingHr.map { r in rhr.map { Int($0.apply(Double(r)).rounded()) } ?? r },
                        avgHrv: row.avgHrv.map { h in hrv?.apply(h) ?? h }, recovery: row.recovery, strain: row.strain,
                        exerciseCount: row.exerciseCount, spo2Pct: row.spo2Pct, skinTempDevC: row.skinTempDevC,
                        respRateBpm: row.respRateBpm, steps: row.steps, activeKcalEst: row.activeKcalEst,
                        spo2Red: row.spo2Red, spo2Ir: row.spo2Ir, avgSdnn: row.avgSdnn, skinTempC: row.skinTempC,
                        sleepHrOnly: row.sleepHrOnly)
        }
    }

    /// The local day a night ends on, the day it is shown under.
    nonisolated static func wakeDay(_ s: CachedSleepSession) -> Date {
        Calendar.current.startOfDay(for: Date(timeIntervalSince1970: TimeInterval(s.endTs)))
    }

    /// The device each night is shown from, by wake day: the device Today takes that night from (`known`, the
    /// Nights owners of `measureOwners`, by day key) when it has a night ending that day, else the first in
    /// `order` (Settings › Sources) with one. `strap` is the strap's own nights, `history` each wearable's.
    nonisolated static func nightOwners(strap: [CachedSleepSession], history: [(String, [CachedSleepSession])],
                                        order: [String], known: [String: String] = [:]) -> [Date: String] {
        var days: [String: Set<Date>] = [SourceOrder.strap: Set(strap.map(wakeDay))]
        for (source, sessions) in history { days[source, default: []].formUnion(sessions.map(wakeDay)) }
        var owners: [Date: String] = [:]
        for day in days.values.reduce(into: Set<Date>(), { $0.formUnion($1) }) {
            let today = known[localDayKey(day)].flatMap { days[$0]?.contains(day) == true ? $0 : nil }
            owners[day] = today ?? order.first { days[$0]?.contains(day) == true }
        }
        return owners
    }

    /// The nights shown: each wake day's from the device that owns the night (`nightOwners`), the strap's merged
    /// as before.
    nonisolated static func orderedSleeps(imported: [CachedSleepSession], computed: [CachedSleepSession],
                                          history: [(String, [CachedSleepSession])], order: [String],
                                          known: [String: String] = [:]) -> [CachedSleepSession] {
        let owners = nightOwners(strap: imported + computed, history: history, order: order, known: known)
        func strapOwns(_ s: CachedSleepSession) -> Bool { owners[wakeDay(s)] == SourceOrder.strap }
        let fromWearables = history.flatMap { source, sessions in sessions.filter { owners[wakeDay($0)] == source } }
        return mergeSleep(imported: imported.filter(strapOwns) + fromWearables, computed: computed.filter(strapOwns))
    }

    /// Today's days with each measure from the device the Sources order puts first.
    /// Day figures (steps, energy, Effort) come from the device that owns the day (`dayOwners`, the one worn
    /// longest), and the other devices fill what it lacks. A night's
    /// core and the Charge scored from it come whole from the first device in `nights` that recorded the
    /// night; SpO₂ and breathing from the first in their own orders. Another device's HRV and resting HR are
    /// put on the main night device's scale (`DeviceMatch`), so one line runs across devices.
    nonisolated static func mergeBySourceOrder(strap: [DailyMetric], imports: [(String, [DailyMetric])],
                                               nights: [String], spo2: [String], breathing: [String],
                                               owners known: [SourceOrder.Measure: [String: String]]? = nil,
                                               dayOwners: [String: String] = [:]) -> [DailyMetric] {
        let owners = known ?? measureOwners(strap: strap, imports: imports, nights: nights, spo2: spo2, breathing: breathing)
        let groups = [(SourceOrder.strap, strap)] + imports
        let main = nights.first { group in
            groups.first { $0.0 == group }?.1.contains { $0.avgHrv != nil } == true
        } ?? SourceOrder.strap
        let mainRows = groups.first { $0.0 == main }?.1 ?? []
        let matchedGroups = groups.map { ($0.0, $0.0 == main ? $0.1 : matched($0.1, to: mainRows)) }
        let byGroup = Dictionary(matchedGroups.map { group in
            (group.0, Dictionary(group.1.map { ($0.day, $0) }, uniquingKeysWith: { _, last in last }))
        }, uniquingKeysWith: { first, _ in first })
        let filled = matchedGroups.dropFirst().reduce(matchedGroups[0].1) { mergeXiaomi(into: $0, $1.1) }
        return filled.map { row in
            var out = row
            if let owner = owners[.nights]?[row.day], let night = byGroup[owner]?[row.day] {
                out = out.takingNightCore(from: night)
            }
            if let owner = dayOwners[row.day], let day = byGroup[owner]?[row.day] {
                out = out.takingDayFigures(from: day)
            }
            func value(_ measure: SourceOrder.Measure, _ read: (DailyMetric) -> Double?) -> Double? {
                owners[measure]?[row.day].flatMap { byGroup[$0]?[row.day] }.flatMap(read)
            }
            return out.with(spo2Pct: value(.spo2, \.spo2Pct), respRateBpm: value(.breathing, \.respRateBpm))
        }
    }

    /// For each measure in the Sources order, the device each day's value comes from: the first in that measure's
    /// order whose row holds it (a night for Nights, a reading for SpO₂ and breathing). `strap` is the strap's rows,
    /// `imports` each wearable's. A day no device recorded has no owner. A partial night (under
    /// `SourceOrder.completeNightShare` of the longest night recorded that day) counts only when no complete night
    /// holds the measure, so a strap that died at 3 am passes the night to the next device.
    nonisolated static func measureOwners(strap: [DailyMetric], imports: [(String, [DailyMetric])],
                                          nights: [String], spo2: [String], breathing: [String])
        -> [SourceOrder.Measure: [String: String]] {
        let groups = [(SourceOrder.strap, strap)] + imports
        let byGroup = Dictionary(groups.map { group in
            (group.0, Dictionary(group.1.map { ($0.day, $0) }, uniquingKeysWith: { _, last in last }))
        }, uniquingKeysWith: { first, _ in first })
        let days = Set(groups.flatMap { $0.1.map(\.day) })
        var longest: [String: Double] = [:]
        for (_, rows) in groups {
            for row in rows { if let asleep = row.totalSleepMin { longest[row.day] = max(longest[row.day] ?? 0, asleep) } }
        }
        func partial(_ group: String, _ day: String) -> Bool {
            guard let asleep = byGroup[group]?[day]?.totalSleepMin, asleep > 0, let most = longest[day] else { return false }
            return asleep < most * SourceOrder.completeNightShare
        }
        func owners(_ order: [String], _ holds: (DailyMetric) -> Bool) -> [String: String] {
            var out: [String: String] = [:]
            for day in days {
                let recorded = order.filter { byGroup[$0]?[day].map(holds) == true }
                if let group = recorded.first(where: { !partial($0, day) }) ?? recorded.first { out[day] = group }
            }
            return out
        }
        return [.nights: owners(nights) { $0.hasNight },
                .spo2: owners(spo2) { $0.spo2Pct != nil },
                .breathing: owners(breathing) { $0.respRateBpm != nil }]
    }

    /// Whether a row holds any day figure: steps, calories or Effort.
    nonisolated static func hasDayFigures(_ row: DailyMetric) -> Bool {
        (row.steps ?? 0) > 0 || row.activeKcalEst != nil || row.strain != nil
    }

    /// A later device in the order takes the day only when worn at least this much longer (seconds), so a day
    /// worn on both devices does not move between them.
    nonisolated static let dayWornMarginS = 3_600.0

    /// The device each day's steps, calories and Effort come from. Of the devices whose row holds a day figure, the
    /// first in `order` (Settings › Sources)
    /// keeps the day unless a later one was worn at least `dayWornMarginS` longer that calendar day. `worn` is each
    /// device's worn seconds by day (`DayEnergy.dayWornSecondsKey`); a device without one for the day is never
    /// passed over and never passes another.
    nonisolated static func dayOwners(strap: [DailyMetric], imports: [(String, [DailyMetric])], order: [String],
                                      worn: [String: [String: Double]]) -> [String: String] {
        let groups = [(SourceOrder.strap, strap)] + imports
        let byGroup = Dictionary(groups.map { group in
            (group.0, Dictionary(group.1.map { ($0.day, $0) }, uniquingKeysWith: { _, last in last }))
        }, uniquingKeysWith: { first, _ in first })
        var out: [String: String] = [:]
        for day in Set(groups.flatMap { $0.1.map(\.day) }) {
            let recorded = order.filter { byGroup[$0]?[day].map(hasDayFigures) == true }
            guard var owner = recorded.first else { continue }
            for group in recorded.dropFirst() {
                if let leader = worn[owner]?[day], let other = worn[group]?[day], other >= leader + dayWornMarginS {
                    owner = group
                }
            }
            out[day] = owner
        }
        return out
    }

    /// The series keys of the day figures, which follow `dayOwners`.
    nonisolated static let dayFigureKeys: Set<String> = ["steps", "steps_est", "strain", "active_kcal", "energy_kcal"]

    /// The days on which another device, not the strap, supplies `key`'s measure (Settings › Sources). The strap's
    /// own stored series must not cover those days, or a night from the Fitbit would show the strap's Rest.
    nonisolated static func daysOwnedElsewhere(key: String, owners: [SourceOrder.Measure: [String: String]]) -> Set<String> {
        guard let measure = SourceOrder.measure(forKey: key) else { return [] }
        return Set((owners[measure] ?? [:]).filter { $0.value != SourceOrder.strap }.keys)
    }

    /// The weight shown across all three Today screens: a real Apple Health reading wins (today's/most-
    /// recent daily row `> 10 kg` — guards against a stray 0/garbage sample), else the newest point in a
    /// widened "weight"/apple-health series (weight is logged sparsely; a reading from weeks ago is still
    /// real data, unlike a fabricated number), else the user's self-reported profile weight. Never nil —
    /// the profile field always has SOME value — so callers never need their own "—" case for weight.
    /// `isFromProfile` lets a caller show an honest "from profile" caption on the fallback tier, mirroring
    /// classic Today's original `weightTile`. Pure/nonisolated: any Today screen can call it synchronously
    /// once it has already fetched its own inputs, without re-deriving the three-tier fallback itself.
    nonisolated static func resolveWeightKg(latestAppleWeightKg: Double?, seriesFallbackKg: Double?,
                                            profileWeightKg: Double) -> (kg: Double, isFromProfile: Bool) {
        if let kg = latestAppleWeightKg, kg > 10 { return (kg, false) }
        if let kg = seriesFallbackKg, kg > 10 { return (kg, false) }
        return (profileWeightKg, true)
    }

    nonisolated static let whoopSource = "my-whoop"
    /// The device id Mi Band imports are banked under, kept beside `whoopSource` so a source comparison
    /// never hard-codes the string.
    nonisolated static let xiaomiBandSource = "xiaomi-band"
    nonisolated static let appleHealthSource = "apple-health"
    nonisolated static let healthConnectSource = "health-connect"
    nonisolated static let activityFileSource = "activity-file"

    /// Imported wearable-export sources whose DAILY aggregates (HRV / resting HR / sleep) can be scored
    /// for a NOOP Charge/Rest on an import-only day, exactly like a live day (#823). These carry no raw HR
    /// stream, so the source-only fold in IntelligenceEngine scores them from the daily aggregate vs the
    /// person's own baseline. Matches `WearableBrand.sourceId` plus Health Connect (Android imports HC's
    /// daily metrics under the strap source, but a sideloaded/standalone HC source id is covered too).
    nonisolated static let wearableImportSources = ["oura-import", "fitbit-import", "garmin-import", "google-health-import", "samsung-import", "withings-import", "zepp-import", xiaomiBandSource, "oura-api", healthConnectSource, fitbitHealthSource]

    /// The wearable devices Aura scores, each as its sources, best first (`deviceDays`). Every source but a
    /// Fitbit's is its own device.
    nonisolated static var wearableDevices: [[String]] {
        [fitbitSources] + wearableImportSources.filter { !fitbitSources.contains($0) }.map { [$0] }
    }

    /// A Fitbit's sources, best first: the Google Health API or Apple Health read (`fitbitHealthSource`), a Google
    /// Health export, a Fitbit export. One device whatever carried its days (one Fitbit, one
    /// baseline, one Fitbit on the Sources page, `SourceOrder.fitbit`).
    nonisolated static let fitbitSources = [fitbitHealthSource, "google-health-import", "fitbit-import"]

    /// A Fitbit's data as the Google Health app writes it to Apple Health (`HealthKitBridge`): its nights,
    /// resting HR, SpO₂, breathing, steps and active energy, kept apart from "Apple Health" so they are
    /// named as the Fitbit's and never counted twice.
    nonisolated static let fitbitHealthSource = "fitbit-health"
    /// The Fitbit model last seen on those samples ("Fitbit Air"), for naming the source.
    nonisolated static let fitbitModelKey = "noop.health.fitbitModel"
    /// The name a Fitbit-through-Health value is shown under.
    nonisolated static var fitbitHealthName: String {
        UserDefaults.standard.string(forKey: fitbitModelKey).flatMap { $0.isEmpty ? nil : $0 } ?? "Fitbit"
    }

    /// Imports that fill what the strap never saw, best first. A source earlier in the list keeps a day or
    /// night; a later one fills only what is still empty, so several exports never double-count. A Fitbit's
    /// sources come first, its live read before its exports (`fitbitSources`); the exports fill what the read
    /// lacks, such as the HRV and skin temperature Apple Health does not carry (`deviceDays`).
    nonisolated static let historyFillSources = fitbitSources + ["oura-import", "garmin-import",
                                                                 "oura-api", "health-connect", "samsung-import", "withings-import",
                                                                 "zepp-import", xiaomiBandSource]

    /// `yyyy-MM-dd` in the device's local zone, matching how `DailyMetric.day` is stored.
    // `nonisolated` so pure callers off the main actor (e.g. the extracted `SleepModel.build`) can key a
    // day the SAME way `DailyMetric.day` is stored. Pure date→string; no actor state is touched.
    private nonisolated static let dayKeyFormatter: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_US_POSIX"); return f
    }()
    nonisolated static func localDayKey(_ date: Date) -> String { dayKeyFormatter.string(from: date) }
    /// Local midnight of a "yyyy-MM-dd" day key.
    nonisolated static func dayKeyDate(_ key: String) -> Date? { dayKeyFormatter.date(from: key) }

    /// The hour the LOGICAL day rolls (04:00 local). Between midnight and this hour, "Today" stays put.
    nonisolated static let logicalDayRolloverHour = 4

    /// The LOGICAL local day for `now` , the calendar date of `now - rolloverHour hours`. Rolls at
    /// 04:00 local rather than midnight, so the small hours after midnight still resolve to the prior
    /// calendar date's row instead of an empty new-calendar-day row (#144). Pure + injectable so the
    /// boundary is testable (23:59 → same day, 01:00 → previous day, 04:01 → new day). Presentation-only:
    /// used solely to pick which stored row is Today and to anchor the Today HR-trend window start; stored
    /// row keys are never rewritten.
    static func logicalDay(_ now: Date, rolloverHour: Int = logicalDayRolloverHour) -> Date {
        now.addingTimeInterval(-Double(rolloverHour) * 3_600)
    }

    /// `yyyy-MM-dd` key for the logical day of `now` (see `logicalDay`).
    static func logicalDayKey(_ now: Date, rolloverHour: Int = logicalDayRolloverHour) -> String {
        localDayKey(logicalDay(now, rolloverHour: rolloverHour))
    }

    /// Start of the logical day (its real calendar midnight) for `now`, in `calendar`'s zone , the anchor
    /// for the Today HR-trend window so it spans from the logical day's 00:00 rather than restarting at the
    /// new calendar midnight while we're still showing yesterday's logical day in the small hours (#144).
    static func logicalDayStart(_ now: Date, calendar: Calendar = .current,
                                rolloverHour: Int = logicalDayRolloverHour) -> Date {
        calendar.startOfDay(for: logicalDay(now, rolloverHour: rolloverHour))
    }

    /// In-flight open, so concurrent first-callers share ONE open instead of each opening their own.
    @ObservationIgnored private var storeOpenTask: Task<WhoopStore?, Never>?

    private func ensureStore() async -> WhoopStore? {
        if let store { return store }
        // SINGLE-FLIGHT (measured 2026-07-01 on a 5M-row DB): several screens ask for the store at once
        // on launch (RootView refresh, AppModel init, exploreSeries). ensureStore is async and `store`
        // is not set until after the `await WhoopStore(path:)` below, so without this guard every caller
        // races past the `if let store` check while the others are awaiting the open, and they ALL open a
        // fresh connection and re-run quarantineIncompatibleDatabase (a thundering herd of DB opens on a
        // large library at the worst moment). Cache the in-flight open Task so concurrent callers join it.
        if let storeOpenTask { return await storeOpenTask.value }
        let task = Task { [deviceId] () -> WhoopStore? in
            // Don't swallow the open failure with `try?` (#222): an import-time open failure (e.g. the iOS
            // data-protected store while the device is locked) was previously invisible, surfacing only as
            // a generic "Couldn't open the local store." Log the real error so the cause is diagnosable.
            let path: String
            do {
                path = try StorePaths.defaultDatabasePath()
            } catch {
                NSLog("WhoopStore: ensureStore FAILED resolving DB path: \(error)")
                return nil
            }
            let s: WhoopStore
            do {
                s = try await WhoopStore(path: path)
            } catch {
                let ns = error as NSError
                NSLog("WhoopStore: ensureStore FAILED opening store: \(ns.domain) code=\(ns.code): \(ns.localizedDescription)")
                return nil
            }
            try? await s.upsertDevice(id: deviceId, mac: nil, name: "WHOOP")
            return s
        }
        storeOpenTask = task
        let opened = await task.value
        if let opened { store = opened }
        storeOpenTask = nil
        NoopAutoScroll.launchMark("store-open-done")
        return opened
    }

    /// Expose the shared store handle (used by the importer to persist mapped rows).
    func storeHandle() async -> WhoopStore? { await ensureStore() }

    /// CAPTURE-D (#797): the on-device DATA VOLUME read FRESH from the STORE (never the `@Published`
    /// dashboard caches), for the Display & Performance test mode's `dataVolume` line. dbRows is the raw
    /// decoded-stream footprint; importedDays is the count of imported daily-metric rows under the active
    /// strap id (the #799 import surface, the SAME `deviceId` rows `importedDays` is derived from);
    /// workouts is the recorded/detected workout-row count. Resolves the active strap id from `deviceId`
    /// (already re-pointed to the registry's activeDeviceId, #814) so it reads the right source, not the
    /// hardcoded legacy id. Returns nil when the store can't be opened. Pure store reads; no merge, no
    /// scoring, no @Published mutation, so calling it never perturbs the screens it is measuring.
    func dataVolumeSnapshot() async -> DataVolume? {
        guard let store = await ensureStore() else { return nil }
        let dbRows = (try? await store.storageStats().decodedRows) ?? 0
        // Imported daily-metric rows live under the UNION of the active strap + the canonical "my-whoop"
        // (computed scores are merged UNDER them from the computed siblings). A wide day range covers the
        // full local-history span an import can carry. Union-deduped per day so a re-add's history still counts.
        let imported = await unionDailyMetrics(store: store, from: "0000-01-01", to: "9999-12-31")
        // Whole recordable epoch in unix seconds [0, ~2^31) so every recorded workout row is counted.
        var workouts: [WorkoutRow] = []
        for id in importedReadIds { workouts += (try? await store.workouts(deviceId: id, from: 0, to: 4_102_444_800, limit: 1_000_000)) ?? [] }
        workouts = Self.dedupWorkoutsByNaturalKey(workouts)
        // lastRenderRows = the size of the merged DAILY set the dashboard list/charts actually render: the
        // union of distinct days across the three daily sources (imported strap + on-device computed + Apple)
        // over the full local-history window. This is the read-set whose size drives the post-import list/
        // chart lag (#797) - so the trace pairs frame stats with "how many rows it was rendering over".
        let computed = await unionComputedDailyMetrics(store: store, from: "0000-01-01", to: "9999-12-31")
        let apple = (try? await store.dailyMetrics(deviceId: Self.appleHealthSource, from: "0000-01-01", to: "9999-12-31")) ?? []
        var renderDays = Set<String>()
        for m in imported { renderDays.insert(m.day) }
        for m in computed { renderDays.insert(m.day) }
        for m in apple { renderDays.insert(m.day) }
        return DataVolume(dbRows: dbRows, importedDays: imported.count,
                          workouts: workouts.count, lastRenderRows: renderDays.count)
    }

    /// Checkpoint the WAL into the main DB file if the store is already open, so a file-level
    /// backup captures everything. No-op (returns false) if no handle exists yet , the caller
    /// then copies the on-disk files as-is, which still includes the -wal sidecar.
    func checkpointForBackup() async -> Bool {
        guard let store else { return false }
        do { try await store.checkpointWAL(); return true } catch { return false }
    }

    /// One refresh's fully-merged dashboard caches, computed OFF the main actor (FIX 3) and applied to the
    /// `@Published` props in a single main-actor batch. Every member is an `Equatable` value type. NOT
    /// marked `Sendable` (its `DailyMetric`/`CachedSleepSession` members aren't formally `Sendable`); it
    /// crosses the `Task.detached` boundary the same way the engine's `DayResult` already does under this
    /// project's `minimal` strict-concurrency setting (SWIFT_STRICT_CONCURRENCY: minimal, Swift 5 mode).
    struct MergedCaches: Equatable {
        var importedSleep: [String: ImportedSleepFigures]
        var days: [DailyMetric]
        var measureOwners: [SourceOrder.Measure: [String: String]]
        var dayOwners: [String: String]
        var heldStepDays: [String: Double]
        var stepGapDays: [String: Int]
        var activeKcalDays: Set<String>
        var strapWornSecondsByDay: [String: Double]
        var chargeBaselines: ChargeBaselines.Resolved
        var sleeps: [CachedSleepSession]
        var vitalRows: [SourcedDailyMetric]

        /// These caches, read over the recent past, laid over `old`, which reaches further back: days from `day`
        /// on and nights that start from `ts` on are these, everything before them is `old`'s. The baselines are
        /// these: they describe today.
        nonisolated func laid(over old: MergedCaches, fromDay day: String, fromTs ts: Int) -> MergedCaches {
            func byDay<V>(_ recent: [String: V], _ old: [String: V]) -> [String: V] {
                old.filter { $0.key < day }.merging(recent.filter { $0.key >= day }) { _, recent in recent }
            }
            var out = self
            out.days = old.days.filter { $0.day < day } + days.filter { $0.day >= day }
            out.sleeps = old.sleeps.filter { $0.startTs < ts } + sleeps.filter { $0.startTs >= ts }
            out.vitalRows = old.vitalRows.filter { $0.metric.day < day } + vitalRows.filter { $0.metric.day >= day }
            out.importedSleep = byDay(importedSleep, old.importedSleep)
            out.dayOwners = byDay(dayOwners, old.dayOwners)
            out.heldStepDays = byDay(heldStepDays, old.heldStepDays)
            out.stepGapDays = byDay(stepGapDays, old.stepGapDays)
            out.strapWornSecondsByDay = byDay(strapWornSecondsByDay, old.strapWornSecondsByDay)
            out.activeKcalDays = old.activeKcalDays.filter { $0 < day }.union(activeKcalDays.filter { $0 >= day })
            out.measureOwners = [:]
            for measure in Set(old.measureOwners.keys).union(measureOwners.keys) {
                out.measureOwners[measure] = byDay(measureOwners[measure] ?? [:], old.measureOwners[measure] ?? [:])
            }
            return out
        }
    }

    /// Reload the dashboard caches over the last `nDays`, merging imported history with the
    /// on-device computed scores so a strap-only user still gets a populated dashboard.
    ///
    /// FIX 3: a fresh-import / first-launch analyze tail fires `refresh()` many times in quick succession.
    /// Two costs made each one expensive: (1) the `mergeDaily`/`mergeSleep`/`sourceRows` O(n log n) sorts
    /// ran on the MAIN actor over thousands of rows, and (2) `refreshSeq` bumped UNCONDITIONALLY, so every
    /// bump re-fired `TodayView.loadAll()` (~28 sequential reads + 28 @State writes) even when nothing
    /// changed. Now the sorts run in a detached task and the merged result is DIFFED against the current
    /// caches , when nothing changed we skip BOTH the re-publish and the `refreshSeq` bump, so the redundant
    /// tail refreshes don't each detonate a full Today reload. The "one consistent publish per refresh"
    /// guarantee is kept: on a real change every prop + the seq are assigned in ONE main-actor batch.
    /// Monotonic ordering token (#review): refresh() now suspends on an off-actor merge between the store
    /// reads and the publish, so two overlapping refresh() calls (e.g. a 120-day backfill refresh and the
    /// 4000-day analyze-tail refresh) could resume + publish OUT OF ORDER, an older stale merge clobbering a
    /// newer one. Each call captures the token at entry and only publishes if it is still the latest. Not
    /// @Published (pure ordering, never drives the UI); race-free since Repository is @MainActor.
    @ObservationIgnored private var refreshGen = 0
    /// The longest window asked for and not yet answered. A newer refresh makes an older one drop its result, so
    /// the newer one reads at least as far back: a short refresh after a sync cannot cost the full history.
    @ObservationIgnored private var owedDays = 0
    /// How far back the caches reach, in days. A refresh over fewer days replaces only its own window
    /// (`MergedCaches.laid(over:)`). It used to replace everything: after every sync the app held 120 days until
    /// the score pass read all history again, each page reloaded twice, and the unchanged check below compared
    /// 120 days with 4,000 and never held (found 9 Dec 2026).
    @ObservationIgnored private var coveredDays = 0
    /// A short refresh takes over this many days inside its window, so a night or a day at the window's edge,
    /// read without what lies just before it, is never the one shown.
    nonisolated static let laidMarginDays = 3

    /// #833/v7.7.2 (Apple Health per-source freeze): macOS cold-mounts the NavigationSplitView detail on every
    /// sidebar switch (RootView keys it with `.id`), tearing down AppleHealthView's `@State` so its `load()`
    /// re-read the whole apple-health history off the @MainActor every visit. The exact twin of the Insights
    /// trio above: these live HERE on the long-lived Repository so they SURVIVE the re-mount. `-1` / "" = never
    /// loaded this launch, so the first load always runs. Not @Published (pure load-bookkeeping, never drives
    /// the UI).
    @ObservationIgnored var appleHealthLoadedSeq = -1
    /// #833/v7.7.2: the dayKey Apple Health last loaded for, paired with `appleHealthLoadedSeq`; a day rollover
    /// re-loads even at an unchanged seq. Not @Published.
    @ObservationIgnored var appleHealthLoadedDayKey = ""
    /// #833/v7.7.2: the snapshot AppleHealthView.load() last built, so a same-seq re-mount RESTORES it
    /// in-memory (no store queries) instead of re-running the heavy load. Not @Published.
    @ObservationIgnored var appleHealthCache: AppleHealthLoadCache?


    #if DEBUG
    /// v7.7.2 regression guard: DEBUG-only tally of how many times each cached heavy load actually ran its
    /// store reads (keyed "appleHealth" / "xiaomi" / "todayDayScoped"). A same-state re-mount that restores
    /// from cache must NOT increment this, so a test can assert the cold-mount short-circuit holds.
    /// DEBUG-only, never shipped.
    @ObservationIgnored var loadFireCounts: [String: Int] = [:]
    #endif

    /// The window a refresh after a recent change reads; the history read before stays laid under it. One day
    /// over the 120 that save the recent caches to disk, which stay the post-sync refresh's alone.
    nonisolated static let recentDays = 121

    /// Refresh after a change to data from `date` on. Reads only the recent window when `date` lies inside it
    /// and the whole history was read before (the window is laid over it, as after a sync); else everything,
    /// as `refresh()` does.
    func refresh(changedSince date: Date) async {
        let edge = Date().addingTimeInterval(-Double(Self.recentDays - Self.laidMarginDays - 1) * 86_400)
        await refresh(days: date >= edge && coveredDays >= 4000 ? Self.recentDays : 4000)
    }

    /// The locked strap refused its history (`BLEManager.onHistoryRefused`): marks today with the strap's own count
    /// so far. Writes and refreshes only when that count moved.
    func markHeldSteps(now: Date = Date()) async {
        guard let store = await ensureStore() else { return }
        let day = NoopCycleDay.day(for: now), id = deviceId + "-noop"
        let count = Double(((try? await store.dailyMetrics(deviceId: id, from: day, to: day)) ?? []).first?.steps ?? 0)
        let marked = (try? await store.metricSeries(deviceId: id, key: HeldSteps.key, from: day, to: day))?.first?.value
        guard marked != count,
              (try? await store.upsertMetricSeries([MetricPoint(day: day, key: HeldSteps.key, value: count)], deviceId: id)) != nil
        else { return }
        await refresh(changedSince: now)
    }

    func refresh(days requested: Int = 4000) async {
        guard let store = await ensureStore() else { return }
        refreshGen &+= 1
        let myGen = refreshGen
        let nDays = max(requested, owedDays)
        owedDays = nDays
        let now = Date()
        let fromDay = Self.dayString(now.addingTimeInterval(-Double(nDays) * 86_400))
        let toDay = Self.dayString(now.addingTimeInterval(86_400))
        let nowTs = Int(now.timeIntervalSince1970)
        let lo = nowTs - nDays * 86_400, hi = nowTs + 86_400

        // Which device each night, SpO₂ and breathing come from (Settings › Sources), read here on the main actor.
        let stepsSource = StepsSource.current
        let dayOrder = SourceOrder.global
        let dayByWear = SourceOrder.dayFigures == .wornLongest
        let nightOrder = SourceOrder.order(for: .nights)
        let spo2Order = SourceOrder.order(for: .spo2)
        let breathingOrder = SourceOrder.order(for: .breathing)
        let importedIds = importedReadIds
        let computedIds = computedReadIds
        let rawIds = rawPhysiologyReadIds(store: store)
        let rawComputedIds = rawComputedReadIds(store: store)

        // Every read off the main actor: the daily rows and series beside the sleep rows (kept for the pages'
        // full-history list when this is a full refresh).
        async let rowsRead = Self.readRefreshRows(store: store, importedIds: importedIds, computedIds: computedIds,
                                                  gapStraps: stepsSource == .automatic ? rawIds : [],
                                                  fromDay: fromDay, toDay: toDay)
        let sleepReads = Self.sleepReads(rawIds: rawIds, rawComputedIds: rawComputedIds)
        let nights = await sleepRows(store: store, reads: sleepReads, from: lo, to: hi, keep: nDays >= 4000)
        let rows = await rowsRead
        NoopAutoScroll.launchMark("refresh-reads-done")
        // UNION the active strap (live raw, #814) with the canonical "my-whoop" import so a re-added strap's
        // live data AND the canonical history both surface, deduped per day (active strap wins). Collapses to
        // a single id on a single-device install (byte-identical to before).
        let imported = rows.imported
        let computed = rows.computed
        let apple = rows.apple
        let activityFile = rows.activityFile
        let historyDays = rows.historyDays
        let impSleep = Self.dedupBlocks(rawIds.flatMap { nights[SleepRead(id: $0, limit: 4000)] ?? [] })
        let compSleep = Self.dedupBlocks(rawComputedIds.flatMap { nights[SleepRead(id: $0, limit: 4000)] ?? [] })
        let historySleep = Self.historyFillSources.map {
            Self.stamped(nights[SleepRead(id: $0, limit: 20_000)] ?? [], deviceId: $0)
        }

        // #2525: the Charge baselines' inputs, read on the main actor before detaching: today's local day
        // (the baseline today's Charge is scored against reads the nights before it) and the two
        // recalibration epochs the engine reads from the same UserDefaults keys.
        let chargeScoredDay = AnalyticsEngine.dayString(nowTs, offsetSec: TimeZone.current.secondsFromGMT(for: now))
        let hrvEpoch = Baselines.hrvBaselineEpoch()
        let recoveryEpoch = Baselines.recoveryBaselineEpoch()

        let series = rows.series
        func importedSeries(_ key: String) -> [MetricPoint] {
            Self.firstListWinsByDay(importedIds.map { series[$0]?[key] ?? [] })
        }
        // Export-verbatim sleep figures (long-format metricSeries rows from WhoopImporter).
        // SleepView prefers these per day over its APPROXIMATE recomputations.
        let perf = importedSeries("sleep_performance")
        let cons = importedSeries("sleep_consistency")
        let need = importedSeries("sleep_need_min")
        let debt = importedSeries("sleep_debt_min")
        // The strap's worn seconds behind each computed day's calorie total (written beside it by the engine).
        var worn: [String: Double] = [:]
        for id in computedReadIds {
            for p in series[id]?[DayEnergy.wornSecondsKey] ?? [] where worn[p.day] == nil {
                worn[p.day] = p.value
            }
        }

        // Each device's worn seconds by calendar day, which decide whose day figures a day shows (`dayOwners`).
        var dayWorn: [String: [String: Double]] = [:]
        for id in computedReadIds + Self.historyFillSources {
            let group = Self.deviceGroup(id)
            for p in series[id]?[DayEnergy.dayWornSecondsKey] ?? [] where dayWorn[group]?[p.day] == nil {
                dayWorn[group, default: [:]][p.day] = p.value
            }
        }

        var heldSteps: [String: Double] = [:]
        for id in computedReadIds {
            for p in series[id]?[HeldSteps.key] ?? [] where heldSteps[p.day] == nil { heldSteps[p.day] = p.value }
        }

        // Merge + sort OFF the main actor (FIX 3): the figures build, the two O(n log n) daily/sleep merges,
        // and the source-row sort are all pure over the rows just read, so they run in
        // a detached task and the main actor stays free for SwiftUI during a deep-history refresh.
        // Someone is looking at a blank screen until the first one lands.
        let merged: MergedCaches = await Task.detached(priority: loaded ? .utility : .userInitiated) {
            var fig: [String: ImportedSleepFigures] = [:]
            for p in perf { fig[p.day, default: ImportedSleepFigures()].performancePct = p.value }
            for p in cons { fig[p.day, default: ImportedSleepFigures()].consistencyPct = p.value }
            for p in need { fig[p.day, default: ImportedSleepFigures()].needMin = p.value }
            for p in debt { fig[p.day, default: ImportedSleepFigures()].debtMin = p.value }
            // H5 (#509): a night the user hand-edited (userEdited) must keep its corrected sleep figures even
            // when a WHOOP/Apple import also covers that day. The computed ("-noop") session carries the edit,
            // and IntelligenceEngine re-keys the computed DAILY row from it; collect those edited days so the
            // merge lets the computed row's SLEEP fields win there (imports still win on every un-edited day).
            let editedDays = Self.userEditedDays(compSleep)
            let strapDays = Self.mergeActivityFileSteps(
                into: Self.mergeDaily(imported: imported, computed: computed, userEditedDays: editedDays),
                activityFile)
            // Another device's HRV and resting HR are shown on the strap's scale, so a night
            // from the Fitbit reads like one from the strap on Today and in every sheet.
            let wearableDays = Self.wearableDeviceDays(Array(zip(Self.historyFillSources, historyDays)))
            let owners = Self.measureOwners(strap: strapDays, imports: wearableDays,
                                            nights: nightOrder, spo2: spo2Order, breathing: breathingOrder)
            // Without worn times the order alone decides (Settings › Sources › Your day).
            let dayOwners = Self.dayOwners(strap: strapDays, imports: wearableDays, order: dayOrder,
                                           worn: dayByWear ? dayWorn : [:])
            let held = heldSteps.filter { (dayOwners[$0.key] ?? SourceOrder.strap) == SourceOrder.strap }
            // Only on a count Aura made from the strap's own readings: an imported total holds hours Aura never read.
            let counted = Set(computed.filter { ($0.steps ?? 0) > 0 }.map(\.day))
                .subtracting((imported + activityFile).filter { ($0.steps ?? 0) > 0 }.map(\.day))
            let gaps = Self.stepGaps(rows.phoneGapHours).filter {
                counted.contains($0.key) && held[$0.key] == nil
                    && (dayOwners[$0.key] ?? SourceOrder.strap) == SourceOrder.strap
            }
            let mergedDays = StepsSource.apply(stepsSource, to: Self.mergeBySourceOrder(
                strap: strapDays, imports: wearableDays,
                nights: nightOrder, spo2: spo2Order, breathing: breathingOrder, owners: owners,
                dayOwners: dayOwners), phone: apple, held: held, gaps: gaps)
            return MergedCaches(
                importedSleep: fig,
                days: mergedDays,
                measureOwners: owners,
                dayOwners: dayOwners,
                heldStepDays: held,
                stepGapDays: gaps,
                activeKcalDays: Self.activeKcalDays(strap: strapDays, merged: mergedDays, imports: wearableDays,
                                                    dayOwners: dayOwners),
                strapWornSecondsByDay: worn,
                // From the two buckets BEFORE `mergeDaily` blends them: the rule needs to know which nights
                // are imported and which are the wearer's own.
                chargeBaselines: ChargeBaselines.resolve(imported: imported, own: computed,
                                                         scoredDay: chargeScoredDay,
                                                         hrvEpoch: hrvEpoch, recoveryEpoch: recoveryEpoch),
                sleeps: Self.orderedSleeps(imported: impSleep, computed: compSleep,
                                           history: Self.wearableDeviceSleeps(Array(zip(Self.historyFillSources, historySleep))),
                                           order: nightOrder,
                                           known: owners[.nights] ?? [:]),
                vitalRows: Self.sourceRows(imported: imported, computed: computed, apple: apple))
        }.value
        NoopAutoScroll.launchMark("refresh-merged")

        // Generation guard (#review): if a newer refresh() started while this one merged off-actor, drop
        // this now-stale result so it can't clobber the newer caches or re-fire loadAll out of order.
        guard myGen == refreshGen else { return }

        // DIFF before publishing (FIX 3): if this refresh produced byte-identical caches AND we've already
        // loaded once, skip the re-publish and the `refreshSeq` bump entirely , assigning an equal value to
        // an @Published prop still fires objectWillChange, so the skip must cover the assignments too. This
        // is what stops the analyze-tail's burst of refresh() calls each re-firing TodayView.loadAll().
        owedDays = 0
        var recent = merged
        recent.sleeps = Self.shownSleeps(merged.sleeps)
        // Nil until the first read from the store: the caches saved at the last close hold no baselines.
        let held = chargeBaselines.map {
            MergedCaches(importedSleep: importedSleep, days: days, measureOwners: measureOwnersByDay,
                         dayOwners: dayOwnersByDay, heldStepDays: heldStepDays, stepGapDays: stepGapDays,
                         activeKcalDays: activeKcalDays,
                         strapWornSecondsByDay: strapWornSecondsByDay, chargeBaselines: $0,
                         sleeps: sleeps, vitalRows: vitalRows)
        }
        let margin = Self.laidMarginDays
        var shown = recent
        if coveredDays > nDays, let held {
            shown = recent.laid(over: held, fromDay: Self.dayString(now.addingTimeInterval(-Double(nDays - margin) * 86_400)),
                                fromTs: lo + margin * 86_400)
        }
        coveredDays = max(coveredDays, nDays)
        guard !(loaded && shown == held) else { return }
        if nDays <= 120 {
            saveCaches(SavedCaches(days: recent.days, sleeps: recent.sleeps, importedSleep: recent.importedSleep))
        }

        // One consistent publish per refresh: assign every cache that moved, flip `loaded`, then bump
        // `refreshSeq` so the intraday-updating views reload exactly once for this real change. An equal
        // assignment still runs the property's `didSet` (the publishers, the sleeps' refile) and can tell every
        // observer, so the caches that did not move are left alone. `days` is the exception: it is assigned on
        // every publish, because `AppModel`'s `daysPublisher` sinks re-run the illness, Effort-target and
        // notice checks, and those read the clock, not only the rows.
        if shown.importedSleep != importedSleep { self.importedSleep = shown.importedSleep }
        self.measureOwnersByDay = shown.measureOwners
        self.dayOwnersByDay = shown.dayOwners
        self.heldStepDays = shown.heldStepDays
        self.stepGapDays = shown.stepGapDays
        self.days = shown.days
        if shown.activeKcalDays != activeKcalDays { self.activeKcalDays = shown.activeKcalDays }
        if shown.strapWornSecondsByDay != strapWornSecondsByDay { self.strapWornSecondsByDay = shown.strapWornSecondsByDay }
        if shown.chargeBaselines != chargeBaselines { self.chargeBaselines = shown.chargeBaselines }
        if shown.sleeps != sleeps { self.sleeps = shown.sleeps }
        if shown.vitalRows != vitalRows { self.vitalRows = shown.vitalRows }
        if !loaded { self.loaded = true }
        // Drop the Explorer's cross-catalog memo rather than leaving it to be evicted lazily by a key
        // mismatch: its key is about to go stale, and lazy eviction only frees the memory when the NEXT
        // scan replaces it — so a user who opens Explore once and never returns keeps a whole catalog of
        // series resident for the rest of the session. The key check stays; it still guards what this
        // line cannot, an active-strap re-point with no refresh behind it.
        //
        // BEFORE the bump, with the other caches, per this block's own ordering. Nothing can currently
        // observe the gap — the assignments are synchronous on the main actor and a @Published bump only
        // schedules SwiftUI work — but "clear every cache, then publish" is the invariant stated above,
        // and an appended line after the bump is how that invariant quietly stops being true.
        self.exploreAllCache = nil
        self.refreshSeq += 1
        NoopAutoScroll.launchMark("repo-refresh-\(refreshSeq)")
    }

    /// Imported daily values win field-by-field; computed rows fill only nil imported fields.
    /// This preserves official export/import values while allowing fresh local analysis to populate
    /// Charge, skin temperature deviation, activity totals, or other fields missing from that row.
    ///
    /// H5 (#509): a day in `userEditedDays` is one the user hand-edited the sleep of (a corrected
    /// bed/wake time, an added nap, a deleted night). For those days the COMPUTED row's SLEEP fields
    /// take precedence over the import , otherwise a re-imported WHOOP/Apple night would silently mask
    /// the user's correction. Non-sleep fields (recovery/strain/HRV/RHR/activity…) still follow the
    /// normal imports-win merge, and every NON-edited day is unchanged.
    nonisolated static func mergeDaily(imported: [DailyMetric], computed: [DailyMetric],
                                       userEditedDays: Set<String> = []) -> [DailyMetric] {
        var byDay: [String: DailyMetric] = [:]
        for d in computed { byDay[d.day] = d }
        for d in imported {
            if let existing = byDay[d.day] {
                let merged = d.fillingNilFields(from: existing)
                byDay[d.day] = userEditedDays.contains(d.day)
                    ? merged.takingSleepFields(from: existing)   // edited night: computed sleep wins
                    : merged
            } else {
                byDay[d.day] = d
            }
        }
        return byDay.values.sorted { $0.day < $1.day }
    }

    nonisolated static func mergeActivityFileSteps(into base: [DailyMetric],
                                                   _ activityFile: [DailyMetric]) -> [DailyMetric] {
        guard !activityFile.isEmpty else { return base }
        // Last-wins on a duplicate day rather than `uniqueKeysWithValues`, which TRAPS (crashes) if `base`
        // ever carries two rows for one day. Matches the Kotlin twin's graceful merge and this file's own
        // safe convention (the other `Dictionary(…, uniquingKeysWith:)` builders here).
        var byDay = Dictionary(base.map { ($0.day, $0) }, uniquingKeysWith: { _, last in last })
        for row in activityFile {
            guard let steps = row.steps, steps > 0 else { continue }
            if let existing = byDay[row.day] {
                if existing.steps == nil {
                    byDay[row.day] = DailyMetric(
                        day: existing.day,
                        totalSleepMin: existing.totalSleepMin,
                        efficiency: existing.efficiency,
                        deepMin: existing.deepMin,
                        remMin: existing.remMin,
                        lightMin: existing.lightMin,
                        disturbances: existing.disturbances,
                        restingHr: existing.restingHr,
                        avgHrv: existing.avgHrv,
                        recovery: existing.recovery,
                        strain: existing.strain,
                        exerciseCount: existing.exerciseCount,
                        spo2Pct: existing.spo2Pct,
                        skinTempDevC: existing.skinTempDevC,
                        respRateBpm: existing.respRateBpm,
                        steps: steps,
                        activeKcalEst: existing.activeKcalEst,
                        spo2Red: existing.spo2Red,
                        spo2Ir: existing.spo2Ir,
                        skinTempC: existing.skinTempC
                    )
                }
            } else {
                byDay[row.day] = row
            }
        }
        return byDay.values.sorted { $0.day < $1.day }
    }

    /// The set of LOCAL wake-days that carry a user-edited sleep session , keyed exactly as
    /// `DailyMetric.day` is (the engine's cached-offset local-day keyer, matching `mergeSleep.endDay`).
    /// Drives the H5 edit-merge precedence in `mergeDaily`.
    nonisolated static func userEditedDays(_ sessions: [CachedSleepSession]) -> Set<String> {
        var days = Set<String>()
        for s in sessions where s.userEdited {
            let offsetSec = TimeZone.current.secondsFromGMT(for: Date(timeIntervalSince1970: TimeInterval(s.endTs)))
            days.insert(AnalyticsEngine.dayString(s.endTs, offsetSec: offsetSec))
        }
        return days
    }

    /// Daily rows tagged with the source that supplied them, for the source-aware vital-sign cards.
    /// One entry per (source, day) , the consumer resolves precedence per metric (imported > computed
    /// > Apple); ordered by day, then source priority, so a stable list reaches the UI.
    /// `nonisolated` (FIX 3) so `refresh()`'s detached merge task can call it off the main actor.
    nonisolated private static func sourceRows(imported: [DailyMetric], computed: [DailyMetric],
                                   apple: [DailyMetric]) -> [SourcedDailyMetric] {
        (imported.map { SourcedDailyMetric(metric: $0, source: .whoopImport) }
            + computed.map { SourcedDailyMetric(metric: $0, source: .noopComputed) }
            + apple.map { SourcedDailyMetric(metric: $0, source: .appleHealth) })
            .sorted { lhs, rhs in
                if lhs.metric.day == rhs.metric.day {
                    return lhs.source.vitalPriority < rhs.source.vitalPriority
                }
                return lhs.metric.day < rhs.metric.day
            }
    }

    /// Same precedence for sleep sessions, keyed by the day the night ends on.
    /// Keys through `AnalyticsEngine.dayString(_:offsetSec:)` , the canonical LOCAL-day keyer
    /// `analyzeDay` attributes sessions with , NOT the unzoned `Repository.dayFormatter`, which formats
    /// in whatever the live device zone is and so disagreed with the engine's cached-offset attribution
    /// across a midnight boundary for non-UTC users (the Swift half of #406; mirrors the Android #304 fix
    /// pinned by MergeSleepLocalDayTest).
    nonisolated private static func mergeSleep(imported: [CachedSleepSession], computed: [CachedSleepSession]) -> [CachedSleepSession] {
        func endDay(_ s: CachedSleepSession) -> String {
            let offsetSec = TimeZone.current.secondsFromGMT(for: Date(timeIntervalSince1970: TimeInterval(s.endTs)))
            return AnalyticsEngine.dayString(s.endTs, offsetSec: offsetSec)
        }
        // #715, preserve EVERY session (a day with a main night + a nap must keep both); imported still
        // wins per end-day. Shared, unit-tested grouping (WhoopStore.SleepMerge / SleepMergeTests) replaces
        // the old per-day dictionary that silently dropped a second same-day session.
        return SleepMerge.merge(imported: imported, computed: computed, endDay: endDay)
    }

    // MARK: - Detail passthroughs

    func dailyMetrics(fromDay: String, toDay: String) async -> [DailyMetric] {
        guard let store = await ensureStore() else { return [] }
        return await unionDailyMetrics(store: store, from: fromDay, to: toDay)
    }

    /// The HRV nights behind a wearable's Recovery on `day` (the nights before it, as `IntelligenceEngine` scores
    /// them), when the latest night up to `day` came from a wearable. nil when it came from the strap.
    func wearableRecoveryHistory(day: String) async -> [Double]? {
        guard let night = measureOwnersByDay[.nights]?.filter({ $0.key <= day }).max(by: { $0.key < $1.key }),
              night.value != SourceOrder.strap, let store = await ensureStore() else { return nil }
        let sources = night.value == SourceOrder.fitbit ? Self.fitbitSources : [night.value]
        let from = ChargeBaselines.dayKey(night.key, plus: -ChargeBaselines.windowDays) ?? night.key
        var bySource: [String: [String: DailyMetric]] = [:]
        for source in sources {
            let rows = (try? await store.dailyMetrics(deviceId: source, from: from, to: night.key)) ?? []
            bySource[source] = Dictionary(rows.map { ($0.day, $0) }, uniquingKeysWith: { a, _ in a })
        }
        return Self.deviceDays(sources, bySource).filter { $0.day < night.key }.compactMap(\.avgHrv)
    }

    /// #856: the same dedup over an EXPLICIT id list, so a workout's zone minutes bin the rows its own
    /// recording strap banked rather than the day-level active ∪ canonical. Order is precedence.
    func hrSamples(deviceIds: [String], from: Int, to: Int, limit: Int = 8000) async -> [HRSample] {
        guard let store = await ensureStore(), !deviceIds.isEmpty else { return [] }
        var lists: [[HRSample]] = []
        for id in deviceIds {
            lists.append((try? await store.hrSamples(deviceId: id, from: from, to: to, limit: limit)) ?? [])
        }
        return Self.joinedHr(lists, deviceIds: deviceIds)
    }

    /// One window of heart rate, and the ids it is read from.
    struct HRWindow {
        let deviceIds: [String]
        let from: Int
        let to: Int
        let limit: Int
    }

    /// `hrSamples(deviceIds:from:to:limit:)` for many windows, with one read per device id instead of one per window.
    func hrSamples(windows: [HRWindow]) async -> [[HRSample]] {
        guard let store = await ensureStore() else { return windows.map { _ in [] } }
        var read: [Int: [String: [HRSample]]] = [:]
        for id in Set(windows.flatMap(\.deviceIds)) {
            let mine = windows.indices.filter { windows[$0].deviceIds.contains(id) }
            let lists = (try? await store.hrSamples(deviceId: id, windows: mine.map {
                (from: windows[$0].from, to: windows[$0].to, limit: windows[$0].limit)
            })) ?? []
            for (index, list) in zip(mine, lists) { read[index, default: [:]][id] = list }
        }
        return windows.indices.map { i in
            let ids = windows[i].deviceIds
            return Self.joinedHr(ids.map { read[i]?[$0] ?? [] }, deviceIds: ids)
        }
    }

    /// The lists read under each id, as one: the first id wins a second two of them hold, and the Fitbit's
    /// once-a-minute readings fill only the minutes the others left empty (`fillingMinutes`).
    nonisolated static func joinedHr(_ lists: [[HRSample]], deviceIds: [String]) -> [HRSample] {
        guard deviceIds.count > 1, let last = lists.last else { return lists.first ?? [] }
        if deviceIds.last == fitbitHealthSource {
            return fillingMinutes(joinedHr(Array(lists.dropLast()), deviceIds: Array(deviceIds.dropLast())), with: last)
        }
        var byTs: [Int: HRSample] = [:]
        for list in lists { for s in list where byTs[s.ts] == nil { byTs[s.ts] = s } }
        return byTs.values.sorted { $0.ts < $1.ts }
    }

    /// The most recent banked battery reading, for the stale-battery warning (#2556).
    ///
    /// Reads the ACTIVE device id rather than the union: a battery reading belongs to the strap that sent
    /// it, and warning about one strap's charge using another's reading is the #1706 mistake.
    func latestBattery() async -> (ts: Int, soc: Double?, charging: Bool?)? {
        guard let store = await ensureStore() else { return nil }
        return try? await store.latestBattery(deviceId: deviceId)
    }

    /// The strap's banked charge edges (CHARGING_ON/OFF, BATTERY_PACK_CONNECTED/REMOVED) since `since`,
    /// oldest first, so a reconnect can learn a pack that went on before the link came up.
    func chargeEdges(since: Int) async -> [(ts: Int, kind: String)] {
        guard let store = await ensureStore() else { return [] }
        let kinds = ["CHARGING_ON", "CHARGING_OFF", "BATTERY_PACK_CONNECTED", "BATTERY_PACK_REMOVED"]
        let events = (try? await store.events(deviceId: deviceId, from: since,
                                              to: Int(Date().timeIntervalSince1970), limit: 5_000)) ?? []
        return events.filter { e in kinds.contains { e.kind.hasPrefix($0) } }.map { ($0.ts, $0.kind) }
    }

    /// The charge edges plus WRIST_OFF/WRIST_ON over `[from, to]`, oldest first, for marking a heart-rate
    /// gap the strap spent on the charger and off the wrist.
    func chargeAndWristEdges(from: Int, to: Int) async -> [(ts: Int, kind: String)] {
        guard let store = await ensureStore() else { return [] }
        let kinds = ["CHARGING_ON", "CHARGING_OFF", "BATTERY_PACK_CONNECTED", "BATTERY_PACK_REMOVED", "WRIST_OFF", "WRIST_ON"]
        let events = (try? await store.events(deviceId: deviceId, from: from, to: to, limit: 20_000)) ?? []
        return events.filter { e in kinds.contains { e.kind.hasPrefix($0) } }.map { ($0.ts, $0.kind) }
    }

    /// How long the strap has been on since it was last taken off (`WearStreak`). Reads back 3, then 14,
    /// then 30 days of events and stops at the first take-off, so the oldest-first event read can never
    /// drop the newest events behind its limit.
    func wearStreak(now: Date = Date()) async -> WearStreak.Reading {
        let to = Int(now.timeIntervalSince1970)
        var reading = WearStreak.Reading.noTakeOffSince(to)
        for days in [3, 14, 30] {
            let from = to - days * 86_400
            let edges = await chargeAndWristEdges(from: from, to: to)
            var hr: [HRSample] = []
            if let lastOff = edges.last(where: { $0.kind.hasPrefix("WRIST_OFF") })?.ts,
               !edges.contains(where: { $0.kind.hasPrefix("WRIST_ON") && $0.ts > lastOff }) {
                hr = await hrSamples(from: lastOff, to: to, limit: 20_000)
            }
            reading = WearStreak.reading(events: edges, hr: hr, readFrom: from, now: to)
            if case .noTakeOffSince = reading { continue }
            return reading
        }
        return reading
    }

    /// The strap's last charge, from its stored charge level (`BatteryEstimator.lastCharge`). Reads back 2, then
    /// 7, then 30 days and stops at the first charge found, so the oldest-first read can never drop the newest
    /// readings behind its limit.
    func lastCharge(now: Date = Date()) async -> BatteryEstimator.Charge? {
        guard let store = await ensureStore() else { return nil }
        let to = Int(now.timeIntervalSince1970)
        for days in [2, 7, 30] {
            let rows = (try? await store.batterySamples(deviceId: deviceId, from: to - days * 86_400, to: to, limit: 20_000)) ?? []
            let samples = rows.compactMap { row in row.soc.map { (ts: row.ts, soc: $0) } }
            if let charge = BatteryEstimator.lastCharge(samples: samples) { return charge }
        }
        return nil
    }

    /// The strap's charge level over the last `days`, oldest first, for the strap page's battery chart and its
    /// charge estimate. Nil-level rows are dropped.
    func batteryLevels(days: Int = 7, now: Date = Date()) async -> [(ts: Int, soc: Double)] {
        guard let store = await ensureStore() else { return [] }
        let to = Int(now.timeIntervalSince1970)
        let rows = (try? await store.batterySamples(deviceId: deviceId, from: to - days * 86_400, to: to, limit: 20_000)) ?? []
        return rows.compactMap { row in row.soc.map { (ts: row.ts, soc: $0) } }
    }

    /// The HR fingerprint over the UNION `hrSamples(from:to:limit:)` reads, as one opaque string.
    ///
    /// A fingerprint narrower than the read it guards is worse than none: it would let a caller reuse a
    /// cached result after a backfill landed rows under an alias id, which is the id set that union exists
    /// to cover. So this walks `rawPhysiologyReadIds`, the same list, rather than `deviceId` alone.
    ///
    /// Cost is one COUNT plus one MAX per id, straight over the `(deviceId, ts)` index with no rows
    /// materialized, against the per-day row fetches a caller would otherwise repeat. Compared only to
    /// itself in memory, so the format is free to change. Kotlin twin:
    /// `WhoopRepository.hrUnionFingerprint`, which is a twin in ROLE only: each side compares its own
    /// value against its own previous value, neither is persisted or sent anywhere, and the two encode
    /// the same facts differently. There is no byte-identity contract here and no oracle asserting one,
    /// so do not "align" the encodings on the assumption that there is.
    func hrFingerprintUnion(from: Int, to: Int) async -> String {
        await keptFingerprint("hr", from: from, to: to) { store, ids in
            var parts: [String] = []
            for id in ids {
                let fp = (try? await store.hrFingerprint(deviceId: id, from: from, to: to)) ?? (count: 0, maxTs: 0)
                parts.append("\(id):\(fp.count):\(fp.maxTs)")
            }
            return parts.joined(separator: "|")
        }
    }

    /// What a stored day result is checked against: for each id the raw reads union, the day's heart rate
    /// (`hrFingerprint`) and every other stream a day is scored from (`dayStreamFingerprint`). Empty when
    /// there is no store yet, which matches no stored token.
    func dayStreamFingerprintUnion(from: Int, to: Int) async -> String {
        await keptFingerprint("streams", from: from, to: to) { store, ids in
            var parts: [String] = []
            for id in ids {
                let hr = (try? await store.hrFingerprint(deviceId: id, from: from, to: to)) ?? (count: 0, maxTs: 0)
                let rest = (try? await store.dayStreamFingerprint(deviceId: id, from: from, to: to)) ?? ""
                parts.append("\(id):\(hr.count):\(hr.maxTs):\(rest)")
            }
            return parts.joined(separator: "|")
        }
    }

    /// The store's check number for raw changes (`WhoopStore.rawChangeSeq`): keep it with what was
    /// validated right after it. Nil when there is no store yet.
    func rawChangeSeq() async -> Int? {
        guard let store = await ensureStore() else { return nil }
        return try? await store.rawChangeSeq()
    }

    /// Whether a raw row with a time in `from...to` was added, changed or removed after the check numbered
    /// `since`. True when there is no store, so nothing is vouched for.
    func rawChanged(from: Int, to: Int, since: Int) -> Bool {
        store?.rawChanged(from: from, to: to, since: since) ?? true
    }

    /// A day fingerprint, asked of the database only when a row of that span changed since it was last read.
    private func keptFingerprint(_ kind: String, from: Int, to: Int,
                                 read: (WhoopStore, [String]) async -> String) async -> String {
        guard let store = await ensureStore() else { return "" }
        let ids = rawPhysiologyReadIds(store: store)
        let key = "\(kind)|\(from)|\(to)|\(ids.joined(separator: ","))"
        // The number is taken before the read: a row landing in between is then seen as a later change.
        let seq = try? await store.rawChangeSeq()
        if let kept = keptFingerprints[key], !store.rawChanged(from: from, to: to, since: kept.seq) { return kept.value }
        let value = await read(store, ids)
        if let seq {
            if keptFingerprints.count > 600 { keptFingerprints.removeAll() }
            keptFingerprints[key] = (seq, value)
        }
        return value
    }

    /// The strap's motion magnitude averaged per UTC minute over the physiology read ids (`DailyRhythm`).
    func motionMinuteMeans(from: Int, to: Int) async -> [(minute: Int, mean: Double)] {
        guard let store = await ensureStore() else { return [] }
        return (try? await store.dynAccelMinuteMeans(deviceIds: rawPhysiologyReadIds(store: store),
                                                     from: from, to: to)) ?? []
    }

    func hrSamples(from: Int, to: Int, limit: Int = 8000) async -> [HRSample] {
        guard let store = await ensureStore() else { return [] }
        // UNION the active strap + canonical so the HR trend renders whether the landed day's raw sits under
        // the re-added strap (live) or the canonical history. Deduped by ts (active strap wins) so an overlap
        // never double-counts; sorted ascending. Single-device install reads one id (byte-identical).
        let ids = rawPhysiologyReadIds(store: store)
        guard ids.count != 1 else {
            return (try? await store.hrSamples(deviceId: deviceId, from: from, to: to, limit: limit)) ?? []
        }
        var byTs: [Int: HRSample] = [:]
        for id in ids {
            for s in (try? await store.hrSamples(deviceId: id, from: from, to: to, limit: limit)) ?? [] where byTs[s.ts] == nil {
                byTs[s.ts] = s
            }
        }
        return byTs.values.sorted { $0.ts < $1.ts }
    }

    /// The heart rate the wearer wore, for the day chart, the timelines and activity detection:
    /// the strap's (`hrSamples(from:to:limit:)`), with each minute it holds no reading taken from the Fitbit
    /// (`fitbitHealthSource`, one mean a minute through Google). Never written to Apple Health, which reads the
    /// strap's own heart rate only, so the Fitbit's is never counted twice there.
    func wornHrSamples(from: Int, to: Int, limit: Int = 8000) async -> [HRSample] {
        let strap = await hrSamples(from: from, to: to, limit: limit)
        return Self.fillingMinutes(strap, with: await fitbitHrSamples(from: from, to: to, limit: limit))
    }

    /// The Fitbit's own heart rate over `[from, to]`.
    func fitbitHrSamples(from: Int, to: Int, limit: Int = 8000) async -> [HRSample] {
        guard let store = await ensureStore() else { return [] }
        return (try? await store.hrSamples(deviceId: Self.fitbitHealthSource, from: from, to: to, limit: limit)) ?? []
    }

    /// `hrBuckets(from:to:bucketSeconds:)` with the Fitbit filling each bucket the strap holds nothing in, for the
    /// same readers as `wornHrSamples`.
    func wornHrBuckets(from: Int, to: Int, bucketSeconds: Int = 300) async -> [HRBucket] {
        guard let store = await ensureStore() else { return [] }
        return await hrBuckets(deviceIds: rawPhysiologyReadIds(store: store) + [Self.fitbitHealthSource],
                               from: from, to: to, bucketSeconds: bucketSeconds)
    }

    /// `strap` with `other`'s readings added in the minutes `strap` holds none. The strap reads every second and
    /// the Fitbit once a minute, so where both were worn the strap's line is kept whole.
    nonisolated static func fillingMinutes(_ strap: [HRSample], with other: [HRSample]) -> [HRSample] {
        guard !other.isEmpty else { return strap }
        return (strap + uncoveredMinutes(other, by: strap)).sorted { $0.ts < $1.ts }
    }

    /// `other`'s readings in the minutes `strap` holds none.
    nonisolated static func uncoveredMinutes(_ other: [HRSample], by strap: [HRSample]) -> [HRSample] {
        let covered = Set(strap.map { $0.ts / 60 })
        return other.filter { !covered.contains($0.ts / 60) }
    }

    /// The ids a workout's chart, zones and heart rate recovery read: `workoutHrDeviceIds`, and for a session the
    /// app logged or detected itself, or the Fitbit recorded, the Fitbit after them, filling the minutes the strap
    /// missed.
    nonisolated static func workoutHrReadIds(source: String, activeStrapId: String, importedIds: [String]) -> [String] {
        let ids = workoutHrDeviceIds(source: source, activeStrapId: activeStrapId, importedIds: importedIds)
        let cls = WorkoutSource.classify(source)
        return cls == .detected || cls == .manual || source == fitbitHealthSource ? ids + [fitbitHealthSource] : ids
    }

    /// Cheap change-detector over a window of heart rate: a COUNT and a MAX on an indexed column, no
    /// rows and no decode.
    ///
    /// Exists for the stress widget (#2040), whose producer must not read a day's streams on a periodic
    /// tick just to discover nothing moved. Unions the same ids the reads above do, so a change under
    /// either source is seen; nil when there is no store yet, which a caller treats as "cannot tell"
    /// rather than as "unchanged". Twin of Kotlin's `hrFingerprintWindow`.
    func hrFingerprint(from: Int, to: Int) async -> (count: Int, maxTs: Int)? {
        guard let store = await ensureStore() else { return nil }
        var count = 0
        var maxTs = 0
        for id in rawPhysiologyReadIds(store: store) {
            guard let fp = try? await store.hrFingerprint(deviceId: id, from: from, to: to) else { continue }
            count += fp.count
            maxTs = max(maxTs, fp.maxTs)
        }
        return (count, maxTs)
    }

    /// Seconds of heart rate in each window over the strap's raw ids (`rawPhysiologyReadIds`, as the HR reads
    /// above), each window capped at a day, and the ids read. nil when there is no store. The wear-day streak's
    /// input (`WearDays`). A Fitbit's heart rate (`fitbitHealthSource`, once a minute) counts by the worn-time rule
    /// (`Calories.wornSeconds`); a window takes the larger of the strap's and the Fitbit's, so a day worn on
    /// either band counts and a day worn on both is not counted twice.
    func heartSeconds(in windows: [ClosedRange<Int>]) async -> (ids: [String], seconds: [Int])? {
        guard let store = await ensureStore() else { return nil }
        var ids = rawPhysiologyReadIds(store: store)
        var seconds = Array(repeating: 0, count: windows.count)
        for id in ids {
            guard let counts = try? await store.heartSeconds(deviceId: id, windows: windows) else { return nil }
            for i in counts.indices { seconds[i] = min(86_400, seconds[i] + counts[i]) }
        }
        let fitbit = Self.fitbitHealthSource
        if let from = windows.map(\.lowerBound).min(), let to = windows.map(\.upperBound).max(),
           let held = try? await store.hrFingerprint(deviceId: fitbit, from: from, to: to), held.count > 0,
           let hr = try? await store.hrSamples(deviceId: fitbit, from: from, to: to, limit: held.count) {
            // A Fitbit wearer's day is over a thousand readings, and up to 60 days are asked for at once.
            let worn = await Task.detached(priority: .utility) { Calories.wornSeconds(hr, in: windows) }.value
            for i in worn.indices { seconds[i] = max(seconds[i], Int(worn[i])) }
            ids.append(fitbit)
        }
        return (ids, seconds)
    }

    /// R-R beats across the active physical WHOOP and canonical history. Exact duplicates are removed
    /// active-first, while same-timestamp distinct beats remain intact.
    func rrIntervals(from: Int, to: Int, limit: Int = 8000) async -> [RRInterval] {
        guard let store = await ensureStore() else { return [] }
        // Keep each physical strap's independently filtered history after a device switch. Only the
        // ambiguous canonical alias inherits WHOOP 5's unit guard; a confirmed WHOOP 4 keeps its policy.
        let activeWhoop5 = (try? await store.isWhoop5RRSource(deviceId: deviceId)) == true
        let ids = rawPhysiologyReadIds(store: store)
        guard ids.count != 1 else {
            return (try? await store.rrIntervals(deviceId: deviceId, from: from, to: to, limit: limit)) ?? []
        }
        var lists: [[RRInterval]] = []
        for id in ids {
            lists.append((try? await store.rrIntervals(deviceId: id, from: from, to: to, limit: limit,
                unlabelledAliasOfWhoop5: activeWhoop5 && id == Self.whoopSource)) ?? [])
        }
        return Self.mergeRRByIdentity(lists)
    }

    /// Logical day-start of the most recent day the active device has HR data for, or nil when the store is
    /// empty. Lets the Deep Timeline open on a day that actually has data instead of a possibly-empty today
    /// right after a history sync , the #597 root cause (the timeline was today-only with no way back).
    func latestDataDayStart() async -> Date? {
        guard let store = await ensureStore() else { return nil }
        guard let ts = await unionLatestHRSampleTs(store: store) else { return nil }
        return Self.logicalDayStart(Date(timeIntervalSince1970: TimeInterval(ts)))
    }

    /// Downsampled HR (mean bpm per `bucketSeconds`) for the strap, for a Today/24h trend chart.
    /// Aggregated in SQL so a full day never loads the raw ~1 Hz rows.
    /// #856: the same union, over an EXPLICIT id list. Lets a workout read its own recording strap
    /// instead of the day-level active ∪ canonical. Order is precedence: earlier ids win per bucket.
    func hrBuckets(deviceIds: [String], from: Int, to: Int, bucketSeconds: Int = 300) async -> [HRBucket] {
        guard let store = await ensureStore(), !deviceIds.isEmpty else { return [] }
        guard deviceIds.count > 1 else {
            return (try? await store.hrBuckets(deviceId: deviceIds[0], from: from, to: to,
                                               bucketSeconds: bucketSeconds)) ?? []
        }
        var byStart: [Int: HRBucket] = [:]
        for id in deviceIds {
            for b in (try? await store.hrBuckets(deviceId: id, from: from, to: to,
                                                 bucketSeconds: bucketSeconds)) ?? [] where byStart[b.ts] == nil {
                byStart[b.ts] = b
            }
        }
        return byStart.values.sorted { $0.ts < $1.ts }
    }

    func hrBuckets(from: Int, to: Int, bucketSeconds: Int = 300) async -> [HRBucket] {
        guard let store = await ensureStore() else { return [] }
        // UNION all registered WHOOP straps + canonical for the trend chart. Per bucket-start the active strap wins; a
        // raw HR window almost never overlaps between the two namespaces (different time periods), so the
        // per-bucket mean stays faithful. Single-device install reads one id (byte-identical).
        return await hrBuckets(deviceIds: rawPhysiologyReadIds(store: store), from: from, to: to,
                               bucketSeconds: bucketSeconds)
    }

    /// The latest (greatest-ts) non-nil @63 activity class over `[from, to]`, read across the active strap +
    /// canonical UNION (`importedReadIds`), for the Steps tile icon (#316 / @63). A re-added strap banks its
    /// LIVE step samples (which carry `activityClass`) under its OWN fresh id via the Collector, exactly like
    /// HR, so a read pinned to the canonical "my-whoop" would return nothing and the tile icon would vanish for
    /// a re-added strap (the #904/#908 family). Reading the union keeps the icon whichever id the samples
    /// landed under; a single-device install reads one id (byte-identical). Ties on ts favour the active strap
    /// (its list is scanned first by `latestActivityClass`).
    func stepActivityClassLatest(from: Int, to: Int) async -> Int? {
        guard let store = await ensureStore() else { return nil }
        var perId: [[StepSample]] = []
        for id in importedReadIds {   // active strap FIRST so it wins a ts tie
            perId.append((try? await store.stepSamples(deviceId: id, from: from, to: to, limit: 200_000)) ?? [])
        }
        return Self.latestActivityClass(perId)
    }

    /// Pure pick of the latest classed activity across the union's per-id step lists: the non-nil
    /// `activityClass` on the sample with the greatest ts, resolving a ts tie in favour of the FIRST list (the
    /// active strap, mirroring the union's active-wins rule). Static + pure so it's unit-testable without a
    /// store. A single non-empty list reduces to "last non-nil class in that list".
    nonisolated static func latestActivityClass(_ perId: [[StepSample]]) -> Int? {
        var bestTs = Int.min
        var bestClass: Int? = nil
        for list in perId {
            for s in list where s.activityClass != nil {
                // Strict `>` keeps the FIRST list's sample on an exact ts tie: earlier lists are scanned
                // first, so a later list's equal-ts sample never overwrites the active strap's.
                if s.ts > bestTs { bestTs = s.ts; bestClass = s.activityClass }
            }
        }
        return bestClass
    }

    func sleepSessions(from: Int, to: Int, limit: Int = 100) async -> [CachedSleepSession] {
        guard let store = await ensureStore() else { return [] }
        return await unionSleepSessions(store: store, from: from, to: to, limit: limit)
    }

    /// Computed ("-noop") sleep sessions for a ts range, oldest→newest by onset — the funnel/diagnostic
    /// FALLBACK (#1150). A Bluetooth-only strap (no WHOOP/Apple-Health import) banks every night under the
    /// COMPUTED source, so the imported-only `sleepSessions(from:to:)` returns nothing and the funnel
    /// reported "no sleep session in the last 14 days to analyze" for a 4.0 user whose nights are all
    /// computed. Sorted by start so `.last` is the newest, matching the imported path's ASC order. Callers
    /// use this ONLY when the imported read is empty ⇒ a mixed/imported install's read is byte-unchanged.
    /// Mirrors Android `WhoopRepository.computedSleepSessionsUnion`.
    func computedSleepSessions(from: Int, to: Int, limit: Int = 100) async -> [CachedSleepSession] {
        guard let store = await ensureStore() else { return [] }
        return (await unionComputedSleepSessions(store: store, from: from, to: to, limit: limit))
            .sorted { $0.startTs < $1.startTs }
    }

    /// Every sleep BLOCK across BOTH sources, UN-deduplicated , so a split-sleep day (a nap
    /// + a main sleep, or any night recorded as multiple blocks) keeps ALL of its blocks.
    /// `sleeps` collapses each day to a single winner for the dashboard; this does not.
    ///
    /// Crucially this reads the on-device COMPUTED source (`computedDeviceId`) directly, not
    /// just the imported `deviceId`. A Bluetooth-only user (no WHOOP/Apple-Health import) has
    /// every block under the computed source, so a loader that only un-dedupes the imported
    /// device sees nothing to expand and silently falls back to the deduped one-per-day list ,
    /// hiding the day's extra blocks. Imported blocks still win on any day they cover (matching
    /// the dashboard's imported-wins merge); computed blocks fill days with no import.
    /// Oldest→newest by onset.
    func allSleepSessions(days: Int = 4000) async -> [CachedSleepSession] {
        guard let store = await ensureStore() else { return [] }
        let now = Int(Date().timeIntervalSince1970)
        let lo = now - days * 86_400, hi = now + 86_400
        let rawIds = rawPhysiologyReadIds(store: store)
        let rawComputedIds = rawComputedReadIds(store: store)
        let rows = await sleepRows(store: store, reads: Self.sleepReads(rawIds: rawIds, rawComputedIds: rawComputedIds),
                                   from: lo, to: hi, keep: days >= 4000)
        // UNION the active strap + canonical (imported) and their computed siblings, keeping ALL blocks (not
        // one per day, this view expands split sleeps), but collapsing a night recorded under BOTH union
        // ids even when the recorded bounds differ slightly.
        let imported = Self.dedupBlocks(rawIds.flatMap { rows[SleepRead(id: $0, limit: 4000)] ?? [] })
        let computed = Self.dedupBlocks(rawComputedIds.flatMap { rows[SleepRead(id: $0, limit: 4000)] ?? [] })
        let cal = Calendar.current
        func endDay(_ s: CachedSleepSession) -> Date {
            cal.startOfDay(for: Date(timeIntervalSince1970: TimeInterval(s.endTs)))
        }
        var importedDays = Set<Date>()
        for s in imported { importedDays.insert(endDay(s)) }
        let computedKept = computed.filter { !importedDays.contains(endDay($0)) }
        var history: [[CachedSleepSession]] = []
        for source in Self.historyFillSources {
            history.append(Self.stamped(rows[SleepRead(id: source, limit: 20_000)] ?? [], deviceId: source))
        }
        // Time marked "This wasn't sleep" stays stored but is never shown.
        let wearables = Self.wearableDeviceSleeps(Array(zip(Self.historyFillSources, history)))
        let owners = Self.nightOwners(strap: imported + computedKept, history: wearables, order: SourceOrder.order(for: .nights),
                                      known: measureOwnersByDay[.nights] ?? [:])
        let strapKept = (imported + computedKept).filter { owners[Self.wakeDay($0)] == SourceOrder.strap }
        let fromWearables = wearables.flatMap { source, sessions in sessions.filter { owners[Self.wakeDay($0)] == source } }
        return Self.shownSleeps(strapKept + fromWearables)
            .sorted { $0.effectiveStartTs < $1.effectiveStartTs }
    }

    /// One device's `sleepSession` read: its id and the row cap `store.sleepSessions` takes.
    private struct SleepRead: Hashable {
        let id: String
        let limit: Int
    }

    /// Sleep rows from `from` on, read once and kept until a sleep row changes (`sleepGeneration`), so the
    /// pages that each ask for the whole history share one read.
    private struct KeptSleepRows {
        let store: WhoopStore
        let generation: Int
        let from: Int
        let rows: [SleepRead: [CachedSleepSession]]
    }
    @ObservationIgnored private var keptSleepRows: KeptSleepRows?
    @ObservationIgnored private var keptSleepRowsLoad: (store: WhoopStore, generation: Int, from: Int,
                                                         reads: Set<SleepRead>, task: Task<KeptSleepRows?, Never>)?

    /// Each read's rows with a start in `from...to`, equal to `store.sleepSessions(deviceId:from:to:limit:)`.
    /// Served from the kept rows when they cover the window. `keep` reads and keeps everything from `from` on
    /// when they do not; a caller with a short window leaves it false and reads its window only.
    private func sleepRows(store: WhoopStore, reads: [SleepRead], from: Int, to: Int,
                           keep: Bool) async -> [SleepRead: [CachedSleepSession]] {
        func window(_ kept: KeptSleepRows) -> [SleepRead: [CachedSleepSession]]? {
            guard kept.store === store, kept.generation == store.sleepGeneration, kept.from <= from,
                  reads.allSatisfy({ kept.rows[$0] != nil }) else { return nil }
            var out: [SleepRead: [CachedSleepSession]] = [:]
            for read in reads {
                out[read] = kept.rows[read]?.filter { $0.startTs >= from && $0.startTs <= to }
            }
            return out
        }
        if let keptSleepRows, let rows = window(keptSleepRows) { return rows }
        if keep {
            let generation = store.sleepGeneration
            let task: Task<KeptSleepRows?, Never>
            if let load = keptSleepRowsLoad, load.store === store, load.generation == generation, load.from <= from,
               load.reads.isSuperset(of: reads) {
                task = load.task
            } else {
                task = Task { await Self.readKeptSleepRows(store: store, generation: generation, reads: reads, from: from) }
                keptSleepRowsLoad = (store, generation, from, Set(reads), task)
            }
            if let kept = await task.value {
                if keptSleepRowsLoad?.task == task { keptSleepRowsLoad = nil }
                keptSleepRows = kept
                if let rows = window(kept) { return rows }
            }
        }
        return await Self.readSleepRows(store: store, reads: reads, from: from, to: to)
    }

    /// Each read's rows with a start in `from...to`, read off the main actor.
    nonisolated private static func readSleepRows(store: WhoopStore, reads: [SleepRead], from: Int,
                                                  to: Int) async -> [SleepRead: [CachedSleepSession]] {
        var out: [SleepRead: [CachedSleepSession]] = [:]
        for read in reads {
            out[read] = (try? await store.sleepSessions(deviceId: read.id, from: from, to: to, limit: read.limit)) ?? []
        }
        return out
    }

    /// The sleep reads of a refresh and of `allSleepSessions`: the strap's raw and computed ids, then every
    /// history-fill source.
    nonisolated private static func sleepReads(rawIds: [String], rawComputedIds: [String]) -> [SleepRead] {
        (rawIds + rawComputedIds).map { SleepRead(id: $0, limit: 4000) }
            + historyFillSources.map { SleepRead(id: $0, limit: 20_000) }
    }

    /// The daily rows and series a refresh reads, besides its sleep rows.
    private struct RefreshRows {
        let imported: [DailyMetric]
        let computed: [DailyMetric]
        let apple: [DailyMetric]
        let activityFile: [DailyMetric]
        let historyDays: [[DailyMetric]]
        let series: [String: [String: [MetricPoint]]]
        let phoneGapHours: [(ts: Int, steps: Int)]
    }

    /// The reads of `refresh` besides the sleep rows, off the main actor: the same queries in the same order.
    nonisolated private static func readRefreshRows(store: WhoopStore, importedIds: [String], computedIds: [String],
                                                    gapStraps: [String],
                                                    fromDay: String, toDay: String) async -> RefreshRows {
        // The store's reads do not hold its actor, so these run side by side.
        async let imported = unionDailyMetrics(store: store, ids: importedIds, from: fromDay, to: toDay)
        async let computed = unionDailyMetrics(store: store, ids: computedIds, from: fromDay, to: toDay)
        async let apple = (try? await store.dailyMetrics(deviceId: appleHealthSource, from: fromDay, to: toDay)) ?? []
        async let activityFile = (try? await store.dailyMetrics(deviceId: activityFileSource, from: fromDay, to: toDay)) ?? []
        // Every metric series this refresh needs, for every id, in one store read.
        async let series = (try? await store.metricSeries(
            deviceIds: Array(Set(importedIds + computedIds + historyFillSources)),
            keys: ["sleep_performance", "sleep_consistency", "sleep_need_min", "sleep_debt_min",
                   DayEnergy.wornSecondsKey, DayEnergy.dayWornSecondsKey, HeldSteps.key],
            from: fromDay, to: toDay)) ?? [:]
        async let phoneGapHours = (try? await store.appleStepHours(
            deviceId: appleHealthSource, missedBy: gapStraps,
            fromTs: dayKeyDate(fromDay).map { Int($0.timeIntervalSince1970) } ?? 0, toTs: Int(Date().timeIntervalSince1970))) ?? []
        var historyDays: [[DailyMetric]] = []
        for source in historyFillSources {
            historyDays.append((try? await store.dailyMetrics(deviceId: source, from: fromDay, to: toDay)) ?? [])
        }
        return RefreshRows(imported: await imported, computed: await computed, apple: await apple,
                           activityFile: await activityFile, historyDays: historyDays, series: await series,
                           phoneGapHours: await phoneGapHours)
    }

    /// The phone's steps in the hours the strap missed, summed by the local day of each hour.
    nonisolated static func stepGaps(_ hours: [(ts: Int, steps: Int)]) -> [String: Int] {
        hours.reduce(into: [:]) { days, hour in
            days[localDayKey(Date(timeIntervalSince1970: TimeInterval(hour.ts))), default: 0] += hour.steps
        }
    }

    /// Every row from `from` on for each read, or nil when a read failed or reached its cap (the newest rows
    /// would then be all it holds, and a narrower window could hold older ones).
    nonisolated private static func readKeptSleepRows(store: WhoopStore, generation: Int, reads: [SleepRead],
                                                      from: Int) async -> KeptSleepRows? {
        var rows: [SleepRead: [CachedSleepSession]] = [:]
        for read in reads {
            guard let list = try? await store.sleepSessions(deviceId: read.id, from: from, to: Int.max,
                                                            limit: read.limit),
                  list.count < read.limit else { return nil }
            rows[read] = list
        }
        return KeptSleepRows(store: store, generation: generation, from: from, rows: rows)
    }

    /// The persisted per-epoch MOTION series for each of `starts` (detected session start keys), keyed by
    /// start (#407). Motion is written ONLY under the computed ("-noop") source by the engine, so we read
    /// there , and an imported-only night (no computed twin) simply has no motion (absent stays absent, an
    /// honest empty state, never a fabricated zero array). This does NOT resolve the night: the caller has
    /// already chosen the main-night GROUP (the 6.1.1 bridged group) and passes those blocks' starts; we
    /// only fetch each one's stored series so the Sleep tab can lay them along the hypnogram's timeline.
    /// A start with no stored series is omitted from the result (its key is absent).
    func sessionMotions(sessions: [CachedSleepSession]) async -> [Int: [Double]] {
        guard !sessions.isEmpty, let store = await ensureStore() else { return [:] }
        let rawIds = rawPhysiologyReadIds(store: store)
        let computedIds = rawComputedReadIds(store: store)
        let starts = sessions.map(\.startTs)
        let lo = starts.min() ?? 0
        let hi = starts.max() ?? 0

        // Phase 1, ownership.
        //
        // A block read from the store now carries the device it was read from, so most of the time there
        // is nothing to resolve. The probe below runs only for blocks built by hand, which is tests and
        // the importers, and the bounds read happens only if at least one such block is present.
        //
        // Provenance gives the SAME answer the probe does. The search takes the first id in
        // `rawIds + computedIds` whose bounds match, then normalises it to its `-noop` twin, and
        // `computedIds` is exactly `rawIds` mapped to that suffix. So a block read under a raw id and the
        // same block read under its computed one both resolve to that one computed source either way.
        // Disagreeing would take two DIFFERENT straps sharing a start and an end to the second, and
        // `dedupBlocks` already collapses that pair to a single block, so the probe was picking one of
        // them arbitrarily as well.
        //
        // `sleepSessionBounds`, not `sleepSessions`: the check needs two integers per block, and the fuller
        // read selects `stagesJSON` among other columns, so it would haul every night's staging blob once
        // per candidate device to compare a pair of timestamps. Unpaged, so a caller passing a sparse
        // subset of a wide span cannot page short and lose the owners it dropped.
        var boundsByDevice: [String: [Int: Int]] = [:]   // deviceId -> startTs -> endTs
        if sessions.contains(where: { $0.deviceId == nil }) {
            for id in rawIds + computedIds {
                boundsByDevice[id] = (try? await store.sleepSessionBounds(deviceId: id,
                                                                          from: lo, to: hi)) ?? [:]
            }
        }

        // Resolve each block's ordered source list: its own device when the read supplied one, else the
        // imported-wins owner search, then its computed twin first and the computed ids behind it.
        var sourcesByStart: [Int: [String]] = [:]
        for session in sessions where sourcesByStart[session.startTs] == nil {
            var owner: String? = session.deviceId
            if owner == nil {
                for id in rawIds + computedIds {
                    if boundsByDevice[id]?[session.startTs] == session.endTs {
                        owner = id
                        break
                    }
                }
            }
            let ownerComputed = owner.map { $0.hasSuffix("-noop") ? $0 : $0 + "-noop" }
            sourcesByStart[session.startTs] = ([ownerComputed].compactMap { $0 } + computedIds)
                .reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        }

        // Phase 2, motion, in ROUNDS rather than all sources for all blocks.
        //
        // A night's motion is one value per epoch, so a night is kilobytes of JSON and a long history is
        // tens of megabytes. Asking every computed device for every block would decode that several times
        // over to keep one copy, which is the same trade as pulling `stagesJSON` above: fewer round trips
        // bought with far more bytes. Round k asks each device only for the blocks whose k-th source it is
        // and which are still unfilled, so a block is read from its second source only if its first had
        // nothing. That is the early exit the per-session loop had, kept, with D reads per round instead
        // of one per block. Owned blocks resolve in the first round, so the second rarely runs.
        var out: [Int: [Double]] = [:]
        var round = 0
        let maxRounds = sourcesByStart.values.map(\.count).max() ?? 0
        while round < maxRounds {
            var wantedByDevice: [String: [Int]] = [:]
            for (start, sources) in sourcesByStart where out[start] == nil && round < sources.count {
                wantedByDevice[sources[round], default: []].append(start)
            }
            if wantedByDevice.isEmpty { break }
            for (id, wanted) in wantedByDevice {
                let motions = (try? await store.sessionMotions(deviceId: id, sessionStarts: wanted)) ?? [:]
                for (start, motion) in motions where out[start] == nil && !motion.isEmpty {
                    out[start] = motion
                }
            }
            round += 1
        }
        return out
    }

    /// The user's learned habitual midsleep (local time-of-day seconds), or nil under
    /// `SleepStageTotals.habitualMinDays` of history (cold-start). Computed EXACTLY as
    /// `IntelligenceEngine.computeHabitualSleep` does , the SAME raw imported + computed ("-noop")
    /// sleep-session union, one `HistoryBlock` per session (effective bounds, dayKey = the LOCAL calendar
    /// day of the midpoint), deferring to the SAME shared `SleepStageTotals.habitualMidsleepSec` pure
    /// function , so the Sleep tab's main-night pick aligns to the same value the analytics rollup used.
    /// The whole point of #547: the UI hero and the analytics daily total resolve to the SAME block for a
    /// shift/late sleeper, not just at cold-start. Reads a wide window so the distinct-day count comfortably
    /// clears the threshold; `habitualMidsleepSec` keeps the longest block per day, so window/order/source
    /// merge differences wash out. (#547)
    func habitualMidsleepSec(days: Int = 4000) async -> Int? {
        guard let store = await ensureStore() else { return nil }
        let now = Int(Date().timeIntervalSince1970)
        let lo = now - days * 86_400, hi = now + 86_400
        // Use the SAME all-registered-WHOOP source set as allSleepSessions. Otherwise a removed/replaced
        // strap's visible retained nights would not teach the selector that chooses their main block.
        let rawIds = rawPhysiologyReadIds(store: store)
        let rawComputedIds = rawComputedReadIds(store: store)
        let imported = Self.dedupBlocks(await unionRawSleepBlocks(store: store, ids: rawIds, from: lo, to: hi))
        let computed = Self.dedupBlocks(await unionRawSleepBlocks(store: store, ids: rawComputedIds, from: lo, to: hi))
        let offsetSec = TimeZone.current.secondsFromGMT()
        let blocks = (imported + computed).compactMap { s -> SleepStageTotals.HistoryBlock? in
            let start = s.effectiveStartTs, end = s.endTs
            guard end > start else { return nil }
            let mid = start + (end - start) / 2
            let dayKey = AnalyticsEngine.dayString(mid, offsetSec: offsetSec)
            return SleepStageTotals.HistoryBlock(start: start, end: end, dayKey: dayKey)
        }
        return SleepStageTotals.habitualMidsleepSec(blocks, offsetSec: offsetSec)
    }

    // MARK: - Coach-facing reads restored from the Noop Aura line
    //
    // Dropped when this file resolved to upstream during the v11.7 merge; the coach engine and
    // `SleepWindowSettledness` read all four.

    /// The same history blocks `habitualMidsleepSec` builds, factored out so a second habitual-time
    /// question does not re-derive them by copy. Same all-registered-WHOOP source set as
    /// `allSleepSessions`, or a removed/replaced strap's retained nights would not teach the selector.
    private func sleepHistoryBlocks(days: Int, offsetSec: Int) async -> [SleepStageTotals.HistoryBlock]? {
        guard let store = await ensureStore() else { return nil }
        let now = Int(Date().timeIntervalSince1970)
        let lo = now - days * 86_400, hi = now + 86_400
        let rawIds = rawPhysiologyReadIds(store: store)
        let rawComputedIds = rawComputedReadIds(store: store)
        let imported = Self.dedupBlocks(await unionRawSleepBlocks(store: store, ids: rawIds, from: lo, to: hi))
        let computed = Self.dedupBlocks(await unionRawSleepBlocks(store: store, ids: rawComputedIds, from: lo, to: hi))
        return (imported + computed).compactMap { s -> SleepStageTotals.HistoryBlock? in
            let start = s.effectiveStartTs, end = s.endTs
            guard end > start else { return nil }
            let mid = start + (end - start) / 2
            let dayKey = AnalyticsEngine.dayString(mid, offsetSec: offsetSec)
            return SleepStageTotals.HistoryBlock(start: start, end: end, dayKey: dayKey)
        }
    }

    /// The wearer's learned habitual WAKE (local time-of-day seconds), from the same history and the
    /// same longest-block-per-day rule as `habitualMidsleepSec(days:)`. nil during the cold start.
    ///
    /// Read by the coach to judge whether last night's recorded wake is so far off the wearer's own
    /// pattern that the window should be doubted rather than planned on (`SleepWindowSettledness`).
    func habitualWakeSec(days: Int = 4000) async -> Int? {
        let offsetSec = TimeZone.current.secondsFromGMT()
        guard let blocks = await sleepHistoryBlocks(days: days, offsetSec: offsetSec) else { return nil }
        return SleepStageTotals.habitualWakeSec(blocks, offsetSec: offsetSec)
    }

    /// Timestamp of the newest raw HR sample stored across the imported sources, or nil when empty.
    ///
    /// The coverage EDGE, which is what tells a truncated sleep window apart from a real early wake: a
    /// night whose end coincides with this has been cut off by an unfinished offload rather than by the
    /// wearer waking up.
    func latestHRSampleTs() async -> Int? {
        guard let store = await ensureStore() else { return nil }
        return await unionLatestHRSampleTs(store: store)
    }

    /// Every locally stored source that has points for a metric key. Unlike the small fixed source list
    /// used by individual screens, this is intentionally open-ended so a coach can discover data from a
    /// future importer (or an existing third-party import) without an app update.
    func metricSources(key: String) async -> [String] {
        guard let store = await ensureStore() else { return [] }
        return (try? await store.metricSources(key: key)) ?? []
    }

    /// Source-neutral local metric inventory, used by the coach to decide which bounded analysis is
    /// relevant. It contains availability metadata only, never the metric readings themselves.
    func metricCatalog() async -> [MetricCatalogEntry] {
        guard let store = await ensureStore() else { return [] }
        return (try? await store.metricCatalog()) ?? []
    }

    /// Hand-correct a night's bed (onset) and/or wake (end) time. `detectedStartTs` is the immutable
    /// detected key; the corrected onset is stored in `startTsAdjusted` so the key never moves (the
    /// recompute guard + daily override keep matching on it). The merged session list carries no source
    /// deviceId (same reason as the journal reads below), so this applies under BOTH the imported and
    /// computed sources , only the namespace that holds the night updates; the other is a no-op.
    ///
    /// Stages are **re-derived from the raw streams** for the corrected `[newStartTs, newEndTs]` window
    /// via `SleepStager.stageSession` , so extending a boundary recovers real
    /// stages instead of a fabricated "awake" block. Only when the night has no raw data (an imported
    /// night) does it fall back to reshaping the stored summary (`SleepWindowReclip`). Refreshes so the
    /// hero re-reads the corrected night immediately.
    ///
    /// `fellAsleep` / `wokeUp` (both or neither) set the asleep window inside the in-bed one, and
    /// `stageMinutes` the minutes inside it (nil keeps the staged minutes). The night is then rebuilt by
    /// `SleepNightEdit.timeline` and marked hand-set, so the post-sync re-stage leaves it as typed.
    ///
    /// False when nothing was saved: no store, a refused window, a night no source holds any more (a sync can
    /// find it again under another start), or a failed write. The sheet then says so.
    @discardableResult
    func editSleepTimes(detectedStartTs: Int, oldEndTs: Int, storedStagesJSON: String?,
                        newStartTs: Int, newEndTs: Int, fellAsleep: Int? = nil, wokeUp: Int? = nil,
                        stageMinutes: SleepStageTotals.Minutes? = nil) async -> Bool {
        guard let store = await ensureStore() else { return false }
        // #940 belt-and-braces: never persist a future-ending or inverted corrected window, whatever
        // the UI sent. The editor's own guards (past-bounded bed picker + cross-midnight auto-correct
        // + the disjoint confirm) should make this unreachable; it is the last line so no client
        // misbehaviour can write a phantom night the display merge cannot render.
        guard let window = SleepEditGuard.clampedEditWindow(
            start: newStartTs, end: newEndTs, now: Int(Date().timeIntervalSince1970)) else { return false }
        let (safeStartTs, safeEndTs) = window
        // Re-derive stages from the raw streams for the corrected window; fall back to reshaping the
        // stored summary when the strap has no dense data there yet. The fallback fires for a genuine
        // imported night (no strap data at all) AND for the transient case where the user edits BEFORE
        // a sync has imported this window , the latter then self-heals on the next post-sync
        // `analyzeRecent` (see `selfHealEditedStages`), which re-derives the real stages once raw lands.
        var stagesJSON = await restageFromRaw(start: safeStartTs, end: safeEndTs)
            ?? SleepWindowReclip.reclip(stagesJSON: storedStagesJSON, sessionStart: detectedStartTs,
                                        oldEnd: oldEndTs, newStart: safeStartTs, newEnd: safeEndTs)
        var handSet = false
        if let fellAsleep, let wokeUp {
            let fell = min(max(fellAsleep, safeStartTs), safeEndTs), woke = min(max(wokeUp, fell), safeEndTs)
            let template = AnalyticsEngine.decodeStages(stagesJSON)
            let target = stageMinutes ?? SleepNightEdit.minutes(in: template, from: fell, to: woke)
            if let night = SleepNightEdit.timeline(template: template, inBed: safeStartTs, fellAsleep: fell,
                                                   wokeUp: woke, outOfBed: safeEndTs, target: target) {
                stagesJSON = AnalyticsEngine.encodeStages(night)
                handSet = true
            }
        }
        // Apply to the source that actually OWNS this block, resolved against every namespace the Sleep
        // tab can display (computed precedence preserved by ordering). Stop at the first source that
        // matched, so a coincidental same-startTs row in another namespace never takes a second edit —
        // and, unlike the old computed-then-active pair, a night under the canonical source is reached.
        var saved = false
        for ownerDeviceId in sleepOwnerIds {
            let changed = (try? await store.applySleepEdit(
                deviceId: ownerDeviceId, detectedStartTs: detectedStartTs,
                newStartTs: safeStartTs, newEndTs: safeEndTs, stagesJSON: stagesJSON,
                stagesHandSet: handSet)) ?? 0
            if changed > 0 { saved = true; break }
        }
        guard saved else { return false }
        await refresh(changedSince: Date(timeIntervalSince1970: TimeInterval(min(detectedStartTs, safeStartTs))))
        return true
    }

    /// Undo every hand edit of a night ("Reset to measured"). A night first edited by this build gets its
    /// measured end and stages back from the store; an older edit kept nothing, so its stages are
    /// re-staged from the strap over its window, and the next recompute refreshes the rest. False when no
    /// edited night was found or the write failed.
    func resetSleepEdit(detectedStartTs: Int, endTs: Int) async -> Bool {
        guard let store = await ensureStore() else { return false }
        let restaged = await restageFromRaw(start: detectedStartTs, end: endTs)
        var saved = false
        for ownerDeviceId in sleepOwnerIds {
            let changed = (try? await store.resetSleepEdit(deviceId: ownerDeviceId, detectedStartTs: detectedStartTs,
                                                           stagesJSON: restaged)) ?? 0
            if changed > 0 { saved = true; break }
        }
        guard saved else { return false }
        await refresh(changedSince: Date(timeIntervalSince1970: TimeInterval(detectedStartTs)))
        return true
    }

    /// Delete ONE sleep session: the `editSleepTimes` path minus the re-stage/re-insert, so the user can
    /// clear a misread or spurious night and the day recomputes as if it were never recorded (#68; Android
    /// parity `WhoopRepository.deleteSleepSession`). `detectedStartTs` is the immutable detected key
    /// (`startTs`); `endTs` is the night's span, recorded in the tombstone so the engine's overlap test
    /// suppresses a re-detected onset that drifts second-to-second.
    ///
    /// Two durable effects, mirroring the workout-dismiss path:
    ///  1. delete the row from whichever namespace OWNS it: try the computed source first, fall back to
    ///     the imported `deviceId` only when no computed row matched, exactly as `editSleepTimes` applies
    ///     its edit (the merged session list carries no source deviceId, so we resolve the owner here and
    ///     never delete a coincidental same-startTs row in the other namespace);
    ///  2. persist a `dismissedSleep` span in UserDefaults so the next `analyzeRecent` re-detection doesn't
    ///     simply regenerate the night: the engine's sleep guard now skips any re-detected session
    ///     overlapping a dismissed span (just as the dismissed-WORKOUT spans hide a re-derived bout).
    /// Refreshes so the hero re-reads without the deleted night immediately.
    /// Returns the snapshot needed to UNDO the delete (the deleted row + which namespace owned it), or nil
    /// when no row matched. #65: a DETECTED night is tombstoned so `analyzeRecent` does not silently
    /// re-detect + re-insert it; a user-created/edited (`userEdited`) night is deleted WITHOUT a tombstone
    /// (it is never re-detected, so it needs no suppression). The undo re-inserts the snapshot into its
    /// ORIGINAL namespace and lifts the tombstone.
    @discardableResult
    func deleteSleepSession(detectedStartTs: Int, endTs: Int) async -> SleepDeletionSnapshot? {
        guard let store = await ensureStore() else { return nil }
        // Snapshot the owning row BEFORE deleting, resolving the owner exactly as the delete does below:
        // computed source first, imported deviceId as the fallback. A one-second-wide window around the
        // immutable detected key uniquely identifies the row (the key never moves).
        let snapshot = await ownedSleepRowSnapshot(store: store, detectedStartTs: detectedStartTs)
        // Record the durable tombstone ONLY for a DETECTED night. A `userEdited` row (a hand-corrected
        // night or a manually-added nap) is never re-detected, so suppressing its window would needlessly
        // block a real future night that happens to overlap it.
        if DismissedSleepSpans.writesTombstoneOnDelete(userEdited: snapshot?.session.userEdited ?? false) {
            dismissedSleepSpans = DismissedSleepSpans.adding(startTs: detectedStartTs, endTs: endTs,
                                                             to: dismissedSleepSpans)
        }
        // Delete from the same union of possible owners the Sleep tab reads from, first match wins —
        // so a night under the canonical source (post strap re-add) is actually removed, not no-op'd.
        for ownerDeviceId in sleepOwnerIds {
            let deleted = (try? await store.deleteSleepSession(
                deviceId: ownerDeviceId, startTs: detectedStartTs)) ?? 0
            if deleted > 0 { break }
        }
        await refresh(changedSince: Date(timeIntervalSince1970: TimeInterval(detectedStartTs)))
        return snapshot
    }

    /// Read the single owned sleep row for `detectedStartTs`, resolving the namespace exactly as
    /// `deleteSleepSession` does (computed first, imported fallback). Returns the row plus the owning
    /// deviceId so undo can restore it into that same namespace.
    private func ownedSleepRowSnapshot(store: WhoopStore, detectedStartTs: Int) async -> SleepDeletionSnapshot? {
        func row(_ deviceId: String) async -> CachedSleepSession? {
            let rows = (try? await store.sleepSessions(deviceId: deviceId,
                                                       from: detectedStartTs, to: detectedStartTs,
                                                       limit: 4)) ?? []
            return rows.first { $0.startTs == detectedStartTs }
        }
        // Capture the per-epoch motion + band-state series alongside the row (they live in the same
        // sleepSession row but NOT on CachedSleepSession), so undo can re-persist them after the upsert.
        // Deleting the row drops those columns, so without this a userEdited night's Deep Timeline motion
        // + Band Sleep State tracks vanish on undo (Android preserves them). (#65 parity.)
        func snapshot(_ session: CachedSleepSession, owner: String) async -> SleepDeletionSnapshot {
            let motion = try? await store.sessionMotion(deviceId: owner, sessionStart: detectedStartTs)
            let sleepState = try? await store.sessionSleepState(deviceId: owner, sessionStart: detectedStartTs)
            return SleepDeletionSnapshot(session: session, ownerDeviceId: owner, endTs: session.endTs,
                                         motion: motion ?? nil, sleepState: sleepState ?? nil)
        }
        // Same owner union as the edit/delete paths, so the undo snapshot records the row's REAL owner
        // (including the canonical source) instead of guessing computed-or-active.
        for ownerDeviceId in sleepOwnerIds {
            if let session = await row(ownerDeviceId) {
                return await snapshot(session, owner: ownerDeviceId)
            }
        }
        return nil
    }

    /// Durable "user deleted this night" tombstones as "startTs:endTs" strings, persisted in UserDefaults
    /// (the macOS `CachedSleepSession` lives in the WhoopStore Journal file, which this layer must not
    /// extend with a new table , the same reason dismissed WORKOUT spans live here, not in the DB). The
    /// re-detector in `IntelligenceEngine.analyzeRecent` consults `dismissedSleepWindows` so a deleted
    /// night that re-detects stays gone. Pure token/window logic lives in `DismissedSleepSpans` (the
    /// swift-test-reachable twin of Android's `DismissedSleepGuard`). (#65/#68; Android twin: the
    /// `dismissedSleep` Room table.)
    private var dismissedSleepSpans: [String] {
        get { UserDefaults.standard.stringArray(forKey: Repository.dismissedSleepDefaultsKey) ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: Repository.dismissedSleepDefaultsKey) }
    }

    /// UserDefaults key holding the dismissed-sleep spans (see `dismissedSleepSpans`).
    static let dismissedSleepDefaultsKey = "sleep.dismissedSessions"

    /// Parsed dismissed-sleep windows for the engine's re-detection guard. Malformed / non-positive-width
    /// entries are dropped so a corrupt value can never hide everything (mirrors `WorkoutSource`'s parser).
    func dismissedSleepWindows() -> [(start: Int, end: Int)] {
        DismissedSleepSpans.windows(from: dismissedSleepSpans)
    }

    /// What the engine leaves out of a day's sleep: deleted nights and time marked "This wasn't sleep".
    func sleepSkipWindows() -> [(start: Int, end: Int)] {
        dismissedSleepWindows() + NotSleepMarks.windows
    }

    /// "This wasn't sleep": mark the window as awake. Nothing is deleted; the stored night stays and only
    /// stops showing. The caller re-scores so the day's figures follow.
    func markNotSleep(start: Int, end: Int, source: String) async {
        NotSleepMarks.add(start: start, end: end, source: source)
        await refresh(changedSince: Date(timeIntervalSince1970: TimeInterval(start)))
    }

    /// Lift a mark: the stored night shows again at once; the caller re-scores.
    func unmarkNotSleep(start: Int, end: Int) async {
        NotSleepMarks.remove(start: start, end: end)
        await refresh(changedSince: Date(timeIntervalSince1970: TimeInterval(start)))
    }

    /// The nights shown on the pages: everything stored, less what the wearer marked as not sleep.
    static func shownSleeps(_ sleeps: [CachedSleepSession]) -> [CachedSleepSession] {
        let marks = NotSleepMarks.windows
        guard !marks.isEmpty else { return sleeps }
        return sleeps.filter { !NotSleepMarks.covers(start: $0.startTs, end: $0.endTs, marks: marks) }
    }

    /// The user's deleted-sleep windows for the "Deleted sleep windows" management list (#65 escape hatch):
    /// each with its parsed window so the UI can render "d MMM, HH:mm-HH:mm" + an "Allow re-detection"
    /// action. Ordered newest-first by end-time.
    func dismissedSleepManagementWindows() -> [(start: Int, end: Int)] {
        dismissedSleepWindows().sorted { $0.end > $1.end }
    }

    /// Remove a tombstone by its window (#65 "Allow re-detection" / expiry escape hatch): the night
    /// regenerates from raw on the next `analyzeRecent` for a computed night. Imported nights cannot be
    /// re-created (there is no raw to re-derive); the caller shows that honest caption.
    func allowSleepReDetection(startTs: Int, endTs: Int) async {
        dismissedSleepSpans = DismissedSleepSpans.removing(startTs: startTs, endTs: endTs,
                                                           from: dismissedSleepSpans)
    }

    /// Manually ADD a missed sleep session , typically a daytime NAP the detector didn't pick up (#508).
    /// Stages it from the raw streams over `[startTs, endTs]` (exactly the editing path's `restageFromRaw`),
    /// falling back to a single "awake" block when the strap has no dense data there yet , the post-sync
    /// self-heal then swaps in real stages once the raw lands. Written under the COMPUTED source as its OWN
    /// separate session row with `userEdited = 1`, so the recompute overlap guard preserves it and it is
    /// NEVER folded into the night's main sleep (which would mislabel awake daytime as light sleep). Purely
    /// additive , `insertManualSleepSession` no-ops if a session already exists at that exact onset.
    func addManualNap(startTs: Int, endTs: Int) async {
        // #940 belt-and-braces (same rule as editSleepTimes): a manually-added session can't end in
        // the future or invert; a future nap would otherwise own the tab's newest day as an
        // all-awake phantom exactly like the bad edit did. The clamped end is used verbatim.
        guard let store = await ensureStore(),
              let window = SleepEditGuard.clampedEditWindow(
                  start: startTs, end: endTs, now: Int(Date().timeIntervalSince1970)) else { return }
        let (safeStartTs, safeEndTs) = window
        // Stage from raw over the chosen window; fall back to a single awake block when the strap has no
        // dense data there yet (the self-heal re-stages once raw arrives). A nap's efficiency is the asleep
        // fraction of the staged window; nil for the fallback (no real stages yet).
        let stagesJSON = await restageFromRaw(start: safeStartTs, end: safeEndTs)
            ?? AnalyticsEngine.encodeStages([StageSegment(start: safeStartTs, end: safeEndTs, stage: "wake")])
        let efficiency = sleepEfficiency(fromStagesJSON: stagesJSON)
        _ = try? await store.insertManualSleepSession(
            deviceId: computedDeviceId, startTs: safeStartTs, endTs: safeEndTs,
            efficiency: efficiency, stagesJSON: stagesJSON)
        await refresh(changedSince: Date(timeIntervalSince1970: TimeInterval(safeStartTs)))
    }

    /// Asleep fraction (light+deep+rem ÷ total in-bed) of a segment-array `stagesJSON`, or nil when the
    /// JSON is the fallback awake-only block / unparseable. Used to seed a manually-added nap's efficiency
    /// so its hypnogram footer reads sensibly before the next recompute re-derives it. (#508)
    private func sleepEfficiency(fromStagesJSON json: String?) -> Double? {
        guard let json, let data = json.data(using: .utf8),
              let arr = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else { return nil }
        var asleep = 0.0, total = 0.0
        for seg in arr {
            guard let s = (seg["start"] as? NSNumber)?.intValue,
                  let e = (seg["end"] as? NSNumber)?.intValue,
                  let stage = seg["stage"] as? String, e > s else { continue }
            let dur = Double(e - s)
            total += dur
            if stage != "wake" && stage != "awake" { asleep += dur }
        }
        return total > 0 && asleep > 0 ? asleep / total : nil
    }

    /// Re-derive stages from the raw streams for `[start, end]` (read under the strap `deviceId`),
    /// returning the encoded `stagesJSON`, or `nil` when the strap does NOT densely cover the window ,
    /// i.e. there isn't enough worn-night data to stage (a couple of stray samples must not trigger a
    /// degenerate `stageSession` that overwrites a good breakdown). ~1 motion sample / 2 min is the floor;
    /// with no motion, heart rate in ~1 minute of every 2 stages the window without gravity.
    /// Extracted from `editSleepTimes` so the post-sync self-heal reuses the exact density gate +
    /// staging. Stages OFF the main actor , Repository is `@MainActor` and a multi-hour window is tens of
    /// thousands of samples, which would otherwise freeze the UI.
    private func restageFromRaw(start: Int, end: Int) async -> String? {
        guard let store = await ensureStore() else { return nil }
        // Wide enough for the night model in the time merge (`NightTimesMix`: 2 h before, 3 h after).
        let lo = start - 2 * 3_600, hi = end + 3 * 3_600
        let grav = (try? await store.gravitySamples(deviceId: deviceId, from: lo, to: hi, limit: 200_000)) ?? []
        let inWindowGravity = grav.lazy.filter { $0.ts >= start && $0.ts <= end }.count
        let windowSeconds = max(1, end - start)
        let densityFloor = max(20, windowSeconds / 120)
        let motionDense = inWindowGravity >= densityFloor
        let hr = (try? await store.hrSamples(deviceId: deviceId, from: lo, to: hi, limit: 200_000)) ?? []
        if !motionDense {
            // No motion (a 5/MG whose history offload stopped keeps only live heart rate and R-R): stage from
            // heart rate when it covers about one minute in two. Minutes, not samples, so a 1 Hz stream with a
            // long dropout cannot pass on its count. Without this the edit kept the reclip, which calls every
            // minute the old window never covered awake. WHOOP straps only: a ring or a band brings its own
            // stages, which the reclip keeps.
            guard deviceId == Self.whoopSource || deviceId.hasPrefix("whoop-") else { return nil }
            let hrMinutes = Set(hr.lazy.filter { $0.ts >= start && $0.ts <= end }
                .map { $0.ts / SleepStager.hrOnlyEpochS }).count
            guard hrMinutes >= densityFloor else { return nil }
        }
        let rr = (try? await store.rrIntervals(deviceId: deviceId, from: lo, to: hi, limit: 200_000)) ?? []
        // Same provenance refusal as the nightly scan (`IntelligenceEngine`): an Oura ring's respiration
        // rows are its own per-window RATE stored as instrumentation, not the ~1 Hz raw ADC waveform this
        // stager reads, so they never reach a re-stage either. See `OuraRespScale.forScoring`.
        let resp = OuraRespScale.forScoring(
            (try? await store.respSamples(deviceId: deviceId, from: lo, to: hi, limit: 200_000)) ?? [],
            deviceId: deviceId)
        if !motionDense {
            // The V2 stager with no gravity, as the day scan stages a heart-rate-only night
            // (`SleepStager.hrOnlySessions`). V2 even when the V2 switch is off: V1 needs the gravity spine, and
            // the motion-aware wake pass has nothing to read.
            let segs = await Task.detached(priority: .utility) {
                SleepStagerV2.stageSession(start: start, end: end, grav: [], hr: hr, rr: rr, resp: resp)
            }.value
            return AnalyticsEngine.encodeStages(segs)
        }
        let useMotionAwareWake = PuffinExperiment.motionAwareWakeEnabled
        // Steps and skin feed the night model in the time merge as well as the motion-aware wake pass.
        let steps = (try? await store.stepSamples(deviceId: deviceId, from: lo, to: hi, limit: 200_000)) ?? []
        let skin = (try? await store.skinTempSamples(deviceId: deviceId, from: lo, to: hi, limit: 200_000)) ?? []
        let family = IntelligenceEngine.skinTempFamily(forOwner: deviceId, devices: pairedDevices(store: store))
        let phone = PhoneUse.intervals(from: lo, to: hi), phoneLong = PhoneUse.lockedUse(from: lo, to: hi)
        // Which staging engine re-stages this window (Settings → Experimental · Sleep staging). The flag is
        // **default ON** (#277 promoted V2 over V1; #351 extended it to every strap family), so unless the
        // user has explicitly turned it OFF this re-stages with the cardiorespiratory recipe `SleepStagerV2`;
        // turning it off falls back to V1 `SleepStager`. Read once here off the actor; the switch is purely
        // which engine runs over the already-detected window — detection is identical either way.
        // (V7 Pillar 3b)
        let useV2 = PuffinExperiment.experimentalSleepV2Enabled
        // The strap's own sleep state, as the nightly scan reads it. Empty on a WHOOP 4.0: a no-op there.
        let bandSleepState = ((try? await store.sleepStateSamples(deviceId: deviceId, from: lo, to: hi)) ?? [])
            .map { (ts: $0.ts, state: $0.state) }
        let alarmRings = await AlarmRings.heard(store: store, deviceId: deviceId, from: lo, to: hi)
        let segs = await Task.detached(priority: .utility) {
            // The nightly scan's steps, the time merge included (`AnalyticsEngine.restageWindow`).
            AnalyticsEngine.restageWindow(start: start, end: end, grav: grav, hr: hr, rr: rr, resp: resp,
                                          steps: steps, skinTemp: skin, band: bandSleepState,
                                          alarmRings: alarmRings, phone: phone, phoneLong: phoneLong,
                                          family: family, useV2: useV2, useMotionAwareWake: useMotionAwareWake)
        }.value
        return AnalyticsEngine.encodeStages(segs)
    }

    /// Self-heal pass for the edit-races-sync bug. A night edited BEFORE the strap sync imported its raw
    /// streams got fabricated `SleepWindowReclip` stages (a trailing "awake" block) at edit time, and the
    /// `userEdited` flag then froze that breakdown against every later sync. Here , invoked from
    /// `analyzeRecent`, which runs after each sync backfill , we re-derive stages from the now-available
    /// raw over each edited night's LOCKED bounds and rewrite the stage breakdown ONLY, never the user's
    /// bed/wake correction. Idempotent: a night already staged from raw re-derives to the same JSON
    /// (equality-skip, no write); a night edited-too-early heals the moment its raw arrives; a true
    /// imported night (raw never dense) is left untouched (`restageFromRaw` returns nil). Reads/writes the
    /// COMPUTED source , the same one `analyzeRecent` reads edited rows from. Returns the (possibly
    /// refreshed) edited rows so the caller recomputes daily aggregates from the corrected stages.
    func selfHealEditedStages(from windowStart: Int, to windowEnd: Int) async -> [CachedSleepSession] {
        guard let store = await ensureStore() else { return [] }
        func editedRows() async -> [CachedSleepSession] {
            ((try? await store.sleepSessions(deviceId: computedDeviceId, from: windowStart,
                                             to: windowEnd, limit: 100_000)) ?? [])
                .filter { $0.userEdited }
        }
        let edited = await editedRows()
        guard !edited.isEmpty else { return [] }
        var healed = false
        for row in edited {
            // Re-derive over the LOCKED corrected window (effective onset → wake). Skip when the raw
            // isn't dense yet, or when the result already matches what's stored (steady state , no write).
            guard let newJSON = await restageFromRaw(start: row.effectiveStartTs, end: row.endTs),
                  newJSON != row.stagesJSON else { continue }
            let n = (try? await store.updateSleepStages(deviceId: computedDeviceId,
                                                        detectedStartTs: row.startTs,
                                                        stagesJSON: newJSON)) ?? 0
            if n > 0 { healed = true }
        }
        return healed ? await editedRows() : edited
    }

    // MARK: - Metric explorer reads (generic substrate)

    /// Daily series for any metric key from a given source ("my-whoop" / "apple-health").
    /// When `source` is the canonical WHOOP id, UNION the active strap so a series stored under a re-added
    /// strap's id ("whoop-<uuid>") still surfaces alongside the canonical history (deduped per day, active
    /// strap wins). Other sources (apple-health / xiaomi-band / lab-book) read that source verbatim.
    ///
    /// #833/v7.7.2: `fullHistory` is a full-range sentinel. When true the read spans the whole recordable
    /// epoch ("0000-01-01" ... "9999-12-31", the same literals `dataVolumeSnapshot` uses) REGARDLESS of
    /// `days`; when false (the default) `days` is honoured exactly as before, so every existing caller (all
    /// default `fullHistory: false`, keep `days: 4000`) is byte-identical. The per-source pages window their
    /// genuine reloads with `days` and force full range only for their ALL view via this flag.
    func series(key: String, source: String, days: Int = 4000, fullHistory: Bool = false) async -> [(day: String, value: Double)] {
        guard let store = await ensureStore() else { return [] }
        let now = Date()
        let from = fullHistory ? "0000-01-01" : Self.dayString(now.addingTimeInterval(-Double(days) * 86_400))
        let to = fullHistory ? "9999-12-31" : Self.dayString(now.addingTimeInterval(86_400))
        let pts: [MetricPoint]
        if source == canonicalDeviceId {
            pts = await unionMetricSeries(store: store, key: key, from: from, to: to)
        } else {
            pts = (try? await store.metricSeries(deviceId: source, key: key, from: from, to: to)) ?? []
        }
        return pts.map { ($0.day, $0.value) }
    }

    // MARK: - Deep Timeline (full-day full-resolution viewer , #575/#574/#582)
    //
    // The Deep Timeline draws a single metric across a zoomable time window at the resolution the zoom
    // demands: a whole day reads COARSE SQL buckets (a worn 24h is ~86k 1 Hz HR rows , drawing all of
    // them is the #1 risk, so we never load raw at day scale), while a zoomed-in window reads the RAW
    // per-second rows so the user can inspect real beats. The adaptive choice lives here in the read
    // layer (NOT the view) so the chart only ever receives ~targetPoints points regardless of zoom.

    /// A metric the Deep Timeline can plot. HR is the always-present hero (adaptively downsampled);
    /// the rest are lower-frequency raw-sample streams shown where the strap offloaded them.
    enum TimelineMetric: String, CaseIterable, Identifiable, Sendable {
        case hr, hrv, spo2, skinTemp, respiration, motion, bandSleepState, ouraMovement
        var id: String { rawValue }

        /// User-facing pill label.
        var title: String {
            switch self {
            case .hr: return String(localized: "Heart Rate")
            // #803: the .hrv series is a TRAILING-WINDOW rMSSD moving across the session (HRVAnalyzer
            // .rollingRmssd), not one opaque "HRV" figure and not raw R-R ms. Label it honestly so the
            // pill names what the chart actually plots.
            case .hrv: return String(localized: "Windowed rMSSD")
            case .spo2: return "SpO₂"
            case .skinTemp: return String(localized: "Skin Temp")
            case .respiration: return String(localized: "Respiration")
            case .motion: return String(localized: "Motion")
            // #175: the strap's OWN band sleep_state track (0 wake/1 still/2 asleep/3 up), shown as a
            // distinct stepped track alongside the derived hypnogram. This is the band's reported state,
            // NOT a stage NOOP trusts as truth — the pill names it "Band Sleep State" so it can't be
            // mistaken for the derived stages.
            case .bandSleepState: return String(localized: "Band Sleep State")
            // The Oura ring's OWN per-window motion: seconds of movement in each ~30 s window (0x47,
            // OURA_MOTION events). An honest ACTIVITY signal — NOT gravity magnitude (the ring sends no
            // continuous gravity) and NEVER a step count. Empty for a WHOOP strap. Labelled "Movement" so
            // it can't be mistaken for the derived stages or for steps.
            case .ouraMovement: return String(localized: "Movement")
            }
        }
    }

    /// One Deep-Timeline read: the plotted points plus whether they came from raw seconds or coarse
    /// buckets (the view shows the resolution honestly) and the bucket width used.
    struct TimelineSeries: Sendable {
        var points: [TrendPoint]
        var isRaw: Bool
        var bucketSeconds: Int
        static let empty = TimelineSeries(points: [], isRaw: false, bucketSeconds: 0)
    }

    /// Pure adaptive-resolution decision: the bucket width (seconds) to read for a `[from, to]` window
    /// that should yield ABOUT `targetPoints` points. A bucket of 1 means "read raw per-second rows".
    ///
    /// span/targetPoints is the natural bucket width; we floor it at 1 s (raw) and round to a friendly
    /// step so adjacent zoom levels share bucket edges (no shimmer while panning). The whole point: a
    /// day-scale window (≈86 400 s) at ~600 target points picks a coarse ~150 s bucket (never raw), while
    /// a few-minute zoom drops to bucket 1 and reads the real seconds. Static + pure so it's unit-testable
    /// without a store or a clock.
    nonisolated static func timelineBucketSeconds(spanSeconds: Int, targetPoints: Int) -> Int {
        let span = max(1, spanSeconds)
        let target = max(1, targetPoints)
        let ideal = span / target
        guard ideal > 1 else { return 1 }      // zoomed in enough that raw seconds already fit the budget
        // Snap up to a friendly step so neighbouring zoom levels reuse bucket boundaries.
        let steps = [2, 5, 10, 15, 30, 60, 120, 300, 600, 1800, 3600]
        for s in steps where s >= ideal { return s }
        return steps.last!
    }

    /// The trailing-window width (seconds) for the #803 windowed-rMSSD `.hrv` series, chosen from the
    /// visible span: a tight 2-minute rMSSD when zoomed in so short autonomic swings show, widening with
    /// the span (capped at 10 min) so a whole-night/day view stays a readable line rather than a jagged
    /// per-2-min trace. ~1/30 of the span, clamped to [120 s, 600 s]. Pure + static so it's unit-testable.
    nonisolated static func hrvRollingWindowSec(spanSeconds: Int) -> Int {
        let span = max(1, spanSeconds)
        return min(600, max(120, span / 30))
    }

    /// The plausible range for a SINGLE-CHANNEL SpO2 reading plotted as a percentage. Its ONLY job is to
    /// exclude the mis-scaled `dc_raw` magnitudes (-1016 … 11,709,098), which it does by three orders of
    /// magnitude. It is deliberately NOT a clamp to 100.
    ///
    /// ⚠️ WHY THE UPPER BOUND IS 110, AND WHY THAT IS A KNOWN OPEN QUESTION, NOT A JUSTIFIED CHOICE: on a
    /// real Gen 3 capture the `0x6F` channel spans 81–106 and **47 % of its 22,516 samples read above
    /// 100** (peak at 103–104). Those are genuinely `0x6F` — the sidecar's `unit` tag proves it, and only
    /// 208 `dc_raw` rows land in that band — so they are not contamination. But real SpO2 CANNOT exceed
    /// 100 %, and open_oura's own pipeline clamps its computed SpO2 to [85, 100]
    /// (`docs/spo2-calibration.md`, tag `0x8b` path). So a smooth distribution peaking at 103–104 points
    /// at an un-modelled offset/transform in NOOP's `0x6F` decode, NOT at real overshoot. Clamping here
    /// would HIDE that discrepancy behind a flat line at 100; keeping the bound at 110 leaves it visible
    /// while still excluding the mis-scaled channel. Revisit once the `0x6F` scale is pinned.
    ///
    /// Derived from `AnalyticsEngine.spo2SingleChannelPlausible` (the canonical bounds, queue 11a)
    /// rather than redefining them — same 50...110 range, kept in one place.
    nonisolated static let spo2SingleChannelPlausible = Double(AnalyticsEngine.spo2SingleChannelPlausible.lowerBound)...Double(AnalyticsEngine.spo2SingleChannelPlausible.upperBound)

    /// One SpO2 sample → the value the Deep Timeline plots, or nil to skip the sample.
    ///
    /// TWO SOURCE SHAPES share this one table and metric:
    /// - **Two-channel (WHOOP 4.0 v24)**: red AND IR optical ADCs. There is no calibrated % (#166), so the
    ///   honest proxy is the unitless `red / ir` ratio — unchanged behaviour.
    /// - **Single-channel (Oura ring)**: the ring reports ONE SpO2 channel, so it was stored
    ///   in `red` and leaves `ir = 0` — an unread channel, never a fabricated second reading. The old code
    ///   computed the ratio and dropped every `ir <= 0` row, which silently discarded **100 %** of an Oura
    ///   ring's SpO2 (18,688 rows on the reporting device) and drew an empty chart with no explanation
    ///   (the #623 "unsupported strap" notice only fires for the 5.0 family, so a ring got no notice either).
    ///   For these the reading itself is the value: a real overnight capture (2026-08-01) shows the ring's
    ///   `raw` channel clustering at 95–105, i.e. already a genuine %SpO2, not an ADC needing calibration.
    ///
    /// RANGE GATE, single-channel only: the `unit` tag that distinguishes the ring's true-percentage `raw`
    /// channel from its wildly different-scale `dc_raw` perfusion channel is NOT persisted (`spo2Sample`
    /// stores only red/ir), so rows banked before that split was fixed are indistinguishable except by
    /// magnitude — the reporting device holds values from -1016 to 11,709,098 alongside real ones. Gating
    /// to `spo2SingleChannelPlausible` keeps every genuine reading and drops the mis-scaled ones, so one
    /// legacy outlier cannot flatten the whole chart's y-axis. This is a DISPLAY gate on a metric that is
    /// never scored; it changes no stored row, and the same idiom already guards temp (20–45 °C) and HR
    /// (0–300 bpm) at their decoders. The two-channel ratio path is deliberately NOT gated (a ratio has no
    /// comparable physiological range), so WHOOP output is byte-identical.
    nonisolated static func spo2TimelineValue(red: Int, ir: Int) -> Double? {
        guard ir <= 0 else { return Double(red) / Double(ir) }   // two-channel: unchanged ratio proxy
        let v = Double(red)
        return spo2SingleChannelPlausible.contains(v) ? v : nil
    }

    /// Deep-Timeline read facade. Returns ~`targetPoints` points for `metric` over `[from, to]` from
    /// `source` (defaults to the user's own strap), choosing raw seconds vs coarse buckets adaptively so
    /// the chart never draws ~86k points (the #575 day-scale risk). HR rides the existing COALESCE reads
    /// (`hrBuckets`/`hrSamples`) so a PPG-only WHOOP 5 day still renders its ppgHrSample series (#156/#172)
    /// , at day scale `hrBuckets` averages PPG into its buckets, and zoomed-in `hrSamples` returns the raw
    /// PPG-derived seconds; neither is empty for a PPG-only night. Other metrics read their raw sample
    /// tables (low frequency, no 86k risk) and bin to the same bucket grid when zoomed out.
    func timelineSeries(metric: TimelineMetric, from: Int, to: Int,
                        targetPoints: Int = 600, source: String? = nil) async -> TimelineSeries {
        guard to > from, let store = await ensureStore() else { return .empty }
        // Default (no explicit source) → the complete worn WHOOP timeline: active, every registered prior
        // strap, then canonical history. An explicit per-source page still reads that source verbatim.
        let unionIds: [String] = source.map { [$0] } ?? rawPhysiologyReadIds(store: store)
        let bucket = Self.timelineBucketSeconds(spanSeconds: to - from, targetPoints: targetPoints)
        let isRaw = bucket <= 1

        if metric == .hr {
            // The default timeline is the heart rate the wearer wore: the Fitbit fills what the straps left
            // empty (`wornHrSamples`).
            let fitbit = source == nil ? [Self.fitbitHealthSource] : []
            // Both HR paths COALESCE measured + ppgHrSample (#156) , preserved by delegating to the
            // store reads rather than re-querying. Day scale → SQL-aggregated buckets; zoomed-in → raw.
            if isRaw {
                // Read each source's raw seconds (off the WhoopStore actor), then hand the union to the
                // pure helper on a utility task so the dedup + sort + map (up to 200k 1 Hz rows) runs OFF
                // the main actor and can't beach-ball a dense day. Mirrors `restageFromRaw`.
                var perId: [[HRSample]] = []
                for id in unionIds {
                    perId.append((try? await store.hrSamples(deviceId: id, from: from, to: to, limit: 200_000)) ?? [])
                }
                var minuteFill: [HRSample] = []
                for id in fitbit {
                    minuteFill += (try? await store.hrSamples(deviceId: id, from: from, to: to, limit: 200_000)) ?? []
                }
                let points = await Task.detached(priority: .utility) { [perId, minuteFill] in
                    Self.dedupSortRawHr(perId + [Self.uncoveredMinutes(minuteFill, by: perId.flatMap { $0 })])
                }.value
                return TimelineSeries(points: points, isRaw: true, bucketSeconds: 1)
            }
            var byStart: [Int: HRBucket] = [:]
            for id in unionIds + fitbit {
                for b in (try? await store.hrBuckets(deviceId: id, from: from, to: to, bucketSeconds: bucket)) ?? [] where byStart[b.ts] == nil { byStart[b.ts] = b }
            }
            return TimelineSeries(points: byStart.values.sorted { $0.ts < $1.ts }.map {
                TrendPoint(date: Date(timeIntervalSince1970: TimeInterval($0.ts)), value: $0.bpm)
            }, isRaw: false, bucketSeconds: bucket)
        }

        // Non-HR streams: read raw rows (these tables are far sparser than 1 Hz HR, so a day's worth is
        // safe to load) and, when zoomed out, downsample to the bucket grid for a clean line. The reads
        // run here (each `timelineRawMetric` awaits the store actor); the dedup + sort + downsample over
        // the union is handed to a utility task so it runs OFF the main actor on a dense window. Mirrors
        // `restageFromRaw`.
        // #938: resolve each source id's strap family ONCE (skin-temp raw→°C is family-specific: 5/MG
        // centidegrees vs a 4.0 v24 raw ADC). Cheap registry snapshot; a positively-identified 4.0 maps to
        // `.whoop4`, everything else (5/MG, imports, unknown) to `.whoop5` — the prior /100 behaviour.
        let familyById = Self.skinTempFamilies(store: store, ids: unionIds)
        var perId: [[TrendPoint]] = []
        for id in unionIds {
            perId.append(await timelineRawMetric(metric: metric, store: store, source: id,
                                                 family: familyById[id] ?? .whoop5, from: from, to: to))
        }
        let points = await Task.detached(priority: .utility) {
            Self.dedupSortDownsampleRaw(perId, isRaw: isRaw, bucketSeconds: bucket)
        }.value
        guard !points.isEmpty else { return TimelineSeries(points: [], isRaw: isRaw, bucketSeconds: bucket) }
        return TimelineSeries(points: points, isRaw: isRaw, bucketSeconds: isRaw ? 1 : bucket)
    }

    /// Map each device id to the strap family that wrote its rows (#938), for the family-aware skin-temp
    /// raw→°C conversion. Reads the registry ONCE; the model-label → family mapping (and the `.whoop5`
    /// fallback for unknowns) lives in `DeviceFamily.forRegistryDevice` (#171, #1086). Best-effort: an unreadable
    /// registry yields an empty map, so every caller falls back to `.whoop5`.
    private static func skinTempFamilies(store: WhoopStore, ids: [String]) -> [String: DeviceFamily] {
        let devices = (try? DeviceRegistryStore(dbQueue: store.registryWriter).all()) ?? []
        var out: [String: DeviceFamily] = [:]
        for id in ids {
            let d = devices.first(where: { $0.id == id })
            // A non-WHOOP device (nil) shares the non-4.0 raw→°C branch, so it coalesces to `.whoop5` —
            // the exact scale it got before; brand-awareness just stops it *claiming* to be a WHOOP (#1086).
            out[id] = DeviceFamily.forRegistryDevice(model: d?.model, brand: d?.brand) ?? .whoop5
        }
        return out
    }

    /// Raw points for a non-HR timeline metric, mapped to display units (skin temp → °C DEVICE-FAMILY-AWARE
    /// via `skinTempCelsius`: 5/MG centidegrees (#156), WHOOP 4.0 v24 @76 tenths (gdorgian/aura#6); HRV → per-RR
    /// instantaneous from RR ms; respiration/SpO₂/motion as the stored signal). Empty when the strap
    /// offloaded nothing for the window. `family` is the strap that wrote `source`'s rows.
    private func timelineRawMetric(metric: TimelineMetric, store: WhoopStore, source: String,
                                   family: DeviceFamily, from: Int, to: Int) async -> [TrendPoint] {
        switch metric {
        case .hr:
            return []   // handled by the caller's HR path
        case .hrv:
            // #803: plot a TRAILING-WINDOW rMSSD that MOVES across the session, not raw R-R ms mislabelled
            // "HRV". Read the R-R rows (low frequency, safe to load for a window) and hand them to
            // HRVAnalyzer.rollingRmssd (the SAME range + Malik ectopic filtering the nightly path uses), so
            // each point is an honest windowed rMSSD (ms). A sparse/artifact-heavy window emits nothing
            // rather than a noisy spike. The `to - from` span chooses the window width: a 2-min rMSSD for a
            // zoomed-in look, widening with the visible span so a day-scale view stays readable. The thinning
            // stride keeps a 1 Hz R-R stream from emitting a point per beat.
            let activeWhoop5 = (try? await store.isWhoop5RRSource(deviceId: deviceId)) ?? true
            let rr = (try? await store.rrIntervals(deviceId: source, from: from, to: to, limit: 200_000,
                unlabelledAliasOfWhoop5: activeWhoop5 && source == Self.whoopSource)) ?? []
            let window = Self.hrvRollingWindowSec(spanSeconds: to - from)
            // rollingRmssd + the map over its output run OFF the main actor (mirrors the HR branch's
            // Task.detached in `timelineSeries`): only the already-read Sendable `rr` rows cross in.
            return await Task.detached(priority: .utility) {
                HRVAnalyzer.rollingRmssd(rr: rr, windowSec: window, stepSec: max(1, window / 8))
                    .map { Self.timelinePoint($0.ts, $0.rmssd) }
            }.value
        case .spo2:
            // Two-channel (WHOOP) → the honest raw red/IR ratio proxy; single-channel (Oura) → the reading
            // itself. See `spo2TimelineValue(red:ir:)` for why, and for the range gate.
            let s = (try? await store.spo2Samples(deviceId: source, from: from, to: to, limit: 200_000)) ?? []
            // The up-to-200k-row conversion runs OFF the main actor; only the Sendable `s` rows cross in.
            return await Task.detached(priority: .utility) {
                s.compactMap { row in
                    Self.spo2TimelineValue(red: row.red, ir: row.ir).map { Self.timelinePoint(row.ts, $0) }
                }
            }.value
        case .skinTemp:
            let s = (try? await store.skinTempSamples(deviceId: source, from: from, to: to, limit: 200_000)) ?? []
            return await Task.detached(priority: .utility) {
                // #938: family-aware raw→°C — 5/MG centidegrees (raw/100, #156), 4.0 v24 tenths. A 4.0 row stored
                // before the @76 fix is no temperature and is not plotted.
                s.compactMap { row in
                    skinTempCelsius(raw: row.raw, family: family).map { Self.timelinePoint(row.ts, $0) }
                }
            }.value
        case .respiration:
            // Only an Oura ring's own per-window RATE in milli-bpm (0x6A instrumentation) is plotted,
            // scaled back to breaths/min by `OuraRespScale`. A WHOOP's rows are a 4.0's @80 control word,
            // not breathing: rows stored before it stopped being banked would plot as ~3,000 br/min.
            guard OuraRespScale.isRingRateStream(deviceId: source) else { return [] }
            let s = (try? await store.respSamples(deviceId: source, from: from, to: to, limit: 200_000)) ?? []
            return await Task.detached(priority: .utility) {
                s.map { Self.timelinePoint($0.ts, OuraRespScale.displayValue(raw: $0.raw, deviceId: source)) }
            }.value
        case .motion:
            // Gravity vector magnitude as a coarse movement signal (1 g at rest).
            let s = (try? await store.gravitySamples(deviceId: source, from: from, to: to, limit: 200_000)) ?? []
            // The sqrt-per-row magnitude over up to 200k gravity rows runs OFF the main actor.
            return await Task.detached(priority: .utility) {
                s.map { Self.timelinePoint($0.ts, ($0.x * $0.x + $0.y * $0.y + $0.z * $0.z).squareRoot()) }
            }.value
        case .bandSleepState:
            // #175: the strap's OWN band sleep_state (0 wake/1 still/2 asleep/3 up) as a stepped track. Read
            // the raw per-record stream (far sparser than 1 Hz HR, safe to load a day) and plot the 0-3 code
            // VERBATIM. Empty when the strap never reported it (a WHOOP 4.0, or a not-yet-offloaded window),
            // which the view renders as its honest "nothing here" state — never a fabricated flat line.
            let s = (try? await store.sleepStateSamples(deviceId: source, from: from, to: to)) ?? []
            return await Task.detached(priority: .utility) {
                s.map { Self.timelinePoint($0.ts, Double($0.state)) }
            }.value
        case .ouraMovement:
            // The ring's OWN per-window motion from OURA_MOTION events (0x47, movement-gated): plot
            // `motion_seconds` (0 when still, up to 31 s of movement in the ~30 s window). An honest
            // activity track, NEVER scored and NEVER a step count; empty for a WHOOP strap (no such events).
            let evs = (try? await store.events(deviceId: source, from: from, to: to, limit: 200_000)) ?? []
            return await Task.detached(priority: .utility) {
                evs.compactMap { e -> TrendPoint? in
                    guard e.kind == "OURA_MOTION",
                          let ms = e.payload["motion_seconds"]?.intValue else { return nil }
                    return Self.timelinePoint(e.ts, Double(ms))
                }
            }.value
        }
    }

    /// Build a `TrendPoint` from a unix-seconds `ts` + value. `nonisolated static` so the per-row
    /// timeline conversions can run inside `Task.detached` off the main actor (captures no self/actor state).
    nonisolated static func timelinePoint(_ ts: Int, _ v: Double) -> TrendPoint {
        TrendPoint(date: Date(timeIntervalSince1970: TimeInterval(ts)), value: v)
    }

    /// Mean-bin an already-loaded raw point series onto a `bucketSeconds` grid (floor(ts/bucket)*bucket),
    /// ascending. The in-process twin of `hrBuckets` for the non-HR streams. Pure + static so it's testable.
    nonisolated static func downsampleToBuckets(_ points: [TrendPoint], bucketSeconds: Int) -> [TrendPoint] {
        let bucket = max(1, bucketSeconds)
        guard !points.isEmpty else { return [] }
        var sums: [Int: (sum: Double, n: Int)] = [:]
        for p in points {
            let key = (Int(p.date.timeIntervalSince1970) / bucket) * bucket
            let acc = sums[key] ?? (0, 0)
            sums[key] = (acc.sum + p.value, acc.n + 1)
        }
        return sums.keys.sorted().map { key in
            let acc = sums[key]!
            return TrendPoint(date: Date(timeIntervalSince1970: TimeInterval(key)),
                              value: acc.sum / Double(acc.n))
        }
    }

    /// Pure off-main post-processing for the zoomed-in (raw) HR Deep-Timeline path. Takes the per-source
    /// reads (`hrSamples` already ran off the WhoopStore actor) and does the heavy dedup + sort + map that
    /// would otherwise run on `@MainActor` and beach-ball a dense day (up to 200k 1 Hz rows). Dedup is
    /// "first id wins per ts" (active strap first in `unionIds`), then ascending by ts, then mapped to
    /// `TrendPoint`. Identical semantics to the in-line version it replaced. `nonisolated static` so it's
    /// callable from a `Task.detached` and unit-testable off the actor.
    nonisolated static func dedupSortRawHr(_ perId: [[HRSample]]) -> [TrendPoint] {
        var byTs: [Int: HRSample] = [:]
        for samples in perId {
            for s in samples where byTs[s.ts] == nil { byTs[s.ts] = s }
        }
        return byTs.values.sorted { $0.ts < $1.ts }.map {
            TrendPoint(date: Date(timeIntervalSince1970: TimeInterval($0.ts)), value: Double($0.bpm))
        }
    }

    /// Pure off-main post-processing for the non-HR raw Deep-Timeline path. Takes the per-source raw point
    /// arrays (`timelineRawMetric` already ran its store reads), dedups by ts across the union (first id
    /// wins, preserving each source's read order), sorts ascending, and either returns the raw points
    /// (`isRaw`) or mean-bins them onto the `bucketSeconds` grid. Identical semantics to the in-line
    /// version it replaced , moved off `@MainActor` so a dense multi-hour window can't freeze the UI.
    /// `nonisolated static` so it's callable from a `Task.detached` and unit-testable off the actor.
    nonisolated static func dedupSortDownsampleRaw(_ perId: [[TrendPoint]], isRaw: Bool,
                                                   bucketSeconds: Int) -> [TrendPoint] {
        var raw: [TrendPoint] = []
        var seenTs = Set<Int>()
        for points in perId {
            for p in points {
                let ts = Int(p.date.timeIntervalSince1970)
                if seenTs.insert(ts).inserted { raw.append(p) }
            }
        }
        raw.sort { $0.date < $1.date }
        if isRaw { return raw }
        return downsampleToBuckets(raw, bucketSeconds: bucketSeconds)
    }

    // MARK: - Cross-source resolver (PR#196)

    /// Product-facing daily series for a metric across every COMPATIBLE source, freshest-wins. Use this
    /// on surfaces where the user expects the best available signal (Compare/Insights/Stress/Explore/
    /// Today); use `series(key:source:)` where a single source must be honoured verbatim. Precedence is
    /// explicit per `sourceCandidates`: imported WHOOP > NOOP-computed > declared-compatible Apple Health.
    /// #833/v7.7.2: `fullHistory` forces the full recordable epoch ("0000-01-01" ... "9999-12-31")
    /// regardless of `days`; false (the default) honours `days` exactly as before, so existing callers are
    /// byte-identical.
    func resolvedSeries(key: String, source preferredSource: String, days: Int = 4000, fullHistory: Bool = false,
                        followOwners: Bool = true) async -> MetricSeriesResolution {
        let now = Date()
        let from = fullHistory ? "0000-01-01" : Self.dayString(now.addingTimeInterval(-Double(days) * 86_400))
        let to = fullHistory ? "9999-12-31" : Self.dayString(now.addingTimeInterval(86_400))
        return await resolvedSeries(key: key, source: preferredSource, from: from, to: to, followOwners: followOwners)
    }

    /// Exact-window variant used when a UI needs a known historical day (for example Charge carry).
    /// This avoids guessing a relative lookback and keeps the same source precedence as the public
    /// trailing-window resolver.
    func resolvedSeries(
        key: String,
        source preferredSource: String,
        from: String,
        to: String,
        followOwners: Bool = true
    ) async -> MetricSeriesResolution {
        let candidates = Self.sourceCandidates(forKey: key, preferredSource: preferredSource,
                                               actualWhoopSource: deviceId)
        guard let store = await ensureStore() else {
            return MetricSeriesResolution(requestedSource: preferredSource, candidates: candidates, points: [], readFailed: true)
        }

        // First candidate wins per day; later candidates only fill days no earlier one covered.
        var byDay: [String: ResolvedMetricPoint] = [:]
        // Each device's own first point per day, for a day Today takes from a later device.
        var byGroupDay: [String: [String: ResolvedMetricPoint]] = [:]
        var readFailed = false
        // A night's core comes from the device that holds the night, never from the next one in line. SpO₂ and
        // breathing are outside it: a night's device that did not record them
        // passes them to the next device.
        var nightOwner: [String: String] = [:]
        let computedSources: Set<String> = [deviceId + "-noop", Self.whoopSource + "-noop"]
        for candidate in candidates {
            let read = await resolvedRows(store: store, candidate: candidate, from: from, to: to)
            readFailed = readFailed || read.failed
            let group = Self.deviceGroup(candidate.source)
            for row in read.rows {
                let point = ResolvedMetricPoint(day: row.day, value: row.value,
                                                source: candidate.source, sourceKey: candidate.key)
                if Self.takesDay(point, from: byDay[row.day], key: key, computedSources: computedSources) { byDay[row.day] = point }
                if byGroupDay[group]?[row.day] == nil { byGroupDay[group, default: [:]][row.day] = point }
            }
            for day in read.nightDays where nightOwner[day] == nil {
                nightOwner[day] = group
            }
        }
        // The device Today takes the day's measure from (`measureOwners`, where a partial night falls to the next
        // device) goes before the first in line.
        // `followOwners` false reads one device's own readings whole, as `combinedSeries` needs to match devices.
        let dayOwned = Self.dayFigureKeys.contains(key) ? dayOwnersByDay : [:]
        let owned = followOwners ? SourceOrder.measure(forKey: key).flatMap({ measureOwnersByDay[$0] }) ?? dayOwned : [:]
        for (day, group) in owned {
            if let own = byGroupDay[group]?[day] { byDay[day] = own }
            if nightOwner[day] != nil { nightOwner[day] = group }
        }
        // A day the strap kept its history locked, as `StepsSource.apply` counts it on Today. With the strap alone
        // chosen, the phone is no candidate and nothing changes.
        if followOwners, key == "steps" || key == "steps_est" {
            for (day, mark) in heldStepDays {
                guard let own = byDay[day], Self.deviceGroup(own.source) == SourceOrder.strap,
                      let phone = byGroupDay[Self.appleHealthSource]?[day],
                      HeldSteps.phone(phone.value, insteadOf: own.value, mark: mark) != nil else { continue }
                byDay[day] = phone
            }
            for (day, steps) in stepGapDays {
                guard let own = byDay[day], own.sourceKey == "steps", own.value > 0,
                      Self.deviceGroup(own.source) == SourceOrder.strap else { continue }
                byDay[day] = ResolvedMetricPoint(day: day, value: own.value + Double(steps),
                                                 source: own.source, sourceKey: own.sourceKey)
            }
        }
        let points = byDay.values
            .filter { point in nightOwner[point.day].map { $0 == Self.deviceGroup(point.source) } ?? true }
            .sorted { $0.day < $1.day }
        return MetricSeriesResolution(requestedSource: preferredSource, candidates: candidates, points: points, readFailed: readFailed)
    }

    /// One day of a measure combined across devices: the value shown, the source it came from, and, when it
    /// was matched onto the main device's scale, what that device itself measured.
    struct CombinedPoint: Equatable {
        let day: String
        let value: Double
        let source: String
        var measured: Double? = nil
        /// Another device's reading on its own scale: it shares too few nights with the main device to be matched,
        /// as after a switch with no overlap.
        var ownScale = false
    }

    /// A measure as one line across every device. Each day comes from the top device that
    /// recorded it (`resolvedSeries`). For a measure `DeviceMatch` covers, another device's days are brought
    /// onto the main device's scale once the two share enough nights. A device that cannot be matched keeps its
    /// own values (`ownScale`); `dropUnmatched` keeps those only before or after the main device's days, so a
    /// switch with no overlap carries the line on and a few nights of
    /// another device never sit inside the main device's line on another scale.
    func combinedSeries(key: String, days: Int = 4000, fullHistory: Bool = false,
                        dropUnmatched: Bool = false) async -> (points: [CombinedPoint], readFailed: Bool) {
        let combined = await resolvedSeries(key: key, source: Self.whoopSource, days: days, fullHistory: fullHistory)
        let all = combined.points.map { CombinedPoint(day: $0.day, value: $0.value, source: $0.source) }
        guard let kind = DeviceMatch.kind(forKey: key) else { return (all, combined.readFailed) }
        let groups = Set(all.map { Self.deviceGroup($0.source) })
        guard let main = SourceOrder.order(for: .nights).first(where: groups.contains) else { return (all, combined.readFailed) }
        let mainValues = Dictionary(all.filter { Self.deviceGroup($0.source) == main }.map { ($0.day, $0.value) },
                                    uniquingKeysWith: { _, last in last })
        var readFailed = combined.readFailed
        var matches: [String: DeviceMatch] = [:]
        for group in groups where group != main {
            // The other device's own readings, including the nights the main device won, which are the ones
            // the match is learned from.
            let own = await resolvedSeries(key: key, source: group, days: days, fullHistory: fullHistory,
                                           followOwners: false)
            readFailed = readFailed || own.readFailed
            let values = Dictionary(own.points.map { ($0.day, $0.value) }, uniquingKeysWith: { _, last in last })
            matches[group] = DeviceMatch.fit(main: mainValues, other: values, kind: kind)
        }
        let mainDays = mainValues.keys.sorted()
        let points = all.compactMap { point -> CombinedPoint? in
            let group = Self.deviceGroup(point.source)
            guard group != main else { return point }
            guard let match = matches[group] else {
                if dropUnmatched, let first = mainDays.first, let last = mainDays.last,
                   point.day >= first, point.day <= last { return nil }
                var own = point
                own.ownScale = true
                return own
            }
            return CombinedPoint(day: point.day, value: match.apply(point.value), source: point.source,
                                 measured: point.value)
        }
        return (points, readFailed)
    }

    /// The devices the Sources page lists: the strap when one is paired or its days are here, then every wearable
    /// that holds days, in fill order, a Fitbit once whatever carried its days. Someone without a strap never sees
    /// a strap row.
    func devicesWithData() async -> [String] {
        guard let store = await ensureStore() else { return [] }
        let paired = pairedDevices(store: store).contains { $0.id == deviceId }
        var strapHasDays = paired
        if !strapHasDays { strapHasDays = !(await unionDailyMetrics(store: store, from: "0000-01-01", to: "9999-12-31")).isEmpty }
        if !strapHasDays { strapHasDays = !(await unionComputedDailyMetrics(store: store, from: "0000-01-01", to: "9999-12-31")).isEmpty }
        var out = strapHasDays ? [SourceOrder.strap] : []
        for source in Self.historyFillSources where !out.contains(Self.deviceGroup(source)) {
            if let rows = try? await store.dailyMetrics(deviceId: source, from: "0000-01-01", to: "9999-12-31"),
               !rows.isEmpty { out.append(Self.deviceGroup(source)) }
        }
        return out
    }

    /// For each measure of the Sources page, the device that supplied its newest reading in the last two weeks,
    /// picked the same way Today picks it (`measureOwners`: "nights", "spo2", "breathing" → device group).
    func latestMeasureSources() async -> [SourceOrder.Measure: String] {
        guard let store = await ensureStore() else { return [:] }
        let now = Date()
        let from = Self.dayString(now.addingTimeInterval(-14 * 86_400)), to = Self.dayString(now.addingTimeInterval(86_400))
        let strap = Self.mergeDaily(imported: await unionDailyMetrics(store: store, from: from, to: to),
                                    computed: await unionComputedDailyMetrics(store: store, from: from, to: to))
        var imports: [(String, [DailyMetric])] = []
        for source in Self.historyFillSources {
            let rows = (try? await store.dailyMetrics(deviceId: source, from: from, to: to)) ?? []
            if !rows.isEmpty { imports.append((source, rows)) }
        }
        let owners = Self.measureOwners(strap: strap, imports: Self.wearableDeviceDays(imports), nights: SourceOrder.order(for: .nights),
                                        spo2: SourceOrder.order(for: .spo2), breathing: SourceOrder.order(for: .breathing))
        return owners.compactMapValues { byDay in byDay.max { $0.key < $1.key }?.value }
    }

    /// The active strap's brand ("WHOOP"), for naming its readings; nil when the registry has no row for it.
    func activeDeviceBrand() async -> String? {
        guard let store = await ensureStore() else { return nil }
        return pairedDevices(store: store).first(where: { $0.id == deviceId })?.brand
    }

    /// Read one candidate's rows for the window: its metricSeries, plus the matching DailyMetric column
    /// for any day the metricSeries doesn't carry (a Bluetooth-only WHOOP 5 user has values in the daily
    /// columns but not the long-format series). Ascending by day.
    ///
    /// The DailyMetric read uses a +1-day upper buffer (`Self.dayAfter(to)`). A night is keyed on its LOCAL
    /// WAKE day, so the row backing the SELECTED day's Rest can sort on the day AFTER the caller's `to`
    /// (a just-after-midnight wake, or a UTC+ user whose wake-day rolls a calendar day ahead of the
    /// requested bound). Without the buffer that banked row was excluded and Today fell back to the latest
    /// historical Rest (#614). The buffer only WIDENS the daily read; `byDay`'s metricSeries-first
    /// precedence is unchanged, so an imported series point still wins its day. Mirrors Android
    /// WhoopRepository.resolvedRows.
    /// Whether a later candidate's point takes a day: only an empty day, or for steps a day held by a strap's computed
    /// zero (`<strap>-noop`), which is a strap that banked no step data that day, not a day of no steps: a later
    /// reading with a count takes it. A real strap count still wins its day.
    nonisolated static func takesDay(_ point: ResolvedMetricPoint, from held: ResolvedMetricPoint?, key: String,
                                     computedSources: Set<String>) -> Bool {
        guard let held else { return true }
        return (key == "steps" || key == "steps_est") && computedSources.contains(held.source)
            && held.value <= 0 && point.value > 0
    }

    func resolvedRows(store: WhoopStore, candidate: MetricSourceCandidate,
                             from: String, to: String) async -> (rows: [(day: String, value: Double)], failed: Bool,
                                                                 nightDays: Set<String>) {
        let metricRows = try? await store.metricSeries(deviceId: candidate.source, key: candidate.key,
                                                        from: from, to: to)
        var byDay = Dictionary((metricRows ?? []).map { ($0.day, $0.value) }, uniquingKeysWith: { _, last in last })
        // Both store queries use inclusive day bounds. Advancing 9999-12-31 yields a five-digit
        // year, which sorts before every modern YYYY-MM-DD key and hides all daily-column history.
        let dailyRead = try? await store.dailyMetrics(deviceId: candidate.source, from: from, to: to)
        if let dailyRows = dailyRead {
            // An import's calories are its measured active energy; the strap's are a worn-time total.
            let energySources = Self.historyFillSources.contains(candidate.source)
                ? DayEnergy.Sources(activeKcalDays: Set(dailyRows.map(\.day)))
                : DayEnergy.Sources(wornSecondsByDay: strapWornSecondsByDay)
            for row in dailyRows where byDay[row.day] == nil {
                if let value = Self.dailyColumn(key: candidate.key, day: row, energySources: energySources) {
                    byDay[row.day] = value
                }
            }
        }
        // The days this source holds any part of a night: a night value of its own series, or a daily row
        // with sleep or an overnight measure. `resolvedSeries` gives each night to one device by these.
        let nightDays = Self.oneDeviceNightKeys.contains(candidate.key)
            || Self.oneDeviceNightKeys.contains(Self.strapKey(candidate.key))
            ? Set((metricRows ?? []).map(\.day)).union((dailyRead ?? []).filter(\.hasNight).map(\.day))
            : []
        return (byDay.keys.sorted().compactMap { day in byDay[day].map { (day, $0) } }, metricRows == nil || dailyRead == nil,
                nightDays)
    }

    /// The candidate (source, key) pairs to try for `key`, in precedence order, given the user's
    /// `preferredSource`. The strap's real id is `actualWhoopSource` (`deviceId`), so the computed
    /// sibling is `actualWhoopSource + "-noop"`.
    ///  • strap-preferred → [imported strap, computed strap, compatible Apple] (Apple only for vitals
    ///    that have a declared 1:1 mapping);
    ///  • Apple-preferred → [Apple] (+ computed strap ONLY for steps/active_kcal, which the strap
    ///    estimates and Apple may not carry; a Fitbit's sources ONLY for vo2max);
    ///  • any other source → itself only (nutrition/mood are single-source by design).
    static func sourceCandidates(forKey key: String, preferredSource: String,
                                 actualWhoopSource: String, stepsSource: StepsSource = .current,
                                 order: [String]? = nil) -> [MetricSourceCandidate] {
        // The wearer's steps choice (`StepsSource`): the phone alone reads Apple Health's count and nothing else.
        if (key == "steps" || key == "steps_est"), stepsSource == .phone {
            return [MetricSourceCandidate(source: appleHealthSource, key: "steps")]
        }
        let computedSource = actualWhoopSource + "-noop"
        func uniqued(_ cs: [MetricSourceCandidate]) -> [MetricSourceCandidate] {
            var seen = Set<MetricSourceCandidate>(); var out: [MetricSourceCandidate] = []
            for c in cs where !seen.contains(c) { seen.insert(c); out.append(c) }
            return out
        }

        if preferredSource == whoopSource || preferredSource == actualWhoopSource {
            // Active strap first (live/measured wins per day), then the CANONICAL "my-whoop" import, THEN
            // the computed siblings, so history banked under the canonical id before a re-add still
            // resolves (the union model) and imports outrank computed estimates — the documented
            // `imported WHOOP > NOOP-computed` order. The computed sibling used to sit ahead of the
            // canonical import, so after a device re-add (active != canonical) the new strap's computed
            // estimates shadowed richer imported my-whoop history (Swift twin of the ryanbr/noop#240
            // precedence fix). `uniqued` collapses these to one pair per source on a single-device
            // install (active == canonical), so that path is byte-identical. Apple is the final
            // cross-source fallback.
            var candidates = [
                MetricSourceCandidate(source: actualWhoopSource, key: key),
                MetricSourceCandidate(source: whoopSource, key: key),
                MetricSourceCandidate(source: computedSource, key: key),
                MetricSourceCandidate(source: whoopSource + "-noop", key: key),
            ]
            let apple = appleCompatibleKey(forWhoopKey: key).flatMap {
                key == "steps" && stepsSource == .strap ? nil : MetricSourceCandidate(source: appleHealthSource, key: $0)
            }
            // A measure in the Sources order (nights, SpO₂, breathing) is read in that order.
            if let measure = SourceOrder.measure(forKey: key) {
                let strap = candidates
                candidates = []
                for group in order ?? SourceOrder.order(for: measure) {
                    switch group {
                    case SourceOrder.strap: candidates += strap
                    case SourceOrder.fitbit: candidates += fitbitSources.map { MetricSourceCandidate(source: $0, key: key) }
                    case appleHealthSource: if let apple { candidates.append(apple) }
                    default: if historyFillSources.contains(group) { candidates.append(MetricSourceCandidate(source: group, key: key)) }
                    }
                }
                return uniqued(candidates)
            }
            // Imports fill what nothing above covers, in the same order the dashboard merge uses. For steps that
            // is a wearable before the phone: Today's merge fills a day the strap missed from a wearable first and
            // takes the phone's count only where none is left (`StepsSource.apply`), so the history agrees with it.
            let imports = historyFillSources.map { MetricSourceCandidate(source: $0, key: key) }
            let phone = apple.map { [$0] } ?? []
            candidates += key == "steps" || key == "steps_est" ? imports + phone : phone + imports
            return uniqued(candidates)
        }
        if preferredSource == appleHealthSource {
            var candidates = [MetricSourceCandidate(source: appleHealthSource, key: key)]
            // Health Connect is an Apple-equivalent body-metric source (Android only , harmless no-op on
            // iOS/Mac, which never write a "health-connect" series). Kept here so the resolver is
            // byte-identical to Android's, where it makes a Health-Connect-only weight history resolve in
            // Compare (#443). A real Apple export still wins per day; HC fills the rest.
            candidates.append(MetricSourceCandidate(source: healthConnectSource, key: key))
            if noopComputedCanFillAppleMetric(key) {
                candidates.append(MetricSourceCandidate(source: computedSource, key: key))
            }
            // A Fitbit's own VO₂ max fills the days Apple Health has none.
            if key == "vo2max" { candidates += fitbitSources.map { MetricSourceCandidate(source: $0, key: key) } }
            return uniqued(candidates)
        }
        // The Fitbit's own readings: its sources, best first.
        if preferredSource == SourceOrder.fitbit { return fitbitSources.map { MetricSourceCandidate(source: $0, key: key) } }
        // The strap's own readings (`combinedSeries` reads each device by its group): its live, imported and
        // computed rows, nothing from another device.
        if preferredSource == SourceOrder.strap {
            return uniqued([actualWhoopSource, whoopSource, computedSource, whoopSource + "-noop"]
                .map { MetricSourceCandidate(source: $0, key: key) })
        }
        return [MetricSourceCandidate(source: preferredSource, key: key)]
    }

    /// The device a source belongs to: the strap's own rows, its imports and its computed rows are one, and so are
    /// a Fitbit's sources (`fitbitSources`).
    nonisolated static func deviceGroup(_ source: String) -> String {
        if source == SourceOrder.fitbit || fitbitSources.contains(source) { return SourceOrder.fitbit }
        return source == appleHealthSource || historyFillSources.contains(source) ? source : "strap"
    }

    /// One wearable device's days from its sources (`wearableDevices`, best first): each day is the first source's
    /// row that has it, with what that row lacks filled from the others. Oldest first.
    nonisolated static func deviceDays(_ device: [String], _ bySource: [String: [String: DailyMetric]]) -> [DailyMetric] {
        let days = Set(bySource.values.flatMap(\.keys)).sorted()
        return days.compactMap { day in
            device.compactMap { bySource[$0]?[day] }.reduce(nil) { (merged: DailyMetric?, row: DailyMetric) in
                merged.map { $0.fillingNilFields(from: row) } ?? row
            }
        }
    }

    /// The wearables' days (`historyFillSources`, in that order) as devices for the Sources order: a Fitbit's
    /// sources are one `SourceOrder.fitbit` where its first source was, its days from `deviceDays`.
    nonisolated static func wearableDeviceDays(_ bySource: [(String, [DailyMetric])]) -> [(String, [DailyMetric])] {
        asDevices(bySource) { lists in
            deviceDays(fitbitSources, Dictionary(lists.map { source, rows in
                (source, Dictionary(rows.map { ($0.day, $0) }, uniquingKeysWith: { a, _ in a }))
            }, uniquingKeysWith: { a, _ in a }))
        }
    }

    /// The wearables' nights as devices, like `wearableDeviceDays`: a Fitbit's night for a wake day comes from its
    /// best source with one, so a night read from Google and from an export is shown once.
    nonisolated static func wearableDeviceSleeps(_ bySource: [(String, [CachedSleepSession])]) -> [(String, [CachedSleepSession])] {
        asDevices(bySource) { lists in
            var taken = Set<Date>()
            var out: [CachedSleepSession] = []
            for source in fitbitSources {
                let sessions = lists.first { $0.0 == source }?.1 ?? []
                let days = Set(sessions.map(wakeDay)).subtracting(taken)
                out += sessions.filter { days.contains(wakeDay($0)) }
                taken.formUnion(days)
            }
            return out
        }
    }

    /// `bySource` with a Fitbit's sources as one `SourceOrder.fitbit`, where the first of them was, combined by
    /// `fitbit`. Every other source stays as it is.
    private nonisolated static func asDevices<T>(_ bySource: [(String, [T])], fitbit: ([(String, [T])]) -> [T]) -> [(String, [T])] {
        let fitbitLists = bySource.filter { fitbitSources.contains($0.0) }
        var out: [(String, [T])] = []
        for (source, rows) in bySource {
            if !fitbitSources.contains(source) { out.append((source, rows)) }
            else if source == fitbitLists.first?.0 { out.append((SourceOrder.fitbit, fitbit(fitbitLists))) }
        }
        return out
    }

    /// The strap key an Apple Health series key stands for (`resting_hr` → `rhr`), or the key itself.
    nonisolated static func strapKey(_ key: String) -> String {
        switch key {
        case "resting_hr": return "rhr"
        case "asleep_min": return "sleep_total_min"
        case "deep_min": return "sleep_deep_min"
        case "rem_min": return "sleep_rem_min"
        case "core_min": return "sleep_light_min"
        default: return key
        }
    }

    /// The strap keys of a night's core: one night takes them all from one device.
    nonisolated static let oneDeviceNightKeys: Set<String> = ["rhr", "hrv", "skin_temp", "in_bed_min", "sleep_total_min",
                                                              "sleep_deep_min", "sleep_rem_min", "sleep_light_min",
                                                              "sleep_efficiency", "restorative_pct",
                                                              "recovery", "sleep_performance"]

    /// The Apple-Health series key that carries the SAME physiological quantity as a WHOOP key , used
    /// only for the declared-compatible vitals; nil means "no Apple equivalent, don't fall back to it".
    static func appleCompatibleKey(forWhoopKey key: String) -> String? {
        switch key {
        case "rhr":              return "resting_hr"
        case "hrv", "spo2", "resp_rate", "avg_hr", "max_hr", "in_bed_min", "active_kcal", "steps":
            return key
        case "sleep_total_min":  return "asleep_min"
        case "sleep_deep_min":   return "deep_min"
        case "sleep_rem_min":    return "rem_min"
        case "sleep_light_min":  return "core_min"
        default:                 return nil
        }
    }

    /// Whether the NOOP-computed strap source may fill an Apple-preferred metric. Only the two daily
    /// totals the strap genuinely estimates (steps, calories) , never a derived WHOOP score.
    private static func noopComputedCanFillAppleMetric(_ key: String) -> Bool {
        switch key {
        case "steps", "active_kcal": return true
        default:                     return false
        }
    }

    /// The Explore read path (#199). Like `series(key:source:)` but, for the strap source
    /// ("my-whoop"), falls back to the on-device COMPUTED dailies a Bluetooth-only WHOOP 5 user
    /// has (no CSV/Health import) , so Charge/Rest/Effort/Health metrics still resolve. Three layers,
    /// imported-wins per day:
    ///  1. the imported metricSeries under `deviceId` (a real WHOOP export);
    ///  2. the COMPUTED metricSeries under `computedDeviceId` , for keys written there but absent from
    ///     the DailyMetric columns (notably `sleep_performance`, IntelligenceEngine's Rest composite);
    ///  3. the merged daily metrics (`self.days`, imported ∪ computed) for keys with a DailyMetric
    ///     column , the same key→column map InsightsView.dailyOutcome / Android's dailyPick use,
    ///     extended to the full daily column set.
    /// Any OTHER source (apple-health / nutrition-csv / noop-mood) reads only its own series, unchanged.
    /// #833/v7.7.2: `fullHistory` forces the full recordable epoch ("0000-01-01" ... "9999-12-31")
    /// regardless of `days`; false (the default) honours `days` exactly as before, so existing callers are
    /// byte-identical. The flag is forwarded to the non-strap `series(...)` delegation below so every source
    /// path honours it.
    func exploreSeries(key: String, source: String, days: Int = 4000, fullHistory: Bool = false) async -> [(day: String, value: Double)] {
        // Apple Health's VO₂ max with a Fitbit's own on the days it has none, as its sheet shows it.
        if key == "vo2max", source == Self.appleHealthSource {
            return await resolvedSeries(key: key, source: source, days: days, fullHistory: fullHistory).points.map { ($0.day, $0.value) }
        }
        guard source == "my-whoop" else {
            return Self.oneSkinTempScale(key: key, await series(key: key, source: source, days: days, fullHistory: fullHistory))
        }
        guard let store = await ensureStore() else { return [] }
        let now = Date()
        let from = fullHistory ? "0000-01-01" : Self.dayString(now.addingTimeInterval(-Double(days) * 86_400))
        let to = fullHistory ? "9999-12-31" : Self.dayString(now.addingTimeInterval(86_400))

        // day → value, lowest-priority source first; higher-priority sources overwrite per day so a
        // real import always wins over the computed strap value.
        var byDay: [String: Double] = [:]

        // Layer 3 (lowest): merged daily column for keys that have one. `self.days` is the published
        // imported ∪ computed daily cache (parameter `days` is the lookback window, not this).
        for d in self.days where byDay[d.day] == nil {
            if let v = Self.dailyColumn(key: key, day: d, energySources: energySources) { byDay[d.day] = v }
        }
        // A day whose night (or SpO₂, breathing) Settings › Sources takes from another device keeps the merged
        // day's value: the strap's stored series below must not put its own Rest beside the Fitbit's night.
        let elsewhere = Self.daysOwnedElsewhere(key: key, owners: measureOwnersByDay)
        // Layer 2: computed metricSeries (covers sleep_performance, which has no daily column). UNION the
        // active strap's computed sibling + the canonical computed sibling (canonical first so the active
        // strap's value, applied last, wins per day).
        for id in computedReadIds.reversed() {
            for p in (try? await store.metricSeries(deviceId: id, key: key, from: from, to: to)) ?? []
            where !elsewhere.contains(p.day) { byDay[p.day] = p.value }
        }
        // Skin temperature shown as a change keeps the merged day's deviation over an imported temperature.
        let keepsChange = key == "skin_temp" && UnitPrefs.skinTempLead == .deviation
        // Layer 1 (highest): the imported export's metricSeries. UNION active strap + canonical (canonical
        // first so the active strap's value wins per day).
        for id in importedReadIds.reversed() {
            for p in (try? await store.metricSeries(deviceId: id, key: key, from: from, to: to)) ?? []
            where !elsewhere.contains(p.day) && !(keepsChange && byDay[p.day] != nil) { byDay[p.day] = p.value }
        }

        return Self.oneSkinTempScale(key: key, byDay.sorted { $0.key < $1.key }.map { (day: $0.key, value: $0.value) })
    }

    /// #1705: reduce a `skin_temp` window to a single scale; every other key passes through untouched.
    ///
    /// The key is bimodal — a CSV import writes ABSOLUTE °C where the computed layers write a baseline
    /// DEVIATION, so one window can hold both. Every consumer of an Explore series aggregates it
    /// (min/max/mean, the window-over-window delta, the correlation scan), and those are arithmetic
    /// across two scales: on the reported account a few ~34 °C readings lifted a should-be-near-zero
    /// average past a full degree, and the mean then read below 20 so it was labelled Δ°C.
    ///
    /// Applied on BOTH of `exploreSeries`' return paths, deliberately. Today the only `skin_temp`
    /// descriptor is `my-whoop`, so the delegating path is unreachable for it — but a guard that is
    /// correct only because of a fact in another file is how this bug happened in the first place.
    /// `series(day:value:)` is ordered ascending by day, which `dominantKind` relies on.
    private static func oneSkinTempScale(
        key: String,
        _ series: [(day: String, value: Double)]
    ) -> [(day: String, value: Double)] {
        guard key == "skin_temp",
              let keep = SkinTempDisplay.dominantKind(valuesAscendingByDay: series.map(\.value))
        else { return series }
        return series.filter { SkinTempDisplay.kind(of: $0.value) == keep }
    }

    /// Every catalog metric's Explore series at once, memoized — the cross-catalog scan behind the
    /// Explorer's correlation card.
    ///
    /// `MetricExplorerView` ran this scan itself, per screen open, as 59 serial `exploreSeries` calls. On
    /// the `my-whoop` partition (34 of the 60 descriptors) each of those walks `days` for the daily column
    /// and then issues a store range query per entry in `computedReadIds` and `importedReadIds`, so one
    /// open cost on the order of a couple of hundred store reads. The result was cached only in that
    /// view's `@State`, and the data is the same whichever metric you opened — the view merely drops its
    /// own descriptor from the list — so browsing N metric details paid the whole scan N times.
    ///
    /// Keyed on `deviceId` AND `refreshSeq`, not `refreshSeq` alone: `importedReadIds` / `computedReadIds`
    /// are derived from the active strap id, and the only `refreshSeq` bump is inside the merge in
    /// `refresh()`, so a re-point could otherwise change what these reads union without invalidating.
    /// And on `bodySeq`: a first weigh-in adds series without a `refreshSeq` bump.
    ///
    /// Returns `nil` if cancelled, and a cancelled scan is NOT cached — the caller (which checks
    /// `Task.isCancelled` per metric so navigating away mid-scan stops it) must not have a half-filled
    /// catalog frozen in for the rest of the generation.
    ///
    /// DEFAULT WINDOW ONLY. Every entry is `exploreSeries`' default `days`/`fullHistory`, and the key
    /// does not record them, so this cannot serve a caller that wants a different window — it would hand
    /// back the default one and look like it had honoured the request. The correlation sweep is the only
    /// caller and uses the defaults; anything needing `fullHistory` must call `exploreSeries` directly or
    /// this must gain a window-aware key.
    func exploreAllSeries() async -> [String: [(day: String, value: Double)]]? {
        let key = "\(deviceId)|\(refreshSeq)|\(bodySeq)"
        if let cached = exploreAllCache, cached.key == key { return cached.byMetricID }
        var byMetricID: [String: [(day: String, value: Double)]] = [:]
        for descriptor in MetricCatalog.all {
            if Task.isCancelled { return nil }
            byMetricID[descriptor.id] = await exploreSeries(key: descriptor.key, source: descriptor.source)
        }
        exploreAllCache = (key, byMetricID)
        return byMetricID
    }

    /// Backing store for [exploreAllSeries]. Main-actor isolated with the rest of the class, so it needs
    /// no locking; one shared copy replaces the per-view-instance `@State` it supersedes.
    @ObservationIgnored private var exploreAllCache: (key: String, byMetricID: [String: [(day: String, value: Double)]])?

    /// The merged DailyMetric column backing an Explore metric key, for the days the imported/computed
    /// metricSeries doesn't cover (strap-only WHOOP 5 users). Mirrors InsightsView.dailyOutcome and
    /// Android's dailyPick, extended to every Explore "my-whoop" key that maps to a daily column.
    /// Also handles the Apple-compatible sleep aliases (asleep_min / deep_min / rem_min / core_min) the
    /// resolver may request when filling an Apple candidate from its daily columns. Keys with no daily
    /// column (avg_hr / max_hr …) return nil , they resolve from metricSeries only.
    ///
    /// `sleep_performance` (the Rest composite, 0–100) is NOT a stored column: IntelligenceEngine persists
    /// it as a metricSeries point. But a Bluetooth-only WHOOP 5 user , and, crucially, the SELECTED
    /// (just-synced) day before the heavy daily pass has projected the series , has the night's totals
    /// banked on the DailyMetric row while the metricSeries point is still missing. Without this case the
    /// resolver returned no Rest for that day and Today borrowed the latest historical value (#614). Derive
    /// it on the fly from the same banked totals via the single source of truth
    /// `AnalyticsEngine.Rest.composite(daily:)` , the SAME composite the series carries (what
    /// IntelligenceEngine projects) , so the day resolves to its own Rest. Consistency is left to the
    /// scorer's neutral default here (the daily row carries no regularity term). Mirrors Android
    /// WhoopRepository.dailyColumn / RestScorer.restFromDaily.
    ///
    /// Internal + nonisolated (not private) so the pure `EditMergePrecedenceTests` can exercise the #614
    /// derivation directly off the main actor, the same way Android's `internal fun dailyColumn` is
    /// unit-tested. No non-test caller outside this type.
    nonisolated static func dailyColumn(key: String, day d: DailyMetric,
                                        energySources: DayEnergy.Sources = .init()) -> Double? {
        switch key {
        case "recovery":         return d.recovery
        case "hrv":              return d.avgHrv
        case "rhr", "resting_hr": return d.restingHr.map(Double.init)
        case "strain":           return d.strain
        case "resp_rate":        return d.respRateBpm
        case "spo2":             return d.spo2Pct
        case "skin_temp":        return d.skinTempDevC
        case "sleep_total_min", "asleep_min": return d.totalSleepMin
        case "sleep_efficiency": return d.efficiency
        case "sleep_deep_min", "deep_min": return d.deepMin
        case "sleep_rem_min", "rem_min":   return d.remMin
        case "sleep_light_min", "core_min": return d.lightMin
        case "sleep_performance": return AnalyticsEngine.Rest.shownComposite(daily: d)
        // Deep and REM as a share of the time asleep, as the WHOOP export reports it.
        case "restorative_pct":
            guard let total = d.totalSleepMin, total > 0, let deep = d.deepMin, let rem = d.remMin else { return nil }
            return 100 * (deep + rem) / total
        case "steps":            return d.steps.map(Double.init)
        // A strap day's stored calories are a total holding the resting burn; `DayEnergy` reads both kinds.
        case "active_kcal": return DayEnergy.activeKcal(d, sources: energySources, profile: ProfileStore.persistedUserProfile)
        case "energy_kcal": return DayEnergy.totalKcal(d, sources: energySources, profile: ProfileStore.persistedUserProfile)
        default:                 return nil
        }
    }

    /// Which of `catalog`'s metrics hold at least one reading — the question the Explore catalog list asks
    /// to decide which rows get the faint "no data" dot.
    ///
    /// PERF: the list used to answer it by calling `exploreSeries` once PER METRIC and throwing the series
    /// away, keeping only `isEmpty`. That is ~60 full-history reads, each walking `self.days`, building a
    /// dictionary and sorting it on the main actor, to produce 60 booleans. This asks the cheap question
    /// instead: one DISTINCT-key query per source (a handful in total), plus one in-memory pass for the
    /// daily-column layer.
    ///
    /// The source precedence MIRRORS `exploreSeries` / `series` deliberately, or the dots would disagree
    /// with the screens they point at:
    /// - the canonical WHOOP source unions the imported AND computed read ids (`exploreSeries` reads both;
    ///   note `availableKeys` below unions only the imported ones, which is why this does not reuse it);
    /// - the daily-column fallback applies to the WHOOP source ONLY, exactly as `exploreSeries` gates it;
    /// - every other source reads its own key set verbatim.
    ///
    /// One deliberate difference: `metricKeys` has no day window, while the old probe used
    /// `exploreSeries`'s ~11-year default. A metric whose only rows predate that window now reads as
    /// "has data" rather than showing the dot. That can only ever REMOVE a dot, never add a wrong one,
    /// and "we hold readings for this, just very old ones" is the more truthful answer anyway.
    ///
    /// A store that will not open returns every id (i.e. "has data"), matching the old probe's
    /// failures-default-to-no-dot behaviour: a diagnostic dot on every row would read as data loss.
    func nonEmptyMetricIDs(_ catalog: [MetricDescriptor]) async -> Set<String> {
        guard let store = await ensureStore() else { return Set(catalog.map(\.id)) }

        // One DISTINCT-key query per distinct source (the WHOOP one fans out over its read ids).
        var keysBySource: [String: Set<String>] = [:]
        for source in Set(catalog.map(\.source)) {
            var keys = Set<String>()
            if source == canonicalDeviceId {
                for id in importedReadIds + computedReadIds {
                    keys.formUnion((try? await store.metricKeys(deviceId: id)) ?? [])
                }
            } else {
                keys.formUnion((try? await store.metricKeys(deviceId: source)) ?? [])
            }
            keysBySource[source] = keys
        }

        // The merged daily column, which `exploreSeries` layers under the WHOOP series, is handled by the
        // pure half below: in-memory over the already-published `days`, with `contains` short-circuiting
        // on the first day that carries the key — nothing like the 60 full merges it replaces.
        return Self.nonEmptyMetricIDs(catalog, keysBySource: keysBySource, days: days,
                                      whoopSource: canonicalDeviceId)
    }

    /// The decision itself, split out from the queries so it is testable with no store and no app: given
    /// which keys each source holds and the merged daily rows, which catalog ids have data.
    nonisolated static func nonEmptyMetricIDs(_ catalog: [MetricDescriptor],
                                              keysBySource: [String: Set<String>],
                                              days: [DailyMetric],
                                              whoopSource: String = Repository.whoopSource) -> Set<String> {
        Set(catalog.lazy.filter { metric in
            if keysBySource[metric.source]?.contains(metric.key) == true { return true }
            // The daily-column fallback is WHOOP-only, exactly as `exploreSeries` gates it.
            guard metric.source == whoopSource else { return false }
            return days.contains { dailyColumn(key: metric.key, day: $0) != nil }
        }.map(\.id))
    }

    func availableKeys(source: String) async -> [String] {
        guard let store = await ensureStore() else { return [] }
        // For the canonical WHOOP source, UNION the keys present under the active strap too, so a re-added
        // strap's series keys still list alongside the canonical history's. Other sources read verbatim.
        guard source == canonicalDeviceId, deviceId != canonicalDeviceId else {
            return (try? await store.metricKeys(deviceId: source)) ?? []
        }
        var keys = Set<String>()
        for id in importedReadIds { keys.formUnion((try? await store.metricKeys(deviceId: id)) ?? []) }
        return keys.sorted()
    }

    /// Native journal answers live under this dedicated source id. The journal table has no
    /// `source` column (PK is (deviceId, day, question)), so writing native answers under the
    /// imported `deviceId` would let a CSV re-import silently overwrite them , and clears could
    /// then delete imported rows. A separate device id keeps the two streams independent.
    static let journalDeviceId = "noop-journal"

    /// Logged behaviours (imported WHOOP journal ∪ native noop-journal) for correlation insights.
    /// The questions the wearer has merged, as `norm(folded) → target` plus the merge order, refreshed
    /// from the persisted catalog. Cached because every journal read consults it; the catalog is edited
    /// from the UI, which calls `journalAliasesChanged()` below.
    ///
    /// Restored with the fold below: the catalog UI and `JournalMerge` both survived the v11.7 merge, but
    /// this glue did not — leaving a screen that lets someone merge two questions and a reader that
    /// ignored the merge.
    @ObservationIgnored private var journalAliasCache: (map: [String: String], order: [String: Int])?

    func journalAliases() -> (map: [String: String], order: [String: Int]) {
        if let journalAliasCache { return journalAliasCache }
        let items = JournalCatalogStore.persistedItems()
        let fresh = (JournalCatalogStore.aliasMap(items), JournalCatalogStore.aliasOrder(items))
        journalAliasCache = fresh
        return fresh
    }

    /// Called by the catalog UI after a merge / un-merge so the next read folds by the new rule.
    func journalAliasesChanged() {
        journalAliasCache = nil
    }

    /// Answers per question wording, across the imported sources AND the native one — the weight behind
    /// each candidate in the duplicate review. Counted in SQL (`GROUP BY question`).
    func journalQuestionCounts() async -> [String: Int] {
        guard let store = await ensureStore() else { return [:] }
        return (try? await store.journalQuestionCounts(
            deviceIds: importedReadIds + [Self.journalDeviceId])) ?? [:]
    }

    func journalEntries(days: Int = 4000) async -> [JournalEntry] {
        guard let store = await ensureStore() else { return [] }
        let now = Date()
        let from = Self.dayString(now.addingTimeInterval(-Double(days) * 86_400))
        let to = Self.dayString(now.addingTimeInterval(86_400))
        var imported: [JournalEntry] = []
        for id in importedReadIds { imported += (try? await store.journalEntries(deviceId: id, from: from, to: to)) ?? [] }
        let native = (try? await store.journalEntries(deviceId: Self.journalDeviceId,
                                                      from: from, to: to)) ?? []
        // Merged questions are folded HERE, at the one door the journal comes through, so Insights, the
        // coach's pattern analyser and the logging card can never disagree about what counts as one
        // behaviour. Nothing on disk changes — see `JournalMerge.fold` for the precedence rules.
        let aliases = journalAliases()
        return JournalMerge.fold(imported: imported, native: native,
                                 aliases: aliases.map, aliasOrder: aliases.order)
    }

    /// One day's native answers (question → answeredYes) for the logging card's chip state. A
    /// targeted read , the merged list carries no deviceId, so it can't distinguish native rows.
    func nativeJournalAnswers(day: String) async -> [String: Bool] {
        guard let store = await ensureStore() else { return [:] }
        let rows = (try? await store.journalEntries(deviceId: Self.journalDeviceId,
                                                    from: day, to: day)) ?? []
        return Dictionary(rows.map { ($0.question, $0.answeredYes) },
                          uniquingKeysWith: { _, last in last })
    }

    /// One day's native numeric values (question → value) for the logging card's numeric fields.
    /// Only rows that carry a numericValue appear; a plain yes/no answer is absent.
    func nativeJournalNumeric(day: String) async -> [String: Double] {
        guard let store = await ensureStore() else { return [:] }
        let rows = (try? await store.journalEntries(deviceId: Self.journalDeviceId,
                                                    from: day, to: day)) ?? []
        var out: [String: Double] = [:]
        for r in rows { if let v = r.numericValue { out[r.question] = v } }
        return out
    }

    /// Union; the NATIVE row wins per (day, question) , the in-app answer is the user's most recent
    /// explicit action and stays editable, unlike the immutable imported history.
    nonisolated static func mergeJournal(imported: [JournalEntry], native: [JournalEntry]) -> [JournalEntry] {
        var byKey: [String: JournalEntry] = [:]
        for e in imported { byKey[e.day + "\u{1F}" + e.question] = e }
        for e in native { byKey[e.day + "\u{1F}" + e.question] = e }
        return byKey.values.sorted { ($0.day, $0.question) < ($1.day, $1.question) }
    }

    /// Write one native answer (day per the importer's wake-day convention).
    func saveJournalAnswer(day: String, question: String, answeredYes: Bool, notes: String? = nil) async {
        guard let store = await ensureStore() else { return }
        _ = try? await store.upsertJournal(
            [JournalEntry(day: day, question: question, answeredYes: answeredYes, notes: notes)],
            deviceId: Self.journalDeviceId)
        await mirrorJournal(day: day, question: question, answeredYes: answeredYes, value: nil, notes: notes)
    }

    /// Write one native NUMERIC answer (#322): stores the value AND answeredYes=true, so the existing
    /// BehaviorInsights with/without split treats a numeric log as "behaviour occurred" unchanged,
    /// while the value is carried for dose-response. Day per the importer's wake-day convention.
    func saveJournalNumeric(day: String, question: String, value: Double, notes: String? = nil) async {
        guard let store = await ensureStore() else { return }
        _ = try? await store.upsertJournal(
            [JournalEntry(day: day, question: question, answeredYes: true, notes: notes,
                          numericValue: value)],
            deviceId: Self.journalDeviceId)
        await mirrorJournal(day: day, question: question, answeredYes: true, value: value, notes: notes)
    }

    /// Per-question numeric series (question → [day: value]) over the imported ∪ native union, native
    /// winning per (day, question). Only rows that carry a numericValue contribute, so a numeric
    /// journal item ("caffeine mg", "alcohol units") becomes a daily series the effect ranker can
    /// consume the same way it consumes any metric series. Behaviours logged only as yes/no never
    /// appear here (nil numericValue), so this is additive and never perturbs the boolean effects.
    func numericJournalSeries() async -> [String: [String: Double]] {
        let entries = await journalEntries()
        var out: [String: [String: Double]] = [:]
        for e in entries {
            if let v = e.numericValue { out[e.question, default: [:]][e.day] = v }
        }
        return out
    }

    /// Clear one native answer (never touches imported rows , scoped to the dedicated source id).
    func clearJournalAnswer(day: String, question: String) async {
        guard let store = await ensureStore() else { return }
        _ = try? await store.deleteJournal(deviceId: Self.journalDeviceId, day: day, question: question)
        await mirrorJournalCleared(day: day, question: question)
    }

    /// All workouts (WHOOP + Apple Health + manual + grandfathered detected bouts), newest first.
    ///
    /// Legacy detected bouts remain surfaced with an honest "Detected" badge and stay editable,
    /// dismissible and exportable; new scoring passes neither create nor reconcile them (#2187).
    /// Dismissed spans are still filtered HERE so every consumer (Workouts, Today, Coach) preserves the
    /// user's prior "not a workout" decisions and the confirmation card cannot resurrect those windows.
    /// `reconcileHrCap` bounds the DISPLAY-ONLY Avg/Max-HR reconcile at the end of this function (see
    /// `reconcileWorkoutHrWithTrace`). It defaults to that function's own budget, so every existing caller
    /// is unchanged; pass `0` to skip the reconcile entirely, or a small number to spend it only on the rows
    /// a screen actually renders. `reconcileOnly` keeps the same budget but reads only the rows it picks, so a
    /// screen that shows the figures of a few rows gets exactly the values the full reconcile would give them.
    ///
    /// WHY THIS KNOB EXISTS (launch freeze): the reconcile costs one HR-window query PER eligible workout,
    /// and three independent callers run on the launch path — `TodayView` (4000 days), `GoalTrackingEngine`
    /// (365) and `PlanReconciliationCoordinator` (45). On a large library that measured 300 + 263 + 15 = 578
    /// queries before the app was usable, of which SIX were ever displayed: Today renders
    /// `workouts.prefix(6)`, goal tracking reads only `durationS`, and plan matching keys on
    /// (startTs, endTs, sport). Because `WhoopStore` is an actor whose `syncRead` blocks its serial
    /// executor, those queries cannot overlap — a measured ~4.5 s each, and 50 s of pure queueing before a
    /// batch of six trivial reads could even start. The reconcile writes nothing (it rebuilds `WorkoutRow`
    /// values in memory), so skipping it costs only the displayed-vs-stored HR distinction it exists for.
    /// Imported sessions the wearer removed from Aura ("source|startTs"). Kept so the next sync does not bring them
    /// back; the source keeps its copy (a Google Health workout deleted there stayed here).
    static let removedImportsKey = "noop.workouts.removedImports.v1"
    /// The older form of `WorkoutSource.rowToken`, without the sport; the ones already kept still count.
    static func removalToken(_ row: WorkoutRow) -> String { "\(row.source)|\(row.startTs)" }

    /// Hides an imported session in Aura for good, with every copy of it; the sources keep theirs, and no stored
    /// row is deleted.
    func removeImported(_ row: WorkoutRow) { hideCopies(row.merged?.members ?? [row]) }

    func hideCopies(_ rows: [WorkoutRow]) {
        let list = UserDefaults.standard.stringArray(forKey: Self.removedImportsKey) ?? []
        let new = rows.map(WorkoutSource.rowToken).filter { !list.contains($0) }
        guard !new.isEmpty else { return }
        UserDefaults.standard.set(list + new, forKey: Self.removedImportsKey)
    }

    func workoutRows(days: Int = 4000, reconcileHrCap: Int? = nil,
                     reconcileOnly: ((WorkoutRow) -> Bool)? = nil) async -> [WorkoutRow] {
        guard let store = await ensureStore() else { return [] }
        let now = Int(Date().timeIntervalSince1970)
        let lo = now - days * 86_400, hi = now + 86_400
        // UNION every registered WHOOP + canonical (and computed siblings) so workouts banked before a
        // re-add remain visible alongside every retained strap's live workouts.
        // De-dup identical same-source rows that appear under both union ids by natural key (the cross-SOURCE
        // dedup below only collapses strap-vs-Apple twins, not a row present in two strap namespaces).
        var rows: [WorkoutRow] = []
        // Every namespace in one list, shared with `deleteWorkout` so the two cannot disagree about where a
        // row lives. Covers each raw id, its computed `-noop` sibling, Apple Health, imported lifting
        // sessions (Hevy / Liftosaur) and imported activity FILES (#29: FIT / GPX / TCX, or a successful
        // file import never appears here at all). HR is reconciled from the strap trace at the end.
        for id in Self.workoutNamespaces(rawIds: rawPhysiologyReadIds(store: store)) {
            rows += (try? await store.workouts(deviceId: id, from: lo, to: hi, limit: 5000)) ?? []
        }
        rows = Self.dedupWorkoutsByNaturalKey(rows)
        let spans = WorkoutSource.parseDismissedSpans(dismissedDetectedSpans)
        // #687: collapse the SAME activity tracked live under the strap AND imported from Health Connect /
        // Apple Health into one richer entry , they sit under different sources so without this they show
        // as two sessions. Dedup runs on the dismissed-filtered set, before the final newest-first sort.
        let removed = Set(UserDefaults.standard.stringArray(forKey: Self.removedImportsKey) ?? [])
        let separate = WorkoutSource.separatePairs()
        // A Fitbit's copy goes before the removed sessions do, or it would come back in place of the one removed.
        let filtered = WorkoutSource.dropFitbitCopies(rows, separate: separate).filter {
            !WorkoutSource.isDismissed($0, spans: spans)
                && (removed.isEmpty || !(removed.contains(WorkoutSource.rowToken($0)) || removed.contains(Self.removalToken($0))))
        }
        let deduped = WorkoutSource.dedupCrossSource(filtered, separate: separate)
        let visible = deduped.sorted { $0.startTs > $1.startTs }
        if let reconcileHrCap {
            return await reconcileWorkoutHrWithTrace(visible, store: store, cap: reconcileHrCap, only: reconcileOnly)
        }
        return await reconcileWorkoutHrWithTrace(visible, store: store, only: reconcileOnly)
    }

    /// DISPLAY-ONLY: reconcile each workout's shown Avg/Max HR with the strap trace that actually drives
    /// its graph / zones / effort (#77, #499). The detail screen always charts (`workoutHrBuckets`) and
    /// zone-bins (`workoutZoneMinutes`) the strap's own ~1 Hz samples over `[startTs, endTs]`; the
    /// displayed Avg HR comes from the stored `avgHr`. Those can DIVERGE , a hand-edited Avg (128→139)
    /// changes the number but not the trace, so the average no longer matches the graph/zones/effort
    /// (#499). Here the stored field defers to the trace whenever the trace is present:
    ///
    ///  - STRAP-NATIVE rows (`manual` / detected `<id>-noop`) are charted/zoned/scored straight from this
    ///    strap trace, so their Avg HR is ALWAYS recomputed as the true mean of those samples (and Max →
    ///    true peak) , a manual edit can no longer drift them out of agreement with the graph.
    ///  - IMPORTED rows (Apple Health / Health Connect / Whoop CSV) carry their OWN avg/max; we only FILL
    ///    them when nil (and the strap happened to be worn), never overriding a real imported value.
    ///
    /// Requires `minSamples` (~1 min) so stray samples can't fabricate an average, and caps the per-row
    /// HR reads so a huge history can't jank first paint. NEVER persisted , a read-time projection of the
    /// trace (the workout PK upsert would wipe it anyway), recomputed on every load so display == graph
    /// == zones == effort by construction. Kotlin twin: `WhoopRepository.fillWorkoutHrFromStrap`.
    private func reconcileWorkoutHrWithTrace(_ rows: [WorkoutRow], store: WhoopStore,
                                             minSamples: Int = 60, cap: Int = 300,
                                             only: ((WorkoutRow) -> Bool)? = nil) async -> [WorkoutRow] {
        // `cap == 0` means "this caller never displays Avg/Max HR" — return the stored rows untouched and
        // issue no queries at all. Used by the launch-path callers that only need duration / sport / keys
        // (see `workoutRows(days:reconcileHrCap:)`); it is the difference between 578 HR-window queries at
        // launch and a handful.
        guard cap > 0 else { return rows }
        // #833 (on-open freeze): this used to run a SEQUENTIAL per-row loop, each awaiting one
        // `store.hrSamples(.., limit: 8000)` then reducing up to 8000 ints SYNCHRONOUSLY on the @MainActor
        // (sum + max), for up to `cap` rows. On a deep history that beach-balled first paint. The eligible
        // rows' reads run with BOUNDED concurrency (chunks of `readChunk`) so the single-connection store
        // isn't swamped, and eligibility + the `cap` budget are resolved FIRST in row order (identical to
        // the old loop: budget is spent on eligible rows top-down and reads stop once it hits 0), so exactly
        // the same rows are read.
        //
        // #836 went further: the mean/peak is now a SQLite aggregate (`store.hrWindowStats`), so the common
        // path materialises no rows at all and there is nothing left to reduce off-main — which retired the
        // `reduceWorkoutHr` helper this comment used to describe. Rows are read only for a strain fill.
        let readChunk = 8

        // Phase 1 , resolve eligibility + spend the `cap` budget in ORIGINAL row order, exactly as the old
        // sequential loop did. Only these indices get a trace read; everything else passes through verbatim.
        // (Strap-native is recomputed in Phase 3 from the same `classify`, so it isn't carried here.)
        var budget = cap
        var eligibleIndices: [Int] = []
        for (i, row) in rows.enumerated() {
            let cls = WorkoutSource.classify(row.source)
            let strapNative = cls == .manual || cls == .detected
            // #961: a strap-native row whose Effort (strain) is nil is ALSO eligible even when its avgHr is
            // already present, so a session that ended with an HR but no strain (sparse live HR at save)
            // still gets its Effort backfilled once the strap trace covers the window. Needs the injected
            // profile; without it the strain fill is skipped and eligibility is unchanged from before.
            // An imported row (Apple Health and the like) with no Effort of its own is eligible too: the strap
            // was on the wrist through it, so its trace can score it, provided it covered most of the session.
            let needsStrainFill = row.strain == nil && strainProfile != nil
            guard row.endTs > row.startTs, budget > 0,
                  strapNative || row.avgHr == nil || needsStrainFill else { continue }
            budget -= 1
            eligibleIndices.append(i)
        }
        // The budget is spent over every row first, so a picked row is read exactly when the full pass reads it.
        if let only { eligibleIndices = eligibleIndices.filter { only(rows[$0]) } }

        // Phase 2 , read each eligible window with BOUNDED concurrency (chunks of `readChunk`) and reduce it
        // OFF the main actor, then return only PLAIN Ints (index, avg, peak) from the child tasks. Keeping the
        // `WorkoutRow` build out of the group means only Sendable scalars cross the task boundary; the row is
        // rebuilt on the main actor in Phase 3. The samples are the very ones the graph + zones + effort use
        // (strap deviceId, COALESCEd PPG fallback). Keyed by row index so reassembly stays in original order.
        // #961: capture the injected profile ONCE (a Sendable scalar pair) so each child task can compute a
        // backfill strain off the main actor. nil ⇒ no fill, and the strain slot always comes back nil.
        let strainProfile = self.strainProfile
        var reduced: [Int: (avg: Int, peak: Int, strain: Double?, covered: Bool)] = [:]
        // Effort is scored against each session day's own resting rate (WorkoutHeartRate), never a default.
        let restingByDay = Dictionary(days.compactMap { d in d.restingHr.map { (d.day, Double($0)) } },
                                      uniquingKeysWith: { _, last in last })
        for chunkStart in stride(from: 0, to: eligibleIndices.count, by: readChunk) {
            let chunk = eligibleIndices[chunkStart..<min(chunkStart + readChunk, eligibleIndices.count)]
            await withTaskGroup(of: (index: Int, avg: Int, peak: Int, strain: Double?, covered: Bool)?.self) { group in
                for idx in chunk {
                    let startTs = rows[idx].startTs
                    let endTs = rows[idx].endTs
                    // Only strap-native rows still missing a strain get one computed (the fill target); an
                    // imported row, or one that already has a strain, returns nil for the slot and keeps its
                    // own. Resolve this on the main actor (WorkoutSource.classify) and capture the plain Bool,
                    // so the child task crosses only Sendable scalars.
                    let cls = WorkoutSource.classify(rows[idx].source)
                    let strapNative = (cls == .manual || cls == .detected) && !Self.borrowsHeart(rows[idx])
                    let wantStrain = rows[idx].strain == nil
                    // #510: read HR under the workout's OWN recording strap, not a single active id. A detected
                    // row's `source` IS its computed strap id ("<base>-noop"), so a bout auto-detected on a 2nd
                    // WHOOP reads "<base>" instead of the active strap's empty window. Resolved on the main actor;
                    // only the resulting Sendable String crosses into the task.
                    let hrIds = Self.workoutHrDeviceIds(source: rows[idx].source, activeStrapId: deviceId,
                                                        importedIds: importedReadIds)
                    let resting = WorkoutHeartRate.restingRate(
                        day: Self.localDayKey(Date(timeIntervalSince1970: TimeInterval(startTs))), byDay: restingByDay)
                    group.addTask { [hrIds, strapNative, resting] in
                        // #836: aggregate in SQLite over the WHOLE window instead of reducing up to 8000
                        // materialised rows. The old read capped at 8000, so a workout longer than ~2h13m
                        // at 1 Hz reported the mean of its FIRST 8000 samples as the session average — wrong
                        // on its own terms, and divergent from Kotlin, which aggregates the lot. This also
                        // makes the common path (no strain fill) read no rows at all, which is strictly
                        // better for the #833 freeze this function exists to avoid.
                        guard let stats = try? await store.hrWindowStats(
                                  primaryId: hrIds[0],
                                  secondaryId: hrIds.count > 1 ? hrIds[1] : hrIds[0],
                                  from: startTs, to: endTs),
                              stats.n >= minSamples,
                              let mean = stats.avg, let peak = stats.max else { return nil }
                        let avg = Int(mean.rounded())
                        // #961: recompute Effort from the SAME samples the graph/zones use, off-main. Uses the
                        // app's StrainScorer with the injected HRmax + sex so it matches endWorkout's own score;
                        // StrainScorer returns nil on a still-too-thin window (never a fabricated number).
                        // Reads rows ONLY for this — StrainScorer needs the series, not an aggregate. The 8000
                        // cap stays here: it bounds the strain window, not the average. (Kotlin does the same.)
                        let strain: Double?
                        // An imported session is scored only when the strap trace covers most of it, so a
                        // strap left on the charger halfway through never yields a falsely easy Effort.
                        let covered = strapNative
                            || Double(stats.n) >= Self.importedEffortCoverage * Double(endTs - startTs)
                        // Scored like a live session: the workout method, against the day's own resting rate.
                        if wantStrain, covered, let p = strainProfile, let resting {
                            let samples = (try? await store.hrSamples(deviceId: hrIds[0],
                                                                      from: startTs, to: endTs,
                                                                      limit: 8000)) ?? []
                            strain = StrainScorer.strain(samples, maxHR: p.hrMax, restingHR: resting,
                                                method: PuffinExperiment.effortMethod.forWorkout, sex: p.sex)
                        } else {
                            strain = nil
                        }
                        return (index: idx, avg: avg, peak: peak, strain: strain, covered: covered)
                    }
                }
                for await result in group {
                    if let r = result { reduced[r.index] = (avg: r.avg, peak: r.peak, strain: r.strain, covered: r.covered) }
                }
            }
        }

        // Phase 3 , reassemble in ORIGINAL order. For an eligible row that cleared `minSamples` apply the
        // off-main reduction (strap-native → trace IS the source: override avg + max; imported → fill avg,
        // keep imported max). Every other row passes through verbatim. Byte-identical to the old loop's row.
        return zip(rows.indices, rows).map { i, row in
            guard let r = reduced[i] else { return row }
            let cls = WorkoutSource.classify(row.source)
            let strapNative = (cls == .manual || cls == .detected) && !Self.borrowsHeart(row)
            // An imported session takes the strap's reading only when the trace covers it, and then all of it
            // (average, peak, Effort): one stream answers the session, never a mix (WorkoutHeartRate).
            guard strapNative || r.covered else { return row }
            let newMax = r.peak
            // #961: FILL a nil Effort from the recomputed strain (never override a stored one). Display-only,
            // like the avg/max reconcile , the workout-PK upsert would wipe it, and the backend rescore
            // persists the durable value on the next analyze tick.
            let newStrain = row.strain ?? r.strain
            // An average the wearer typed stays on screen too (v63).
            let newAvg = row.avgHrTyped == true ? row.avgHr ?? r.avg : r.avg
            var shown = WorkoutRow(startTs: row.startTs, endTs: row.endTs, sport: row.sport,
                              source: row.source, durationS: row.durationS, energyKcal: row.energyKcal,
                              avgHr: newAvg, maxHr: newMax, strain: newStrain, distanceM: row.distanceM,
                              zonesJSON: row.zonesJSON, notes: row.notes, steps: row.steps, kcalTyped: row.kcalTyped, avgHrTyped: row.avgHrTyped)
            shown.merged = row.merged
            shown.merged?.strapHeart = true
            return shown
        }
    }

    /// One of Aura's own sessions that shows a copy's heart rate: like an import's, only a trace that covers the
    /// session replaces it.
    nonisolated static func borrowsHeart(_ row: WorkoutRow) -> Bool { (row.merged?.heart ?? 0) != 0 && {
        switch WorkoutSource.classify(WorkoutSource.heartSource(row)) {
        case .manual, .detected: return false
        default: return true
        }
    }() }

    /// The share of an imported session's seconds the strap trace must hold before it scores that session's
    /// Effort. The trace runs at about 1 Hz while worn, so this reads as "worn for 80% of it".
    nonisolated static let importedEffortCoverage = 0.8

    /// #510 (Kotlin twin: `WhoopRepository.workoutHrDeviceIds`). The device ids whose `hrSample` rows back a
    /// workout's Avg HR / Effort reconcile. A DETECTED row's own `source` IS its computed strap id
    /// ("<base>-noop"), so strip the suffix to read HR under the raw "<base>" — a bout auto-detected on a
    /// SECOND WHOOP no longer reads the active strap's empty window (which blanked its reconcile). MANUAL and
    /// IMPORTED rows carry no strap id in `source`, so they reconcile against the active strap [activeStrapId]
    /// as before; on a single-device install a detected "<base>-noop" strips to the active id, so the read is
    /// byte-identical. (#836: the Kotlin twin used to key MANUAL rows on their stored deviceId instead —
    /// a minor, display-only divergence from this file — but now reads the same active union Swift always
    /// has, so a manual session recorded on a re-added/second strap reconciles correctly on both platforms.)
    /// #856: the ids whose HR backs a workout's chart, zones and Avg HR, in read precedence.
    ///
    /// DETECTED rows return exactly ONE id — the strap that recorded the bout. Unioning here would mix
    /// in HR from a strap that never recorded the session, which is what #510 fixed.
    ///
    /// MANUAL / IMPORTED rows carry no strap of their own, so they reconcile against "the worn strap",
    /// which after a re-add may bank under the canonical id rather than the active one. Those get the
    /// #814 read-spine union, active first so it wins per timestamp.
    ///
    /// At most two ids either way (`importedReadIds` is 1 or 2 by construction), and a single-WHOOP
    /// install collapses to one in both branches — so every existing number is unchanged.
    nonisolated static func workoutHrDeviceIds(source: String, activeStrapId: String,
                                               importedIds: [String]) -> [String] {
        guard WorkoutSource.classify(source) == .detected else { return importedIds }
        return [source.hasSuffix("-noop") ? String(source.dropLast(5)) : source]
    }

    // MARK: - Workout editing (manual add/edit · relabel · dismiss · delete)
    //
    // Manual workouts live under the strap source (deviceId == `deviceId`, source "manual") , the same
    // place v1.67's live-tracked sessions already land (AppModel.endWorkout). Legacy detected bouts live
    // under the computed `computedDeviceId` with sport "detected". New scoring passes preserve those rows;
    // the dismissal list remains part of the transition contract and keeps prior user intent intact.

    /// The persisted legacy detected spans ("startTs:endTs"). Read straight off UserDefaults so the read
    /// filter, mutators and confirmation-candidate selector share one source of truth.
    private var dismissedDetectedSpans: [String] {
        get { UserDefaults.standard.stringArray(forKey: WorkoutSource.dismissedDefaultsKey) ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: WorkoutSource.dismissedDefaultsKey) }
    }

    /// Persist a retroactive / edited manual workout under the strap source. `replacing` is the row the
    /// edit started from:
    ///  - editing a grandfathered DETECTED bout ("Edit details…") first saves this manual row, then
    ///    retires the original while retaining its legacy dismissal marker;
    ///  - editing a MANUAL row whose natural key (startTs/sport) changed first saves the replacement,
    ///    then retires the stale strap row. A failed write therefore preserves the original;
    ///  - an IMPORTED row is never passed here as `replacing` (duplicating one is a pure add), so its
    ///    history is never touched.
    func saveManualWorkout(_ row: WorkoutRow, replacing old: WorkoutRow? = nil) async {
        guard let store = await ensureStore() else { return }
        if let old, WorkoutSource.classify(old.source) == .detected {
            // Write the replacement first. If that insert fails, the grandfathered source row and its
            // visibility remain untouched; a failed explicit edit must not turn into data loss.
            do { _ = try await store.upsertWorkouts([row], deviceId: deviceId) }
            catch { return }
            await dismissDetected(old)
            return
        } else if let old, old.startTs != row.startTs || old.sport != row.sport {
            // Write the replacement before deleting anything. If SQLite rejects the insert, leave both the
            // original row and its route untouched; if the later delete fails, the recoverable result is two
            // rows rather than lost history.
            do { _ = try await store.upsertWorkouts([row], deviceId: deviceId) }
            catch { return }
            // #10: the GPS route lives in RouteStore keyed by the natural key (startTs + sport), NOT in the
            // DB row. Copy it only after the replacement row is durable. Keep the old copy until the old
            // DB row is successfully retired, so a delete failure preserves both complete versions.
            // WITH points: this re-stores under a new natural key, and `load` hands back a drawable route
            // only, so a plain load here would drop the recorded measurements on every edit.
            let oldRoute = RouteStore.loadWithPoints(startTs: old.startTs, sport: old.sport)
            if let route = oldRoute {
                RouteStore.store(route, startTs: row.startTs, sport: row.sport)
            }
            WorkoutSource.carrySeparations(from: old, to: row)
            SessionRoutePrivacy.move(from: old.startTs, to: row.startTs)
            do {
                _ = try await store.deleteWorkouts(deviceId: deviceId, sport: old.sport,
                                                   from: old.startTs, to: old.startTs)
                if oldRoute != nil {
                    RouteStore.remove(startTs: old.startTs, sport: old.sport)
                }
            } catch {
                // Replacement and both route keys remain available; retrying the edit is safe.
            }
            return
        }
        _ = try? await store.upsertWorkouts([row], deviceId: deviceId)
    }

    /// The bouts the wearer dismissed as not being workouts.
    var dismissedWorkoutWindows: [(start: Int, end: Int)] { WorkoutSource.parseDismissedSpans(dismissedDetectedSpans) }

    /// Workouts as they count toward a day: rated strength sessions take their share when the switch is on.
    func workoutsForDayEffort(_ rows: [WorkoutRow]) async -> [WorkoutRow] {
        guard PuffinExperiment.effortStrengthBonusEnabled, let store = await ensureStore(),
              let lo = rows.map(\.startTs).min(), let hi = rows.map(\.endTs).max() else { return rows }
        let sessions = (try? await store.liftSessions(deviceId: deviceId, fromTs: lo, toTs: hi)) ?? []
        let rated = Dictionary(sessions.compactMap { s in s.sessionRpe.map { (s.startTs, $0) } }, uniquingKeysWith: { _, new in new })
        return rows.map { row in
            guard let rpe = row.memberStarts.lazy.compactMap({ rated[$0] }).first else { return row }
            let load = StrainScorer.strengthLoad(rpe: rpe, minutes: Double(row.endTs - row.startTs) / 60)
            var counted = WorkoutRow(startTs: row.startTs, endTs: row.endTs, sport: row.sport, source: row.source,
                              durationS: row.durationS, energyKcal: row.energyKcal, avgHr: row.avgHr, maxHr: row.maxHr,
                              strain: StrainScorer.effortValue(row.strain ?? 0, addingStrengthLoad: load),
                              distanceM: row.distanceM, zonesJSON: row.zonesJSON, notes: row.notes, steps: row.steps, kcalTyped: row.kcalTyped, avgHrTyped: row.avgHrTyped)
            counted.merged = row.merged
            return counted
        }
    }

    /// Re-label a legacy detected bout: copy it to a manual strap row with the chosen sport, then delete
    /// the detected original. The analytics detector may still enrich this real row on a later pass, but
    /// it no longer recreates a generic detected twin. (#107/#2187)
    func relabelDetected(_ row: WorkoutRow, sport: String) async {
        guard let store = await ensureStore() else { return }
        guard WorkoutSource.classify(row.source) == .detected else { return }
        let trimmed = sport.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        // A detected activity counts toward the day only once confirmed (5 Nov 2026), so it needs its own
        // effort score: the bout scorer the engine uses, over the strap's heart rate for the same window.
        var strain = row.strain
        if strain == nil {
            let hr = await hrSamples(from: row.startTs, to: row.endTs, limit: 40_000)
            // The bout's own day's resting rate (WorkoutHeartRate), not the latest one or a default.
            let day = Self.localDayKey(Date(timeIntervalSince1970: TimeInterval(row.startTs)))
            if let resting = WorkoutHeartRate.restingRate(day: day, byDay: await restingHeartRateByDay(
                   from: ChargeBaselines.dayKey(day, plus: -WorkoutHeartRate.restingWindowDays) ?? day,
                   to: ChargeBaselines.dayKey(day, plus: WorkoutHeartRate.restingWindowDays) ?? day)) {
                strain = StrainScorer.strain(hr, maxHR: strainProfile?.hrMax, restingHR: resting,
                                             method: PuffinExperiment.effortMethod.forWorkout,
                                             sex: strainProfile?.sex ?? "male")
            }
        }
        let manual = WorkoutRow(startTs: row.startTs, endTs: row.endTs, sport: trimmed, source: "manual",
                                durationS: row.durationS, energyKcal: row.energyKcal,
                                avgHr: row.avgHr, maxHr: row.maxHr, strain: strain,
                                distanceM: row.distanceM, zonesJSON: row.zonesJSON, notes: row.notes,
                                steps: row.steps, kcalTyped: row.kcalTyped, avgHrTyped: row.avgHrTyped)
        do { _ = try await store.upsertWorkouts([manual], deviceId: deviceId) }
        catch { return }
        // Retire through the shared path so the legacy marker also prevents resurrection if deletion
        // fails or the manual replacement is later removed.
        await dismissDetected(row)
    }

    /// Dismiss a grandfathered DETECTED bout the user says isn't a workout. Records its span for legacy
    /// compatibility and suggestion suppression, then deletes the current row so it disappears immediately.
    /// Idempotent: a span already present isn't duplicated. (#107/#2187)
    func dismissDetected(_ row: WorkoutRow) async {
        guard WorkoutSource.classify(row.source) == .detected else { return }
        let token = WorkoutSource.dismissedToken(for: row)
        var spans = dismissedDetectedSpans
        if !spans.contains(token) { spans.append(token); dismissedDetectedSpans = spans }
        guard let store = await ensureStore() else { return }
        // The displayed history is a union across current and archived computed ids; `source` is the
        // detected row's owning id and is therefore the only safe deletion target.
        _ = try? await store.deleteWorkouts(deviceId: row.source, sport: row.sport,
                                            from: row.startTs, to: row.startTs)
    }

    /// Delete ONE workout by natural key. A detected row carries its computed owner in `source` and also
    /// gets a durable dismissal marker; everything else the screen can delete (manual) lives under the
    /// active strap id. False when a store delete failed, so a list that hid the row can show it again. A
    /// detected row stays hidden by its dismissal marker either way.
    @discardableResult
    func deleteWorkout(_ row: WorkoutRow) async -> Bool {
        if WorkoutSource.classify(row.source) == .detected { await dismissDetected(row); return true }
        guard let store = await ensureStore() else { return false }
        // The session's other copies are hidden, not deleted, or the entry would come back as one of them.
        if let copies = row.merged?.members.dropFirst(), !copies.isEmpty { hideCopies(Array(copies)) }
        // So is the Fitbit's copy, which never joined the entry (`WorkoutSource.dropFitbitCopies`).
        let fitbit = (try? await store.workouts(deviceId: Self.fitbitHealthSource, from: row.startTs - 86_400, to: row.endTs,
                                                limit: 1_000)) ?? []
        hideCopies(fitbit.filter { WorkoutSource.dropFitbitCopies([row, $0], separate: WorkoutSource.separatePairs()).count == 1 })
        // Sweep every STRAP namespace, not just the active one. A manual row banked under a retained
        // strap or a computed sibling is shown by `workoutRows` and was previously undeletable: the
        // delete touched one namespace, the reload re-read the row from another, and it reappeared
        // (#2278).
        //
        // Import namespaces are deliberately excluded, see `deletableWorkoutNamespaces`: imported
        // history is read-only and no UI offers to remove it.
        //
        // Narrow by construction. The natural key is exact (`sport` plus a single `startTs`), so this
        // removes the row the wearer tapped and its copies in the strap namespaces, nothing else. An
        // overlapping-but-differently-keyed session is NOT touched; collapsing those is the dedup's job
        // at display time, not a delete's.
        var deleted = true
        for id in Self.deletableWorkoutNamespaces(rawIds: rawPhysiologyReadIds(store: store)) {
            do {
                _ = try await store.deleteWorkouts(deviceId: id, sport: row.sport, from: row.startTs, to: row.startTs)
            } catch {
                deleted = false
            }
        }
        // Its route goes with the last session that owns it, so a backup or Route Privacy never holds it on.
        if deleted, (try? await store.hasWorkout(sport: row.sport, startTs: row.startTs)) == false {
            RouteStore.remove(startTs: row.startTs, sport: row.sport)
            SessionRoutePrivacy.set(nil, startTs: row.startTs)
        }
        return deleted
    }

    /// #64: merge two-or-more overlapping / adjacent MANUAL or DETECTED sessions into ONE manual session
    /// (`merged`, built by the pure `WorkoutMerge.merge`), then retire the originals. Imported history is
    /// NEVER passed here (the caller gates on `WorkoutMerge.canMerge`, and this only writes the manual-row
    /// path), so the imported-read-only invariant holds. Sequence:
    ///   1. re-key at most one GPS route onto the merged natural key (the longest, matching #10), dropping
    ///      the others so no route is orphaned;
    ///   2. save the merged row under the strap id (the manual path);
    ///   3. per original: a DETECTED bout is retired with its legacy dismissal marker, a
    ///      MANUAL row is deleted by natural key, BUT never touch a source that equals the merged row's
    ///      own natural key (a detected original that shares the merged start/sport would otherwise dismiss
    ///      a span the merged row now occupies).
    /// The caller runs `analyzeRecent` (rescores the merged row's strain from the strap HR, the #598
    /// pattern) + reloads afterwards.
    func mergeWorkouts(_ rows: [WorkoutRow], into merged: WorkoutRow) async {
        guard rows.count >= 2 else { return }
        // Pick the richest route to carry onto the merged key BEFORE deleting the originals (the DB write
        // below doesn't drop routes, so we read + move them explicitly). Keep the longest polyline.
        var bestRoute: (route: WorkoutRoute, startTs: Int, sport: String)?
        let routes = RouteStore.loadMap()
        for r in rows {
            // WITH points, for the same reason as the edit path: the winner is re-stored under the merged
            // key, so dropping its measurements here would lose them silently.
            guard let route = RouteStore.loadWithPoints(startTs: r.startTs, sport: r.sport, in: routes) else { continue }
            if bestRoute == nil || route.polyline.count > bestRoute!.route.polyline.count {
                bestRoute = (route, r.startTs, r.sport)
            }
        }

        let hidden = SessionRoutePrivacy.strictest(rows.map { SessionRoutePrivacy.load(startTs: $0.startTs) })

        // Save the merged manual row before retiring any source row. `saveManualWorkout` deliberately
        // swallows persistence failures for UI callers, but this destructive follow-up must know whether
        // the insert succeeded: a failed merge write must leave every original untouched.
        guard let store = await ensureStore() else { return }
        do { _ = try await store.upsertWorkouts([merged], deviceId: deviceId) }
        catch { return }

        // Retire each original. Skip any row whose natural key matches the merged row's, so we never
        // dismiss/delete the span the merged row now owns.
        for r in rows where !(r.startTs == merged.startTs && r.sport == merged.sport) {
            switch WorkoutSource.classify(r.source) {
            case .detected: await dismissDetected(r)
            case .manual:   await deleteWorkout(r)
            case .whoop, .apple, .lifting, .activityFile:
                // Defensive: canMerge already excludes imported rows; never rewrite imported history.
                continue
            }
            // Drop each original's route unless it's the one we're re-keeping onto the merged key.
            if !(bestRoute?.startTs == r.startTs && bestRoute?.sport == r.sport) {
                RouteStore.remove(startTs: r.startTs, sport: r.sport)
            }
        }

        // Move the kept route onto the merged natural key, then drop it from the old key.
        if let best = bestRoute, !(best.startTs == merged.startTs && best.sport == merged.sport) {
            RouteStore.store(best.route, startTs: merged.startTs, sport: merged.sport)
            RouteStore.remove(startTs: best.startTs, sport: best.sport)
        }
        if let hidden { SessionRoutePrivacy.set(hidden, startTs: merged.startTs) }
    }

    /// #64: bulk-delete the selected sessions, routing per class exactly like the single-row path
    /// (detected → durable dismiss, manual → delete). Imported rows are never selectable, so never reach
    /// here. The caller reloads afterwards.
    func bulkDeleteWorkouts(_ rows: [WorkoutRow]) async {
        for r in rows {
            switch WorkoutSource.classify(r.source) {
            case .detected: await dismissDetected(r)
            case .manual:   await deleteWorkout(r)
            case .whoop, .apple, .lifting, .activityFile: continue
            }
        }
    }

    // MARK: - Auto-detect workouts , the opt-in "Looks like a workout?" Today prompt
    //
    // This is the only path that can create a NEW visible automatically suggested workout, and it still
    // saves nothing until the user taps Save. The analytics detector remains internal for daily scoring
    // and overlap enrichment; it no longer persists generic `sport="detected"` rows. Both historical
    // dismissal stores are honored during the transition so retiring that writer cannot resurrect a bout.

    /// Dismissed AUTO-DETECT spans ("startSec:endSec"). The key remains distinct for backup compatibility;
    /// candidate selection also honors the legacy `dismissedDetected` intervals during the transition.
    private static let autoDetectDismissedKey = "workouts.autoDetectDismissed"
    var autoDetectDismissedSpans: [String] {
        get { UserDefaults.standard.stringArray(forKey: Self.autoDetectDismissedKey) ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: Self.autoDetectDismissedKey) }
    }

    // MARK: - Workout detail (read-only helpers, additive) , #410
    //
    // The workout-detail screen needs two reads over a single session's [startTs, endTs] window:
    // a downsampled HR curve (for the ChartCard) and the raw HR samples binned into zone-minutes
    // (for the zones bar). Both reuse the existing HR reads; they're thin convenience wrappers that
    // keep the bucket size / sample cap consistent with the rest of the app and give the view one
    // call site to await. NEVER mutate , pure reads.

    /// Downsampled HR over a workout window for the detail HR-curve. A short session wants a finer
    /// bucket than the Today 24h chart (300 s would flatten a 30-min run to ~6 points), so the bucket
    /// scales with duration: ~120 buckets across the window, floored at 15 s and capped at 300 s.
    /// #856: reads the ids `workoutHrDeviceIds` resolves for this row, not the day-level union. A bout
    /// detected on a SECOND WHOOP is charted from the strap that recorded it; previously this delegated
    /// to `hrBuckets(from:to:)`, which unions active + canonical — neither of which is that strap — so
    /// the curve and the Avg HR on the same card could describe different straps entirely.
    /// `source` defaults to "" (⇒ the imported/manual branch, the union) so callers without a row keep
    /// today's behaviour.
    /// The bucket width `workoutHrBuckets` uses for a session of `span` seconds (15 s to 5 min).
    nonisolated static func workoutHrBucketSeconds(span: Int) -> Int { max(15, min(300, span / 120)) }

    func workoutHrBuckets(from: Int, to: Int, source: String = "") async -> [HRBucket] {
        guard to > from else { return [] }
        let span = to - from
        let bucket = Self.workoutHrBucketSeconds(span: span)
        let ids = Self.workoutHrReadIds(source: source, activeStrapId: deviceId,
                                        importedIds: importedReadIds)
        return await hrBuckets(deviceIds: ids, from: from, to: to, bucketSeconds: bucket)
    }

    /// Raw HR samples binned into per-zone MINUTES for a workout window, using the age-derived
    /// (Tanaka) %HRmax zones , the same display zone model `WorkoutsView` already uses for imported
    /// zone percentages, but computed here from the strap's own samples so a session WITHOUT imported
    /// `zonesJSON` still gets a real time-in-zone split. Returns nil when the window carries no HR (so
    /// the view shows nothing rather than five empty bars). `age <= 0` falls back to a 30 y default ,
    /// the zones are approximate either way and clearly labelled as such in the UI.
    /// #856: bins the same rows the chart plots and the Avg HR aggregates. Previously this read the
    /// day-level union, so a bout detected on a second WHOOP had its zones computed from a strap that
    /// never recorded it. `source` defaults to "" (⇒ the imported branch, the union) so a caller
    /// without a row keeps today's behaviour.
    func workoutZoneMinutes(from: Int, to: Int, zoneSet: HRZoneSet, source: String = "") async -> [Double]? {
        guard to > from else { return nil }
        let ids = Self.workoutHrReadIds(source: source, activeStrapId: deviceId,
                                        importedIds: importedReadIds)
        let samples = await hrSamples(deviceIds: ids, from: from, to: to)
        guard !samples.isEmpty else { return nil }
        let tiz = HRZones.timeInZone(samples, zoneSet: zoneSet)
        let minutes = tiz.seconds.map { $0 / 60.0 }
        return minutes.contains(where: { $0 > 0 }) ? minutes : nil
    }

    /// HRR for one workout (#516), derived from the final five minutes of recorded effort plus the five
    /// post-workout minutes. This is a narrow read (at most ~10 minutes), not a whole-workout scan, and the
    /// pure engine owns every eligibility/coverage guard. Missing post-workout HR therefore returns nil
    /// instead of fabricating a recovery value. Kotlin twin: `AppViewModel.workoutHeartRateRecovery`.
    /// #856: reads the ids this row resolves to, like the chart, zones and Avg HR. The recovery window
    /// extends PAST the bout, but the strap that recorded it is still the one on the wrist a few
    /// minutes later — so a detected bout reads its own strap here too rather than the day union.
    func workoutHeartRateRecovery(from: Int, to: Int, maxHR: Double,
                                  source: String = "") async -> HeartRateRecovery.Result? {
        guard to > from, maxHR > 0 else { return nil }
        let ids = Self.workoutHrReadIds(source: source, activeStrapId: deviceId,
                                        importedIds: importedReadIds)
        let window = Self.recoveryWindow(from: from, to: to, deviceIds: ids)
        let samples = await hrSamples(deviceIds: ids, from: window.from, to: window.to, limit: window.limit)
        return HeartRateRecovery.calculate(samples: samples, workoutStart: from, workoutEnd: to,
                                           maxHR: maxHR)
    }

    /// What `HeartRateRecovery` reads of a session: its last minutes and the ones after it.
    nonisolated static func recoveryWindow(from: Int, to: Int, deviceIds: [String]) -> HRWindow {
        HRWindow(deviceIds: deviceIds, from: max(from, to - HeartRateRecovery.eligibilityLookbackSeconds),
                 to: to + 5 * 60 + HeartRateRecovery.measurementToleranceSeconds, limit: 2_000)
    }

    /// Apple Health daily aggregates (steps/energy/vo2/hr).
    func appleDailyRows(days: Int = 4000) async -> [AppleDaily] {
        guard let store = await ensureStore() else { return [] }
        let now = Date()
        return (try? await store.appleDaily(
            deviceId: "apple-health",
            from: Self.dayString(now.addingTimeInterval(-Double(days) * 86_400)),
            to: Self.dayString(now.addingTimeInterval(86_400)))) ?? []
    }

    /// #833/v7.7.2 (Apple Health per-source freeze): the SHARED heavy-load seam behind `AppleHealthView.load()`.
    /// It owns the cache short-circuit, the DEBUG fire tally, the whole-history store reads, and the write-back,
    /// so the freeze fix lives in ONE testable place instead of the view's `@State` (which can't be driven
    /// headlessly). The view calls this then copies the returned snapshot into its `@State`; the regression test
    /// calls it twice at an unchanged seq and asserts the second call short-circuited.
    ///
    /// When `allowCache` is set AND the live state is unchanged (`appleHealthLoadedSeq == refreshSeq` AND the
    /// same local dayKey) AND a snapshot exists, it RESTORES that snapshot with no store queries and does NOT
    /// bump the fire tally, that same-state re-mount is exactly the cold-mount the freeze fix must absorb. Any
    /// other call runs the genuine full read (bumping the tally AFTER the short-circuit), snapshots it onto the
    /// long-lived repo keyed by the seq + dayKey it loaded for, and returns it. (The whole class is `@MainActor`,
    /// so this seam is main-actor isolated like every other read facade here.)
    func performAppleHealthLoad(seriesKeys: [String], allowCache: Bool) async -> AppleHealthLoadCache {
        // #833/v7.7.2: same-state re-mount → restore the prior snapshot (no store queries), which is the freeze
        // fix. The dayKey guard mirrors the `.task(id:)` key so a day rollover still re-loads at an unchanged seq.
        if allowCache,
           appleHealthLoadedSeq == refreshSeq,
           appleHealthLoadedDayKey == Repository.localDayKey(Date()),
           let cached = appleHealthCache {
            return cached
        }

        #if DEBUG
        // v7.7.2 regression guard: count only genuine heavy loads (the cache restore above returned BEFORE this
        // and must not increment it).
        loadFireCounts["appleHealth", default: 0] += 1
        #endif

        async let rows = appleDailyRows()
        async let workouts = workoutRows()

        // The per-source page's data contract: ALL history is loaded ONCE and the range control windows it
        // client-side, anchored to the latest data point (not "now"). The client-side widen therefore needs the
        // WHOLE series in hand, so the fetch forces the full recordable epoch via `fullHistory` rather than a
        // `days` window that "now"-anchored windowing could truncate below the user's latest-point-relative ALL
        // view. `days` stays at its 4000 default but is IGNORED while `fullHistory` is true.
        var fetched: [String: [(day: String, value: Double)]] = [:]
        for key in seriesKeys {
            fetched[key] = await series(key: key, source: "apple-health", days: 4000, fullHistory: true)
        }

        let loadedRows = await rows
        let appleWorkouts = await workouts.filter { WorkoutSource.isAppleHealth($0.source) }

        let snapshot = AppleHealthLoadCache(appleRows: loadedRows.sorted { $0.day < $1.day },
                                            workoutCount: appleWorkouts.count,
                                            series: fetched)
        // #833/v7.7.2: snapshot what we just read onto the long-lived repo, keyed by the seq + dayKey we loaded
        // for, so a later same-state re-mount restores it in-memory instead of re-querying.
        appleHealthCache = snapshot
        appleHealthLoadedSeq = refreshSeq
        appleHealthLoadedDayKey = Repository.localDayKey(Date())
        return snapshot
    }

    /// Shared formatter , created once. Hot read path (called per series window / refresh);
    /// allocating a DateFormatter per call was a measurable waste. Read-only use is thread-safe.
    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static func dayString(_ d: Date) -> String { dayFormatter.string(from: d) }
}

// `internal`, not `private`: `DailySkinTempAbsoluteCarryTests` exercises these two directly, and a
// `private` extension is invisible even to `@testable import`. They stayed private because the tests
// that call them have never compiled (StrandTests runs only in the on-demand app-build), so nothing
// ever demanded the wider access. Still confined to this module.
extension DailyMetric {
    /// A copy of self with `steps` set, every other field as it was.
    func withSteps(_ steps: Int?) -> DailyMetric {
        DailyMetric(
            day: day, totalSleepMin: totalSleepMin, efficiency: efficiency, deepMin: deepMin, remMin: remMin,
            lightMin: lightMin, disturbances: disturbances, restingHr: restingHr, avgHrv: avgHrv,
            recovery: recovery, strain: strain, exerciseCount: exerciseCount, spo2Pct: spo2Pct,
            skinTempDevC: skinTempDevC, respRateBpm: respRateBpm, steps: steps, activeKcalEst: activeKcalEst,
            spo2Red: spo2Red, spo2Ir: spo2Ir, avgSdnn: avgSdnn, skinTempC: skinTempC, sleepHrOnly: sleepHrOnly)
    }

    /// A copy of self where every nil field is backfilled from `fallback`. Used by the field-by-field
    /// daily merge so an imported export keeps its own values while a computed row fills the gaps it
    /// doesn't carry (e.g. on-device Charge / skin-temp deviation / activity totals).
    func fillingNilFields(from fallback: DailyMetric) -> DailyMetric {
        DailyMetric(
            day: day,
            totalSleepMin: totalSleepMin ?? fallback.totalSleepMin,
            efficiency: efficiency ?? fallback.efficiency,
            deepMin: deepMin ?? fallback.deepMin,
            remMin: remMin ?? fallback.remMin,
            lightMin: lightMin ?? fallback.lightMin,
            disturbances: disturbances ?? fallback.disturbances,
            restingHr: restingHr ?? fallback.restingHr,
            avgHrv: avgHrv ?? fallback.avgHrv,
            recovery: recovery ?? fallback.recovery,
            strain: strain ?? fallback.strain,
            exerciseCount: exerciseCount ?? fallback.exerciseCount,
            spo2Pct: spo2Pct ?? fallback.spo2Pct,
            skinTempDevC: skinTempDevC ?? fallback.skinTempDevC,
            respRateBpm: respRateBpm ?? fallback.respRateBpm,
            steps: steps ?? fallback.steps,
            activeKcalEst: activeKcalEst ?? fallback.activeKcalEst,
            // Raw SpO2 is on-device only (imports never carry it), so the imported row's nil is
            // backfilled from the computed fallback — otherwise the nightly means would be lost. (#93)
            spo2Red: spo2Red ?? fallback.spo2Red,
            spo2Ir: spo2Ir ?? fallback.spo2Ir,
            avgSdnn: avgSdnn ?? fallback.avgSdnn,
            // On-device only (imports never carry it), so an imported row's nil is backfilled from the
            // computed fallback — otherwise the night's absolute would be lost. (#1636)
            skinTempC: skinTempC ?? fallback.skinTempC,
            // Same shape, same reason (#1801): only a scoring pass knows how the night was staged, so an
            // imported row's nil takes the computed answer rather than erasing it.
            sleepHrOnly: sleepHrOnly ?? fallback.sleepHrOnly
        )
    }

    /// Whether this row holds a night's core: its sleep, HRV, resting HR or skin temperature, the parts
    /// that one night takes from one device.
    var hasNight: Bool {
        totalSleepMin != nil || efficiency != nil || deepMin != nil || remMin != nil || lightMin != nil
            || disturbances != nil || restingHr != nil || avgHrv != nil || skinTempDevC != nil
            || avgSdnn != nil || skinTempC != nil || spo2Red != nil || spo2Ir != nil
    }

    /// A copy with the night's core and its Charge taken from `night` (another device's), the day kept.
    func takingNightCore(from night: DailyMetric) -> DailyMetric {
        DailyMetric(day: day, totalSleepMin: night.totalSleepMin, efficiency: night.efficiency, deepMin: night.deepMin,
                    remMin: night.remMin, lightMin: night.lightMin, disturbances: night.disturbances,
                    restingHr: night.restingHr, avgHrv: night.avgHrv, recovery: night.recovery, strain: strain,
                    exerciseCount: exerciseCount, spo2Pct: spo2Pct, skinTempDevC: night.skinTempDevC,
                    respRateBpm: respRateBpm, steps: steps, activeKcalEst: activeKcalEst, spo2Red: night.spo2Red,
                    spo2Ir: night.spo2Ir, avgSdnn: night.avgSdnn, skinTempC: night.skinTempC,
                    sleepHrOnly: night.sleepHrOnly)
    }

    /// A copy with the day's steps, calories and Effort taken from `day` (the device that owns the day) where it
    /// has them; what it lacks stays as it was.
    func takingDayFigures(from day: DailyMetric) -> DailyMetric {
        DailyMetric(day: self.day, totalSleepMin: totalSleepMin, efficiency: efficiency, deepMin: deepMin, remMin: remMin,
                    lightMin: lightMin, disturbances: disturbances, restingHr: restingHr, avgHrv: avgHrv,
                    recovery: recovery, strain: day.strain ?? strain, exerciseCount: exerciseCount, spo2Pct: spo2Pct,
                    skinTempDevC: skinTempDevC, respRateBpm: respRateBpm,
                    steps: (day.steps ?? 0) > 0 ? day.steps : steps, activeKcalEst: day.activeKcalEst ?? activeKcalEst,
                    spo2Red: spo2Red, spo2Ir: spo2Ir, avgSdnn: avgSdnn, skinTempC: skinTempC, sleepHrOnly: sleepHrOnly)
    }

    func with(spo2Pct spo2: Double?, respRateBpm resp: Double?) -> DailyMetric {
        DailyMetric(day: day, totalSleepMin: totalSleepMin, efficiency: efficiency, deepMin: deepMin, remMin: remMin,
                    lightMin: lightMin, disturbances: disturbances, restingHr: restingHr, avgHrv: avgHrv,
                    recovery: recovery, strain: strain, exerciseCount: exerciseCount, spo2Pct: spo2,
                    skinTempDevC: skinTempDevC, respRateBpm: resp, steps: steps, activeKcalEst: activeKcalEst,
                    spo2Red: spo2Red, spo2Ir: spo2Ir, avgSdnn: avgSdnn, skinTempC: skinTempC, sleepHrOnly: sleepHrOnly)
    }

    /// A copy without the night's core (see `hasNight`), keeping its SpO₂ and breathing, the day's activity
    /// and the scores.
    func withoutNightCore() -> DailyMetric {
        DailyMetric(day: day, totalSleepMin: nil, efficiency: nil, deepMin: nil, remMin: nil, lightMin: nil,
                    disturbances: nil, restingHr: nil, avgHrv: nil, recovery: recovery, strain: strain,
                    exerciseCount: exerciseCount, spo2Pct: spo2Pct, skinTempDevC: nil, respRateBpm: respRateBpm,
                    steps: steps, activeKcalEst: activeKcalEst, spo2Red: nil, spo2Ir: nil, avgSdnn: nil,
                    skinTempC: nil, sleepHrOnly: nil)
    }

    /// A copy of self where the SLEEP fields are overridden by `source` , used by the H5 edit-merge so a
    /// hand-edited night's computed sleep figures win over the import for that day (#509). Only the sleep
    /// columns move; every other field (recovery/strain/HRV/RHR/activity/in-sleep vitals) is left as-is, so
    /// the import still wins for non-sleep metrics on the edited day.
    func takingSleepFields(from source: DailyMetric) -> DailyMetric {
        DailyMetric(
            day: day,
            totalSleepMin: source.totalSleepMin,
            efficiency: source.efficiency,
            deepMin: source.deepMin,
            remMin: source.remMin,
            lightMin: source.lightMin,
            disturbances: source.disturbances,
            restingHr: restingHr,
            avgHrv: avgHrv,
            recovery: recovery,
            strain: strain,
            exerciseCount: exerciseCount,
            spo2Pct: spo2Pct,
            skinTempDevC: skinTempDevC,
            respRateBpm: respRateBpm,
            steps: steps,
            activeKcalEst: activeKcalEst,
            spo2Red: spo2Red,   // non-sleep field: preserved as-is (#93)
            spo2Ir: spo2Ir,
            avgSdnn: avgSdnn,   // non-sleep (HRV) field: preserved as-is
            skinTempC: skinTempC, // non-sleep (thermal) field: preserved as-is (#1636)
            // MOVES with the sleep columns, unlike the others here: it describes how the very stage
            // figures being taken were derived, so leaving `self`'s behind would caption the source's
            // hypnogram with the import's staging — and an import's is always nil. (#1801)
            sleepHrOnly: source.sleepHrOnly
        )
    }
}

extension DailyMetric {
    /// Applies the stage totals re-derived from a user-edited session while retaining fields that stages
    /// cannot truthfully recompute, such as disturbances and overnight vitals.
    ///
    /// Restored from the fork's own line after the v11.7 merge dropped it, and ADAPTED: this tree's
    /// `DailyMetric` also carries `avgSdnn`, `skinTempC` and `sleepHrOnly`, none of which a stage
    /// re-derivation can speak to, so they are carried across from `self` like the other vitals.
    func takingEditedSleepFields(from source: SleepStageTotals.DailySleep) -> DailyMetric {
        DailyMetric(
            day: day,
            totalSleepMin: source.totalSleepMin,
            efficiency: source.efficiency,
            deepMin: source.deepMin,
            remMin: source.remMin,
            lightMin: source.lightMin,
            disturbances: disturbances,
            restingHr: restingHr,
            avgHrv: avgHrv,
            recovery: recovery,
            strain: strain,
            exerciseCount: exerciseCount,
            spo2Pct: spo2Pct,
            skinTempDevC: skinTempDevC,
            respRateBpm: respRateBpm,
            steps: steps,
            activeKcalEst: activeKcalEst,
            spo2Red: spo2Red,
            spo2Ir: spo2Ir,
            avgSdnn: avgSdnn,
            skinTempC: skinTempC,
            sleepHrOnly: sleepHrOnly
        )
    }
}
