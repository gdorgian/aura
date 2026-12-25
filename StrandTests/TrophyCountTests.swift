import XCTest
import StrandFitness
@testable import NOOP_Staging

/// A trophy's "count / target" line (`NoopTrophyLook.count`), as the trophy pages show it.
final class TrophyCountTests: XCTestCase {
    /// Dialled In has one tier at 14 nights: 72 nights reads complete, not "72 / 14".
    func testACountPastTheLastTierReadsComplete() throws {
        let t = try XCTUnwrap(TrophyCatalog.all.first { $0.id == "dialled-in" })
        XCTAssertEqual(NoopTrophyLook.count(72, of: 14, t), "14 / 14")
        XCTAssertEqual(NoopTrophyLook.count(72, of: 72, t), "14 / 14", "a held trophy's own value as target")
        XCTAssertEqual(NoopTrophyLook.count(9, of: 14, t), "9 / 14")
    }
}
