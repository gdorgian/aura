#if os(iOS)
import XCTest
@testable import NOOP_Staging

/// Where the tab rail and the header buttons stand on an iPhone Duo.
final class NoopWindowMetricsTests: XCTestCase {
    /// Closed: the 466 pt outer screen with an 84 pt status column. The simulator's clock, Wi-Fi and camera have
    /// their middle at 418 pt.
    func testClosedDuoRailStandsOnTheStatusColumnsLine() {
        var window = NoopWindowMetrics()
        window.width = 466
        window.column = 84
        XCTAssertTrue(window.hasRail)
        XCTAssertEqual(window.railCentre, 418)
    }

    /// Open: 951 pt, the same column inside the trailing inset.
    func testOpenDuoRailStandsOnTheStatusColumnsLine() {
        var window = NoopWindowMetrics()
        window.width = 951 - 84
        window.trailing = 84
        window.fold = 475.5
        XCTAssertTrue(window.hasRail)
        XCTAssertEqual(window.railCentre, 951 - 48)
        XCTAssertGreaterThan(NoopWindowMetrics.statusItemsMiddle, NoopBottomNavigation.height / 2)
    }

    /// A split window with no status column: the rail stays in the middle of the lane made for it.
    func testRailWithoutAStatusColumnKeepsItsLane() {
        var window = NoopWindowMetrics()
        window.width = 951
        window.railExtra = NoopWindowMetrics.railLane
        XCTAssertTrue(window.hasRail)
        XCTAssertEqual(window.railCentre, 951 - NoopWindowMetrics.railLane / 2)
    }

    /// An upright iPhone has no rail, so nothing there reads the line.
    func testPhoneHasNoRail() {
        for width in [375, 402, 440] as [CGFloat] {
            var window = NoopWindowMetrics()
            window.width = width
            XCTAssertFalse(window.hasRail)
        }
    }

    /// An iPad upright, 820 pt: two columns with the tabs at the bottom. A page that stands alone keeps one.
    func testUprightIPadHasTwoColumnsAndNoRail() {
        var window = NoopWindowMetrics()
        window.width = 820
        XCTAssertTrue(window.splits)
        XCTAssertFalse(window.hasRail)
        XCTAssertFalse(window.singleColumn.splits)
        XCTAssertFalse(window.singleColumn.hasRail)
    }

    /// A page that stands alone changes nothing beside a rail or on a phone.
    func testSingleColumnLeavesOtherWindowsAlone() {
        var phone = NoopWindowMetrics()
        phone.width = 440
        XCTAssertEqual(phone.singleColumn, phone)
        var wide = NoopWindowMetrics()
        wide.width = 1180
        wide.railExtra = NoopWindowMetrics.railLane
        XCTAssertTrue(wide.hasRail)
        XCTAssertEqual(wide.singleColumn, wide)
    }
}
#endif
