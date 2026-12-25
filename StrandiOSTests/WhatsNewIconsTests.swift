#if os(iOS)
import XCTest
@testable import NOOP_Staging

/// The update notes show icon rows on every release from 12.2.3; before it only on a new line's x.y.0.
final class WhatsNewIconsTests: XCTestCase {
    func testIconsFrom1223() {
        XCTAssertTrue(WhatsNewView.showsIcons("12.2.3"))
        XCTAssertTrue(WhatsNewView.showsIcons("12.2.10"))
        XCTAssertTrue(WhatsNewView.showsIcons("12.3.1"))
        XCTAssertTrue(WhatsNewView.showsIcons("12.2.0"))
        XCTAssertFalse(WhatsNewView.showsIcons("12.2.2"))
        XCTAssertFalse(WhatsNewView.showsIcons("12.1.7"))
    }
}
#endif
