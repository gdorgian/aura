import XCTest
import HealthKit
@testable import NOOP_Staging

/// Every sport Aura offers reaches Apple Health as its own activity type; a sport with no entry shows as
/// "Other Exercise" in Health and the apps that read it.
final class HealthWorkoutTypeTests: XCTestCase {

    /// Sports Health has no activity type for stay "Other"; every other catalogue sport must not.
    private let hasNoHealthType: Set<String> = [
        "padel", "netball", "gaelic football", "spikeball", "horseback riding", "wheelchair", "gaming",
        "motor racing", "nordic walking", "ballet", "billiards", "breakdancing", "cheerleading", "darts",
        "disc golf", "other", "motocross", "paintball", "parkour", "polo", "skydiving", "sexual activity",
    ]

    func testEveryCatalogueSportWithAHealthTypeKeepsIt() {
        for sport in WorkoutCatalog.all where !hasNoHealthType.contains(sport.name.lowercased()) {
            XCTAssertNotEqual(HealthWorkoutType.activityType(forSport: sport.name), .other, sport.name)
        }
    }

    func testTheSportsThatShowedUpAsOtherExercise() {
        XCTAssertEqual(HealthWorkoutType.activityType(forSport: "Weightlifting"), .traditionalStrengthTraining)
        XCTAssertEqual(HealthWorkoutType.activityType(forSport: "Strength"), .traditionalStrengthTraining)
        XCTAssertEqual(HealthWorkoutType.activityType(forSport: "Judo"), .martialArts)
    }

    func testNamesThatMappedBeforeStillMapTheSame() {
        let before: [String: HKWorkoutActivityType] = [
            "running": .running, "treadmill run": .running, "walking": .walking, "treadmill walk": .walking,
            "hiking": .hiking, "cycling": .cycling, "indoor cycle": .cycling, "spinning": .cycling,
            "hiit": .highIntensityIntervalTraining, "core training": .coreTraining, "yoga": .yoga,
            "pilates": .pilates, "rowing": .rowing, "row machine": .rowing, "elliptical": .elliptical,
            "stairs": .stairClimbing, "stair climber": .stairClimbing, "jump rope": .jumpRope, "boxing": .boxing,
            "basketball": .basketball, "soccer": .soccer, "football": .americanFootball, "baseball": .baseball,
            "badminton": .badminton, "tennis": .tennis, "table tennis": .tableTennis, "volleyball": .volleyball,
            "squash": .squash, "martial arts": .martialArts, "dancing": .dance, "golf": .golf,
            "climbing": .climbing, "bouldering": .climbing, "outdoor climbing": .climbing,
            "skiing": .downhillSkiing, "snowboarding": .snowboarding, "swimming": .swimming,
            "pool swim": .swimming, "open-water swim": .swimming, "surfing": .surfingSports, "paddling": .paddleSports,
        ]
        for (name, type) in before { XCTAssertEqual(HealthWorkoutType.activityType(forSport: name), type, name) }
    }

    func testUnknownAndGenericSportsStayOther() {
        XCTAssertEqual(HealthWorkoutType.activityType(forSport: "Workout"), .other)
        XCTAssertEqual(HealthWorkoutType.activityType(forSport: ""), .other)
        XCTAssertEqual(HealthWorkoutType.activityType(forSport: "  WEIGHTLIFTING "), .traditionalStrengthTraining)
    }
}
