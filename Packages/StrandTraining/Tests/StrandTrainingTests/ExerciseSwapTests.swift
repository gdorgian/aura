import XCTest
@testable import StrandTraining

final class ExerciseSwapTests: XCTestCase {

    private func c(_ name: String, _ pattern: String?, _ muscles: Set<String>, equipment: Set<String> = [],
                   kind: String? = nil, common: Int = 0) -> ExerciseSwap.Candidate {
        .init(key: name.lowercased(), name: name, pattern: pattern, mainMuscles: muscles, equipment: equipment,
              kind: kind, commonness: common)
    }

    private func names(_ list: [ExerciseSwap.Candidate]) -> [String] { list.map(\.name) }

    private lazy var bench = c("Bench", "horizontalPush", ["chest"], equipment: ["barbell", "bench"])

    func testSamePatternComesFirst() {
        let out = ExerciseSwap.similar(to: bench, from: [
            c("Chest stretch machine", nil, ["chest", "triceps"]),
            c("Push-up", "horizontalPush", ["chest"]),
        ], excluding: [], owned: nil)
        XCTAssertEqual(names(out), ["Push-up", "Chest stretch machine"])
    }

    func testMoreSharedMusclesComeFirstWithinAPattern() {
        let target = c("Squat", "squat", ["quads", "glutes"])
        let out = ExerciseSwap.similar(to: target, from: [
            c("Leg press", "squat", ["quads"]),
            c("Goblet squat", "squat", ["quads", "glutes"]),
            c("Hip thrust", "hinge", ["glutes"]),
            c("Split squat", nil, ["quads", "glutes"]),
        ], excluding: [], owned: nil)
        XCTAssertEqual(names(out), ["Goblet squat", "Leg press", "Split squat", "Hip thrust"])
    }

    func testUnknownPatternsNeverMatchEachOther() {
        let target = c("Odd lift", nil, ["biceps"])
        let out = ExerciseSwap.similar(to: target, from: [
            c("Other odd lift", nil, ["calves"]),
            c("Other kind", "other", ["calves"]),
            c("Curl", nil, ["biceps"]),
        ], excluding: [], owned: nil)
        XCTAssertEqual(names(out), ["Curl"])
        let other = c("Other", "other", ["neck"])
        XCTAssertTrue(ExerciseSwap.similar(to: other, from: [c("Another", "other", ["calves"])],
                                           excluding: [], owned: nil).isEmpty)
    }

    func testNothingInCommonIsNotSimilar() {
        XCTAssertTrue(ExerciseSwap.similar(to: bench, from: [c("Row", "horizontalPull", ["lats"])],
                                           excluding: [], owned: nil).isEmpty)
    }

    func testTiesGoToTheMoreCommonThenByName() {
        let out = ExerciseSwap.similar(to: bench, from: [
            c("Zeta press", "horizontalPush", ["chest"], common: 10),
            c("Beta press", "horizontalPush", ["chest"], common: 50),
            c("Alpha press", "horizontalPush", ["chest"], common: 10),
        ], excluding: [], owned: nil)
        XCTAssertEqual(names(out), ["Alpha press", "Zeta press", "Beta press"])
    }

    func testTheReplacedAndExcludedExercisesAreNeverSuggested() {
        let out = ExerciseSwap.similar(to: bench, from: [
            c("Bench", "horizontalPush", ["chest"]),
            c("Push-up", "horizontalPush", ["chest"]),
            c("Dip", "horizontalPush", ["chest"]),
            c("Push-up", "horizontalPush", ["chest"]),
        ], excluding: ["dip"], owned: nil)
        XCTAssertEqual(names(out), ["Push-up"], "the target, an excluded key and a duplicate all stay out")
    }

    func testEquipmentNotOwnedDropsOut() {
        let candidates = [
            c("Dumbbell press", "horizontalPush", ["chest"], equipment: ["dumbbell", "bench"]),
            c("Machine press", "horizontalPush", ["chest"], equipment: ["machine"]),
            c("Band press", "horizontalPush", ["chest"], equipment: ["band"]),
            c("Push-up", "horizontalPush", ["chest"], equipment: ["bodyweight"]),
        ]
        let owned: Set<ProgramGenerator.Equipment> = [.dumbbell, .bench]
        XCTAssertEqual(names(ExerciseSwap.similar(to: bench, from: candidates, excluding: [], owned: owned)),
                       ["Band press", "Dumbbell press", "Push-up"], "machine leaves; bands and bodyweight are never held against")
        XCTAssertEqual(ExerciseSwap.similar(to: bench, from: candidates, excluding: [], owned: nil).count, 4,
                       "no answer: nothing leaves")
        XCTAssertTrue(ExerciseSwap.lacksEquipment(["rack"], owned: [.barbell]), "legacy ids fold onto the question")
        XCTAssertFalse(ExerciseSwap.lacksEquipment(["Pull-up bar"], owned: [.pullUpBar]))
    }

    func testOtherKindsStayOut() {
        let out = ExerciseSwap.similar(to: bench, from: [
            c("Chest opener", "horizontalPush", ["chest"], kind: "stretching"),
            c("Push-up", "horizontalPush", ["chest"], kind: "strength"),
        ], excluding: [], owned: nil)
        XCTAssertEqual(names(out), ["Push-up"])
    }

    func testLimit() {
        let many = (0..<9).map { c("Press \($0)", "horizontalPush", ["chest"]) }
        XCTAssertEqual(ExerciseSwap.similar(to: bench, from: many, excluding: [], owned: nil).count, ExerciseSwap.similarLimit)
    }

    func testPatternsFromTheCatalogues() {
        let bench = TrainingExerciseLibrary.all.first { $0.title == "Barbell Bench Press" }!
        XCTAssertEqual(ExerciseSwap.pattern(for: bench), "horizontalPush")
        XCTAssertEqual(ExerciseSwap.movement(.inclinePush), .horizontalPush)
        let known = TrainingExerciseLibrary.all.filter { ExerciseSwap.pattern(for: $0) != nil }.count
        // Coverage is reported, not promised: the reviewed anatomy and the generator name few patterns.
        print("ExerciseSwap pattern coverage: \(known) of \(TrainingExerciseLibrary.all.count)")
        XCTAssertGreaterThan(known, 20)
    }

    // MARK: - It hurts

    private let day: Double = 86_400

    func testHeldOutForFourteenDaysHalfOpen() {
        let t: Double = 1_000_000
        XCTAssertFalse(ExerciseHurt.isHeldOut([t], now: t - 1))
        XCTAssertTrue(ExerciseHurt.isHeldOut([t], now: t))
        XCTAssertTrue(ExerciseHurt.isHeldOut([t], now: t + 14 * day - 1))
        XCTAssertFalse(ExerciseHurt.isHeldOut([t], now: t + 14 * day))
        XCTAssertFalse(ExerciseHurt.isHeldOut([], now: t))
    }

    func testARepeatInsideTheWindowIsMentionedOnce() {
        let t: Double = 1_000_000
        let first = ExerciseHurt.record([], now: t)
        XCTAssertFalse(first.isRepeat)
        let second = ExerciseHurt.record(first.reports, now: t + 14 * day - 1)
        XCTAssertTrue(second.isRepeat)
        let third = ExerciseHurt.record(second.reports, now: t + 14 * day)
        XCTAssertFalse(third.isRepeat, "a third report in the same run is not mentioned again")
    }

    func testAReportExactlyFourteenDaysLaterStartsAgain() {
        let t: Double = 1_000_000
        let second = ExerciseHurt.record([t], now: t + 14 * day)
        XCTAssertFalse(second.isRepeat)
        XCTAssertTrue(ExerciseHurt.record(second.reports, now: t + 20 * day).isRepeat,
                      "the report on day 14 began a new run, so day 20 is its repeat")
    }

    func testOldReportsAreDropped() {
        let t: Double = 1_000_000
        let out = ExerciseHurt.record([t, t + 1 * day], now: t + 40 * day)
        XCTAssertEqual(out.reports, [t + 40 * day])
        XCTAssertFalse(out.isRepeat)
    }
}
