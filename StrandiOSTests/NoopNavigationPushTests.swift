#if os(iOS)
import XCTest
@testable import NOOP_Staging

/// In a tab's stack iOS moves the pages, so a page opened from a card neither grows nor makes back wait to shrink.
@MainActor
final class NoopNavigationPushTests: XCTestCase {
    private let suite = "noop.tests.navigation-push"

    private func navigation() throws -> NoopNavigation {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        return NoopNavigation(defaults: defaults, resetsDay: false)
    }

    func testBackInATabsStackIsAtOnce() throws {
        let navigation = try navigation()
        navigation.pushOriginFrame = CGRect(x: 20, y: 100, width: 80, height: 80)
        navigation.push(.vitals)
        XCTAssertEqual(navigation.path, [.today, .vitals])
        XCTAssertNil(navigation.pushOrigin)
        XCTAssertNil(navigation.pushOriginFrame, "used up, so the next push cannot take it")
        navigation.back()
        XCTAssertFalse(navigation.closingToOrigin)
        XCTAssertEqual(navigation.path, [.today])
    }

    /// Opened straight from a link the shell draws the pages itself, and the card still grows into its page.
    func testAPageOutsideTheTabsStillGrowsOutOfItsCard() throws {
        let navigation = try navigation()
        navigation.reset(to: .settings)
        navigation.pushOriginFrame = CGRect(x: 20, y: 100, width: 80, height: 80)
        navigation.push(.settingsLook)
        XCTAssertEqual(navigation.pushOrigin, CGRect(x: 20, y: 100, width: 80, height: 80))
    }
}
#endif
