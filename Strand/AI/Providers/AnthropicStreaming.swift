import Foundation

/// Svea's chat turns over Anthropic's Messages API (SSE). Kept separate from `AnthropicClient`'s base file so
/// it merges cleanly against upstream. Each round opens a streamed request; text deltas are forwarded the
/// instant they arrive, while every other block is reassembled so it can go back unchanged with the tool
/// results. `CoachToolLoop` runs the rounds; this file is the wire format.
extension AnthropicClient: ToolCallingClient, StreamingToolClient {

    func sendWithTools(
        key: String,
        model: String,
        systemPrompt: String,
        messages: [(role: ChatMessage.Role, content: String)],
        tools: [CoachTool],
        runTool: (String, [String: Any]) async -> String,
        session: URLSession
    ) async throws -> CoachToolReply {
        do {
            return try await rounds(key: key, model: model, systemPrompt: systemPrompt, messages: messages,
                                    tools: tools, runTool: runTool, streaming: false, onDelta: { _ in },
                                    session: session)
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
        try await rounds(key: key, model: model, systemPrompt: systemPrompt, messages: messages, tools: tools,
                         runTool: runTool, streaming: true, onDelta: onDelta, session: session)
    }

    private func rounds(
        key: String, model: String, systemPrompt: String,
        messages: [(role: ChatMessage.Role, content: String)], tools: [CoachTool],
        runTool: (String, [String: Any]) async -> String,
        streaming: Bool, onDelta: @MainActor (String) -> Void, session: URLSession
    ) async throws -> CoachToolReply {
        let toolSpecs = tools.map { $0.anthropicSpec }
        await Self.beginUsageTurn()
        return try await CoachToolLoop.run(
            wire: messages.map { ["role": $0.role.rawValue, "content": $0.content] },
            streaming: streaming, runTool: runTool, onDelta: onDelta,
            send: { wire, closing, maxTokens, onText in
                var req = URLRequest(url: AIProvider.anthropic.endpoint)
                req.httpMethod = "POST"
                req.setValue(key, forHTTPHeaderField: "x-api-key")
                req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
                req.setValue("application/json", forHTTPHeaderField: "content-type")
                req.httpBody = try coachRequestBody(Self.requestBody(
                    model: model, systemPrompt: systemPrompt, wire: wire, toolSpecs: toolSpecs,
                    closing: closing, maxTokens: maxTokens))
                let fold = try await streamRound(req: req, session: session, onDelta: onText)
                await Self.recordUsage(fold.usage)
                return fold.round
            },
            results: { answers in
                [["role": "user", "content": answers.map {
                    ["type": "tool_result", "tool_use_id": $0.call.id, "content": $0.output]
                }]]
            })
    }

    /// One request. The closing round keeps the same system, tools and turns and only forbids tool calls:
    /// the thinking blocks in `wire` are bound to all three, and the prompt cache matches them too. Its
    /// instruction rides a turn of its own, never inside the tool results.
    static func requestBody(model: String, systemPrompt: String, wire: [[String: Any]],
                            toolSpecs: [[String: Any]], closing: String?, maxTokens: Int) -> [String: Any] {
        var messages = toolSpecs.isEmpty ? wire : cacheableTurns(wire)
        if let closing { messages.append(["role": "user", "content": closing]) }
        var body: [String: Any] = [
            "model": model,
            "max_tokens": maxTokens,
            // A plain conversation must use the same system shape as the connection test and
            // ordinary `send()`.  Prompt caching only pays off (and only needs exercising) when
            // a tool loop can resend the large tools + system prefix in later rounds.
            "system": toolSpecs.isEmpty ? systemPrompt : cacheableSystem(systemPrompt),
            "messages": messages,
            "stream": true
        ]
        if !toolSpecs.isEmpty {
            body["tools"] = toolSpecs
            if closing != nil { body["tool_choice"] = ["type": "none"] }
        }
        return body
    }

    private func streamRound(req: URLRequest, session: URLSession,
                             onDelta: (String) async -> Void) async throws -> StreamFold {
        let (bytes, response) = try await session.bytes(for: req)
        guard let http = response as? HTTPURLResponse else { throw AICoachError.network("no HTTP response") }
        guard (200...299).contains(http.statusCode) else {
            switch http.statusCode {
            case 401, 403: throw AICoachError.badKey
            case 429: throw AICoachError.rateLimited(retryAfter: retryAfterSeconds(http))
            default:
                // `URLSession.bytes(for:)` gives us the response before its body.  Previously this
                // threw away Anthropic's useful JSON error (for example the exact invalid field),
                // leaving the person with only an opaque "Error 400" while the non-streaming test
                // could still be green.  Read only this rejected body; successful replies stay
                // streamed and are never buffered in memory.
                var data = Data()
                for try await byte in bytes { data.append(byte) }
                throw AICoachError.server(http.statusCode, providerErrorMessage(from: data))
            }
        }

        var fold = StreamFold()
        for try await line in bytes.lines {
            guard line.hasPrefix("data:") else { continue }   // ignore "event:" lines, blanks, pings
            let payload = line.dropFirst("data:".count).trimmingCharacters(in: .whitespaces)
            guard let obj = try? JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any]
            else { continue }
            if let text = try fold.apply(obj) { await onDelta(text) }
        }

        // The stream ended without `message_stop`: the connection was cut mid-reply. Surfacing this
        // matters because the partial text already streamed into the UI and would otherwise pass as a
        // complete (short) answer. A user-initiated Stop never reaches here — cancellation throws out
        // of the `for try await` above.
        guard fold.sawMessageStop else {
            throw AICoachError.network("The reply was cut off mid-stream — what streamed so far may be incomplete.")
        }
        return fold
    }

    /// One streamed message put back together, event by event. Pure — unit-tested.
    struct StreamFold {
        /// Content blocks by stream index, as the API sent them. A tool call's input arrives as JSON
        /// fragments, kept under "__json" until the block ends.
        private var blocks: [Int: [String: Any]] = [:]
        private(set) var stopReason: String?
        /// The only reliable end-of-stream signal. A stream that just ends without it was cut off.
        private(set) var sawMessageStop = false
        /// Input and cache counts arrive on `message_start`, output on `message_delta`.
        private(set) var usage = CoachUsageLog.Round()

        /// Fold one event in; returns the text to show, if any. Throws the provider's message on `error`,
        /// which arrives inside an HTTP 200 (an overloaded server, mostly).
        mutating func apply(_ event: [String: Any]) throws -> String? {
            switch event["type"] as? String {
            case "content_block_start":
                guard let index = event["index"] as? Int,
                      var block = event["content_block"] as? [String: Any] else { return nil }
                if block["type"] as? String == "tool_use" { block["__json"] = "" }
                blocks[index] = block
                return (block["text"] as? String).flatMap { $0.isEmpty ? nil : $0 }

            case "content_block_delta":
                guard let index = event["index"] as? Int,
                      let delta = event["delta"] as? [String: Any] else { return nil }
                switch delta["type"] as? String {
                case "text_delta":
                    guard let text = delta["text"] as? String, !text.isEmpty else { return nil }
                    append(text, to: "text", at: index)
                    return text
                case "input_json_delta": append(delta["partial_json"] as? String, to: "__json", at: index)
                // Thinking goes back with the tool results exactly as it came: without it the model has
                // lost why it asked, and often ends its turn without a word.
                case "thinking_delta": append(delta["thinking"] as? String, to: "thinking", at: index)
                case "signature_delta": append(delta["signature"] as? String, to: "signature", at: index)
                default: break
                }

            case "content_block_stop":
                if let index = event["index"] as? Int, let json = blocks[index]?["__json"] as? String {
                    blocks[index]?["__json"] = nil
                    if !json.isEmpty || blocks[index]?["input"] == nil {
                        blocks[index]?["input"] = (try? JSONSerialization.jsonObject(with: Data(json.utf8)))
                            as? [String: Any] ?? [String: Any]()
                    }
                }

            case "message_start":
                if let message = event["message"] as? [String: Any], let u = message["usage"] as? [String: Any] {
                    usage = AnthropicClient.parseUsage(u)
                }

            case "message_delta":
                if let reason = (event["delta"] as? [String: Any])?["stop_reason"] as? String { stopReason = reason }
                if let u = event["usage"] as? [String: Any] {
                    usage.outputTokens = AnthropicClient.parseUsage(u).outputTokens
                }

            case "message_stop":
                sawMessageStop = true

            case "error":
                throw emptyReplyError(event)

            default:
                break
            }
            return nil
        }

        private mutating func append(_ piece: String?, to key: String, at index: Int) {
            guard let piece else { return }
            blocks[index, default: ["type": "text"]][key] = ((blocks[index]?[key] as? String) ?? "") + piece
        }

        var round: CoachRound {
            let content = AnthropicClient.replayableContent(blocks)
            var out = CoachRound()
            out.text = content.filter { $0["type"] as? String == "text" }
                .compactMap { $0["text"] as? String }.joined(separator: "\n")
            switch stopReason {
            case "refusal": out.ending = .refused
            case "max_tokens", "model_context_window_exceeded": out.ending = .truncated
            case "tool_use":
                out.calls = content.compactMap { block in
                    guard block["type"] as? String == "tool_use", let id = block["id"] as? String,
                          let name = block["name"] as? String else { return nil }
                    return .init(id: id, name: name, input: block["input"] as? [String: Any] ?? [:])
                }
            default: break
            }
            out.echo = [["role": "assistant", "content": content]]
            out.usage = usage
            let types = blocks.keys.sorted().compactMap { blocks[$0]?["type"] as? String }.joined(separator: ",")
            out.trace = "stop=\(stopReason ?? "none") blocks=[\(types)]"
            return out
        }
    }

    /// The round's blocks in stream order, ready to send back with the tool results: the JSON accumulator
    /// stripped, and every text block that ended up empty dropped. Anthropic rejects a request holding an
    /// empty text block (400, "text content blocks must be non-empty"), and one appears whenever the model
    /// opens text and goes straight to a tool call; it failed every question that needed a tool (eval,
    /// 24 Nov 2026). A thinking block stays even when its text is empty: its signature is the content.
    static func replayableContent(_ blocks: [Int: [String: Any]]) -> [[String: Any]] {
        blocks.keys.sorted().compactMap { idx in
            guard var b = blocks[idx] else { return nil }
            b.removeValue(forKey: "__json")
            if (b["type"] as? String) == "text",
               ((b["text"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return nil }
            return b
        }
    }
}
