import Foundation

/// Svea's OpenAI chat turns go through the Responses API (`/v1/responses`), not chat/completions.
///
/// The newest OpenAI reasoning models reject function tools on chat/completions unless
/// `reasoning_effort` is "none" ("Function tools with reasoning_effort are not supported"), and their
/// default effort is not "none", so every tool turn failed with a 400. The Responses API takes tools
/// at any effort. OpenRouter and Custom stay on chat/completions (`OpenAICompatibleStreaming.swift`);
/// the plain `send` (food photos, recall) sends no tools and stays
/// there too.
///
/// `CoachToolLoop` runs the rounds for both entry points, always streamed: `streamWithTools` forwards every
/// text delta and returns all of it, `sendWithTools` returns only the last round's text.
///
/// Wire shape (developers.openai.com/api/reference/resources/responses):
/// - Tools are flat `{type: "function", name, description, parameters, strict: false}`. Responses
///   tries strict mode when `strict` is left out, which our schemas are not written for.
/// - `store: false`: Responses keeps a response for 30 days by default, and this is health data.
///   With nothing stored, every output item of a tool round (reasoning items with their
///   `encrypted_content`, function calls, text) is sent back verbatim before the
///   `function_call_output` items. The docs require the reasoning items back with the tool outputs.
/// - A stream ends with `response.completed` or `response.incomplete`, not `[DONE]`.
///   `response.failed` and `error` arrive inside an HTTP 200.
extension OpenAIClient: ToolCallingClient, StreamingToolClient {

    static let responsesEndpoint = URL(string: "https://api.openai.com/v1/responses")!

    func sendWithTools(
        key: String,
        model: String,
        systemPrompt: String,
        messages: [(role: ChatMessage.Role, content: String)],
        tools: [CoachTool],
        runTool: (String, [String: Any]) async -> String,
        session: URLSession
    ) async throws -> CoachToolReply {
        // Transport failures map like `performRequest`'s, which this non-streaming path used before.
        do {
            return try await responsesLoop(key: key, model: model, systemPrompt: systemPrompt,
                                           messages: messages, tools: tools, runTool: runTool,
                                           streaming: false, onDelta: { _ in }, session: session)
        } catch let error as AICoachError {
            throw error
        } catch {
            throw coachTransportError(error)
        }
    }

    func streamWithTools(
        key: String,
        model: String,
        systemPrompt: String,
        messages: [(role: ChatMessage.Role, content: String)],
        tools: [CoachTool],
        runTool: (String, [String: Any]) async -> String,
        onDelta: @MainActor (String) -> Void,
        session: URLSession
    ) async throws -> CoachToolReply {
        await CoachUsageLog.beginTurnFromProvider()
        return try await responsesLoop(key: key, model: model, systemPrompt: systemPrompt,
                                       messages: messages, tools: tools, runTool: runTool,
                                       streaming: true, onDelta: onDelta, session: session)
    }

    /// What one streamed round produced. `items` are the finished output items, in order.
    struct ResponsesRound {
        var text = ""
        var items: [[String: Any]] = []
        /// "completed", or the `incomplete_details.reason` ("max_output_tokens"). Nil: no terminator.
        var finish: String?
        var usage: CoachUsageLog.Round?

        var calls: [(id: String, name: String, arguments: String)] {
            items.compactMap { item in
                guard item["type"] as? String == "function_call",
                      let id = item["call_id"] as? String,
                      let name = item["name"] as? String else { return nil }
                return (id, name, item["arguments"] as? String ?? "")
            }
        }

        var round: CoachRound {
            var out = CoachRound(text: text, echo: items, usage: usage)
            switch finish {
            case "completed":
                out.calls = calls.map { .init(id: $0.id, name: $0.name,
                                              input: OpenRouterClient.decodeArguments($0.arguments)) }
            case "content_filter": out.ending = .refused
            default: out.ending = .truncated
            }
            let types = items.compactMap { $0["type"] as? String }.joined(separator: ",")
            out.trace = "stop=\(finish ?? "none") blocks=[\(types)]"
            return out
        }
    }

    private func responsesLoop(
        key: String, model: String, systemPrompt: String,
        messages: [(role: ChatMessage.Role, content: String)], tools: [CoachTool],
        runTool: (String, [String: Any]) async -> String,
        streaming: Bool, onDelta: @MainActor (String) -> Void, session: URLSession
    ) async throws -> CoachToolReply {
        // Older models take temperature 0.6; reasoning models 400 on it. Dropped at most once per
        // conversation, like the chat loop's modern-params retry.
        var temperature = true
        return try await CoachToolLoop.run(
            wire: messages.map { ["role": $0.role.rawValue, "content": $0.content] },
            streaming: streaming, runTool: runTool, onDelta: onDelta,
            send: { wire, closing, maxTokens, onText in
                // The tool outputs are already in `wire`, so a closing round keeps the gathered data in
                // front of the model and only forbids further calls.
                let input = wire + (closing.map { [["role": "user", "content": $0]] } ?? [])
                let result = try await roundWithRetry(
                    key: key, model: model, systemPrompt: systemPrompt, input: input, tools: tools,
                    closing: closing != nil, maxTokens: maxTokens, temperature: &temperature,
                    session: session, onDelta: onText)
                if streaming, let usage = result.usage { await CoachUsageLog.recordFromProvider(usage) }
                return result.round
            },
            results: { answers in
                answers.map { ["type": "function_call_output", "call_id": $0.call.id, "output": $0.output] }
            })
    }

    private func roundWithRetry(
        key: String, model: String, systemPrompt: String, input: [[String: Any]], tools: [CoachTool],
        closing: Bool, maxTokens: Int, temperature: inout Bool, session: URLSession,
        onDelta: (String) async -> Void
    ) async throws -> ResponsesRound {
        do {
            return try await streamRound(
                key: key, session: session, onDelta: onDelta,
                body: Self.responsesBody(model: model, systemPrompt: systemPrompt, input: input,
                                         tools: tools, closing: closing, maxTokens: maxTokens,
                                         temperature: temperature))
        } catch let AICoachError.server(code, detail)
                    where code == 400 && temperature && detail.lowercased().contains("temperature") {
            // A 400 comes before any token, so nothing has reached the UI yet.
            temperature = false
            return try await streamRound(
                key: key, session: session, onDelta: onDelta,
                body: Self.responsesBody(model: model, systemPrompt: systemPrompt, input: input,
                                         tools: tools, closing: closing, maxTokens: maxTokens,
                                         temperature: false))
        }
    }

    private func streamRound(
        key: String, session: URLSession, onDelta: (String) async -> Void, body: [String: Any]
    ) async throws -> ResponsesRound {
        var req = URLRequest(url: Self.responsesEndpoint)
        req.httpMethod = "POST"
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try coachRequestBody(body)

        let (bytes, response) = try await session.bytes(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw AICoachError.network("no HTTP response")
        }
        guard (200...299).contains(http.statusCode) else {
            var raw = ""
            for try await line in bytes.lines { raw += line }
            switch http.statusCode {
            case 401, 403: throw AICoachError.badKey
            case 429: throw AICoachError.rateLimited(retryAfter: retryAfterSeconds(http))
            default: throw AICoachError.server(http.statusCode, providerErrorMessage(from: Data(raw.utf8)))
            }
        }

        var round = ResponsesRound()
        for try await line in bytes.lines {
            guard let payload = OpenRouterClient.ssePayload(line),
                  let obj = try? JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any]
            else { continue }
            if let delta = try Self.applyResponsesEvent(obj, to: &round) { await onDelta(delta) }
            if round.finish != nil { break }
        }
        // No terminator: the connection was cut mid-reply, and the partial text must not pass as whole.
        guard round.finish != nil else {
            throw AICoachError.network("The reply was cut off mid-stream — what streamed so far may be "
                                       + "incomplete.")
        }
        return round
    }

    // MARK: - Pure (no network — unit-tested)

    static func responsesBody(model: String, systemPrompt: String, input: [[String: Any]],
                              tools: [CoachTool], closing: Bool,
                              maxTokens: Int = CoachOutputBudget.maxTokens, temperature: Bool) -> [String: Any] {
        var body: [String: Any] = [
            "model": model,
            "instructions": systemPrompt,
            "input": input,
            "store": false,
            "stream": true,
            "max_output_tokens": maxTokens,
        ]
        if temperature { body["temperature"] = 0.6 }
        if !tools.isEmpty {
            body["tools"] = tools.map { tool -> [String: Any] in
                ["type": "function", "name": tool.rawValue, "description": tool.description,
                 "parameters": tool.inputSchema, "strict": false]
            }
            if closing { body["tool_choice"] = "none" }
        }
        return body
    }

    /// Fold one stream event into `round`; returns the text delta to show, if any. Throws the
    /// provider's message on `response.failed` and `error`.
    static func applyResponsesEvent(_ event: [String: Any], to round: inout ResponsesRound) throws -> String? {
        let response = event["response"] as? [String: Any] ?? [:]
        switch event["type"] as? String {
        // A refusal is the model's own sentence saying so, in the person's language: it is the answer.
        case "response.output_text.delta", "response.refusal.delta":
            guard let delta = event["delta"] as? String, !delta.isEmpty else { return nil }
            round.text += delta
            return delta
        case "response.output_item.done":
            if let item = event["item"] as? [String: Any] { round.items.append(item) }
        case "response.completed":
            round.finish = "completed"
            round.usage = (response["usage"] as? [String: Any]).map(responsesUsage)
        case "response.incomplete":
            round.finish = ((response["incomplete_details"] as? [String: Any])?["reason"] as? String)
                ?? "incomplete"
            round.usage = (response["usage"] as? [String: Any]).map(responsesUsage)
        case "response.failed":
            throw emptyReplyError(response)
        case "error":
            throw emptyReplyError(["error": event])
        default:
            break
        }
        return nil
    }

    /// `input_tokens` includes the cached part; split it out to match `parseOpenAIUsage`.
    static func responsesUsage(_ usage: [String: Any]) -> CoachUsageLog.Round {
        let input = usage["input_tokens"] as? Int ?? 0
        let cached = ((usage["input_tokens_details"] as? [String: Any])?["cached_tokens"] as? Int) ?? 0
        return CoachUsageLog.Round(inputTokens: max(0, input - cached), cacheReadTokens: cached,
                                   cacheWriteTokens: 0, outputTokens: usage["output_tokens"] as? Int ?? 0)
    }
}
