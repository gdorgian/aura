import XCTest
@testable import StrandFitness

/// What Svea and Biscuit may name: never a weight trophy, and on a red or ill day only rest, wear and logging.
final class ProgressTalkTests: XCTestCase {
    private func p(_ id: String, _ value: Double, tier: Int = 0) -> TrophyProgress {
        TrophyProgress(trophy: TrophyCatalog.named(id)!, value: value, crossed: Array(repeating: Date(timeIntervalSince1970: 0), count: tier))
    }

    func testRestDayIsRedChargeIllnessOrAPause() {
        XCTAssertTrue(ProgressTalk.isRestDay(recovery: 20, unwell: false, paused: false))
        XCTAssertTrue(ProgressTalk.isRestDay(recovery: 80, unwell: true, paused: false))
        XCTAssertTrue(ProgressTalk.isRestDay(recovery: nil, unwell: false, paused: true))
        XCTAssertFalse(ProgressTalk.isRestDay(recovery: 34, unwell: false, paused: false))
        XCTAssertFalse(ProgressTalk.isRestDay(recovery: nil, unwell: false, paused: false))
    }

    func testWeightTrophiesAreNeverNamed() {
        // On Record is the closest here, and still never picked.
        let list = [p("on-record", 7), p("full-nights", 3)]
        XCTAssertEqual(ProgressTalk.chase(list, pinned: "on-record", restDay: false)?.id, "full-nights")
        XCTAssertFalse(ProgressTalk.mayTalk(about: TrophyCatalog.named("own-weight")!, restDay: false))
    }

    func testARedDayTalksRestNotTraining() {
        let list = [p("show-up", 11), p("full-nights", 3)]
        XCTAssertEqual(ProgressTalk.chase(list, pinned: nil, restDay: false)?.id, "show-up")
        XCTAssertEqual(ProgressTalk.chase(list, pinned: "show-up", restDay: true)?.id, "full-nights")
        XCTAssertNil(ProgressTalk.chase([p("show-up", 11), p("big-days", 8)], pinned: nil, restDay: true))
    }

    func testNearIsTheLastStepBeforeATier() {
        // Full Nights Tier II at 150 from Tier I at 15: the last step starts at 15 + 135 × 3/4 = 116.25.
        XCTAssertFalse(ProgressTalk.isNear(p("full-nights", 116, tier: 1)))
        XCTAssertTrue(ProgressTalk.isNear(p("full-nights", 117, tier: 1)))
        XCTAssertTrue(ProgressTalk.isNear(p("full-nights", 12)))
        XCTAssertFalse(ProgressTalk.isNear(p("full-nights", 2_000, tier: 5)))
    }
}
