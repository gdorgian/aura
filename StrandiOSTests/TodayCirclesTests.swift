import StrandAnalytics
import WhoopStore
import XCTest
@testable import NOOP_Staging

/// What Today's three circles show: the default, the swap, and what a header built around Recovery keeps.
@MainActor
final class TodayCirclesTests: XCTestCase {
    private let standard = NoopTodayCircles.standard

    private func readings(_ c: NoopTodayCircles) -> [NoopCircle] { NoopRingMetric.allCases.map { c[$0] } }

    func testTheDefaultIsAsBefore() {
        XCTAssertEqual(readings(standard), [.recovery, .strain, .sleep])
        XCTAssertEqual(readings(standard.shown(foodOn: true)), [.recovery, .strain, .sleep])
        XCTAssertEqual(readings(standard.shown(foodOn: false, recoveryFixed: true)), [.recovery, .strain, .sleep])
        XCTAssertEqual(NoopRingValues().circles, standard, "a share card keeps the three scores")
        for broken in ["", "recovery,strain", "sleep,sleep,strain", "recovery,strain,steps"] {
            XCTAssertEqual(NoopTodayCircles(rawValue: broken), standard, broken)
        }
    }

    func testAReadingIsNeverShownTwice() {
        for start in ["recovery,strain,sleep", "energy,food,stress", "sleep,stress,recovery"].map(NoopTodayCircles.init(rawValue:)) {
            for place in NoopRingMetric.allCases {
                for circle in NoopCircle.allCases {
                    let made = start.choosing(circle, at: place)
                    XCTAssertEqual(made[place], circle)
                    XCTAssertEqual(Set(readings(made)).count, 3, made.rawValue)
                    XCTAssertEqual(NoopTodayCircles(rawValue: made.rawValue), made)
                    for foodOn in [true, false] {
                        for fixed in [true, false] {
                            let shown = made.shown(foodOn: foodOn, recoveryFixed: fixed)
                            XCTAssertEqual(Set(readings(shown)).count, 3, shown.rawValue)
                            if fixed { XCTAssertEqual(shown[.recovery], .recovery) }
                            if !foodOn { XCTAssertNil(shown.place(of: .food)) }
                        }
                    }
                }
            }
        }
    }

    func testChoosingOneThatIsShownSwapsTheTwo() {
        XCTAssertEqual(readings(standard.choosing(.sleep, at: .recovery)), [.sleep, .strain, .recovery])
        XCTAssertEqual(readings(standard.choosing(.energy, at: .strain)), [.recovery, .energy, .sleep])
        XCTAssertEqual(standard.choosing(.strain, at: .strain), standard)
    }

    /// The choice is kept while a header cannot show it, or while food is off.
    func testWhatAHeaderCannotShowIsNotForgotten() {
        let chosen = NoopTodayCircles(rawValue: "energy,food,sleep")
        XCTAssertEqual(readings(chosen.shown(foodOn: true, recoveryFixed: true)), [.recovery, .food, .sleep])
        XCTAssertEqual(readings(chosen.shown(foodOn: false)), [.energy, .recovery, .sleep])
        XCTAssertEqual(readings(NoopTodayCircles(rawValue: "energy,recovery,sleep").shown(foodOn: true, recoveryFixed: true)), [.recovery, .energy, .sleep])
    }

    func testEveryHeaderWithCirclesIsKnown() {
        let headers = NoopAct2Screens.todaySections.filter { $0.topic == .headers }.map(\.id)
        for id in ["rings", "rings-segmented", "rings-donuts", "rings-dials", "rings-gyro", "rings-glance", "rings-glow", "rings-outline", "rings-neon"]
            + NoopThemeRecipe.all.map(\.headerID) {
            XCTAssertTrue(headers.contains(id), id)
            XCTAssertTrue(NoopTodayCircles.has(id), id)
        }
        XCTAssertFalse(NoopTodayCircles.has("breathe"))
    }

    func testEachReadingKeepsItsOwnScale() {
        var values = NoopRingValues(recovery: 68, strain: 54, sleep: 0.92, sleepMinutes: 432)
        for circle in [NoopCircle.energy, .food, .stress] {
            XCTAssertNil(values.text(circle))
            XCTAssertNil(values.tint(circle))
            XCTAssertEqual(values.fill(circle), 0)
        }
        values.energy = 40
        values.stress = 1.5
        XCTAssertEqual(values.fill(.energy), 0.4, accuracy: 1e-9)
        XCTAssertEqual(values.fill(.stress), 0.5, accuracy: 1e-9)
        XCTAssertEqual(values.scaled(0.5).fill(.energy), 0.2, accuracy: 1e-9)
        XCTAssertEqual(values.scaled(0.5).fill(.recovery), 0.34, accuracy: 1e-9)
        XCTAssertNotNil(values.word(.stress))
        XCTAssertNil(values.word(.energy))
    }

    func testTheChoiceRidesTheBackup() {
        XCTAssertTrue(BackupAuraState.keys.contains(NoopTodayCircles.key))
    }
}
