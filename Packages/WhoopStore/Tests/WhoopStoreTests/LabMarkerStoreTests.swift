import XCTest
import GRDB
@testable import WhoopStore

final class LabMarkerStoreTests: XCTestCase {

    // MARK: - v17 migration (additive: new table + indexes, nothing else dropped)

    func testV17CreatesLabMarkerTable() async throws {
        let store = try await WhoopStore.inMemory()
        let tables = try await store.tableNames()
        XCTAssertTrue(tables.contains("labMarker"))

        let pk = try await store.primaryKeyColumns("labMarker")
        XCTAssertEqual(pk, ["id"])

        let cols = try await store.columnNamesForTest(table: "labMarker")
        for c in ["id", "deviceId", "markerKey", "category", "day", "takenAt",
                  "value", "valueText", "unit", "source", "note", "referenceText"] {
            XCTAssertTrue(cols.contains(c), "labMarker missing column \(c)")
        }
    }

    func testV17CreatesIndexes() async throws {
        let store = try await WhoopStore.inMemory()
        let names = try await store.indexNamesForTest(table: "labMarker")
        XCTAssertTrue(names.contains("idx_labMarker_natural"))
        XCTAssertTrue(names.contains("idx_labMarker_device_marker_takenAt"))
        XCTAssertTrue(names.contains("idx_labMarker_device_category"))
    }

    /// Additive: v17 must not drop any table that existed before it (incl. metricSeries,
    /// the projection sink).
    func testV17IsAdditive() async throws {
        let store = try await WhoopStore.inMemory()
        let tables = try await store.tableNames()
        for t in ["device", "hrSample", "rrInterval", "event", "battery", "rawBatch",
                  "sleepSession", "dailyMetric", "journal", "workout", "appleDaily",
                  "metricSeries", "pairedDevice", "dayOwnership"] {
            XCTAssertTrue(tables.contains(t), "v17 must not drop \(t)")
        }
    }

    func testSchemaVersionIs18() {
        XCTAssertEqual(WhoopStoreInfo.schemaVersion, 18)
    }

    // MARK: - helpers

    private func mk(
        id: String, key: String, day: String, takenAt: Int,
        value: Double?, valueText: String? = nil, source: String = "manual",
        category: String = "bloodPanel", unit: String = "mmol/L"
    ) -> LabMarkerRow {
        LabMarkerRow(id: id, deviceId: "my-whoop", markerKey: key, category: category,
                     day: day, takenAt: takenAt, value: value, valueText: valueText,
                     unit: unit, source: source, note: nil, referenceText: nil)
    }

    // MARK: - upsert + read by marker / category / keys present

    func testUpsertReadByMarkerAndCategory() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.upsertLabMarkers([
            mk(id: "a", key: "ldl", day: "2026-01-10", takenAt: 1_736_500_000, value: 3.4),
            mk(id: "b", key: "ldl", day: "2026-03-10", takenAt: 1_741_600_000, value: 3.1),
            mk(id: "c", key: "bp_systolic", day: "2026-03-10", takenAt: 1_741_600_500,
               value: 122, category: "bloodPressure", unit: "mmHg"),
        ])

        let ldl = try await store.labMarkers(deviceId: "my-whoop", markerKey: "ldl")
        XCTAssertEqual(ldl.map { $0.takenAt }, [1_736_500_000, 1_741_600_000], "oldest first")
        XCTAssertEqual(ldl.map { $0.value }, [3.4, 3.1])

        let bp = try await store.labMarkers(deviceId: "my-whoop", category: "bloodPressure")
        XCTAssertEqual(bp.map { $0.markerKey }, ["bp_systolic"])

        let keys = try await store.markerKeysPresent(deviceId: "my-whoop")
        XCTAssertEqual(keys, ["bp_systolic", "ldl"], "distinct + sorted ascending")
    }

    // MARK: - every device (bug 27 Nov 2026: a switch of active device hid the results)

    func testReadsAcrossDevicesAndShowsTheSameReadingOnce() async throws {
        let store = try await WhoopStore.inMemory()
        var health = mk(id: "h", key: "ldl", day: "2026-03-10", takenAt: 1_741_600_000, value: 3.1)
        health.deviceId = "apple-health"
        try await store.upsertLabMarkers([
            mk(id: "w", key: "ldl", day: "2026-01-10", takenAt: 1_736_500_000, value: 3.4),
            mk(id: "w2", key: "ldl", day: "2026-03-10", takenAt: 1_741_600_000, value: 3.1),
            health,
        ])
        let all = try await store.labMarkers(category: "bloodPanel")
        XCTAssertEqual(all.map { $0.takenAt }, [1_736_500_000, 1_741_600_000],
                       "both devices' results, the same reading once, oldest first")
        let keys = try await store.markerKeysPresent()
        XCTAssertEqual(keys, ["ldl"])
        // The old per-device read still sees only its own rows.
        let own = try await store.labMarkers(deviceId: "apple-health", category: "bloodPanel")
        XCTAssertEqual(own.count, 1)
    }

    /// The same reading typed in again under a second device: a WHOOP row and its Apple Health twin.
    private func twins(_ store: WhoopStore) async throws -> (whoop: LabMarkerRow, health: LabMarkerRow) {
        let whoop = mk(id: "w", key: "ldl", day: "2026-03-10", takenAt: 1_741_600_000, value: 3.1)
        var health = whoop
        (health.id, health.deviceId) = ("h", "apple-health")
        try await store.upsertLabMarkers([whoop, health])
        return (whoop, health)
    }

    func testAnEditedReadingDoesNotLeaveItsOldValueUnderAnotherDevice() async throws {
        let store = try await WhoopStore.inMemory()
        var edited = try await twins(store).whoop
        edited.value = 2.9
        try await store.upsertLabMarkers([edited], everyDevice: true)
        let shown = try await store.labMarkers(category: "bloodPanel")
        XCTAssertEqual(shown.map(\.value), [2.9], "one reading, with the new value")
    }

    func testAnImportLeavesAnotherDevicesRowAlone() async throws {
        let store = try await WhoopStore.inMemory()
        var imported = try await twins(store).whoop
        imported.value = 2.9
        try await store.upsertLabMarkers([imported])
        let stored = try await store.labMarkerRows(category: "bloodPanel")
        XCTAssertEqual(stored.first { $0.id == "h" }?.value, 3.1)
    }

    /// A report added again with its units after a change of active device: the row with the unit shows, both stay stored.
    func testTheRowWithAUnitShowsWhicheverDeviceCameFirst() async throws {
        for unitless in ["w", "h"] {
            let store = try await WhoopStore.inMemory()
            var (whoop, health) = try await twins(store)
            if unitless == "w" { whoop.unit = "" } else { health.unit = "" }
            try await store.upsertLabMarkers([whoop, health])
            let shown = try await store.labMarkers(category: "bloodPanel")
            XCTAssertEqual(shown.map(\.id), [unitless == "w" ? "h" : "w"])
            let stored = try await store.labMarkerRows(category: "bloodPanel")
            XCTAssertEqual(Set(stored.map(\.id)), ["w", "h"], "nothing is deleted")
        }
    }

    func testDeletingOneDevicesRowKeepsTheDayTheOtherDeviceStillHolds() async throws {
        let store = try await WhoopStore.inMemory()
        _ = try await twins(store)
        let stored = try await store.labMarkerRows(category: "bloodPanel")
        XCTAssertEqual(Set(stored.map(\.id)), ["w", "h"], "a report's delete sees both rows, though they show once")
        try await store.deleteLabMarker(id: "w")
        let left = try await store.labMarkers(category: "bloodPanel")
        XCTAssertEqual(left.map(\.id), ["h"], "only the row asked for goes")
        let projected = try await store.metricSeries(deviceId: WhoopStore.labBookSourceId,
                                                     key: "ldl", from: "2026-01-01", to: "2026-12-31")
        XCTAssertEqual(projected.map(\.value), [3.1], "the day's value stays while a row holds it")
    }

    // MARK: - idempotent by natural key (re-import does not duplicate)

    func testUpsertIdempotentByNaturalKey() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.upsertLabMarkers([
            mk(id: "a", key: "ldl", day: "2026-01-10", takenAt: 1_736_500_000, value: 3.4),
        ])
        // Same (deviceId, markerKey, takenAt, source) but a fresh id + new value → UPDATE, not insert.
        try await store.upsertLabMarkers([
            mk(id: "different-id", key: "ldl", day: "2026-01-10", takenAt: 1_736_500_000, value: 2.9),
        ])

        let ldl = try await store.labMarkers(deviceId: "my-whoop", markerKey: "ldl")
        XCTAssertEqual(ldl.count, 1, "same natural key must not duplicate")
        XCTAssertEqual(ldl[0].value, 2.9, "conflict updates value in place")
    }

    // MARK: - projection into metricSeries under lab-book

    func testWriteProjectsLatestNumericPerDayToMetricSeries() async throws {
        let store = try await WhoopStore.inMemory()
        // Two LDL readings on the SAME day — the later takenAt must win in the projection.
        try await store.upsertLabMarkers([
            mk(id: "a", key: "ldl", day: "2026-01-10", takenAt: 1_736_500_000, value: 3.4),
            mk(id: "b", key: "ldl", day: "2026-01-10", takenAt: 1_736_590_000, value: 3.0),
            mk(id: "c", key: "ldl", day: "2026-03-10", takenAt: 1_741_600_000, value: 2.8),
        ])

        let proj = try await store.metricSeries(deviceId: WhoopStore.labBookSourceId,
                                                key: "ldl", from: "2026-01-01", to: "2026-12-31")
        XCTAssertEqual(proj.map { $0.day }, ["2026-01-10", "2026-03-10"])
        XCTAssertEqual(proj.map { $0.value }, [3.0, 2.8], "latest-takenAt-per-day wins")
    }

    /// A qualitative (valueText-only) reading must NOT project a row into metricSeries.
    func testQualitativeReadingDoesNotProject() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.upsertLabMarkers([
            mk(id: "q", key: "covid_test", day: "2026-02-01", takenAt: 1_738_400_000,
               value: nil, valueText: "negative", source: "manual", category: "appointmentNote", unit: ""),
        ])
        let proj = try await store.metricSeries(deviceId: WhoopStore.labBookSourceId,
                                                key: "covid_test", from: "2026-01-01", to: "2026-12-31")
        XCTAssertEqual(proj.count, 0, "valueText-only readings don't project a REAL cell")
    }

    // MARK: - delete removes the marker row AND its projected day

    func testDeleteRemovesRowAndProjection() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.upsertLabMarkers([
            mk(id: "a", key: "ldl", day: "2026-01-10", takenAt: 1_736_500_000, value: 3.4),
        ])
        // Projection present.
        var proj = try await store.metricSeries(deviceId: WhoopStore.labBookSourceId,
                                                key: "ldl", from: "2026-01-01", to: "2026-12-31")
        XCTAssertEqual(proj.count, 1)

        let deleted = try await store.deleteLabMarker(id: "a")
        XCTAssertTrue(deleted)

        let rows = try await store.labMarkers(deviceId: "my-whoop", markerKey: "ldl")
        XCTAssertEqual(rows.count, 0, "marker row removed")
        proj = try await store.metricSeries(deviceId: WhoopStore.labBookSourceId,
                                            key: "ldl", from: "2026-01-01", to: "2026-12-31")
        XCTAssertEqual(proj.count, 0, "orphaned projected day removed")
    }

    /// Deleting ONE of several same-day readings re-projects from the remainder rather
    /// than dropping the day.
    func testDeleteOneOfManyReProjectsRemainder() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.upsertLabMarkers([
            mk(id: "a", key: "ldl", day: "2026-01-10", takenAt: 1_736_500_000, value: 3.4),
            mk(id: "b", key: "ldl", day: "2026-01-10", takenAt: 1_736_590_000, value: 3.0),
        ])
        // Latest (id b) currently projects 3.0. Delete it → 3.4 should project.
        _ = try await store.deleteLabMarker(id: "b")
        let proj = try await store.metricSeries(deviceId: WhoopStore.labBookSourceId,
                                                key: "ldl", from: "2026-01-01", to: "2026-12-31")
        XCTAssertEqual(proj.map { $0.value }, [3.4], "remaining same-day reading re-projects")
    }
}
