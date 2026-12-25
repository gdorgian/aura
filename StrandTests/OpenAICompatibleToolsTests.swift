import XCTest
@testable import NOOP_Staging

/// Pins the pure, network-free parts of the chat-completions tool loop (`OpenAICompatibleStreaming.swift`),
/// used by `OpenRouterClient`. OpenAI's own tool loop is `OpenAIResponsesTests`.
final class OpenAICompatibleToolsTests: XCTestCase {

    // MARK: - closingWire (the B1-style fix: keep gathered tool data, don't discard it)

    func testClosingWireFoldsToolResultsIntoTheClosingInstruction() {
        let wire: [[String: Any]] = [
            ["role": "system", "content": "You are a coach."],
            ["role": "user", "content": "How is my readiness?"],
            ["role": "assistant", "tool_calls": [["id": "t1", "function": ["name": "get_readiness", "arguments": "{}"]]]],
            ["role": "tool", "tool_call_id": "t1", "content": "Readiness: MAINTAIN. ACWR 1.1."]
        ]
        let closing = OpenRouterClient.closingWire(from: wire)

        let last = closing.last
        XCTAssertEqual(last?["role"] as? String, "user")
        let content = last?["content"] as? String ?? ""
        XCTAssertTrue(content.contains("Readiness: MAINTAIN"), "tool_call data must ride the forcing call")
        XCTAssertTrue(content.contains("Do not request more tools"))
    }

    func testClosingWireDropsToolRoleTurnsAndContentlessAssistantTurns() {
        let wire: [[String: Any]] = [
            ["role": "system", "content": "sys"],
            ["role": "assistant", "tool_calls": [["id": "a", "function": ["name": "x", "arguments": "{}"]]]],
            ["role": "tool", "tool_call_id": "a", "content": "R1"]
        ]
        let closing = OpenRouterClient.closingWire(from: wire)
        // No "tool" role and no contentless "assistant" turn should survive as their own entries —
        // only the system turn plus the synthesized closing user turn.
        XCTAssertEqual(closing.map { $0["role"] as? String }, ["system", "user"])
    }

    func testClosingWireWithNoGatheredDataStillEndsInAPlainInstruction() {
        let wire: [[String: Any]] = [["role": "user", "content": "Just a question"]]
        let closing = OpenRouterClient.closingWire(from: wire)
        let last = closing.last?["content"] as? String ?? ""
        XCTAssertFalse(last.contains("Data gathered"), "no gathered data → no fabricated data preamble")
        XCTAssertTrue(last.contains("Do not request more tools"))
    }

    // MARK: - openAIFunctionSpec (CoachTool)

    func testOpenAIFunctionSpecWrapsTheSameSchemaAsAnthropicSpec() {
        let tool = CoachTool.readiness
        let spec = tool.openAIFunctionSpec
        XCTAssertEqual(spec["type"] as? String, "function")
        let fn = spec["function"] as? [String: Any]
        XCTAssertEqual(fn?["name"] as? String, tool.rawValue)
        XCTAssertEqual(fn?["description"] as? String, tool.description)
        XCTAssertNotNil(fn?["parameters"])
    }
}
