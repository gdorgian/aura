#if os(iOS)
import XCTest
@testable import NOOP_Staging

/// The coffee asks: what counts as an open, which milestone is due, and the drink worth a tenth of the savings.
final class NoopSupportPromptTests: XCTestCase {
    func testAnOpenCountsOnlyAfterHalfAnHourAway() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertTrue(NoopSupportPrompt.counts(away: nil, now: now), "the first launch counts")
        XCTAssertFalse(NoopSupportPrompt.counts(away: now.addingTimeInterval(-29 * 60), now: now))
        XCTAssertTrue(NoopSupportPrompt.counts(away: now.addingTimeInterval(-30 * 60), now: now))
    }

    func testEachMilestoneShowsOnce() {
        XCTAssertNil(NoopSupportPrompt.due(opens: 49, shown: []))
        XCTAssertEqual(NoopSupportPrompt.due(opens: 50, shown: []), 50)
        XCTAssertNil(NoopSupportPrompt.due(opens: 51, shown: [50]))
        XCTAssertEqual(NoopSupportPrompt.due(opens: 250, shown: [50]), 250)
        XCTAssertEqual(NoopSupportPrompt.due(opens: 500, shown: [50, 250]), 500)
        XCTAssertNil(NoopSupportPrompt.due(opens: 900, shown: [50, 250, 500]))
    }

    /// The saving is a year of WHOOP One ($199); a tenth, $19.90, is nearest the $20 large matcha.
    func testTheAskIsATenthOfAYearOfWhoop() {
        let copy = NoopSupportCopy.make(milestone: 250, days: 140, opens: 250)
        XCTAssertEqual(copy.drink.id, "matcha")
        XCTAssertEqual(copy.small?.id, "black")
        XCTAssertTrue(copy.title.contains("140 days") && copy.title.contains("$199"), copy.title)
        XCTAssertEqual(NoopSupportCopy.drink(tenth: 0.5).id, "black", "never under the cheapest drink")
    }

    /// The 250th ask names the newest release's highlights, so it never goes stale.
    func testTheReleaseLineFollowsTheChangelog() {
        let story = NoopSupportCopy.make(milestone: 250, days: 140, opens: 250).story
        for phrase in AppChangelog.latestHighlights.dropFirst() { XCTAssertTrue(story.contains(phrase), story) }
    }

    /// Days with Aura run from its first own night to today; days a WHOOP export brought in do not start it.
    func testDaysWithAuraStartAtItsFirstOwnNight() {
        let d = NoopSupportPrompt.days(wakeDays: ["2026-10-01", "2026-11-01", "2026-11-02"],
                                       importedDays: ["2026-10-01"], today: "2026-11-30")
        XCTAssertEqual(d, 30)
        XCTAssertEqual(NoopSupportPrompt.days(wakeDays: [], importedDays: [], today: "2026-11-30"), 0)
        // No night of Aura's own: the day it first counted an open starts it.
        XCTAssertEqual(NoopSupportPrompt.days(wakeDays: ["2026-10-01"], importedDays: ["2026-10-01"], since: "2026-11-21", today: "2026-11-30"), 10)
    }

    /// With no day yet the top number is the opens; the saving still shows.
    func testNoDaysShowOpensAndStillTheSaving() {
        let copy = NoopSupportCopy.make(milestone: 50, days: 0, opens: 50)
        XCTAssertNil(copy.days)
        XCTAssertTrue(copy.title.contains("50 times") && copy.title.contains("$199"), copy.title)
        XCTAssertNotNil(copy.footnote)
    }
}
#endif
