#if os(iOS)
import XCTest
@testable import NOOP_Staging

final class NoopZoneTapTests: XCTestCase {
    func testATapTakesTheZoneItsPulseFallsIn() {
        let starts: [Double] = [100, 120, 140, 160, 180]
        XCTAssertNil(NoopZonesScreen.zone(at: 99, starts: starts))
        XCTAssertEqual(NoopZonesScreen.zone(at: 100, starts: starts), 0)
        XCTAssertEqual(NoopZonesScreen.zone(at: 159, starts: starts), 2)
        XCTAssertEqual(NoopZonesScreen.zone(at: 240, starts: starts), 4)
    }
}
#endif
