#if os(iOS)
import XCTest
@testable import NOOP_Staging

/// Today's playful line: one a day from the day's most notable state, put away for the day
/// when closed, lines rotating so none comes back within two weeks, and nothing without a score.
final class AuraShareMomentTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite: String!

    override func setUp() {
        suite = "AuraShareMomentTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
    }

    /// A Monday at noon, `plus` days on.
    private func day(_ plus: Int = 0) -> Date {
        let monday = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 12))!
        return Calendar.current.date(byAdding: .day, value: plus, to: monday)!
    }

    private func current(_ r: NoopRingValues, at date: Date? = nil, weekReady: Bool = false) -> AuraShareMoment? {
        AuraShareMoment.current(r, weekReady: weekReady, now: date ?? day(), defaults: defaults)
    }

    func testEachNotableStatePicksItsKind() {
        XCTAssertEqual(current(NoopRingValues(recovery: 15)), .lowRecovery)
        XCTAssertEqual(current(NoopRingValues(recovery: 91)), .recovery)
        XCTAssertEqual(current(NoopRingValues(sleep: 0.5, sleepMinutes: 250)), .shortNight)
        XCTAssertEqual(current(NoopRingValues(sleep: 0.95, sleepMinutes: 650)), .longNight)
        XCTAssertEqual(current(NoopRingValues(sleep: 0.95, sleepMinutes: 480)), .sleep)
        XCTAssertEqual(current(NoopRingValues(strain: 80)), .strain)
        XCTAssertEqual(current(NoopRingValues(recovery: 60), at: day(6), weekReady: true), .week, "a Sunday with a week")
        XCTAssertNil(current(NoopRingValues(recovery: 60), at: day(5), weekReady: true), "the week waits for Sunday")
    }

    func testAnOrdinaryDayHasNone() {
        XCTAssertNil(current(NoopRingValues(recovery: 55, strain: 40, sleep: 0.8, sleepMinutes: 450)))
    }

    func testNoScoreNoLine() {
        XCTAssertNil(current(NoopRingValues()))
        XCTAssertNil(current(NoopRingValues(sleep: nil, sleepMinutes: 0)), "a night with no minutes is no data, not a short night")
        XCTAssertNil(current(NoopRingValues(recovery: nil, recoveryGap: nil)))
    }

    func testTheStrongestStateLeads() {
        XCTAssertEqual(current(NoopRingValues(recovery: 12, strain: 85, sleepMinutes: 240)), .lowRecovery)
    }

    func testOnePerDay() {
        let morning = NoopRingValues(recovery: 90, strain: 10)
        XCTAssertEqual(current(morning), .recovery)
        AuraShareMoment.recovery.shown(now: day(), defaults: defaults)
        // The evening's big strain does not bring a second line.
        XCTAssertEqual(current(NoopRingValues(recovery: 90, strain: 85)), .recovery)
        XCTAssertNil(current(NoopRingValues(recovery: 60, strain: 85)), "the day's moment no longer holds: none")
        // A new day starts fresh.
        XCTAssertEqual(current(NoopRingValues(recovery: 60, strain: 85), at: day(1)), .strain)
    }

    func testClosedStaysClosedForTheDay() {
        let r = NoopRingValues(recovery: 15)
        AuraShareMoment.lowRecovery.shown(now: day(), defaults: defaults)
        AuraShareMoment.lowRecovery.putAway(now: day(), defaults: defaults)
        XCTAssertNil(current(r))
        XCTAssertNil(current(NoopRingValues(recovery: 15, strain: 90)), "nothing else takes its place")
        XCTAssertEqual(current(r, at: day(1)), .lowRecovery)
    }

    func testEveryKindHasSixToTenLines() {
        for kind in AuraShareMoment.allCases {
            XCTAssertTrue((6...10).contains(kind.lines.count), "\(kind): \(kind.lines.count)")
            XCTAssertEqual(Set(kind.lines.map(\.title)).count, kind.lines.count, "\(kind) repeats a title")
        }
    }

    /// Shown day after day, a kind goes through all its lines before any comes back, and the day's line stays the
    /// same once it was logged.
    func testLinesRotateWithoutRepeats() {
        let kind = AuraShareMoment.lowRecovery
        let n = kind.lines.count
        var seen: [Int] = []
        for k in 0..<n {
            let d = AuraShareMoment.dayNumber(day(k))
            let before = kind.lineIndex(day: d, defaults: defaults)
            kind.shown(now: day(k), defaults: defaults)
            XCTAssertEqual(kind.lineIndex(day: d, defaults: defaults), before, "the day's line holds once logged")
            seen.append(before)
        }
        XCTAssertEqual(Set(seen).count, n, "no line repeats until all were shown: \(seen)")
    }

    func testALineShownInTheLastTwoWeeksIsSkipped() {
        let kind = AuraShareMoment.strain
        let d = AuraShareMoment.dayNumber(day())
        let first = kind.lineIndex(day: d, defaults: defaults)
        kind.shown(now: day(), defaults: defaults)
        // The day that would land on the same line again by turn (n days later) skips it inside two weeks...
        let n = kind.lines.count
        XCTAssertNotEqual(kind.lineIndex(day: d + n, defaults: defaults), first)
        // ...and takes it again once two weeks have passed.
        XCTAssertEqual(kind.lineIndex(day: d + 14 * n, defaults: defaults), first)
    }

    /// Every line reads in each language Aura ships (translate before release).
    func testEveryLineIsInEveryShippedLanguage() throws {
        let keys = AuraShareMoment.allCases.flatMap { $0.lines.flatMap { [$0.title, $0.message] } }
        var missing: [String] = []
        for language in AppLanguage.shipped.filter({ $0 != .system && $0 != .english }).map(\.rawValue) {
            let path = try XCTUnwrap(Bundle.main.path(forResource: language, ofType: "lproj"), language)
            let bundle = try XCTUnwrap(Bundle(path: path))
            for key in keys where bundle.localizedString(forKey: key, value: "\u{0}", table: "Localizable") == "\u{0}" {
                missing.append("\(language): \(key)")
            }
        }
        XCTAssertTrue(missing.isEmpty, "Lines without a translation:\n" + missing.joined(separator: "\n"))
    }
}
#endif
