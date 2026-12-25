import XCTest
import WhoopStore
@testable import NOOP_Staging

/// Workout GPS routes live in defaults, not the database; a backup without them lost every map.
final class BackupRoutesTests: XCTestCase {
    private var suites: [String] = []

    override func tearDown() {
        for name in suites { UserDefaults(suiteName: name)?.removePersistentDomain(forName: name) }
        suites = []
    }

    private func defaults() throws -> UserDefaults {
        let name = "backuproutes-\(UUID().uuidString)"
        suites.append(name)
        return try XCTUnwrap(UserDefaults(suiteName: name))
    }

    private func put(_ routes: [String: WorkoutRoute], points: [String: [WorkoutRoutePoint]], in d: UserDefaults) {
        d.set(RouteStore.encodeMap(routes), forKey: RouteStore.defaultsKey)
        for (key, p) in points { RoutePointStore.store(p, for: key, into: d) }
    }

    private let point = WorkoutRoutePoint(lat: 37.97, lon: 23.73, accuracyM: 5, tMs: 1_000)

    func testRoutesAndTheirPointsComeBack() throws {
        let phone = try defaults(), fresh = try defaults()
        let key = RouteStore.key(startTs: 1_800_000_000, sport: "Running")
        put([key: WorkoutRoute(polyline: "abc", distanceM: 5_000)], points: [key: [point]], in: phone)
        BackupRoutes.apply(try XCTUnwrap(BackupRoutes.encode(from: phone)), to: fresh)
        XCTAssertEqual(RouteStore.decodeMap(fresh.data(forKey: RouteStore.defaultsKey))[key]?.distanceM, 5_000)
        XCTAssertEqual(RoutePointStore.load(for: key, from: fresh), [point])
    }

    func testAMergeKeepsThisPhonesOwnRoute() throws {
        let backup = try defaults(), phone = try defaults()
        let shared = RouteStore.key(startTs: 1_800_000_000, sport: "Running")
        let onlyBackup = RouteStore.key(startTs: 1_800_100_000, sport: "Cycling")
        put([shared: WorkoutRoute(polyline: "old", distanceM: 1), onlyBackup: WorkoutRoute(polyline: "b", distanceM: 2)],
            points: [:], in: backup)
        put([shared: WorkoutRoute(polyline: "mine", distanceM: 9)], points: [:], in: phone)
        BackupRoutes.apply(try XCTUnwrap(BackupRoutes.encode(from: backup)), to: phone)
        let map = RouteStore.decodeMap(phone.data(forKey: RouteStore.defaultsKey))
        XCTAssertEqual(map[shared]?.polyline, "mine")
        XCTAssertEqual(map[onlyBackup]?.polyline, "b")
    }

    /// Replace keeps only the backup's routes: a newer route of this phone's does not stay, nor its points.
    func testReplaceKeepsOnlyTheBackupsRoutes() throws {
        let backup = try defaults(), phone = try defaults()
        let incoming = RouteStore.key(startTs: 1_790_000_000, sport: "Running")
        let local = RouteStore.key(startTs: 1_800_000_000, sport: "Running")
        put([incoming: WorkoutRoute(polyline: "in", distanceM: 1)], points: [incoming: [point]], in: backup)
        put([local: WorkoutRoute(polyline: "mine", distanceM: 9)], points: [local: [point]], in: phone)
        phone.set(try JSONEncoder().encode([local: RouteTrophyStore.Summary(climbM: 9, squares: [9])]), forKey: RouteTrophyStore.defaultsKey)
        BackupRoutes.replace(with: try XCTUnwrap(BackupRoutes.encode(from: backup)), in: phone)
        XCTAssertEqual(Set(RouteStore.decodeMap(phone.data(forKey: RouteStore.defaultsKey)).keys), [incoming])
        XCTAssertNil(RoutePointStore.load(for: local, from: phone))
        XCTAssertEqual(RoutePointStore.load(for: incoming, from: phone), [point])
        XCTAssertNil(RouteTrophyStore.load(from: phone)[local], "this phone's trophy summary goes too")

        // A backup without routes leaves none.
        BackupRoutes.replace(with: nil, in: phone)
        XCTAssertTrue(RouteStore.decodeMap(phone.data(forKey: RouteStore.defaultsKey)).isEmpty)
        XCTAssertNil(RoutePointStore.load(for: incoming, from: phone))
    }

    /// Route summaries for the trophies outlive the capped route map, so they ride here; the phone's own wins.
    func testRouteTrophySummariesJoinAndThisPhonesOwnWins() throws {
        let backup = try defaults(), phone = try defaults()
        let a = RouteStore.key(startTs: 1_800_000_000, sport: "Running"), b = RouteStore.key(startTs: 1_800_100_000, sport: "Running")
        backup.set(try JSONEncoder().encode([a: RouteTrophyStore.Summary(climbM: 10, squares: [1]),
                                             b: RouteTrophyStore.Summary(climbM: 20, squares: [2])]),
                   forKey: RouteTrophyStore.defaultsKey)
        phone.set(try JSONEncoder().encode([a: RouteTrophyStore.Summary(climbM: 99, squares: [9])]), forKey: RouteTrophyStore.defaultsKey)
        BackupRoutes.apply(try XCTUnwrap(BackupRoutes.encode(from: backup)), to: phone)
        let joined = RouteTrophyStore.load(from: phone)
        XCTAssertEqual(joined[a]?.climbM, 99)
        XCTAssertEqual(joined[b]?.squares, [2])
        XCTAssertNil(BackupAuraState.decode(BackupAuraState.encode(from: backup) ?? "")[RouteTrophyStore.defaultsKey])
    }

    /// Saved planned routes ride here, not in settings.json, whose 1 MB cap a long list could pass and so refuse
    /// the whole restore.
    func testPlannedRoutesJoinByIdAndStayOutOfSettings() throws {
        let backup = try defaults(), phone = try defaults()
        let line = String(repeating: "_p~iF~ps|U", count: 20_000)   // ~200 KB of polyline
        let theirs: [[String: Any]] = [["id": "a", "name": "Loop", "polyline": line], ["id": "b", "name": "Hill", "polyline": "x"]]
        backup.set(try JSONSerialization.data(withJSONObject: theirs), forKey: BackupRoutes.plannedDefaultsKey)
        phone.set(try JSONSerialization.data(withJSONObject: [["id": "b", "name": "Mine", "polyline": "y"]]),
                  forKey: BackupRoutes.plannedDefaultsKey)
        let settings = BackupAuraState.encode(from: backup) ?? ""
        XCTAssertLessThan(settings.utf8.count, 10_000)
        BackupRoutes.apply(try XCTUnwrap(BackupRoutes.encode(from: backup)), to: phone)
        let merged = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(phone.data(forKey: BackupRoutes.plannedDefaultsKey))) as? [[String: Any]])
        XCTAssertEqual(merged.compactMap { $0["id"] as? String }.sorted(), ["a", "b"])
        XCTAssertEqual(merged.first { $0["id"] as? String == "b" }?["name"] as? String, "Mine")
    }

    func testNoRoutesWritesNoEntry() throws {
        XCTAssertNil(BackupRoutes.encode(from: try defaults()))
    }
}
