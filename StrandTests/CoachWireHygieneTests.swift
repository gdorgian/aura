import XCTest
@testable import NOOP_Staging

/// `AICoachEngine.wirePairs` must never emit an empty turn: `flushPendingCharts` appends one empty
/// assistant message per chart as a chart host, and Anthropic rejects empty content — so a
/// follow-up question after a chart used to risk a 400.
final class CoachWireHygieneTests: XCTestCase {

    // MARK: - wirePairs: empty chart-host turns stay off the wire

    func testEmptyAssistantChartHostIsFiltered() {
        let windowed = [
            ChatMessage(role: .user, text: "Plot my HRV"),
            ChatMessage(role: .assistant, text: "Here is your HRV trend."),
            ChatMessage(role: .assistant, text: ""),   // chart host from flushPendingCharts
            ChatMessage(role: .user, text: "What does the dip mean?")
        ]
        let wire = AICoachEngine.wirePairs(from: windowed, context: "CTX")

        XCTAssertEqual(wire.count, 3)
        XCTAssertFalse(wire.contains { $0.content.isEmpty })
        // T4: the context rides the LAST user turn (the actual question), not the first.
        XCTAssertEqual(wire[0].content, "Plot my HRV")
        XCTAssertTrue(wire[2].content.hasPrefix("CTX"))
        XCTAssertTrue(wire[2].content.hasSuffix("What does the dip mean?"))
    }

    /// T4 empty-context edge: with a blank context (the tool path with no pending proposals — the stable
    /// prose now lives in the cached system block), the question rides the wire ALONE, never wrapped in a
    /// "\n\n---\n\nQuestion:" scaffold around nothing.
    func testBlankContextSendsTheQuestionAloneWithNoScaffold() {
        let windowed = [
            ChatMessage(role: .user, text: "How's my recovery?")
        ]
        let wire = AICoachEngine.wirePairs(from: windowed, context: "   \n  ")
        XCTAssertEqual(wire.count, 1)
        XCTAssertEqual(wire[0].content, "How's my recovery?")
        XCTAssertFalse(wire[0].content.contains("---"))
        XCTAssertFalse(wire[0].content.contains("Question:"))
    }

    /// A transcript with no user turn at all must not crash and must inject the context nowhere (the
    /// context is dropped rather than fabricated onto an assistant turn).
    func testNoUserTurnDoesNotCrashAndInjectsNowhere() {
        let windowed = [ChatMessage(role: .assistant, text: "Today's brief\n\n…")]
        let wire = AICoachEngine.wirePairs(from: windowed, context: "CTX")
        XCTAssertEqual(wire.count, 1)
        XCTAssertEqual(wire[0].content, "Today's brief\n\n…")
    }

    func testChartOnlyReplyStillYieldsValidWire() {
        // A turn whose reply was ONLY a chart: the empty text bubble was removed, the host remains.
        let windowed = [
            ChatMessage(role: .user, text: "Chart my sleep"),
            ChatMessage(role: .assistant, text: ""),   // chart host
            ChatMessage(role: .user, text: "And now compare to last month")
        ]
        let wire = AICoachEngine.wirePairs(from: windowed, context: "CTX")

        XCTAssertEqual(wire.map { $0.role }, [.user, .user])
        XCTAssertFalse(wire.contains { $0.content.isEmpty })
    }

    func testNoChartsPassesThroughUnchanged() {
        let windowed = [
            ChatMessage(role: .user, text: "Hello"),
            ChatMessage(role: .assistant, text: "Hi!")
        ]
        let wire = AICoachEngine.wirePairs(from: windowed, context: "CTX")
        XCTAssertEqual(wire.count, 2)
        XCTAssertEqual(wire[1].content, "Hi!")
    }
}
