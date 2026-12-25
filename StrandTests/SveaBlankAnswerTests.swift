import XCTest
@testable import NOOP_Staging

/// A turn never ends without something to read. Hand-built replies in each provider's wire format cover the
/// ways one can: silence after a tool result, an output limit spent on thinking, a refusal, a cut stream.
@MainActor
final class SveaBlankAnswerTests: XCTestCase {

    /// Serves canned replies in order and keeps the request bodies.
    final class Wire: URLProtocol {
        nonisolated(unsafe) static var replies: [(status: Int, body: String)] = []
        nonisolated(unsafe) static var sent: [[String: Any]] = []

        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func stopLoading() {}
        override func startLoading() {
            var data = request.httpBody ?? Data()
            if let stream = request.httpBodyStream {
                stream.open()
                var buffer = [UInt8](repeating: 0, count: 65_536)
                while case let n = stream.read(&buffer, maxLength: buffer.count), n > 0 { data.append(buffer, count: n) }
                stream.close()
            }
            Self.sent.append((try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:])
            let reply = Self.replies.isEmpty ? (status: 500, body: "") : Self.replies.removeFirst()
            let head = HTTPURLResponse(url: request.url!, statusCode: reply.status, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: head, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(reply.body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    private var shown = ""
    private var ran: [String] = []

    /// One question to `client`, answered by `replies` in order (each a list of SSE payloads).
    private func ask(_ client: Any, _ replies: [[String]]) async throws -> CoachToolReply {
        try await ask(client, raw: replies.map { (200, $0.map { "data: \($0)\n\n" }.joined()) })
    }

    private func ask(_ client: Any, raw: [(status: Int, body: String)]) async throws -> CoachToolReply {
        Wire.replies = raw
        Wire.sent = []
        shown = ""
        ran = []
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [Wire.self]
        let client = try XCTUnwrap(client as? StreamingToolClient)
        return try await client.streamWithTools(
            key: "k", model: "m", systemPrompt: "You are Svea.", messages: [(.user, "How was my HRV this week?")],
            tools: [.readiness],
            runTool: { name, _ in self.ran.append(name); return "HRV 61 ms" },
            onDelta: { self.shown += $0 }, session: URLSession(configuration: config))
    }

    private func messages(_ request: Int) -> [[String: Any]] { Wire.sent[request]["messages"] as? [[String: Any]] ?? [] }

    // MARK: - Anthropic

    private let claude = AnthropicClient()

    private func claudeText(_ text: String, stop: String = "end_turn") -> [String] {
        [#"{"type":"message_start","message":{"usage":{"input_tokens":10}}}"#,
         #"{"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}"#,
         #"{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"\#(text)"}}"#,
         #"{"type":"content_block_stop","index":0}"#] + claudeEnd(stop)
    }
    private func claudeEnd(_ stop: String) -> [String] {
        [#"{"type":"message_delta","delta":{"stop_reason":"\#(stop)"},"usage":{"output_tokens":5}}"#,
         #"{"type":"message_stop"}"#]
    }
    /// Thinking (text left out by the API, signature kept), an optional opening line, then a tool call.
    private func claudeTool(opening: String = "") -> [String] {
        [#"{"type":"content_block_start","index":0,"content_block":{"type":"thinking","thinking":"","signature":""}}"#,
         #"{"type":"content_block_delta","index":0,"delta":{"type":"signature_delta","signature":"sig-1"}}"#,
         #"{"type":"content_block_stop","index":0}"#,
         #"{"type":"content_block_start","index":1,"content_block":{"type":"redacted_thinking","data":"enc"}}"#,
         #"{"type":"content_block_start","index":2,"content_block":{"type":"text","text":""}}"#,
         #"{"type":"content_block_delta","index":2,"delta":{"type":"text_delta","text":"\#(opening)"}}"#,
         #"{"type":"content_block_start","index":3,"content_block":{"type":"tool_use","id":"t1","name":"get_readiness","input":{}}}"#,
         #"{"type":"content_block_delta","index":3,"delta":{"type":"input_json_delta","partial_json":"{\"days\":"}}"#,
         #"{"type":"content_block_delta","index":3,"delta":{"type":"input_json_delta","partial_json":"7}"}}"#,
         #"{"type":"content_block_stop","index":3}"#] + claudeEnd("tool_use")
    }

    func testClaudeThinkingGoesBackUnchangedWithTheToolResult() async throws {
        let reply = try await ask(claude, [claudeTool(), claudeText("61 ms, steady.")])

        XCTAssertEqual(reply.text, "61 ms, steady.")
        XCTAssertEqual(reply.ending, .complete)
        XCTAssertEqual(Wire.sent.count, 2, "no closing call when the model answers")
        let turn = messages(1)[1]["content"] as? [[String: Any]] ?? []
        XCTAssertEqual(turn.map { $0["type"] as? String }, ["thinking", "redacted_thinking", "tool_use"])
        XCTAssertEqual(turn[0]["thinking"] as? String, "")
        XCTAssertEqual(turn[0]["signature"] as? String, "sig-1")
        XCTAssertEqual(turn[1]["data"] as? String, "enc")
        XCTAssertEqual((turn[2]["input"] as? [String: Any])?["days"] as? Int, 7)
    }

    func testClaudeSilentAfterAToolIsAskedOnceMoreInTheSameConversation() async throws {
        let reply = try await ask(claude, [claudeTool(), claudeEnd("end_turn"), claudeText("61 ms, steady.")])

        XCTAssertEqual(reply.text, "61 ms, steady.")
        XCTAssertEqual(shown, "61 ms, steady.", "the second try streams too")
        XCTAssertEqual(reply.ending, .complete)
        XCTAssertEqual(ran, ["get_readiness"], "no tool runs twice")
        let last = Wire.sent[2]
        XCTAssertEqual((last["tool_choice"] as? [String: Any])?["type"] as? String, "none")
        XCTAssertNotNil(last["tools"], "thinking blocks are bound to the tools they were written with")
        XCTAssertEqual(messages(2).count, 4)
        XCTAssertEqual(messages(2)[3]["content"] as? String, CoachToolLoop.answerAfterBlank)
    }

    /// Every round marks its newest turn, and the turns before it read as they did when they were written.
    func testClaudeReadsTheQuestionBackFromTheCache() async throws {
        _ = try await ask(claude, [claudeTool(), claudeText("61 ms.")])
        func blocks(_ request: Int, _ turn: Int) -> [[String: Any]] { messages(request)[turn]["content"] as? [[String: Any]] ?? [] }
        XCTAssertNotNil(blocks(0, 0).last?["cache_control"])
        XCTAssertNil(blocks(1, 0).last?["cache_control"], "one moving mark, so never more than the four allowed")
        XCTAssertEqual(blocks(1, 0).last?["text"] as? String, blocks(0, 0).last?["text"] as? String)
        XCTAssertNotNil(blocks(1, 2).last?["cache_control"])
        XCTAssertTrue(blocks(1, 1).allSatisfy { $0["cache_control"] == nil }, "her own blocks go back untouched")
    }

    func testOnlyClaudeModelsAreMarkedOnOpenRouter() {
        let wire: [[String: Any]] = [["role": "system", "content": "S"], ["role": "user", "content": "Q"],
                                     ["role": "tool", "tool_call_id": "c1", "content": "R"]]
        let marked = OpenRouterClient.cacheableWire(wire, model: "anthropic/claude-sonnet-5.5")
        for i in 0...1 {
            XCTAssertNotNil((marked[i]["content"] as? [[String: Any]])?.first?["cache_control"])
        }
        XCTAssertEqual(marked[2]["content"] as? String, "R")
        XCTAssertEqual(OpenRouterClient.cacheableWire(wire, model: "openai/gpt-5.6")[0]["content"] as? String, "S")
    }

    func testClaudeSilentTwiceEndsAsEmpty() async throws {
        let reply = try await ask(claude, [claudeTool(), claudeEnd("end_turn"), claudeEnd("end_turn")])
        XCTAssertEqual(reply.ending, .empty)
        XCTAssertEqual(Wire.sent.count, 3, "one retry, never a loop")
    }

    func testAFollowUpLineAloneIsNoAnswer() async throws {
        let reply = try await ask(claude, [claudeTool(), claudeText("FOLLOW-UPS: Why? | How?"), claudeText("61 ms.")])
        XCTAssertEqual(CoachFollowUps.split(reply.text).body, "61 ms.")
    }

    func testAnOpeningLineAloneIsNoAnswer() async throws {
        let reply = try await ask(claude, [claudeTool(opening: "Let me look at your week."), claudeEnd("end_turn"),
                                           claudeText("61 ms.")])
        XCTAssertEqual(reply.text, "Let me look at your week.\n\n61 ms.")
    }

    func testAnAnswerWrittenBesideAToolCallIsNotAskedAgain() async throws {
        let answer = String(repeating: "Your week was steady. ", count: 10)
        let reply = try await ask(claude, [claudeTool(opening: answer), claudeEnd("end_turn")])
        XCTAssertEqual(reply.text, answer)
        XCTAssertEqual(Wire.sent.count, 2)
    }

    func testClaudeRefusalIsNotRetriedAndKeepsNoText() async throws {
        let reply = try await ask(claude, [claudeText("I can", stop: "refusal")])
        XCTAssertEqual(reply.ending, .refused)
        XCTAssertEqual(reply.text, "")
        XCTAssertEqual(Wire.sent.count, 1)
    }

    func testThinkingUpTheWholeLimitAsksTheSameAgainWithALargerOne() async throws {
        let thinking = Array(claudeTool().prefix(3)) + claudeEnd("max_tokens")
        let reply = try await ask(claude, [claudeTool(), thinking, claudeText("61 ms.")])

        XCTAssertEqual(reply.text, "61 ms.")
        XCTAssertEqual(Wire.sent[1]["max_tokens"] as? Int, CoachOutputBudget.maxTokens)
        XCTAssertEqual(Wire.sent[2]["max_tokens"] as? Int, CoachOutputBudget.retryMaxTokens)
        XCTAssertEqual(messages(2).count, messages(1).count, "the same request")
        XCTAssertNil(Wire.sent[2]["tool_choice"], "it had not finished asking for data")
    }

    func testAModelThatRefusesTheLargerLimitStillEndsInASentence() async throws {
        let ok = claudeEnd("max_tokens").map { "data: \($0)\n\n" }.joined()
        let reply = try await ask(claude, raw: [(200, ok), (400, #"{"error":{"message":"max_tokens: too large"}}"#)])
        XCTAssertEqual(reply.ending, .truncated)
        XCTAssertEqual(reply.text, "")
    }

    func testClaudeCutAtTheLimitKeepsItsTextAndSaysSo() async throws {
        let reply = try await ask(claude, [claudeText("Your week was", stop: "max_tokens")])
        XCTAssertEqual(reply.text, "Your week was")
        XCTAssertEqual(reply.ending, .truncated)
    }

    func testClaudeStillAskingForToolsAtTheCapMustAnswer() async throws {
        let reply = try await ask(claude, Array(repeating: claudeTool(), count: 5) + [claudeText("61 ms.")])
        XCTAssertEqual(reply.text, "61 ms.")
        XCTAssertEqual(messages(5).last?["content"] as? String, CoachToolLoop.answerNow)
    }

    func testClaudeErrorAndCutStreamThrow() async {
        await assertThrows(claude, [[#"{"type":"error","error":{"type":"overloaded_error","message":"Overloaded"}}"#]],
                           .emptyReply("The provider returned an error: Overloaded"))
        do {
            _ = try await ask(claude, [Array(claudeText("Your week").dropLast())])
            XCTFail("a cut stream must not pass as an answer")
        } catch let AICoachError.network(detail) {
            XCTAssertTrue(detail.contains("cut off"))
        } catch { XCTFail("\(error)") }
    }

    private func assertThrows(_ client: Any, _ replies: [[String]], _ expected: AICoachError) async {
        do {
            _ = try await ask(client, replies)
            XCTFail("expected \(expected)")
        } catch { XCTAssertEqual(error as? AICoachError, expected) }
    }

    // MARK: - OpenAI

    private let openAI = OpenAIClient()
    private let openAITool = [
        #"{"type":"response.output_item.done","item":{"id":"rs_1","type":"reasoning","summary":[],"encrypted_content":"enc"}}"#,
        #"{"type":"response.output_item.done","item":{"type":"function_call","call_id":"c1","name":"get_readiness","arguments":"{}"}}"#,
        #"{"type":"response.completed","response":{"status":"completed"}}"#]
    private func openAIText(_ text: String, event: String = "response.output_text.delta") -> [String] {
        [#"{"type":"\#(event)","delta":"\#(text)"}"#, #"{"type":"response.completed","response":{"status":"completed"}}"#]
    }
    private func openAIIncomplete(_ reason: String) -> [String] {
        [#"{"type":"response.incomplete","response":{"status":"incomplete","incomplete_details":{"reason":"\#(reason)"}}}"#]
    }

    func testOpenAI() async throws {
        let silent = [#"{"type":"response.completed","response":{"status":"completed"}}"#]
        var reply = try await ask(openAI, [openAITool, silent, openAIText("61 ms.")])
        XCTAssertEqual(reply.text, "61 ms.")
        XCTAssertEqual(Wire.sent[2]["tool_choice"] as? String, "none")
        XCTAssertEqual((Wire.sent[2]["input"] as? [[String: Any]])?.last?["content"] as? String, CoachToolLoop.answerAfterBlank)
        XCTAssertEqual((Wire.sent[1]["input"] as? [[String: Any]])?[1]["encrypted_content"] as? String, "enc")

        reply = try await ask(openAI, [openAIIncomplete("max_output_tokens"), openAIText("61 ms.")])
        XCTAssertEqual(reply.text, "61 ms.")
        XCTAssertEqual(Wire.sent[1]["max_output_tokens"] as? Int, CoachOutputBudget.retryMaxTokens)

        reply = try await ask(openAI, [openAIIncomplete("max_output_tokens"), openAIIncomplete("max_output_tokens")])
        XCTAssertEqual(reply.ending, .truncated)

        reply = try await ask(openAI, [openAIIncomplete("content_filter")])
        XCTAssertEqual(reply.ending, .refused)
        XCTAssertEqual(Wire.sent.count, 1)

        reply = try await ask(openAI, [openAIText("I can't help with that.", event: "response.refusal.delta")])
        XCTAssertEqual(reply.text, "I can't help with that.", "the model's own words are the answer")
        XCTAssertEqual(reply.ending, .complete)
    }

    // MARK: - OpenRouter and Custom

    private let router = OpenRouterClient()
    private func routerChunk(_ delta: String, finish: String? = nil) -> String {
        #"{"choices":[{"delta":\#(delta),"finish_reason":\#(finish.map { "\"\($0)\"" } ?? "null")}]}"#
    }

    func testOpenRouter() async throws {
        let tool = [
            routerChunk(#"{"reasoning":"Let ","reasoning_details":[{"type":"reasoning.text","text":"Let ","index":0}]}"#),
            routerChunk(#"{"reasoning":"me","reasoning_details":[{"type":"reasoning.text","text":"me","index":0}]}"#),
            routerChunk(#"{"reasoning_details":[{"type":"reasoning.text","signature":"sig-1","index":0}]}"#),
            routerChunk(#"{"tool_calls":[{"index":0,"id":"c1","function":{"name":"get_readiness","arguments":"{}"}}]}"#, finish: "tool_calls"),
            "[DONE]"]
        let silent = [routerChunk("{}", finish: "stop"), "[DONE]"]
        let answer = [routerChunk(#"{"content":"61 ms."}"#, finish: "stop"), "[DONE]"]

        var reply = try await ask(router, [tool, silent, answer])
        XCTAssertEqual(reply.text, "61 ms.")
        XCTAssertEqual(ran, ["get_readiness"])
        let echoed = (messages(1)[2]["reasoning_details"] as? [[String: Any]]) ?? []
        XCTAssertEqual(echoed.count, 1, "the pieces go back as the one block the model wrote")
        XCTAssertEqual(echoed.first?["text"] as? String, "Let me")
        XCTAssertEqual(echoed.first?["signature"] as? String, "sig-1")
        let closing = messages(2).last?["content"] as? String ?? ""
        XCTAssertTrue(closing.contains("HRV 61 ms") && closing.contains(CoachToolLoop.answerAfterBlank))

        reply = try await ask(router, [[routerChunk(#"{"reasoning":"hm"}"#, finish: "length"), "[DONE]"], answer])
        XCTAssertEqual(reply.text, "61 ms.")
        XCTAssertEqual(Wire.sent[1]["max_tokens"] as? Int, CoachOutputBudget.retryMaxTokens)

        reply = try await ask(router, [[routerChunk(#"{"content":"I"}"#, finish: "content_filter"), "[DONE]"]])
        XCTAssertEqual(reply.ending, .refused)

        reply = try await ask(router, [[routerChunk(#"{"refusal":"I can't help with that."}"#, finish: "stop"), "[DONE]"]])
        XCTAssertEqual(reply.text, "I can't help with that.")

        await assertThrows(router, [[routerChunk(#"{"content":"You"}"#),
                                     #"{"error":{"code":502,"message":"Provider disconnected"},"choices":[{"delta":{"content":""},"finish_reason":"error"}]}"#]],
                           .emptyReply("The provider returned an error: Provider disconnected"))
    }

    // MARK: - Gemini

    private let gemini = GeminiClient()
    private func geminiChunk(_ part: String, finish: String? = "STOP") -> String {
        #"{"candidates":[{"content":{"parts":[\#(part)]}\#(finish.map { ",\"finishReason\":\"\($0)\"" } ?? "")}]}"#
    }

    func testGemini() async throws {
        let tool = [geminiChunk(#"{"functionCall":{"name":"get_readiness","args":{}},"thoughtSignature":"sig-1"}"#)]
        let answer = [geminiChunk(#"{"text":"61 ms."}"#)]

        var reply = try await ask(gemini, [tool, [geminiChunk(#"{"text":""}"#)], answer])
        XCTAssertEqual(reply.text, "61 ms.")
        let contents = Wire.sent[2]["contents"] as? [[String: Any]] ?? []
        let closing = (contents.last?["parts"] as? [[String: Any]])?.first?["text"] as? String ?? ""
        XCTAssertTrue(closing.contains("HRV 61 ms") && closing.contains(CoachToolLoop.answerAfterBlank))

        reply = try await ask(gemini, [[geminiChunk(#"{"text":""}"#, finish: "MALFORMED_FUNCTION_CALL")], answer])
        XCTAssertEqual(reply.text, "61 ms.")

        reply = try await ask(gemini, [[geminiChunk(#"{"text":"hm","thought":true}"#, finish: "MAX_TOKENS")], answer])
        XCTAssertEqual(reply.text, "61 ms.", "scratch work is never shown")
        XCTAssertEqual((Wire.sent[1]["generationConfig"] as? [String: Any])?["maxOutputTokens"] as? Int,
                       CoachOutputBudget.retryMaxTokens)

        reply = try await ask(gemini, [[geminiChunk(#"{"text":"You"}"#, finish: "SAFETY")]])
        XCTAssertEqual(reply.ending, .refused)
        reply = try await ask(gemini, [[#"{"promptFeedback":{"blockReason":"SAFETY"}}"#]])
        XCTAssertEqual(reply.ending, .refused)
        XCTAssertEqual(Wire.sent.count, 1)

        reply = try await ask(gemini, [[geminiChunk(#"{"text":"Your week"}"#, finish: nil)]])
        XCTAssertEqual(reply.ending, .truncated, "no finish reason: the stream was cut")
    }
}
