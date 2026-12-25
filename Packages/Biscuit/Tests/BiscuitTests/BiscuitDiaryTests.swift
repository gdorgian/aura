import XCTest
@testable import Biscuit

final class BiscuitDiaryTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private func at(_ minutes: Double) -> Date { start.addingTimeInterval(minutes * 60) }

    func testItsOwnThingsAreSpacedAndLimited() {
        for liveliness in BiscuitLiveliness.allCases {
            var diary = BiscuitDiary()
            let pace = BiscuitDiary.pace(liveliness)
            let done = (0..<1440).filter { diary.claim("a\($0)", every: 0, liveliness: liveliness, on: "1", now: at(Double($0))) }
            XCTAssertEqual(done.count, pace.perDay)
            XCTAssertTrue(zip(done, done.dropFirst()).allSatisfy { Double($1 - $0) * 60 >= pace.gap })
            XCTAssertTrue(diary.claim("a", every: 0, liveliness: liveliness, on: "2", now: at(1441)))
        }
    }

    func testATurnOfTheWeatherDoesNotWait() {
        var diary = BiscuitDiary()
        XCTAssertTrue(diary.claim("stretch", every: 0, on: "1", now: at(0)))
        XCTAssertFalse(diary.claim("weekend", every: 0, on: "1", now: at(5)))
        XCTAssertTrue(diary.claim("rain", every: 3600, turn: true, on: "1", now: at(5)))
        XCTAssertFalse(diary.claim("rain", every: 3600, turn: true, on: "1", now: at(40)))
    }

    /// Answers are never refused for the day being full.
    func testAnswersAreAlwaysGiven() {
        var diary = BiscuitDiary()
        for i in 0..<60 { _ = diary.claim("a\(i)", every: 0, turn: true, on: "1", now: at(0)) }
        XCTAssertFalse(diary.claim("b", every: 0, turn: true, on: "1", now: at(0)))
        XCTAssertTrue(diary.answer("drink", on: "1", now: at(0)))
        XCTAssertTrue(diary.answer("drink", on: "1", now: at(0)))
        XCTAssertTrue(diary.answer("goal", every: 3600, on: "1", now: at(0)))
        XCTAssertFalse(diary.answer("goal", every: 3600, on: "1", now: at(1)))
    }

    func testThreeLinesADayWithOneKeptForTheEvening() {
        var diary = BiscuitDiary()
        for _ in 0..<2 { XCTAssertTrue(diary.maySpeak(on: "1", keep: 1)); diary.spoke(on: "1", now: at(0)) }
        XCTAssertFalse(diary.maySpeak(on: "1", keep: 1))
        XCTAssertTrue(diary.maySpeak(on: "1"))
        diary.spoke(on: "1", now: at(600))
        XCTAssertFalse(diary.maySpeak(on: "1"))
        XCTAssertTrue(diary.maySpeak(on: "2"))
    }

    func testALineRestsForThreeWeeks() {
        var diary = BiscuitDiary()
        let lines = ["a", "b", "c"], day = 1440.0
        XCTAssertEqual(Set((0..<3).compactMap { diary.line(from: lines, now: at(Double($0) * day)) }), Set(lines))
        XCTAssertNil(diary.line(from: lines, now: at(10 * day)))
        XCTAssertEqual(diary.line(from: lines, now: at(21 * day)), "a")
        XCTAssertNil(diary.line(from: lines, now: at(21 * day)))
    }

    func testItKeepsAcrossLaunches() throws {
        var diary = BiscuitDiary()
        _ = diary.claim("rain", every: 0, on: "1", now: at(0))
        let back = try JSONDecoder().decode(BiscuitDiary.self, from: JSONEncoder().encode(diary))
        XCTAssertEqual(back, diary)
    }

    // MARK: The sky

    func testTheSkyItFeels() {
        XCTAssertEqual(BiscuitSky(.nothing, tempC: 3, windKmh: 10, isDay: true), .cold)
        XCTAssertEqual(BiscuitSky(.nothing, tempC: 3, windKmh: 30, isDay: true), .wind)
        XCTAssertEqual(BiscuitSky(.nothing, tempC: 33, windKmh: 30, isDay: true), .heat)
        XCTAssertEqual(BiscuitSky(.nothing, tempC: 33, windKmh: 30, isDay: false), .fair)
        XCTAssertEqual(BiscuitSky(.rain, tempC: 2, windKmh: 40, isDay: true), .rain)
    }

    func testCaughtInTheRainThenUnderItsUmbrella() {
        XCTAssertEqual(BiscuitSky.rain.moment(after: .fair, ready: false, isDay: true), .rain)
        XCTAssertEqual(BiscuitSky.rain.moment(after: .rain, ready: false, isDay: true), .umbrella)
        XCTAssertEqual(BiscuitSky.rain.moment(after: .fair, ready: true, isDay: true), .umbrella)
        XCTAssertEqual(BiscuitSky.fair.moment(after: .rain, ready: false, isDay: true), .clear)
        XCTAssertNil(BiscuitSky.fair.moment(after: .rain, ready: false, isDay: false))
        XCTAssertNil(BiscuitSky.fair.moment(after: .cold, ready: false, isDay: true))
    }

    func testTheFirstSign() {
        XCTAssertEqual(BiscuitSky.sign(now: .fair, tempC: 15, next: [(.fair, 14), (.rain, 13)]), .rain)
        XCTAssertNil(BiscuitSky.sign(now: .rain, tempC: 15, next: [(.rain, 14)]))
        XCTAssertEqual(BiscuitSky.sign(now: .fair, tempC: 10, next: [(.cold, 4)]), .cold)
        XCTAssertNil(BiscuitSky.sign(now: .fair, tempC: 6, next: [(.cold, 5)]))
    }
}
