import XCTest
@testable import NOOP_Staging

/// One session's hidden route: kept by its start, moved with an edited start, joined from a backup.
final class SessionRoutePrivacyTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "SessionRoutePrivacyTests"

    override func setUp() {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() { defaults.removePersistentDomain(forName: suite) }

    func testSetMoveAndClear() {
        SessionRoutePrivacy.set(.map, startTs: 100, in: defaults)
        XCTAssertEqual(SessionRoutePrivacy.load(startTs: 100, from: defaults), .map)
        XCTAssertNil(SessionRoutePrivacy.load(startTs: 200, from: defaults))
        SessionRoutePrivacy.move(from: 100, to: 200, in: defaults)
        XCTAssertNil(SessionRoutePrivacy.load(startTs: 100, from: defaults))
        XCTAssertEqual(SessionRoutePrivacy.load(startTs: 200, from: defaults), .map)
        SessionRoutePrivacy.set(nil, startTs: 200, in: defaults)
        XCTAssertNil(defaults.object(forKey: SessionRoutePrivacy.key), "nothing hidden leaves nothing behind")
    }

    func testTheStricterRuleStandsWhenSessionsJoin() {
        XCTAssertNil(SessionRoutePrivacy.strictest([nil, nil]))
        XCTAssertEqual(SessionRoutePrivacy.strictest([nil, .ends]), .ends)
        XCTAssertEqual(SessionRoutePrivacy.strictest([.ends, .map]), .map)
    }

    func testOneHiddenRunLeavesTheOthersAsTheyWere() {
        defaults.set(false, forKey: "routePrivacy.hideEnds")
        SessionRoutePrivacy.set(.map, startTs: 100, in: defaults)
        XCTAssertTrue(RoutePrivacyStore.rule(defaults, sessionStart: 100).hideAll)
        XCTAssertFalse(RoutePrivacyStore.rule(defaults, sessionStart: 101).hideAll)
        SessionRoutePrivacy.set(.ends, startTs: 100, in: defaults)
        XCTAssertEqual(RoutePrivacyStore.rule(defaults, sessionStart: 100).hideEndsM, RoutePrivacyStore.defaultEndsM)
        XCTAssertEqual(RoutePrivacyStore.rule(defaults, sessionStart: 101).hideEndsM, 0)
    }
}
