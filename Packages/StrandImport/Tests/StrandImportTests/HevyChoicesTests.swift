import XCTest
@testable import StrandImport

/// A Hevy import counts pairs of dumbbells and warm-ups as the person picks, and as before when nothing is picked.
final class HevyChoicesTests: XCTestCase {
    private let csv = """
    "title","start_time","end_time","description","exercise_title","superset_id","exercise_notes","set_index","set_type","weight_kg","reps","distance_km","duration_seconds","rpe"
    "Push","20 Oct 2026, 18:00","20 Oct 2026, 19:05","","Bench Press (Dumbbell)","","","0","warmup","10","10","","",""
    "Push","20 Oct 2026, 18:00","20 Oct 2026, 19:05","","Bench Press (Dumbbell)","","","1","normal","20","10","","",""
    "Push","20 Oct 2026, 18:00","20 Oct 2026, 19:05","","Bench Press (Barbell)","","","0","normal","60","5","","",""
    "Push","20 Oct 2026, 18:00","20 Oct 2026, 19:05","","Goblet Squat","","","0","dropset","24","10","","",""
    """
    private let utc = TimeZone(identifier: "UTC")!

    private func volume(_ choices: HevyChoices) -> Double? {
        LiftingImporter.parseHevy(data: Data(csv.utf8), zone: utc, choices: choices).sessions.first?.volumeLoadKg
    }

    private func sets(_ choices: HevyChoices) -> [HevyCSVSet] {
        LiftingImporter.hevyWorkouts(data: Data(csv.utf8), zone: utc, choices: choices)[0].sets
    }

    func testNothingPickedIsTheFileAsWritten() {
        XCTAssertEqual(volume([]), 740)
        XCTAssertEqual(sets([]).map(\.weightKg), [10, 20, 60, 24])
        XCTAssertEqual(sets([]).map(\.isWarmup), [true, false, false, false])
    }

    func testEachChoiceAndBoth() {
        XCTAssertEqual(volume(.bothDumbbells), 940)
        XCTAssertEqual(volume(.warmupsCount), 840)
        XCTAssertEqual(volume([.bothDumbbells, .warmupsCount]), 1140)
        XCTAssertEqual(sets([.bothDumbbells, .warmupsCount]).map(\.weightKg), [20, 40, 60, 24])
        XCTAssertEqual(sets(.warmupsCount).map(\.isWarmup), [false, false, false, false])
        XCTAssertEqual(sets(.warmupsCount).map(\.setType), ["normal", "normal", "normal", "dropset"])
    }

    /// A newer export holds the whole history: what is already here keeps the way it was counted.
    func testAStoredWorkoutTellsHowItWasCounted() {
        let file = sets([]).map { (exercise: $0.exercise, weightKg: $0.weightKg, isWarmup: $0.isWarmup) }
        for choices in [[], .bothDumbbells, .warmupsCount, [.bothDumbbells, .warmupsCount]] as [HevyChoices] {
            let stored = sets(choices).map { (weightKg: $0.weightKg, isWarmup: $0.isWarmup) }
            XCTAssertEqual(HevyChoices.counted(file: file, stored: stored), choices)
            // One set corrected in Hevy since, and one added at the end.
            var edited = file
            edited[2].weightKg = 62.5
            edited.append((exercise: "Shoulder Press (Dumbbell)", weightKg: 14, isWarmup: false))
            XCTAssertEqual(HevyChoices.counted(file: edited, stored: stored), choices)
        }
        XCTAssertEqual(HevyChoices.counted(file: file, stored: []), [])
    }

    func testOnlyADumbbellInEachHandIsAPair() {
        for name in ["Shoulder Press (Dumbbell)", "Bicep Curl (Dumbbell)", "Lateral Raise (Dumbbell)", "Bulgarian Split Squat (Dumbbell)",
                     "Dumbbell Step Up", "Bent Over Row (Dumbbell)", "Romanian Deadlift (Dumbbell)"] {
            XCTAssertTrue(HevyChoices.isPair(name), name)
        }
        for name in ["Bench Press (Barbell)", "Goblet Squat (Dumbbell)", "Dumbbell Row", "Single Arm Lateral Raise (Dumbbell)",
                     "Concentration Curl (Dumbbell)", "Pullover (Dumbbell)", "Triceps Extension (Dumbbell)", "Kettlebell Swing"] {
            XCTAssertFalse(HevyChoices.isPair(name), name)
        }
    }
}
