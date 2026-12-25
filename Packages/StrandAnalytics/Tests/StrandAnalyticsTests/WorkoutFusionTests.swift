import XCTest
import WhoopStore
@testable import StrandAnalytics

final class WorkoutFusionTests: XCTestCase {

    private func row(_ start: Int, _ end: Int, _ sport: String, _ source: String, kcal: Double? = nil, avg: Int? = nil,
                     max: Int? = nil, strain: Double? = nil, km: Double? = nil, zones: String? = nil, steps: Int? = nil,
                     kcalTyped: Bool? = nil, avgTyped: Bool? = nil) -> WorkoutRow {
        WorkoutRow(startTs: start, endTs: end, sport: sport, source: source, durationS: Double(end - start), energyKcal: kcal,
                   avgHr: avg, maxHr: max, strain: strain, distanceM: km.map { $0 * 1000 }, zonesJSON: zones, notes: nil,
                   steps: steps, kcalTyped: kcalTyped, avgHrTyped: avgTyped)
    }

    private func rules(routes: Set<Int> = [], separate: [(String, String)] = []) -> WorkoutFusion.Rules {
        WorkoutFusion.Rules(
            kind: { r in
                switch r.source {
                case "manual", "my-whoop": return .own
                case "lifting": return .lifting
                case "strava", "activity-file": return .activityFile
                default: return .healthStore
                }
            },
            sportKey: { $0.lowercased().filter { !$0.isWhitespace } },
            hasRoute: { routes.contains($0.startTs) },
            separate: { a, b in separate.contains { ($0.0 == a.source && $0.1 == b.source) || ($0.0 == b.source && $0.1 == a.source) } })
    }

    // MARK: Nothing changes without copies

    func testHistoryWithoutCopiesIsUntouched() {
        let sports = ["Running", "Strength Training", "Cycling", "Yoga", "Activity", "Walking", "HIIT"]
        let sources = ["my-whoop", "apple-health", "manual", "strava", "lifting"]
        let rows = (0..<3_000).map { i in
            // Back to back now and then, with a minute's overlap: still two sessions.
            row(i * 3_600 - (i % 5 == 0 ? 60 : 0), i * 3_600 + (i % 3 == 0 ? 3_600 : 2_400), sports[i % 7], sources[i % 5],
                kcal: Double(i % 700), avg: 100 + i % 60, strain: Double(i % 21), km: i % 4 == 0 ? 5 : nil)
        }.reversed().map { $0 }
        let out = WorkoutFusion.fused(rows, rules: rules())
        XCTAssertEqual(out, rows)
        XCTAssertTrue(out.allSatisfy { $0.merged == nil })
    }

    // MARK: Fields

    func testEachFieldComesFromTheBestSource() {
        let strap = row(1_000, 4_600, "Running", "my-whoop", avg: 151, max: 178, strain: 12.5)
        let watch = row(1_020, 4_590, "Running", "apple-health", kcal: 540, avg: 140, max: 199, km: 9.1, steps: 9_000)
        let strava = row(1_005, 4_595, "Run", "strava", kcal: 610, avg: 141, km: 9.4)
        let out = WorkoutFusion.fused([watch, strap, strava], rules: rules(routes: [1_005]))
        XCTAssertEqual(out.count, 1)
        let m = out[0]
        XCTAssertEqual(m.source, "strava", "the copy with the map keeps its start, which the map is stored under")
        XCTAssertEqual(m.avgHr, 151); XCTAssertEqual(m.maxHr, 178); XCTAssertEqual(m.strain, 12.5)
        XCTAssertEqual(m.distanceM, 9_400); XCTAssertEqual(m.energyKcal, 610); XCTAssertEqual(m.steps, 9_000)
        let info = m.merged!
        XCTAssertEqual(info.members.count, 3)
        XCTAssertEqual(info.members[info.heart!].source, "my-whoop")
        XCTAssertEqual(info.members[info.energy!].source, "strava")
        XCTAssertEqual(info.members[info.steps!].source, "apple-health")
        XCTAssertEqual(m.stored, strava, "an edit starts from the stored row")
        XCTAssertEqual(Set(m.memberStarts), [1_000, 1_005, 1_020])
    }

    func testALiftKeepsItsOwnStartAndTakesTheWatchsHeartRate() {
        let lift = row(1_000, 4_600, "Strength Training", "manual")
        let watch = row(1_300, 4_700, "Traditional Strength Training", "apple-health", kcal: 320, avg: 118, max: 150)
        for list in [[lift, watch], [watch, lift]] {
            let out = WorkoutFusion.fused(list, rules: rules())
            XCTAssertEqual(out.count, 1)
            XCTAssertEqual(out[0].startTs, 1_000); XCTAssertEqual(out[0].source, "manual")
            XCTAssertEqual(out[0].energyKcal, 320); XCTAssertEqual(out[0].avgHr, 118); XCTAssertEqual(out[0].maxHr, 150)
        }
    }

    func testTypedFiguresWin() {
        let typed = row(1_000, 4_600, "Running", "manual", kcal: 400, avg: 130, kcalTyped: true, avgTyped: true)
        let watch = row(1_000, 4_600, "Running", "apple-health", kcal: 540, avg: 140, max: 160, km: 8, zones: "{}")
        let out = WorkoutFusion.fused([watch, typed], rules: rules())
        XCTAssertEqual(out.count, 1)
        XCTAssertEqual(out[0].energyKcal, 400); XCTAssertEqual(out[0].kcalTyped, true)
        XCTAssertEqual(out[0].avgHr, 130); XCTAssertEqual(out[0].avgHrTyped, true)
    }

    func testACopyOverMuchOtherTimeGivesNoFigures() {
        // The watch ran on for two hours; its calories are not this half hour's.
        let run = row(1_000, 2_800, "Running", "my-whoop", avg: 150, strain: 9, km: 5)
        let left = row(1_000, 8_200, "Running", "apple-health", kcal: 900)
        let out = WorkoutFusion.fused([run, left], rules: rules())
        XCTAssertEqual(out.count, 1)
        XCTAssertNil(out[0].energyKcal); XCTAssertEqual(out[0].endTs, 2_800)
    }

    // MARK: Matching

    func testTwoImportsUnderDifferentNamesAreOneSession() {
        let hevy = row(1_000, 4_600, "Strength Training", "lifting")
        let watch = row(1_100, 4_500, "Functional Strength Training", "apple-health", kcal: 300, avg: 120)
        let strava = row(1_050, 4_600, "Workout", "strava", kcal: 310)
        let out = WorkoutFusion.fused([hevy, watch, strava], rules: rules())
        XCTAssertEqual(out.count, 1)
        XCTAssertEqual(out[0].source, "lifting"); XCTAssertEqual(out[0].avgHr, 120); XCTAssertEqual(out[0].energyKcal, 300)
    }

    func testDifferentSportsAtTheSameTimeStayTwo() {
        XCTAssertEqual(WorkoutFusion.fused([row(1_000, 4_600, "Running", "my-whoop"), row(1_000, 4_600, "Strength", "lifting")],
                                           rules: rules()).count, 2)
        // Not even through a copy that names no sport.
        XCTAssertEqual(WorkoutFusion.fused([row(1_000, 4_600, "Activity", "apple-health"), row(1_001, 4_600, "Running", "my-whoop"),
                                            row(1_002, 4_600, "Strength", "lifting")], rules: rules()).count, 2)
        XCTAssertEqual(WorkoutFusion.fused([row(1_000, 4_600, "Yoga", "manual"), row(1_600, 4_600, "Pilates", "apple-health")],
                                           rules: rules()).count, 2)
    }

    func testTwoOwnEntriesUnderTwoNamesStayTwo() {
        XCTAssertEqual(WorkoutFusion.fused([row(1_000, 4_600, "Walking", "manual"), row(1_000, 4_600, "Running", "manual")],
                                           rules: rules()).count, 2)
    }

    func testBackToBackSessionsNeverMerge() {
        let a = row(1_000, 2_800, "Running", "my-whoop"), b = row(2_800, 4_600, "Running", "strava")
        XCTAssertEqual(WorkoutFusion.fused([a, b], rules: rules()).count, 2)
        XCTAssertEqual(WorkoutFusion.fused([a, row(2_300, 4_600, "Run", "apple-health")], rules: rules()).count, 2)
    }

    func testALongRecordingDoesNotTieTwoSessionsTogether() {
        let long = row(1_000, 8_200, "Running", "apple-health")
        let first = row(1_000, 4_000, "Running", "my-whoop", strain: 8)
        let second = row(4_600, 8_200, "Running", "my-whoop", strain: 9)
        let out = WorkoutFusion.fused([long, first, second], rules: rules())
        XCTAssertEqual(out.count, 2)
        XCTAssertEqual(out.compactMap(\.strain).reduce(0, +), 17, "both sessions keep their own Effort")
    }

    func testSeparateIsHonouredAndOnlyForThatPair() {
        let strap = row(1_000, 4_600, "Running", "my-whoop", avg: 150)
        let watch = row(1_010, 4_590, "Running", "apple-health", kcal: 500)
        let strava = row(1_020, 4_590, "Running", "strava", km: 9)
        XCTAssertEqual(WorkoutFusion.fused([strap, watch], rules: rules(separate: [("my-whoop", "apple-health")])), [strap, watch])
        let out = WorkoutFusion.fused([strap, watch, strava],
                                      rules: rules(separate: [("my-whoop", "apple-health"), ("strava", "apple-health")]))
        XCTAssertEqual(out.count, 2)
        XCTAssertEqual(out[0].distanceM, 9_000)
        XCTAssertEqual(out[1], watch)
    }

    func testTotalsCountASessionOnce() {
        let own = (0..<40).map { row($0 * 86_400, $0 * 86_400 + 3_600, "Running", "my-whoop", kcal: 500, strain: 10) }
        let copies = own.flatMap { [row($0.startTs + 30, $0.endTs, "Running", "apple-health", kcal: 480),
                                    row($0.startTs + 40, $0.endTs - 20, "Run", "strava", kcal: 470)] }
        let out = WorkoutFusion.fused(own + copies, rules: rules())
        XCTAssertEqual(out.count, 40)
        XCTAssertEqual(out.compactMap(\.energyKcal).reduce(0, +), own.compactMap(\.energyKcal).reduce(0, +))
        XCTAssertEqual(out.compactMap(\.strain).reduce(0, +), own.compactMap(\.strain).reduce(0, +))
        XCTAssertEqual(out.compactMap(\.durationS).reduce(0, +), own.compactMap(\.durationS).reduce(0, +))
    }

    // MARK: Lifts and storage

    func testALiftsRowIsHiddenOnceAndANearbyOneStays() {
        let own = row(1_000, 4_600, "Strength Training", "manual")
        let next = row(4_900, 6_000, "Strength Training", "apple-health")
        let run = row(1_000, 4_600, "Running", "strava")
        XCTAssertEqual(WorkoutFusion.shownAsLifts([own, next, run], lifts: [(1_000, 4_600)]), [0])
        let late = row(2_200, 4_600, "Strength Training", "apple-health")
        XCTAssertEqual(WorkoutFusion.shownAsLifts([late, next], lifts: [(1_000, 4_600)]), [0], "a watch started late is still that lift")
    }

    func testALiftKnownOnlyFromTheLogIsAStrengthDay() {
        let day = 86_400
        let label: (Int) -> String = { "day \($0 / day)" }
        let own = row(1_000, 4_600, "Strength", "manual")
        let run = row(day, day + 1_800, "Running", "my-whoop")
        // Day 0's lift is the row; days 1 and 3 have only the log.
        let days = WorkoutFusion.daysBySport([own, run], lifts: [(1_000, 4_600), (day + 40_000, day + 43_000), (3 * day, nil)], day: label)
        XCTAssertEqual(days, ["Strength": ["day 0", "day 1", "day 3"], "Running": ["day 1"]])
        XCTAssertEqual(WorkoutFusion.daysBySport([own, run], lifts: [], day: label), ["Strength": ["day 0"], "Running": ["day 1"]])
        // A watch's strength row that is the lift keeps its own name and adds no second one.
        let watch = row(1_100, 4_600, "Strength Training", "apple-health")
        XCTAssertEqual(WorkoutFusion.daysBySport([watch], lifts: [(1_000, 4_600)], day: label), ["Strength Training": ["day 0"]])
    }

    func testMergedIsNeverEncoded() throws {
        let out = WorkoutFusion.fused([row(1_000, 4_600, "Running", "my-whoop"), row(1_010, 4_600, "Running", "strava")], rules: rules())
        XCTAssertNotNil(out[0].merged)
        let data = try JSONEncoder().encode(out[0])
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("merged"))
        XCTAssertNil(try JSONDecoder().decode(WorkoutRow.self, from: data).merged)
    }

    func testALongHistoryIsQuick() {
        let rows = (0..<10_000).flatMap { [row($0 * 7_200, $0 * 7_200 + 3_600, "Walking", "my-whoop"),
                                           row($0 * 7_200 + 9, $0 * 7_200 + 3_600, "Walking", "apple-health", kcal: 1)] }
        let start = Date()
        XCTAssertEqual(WorkoutFusion.fused(rows, rules: rules()).count, 10_000)
        XCTAssertLessThan(Date().timeIntervalSince(start), 3)
    }
}
