import XCTest
import GRDB
@testable import WhoopStore

final class DeviceRegistryStoreTests: XCTestCase {
    private func makeDB() throws -> DatabaseQueue {
        let dbq = try DatabaseQueue()
        try WhoopStore.makeMigrator().migrate(dbq)   // applies through v15, seeds 'my-whoop' active
        return dbq
    }

    /// #1518: a stored row carrying whitespace still names real capabilities, and every one of them must
    /// survive the decode.
    ///
    /// Written with raw SQL on purpose: `add` always joins canonical rawValues, so it cannot reproduce the
    /// state this guards. A spaced token reaches the column from history — the v36 migration rewrote rows
    /// in place before #1495 taught it to trim, so an upgraded install can be holding exactly this — or
    /// from a restored backup.
    ///
    /// Before the fix `Metric(rawValue:)` matched exactly, so every spaced token failed to parse and
    /// `compactMap` dropped it: this row decoded to `{hr}` alone, silently losing three capabilities.
    func testDecodeTrimsWhitespaceBearingCapabilityTokens() throws {
        let dbq = try makeDB()
        try dbq.write { db in
            try db.execute(sql: "UPDATE pairedDevice SET capabilities = ? WHERE id = 'my-whoop'",
                           arguments: ["hr, hrv,\tskinTemp , spo2 , sleep"])
        }
        let store = DeviceRegistryStore(dbQueue: dbq)
        let device = try XCTUnwrap(store.all().first(where: { $0.id == "my-whoop" }))
        // spo2 is absent because a WHOOP row drops calibrated SpO₂ (#548) — not because it failed to parse.
        XCTAssertEqual(device.capabilities, [.hr, .hrv, .skinTemp, .sleep])
    }

    func testSeededWhoopIsActive() throws {
        let store = DeviceRegistryStore(dbQueue: try makeDB())
        let devices = try store.all()
        XCTAssertEqual(devices.count, 1)
        XCTAssertEqual(devices.first?.id, "my-whoop")
        XCTAssertEqual(try store.activeDeviceId(), "my-whoop")
    }

    func testSetActiveEnforcesSingleActive() throws {
        let store = DeviceRegistryStore(dbQueue: try makeDB())
        try store.add(PairedDevice(id: "polar-1", brand: "Polar", model: "H10", sourceKind: .liveBLE,
                                   capabilities: [.hr, .hrv], status: .paired, addedAt: 1, lastSeenAt: 1))
        try store.setActive("polar-1")
        XCTAssertEqual(try store.activeDeviceId(), "polar-1")
        let statuses = Dictionary(uniqueKeysWithValues: try store.all().map { ($0.id, $0.status) })
        XCTAssertEqual(statuses["polar-1"], .active)
        XCTAssertEqual(statuses["my-whoop"], .paired)   // the previously-active device was demoted
        XCTAssertEqual(try store.all().filter { $0.status == .active }.count, 1)  // I1
    }

    func testArchiveKeepsRowAndClearsActive() throws {
        let store = DeviceRegistryStore(dbQueue: try makeDB())
        try store.archive("my-whoop")
        XCTAssertEqual(try store.all().first?.status, .archived)   // I4: row kept
        XCTAssertNil(try store.activeDeviceId())
    }

    // #1193: unlike `archive` (which keeps the row so it lingers in "Removed"), `remove` hard-deletes the
    // registry entry so a duplicate/stale strap can be purged entirely — and touches only the given id.
    func testRemoveDeletesOnlyTheGivenRegistryRow() throws {
        let store = DeviceRegistryStore(dbQueue: try makeDB())
        try store.add(PairedDevice(id: "whoop-DEAD", brand: "WHOOP", model: "4.0", sourceKind: .liveBLE,
                                   capabilities: [.hr], status: .archived, addedAt: 2, lastSeenAt: 2))
        XCTAssertEqual(Set(try store.all().map(\.id)), ["my-whoop", "whoop-DEAD"])
        try store.remove("whoop-DEAD")
        XCTAssertEqual(try store.all().map(\.id), ["my-whoop"])     // duplicate purged, seed untouched
    }

    func testRemoveIsANoOpForAnAbsentId() throws {
        let store = DeviceRegistryStore(dbQueue: try makeDB())
        try store.remove("whoop-never-existed")                    // must not throw
        XCTAssertEqual(try store.all().map(\.id), ["my-whoop"])
    }

    func testSeededWhoopHasNilPeripheralId() throws {
        // v16 applies cleanly: the seeded my-whoop row exists with peripheralId nil (it connects to
        // "any WHOOP" today; it adopts its peripheral id later).
        let store = DeviceRegistryStore(dbQueue: try makeDB())
        let seeded = try store.all().first
        XCTAssertEqual(seeded?.id, "my-whoop")
        XCTAssertNil(seeded?.peripheralId)
    }

    func testPeripheralIdRoundTripsThroughAddAndAll() throws {
        let store = DeviceRegistryStore(dbQueue: try makeDB())
        let pid = "8E1A2B3C-4D5E-6F70-8192-A3B4C5D6E7F8"
        try store.add(PairedDevice(id: "whoop-\(pid)", brand: "WHOOP", model: "WHOOP 5.0",
                                   peripheralId: pid, sourceKind: .liveBLE,
                                   capabilities: [.hr, .hrv], status: .paired, addedAt: 10, lastSeenAt: 10))
        let fetched = try store.all().first { $0.id == "whoop-\(pid)" }
        XCTAssertEqual(fetched?.peripheralId, pid)
    }

    func testSetPeripheralIdUpdatesIt() throws {
        let store = DeviceRegistryStore(dbQueue: try makeDB())
        XCTAssertNil(try store.all().first { $0.id == "my-whoop" }?.peripheralId)
        let pid = "11111111-2222-3333-4444-555555555555"
        try store.setPeripheralId("my-whoop", peripheralId: pid)
        XCTAssertEqual(try store.all().first { $0.id == "my-whoop" }?.peripheralId, pid)
        // passing nil un-adopts it
        try store.setPeripheralId("my-whoop", peripheralId: nil)
        XCTAssertNil(try store.all().first { $0.id == "my-whoop" }?.peripheralId)
    }

    func testDeviceForPeripheralIdFindsIt() throws {
        let store = DeviceRegistryStore(dbQueue: try makeDB())
        let pid = "ABCDEF01-2345-6789-ABCD-EF0123456789"
        XCTAssertNil(try store.device(forPeripheralId: pid))   // none adopted yet
        try store.setPeripheralId("my-whoop", peripheralId: pid)
        XCTAssertEqual(try store.device(forPeripheralId: pid)?.id, "my-whoop")
        XCTAssertNil(try store.device(forPeripheralId: "no-such-peripheral"))
    }

    // ah-delete (#616): deleteAllData(deviceId: "apple-health") clears every row stored under the
    // Apple-Health source across the deviceId-keyed tables, while leaving another device's rows untouched.
    func testDeleteAllDataClearsOnlyTheTargetDevicesRows() throws {
        let dbq = try makeDB()
        let store = DeviceRegistryStore(dbQueue: dbq)

        // Seed apple-health + my-whoop rows in two device-scoped tables (appleDaily + metricSeries).
        try dbq.write { db in
            for dev in ["apple-health", "my-whoop"] {
                try db.execute(sql: "INSERT INTO appleDaily (deviceId, day, steps) VALUES (?, ?, ?)",
                               arguments: [dev, "2026-06-15", 1234])
                try db.execute(sql: "INSERT INTO metricSeries (deviceId, day, key, value) VALUES (?, ?, ?, ?)",
                               arguments: [dev, "2026-06-15", "steps", 1234.0])
            }
        }

        func count(_ table: String, _ deviceId: String) throws -> Int {
            try dbq.read { db in
                try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM \(table) WHERE deviceId = ?",
                                 arguments: [deviceId]) ?? 0
            }
        }

        // Both devices start with a row in each table.
        XCTAssertEqual(try count("appleDaily", "apple-health"), 1)
        XCTAssertEqual(try count("metricSeries", "apple-health"), 1)
        XCTAssertEqual(try count("appleDaily", "my-whoop"), 1)

        try store.deleteAllData(deviceId: "apple-health")

        // The apple-health rows are gone everywhere; my-whoop's rows survive.
        XCTAssertEqual(try count("appleDaily", "apple-health"), 0)
        XCTAssertEqual(try count("metricSeries", "apple-health"), 0)
        XCTAssertEqual(try count("appleDaily", "my-whoop"), 1)
        XCTAssertEqual(try count("metricSeries", "my-whoop"), 1)

        // The registry row itself is never touched by a delete-data op (the seeded my-whoop remains).
        XCTAssertEqual(try store.all().count, 1)
        XCTAssertEqual(try store.activeDeviceId(), "my-whoop")
    }

    /// B02: a full reset takes its ids from the rows, so import sources that are not paired hardware
    /// (Strava, a brand added later) are deleted too.
    func testRecordedDeviceIdsNamesImportSources() async throws {
        let store = try await WhoopStore.inMemory()
        let ids = ["my-whoop", "apple-health", "activity-file", "strava", "strava-import", "brand-not-yet-known"]
        for (i, id) in ids.enumerated() {
            let w = WorkoutRow(startTs: 1_000 + i, endTs: 2_000 + i, sport: "Running", source: id,
                               durationS: 1000, energyKcal: nil, avgHr: nil, maxHr: nil, strain: nil,
                               distanceM: nil, zonesJSON: nil, notes: nil, steps: nil, kcalTyped: nil, avgHrTyped: nil)
            try await store.upsertWorkouts([w], deviceId: id)
        }
        let recorded = try await store.recordedDeviceIds()
        XCTAssertTrue(Set(ids).isSubset(of: recorded), "missing: \(Set(ids).subtracting(recorded))")
        for id in recorded { try await store.deleteAllData(deviceId: id) }
        for id in ids {
            let left = try await store.workouts(deviceId: id, from: 0, to: 10_000, limit: 10)
            XCTAssertTrue(left.isEmpty, id)
        }
    }

    // Regression guard (audit finding): every table with a `deviceId` column MUST appear in
    // `deviceScopedTables`, or `deleteAllData` silently leaves that device's rows behind — a privacy
    // defect for a delete-means-gone app. Enumerate the live schema and fail if any deviceId-keyed table
    // is uncovered, so a future migration that adds one can't reintroduce the gap.
    func testDeviceScopedTablesCoversEveryDeviceIdKeyedTable() throws {
        let dbq = try makeDB()
        let uncovered = try dbq.read { db -> [String] in
            let tables = try String.fetchAll(db, sql: """
                SELECT name FROM sqlite_master
                WHERE type = 'table' AND name NOT LIKE 'sqlite_%' AND name NOT LIKE 'grdb_%'
            """)
            var missing: [String] = []
            for table in tables {
                let cols = try Row.fetchAll(db, sql: "PRAGMA table_info(\(table))")
                let hasDeviceId = cols.contains { ($0["name"] as String?) == "deviceId" }
                if hasDeviceId && !DeviceRegistryStore.deviceScopedTables.contains(table) {
                    missing.append(table)
                }
            }
            return missing
        }
        XCTAssertTrue(uncovered.isEmpty,
                      "deviceId-keyed tables missing from deviceScopedTables (deleteAllData would skip them): \(uncovered)")
    }

    func testDayOwnershipUpsertAndRead() throws {
        let store = DeviceRegistryStore(dbQueue: try makeDB())
        try store.setDayOwner(day: "2026-06-15", deviceId: "my-whoop", locked: true)
        XCTAssertEqual(try store.dayOwner("2026-06-15")?.deviceId, "my-whoop")
        XCTAssertEqual(try store.dayOwner("2026-06-15")?.locked, true)
        XCTAssertNil(try store.dayOwner("2000-01-01"))
        // upsert: re-writing the same day replaces the owner + locked flag (no duplicate row)
        try store.setDayOwner(day: "2026-06-15", deviceId: "polar-1", locked: false)
        XCTAssertEqual(try store.dayOwner("2026-06-15")?.deviceId, "polar-1")
        XCTAssertEqual(try store.dayOwner("2026-06-15")?.locked, false)
    }

    // MARK: #771 — adopt the ring's stable serial id (scoped to the active CB-UUID row only).

    private func addOura(_ store: DeviceRegistryStore, _ id: String, model: String = "Oura Ring 3",
                         peripheralId: String? = nil, status: DeviceStatus, addedAt: Int) throws {
        try store.add(PairedDevice(id: id, brand: "Oura", model: model, peripheralId: peripheralId ?? String(id.dropFirst(5)),
                                   sourceKind: .oura, capabilities: [.hr, .sleep], status: status,
                                   addedAt: addedAt, lastSeenAt: addedAt))
    }
    private func hrCount(_ dbq: DatabaseQueue, _ id: String) throws -> Int {
        try dbq.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM hrSample WHERE deviceId = ?", arguments: [id]) ?? 0 }
    }

    func testAdoptSerialRenamesWhenSerialIsNew() throws {
        let dbq = try makeDB(); let store = DeviceRegistryStore(dbQueue: dbq)
        let cbuuid = "oura-4DD70E24", serial = "oura-2H3B2405003655"
        try addOura(store, cbuuid, peripheralId: "4DD70E24", status: .paired, addedAt: 100)
        try store.setActive(cbuuid)
        try dbq.write { try $0.execute(sql: "INSERT INTO hrSample (deviceId, ts, bpm) VALUES ('oura-4DD70E24', 10, 55)") }

        XCTAssertTrue(try store.adoptSerialIdentity(from: cbuuid, to: serial))

        XCTAssertEqual(try hrCount(dbq, serial), 1)          // data moved onto the serial id
        XCTAssertEqual(try hrCount(dbq, cbuuid), 0)
        let ids = Set(try store.all().map(\.id))
        XCTAssertEqual(ids, ["my-whoop", serial])            // provisional CB-UUID row renamed away
        let row = try store.all().first { $0.id == serial }
        XCTAssertEqual(row?.peripheralId, "4DD70E24")        // BLE identity carried over → reconnect works
        XCTAssertEqual(row?.model, "Oura Ring 3")
    }

    /// The computed sibling must travel with the pairing.
    ///
    /// Every strap owns a second id, `<deviceId>-noop`, holding the days/workouts/series the engine
    /// DERIVES. It never equals `activeId`, so an exact-match re-key left it behind while the next scoring
    /// pass wrote under `<serialId>-noop` — stranding the computed history under an id nothing reads
    /// again, which is the orphaned-history failure adoption exists to prevent. A ring has no computed
    /// sibling, so the shipped Oura path could never surface this.
    func testAdoptSerialCarriesTheComputedSibling() throws {
        let dbq = try makeDB(); let store = DeviceRegistryStore(dbQueue: dbq)
        let cbuuid = "whoop-4DD70E24", serial = "whoop-MGB1234567"
        try addOura(store, cbuuid, peripheralId: "4DD70E24", status: .paired, addedAt: 100)
        try store.setActive(cbuuid)
        try dbq.write { db in
            try db.execute(sql: "INSERT INTO hrSample (deviceId, ts, bpm) VALUES ('whoop-4DD70E24', 10, 55)")
            // the DERIVED half, under the computed sibling
            try db.execute(sql: "INSERT INTO hrSample (deviceId, ts, bpm) VALUES ('whoop-4DD70E24-noop', 11, 56)")
        }

        XCTAssertTrue(try store.adoptSerialIdentity(from: cbuuid, to: serial))

        XCTAssertEqual(try hrCount(dbq, serial), 1)
        XCTAssertEqual(try hrCount(dbq, cbuuid), 0)
        XCTAssertEqual(try hrCount(dbq, serial + "-noop"), 1, "computed rows must follow the pairing")
        XCTAssertEqual(try hrCount(dbq, cbuuid + "-noop"), 0, "and must not be left behind")
    }

    /// A PK clash on the COMPUTED side resolves the same way as on the real id: canonical wins, source is
    /// cleared, nothing is duplicated. Worth pinning separately because the clash is reachable only after
    /// a re-pair that already scored days under the serial's own computed sibling.
    func testAdoptSerialMergesComputedSiblingsOnClash() throws {
        let dbq = try makeDB(); let store = DeviceRegistryStore(dbQueue: dbq)
        let cbuuid = "whoop-0102A826", serial = "whoop-MGB7654321"
        try addOura(store, serial, peripheralId: "OLDPID", status: .paired, addedAt: 100)
        try addOura(store, cbuuid, peripheralId: "0102A826", status: .paired, addedAt: 200)
        try store.setActive(cbuuid)
        try dbq.write { db in
            try db.execute(sql: "INSERT INTO hrSample (deviceId, ts, bpm) VALUES ('whoop-MGB7654321-noop', 10, 50)")
            try db.execute(sql: "INSERT INTO hrSample (deviceId, ts, bpm) VALUES ('whoop-0102A826-noop', 20, 60)")
        }

        try store.adoptSerialIdentity(from: cbuuid, to: serial)

        XCTAssertEqual(try hrCount(dbq, serial + "-noop"), 2)
        XCTAssertEqual(try hrCount(dbq, cbuuid + "-noop"), 0)
    }

    func testAdoptSerialMergesWhenSerialAlreadyExists() throws {
        let dbq = try makeDB(); let store = DeviceRegistryStore(dbQueue: dbq)
        let serial = "oura-2H3B2405003655", cbuuid2 = "oura-0102A826"
        try addOura(store, serial, peripheralId: "OLDPID", status: .paired, addedAt: 100)   // prior pairing
        try addOura(store, cbuuid2, peripheralId: "0102A826", status: .paired, addedAt: 200)
        try store.setActive(cbuuid2)
        try dbq.write { db in
            try db.execute(sql: "INSERT INTO hrSample (deviceId, ts, bpm) VALUES ('oura-2H3B2405003655', 10, 50)")
            try db.execute(sql: "INSERT INTO hrSample (deviceId, ts, bpm) VALUES ('oura-0102A826', 20, 60)")
        }
        try store.adoptSerialIdentity(from: cbuuid2, to: serial)

        XCTAssertEqual(try hrCount(dbq, serial), 2)          // both beats now under the serial id
        XCTAssertEqual(try hrCount(dbq, cbuuid2), 0)
        XCTAssertEqual(Set(try store.all().map(\.id)), ["my-whoop", serial])
        let row = try store.all().first { $0.id == serial }
        XCTAssertEqual(row?.peripheralId, "0102A826")        // fresh pairing's BLE identity carried onto serial
    }

    func testAdoptSerialLeavesOtherOuraPairingsUntouched() throws {
        let dbq = try makeDB(); let store = DeviceRegistryStore(dbQueue: dbq)
        let other = "oura-99B6BA9D", cbuuid = "oura-D6235E4F", serial = "oura-2H3B2405003655"
        try addOura(store, other, status: .archived, addedAt: 50)     // a past pairing, NOT to be touched
        try addOura(store, cbuuid, peripheralId: "D6235E4F", status: .paired, addedAt: 300)
        try store.setActive(cbuuid)
        try dbq.write { db in
            try db.execute(sql: "INSERT INTO hrSample (deviceId, ts, bpm) VALUES ('oura-99B6BA9D', 1, 44)")
            try db.execute(sql: "INSERT INTO hrSample (deviceId, ts, bpm) VALUES ('oura-D6235E4F', 2, 70)")
        }
        try store.adoptSerialIdentity(from: cbuuid, to: serial)

        // The other pairing's row + data survive verbatim; only the active CB-UUID was folded into the serial.
        XCTAssertEqual(try hrCount(dbq, other), 1)
        XCTAssertNotNil(try store.all().first { $0.id == other })
        XCTAssertEqual(try hrCount(dbq, serial), 1)
        XCTAssertEqual(Set(try store.all().map(\.id)), ["my-whoop", other, serial])
    }

    func testAdoptSerialNoOpWhenSameOrAbsent() throws {
        let store = DeviceRegistryStore(dbQueue: try makeDB())
        XCTAssertFalse(try store.adoptSerialIdentity(from: "oura-X", to: "oura-X"))       // same id
        XCTAssertFalse(try store.adoptSerialIdentity(from: "oura-absent", to: "oura-Y"))  // no active row
    }

    /// The legacy strap forgotten and paired again must fold back onto `my-whoop`, or the new row's
    /// fresh minutes win the day and the night recorded under the seed stops scoring recovery.
    ///
    /// The pair is written raw: `add` now folds it on the spot (see the tests below), so this is the shape
    /// an install written before that already holds, which the launch repair heals.
    func testReclaimLegacyWhoopFoldsARePairedStrapBack() throws {
        let dbq = try makeDB(); let store = DeviceRegistryStore(dbQueue: dbq)
        try store.setPeripheralId("my-whoop", peripheralId: "0BADC0DE")
        try store.archive("my-whoop")
        try dbq.write { db in
            try db.execute(sql: """
                INSERT INTO pairedDevice (id, brand, model, peripheralId, sourceKind, capabilities, status, addedAt, lastSeenAt)
                VALUES ('whoop-5A00012345', 'WHOOP', '5.0 MG', '0BADC0DE', 'liveBLE', 'hr,hrv,steps', 'paired', 200, 200)
                """)
        }
        try store.setActive("whoop-5A00012345")
        try dbq.write { db in
            try db.execute(sql: "INSERT INTO hrSample (deviceId, ts, bpm) VALUES ('my-whoop', 10, 55)")
            try db.execute(sql: "INSERT INTO hrSample (deviceId, ts, bpm) VALUES ('whoop-5A00012345', 20, 60)")
        }

        XCTAssertTrue(try store.reclaimLegacyWhoop())

        XCTAssertEqual(try store.activeDeviceId(), "my-whoop")
        XCTAssertEqual(Set(try store.all().map(\.id)), ["my-whoop"])
        XCTAssertEqual(try hrCount(dbq, "my-whoop"), 2)
        XCTAssertEqual(try store.all().first?.capabilities, [.hr, .hrv, .steps])
        XCTAssertFalse(try store.reclaimLegacyWhoop())   // idempotent
    }

    /// Forget (archive) then pair the same strap again: `add` folds it onto the archived seed at once, and
    /// the id it returns is the one to activate.
    func testForgetThenPairAgainFoldsOnAdd() throws {
        let dbq = try makeDB(); let store = DeviceRegistryStore(dbQueue: dbq)
        try store.setPeripheralId("my-whoop", peripheralId: "0BADC0DE")
        try store.archive("my-whoop")
        try dbq.write { try $0.execute(sql: "INSERT INTO hrSample (deviceId, ts, bpm) VALUES ('my-whoop', 10, 55)") }
        let id = try store.add(PairedDevice(id: "whoop-0BADC0DE", brand: "WHOOP", model: "5.0 MG", peripheralId: "0BADC0DE",
                                            sourceKind: .liveBLE, capabilities: [.hr, .hrv, .steps], status: .paired,
                                            addedAt: 200, lastSeenAt: 200))
        XCTAssertEqual(id, "my-whoop")
        XCTAssertEqual(try store.all().first?.status, .paired, "out of the archive, ready to be activated")
        try store.setActive(id)
        XCTAssertEqual(try store.activeDeviceId(), "my-whoop")
        XCTAssertEqual(Set(try store.all().map(\.id)), ["my-whoop"])
        XCTAssertEqual(try store.all().first?.capabilities, [.hr, .hrv, .steps])
        XCTAssertEqual(try hrCount(dbq, "my-whoop"), 1)
    }

    /// A different strap (another peripheral) is a real second device and keeps its own row.
    func testReclaimLegacyWhoopLeavesADifferentStrapAlone() throws {
        let store = DeviceRegistryStore(dbQueue: try makeDB())
        try store.setPeripheralId("my-whoop", peripheralId: "0BADC0DE")
        try store.archive("my-whoop")
        try store.add(PairedDevice(id: "whoop-OTHER", brand: "WHOOP", model: "5.0 MG", peripheralId: "AAAA1111",
                                   sourceKind: .liveBLE, capabilities: [.hr], status: .paired, addedAt: 200, lastSeenAt: 200))
        try store.setActive("whoop-OTHER")
        XCTAssertFalse(try store.reclaimLegacyWhoop())
        XCTAssertEqual(try store.activeDeviceId(), "whoop-OTHER")
    }

    /// Two active rows (a backup imported beside an adopted strap) resolve to the real strap, not the
    /// seeded alias that holds no days. Ported from DX23876 f8781bac4.
    func testTwoActiveDevicesResolveToTheStrapInUse() throws {
        let dbq = try makeDB()
        let store = DeviceRegistryStore(dbQueue: dbq)
        try store.add(PairedDevice(id: "whoop-5AG", brand: "WHOOP", model: "5.0", sourceKind: .liveBLE,
                                   capabilities: [.hr], status: .paired, addedAt: 1, lastSeenAt: 5))
        try dbq.write { try $0.execute(sql: "UPDATE pairedDevice SET status = 'active'") }
        XCTAssertEqual(try store.all().filter { $0.status == .active }.count, 2)
        XCTAssertEqual(try store.activeDeviceId(), "whoop-5AG")
    }

    func testTwoRealStrapsResolveToTheOneSeenLast() throws {
        let dbq = try makeDB()
        let store = DeviceRegistryStore(dbQueue: dbq)
        try store.add(PairedDevice(id: "whoop-a", brand: "WHOOP", model: "5.0", sourceKind: .liveBLE,
                                   capabilities: [.hr], status: .paired, addedAt: 1, lastSeenAt: 9))
        try store.add(PairedDevice(id: "whoop-b", brand: "WHOOP", model: "5.0", sourceKind: .liveBLE,
                                   capabilities: [.hr], status: .paired, addedAt: 1, lastSeenAt: 42))
        try dbq.write { try $0.execute(sql: "UPDATE pairedDevice SET status = 'active' WHERE id != 'my-whoop'") }
        XCTAssertEqual(try store.activeDeviceId(), "whoop-b")
    }

    // MARK: one strap, one row (gdorgian/aura#10)

    private func whoop(_ id: String, peripheralId: String?, nickname: String? = nil, model: String = "4.0",
                       status: DeviceStatus = .paired, addedAt: Int) -> PairedDevice {
        PairedDevice(id: id, brand: "WHOOP", model: model, nickname: nickname, peripheralId: peripheralId,
                     sourceKind: .liveBLE, capabilities: [.hr, .hrv, .skinTemp], status: status,
                     addedAt: addedAt, lastSeenAt: addedAt)
    }

    private func insertHR(_ dbq: DatabaseQueue, _ id: String, _ ts: Int) throws {
        try dbq.write { try $0.execute(sql: "INSERT INTO hrSample (deviceId, ts, bpm) VALUES (?, ?, 60)", arguments: [id, ts]) }
    }

    /// Raw insert: the shape an install written before the fold already holds.
    private func insertRow(_ dbq: DatabaseQueue, _ d: PairedDevice) throws {
        try dbq.write { db in
            try db.execute(sql: """
                INSERT INTO pairedDevice (id, brand, model, nickname, peripheralId, sourceKind, capabilities, status, addedAt, lastSeenAt)
                VALUES (?, ?, ?, ?, ?, ?, 'hr,hrv', ?, ?, ?)
                """, arguments: [d.id, d.brand, d.model, d.nickname, d.peripheralId, d.sourceKind.rawValue,
                                 d.status.rawValue, d.addedAt, d.lastSeenAt])
        }
    }

    /// Pairing the strap the seed already adopted folds onto the seed and keeps the pairing's name.
    func testAddSamePeripheralAsSeedFoldsIntoSeed() throws {
        let dbq = try makeDB(); let store = DeviceRegistryStore(dbQueue: dbq)
        try store.setPeripheralId("my-whoop", peripheralId: "UUID-1")
        try insertHR(dbq, "my-whoop", 10)

        let id = try store.add(whoop("whoop-UUID-1", peripheralId: "uuid-1 ", nickname: "Band A", addedAt: 200))

        XCTAssertEqual(id, "my-whoop", "add names the survivor, so the caller activates a row that exists")
        let rows = try store.all()
        XCTAssertEqual(rows.map(\.id), ["my-whoop"])
        XCTAssertEqual(rows.first?.nickname, "Band A")
        XCTAssertEqual(rows.first?.model, "4.0")
        XCTAssertEqual(rows.first?.status, .active, "the seed was active and stays active")
        XCTAssertEqual(try hrCount(dbq, "my-whoop"), 1)
    }

    /// Recordings under the pairing, and its computed sibling, move with the fold.
    func testFoldMovesRecordingsAndComputedSibling() throws {
        let dbq = try makeDB(); let store = DeviceRegistryStore(dbQueue: dbq)
        try store.setPeripheralId("my-whoop", peripheralId: "UUID-2")
        try insertHR(dbq, "my-whoop", 10)
        try insertHR(dbq, "whoop-UUID-2", 20)
        try insertHR(dbq, "whoop-UUID-2-noop", 21)

        try store.add(whoop("whoop-UUID-2", peripheralId: "UUID-2", addedAt: 200))

        XCTAssertEqual(try store.all().map(\.id), ["my-whoop"])
        XCTAssertEqual(try hrCount(dbq, "my-whoop"), 2)
        XCTAssertEqual(try hrCount(dbq, "my-whoop-noop"), 1)
        XCTAssertEqual(try hrCount(dbq, "whoop-UUID-2"), 0)
        XCTAssertEqual(try hrCount(dbq, "whoop-UUID-2-noop"), 0)
    }

    /// The seed stamping a strap a pairing row already holds folds that row onto the seed.
    func testSetPeripheralIdCollisionFolds() throws {
        let dbq = try makeDB(); let store = DeviceRegistryStore(dbQueue: dbq)
        try store.add(whoop("whoop-UUID-3", peripheralId: "UUID-3", nickname: "Band B", addedAt: 200))
        try insertHR(dbq, "whoop-UUID-3", 30)

        XCTAssertEqual(try store.setPeripheralId("my-whoop", peripheralId: "UUID-3"), "my-whoop")

        let rows = try store.all()
        XCTAssertEqual(rows.map(\.id), ["my-whoop"])
        XCTAssertEqual(rows.first?.nickname, "Band B")
        XCTAssertEqual(try hrCount(dbq, "my-whoop"), 1)
        XCTAssertEqual(try store.activeDeviceId(), "my-whoop")
    }

    /// A seed that never adopted a strap is not folded: the first pairing keeps its own row, so the
    /// serial adoption (#1303, which never touches the seed) still applies to it.
    func testBlankSeedIsNotFoldedOnFirstPairing() throws {
        let store = DeviceRegistryStore(dbQueue: try makeDB())
        XCTAssertEqual(try store.add(whoop("whoop-UUID-4", peripheralId: "UUID-4", addedAt: 200)), "whoop-UUID-4")
        XCTAssertEqual(Set(try store.all().map(\.id)), ["my-whoop", "whoop-UUID-4"])
    }

    /// Two straps with different peripherals stay two rows.
    func testTwoRealStrapsStayApart() throws {
        let dbq = try makeDB(); let store = DeviceRegistryStore(dbQueue: dbq)
        try store.setPeripheralId("my-whoop", peripheralId: "UUID-A")
        try store.add(whoop("whoop-UUID-B", peripheralId: "UUID-B", addedAt: 200))
        XCTAssertEqual(Set(try store.all().map(\.id)), ["my-whoop", "whoop-UUID-B"])
        XCTAssertFalse(try store.reclaimLegacyWhoop())
    }

    /// An install that already holds the pair: the launch repair folds it onto the seed, makes the seed
    /// active, and does nothing the second time.
    func testLaunchRepairFoldsAnExistingPairAndIsIdempotent() throws {
        let dbq = try makeDB(); let store = DeviceRegistryStore(dbQueue: dbq)
        try store.setPeripheralId("my-whoop", peripheralId: "UUID-9")
        try insertRow(dbq, whoop("whoop-UUID-9", peripheralId: "UUID-9", nickname: "Band A", status: .active, addedAt: 200))
        try dbq.write { try $0.execute(sql: "UPDATE pairedDevice SET status = 'paired' WHERE id = 'my-whoop'") }
        try insertHR(dbq, "my-whoop", 10)
        try insertHR(dbq, "whoop-UUID-9", 20)
        try insertHR(dbq, "whoop-UUID-9-noop", 21)

        XCTAssertTrue(try store.reclaimLegacyWhoop())

        let rows = try store.all()
        XCTAssertEqual(rows.map(\.id), ["my-whoop"])
        XCTAssertEqual(rows.first?.nickname, "Band A")
        XCTAssertEqual(try store.activeDeviceId(), "my-whoop")
        XCTAssertEqual(try hrCount(dbq, "my-whoop"), 2)
        XCTAssertEqual(try hrCount(dbq, "my-whoop-noop"), 1)
        XCTAssertFalse(try store.reclaimLegacyWhoop())
    }

    /// The seed is active and the same strap was paired again: the pairing folds, the seed stays active.
    func testLaunchRepairFoldsWhileTheSeedIsActive() throws {
        let dbq = try makeDB(); let store = DeviceRegistryStore(dbQueue: dbq)
        try store.setPeripheralId("my-whoop", peripheralId: "UUID-5")
        try insertRow(dbq, whoop("whoop-UUID-5", peripheralId: "UUID-5", addedAt: 200))
        XCTAssertTrue(try store.reclaimLegacyWhoop())
        XCTAssertEqual(try store.all().map(\.id), ["my-whoop"])
        XCTAssertEqual(try store.activeDeviceId(), "my-whoop")
    }

    /// The reporter's install: a seed stamped with an old peripheral that an ARCHIVED second strap also
    /// carries, and the live strap under a fresh one. Nothing proves which strap the seed's nights are from,
    /// so every row and every sample stays where it is.
    func testStaleSeedBesideArchivedAndLiveRowDoesNotFold() throws {
        let dbq = try makeDB(); let store = DeviceRegistryStore(dbQueue: dbq)
        try store.setPeripheralId("my-whoop", peripheralId: "OLD-UUID")
        try insertRow(dbq, whoop("whoop-archived1", peripheralId: "OLD-UUID", model: "5.0 MG", status: .archived, addedAt: 150))
        try insertRow(dbq, whoop("whoop-live1", peripheralId: "NEW-UUID", status: .active, addedAt: 200))
        try dbq.write { try $0.execute(sql: "UPDATE pairedDevice SET status = 'paired' WHERE id = 'my-whoop'") }
        try insertHR(dbq, "my-whoop", 10)
        try insertHR(dbq, "whoop-archived1", 30)
        try insertHR(dbq, "whoop-live1", 40)

        XCTAssertFalse(try store.reclaimLegacyWhoop())
        XCTAssertEqual(try store.setPeripheralId("my-whoop", peripheralId: "OLD-UUID"), "my-whoop")

        XCTAssertEqual(Set(try store.all().map(\.id)), ["my-whoop", "whoop-archived1", "whoop-live1"])
        XCTAssertEqual(try hrCount(dbq, "my-whoop"), 1)
        XCTAssertEqual(try hrCount(dbq, "whoop-archived1"), 1)
        XCTAssertEqual(try hrCount(dbq, "whoop-live1"), 1)
        XCTAssertEqual(try store.activeDeviceId(), "whoop-live1")
    }

    /// A stale seed beside two live straps under fresh peripherals: three rows stay three rows.
    func testStaleSeedWithTwoLiveRowsDoesNotFold() throws {
        let dbq = try makeDB(); let store = DeviceRegistryStore(dbQueue: dbq)
        try store.setPeripheralId("my-whoop", peripheralId: "OLD-UUID")
        try store.add(whoop("whoop-UUID-B", peripheralId: "UUID-B", addedAt: 200))
        try store.add(whoop("whoop-UUID-C", peripheralId: "UUID-C", addedAt: 300))
        try store.setActive("whoop-UUID-B")
        XCTAssertFalse(try store.reclaimLegacyWhoop())
        XCTAssertEqual(Set(try store.all().map(\.id)), ["my-whoop", "whoop-UUID-B", "whoop-UUID-C"])
    }

    /// A live pairing beside an archived one with the same peripheral: the archived row is never folded away.
    func testArchivedPairingIsNeverFolded() throws {
        let dbq = try makeDB(); let store = DeviceRegistryStore(dbQueue: dbq)
        try insertRow(dbq, whoop("whoop-SERIAL1", peripheralId: "UUID-7", status: .archived, addedAt: 100))
        try insertHR(dbq, "whoop-SERIAL1", 10)
        XCTAssertEqual(try store.add(whoop("whoop-UUID-7", peripheralId: "UUID-7", addedAt: 200)), "whoop-UUID-7")
        XCTAssertFalse(try store.reclaimLegacyWhoop())
        XCTAssertEqual(Set(try store.all().map(\.id)), ["my-whoop", "whoop-SERIAL1", "whoop-UUID-7"])
        XCTAssertEqual(try hrCount(dbq, "whoop-SERIAL1"), 1)
    }

    /// Two live pairings of one strap with no seed involved fold onto the one added first.
    func testTwoLivePairingsFoldOntoTheFirstAdded() throws {
        let dbq = try makeDB(); let store = DeviceRegistryStore(dbQueue: dbq)
        try store.add(whoop("whoop-SERIAL2", peripheralId: "UUID-8", addedAt: 100))
        try insertHR(dbq, "whoop-UUID-8", 20)
        XCTAssertEqual(try store.add(whoop("whoop-UUID-8", peripheralId: "UUID-8", addedAt: 200)), "whoop-SERIAL2")
        XCTAssertEqual(Set(try store.all().map(\.id)), ["my-whoop", "whoop-SERIAL2"])
        XCTAssertEqual(try hrCount(dbq, "whoop-SERIAL2"), 1)
    }

    /// Only WHOOP rows fold: two rings carrying one peripheral id stay apart (a ring's key is keyed by id).
    func testNonWhoopRowsAreNeverFolded() throws {
        let store = DeviceRegistryStore(dbQueue: try makeDB())
        let ring = { (id: String, at: Int) in
            PairedDevice(id: id, brand: "Oura", model: "Oura Ring 4", peripheralId: "RING-1", sourceKind: .oura,
                         capabilities: [.hr], status: .paired, addedAt: at, lastSeenAt: at)
        }
        try store.add(ring("oura-A", 100))
        XCTAssertEqual(try store.add(ring("oura-B", 200)), "oura-B")
        XCTAssertEqual(Set(try store.all().map(\.id)), ["my-whoop", "oura-A", "oura-B"])
        XCTAssertFalse(try store.reclaimLegacyWhoop())
    }

    /// The #52 hand-off re-stamps a row that already had a strap. If a second live row holds that strap,
    /// the two are two straps' histories: nothing folds, nothing moves.
    func testReStampingARowThatHadAStrapNeverFolds() throws {
        let dbq = try makeDB(); let store = DeviceRegistryStore(dbQueue: dbq)
        try store.add(whoop("whoop-A", peripheralId: "P1", addedAt: 100))
        try store.add(whoop("whoop-B", peripheralId: "U", addedAt: 200))
        try store.setActive("whoop-A")
        try insertHR(dbq, "whoop-A", 10)
        try insertHR(dbq, "whoop-B", 20)

        XCTAssertEqual(try store.setPeripheralId("whoop-A", peripheralId: "U"), "whoop-A")

        XCTAssertEqual(Set(try store.all().map(\.id)), ["my-whoop", "whoop-A", "whoop-B"])
        XCTAssertEqual(try hrCount(dbq, "whoop-A"), 1)
        XCTAssertEqual(try hrCount(dbq, "whoop-B"), 1)
        XCTAssertFalse(try store.reclaimLegacyWhoop(), "the launch repair only folds pairs with the seed in them")
        XCTAssertEqual(try store.activeDeviceId(), "whoop-A")
    }

    /// Re-adding the folded pairing folds again and keeps exactly one active row.
    func testReAddAfterFoldKeepsOneActiveRow() throws {
        let store = DeviceRegistryStore(dbQueue: try makeDB())
        try store.setPeripheralId("my-whoop", peripheralId: "UUID-1")
        let first = try store.add(whoop("whoop-UUID-1", peripheralId: "UUID-1", addedAt: 200))
        try store.setActive(first)
        XCTAssertEqual(try store.add(whoop("whoop-UUID-1", peripheralId: "UUID-1", addedAt: 200)), "my-whoop")
        XCTAssertEqual(try store.activeDeviceId(), "my-whoop")
        XCTAssertEqual(try store.all().filter { $0.status == .active }.count, 1)
    }

    // MARK: wearer-confirmed merge (gdorgian/aura#10)

    /// The reporter's install: a stale seed (old peripheral), the live strap under a fresh one, and an
    /// archived 5.0 that shares the old peripheral. The wearer merges the seed: one live row is left, with
    /// the live strap's peripheral, every recording under it, and the archived row untouched.
    func testMergeStaleSeedIntoLiveRow() throws {
        let dbq = try makeDB(); let store = DeviceRegistryStore(dbQueue: dbq)
        try store.setPeripheralId("my-whoop", peripheralId: "OLD-UUID")
        try insertRow(dbq, whoop("whoop-archived1", peripheralId: "OLD-UUID", model: "5.0 MG", status: .archived, addedAt: 150))
        try insertRow(dbq, whoop("whoop-live1", peripheralId: "NEW-UUID", nickname: "Band A", status: .active, addedAt: 200))
        try dbq.write { try $0.execute(sql: "UPDATE pairedDevice SET status = 'paired' WHERE id = 'my-whoop'") }
        try insertHR(dbq, "my-whoop", 10)
        try insertHR(dbq, "my-whoop-noop", 11)
        try insertHR(dbq, "whoop-live1", 40)
        try insertHR(dbq, "whoop-live1-noop", 41)
        try insertHR(dbq, "whoop-archived1", 30)

        let rows = try store.all()
        let seed = try XCTUnwrap(rows.first { $0.id == "my-whoop" })
        let live = try XCTUnwrap(rows.first { $0.id == "whoop-live1" })
        XCTAssertEqual(DeviceRegistryStore.mergeTarget(for: seed, in: rows)?.id, "whoop-live1")
        XCTAssertNil(DeviceRegistryStore.mergeTarget(for: live, in: rows), "the row kept never offers the merge")

        let kept = try XCTUnwrap(try store.merge("my-whoop", into: "whoop-live1"))

        let after = try store.all()
        let live2 = after.filter { $0.status != .archived }
        XCTAssertEqual(live2.map(\.id), [kept])
        XCTAssertEqual(live2.first?.peripheralId, "NEW-UUID")
        XCTAssertEqual(live2.first?.model, "4.0")
        XCTAssertEqual(live2.first?.nickname, "Band A")
        XCTAssertEqual(try store.activeDeviceId(), kept)
        XCTAssertEqual(try hrCount(dbq, kept), 2)
        XCTAssertEqual(try hrCount(dbq, kept + "-noop"), 2)
        for gone in ["my-whoop", "whoop-live1"] where gone != kept {
            XCTAssertEqual(try hrCount(dbq, gone), 0)
            XCTAssertEqual(try hrCount(dbq, gone + "-noop"), 0)
        }
        let archived = try XCTUnwrap(after.first { $0.id == "whoop-archived1" })
        XCTAssertEqual(archived.status, .archived)
        XCTAssertEqual(archived.peripheralId, "OLD-UUID")
        XCTAssertEqual(try hrCount(dbq, "whoop-archived1"), 1)
    }

    /// Two real pairings of the same family, no seed: they may be two straps the wearer owns, so no offer
    /// and the store refuses. Same-strap pairings without the seed are folded by `foldDuplicate` instead.
    func testMergeRefusesTwoPairingsWithoutTheSeed() throws {
        let dbq = try makeDB(); let store = DeviceRegistryStore(dbQueue: dbq)
        try insertRow(dbq, whoop("whoop-old", peripheralId: "UUID-O", addedAt: 100))
        try insertRow(dbq, whoop("whoop-new", peripheralId: "UUID-N", status: .active, addedAt: 200))
        try dbq.write { try $0.execute(sql: "DELETE FROM pairedDevice WHERE id = 'my-whoop'") }
        try insertHR(dbq, "whoop-old", 10)
        let rows = try store.all()
        let old = try XCTUnwrap(rows.first { $0.id == "whoop-old" })
        XCTAssertNil(DeviceRegistryStore.mergeTarget(for: old, in: rows))
        XCTAssertNil(try store.merge("whoop-old", into: "whoop-new"))
        XCTAssertEqual(Set(try store.all().map(\.id)), ["whoop-old", "whoop-new"])
        XCTAssertEqual(try hrCount(dbq, "whoop-old"), 1)
    }

    /// Never an archived row, never a 4.0 with a 5/MG, never a non-WHOOP or imported row.
    func testMergeRefusesArchivedOtherFamilyAndOtherSources() throws {
        let dbq = try makeDB(); let store = DeviceRegistryStore(dbQueue: dbq)
        // The seed is a labelled 4.0 here, so each refusal below is for the other row alone.
        try store.setPeripheralId("my-whoop", peripheralId: "UUID-L")
        try store.setModel("my-whoop", model: "4.0")
        try insertRow(dbq, whoop("whoop-arch", peripheralId: "UUID-A", status: .archived, addedAt: 150))
        try insertRow(dbq, whoop("whoop-five", peripheralId: "UUID-5", model: "5.0 MG", addedAt: 160))
        try insertRow(dbq, PairedDevice(id: "oura-1", brand: "Oura", model: "Oura Ring 3", nickname: nil, peripheralId: "UUID-R",
                                        sourceKind: .liveBLE, capabilities: [.hr], status: .paired, addedAt: 170, lastSeenAt: 170))
        try insertRow(dbq, PairedDevice(id: "whoop-csv", brand: "WHOOP", model: "4.0", nickname: nil, peripheralId: nil,
                                        sourceKind: .fileImport, capabilities: [.hr], status: .paired, addedAt: 180, lastSeenAt: 180))
        for id in ["whoop-arch", "whoop-five", "whoop-csv", "oura-1"] { try insertHR(dbq, id, 10) }

        let rows = try store.all()
        let seed = try XCTUnwrap(rows.first { $0.id == "my-whoop" })
        XCTAssertNil(DeviceRegistryStore.mergeTarget(for: seed, in: rows))
        for id in ["whoop-arch", "whoop-five", "oura-1", "whoop-csv"] {
            let row = try XCTUnwrap(rows.first { $0.id == id })
            XCTAssertNil(DeviceRegistryStore.mergeTarget(for: row, in: rows), id)
            XCTAssertNil(try store.merge(id, into: "my-whoop"), id)
            XCTAssertNil(try store.merge("my-whoop", into: id), id)
            XCTAssertEqual(try hrCount(dbq, id), 1, id)
        }
        XCTAssertEqual(try store.all().count, 5)
    }

    /// The seed's unlabelled "WHOOP" model carries no family, so it may merge with a 4.0.
    func testMergeAllowsTheUnlabelledSeedWithAnyFamily() throws {
        let rows = [whoop("my-whoop", peripheralId: "OLD", model: "WHOOP", addedAt: 100),
                    whoop("whoop-new", peripheralId: "NEW", status: .active, addedAt: 200)]
        XCTAssertEqual(DeviceRegistryStore.mergeTarget(for: rows[0], in: rows)?.id, "whoop-new")
    }
}
