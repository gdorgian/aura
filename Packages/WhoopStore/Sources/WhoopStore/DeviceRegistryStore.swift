import Foundation
import GRDB
import WhoopProtocol

/// Synchronous GRDB access to the device registry + day-ownership tables. Kept synchronous (its own
/// queue) to mirror the existing store helpers; the app wraps it behind the WhoopStore actor / a
/// @MainActor cache. Enforces invariant I1 (at most one .active) inside setActive's transaction.
///
/// `Sendable`: the only stored property is a GRDB `DatabaseWriter` (a `DatabasePool` in production;
/// the protocol refines `Sendable` and manages its own concurrency), so this thin synchronous wrapper
/// is safe to hand across actor boundaries, e.g. the off-main `IntelligenceEngine.analyzeRecent` scan
/// loop (FIX 1). A cross-module `public` struct doesn't auto-infer `Sendable`, so it's declared here.
///
/// Takes `any DatabaseWriter` (not the concrete `DatabaseQueue`) so it works with the store's
/// `DatabasePool` (#755) AND a plain `DatabaseQueue` (in-memory tests) unchanged: both expose the
/// same synchronous `.read`/`.write` API used below.
public struct DeviceRegistryStore: Sendable {
    let dbQueue: any DatabaseWriter
    public init(dbQueue: any DatabaseWriter) { self.dbQueue = dbQueue }

    public func all() throws -> [PairedDevice] {
        try dbQueue.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM pairedDevice ORDER BY addedAt ASC").map(Self.decode)
        }
    }

    /// The one query that answers "which strap is active".
    ///
    /// Shared rather than retyped because the answer is load-bearing beyond this accessor: the WHOOP 5
    /// R-R policy resolves a legacy `my-whoop` alias through it, so this decides whose unit rules a
    /// wearer's older history is judged by. Two copies of that could drift into disagreeing about which
    /// strap a night belongs to, and the Android twin already keeps it in exactly one place
    /// (`DeviceRegistryDao`).
    ///
    /// Ordered, not a bare `LIMIT 1`. Single-active is an invariant the writers keep, but it has broken in the
    /// field (a backup imported beside a strap the phone had already adopted), and the arbitrary pick then
    /// handed back the seeded alias, which held no days, so Today said "No data" beside a strap that was
    /// syncing. Ordered, two active rows cost a stale row in the list and nothing else: a real pairing before
    /// the seeded `my-whoop`, one that has adopted a strap before one that has not, then the one seen last,
    /// then the older pairing, then by id. (Ported from DX23876 f8781bac4.)
    static let activeDeviceIdSQL = """
        SELECT id FROM pairedDevice WHERE status = 'active'
        ORDER BY (id = 'my-whoop'), (COALESCE(peripheralId, '') = ''), lastSeenAt DESC, addedAt DESC, id
        LIMIT 1
        """

    public func activeDeviceId() throws -> String? {
        try dbQueue.read { db in
            try String.fetchOne(db, sql: Self.activeDeviceIdSQL)
        }
    }

    /// Upsert, then fold the row onto an existing row for the same physical WHOOP (see
    /// `foldDuplicate`). Returns the id the strap now lives under, so a caller that goes on to `setActive`
    /// promotes a row that still exists.
    @discardableResult
    public func add(_ d: PairedDevice) throws -> String {
        try dbQueue.write { db in
            try Self.upsert(db, d)
            return try Self.foldDuplicate(db, around: d.id)
        }
    }

    /// I1: promoting one device demotes whatever was active, atomically (single write transaction).
    public func setActive(_ id: String) throws {
        try dbQueue.write { db in
            try db.execute(sql: "UPDATE pairedDevice SET status = 'paired' WHERE status = 'active'")
            try db.execute(sql: "UPDATE pairedDevice SET status = 'active', lastSeenAt = ? WHERE id = ?",
                           arguments: [Int(Date().timeIntervalSince1970), id])
        }
    }

    public func archive(_ id: String) throws {
        try dbQueue.write { db in
            try db.execute(sql: "UPDATE pairedDevice SET status = 'archived' WHERE id = ?", arguments: [id])
        }
    }

    /// Permanently remove a device's REGISTRY entry — both the `pairedDevice` row the Devices screen
    /// lists and its `device` provenance row — so a duplicate/stale strap can be purged entirely
    /// instead of lingering in the archived "Removed" list forever (issue #1193: today the only
    /// removal is the soft `archive`, and `deleteAllData` empties recordings but leaves the row). The
    /// device's recorded SAMPLES are NOT touched here — the caller wipes those first via
    /// `deleteAllData(deviceId:)` (registry entry vs. recordings are separate ops, exactly as
    /// `adoptSerialIdentity` treats them). Idempotent: removing an absent id is a no-op.
    public func remove(_ id: String) throws {
        try dbQueue.write { db in
            try db.execute(sql: "DELETE FROM pairedDevice WHERE id = ?", arguments: [id])
            try db.execute(sql: "DELETE FROM device WHERE id = ?", arguments: [id])
        }
    }

    public func rename(_ id: String, nickname: String?) throws {
        try dbQueue.write { db in
            try db.execute(sql: "UPDATE pairedDevice SET nickname = ? WHERE id = ?", arguments: [nickname, id])
        }
    }

    /// Update the model label for an existing device (e.g. seeded "WHOOP" → "WHOOP 4.0" once the
    /// strap's service family is known from a live BLE connect).
    public func setModel(_ id: String, model: String) throws {
        try dbQueue.write { db in
            try db.execute(sql: "UPDATE pairedDevice SET model = ? WHERE id = ?", arguments: [model, id])
        }
    }

    /// Stamp a row as seen right now. Called when a strap actually connects or drops, because nothing
    /// else in the BLE path writes `lastSeenAt` — before #1527 it was only ever set when the row was
    /// created or promoted to active, so the Devices card reported time-since-ADDED and a strap syncing
    /// every day could read "Last seen 45 d ago".
    ///
    /// Archived rows are excluded: "Removed - data kept" is a deliberate resting state, and a stray
    /// connect must not quietly resurrect one into looking live.
    public func touchLastSeen(_ id: String, at ts: Int) throws {
        try dbQueue.write { db in
            try db.execute(sql: "UPDATE pairedDevice SET lastSeenAt = ? WHERE id = ? AND status != 'archived'",
                           arguments: [ts, id])
        }
    }

    /// Adopt (or clear) the stable BLE identity for a registry row. `peripheralId` is the
    /// CBPeripheral.identifier.uuidString on iOS/Mac; passing nil un-adopts it.
    /// Returns the id the row lives under afterwards. A FIRST adoption (the row had no peripheral) of a strap
    /// another row already holds folds the two (see `foldDuplicate`). A re-stamp of a row that already had a
    /// different peripheral (the #52 hand-off) never folds: that row's history is another strap's.
    @discardableResult
    public func setPeripheralId(_ id: String, peripheralId: String?) throws -> String {
        try dbQueue.write { db in
            let old = try String.fetchOne(db, sql: "SELECT peripheralId FROM pairedDevice WHERE id = ?", arguments: [id])
            try db.execute(sql: "UPDATE pairedDevice SET peripheralId = ? WHERE id = ?",
                           arguments: [peripheralId, id])
            guard Self.peripheralKey(old) == nil else { return id }
            return try Self.foldDuplicate(db, around: id)
        }
    }

    /// Find the registry row that has adopted a given BLE peripheral, if any. Used to map a
    /// connected CBPeripheral back to its `PairedDevice` so multiple straps stay distinct.
    public func device(forPeripheralId peripheralId: String) throws -> PairedDevice? {
        try dbQueue.read { db in
            try Row.fetchOne(db, sql: "SELECT * FROM pairedDevice WHERE peripheralId = ? LIMIT 1",
                             arguments: [peripheralId]).map(Self.decode)
        }
    }

    /// Suffix of the COMPUTED sibling every device id owns — the engine writes its derived days, detected
    /// workouts and metric series under `<deviceId>-noop`. Spelled here so the adoption can carry it with
    /// the pairing; the Kotlin twin is `WhoopRepository.computedDeviceId`.
    public static let computedSuffix = "-noop"

    /// Every table whose rows are keyed by `deviceId` (the per-device sample/derived tables). This is
    /// the authoritative list `deleteAllData` clears — kept in sync with the `deviceId`-keyed tables in
    /// `Database.swift`. The `pairedDevice` registry row itself is NOT here (a delete-data operation
    /// empties the device's recordings; archiving/removing the registry entry is a separate op).
    static let deviceScopedTables = [
        "hrSample", "rrInterval", "spo2Sample", "skinTempSample", "respSample", "gravitySample",
        "stepSample", "ppgHrSample", "event", "battery", "dailyMetric", "sleepSession",
        "journal", "workout", "appleDaily", "metricSeries", "dayOwnership",
        "scoreInputProvenance",
        // Added: device-keyed tables introduced by later migrations that the list previously missed, so a
        // "delete all of this device's data" left raw captures (rawBatch), user-entered lab/blood markers
        // (labMarker), banked band sleep-state (sleepStateSample) and live coaching sessions
        // (liveSession) behind — a privacy defect for a delete-means-gone app. `DeviceRegistryStoreTests`
        // asserts this list covers every deviceId-keyed table in Database.swift so future migrations
        // can't reintroduce the gap.
        "rawBatch", "labMarker", "sleepStateSample", "liveSession",
        // v25-oura-raw: the opt-in Oura cloud-import raw archive is deviceId-keyed too, so "delete this
        // device's data" must clear it — else an imported Oura source's payloads would survive deletion.
        "ouraRaw",
        // v27-ppg-waveform (issue #156 follow-up): the durable raw v26 optical PPG waveform is
        // deviceId-keyed exactly like every other per-second stream above — must be cleared too, or a
        // "delete all of this device's data" leaves the raw waveform behind (the same privacy defect
        // this list exists to close).
        "ppgWaveformSample",
        // v28-raw-imu (#423): the opt-in 5/MG raw-IMU offload capture is deviceId-keyed too — "delete all
        // of this device's data" must clear it, or the raw inertial samples survive deletion (same defect).
        // v31-deep-capture-channels: the banked 5/MG v18 auxiliary fields are deviceId-keyed per-second
        // rows like every stream above, so a "delete all of this device's data" must clear them too.
        "v18AuxSample",
        // v38-day-scan-fingerprint: the analyze scan's per-day skip records. These MUST go with the data
        // they describe — a fingerprint that outlives its raw rows says "this day is unchanged" about a
        // day whose inputs were just deleted, and the next pass would skip re-deriving it. Deleting them
        // is free: absence means "scan it".
        "dayScanFingerprint",
        // v40-analysis-input-revision: cache-invalidation metadata is device data too. A delete must not
        // leave revisions behind that describe raw rows which no longer exist.
        "analysisInputRevision", "analysisDeviceRevision",
        // v64-day-input-memo: the saved input fingerprints of those revisions' windows.
        "dayInputMemo",
        // v41-apple-step-hour (upstream v38): the hourly Apple Health step buckets are deviceId-keyed ("apple-health"),
        // so forgetting that source must clear them — otherwise an imported phone's hour-by-hour step
        // history survives the delete (the same privacy defect this list exists to close).
        "appleStepHour",
        // v46-lift-log: every table in the strength log is deviceId-keyed, including the child rows
        // (liftProgramItem, liftSet). They are joined to their parents by id, not by a foreign key, so
        // if the children were left off this list a "delete all of this device's data" would strip the
        // programs and sessions and leave every exercise line and every logged set behind — the exact
        // privacy defect this list exists to close, and one the deviceId-column guard test could not
        // catch for a child table keyed only by its parent.
        "liftExercise", "liftProgram", "liftProgramItem", "liftSession", "liftSet",
        // v50-body-log: measurements and the progress-photo index. The photo files themselves live in the
        // app's documents, which the app-level reset removes (`NoopLocalReset`).
        "bodyMeasurement", "progressPhoto",
        // v51-workout-feel: the wearer's rating of each recorded cardio session.
        "workoutFeel",
        // v52-log-entry: the day log (everything the wearer logs by hand, by Svea or from Health).
        "logEntry",
        // v53-food: what each logged food held, and the wearer's food library.
        "foodLog", "foodItem",
        // v58-ecg-reading: ECG readings brought in from another Noop app. Their trace packets go with
        // them (ecgReadingPacket cascades on the reading's id).
        "ecgReading",
        // v59-maintenance-marks: the days the wearer marked as logged in full, keyed by device like foodLog.
        "foodDayMark",
        // v69-finding: what Aura found, under the day log's id.
        "finding",
        // v71-meal-plan: the planner's days and what the wearer leaves out, under the day log's id.
        "mealPlanDay", "mealPlanDiet",
    ]

    /// Permanently delete every recorded sample/derived row belonging to one device, across all
    /// `deviceId`-keyed tables, in a single transaction (all-or-nothing). The `pairedDevice` registry
    /// row is left intact — the caller archives/removes that separately. Tables are deleted defensively
    /// with `DELETE FROM <table> WHERE deviceId = ?`; a missing table would throw, but every table here
    /// is created unconditionally by the migrator, so the set is stable.
    public func deleteAllData(deviceId: String) throws {
        try dbQueue.write { db in
            var changed = false
            for table in Self.deviceScopedTables {
                try db.execute(sql: "DELETE FROM \(table) WHERE deviceId = ?", arguments: [deviceId])
                changed = changed || db.changesCount > 0
            }
            // Provenance also references the physical/import source separately from its computed
            // namespace. Forgetting a provider must remove those associations too.
            try db.execute(sql: "DELETE FROM scoreInputProvenance WHERE sourceId = ?",
                           arguments: [deviceId])
            // Score-cache metadata is device-scoped too even though it lives in the generic cursor table.
            // Clearing recordings must not leave a local identifier or stale generation behind.
            try db.execute(sql: "DELETE FROM cursors WHERE name = ?",
                           arguments: [WhoopStore.rrScoringGenerationCursor(deviceId: deviceId)])
            changed = changed || db.changesCount > 0
            // Sensor rows just disappeared, so the analyze gate must not report "nothing changed" —
            // every score derived from this device's data is now stale. Same in-transaction bump as
            // the ingest and heal paths (see `WhoopStore.bumpSensorWriteSeq`).
            if changed { try WhoopStore.markAnalysisDeviceChanged(db, deviceId: deviceId) }
        }
    }

    /// Every device id that still owns a row in a `deviceId`-keyed table: paired straps, computed ids and
    /// every import source (Strava, activity files, a brand added later). A full reset deletes each one, so
    /// it never depends on a list of sources that a new import could miss.
    public func recordedDeviceIds() throws -> Set<String> {
        try dbQueue.read { db in
            var ids = Set<String>()
            for table in Self.deviceScopedTables {
                ids.formUnion(try String.fetchAll(db, sql: "SELECT DISTINCT deviceId FROM \(table)"))
            }
            return ids
        }
    }

    /// #771: re-point the ACTIVE Oura device from its CoreBluetooth-UUID id (`activeId`, e.g.
    /// "oura-4DD70E24-…") onto its STABLE serial id (`serialId`, e.g. "oura-2H3B2405003655"), so a re-pair —
    /// which mints a fresh CB UUID — never orphans the ring's history again. The serial is read from the ring
    /// on connect, so it is the one identity that survives a factory-reset-and-adopt.
    ///
    /// SCOPE (agreed with the user): moves ONLY `activeId`'s data + registry row onto `serialId` — a plain
    /// rename when `serialId` is new, a merge (`UPDATE OR IGNORE`, canonical wins a PK clash) when it already
    /// exists from a prior pairing. Any OTHER `oura-*` rows (older pairings) are DELIBERATELY left untouched;
    /// consolidating those is a separate, explicit operation. One all-or-nothing transaction; idempotent
    /// (no-op when `activeId == serialId` or `activeId` is absent). Returns true when a re-point happened; the
    /// caller then `setActive(serialId)` so the read/write spine follows onto the serial id.
    @discardableResult
    public func adoptSerialIdentity(from activeId: String, to serialId: String) throws -> Bool {
        guard activeId != serialId else { return false }
        return try dbQueue.write { db in
            guard try Bool.fetchOne(db, sql: "SELECT 1 FROM pairedDevice WHERE id = ?", arguments: [activeId]) ?? false
            else { return false }   // nothing to re-point
            let serialExists = try Bool.fetchOne(db, sql: "SELECT 1 FROM pairedDevice WHERE id = ?", arguments: [serialId]) ?? false
            if serialExists {
                // A prior pairing already established the serial id: carry THIS pairing's fresh BLE identity +
                // model onto it so the coordinator reconnects to the right peripheral, keep it active.
                try db.execute(sql: """
                    UPDATE pairedDevice SET
                        peripheralId = (SELECT peripheralId FROM pairedDevice WHERE id = :a),
                        model        = (SELECT model        FROM pairedDevice WHERE id = :a),
                        status = 'active',
                        lastSeenAt   = (SELECT lastSeenAt   FROM pairedDevice WHERE id = :a)
                    WHERE id = :s
                """, arguments: ["a": activeId, "s": serialId])
            } else {
                // First time this serial is seen: clone the active (provisional) row under the serial id.
                try db.execute(sql: """
                    INSERT INTO pairedDevice (id, brand, model, nickname, peripheralId, sourceKind, capabilities, status, addedAt, lastSeenAt)
                    SELECT ?, brand, model, nickname, peripheralId, sourceKind, capabilities, status, addedAt, lastSeenAt
                    FROM pairedDevice WHERE id = ?
                """, arguments: [serialId, activeId])
            }
            // Drop ONLY the provisional CB-UUID registry row; other oura-* pairings are left as-is.
            try Self.moveDevice(db, from: activeId, to: serialId)
            return true
        }
    }

    /// Move every recording of `from` onto `to` (canonical wins a PK clash), then delete `from`'s registry
    /// rows. One transaction is the caller's. Shared by the serial adoption and the duplicate fold.
    private static func moveDevice(_ db: Database, from: String, to: String) throws {
        // BOTH id shapes, not just the pairing's own. Every strap also owns a COMPUTED sibling keyed
        // `<deviceId>-noop` — the scored days, detected workouts and metric series the engine derives
        // — and that id is never equal to `from`, so an exact-match re-key silently left it behind.
        // The next scoring pass then writes under `<to>-noop`, stranding the old computed history under
        // an id nothing reads again. The ring path never hit it because a ring has no computed sibling.
        for (old, new) in [(from, to), (from + computedSuffix, to + computedSuffix)] {
            for table in deviceScopedTables {
                try db.execute(sql: "UPDATE OR IGNORE \(table) SET deviceId = ? WHERE deviceId = ?", arguments: [new, old])
                try db.execute(sql: "DELETE FROM \(table) WHERE deviceId = ?", arguments: [old])
            }
        }
        // Move the transactional R-R generation with the recordings. If both identities already have
        // data, summing their monotonic generations preserves every invalidating write; then remove the
        // old id's metadata just like its sample rows.
        let fromGeneration = WhoopStore.rrScoringGenerationCursor(deviceId: from)
        let toGeneration = WhoopStore.rrScoringGenerationCursor(deviceId: to)
        try db.execute(sql: """
            INSERT INTO cursors (name, value)
            SELECT ?, value FROM cursors WHERE name = ?
            ON CONFLICT(name) DO UPDATE SET value = value + excluded.value
            """, arguments: [toGeneration, fromGeneration])
        try db.execute(sql: "DELETE FROM cursors WHERE name = ?", arguments: [fromGeneration])
        try db.execute(sql: "DELETE FROM pairedDevice WHERE id = ?", arguments: [from])
        try db.execute(sql: "DELETE FROM device WHERE id = ?", arguments: [from])
        // The rows did not vanish, but they now live under a DIFFERENT deviceId — which is exactly
        // what `resolveDayOwner` reads by, so the scores must be recomputed against the new owner.
        try WhoopStore.markAnalysisDeviceChanged(db, deviceId: to)
    }

    /// The legacy single-WHOOP seed id. Its history and ~47 literal readers stay on it (see `WhoopSerialIdentity.mayAdopt`).
    public static let legacyWhoopId = "my-whoop"

    /// One physical WHOOP must live under one registry row. Pairing a strap the registry already knows
    /// (Forget then pair again, or pairing the strap the seed `my-whoop` already adopted) used to mint a
    /// second row (`whoop-<uuid>`) beside it. Its fresh minutes then won the day in `resolveDayOwner`, the
    /// history under the first row stopped counting, and the Devices list showed the strap twice.
    ///
    /// Launch repair for installs that already hold such a pair: folds every group with the seed in it that
    /// `foldDuplicate` accepts. Pairs without the seed are left alone: an old #52 hand-off could re-stamp one
    /// strap's row with a second strap's peripheral, and from the rows that looks the same as a re-pair.
    /// Nothing to fold costs one read and no write. Returns true when it folded.
    public func reclaimLegacyWhoop() throws -> Bool {
        let rows = try all()
        let anchors = Self.duplicateGroups(rows)
            .filter { $0.contains { $0.id == Self.legacyWhoopId } }
            .compactMap { Self.foldPlan($0)?.losers.first?.id }
        guard !anchors.isEmpty else { return false }
        try dbQueue.write { db in
            for id in anchors { _ = try Self.foldDuplicate(db, around: id) }
        }
        return true
    }

    /// Fold the row `id` and every other registry row that carries the same WHOOP peripheral onto ONE
    /// survivor, recordings included. Returns the survivor's id, or `id` when nothing folds.
    ///
    /// Folds only what the rows prove is one strap, so a wrong guess can never merge two straps' nights:
    ///   • every row in the group is a live-BLE WHOOP, matched by peripheral (trimmed, any case);
    ///   • an ARCHIVED row is never folded away. The archived seed may survive (the Forget then pair again
    ///     path, since Forget archives), but an archived pairing beside the seed means the seed's stamp is
    ///     shared with a strap that was deliberately put aside: no fold;
    ///   • a seed stamped with an old peripheral beside a row with a fresh one is NOT folded. The seed has
    ///     no serial, so nothing in the rows says the two are one strap; that merge needs the wearer.
    /// Survivor: the seed, else the first-added live row. It takes the newest pairing's model, capabilities
    /// and peripheral, keeps its own name (else the pairing's), and becomes active if any member was.
    static func foldDuplicate(_ db: Database, around id: String) throws -> String {
        let rows = try Row.fetchAll(db, sql: "SELECT * FROM pairedDevice ORDER BY addedAt ASC").map(decode)
        guard let anchor = rows.first(where: { $0.id == id }), let key = peripheralKey(anchor.peripheralId),
              let plan = foldPlan(rows.filter { peripheralKey($0.peripheralId) == key })
        else { return id }
        let survivor = plan.survivor
        let newest = plan.losers.first(where: { $0.status == .active })
            ?? plan.losers.max(by: { ($0.addedAt, $0.lastSeenAt) < ($1.addedAt, $1.lastSeenAt) })!
        let group = [survivor] + plan.losers
        let status: DeviceStatus = group.contains(where: { $0.status == .active }) ? .active
            : group.contains(where: { $0.status == .paired }) ? .paired : survivor.status
        for loser in plan.losers { try moveDevice(db, from: loser.id, to: survivor.id) }
        if status == .active {
            try db.execute(sql: "UPDATE pairedDevice SET status = 'paired' WHERE status = 'active' AND id != ?",
                           arguments: [survivor.id])
        }
        try db.execute(sql: """
            UPDATE pairedDevice SET model = ?, nickname = ?, peripheralId = ?, capabilities = ?, status = ?,
                lastSeenAt = ? WHERE id = ?
            """, arguments: [newest.model, survivor.nickname ?? newest.nickname, newest.peripheralId,
                             newest.capabilities.map(\.rawValue).sorted().joined(separator: ","),
                             status.rawValue, group.map(\.lastSeenAt).max() ?? survivor.lastSeenAt, survivor.id])
        return survivor.id
    }

    /// The survivor and the rows to fold into it for one same-peripheral group, or nil when the group must
    /// stay as it is (see `foldDuplicate`).
    static func foldPlan(_ group: [PairedDevice]) -> (survivor: PairedDevice, losers: [PairedDevice])? {
        guard group.count > 1,
              group.allSatisfy({ $0.sourceKind == .liveBLE && SourceIdentity.isWhoop($0) }),
              !group.contains(where: { $0.status == .archived && $0.id != legacyWhoopId })
        else { return nil }
        let survivor = group.first(where: { $0.id == legacyWhoopId })
            ?? group.min(by: { ($0.addedAt, $0.id) < ($1.addedAt, $1.id) })!
        let losers = group.filter { $0.id != survivor.id }
        return (survivor, losers)
    }

    /// Same-peripheral groups of two or more rows, in the order their first row was added.
    static func duplicateGroups(_ rows: [PairedDevice]) -> [[PairedDevice]] {
        var keys: [String] = []
        var byKey: [String: [PairedDevice]] = [:]
        for row in rows {
            guard let key = peripheralKey(row.peripheralId) else { continue }
            if byKey[key] == nil { keys.append(key) }
            byKey[key, default: []].append(row)
        }
        return keys.compactMap { byKey[$0] }.filter { $0.count > 1 }
    }

    /// The row the wearer may merge `device` into when they say two rows are one strap (aura#10: a seed
    /// stamped with an old peripheral beside a fresh pairing, which `foldDuplicate` cannot prove is one
    /// strap). Nil when nothing qualifies or `device` is itself the row to keep. Only the seed beside one
    /// other live-BLE WHOOP row, neither archived, and never two rows the registry labels as different families. The row kept
    /// is the active one, else the newest pairing, so the offer shows on the other row.
    public static func mergeTarget(for device: PairedDevice, in rows: [PairedDevice]) -> PairedDevice? {
        let group = [device] + rows.filter { $0.id != device.id && mayMerge(device, $0) }
        guard group.count > 1,
              let keep = group.first(where: { $0.status == .active })
                ?? group.max(by: { ($0.addedAt, $0.id) < ($1.addedAt, $1.id) }),
              keep.id != device.id
        else { return nil }
        return keep
    }

    static func mayMerge(_ a: PairedDevice, _ b: PairedDevice) -> Bool {
        let rowsOk = [a, b].allSatisfy { $0.status != .archived && $0.sourceKind == .liveBLE && SourceIdentity.isWhoop($0) }
        let fa = DeviceFamily.confirmedRegistryFamily(model: a.model, brand: a.brand)
        let fb = DeviceFamily.confirmedRegistryFamily(model: b.model, brand: b.brand)
        // An unlabelled row (the seed's "WHOOP") has no family to disagree with; the wearer confirms.
        // Only a pair with the seed in it: two real pairings may be two straps the wearer owns, and one tap
        // must never merge two straps' nights. Same-strap pairings without the seed fold on their own.
        let hasSeed = a.id == legacyWhoopId || b.id == legacyWhoopId
        return a.id != b.id && hasSeed && rowsOk && (fa == nil || fb == nil || fa == fb)
    }

    /// The wearer confirmed `from` and `into` are one strap: every recording of both ends up under one row,
    /// in one transaction, and the other row is removed. Nothing is deleted. The strap keeps `into`'s
    /// peripheral, model, capabilities and status (it is the live pairing). The row id kept is `into`,
    /// except that the seed `my-whoop` always keeps its id, so the canonical history stays where its
    /// literal readers look. Returns the id kept, or nil when the pair is refused (see `mayMerge`).
    @discardableResult
    public func merge(_ fromId: String, into intoId: String) throws -> String? {
        try dbQueue.write { db in
            let rows = try Row.fetchAll(db, sql: "SELECT * FROM pairedDevice").map(Self.decode)
            guard let from = rows.first(where: { $0.id == fromId }), let into = rows.first(where: { $0.id == intoId }),
                  Self.mayMerge(from, into)
            else { return nil }
            let keepId = from.id == Self.legacyWhoopId ? from.id : into.id
            try Self.moveDevice(db, from: keepId == into.id ? from.id : into.id, to: keepId)
            let active = from.status == .active || into.status == .active
            if active {
                try db.execute(sql: "UPDATE pairedDevice SET status = 'paired' WHERE status = 'active' AND id != ?",
                               arguments: [keepId])
            }
            try db.execute(sql: """
                UPDATE pairedDevice SET model = ?, nickname = ?, peripheralId = ?, capabilities = ?, status = ?,
                    lastSeenAt = ? WHERE id = ?
                """, arguments: [into.model, into.nickname ?? from.nickname, into.peripheralId,
                                 into.capabilities.map(\.rawValue).sorted().joined(separator: ","),
                                 (active ? DeviceStatus.active : into.status).rawValue,
                                 max(from.lastSeenAt, into.lastSeenAt), keepId])
            return keepId
        }
    }

    /// A peripheral id as one key: trimmed and lowercased, nil when blank. Matches `SourceIdentity.resolve`.
    static func peripheralKey(_ peripheralId: String?) -> String? {
        guard let raw = peripheralId?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        return raw.lowercased()
    }

    // MARK: day ownership
    public struct DayOwner: Equatable, Sendable { public let deviceId: String; public let locked: Bool }

    public func setDayOwner(day: String, deviceId: String, locked: Bool) throws {
        try dbQueue.write { db in
            try db.execute(sql: """
                INSERT INTO dayOwnership (day, deviceId, locked) VALUES (?, ?, ?)
                ON CONFLICT(day) DO UPDATE SET deviceId = excluded.deviceId, locked = excluded.locked
            """, arguments: [day, deviceId, locked ? 1 : 0])
        }
    }

    public func dayOwner(_ day: String) throws -> DayOwner? {
        try dbQueue.read { db in
            guard let row = try Row.fetchOne(db, sql: "SELECT deviceId, locked FROM dayOwnership WHERE day = ?", arguments: [day])
            else { return nil }
            return DayOwner(deviceId: row["deviceId"], locked: (row["locked"] as Int) == 1)
        }
    }

    // MARK: mapping
    private static func upsert(_ db: Database, _ d: PairedDevice) throws {
        try db.execute(sql: """
            INSERT INTO pairedDevice (id, brand, model, nickname, peripheralId, sourceKind, capabilities, status, addedAt, lastSeenAt)
            VALUES (?,?,?,?,?,?,?,?,?,?)
            ON CONFLICT(id) DO UPDATE SET brand=excluded.brand, model=excluded.model, nickname=excluded.nickname,
                peripheralId=excluded.peripheralId, sourceKind=excluded.sourceKind, capabilities=excluded.capabilities,
                status=excluded.status, lastSeenAt=excluded.lastSeenAt
        """, arguments: [d.id, d.brand, d.model, d.nickname, d.peripheralId, d.sourceKind.rawValue,
                         d.capabilities.map(\.rawValue).sorted().joined(separator: ","),
                         d.status.rawValue, d.addedAt, d.lastSeenAt])
    }

    private static func decode(_ row: Row) -> PairedDevice {
        // #1518: TRIM before matching. `Metric(rawValue:)` is exact, so a stored `"hr, hrv"` decoded to
        // `{hr}` — the whitespace-bearing token simply failed to parse and `compactMap` dropped it, losing
        // a real capability with nothing reporting it. Writes here are always canonical
        // (`map(\.rawValue).sorted().joined`), so a spaced token can only arrive from history: rows the
        // v36 migration rewrote before #1495 taught it to trim, or a restored backup.
        //
        // Fixing it on READ rather than with another migration is deliberate. A migration repairs the rows
        // that exist when it runs, once; trimming here self-heals every row every time it is read, including
        // any that arrive later from a restore. Kotlin never needed this — it keeps `capabilities` as a
        // String and normalises it at the registry layer, so it has no typed decode to lose anything in.
        var caps = Set(
            (row["capabilities"] as String)
                .split(separator: ",")
                .compactMap { Metric(rawValue: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        )
        // #548: calibrated SpO₂ % is never produced from a live WHOOP path — drop a stale registry bit
        // so Devices / day-owner UI never advertise a capability AnalyticsEngine will not fill.
        let brand = row["brand"] as String
        let id = row["id"] as String
        if brand.caseInsensitiveCompare("WHOOP") == .orderedSame
            || id == "my-whoop"
            || id.hasPrefix("whoop-") {
            caps = WhoopLiveCapabilities.withoutCalibratedSpo2(caps)
        }
        return PairedDevice(id: id, brand: brand, model: row["model"], nickname: row["nickname"],
                            peripheralId: row["peripheralId"],
                            sourceKind: SourceKind(rawValue: row["sourceKind"]) ?? .liveBLE,
                            capabilities: caps, status: DeviceStatus(rawValue: row["status"]) ?? .paired,
                            addedAt: row["addedAt"], lastSeenAt: row["lastSeenAt"])
    }
}
