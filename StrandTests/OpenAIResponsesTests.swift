import XCTest
@testable import NOOP_Staging

/// OpenAI tool turns go through the Responses API (`OpenAIResponses.swift`). The newest reasoning models
/// 400 on function tools over chat/completions. These pin the wire shape with recorded-style sample
/// events, no network.
final class OpenAIResponsesTests: XCTestCase {

    private func json(_ s: String) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: Data(s.utf8))) as? [String: Any] ?? [:]
    }

    /// One tool round as the stream sends it: a reasoning item, two parallel calls, then completed.
    private let toolRoundEvents = [
        #"{"type":"response.created","response":{"id":"resp_1","status":"in_progress"},"sequence_number":0}"#,
        #"{"type":"response.output_item.done","output_index":0,"item":{"id":"rs_1","type":"reasoning","summary":[],"encrypted_content":"gAAAA-enc"},"sequence_number":1}"#,
        #"{"type":"response.output_item.added","output_index":1,"item":{"id":"fc_1","type":"function_call","status":"in_progress","call_id":"call_A","name":"get_readiness","arguments":""},"sequence_number":2}"#,
        #"{"type":"response.function_call_arguments.delta","item_id":"fc_1","output_index":1,"delta":"{}","sequence_number":3}"#,
        #"{"type":"response.output_item.done","output_index":1,"item":{"id":"fc_1","type":"function_call","status":"completed","call_id":"call_A","name":"get_readiness","arguments":"{}"},"sequence_number":4}"#,
        #"{"type":"response.output_item.done","output_index":2,"item":{"id":"fc_2","type":"function_call","status":"completed","call_id":"call_B","name":"get_recent_workouts","arguments":"{\"limit\": 3}"},"sequence_number":5}"#,
        #"{"type":"response.completed","response":{"id":"resp_1","status":"completed","usage":{"input_tokens":900,"input_tokens_details":{"cached_tokens":600},"output_tokens":40,"output_tokens_details":{"reasoning_tokens":20},"total_tokens":940}},"sequence_number":6}"#,
    ]

    private func fold(_ events: [String]) throws -> (OpenAIClient.ResponsesRound, String) {
        var round = OpenAIClient.ResponsesRound()
        var shown = ""
        for e in events { shown += try OpenAIClient.applyResponsesEvent(json(e), to: &round) ?? "" }
        return (round, shown)
    }

    // MARK: - Decode

    func testToolRoundDecodesCallsByCallIdAndKeepsEveryItem() throws {
        let (round, shown) = try fold(toolRoundEvents)
        XCTAssertEqual(round.finish, "completed")
        XCTAssertEqual(shown, "")
        XCTAssertEqual(round.items.count, 3, "reasoning + both calls, each from output_item.done")
        XCTAssertEqual(round.calls.map { $0.id }, ["call_A", "call_B"], "call_id, not the fc_ item id")
        XCTAssertEqual(round.calls.map { $0.name }, ["get_readiness", "get_recent_workouts"])
        XCTAssertEqual(round.calls[1].arguments, "{\"limit\": 3}")
    }

    func testUsageSplitsCachedTokensOut() throws {
        let usage = try fold(toolRoundEvents).0.usage
        XCTAssertEqual(usage?.inputTokens, 300)
        XCTAssertEqual(usage?.cacheReadTokens, 600)
        XCTAssertEqual(usage?.outputTokens, 40)
    }

    func testTextDeltasAreShownAndCollected() throws {
        let (round, shown) = try fold([
            #"{"type":"response.output_text.delta","item_id":"msg_1","output_index":0,"content_index":0,"delta":"You're at "}"#,
            #"{"type":"response.output_text.delta","item_id":"msg_1","output_index":0,"content_index":0,"delta":"72 today."}"#,
            #"{"type":"response.output_item.done","output_index":0,"item":{"id":"msg_1","type":"message","role":"assistant","status":"completed","content":[{"type":"output_text","text":"You're at 72 today.","annotations":[]}]}}"#,
            #"{"type":"response.completed","response":{"status":"completed"}}"#,
        ])
        XCTAssertEqual(shown, "You're at 72 today.")
        XCTAssertEqual(round.text, shown)
        XCTAssertTrue(round.calls.isEmpty)
    }

    func testIncompleteCarriesItsReason() throws {
        let (round, _) = try fold([
            #"{"type":"response.incomplete","response":{"status":"incomplete","incomplete_details":{"reason":"max_output_tokens"}}}"#,
        ])
        XCTAssertEqual(round.finish, "max_output_tokens")
    }

    func testNoTerminatorLeavesTheRoundUnfinished() throws {
        let (round, _) = try fold(Array(toolRoundEvents.dropLast()))
        XCTAssertNil(round.finish, "the loop throws 'cut off' on this")
    }

    func testFailedAndErrorEventsThrowTheProviderMessage() {
        var round = OpenAIClient.ResponsesRound()
        XCTAssertThrowsError(try OpenAIClient.applyResponsesEvent(json(
            #"{"type":"response.failed","response":{"status":"failed","error":{"code":"server_error","message":"The model failed to generate a response."}}}"#
        ), to: &round)) { error in
            XCTAssertEqual(error as? AICoachError,
                           .emptyReply("The provider returned an error: The model failed to generate a response."))
        }
        XCTAssertThrowsError(try OpenAIClient.applyResponsesEvent(json(
            #"{"type":"error","code":"ERR_SOMETHING","message":"Something went wrong","param":null}"#
        ), to: &round)) { error in
            XCTAssertEqual(error as? AICoachError, .emptyReply("The provider returned an error: Something went wrong"))
        }
    }

    // MARK: - Encode

    func testNextRequestReplaysTheRoundAndAnswersEachCall() throws {
        let round = try fold(toolRoundEvents).0
        // What the loop sends next: history, every output item verbatim, one output per call_id.
        var input: [[String: Any]] = [["role": "user", "content": "How am I doing?"]]
        input += round.items
        input += round.calls.map { ["type": "function_call_output", "call_id": $0.id, "output": "ok"] }
        let body = OpenAIClient.responsesBody(model: "gpt-6.1-sol", systemPrompt: "You are Svea.", input: input,
                                              tools: [.readiness], closing: false, temperature: true)
        let sent = json(String(decoding: try JSONSerialization.data(withJSONObject: body), as: UTF8.self))

        XCTAssertEqual(sent["store"] as? Bool, false, "health data: never stored at OpenAI")
        XCTAssertEqual(sent["stream"] as? Bool, true)
        XCTAssertEqual(sent["instructions"] as? String, "You are Svea.")
        XCTAssertEqual(sent["max_output_tokens"] as? Int, CoachOutputBudget.maxTokens)
        XCTAssertEqual(sent["temperature"] as? Double, 0.6)
        XCTAssertNil(sent["messages"]); XCTAssertNil(sent["max_tokens"]); XCTAssertNil(sent["tool_choice"])
        XCTAssertNil(sent["reasoning_effort"]); XCTAssertNil(sent["stream_options"])

        let items = sent["input"] as? [[String: Any]] ?? []
        XCTAssertEqual(items.map { $0["type"] as? String ?? "message" },
                       ["message", "reasoning", "function_call", "function_call", "function_call_output",
                        "function_call_output"])
        XCTAssertEqual(items[1]["encrypted_content"] as? String, "gAAAA-enc", "reasoning goes back intact")
        XCTAssertEqual(items[4]["call_id"] as? String, "call_A")
        XCTAssertEqual(items[5]["call_id"] as? String, "call_B")

        let tool = (sent["tools"] as? [[String: Any]])?.first
        XCTAssertEqual(tool?["type"] as? String, "function")
        XCTAssertEqual(tool?["name"] as? String, CoachTool.readiness.rawValue)
        XCTAssertEqual(tool?["strict"] as? Bool, false, "our schemas are not written for strict mode")
        XCTAssertNotNil(tool?["parameters"])
        XCTAssertNil(tool?["function"], "Responses tools are flat, not chat's {function: {...}}")
    }

    func testClosingRoundForbidsToolsAndRetryDropsTemperature() {
        let body = OpenAIClient.responsesBody(model: "m", systemPrompt: "s", input: [], tools: [.readiness],
                                              closing: true, temperature: false)
        XCTAssertEqual(body["tool_choice"] as? String, "none")
        XCTAssertNil(body["temperature"])
        let noTools = OpenAIClient.responsesBody(model: "m", systemPrompt: "s", input: [], tools: [],
                                                 closing: true, temperature: true)
        XCTAssertNil(noTools["tools"]); XCTAssertNil(noTools["tool_choice"])
    }

    // MARK: - Who uses which endpoint

    func testOpenAIUsesResponsesAndTheOthersStayOnChatCompletions() {
        XCTAssertEqual(OpenAIClient.responsesEndpoint.absoluteString, "https://api.openai.com/v1/responses")
        XCTAssertTrue(AIProvider.openAI.client is ToolCallingClient)
        XCTAssertTrue(AIProvider.openAI.client is StreamingToolClient)
        XCTAssertFalse(AIProvider.openAI.client is OpenAICompatibleStreamingClient)

        let routerStream = AIProvider.openRouter.client as? OpenAICompatibleStreamingClient
        let customStream = AIProvider.custom.client as? OpenAICompatibleStreamingClient
        XCTAssertTrue(AIProvider.openRouter.client is ToolCallingClient)
        XCTAssertEqual(routerStream?.streamChatEndpoint.absoluteString, "https://openrouter.ai/api/v1/chat/completions")
        XCTAssertEqual(customStream?.streamChatEndpoint.path.hasSuffix("/chat/completions"), true)
        XCTAssertEqual(AIProvider.openAI.endpoint.absoluteString, "https://api.openai.com/v1/chat/completions",
                       "plain send (food photos, recall) sends no tools and stays on chat/completions")
    }
}
