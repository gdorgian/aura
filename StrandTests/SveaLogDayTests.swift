import XCTest
@testable import NOOP_Staging

/// Svea logs on the app's day: after midnight, before sleep, "today" is still the day Today shows.
/// A note opened again goes back to the chat it started.
@MainActor
final class SveaLogDayTests: XCTestCase {

    func testNothingOrNonsenseIsTheAppsDayNotTheCalendarDate() {
        XCTAssertEqual(AICoachEngine.normalizedDay(nil, today: "2026-12-02"), "2026-12-02")
        XCTAssertEqual(AICoachEngine.normalizedDay("tonight", today: "2026-12-02"), "2026-12-02")
        XCTAssertEqual(AICoachEngine.normalizedDay("2026-12-2", today: "2026-12-02"), "2026-12-02")
        XCTAssertEqual(AICoachEngine.normalizedDay("2026-02-30", today: "2026-12-02"), "2026-12-02")
    }

    func testYesterdayIsTheDayBeforeTheAppsDay() {
        XCTAssertEqual(AICoachEngine.normalizedDay("yesterday", today: "2026-12-02"), "2026-12-01")
        XCTAssertEqual(AICoachEngine.normalizedDay(" Yesterday ", today: "2026-12-01"), "2026-11-30")
    }

    func testANamedDayIsKept() {
        XCTAssertEqual(AICoachEngine.normalizedDay("2026-11-28", today: "2026-12-02"), "2026-11-28")
    }

    func testANoteOpenedAgainFindsItsChat() {
        let at = Date(timeIntervalSince1970: 1_780_000_000)
        var started = CoachConversation()
        started.messages = [ChatMessage(role: .assistant, text: "**Steady day**\n\nRecovery is in range.", date: at)]
        var other = CoachConversation()
        other.messages = [ChatMessage(role: .user, text: "**Steady day**\n\nRecovery is in range.", date: at)]
        let chats = [other, started]
        XCTAssertEqual(AICoachEngine.chatStarted(by: "**Steady day**\n\nRecovery is in range.", at: at, in: chats), started.id)
        XCTAssertNil(AICoachEngine.chatStarted(by: "**Steady day**\n\nRecovery is in range.", at: at.addingTimeInterval(600), in: chats))
    }
}
