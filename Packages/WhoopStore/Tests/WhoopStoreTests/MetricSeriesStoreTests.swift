import XCTest
import GRDB
@testable import WhoopStore

final class MetricSeriesStoreTests: XCTestCase {

    // MARK: - migration (v9 creates the table with the right PK + index)

    func testV9CreatesMetricSeriesTable() async throws {
        let store = try await WhoopStore.inMemory()
        let tables = try await store.tableNames()
        XCTAssertTrue(tables.contains("metricSeries"))

        let pk = try await store.primaryKeyColumns("metricSeries")
        XCTAssertEqual(pk, ["deviceId", "day", "key"])

        let cols = try await store.columnNamesForTest(table: "metricSeries")
        for c in ["deviceId", "day", "key", "value"] {
            XCTAssertTrue(cols.contains(c), "metricSeries missing column \(c)")
        }
    }

    func testV9CreatesPerMetricIndex() async throws {
        let store = try await WhoopStore.inMemory()
        let names = try await store.indexNamesForTest(table: "metricSeries")
        XCTAssertTrue(names.contains("idx_metricSeries_device_key_day"),
                      "v9 must create the (deviceId, key, day) index for fast per-metric reads")
    }

    func testExistingTablesStillPresentAfterV9() async throws {
        let store = try await WhoopStore.inMemory()
        let tables = try await store.tableNames()
        for t in ["device", "hrSample", "rrInterval", "event", "battery", "rawBatch",
                  "sleepSession", "dailyMetric", "journal", "workout", "appleDaily"] {
            XCTAssertTrue(tables.contains(t), "v9 must not drop \(t)")
        }
    }

    // MARK: - upsert + read by key + range + ordering

    func testUpsertReadByKeyAndRangeOrdering() async throws {
        let store = try await WhoopStore.inMemory()
        // Insert out of order across two keys.
        try await store.upsertMetricSeries([
            MetricPoint(day: "2026-05-20", key: "restingHr", value: 54),
            MetricPoint(day: "2026-05-01", key: "restingHr", value: 58),
            MetricPoint(day: "2026-05-10", key: "restingHr", value: 56),
            MetricPoint(day: "2026-05-10", key: "recovery", value: 72),
        ], deviceId: "devA")

        let hr = try await store.metricSeries(deviceId: "devA", key: "restingHr",
                                              from: "2026-05-01", to: "2026-05-31")
        XCTAssertEqual(hr.map { $0.day }, ["2026-05-01", "2026-05-10", "2026-05-20"], "day ASC")
        XCTAssertEqual(hr.map { $0.value }, [58, 56, 54])
        XCTAssertEqual(hr.map { $0.key }, ["restingHr", "restingHr", "restingHr"])

        // Range filter (lexicographic compare) + key isolation.
        let ranged = try await store.metricSeries(deviceId: "devA", key: "restingHr",
                                                  from: "2026-05-05", to: "2026-05-15")
        XCTAssertEqual(ranged.map { $0.day }, ["2026-05-10"])

        let rec = try await store.metricSeries(deviceId: "devA", key: "recovery",
                                               from: "2026-05-01", to: "2026-05-31")
        XCTAssertEqual(rec.count, 1)
        XCTAssertEqual(rec[0], MetricPoint(day: "2026-05-10", key: "recovery", value: 72))
    }

    // MARK: - idempotency + conflict-update

    func testIdempotencyAndConflictUpdate() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.upsertMetricSeries([
            MetricPoint(day: "2026-05-10", key: "recovery", value: 60),
        ], deviceId: "devA")

        // Re-upsert same (deviceId, day, key) with a new value → no duplicate, value updated.
        try await store.upsertMetricSeries([
            MetricPoint(day: "2026-05-10", key: "recovery", value: 88),
        ], deviceId: "devA")

        let rows = try await store.metricSeries(deviceId: "devA", key: "recovery",
                                                from: "2026-05-01", to: "2026-05-31")
        XCTAssertEqual(rows.count, 1, "same (deviceId,day,key) must not duplicate")
        XCTAssertEqual(rows[0].value, 88, "conflict must update value in place")
    }

    func testUpsertReturnsChangeCount() async throws {
        let store = try await WhoopStore.inMemory()
        let n = try await store.upsertMetricSeries([
            MetricPoint(day: "2026-05-01", key: "steps", value: 9000),
            MetricPoint(day: "2026-05-02", key: "steps", value: 11000),
        ], deviceId: "devA")
        XCTAssertEqual(n, 2)
    }

    func testDeviceIsolation() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.upsertMetricSeries([
            MetricPoint(day: "2026-05-10", key: "steps", value: 1),
        ], deviceId: "devA")
        try await store.upsertMetricSeries([
            MetricPoint(day: "2026-05-10", key: "steps", value: 2),
        ], deviceId: "devB")

        let a = try await store.metricSeries(deviceId: "devA", key: "steps",
                                             from: "2026-05-01", to: "2026-05-31")
        XCTAssertEqual(a.map { $0.value }, [1], "must not bleed devB's row")
        let keys = try await store.metricKeys(deviceId: "devB")
        XCTAssertEqual(keys, ["steps"])
    }

    func testDeletePointUsesFullNaturalKeyAndIsIdempotent() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.upsertMetricSeries([
            MetricPoint(day: "2026-07-20", key: "period_start", value: 1),
            MetricPoint(day: "2026-07-21", key: "period_start", value: 1),
        ], deviceId: "noop-cycle")
        try await store.upsertMetricSeries([
            MetricPoint(day: "2026-07-20", key: "period_start", value: 1),
        ], deviceId: "other-source")

        let firstDelete = try await store.deleteMetricSeriesPoint(
            deviceId: "noop-cycle", day: "2026-07-20", key: "period_start")
        let secondDelete = try await store.deleteMetricSeriesPoint(
            deviceId: "noop-cycle", day: "2026-07-20", key: "period_start")
        XCTAssertEqual(firstDelete, 1)
        XCTAssertEqual(secondDelete, 0)

        let cycleRows = try await store.metricSeries(
            deviceId: "noop-cycle", key: "period_start", from: "2026-07-01", to: "2026-07-31")
        XCTAssertEqual(cycleRows.map(\.day), ["2026-07-21"])
        let foreignRows = try await store.metricSeries(
            deviceId: "other-source", key: "period_start", from: "2026-07-01", to: "2026-07-31")
        XCTAssertEqual(foreignRows.map(\.day), ["2026-07-20"])
    }

    func testReplacePointsDropsMissingSnapshotFactorsWithoutTouchingOtherRows() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.upsertMetricSeries([
            MetricPoint(day: "2026-08-22", key: "body_age", value: 38),
            MetricPoint(day: "2026-08-22", key: "body_age_driver_rhr", value: -0.10),
            MetricPoint(day: "2026-08-22", key: "body_age_driver_sleep", value: 0.08),
            MetricPoint(day: "2026-08-22", key: "unrelated", value: 7),
            MetricPoint(day: "2026-08-15", key: "body_age_driver_sleep", value: 0.04),
        ], deviceId: "my-whoop-noop")

        _ = try await store.replaceMetricSeriesPoints([
            MetricPoint(day: "2026-08-22", key: "body_age", value: 37),
            MetricPoint(day: "2026-08-22", key: "body_age_driver_rhr", value: -0.12),
        ], deviceId: "my-whoop-noop", day: "2026-08-22", replacingKeys: [
            "body_age", "body_age_driver_rhr", "body_age_driver_sleep",
        ])

        let bodyAge = try await store.metricSeries(
            deviceId: "my-whoop-noop", key: "body_age", from: "2026-08-01", to: "2026-08-31")
        let rhr = try await store.metricSeries(
            deviceId: "my-whoop-noop", key: "body_age_driver_rhr", from: "2026-08-01", to: "2026-08-31")
        let sleep = try await store.metricSeries(
            deviceId: "my-whoop-noop", key: "body_age_driver_sleep", from: "2026-08-01", to: "2026-08-31")
        let unrelated = try await store.metricSeries(
            deviceId: "my-whoop-noop", key: "unrelated", from: "2026-08-01", to: "2026-08-31")

        XCTAssertEqual(bodyAge.map(\.value), [37])
        XCTAssertEqual(rhr.map(\.value), [-0.12])
        XCTAssertEqual(sleep.map(\.day), ["2026-08-15"], "missing current factor must be removed")
        XCTAssertEqual(unrelated.map(\.value), [7], "unlisted keys must remain untouched")
    }

    // MARK: - distinct metricKeys (sorted)

    func testMetricKeysDistinctAndSorted() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.upsertMetricSeries([
            MetricPoint(day: "2026-05-01", key: "steps", value: 1),
            MetricPoint(day: "2026-05-02", key: "steps", value: 2),     // dup key, different day
            MetricPoint(day: "2026-05-01", key: "recovery", value: 70),
            MetricPoint(day: "2026-05-01", key: "avgHrv", value: 65),
        ], deviceId: "devA")

        let keys = try await store.metricKeys(deviceId: "devA")
        XCTAssertEqual(keys, ["avgHrv", "recovery", "steps"], "distinct + sorted ascending")
    }

    func testMetricKeysEmptyForUnknownDevice() async throws {
        let store = try await WhoopStore.inMemory()
        let keys = try await store.metricKeys(deviceId: "ghost")
        XCTAssertEqual(keys, [])
    }

    // MARK: - source discovery by metric key

    func testMetricSourcesDiscoversEverySourceHoldingTheKey() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.upsertMetricSeries([MetricPoint(day: "2026-01-01", key: "weight", value: 80)],
                                           deviceId: "apple-health")
        try await store.upsertMetricSeries([MetricPoint(day: "2026-01-02", key: "weight", value: 79)],
                                           deviceId: "garmin-import")
        try await store.upsertMetricSeries([MetricPoint(day: "2026-01-02", key: "hrv", value: 50)],
                                           deviceId: "garmin-import")

        let weightSources = try await store.metricSources(key: "weight")
        let unknownSources = try await store.metricSources(key: "unknown")
        XCTAssertEqual(weightSources, ["apple-health", "garmin-import"])
        XCTAssertEqual(unknownSources, [])
    }

    func testMetricCatalogContainsOnlyMetadataAndGroupsEachSeries() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.upsertMetricSeries([
            MetricPoint(day: "2026-01-01", key: "weight", value: 80),
            MetricPoint(day: "2026-01-03", key: "weight", value: 79),
        ], deviceId: "apple-health")
        try await store.upsertMetricSeries([MetricPoint(day: "2026-01-02", key: "hrv", value: 50)],
                                           deviceId: "garmin-import")

        let catalog = try await store.metricCatalog()
        XCTAssertEqual(catalog, [
            MetricCatalogEntry(source: "garmin-import", key: "hrv", pointCount: 1,
                               earliestDay: "2026-01-02", latestDay: "2026-01-02"),
            MetricCatalogEntry(source: "apple-health", key: "weight", pointCount: 2,
                               earliestDay: "2026-01-01", latestDay: "2026-01-03"),
        ])
    }

    // MARK: - metricDays (min/max)

    func testMetricDaysReturnsEarliestAndLatest() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.upsertMetricSeries([
            MetricPoint(day: "2026-05-20", key: "restingHr", value: 54),
            MetricPoint(day: "2026-05-01", key: "restingHr", value: 58),
            MetricPoint(day: "2026-05-10", key: "restingHr", value: 56),
            MetricPoint(day: "2026-06-01", key: "steps", value: 9000),
        ], deviceId: "devA")

        let span = try await store.metricDays(deviceId: "devA", key: "restingHr")
        XCTAssertEqual(span?.earliest, "2026-05-01")
        XCTAssertEqual(span?.latest, "2026-05-20")

        let stepsSpan = try await store.metricDays(deviceId: "devA", key: "steps")
        XCTAssertEqual(stepsSpan?.earliest, "2026-06-01")
        XCTAssertEqual(stepsSpan?.latest, "2026-06-01")
    }

    func testMetricDaysNilWhenAbsent() async throws {
        let store = try await WhoopStore.inMemory()
        let span = try await store.metricDays(deviceId: "devA", key: "missing")
        XCTAssertNil(span)
    }

    // MARK: - additive write

    func testAddToMetricSeriesAddsToTheStoredValue() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.upsertMetricSeries([MetricPoint(day: "2026-12-12", key: "water", value: 1500)], deviceId: "log")

        let total = try await store.addToMetricSeries(250, day: "2026-12-12", key: "water", deviceId: "log")

        XCTAssertEqual(total, 1750)
        let stored = try await store.metricSeries(deviceId: "log", key: "water", from: "2026-12-12", to: "2026-12-12")
        XCTAssertEqual(stored.map(\.value), [1750])
    }

    func testAddToMetricSeriesStartsAMissingDayAtTheAmount() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.upsertMetricSeries([MetricPoint(day: "2026-12-11", key: "water", value: 900)], deviceId: "log")

        let total = try await store.addToMetricSeries(250, day: "2026-12-12", key: "water", deviceId: "log")

        XCTAssertEqual(total, 250)
        let other = try await store.metricSeries(deviceId: "log", key: "water", from: "2026-12-11", to: "2026-12-11")
        XCTAssertEqual(other.map(\.value), [900], "another day is untouched")
    }

    // MARK: - grouped read

    func testGroupedReadEqualsThePerKeyReads() async throws {
        let store = try await WhoopStore.inMemory()
        var rng = SystemRandomNumberGenerator()
        let devices = ["strap", "strap-noop", "oura-import", "other"]
        let keys = ["sleep_performance", "sleep_need_min", "worn_s", "day_worn_s", "unasked"]
        for device in devices {
            var rows: [MetricPoint] = []
            for _ in 0..<300 {
                let day = String(format: "2026-%02d-%02d", Int.random(in: 1...12, using: &rng),
                                 Int.random(in: 1...28, using: &rng))
                rows.append(MetricPoint(day: day, key: keys.randomElement(using: &rng)!,
                                        value: Double.random(in: 0...100_000, using: &rng)))
            }
            try await store.upsertMetricSeries(rows.shuffled(using: &rng), deviceId: device)
        }
        let askedIds = ["strap", "strap-noop", "oura-import", "never-written"]
        let askedKeys = ["sleep_performance", "sleep_need_min", "worn_s", "day_worn_s", "never-written"]
        let (from, to) = ("2026-03-07", "2026-10-19")

        let grouped = try await store.metricSeries(deviceIds: askedIds, keys: askedKeys, from: from, to: to)

        var pairs = 0
        for id in askedIds {
            for key in askedKeys {
                let single = try await store.metricSeries(deviceId: id, key: key, from: from, to: to)
                XCTAssertEqual(grouped[id]?[key] ?? [], single, "\(id) \(key)")
                if !single.isEmpty { pairs += 1 }
            }
        }
        XCTAssertEqual(pairs, 12, "every written pair in range has rows")
        XCTAssertNil(grouped["other"], "an id not asked for is not read")
        XCTAssertNil(grouped["strap"]?["unasked"], "a key not asked for is not read")
        let empty = try await store.metricSeries(deviceIds: [], keys: askedKeys, from: from, to: to)
        XCTAssertTrue(empty.isEmpty)
    }
}
