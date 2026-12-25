import XCTest
@testable import NOOP_Staging

/// What Svea's logging tool lands on when someone mentions a symptom in their own words.
final class LogCatalogResolveTests: XCTestCase {
    func testSymptomsResolveToTheirItem() {
        XCTAssertEqual(LogCatalog.resolve("headache")?.id, "headache")
        XCTAssertEqual(LogCatalog.resolve("I had a migraine")?.id, "headache")
        XCTAssertEqual(LogCatalog.resolve("Sore throat")?.id, "soreThroat")
        XCTAssertEqual(LogCatalog.resolve("feeling dizzy")?.id, "dizziness")
        XCTAssertEqual(LogCatalog.resolve("stuffy nose")?.id, "congestion")
    }

    func testWhatHappenedInTheNightResolves() {
        XCTAssertEqual(LogCatalog.resolve("noise")?.id, "nightNoise")
        XCTAssertEqual(LogCatalog.resolve("white noise")?.id, "whiteNoise")
        XCTAssertEqual(LogCatalog.match(forName: "White noise")?.id, "whiteNoise")
        XCTAssertEqual(LogCatalog.resolve("the room was too hot")?.id, "hotNight")
        XCTAssertEqual(LogCatalog.resolve("my partner woke me")?.id, "partnerWoke")
        XCTAssertEqual(LogCatalog.resolve("baby")?.id, "sleepInterruption")
    }

    /// Something about a partner stays behind the sensitive grant; the other night events do not.
    func testOnlyThePartnerIsSensitive() {
        let sensitive = LogCatalog.nightEvents.filter { CoachSensitiveJournalPolicy.isSensitive(label: LogCatalog.item(id: $0)!.name) }
        XCTAssertEqual(LogCatalog.nightEvents, ["sleepInterruption", "hotNight", "nightNoise", "partnerWoke"])
        XCTAssertEqual(sensitive, ["partnerWoke"])
    }

    func testUnknownWordsStayCustom() {
        XCTAssertNil(LogCatalog.resolve("juggling practice"))
    }
}
