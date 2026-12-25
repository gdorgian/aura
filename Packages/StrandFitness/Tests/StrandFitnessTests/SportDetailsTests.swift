import XCTest
@testable import StrandFitness

final class SportDetailsTests: XCTestCase {
    private func figures(_ sport: String, _ values: [SportDetailProfile.Field: String], duration: Double? = nil) -> [SportDetailProfile.Figure] {
        let raw = Dictionary(uniqueKeysWithValues: values.map { ($0.key.rawValue, $0.value) })
        return SportDetailProfile.forSport(sport)?.figures(raw, durationS: duration) ?? []
    }

    func testYogaHasNoForm() {
        XCTAssertNil(SportDetailProfile.forSport("Yoga"))
    }

    func testNamesMatchWhateverCaseIsStored() {
        XCTAssertNotNil(SportDetailProfile.forSport("  bouldering "))
    }

    func testBoulderingAndRopedUseTheirOwnGrades() throws {
        let boulder = try XCTUnwrap(SportDetailProfile.forSport("Bouldering"))
        let roped = try XCTUnwrap(SportDetailProfile.forSport("Climbing"))
        XCTAssertEqual(boulder.entries.last?.input, .grade(SportDetailProfile.boulderScales))
        XCTAssertEqual(roped.entries.last?.input, .grade(SportDetailProfile.routeScales))
    }

    func testSendsReadAsARatio() {
        XCTAssertEqual(figures("Bouldering", [.problemsSent: "6", .problemsTried: "10", .topGrade: "V4"]), [
            .init(label: "Sends", value: "6 of 10"), .init(label: "Hardest send", value: "V4"),
        ])
    }

    func testMoreSendsThanAttemptsStayAsEntered() {
        XCTAssertEqual(figures("Bouldering", [.problemsSent: "6", .problemsTried: "2"]), [
            .init(label: "Problems sent", value: "6"), .init(label: "Problems attempted", value: "2"),
        ])
    }

    func testPoolDistanceAndPace() {
        XCTAssertEqual(figures("Pool swim", [.lengths: "40", .poolLength: "25 m"], duration: 1500).prefix(2), [
            .init(label: "Distance", value: "1000 m"), .init(label: "Pace", value: "2:30 /100 m"),
        ])
    }

    func testScoresNameTheResult() {
        XCTAssertEqual(figures("Tennis", [.setsWon: "1", .setsLost: "2"]), [.init(label: "Lost", value: "1–2 sets")])
        XCTAssertEqual(figures("Soccer", [.scoreFor: "2", .scoreAgainst: "2"]), [.init(label: "Drew", value: "2–2")])
    }

    func testEmptyStaysEmpty() {
        XCTAssertEqual(figures("Boxing", [:]), [])
    }
}
