import Foundation

/// Token-by-token streaming for the chat-completions providers — OpenRouter and Custom. OpenAI streams
/// through the Responses API instead (`OpenAIResponses.swift`).
///
/// Until now only Anthropic conformed to `StreamingToolClient`, so everyone else waited on a spinner for
/// the whole reply. That is worst exactly where it hurts most: `Custom` points at a local server
/// (Ollama, LM Studio, llama.cpp) generating at a handful of tokens a second, where a full answer can
/// take minutes and, without streaming, shows nothing at all until it is finished. The engine already
/// casts generically (`provider.client as? StreamingToolClient`), so conforming here is all that's
/// needed — no engine change.
///
/// Why only OpenRouter is also a `ToolCallingClient`:
/// **Custom streams but deliberately does not get tools.** That exclusion is a real decision, not an
/// oversight — tool support on a local server depends on both the server and the model, and many local
/// models fail silently or emit malformed JSON instead of a clean error. Streaming carries no such risk:
/// a server that ignores `stream: true` simply returns one chunk.
///
/// `CoachToolLoop` runs the rounds; this file is the wire format.
///
/// A tool call reassembled from its streamed fragments. `arguments` arrives as a JSON *string* split
/// across chunks, so it is accumulated as text and decoded only once the round ends. File scope rather
/// than nested in the protocol extension below — Swift doesn't allow types nested there.
struct StreamedToolCall: Equatable {
    var id: String
    var name: String
    var arguments: String
}

/// The outcome of one streamed round: the text that accumulated (already forwarded delta by delta), any
/// tool calls the model requested, and why the round ended.
struct StreamedRound {
    var text: String = ""
    var toolCalls: [StreamedToolCall] = []
    var finishReason: String?
    /// Whether the model emitted REASONING tokens this round (OpenRouter's `delta.reasoning`, some
    /// gateways' `delta.reasoning_content`). Not the reasoning text — that is deliberately never shown as
    /// the answer — only that thinking happened, which is what makes an empty reply explicable.
    var sawReasoning = false
    /// OpenRouter's reasoning blocks, to go back unchanged with the tool results. Without them a model that
    /// thinks has lost why it asked for the tool.
    var reasoningDetails: [[String: Any]] = []
    /// Token counts, when the provider sent a usage chunk.
    var usage: CoachUsageLog.Round?
}

protocol OpenAICompatibleStreamingClient: StreamingToolClient {
    var streamChatEndpoint: URL { get }
    func authorizeStreamRequest(_ req: inout URLRequest, key: String)
    /// Runs before any egress. Custom uses it for the #321 cleartext-base-URL guard; the fixed-URL
    /// providers have nothing to check.
    func preflightStream() throws
    /// Appended when the server reports it stopped at a length limit, so a cutoff is never silent.
    /// Custom supplies the Ollama-vs-gateway advice its non-streaming path already gives; nil elsewhere.
    func lengthCutoffNote() -> String?
    /// The output limit after a reply that spent the first one thinking.
    var retryMaxTokens: Int { get }
}

extension OpenAICompatibleStreamingClient {
    func preflightStream() throws {}
    func lengthCutoffNote() -> String? { nil }
    var retryMaxTokens: Int { CoachOutputBudget.retryMaxTokens }
}

extension OpenRouterClient: OpenAICompatibleStreamingClient {
    var streamChatEndpoint: URL { AIProvider.openRouter.endpoint }
    func authorizeStreamRequest(_ req: inout URLRequest, key: String) {
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
    }
}

/// OpenRouter takes tools. Custom deliberately does not (see the top of this file).
extension OpenRouterClient: ToolCallingClient {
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
            return try await toolRounds(key: key, model: model, systemPrompt: systemPrompt, messages: messages,
                                        tools: tools, runTool: runTool, streaming: false, onDelta: { _ in },
                                        session: session)
        } catch let error as AICoachError {
            throw error
        } catch {
            throw coachTransportError(error)
        }
    }
}

extension CustomClient: OpenAICompatibleStreamingClient {
    var streamChatEndpoint: URL { AIProvider.custom.endpoint }
    /// A local server usually needs no key, so the header is sent only when one is set — same rule as
    /// `CustomClient.chat`.
    func authorizeStreamRequest(_ req: inout URLRequest, key: String) {
        if !key.isEmpty { req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
    }
    func preflightStream() throws { try AIProvider.guardCustomBaseURL() }
    func lengthCutoffNote() -> String? {
        CustomClient.truncationNote(isLocalServer: CustomClient.isLocalCustomServer)
    }
    /// A local server's context window is often smaller than the larger limit.
    var retryMaxTokens: Int { CoachOutputBudget.maxTokens }
}

extension OpenAICompatibleStreamingClient {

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
        return try await toolRounds(key: key, model: model, systemPrompt: systemPrompt, messages: messages,
                                    tools: tools, runTool: runTool, streaming: true, onDelta: onDelta,
                                    session: session)
    }

    func toolRounds(
        key: String, model: String, systemPrompt: String,
        messages: [(role: ChatMessage.Role, content: String)], tools: [CoachTool],
        runTool: (String, [String: Any]) async -> String,
        streaming: Bool, onDelta: @MainActor (String) -> Void, session: URLSession
    ) async throws -> CoachToolReply {
        try preflightStream()
        let toolSpecs = tools.map { $0.openAIFunctionSpec }
        // Decided at most once per conversation: if round 1 needs the modern param shape, so will every
        // later round (same model, same server).
        var modernParams = false
        return try await CoachToolLoop.run(
            wire: [["role": "system", "content": systemPrompt]]
                + messages.map { ["role": $0.role.rawValue, "content": $0.content] },
            streaming: streaming, cutoffNote: lengthCutoffNote(), retryMaxTokens: retryMaxTokens,
            runTool: runTool, onDelta: onDelta,
            send: { wire, closing, maxTokens, onText in
                // A closing round goes without tools, the gathered data folded into its last turn: not every
                // model behind a gateway honours `tool_choice`.
                let round = try await streamRound(
                    key: key, model: model,
                    wire: closing.map { Self.closingWire(from: wire, instruction: $0) } ?? wire,
                    tools: closing == nil ? toolSpecs : [], maxTokens: maxTokens,
                    modernParams: &modernParams, session: session, onDelta: onText)
                if streaming, let usage = round.usage { await CoachUsageLog.recordFromProvider(usage) }
                return Self.coachRound(round)
            },
            results: { answers in
                answers.map { ["role": "tool", "tool_call_id": $0.call.id, "content": $0.output] }
            })
    }

    // MARK: - One streamed round

    private func streamRound(
        key: String, model: String, wire: [[String: Any]], tools: [[String: Any]],
        maxTokens: Int, modernParams: inout Bool, session: URLSession,
        onDelta: (String) async -> Void
    ) async throws -> StreamedRound {
        do {
            return try await openStream(key: key, model: model, wire: wire, tools: tools,
                                        maxTokens: maxTokens, modernParams: modernParams, session: session,
                                        onDelta: onDelta)
        } catch let AICoachError.server(code, detail) where code == 400 && !modernParams {
            // The same reasoning-model param retry the non-streaming paths do. Safe to retry: a 400 is
            // rejected before any token streams, so nothing has reached the UI yet.
            let d = detail.lowercased()
            guard d.contains("max_completion_tokens") || d.contains("max_tokens")
                || d.contains("temperature") || d.contains("unsupported") else {
                throw AICoachError.server(code, detail)
            }
            modernParams = true
            return try await openStream(key: key, model: model, wire: wire, tools: tools,
                                        maxTokens: maxTokens, modernParams: true, session: session,
                                        onDelta: onDelta)
        }
    }

    private func openStream(
        key: String, model: String, wire: [[String: Any]], tools: [[String: Any]],
        maxTokens: Int, modernParams: Bool, session: URLSession,
        onDelta: (String) async -> Void
    ) async throws -> StreamedRound {
        var body: [String: Any] = ["model": model, "stream": true]
        body["messages"] = self is OpenRouterClient && !tools.isEmpty ? Self.cacheableWire(wire, model: model) : wire
        // Health data: only OpenRouter hosts that do not store or train on it.
        if self is OpenRouterClient { body["provider"] = ["data_collection": "deny"] }
        // Without this a streamed response reports no token counts at all — the usage arrives only in a
        // final extra chunk, and only when asked for. A server that doesn't know the option ignores it.
        body["stream_options"] = ["include_usage": true]
        if !tools.isEmpty { body["tools"] = tools }
        if modernParams {
            body["max_completion_tokens"] = maxTokens
        } else {
            body["temperature"] = 0.6
            body["max_tokens"] = maxTokens
        }

        var req = URLRequest(url: streamChatEndpoint)
        req.httpMethod = "POST"
        authorizeStreamRequest(&req, key: key)
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try coachRequestBody(body)

        let (bytes, response) = try await session.bytes(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw AICoachError.network("no HTTP response")
        }
        guard (200...299).contains(http.statusCode) else {
            // An error body on a streamed request still arrives as bytes; read it so a 400 carries the
            // detail the param retry above matches on, instead of an empty string it can never match.
            var raw = ""
            for try await line in bytes.lines { raw += line }
            switch http.statusCode {
            case 401, 403: throw AICoachError.badKey
            case 429: throw AICoachError.rateLimited(retryAfter: retryAfterSeconds(http))
            default: throw AICoachError.server(http.statusCode,
                                               providerErrorMessage(from: Data(raw.utf8)))
            }
        }

        var round = StreamedRound()
        var partial: [Int: StreamedToolCall] = [:]
        var sawTerminator = false

        for try await line in bytes.lines {
            guard let payload = Self.ssePayload(line) else { continue }
            if payload == "[DONE]" { sawTerminator = true; break }
            guard let data = payload.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }

            // A provider that fails after the first token says so in the stream, under an HTTP 200.
            if obj["error"] is [String: Any] { throw emptyReplyError(obj) }
            let chunk = Self.parseChunk(obj)
            if let text = chunk.text, !text.isEmpty {
                round.text += text
                await onDelta(text)
            }
            // Reasoning is tracked but NOT streamed into the answer: it is the model's scratch work, it
            // is often long, and presenting it as coaching would be misleading. The transcript stays the
            // answer; the running "Coach is thinking…" indicator already covers the wait.
            if chunk.sawReasoning { round.sawReasoning = true }
            Self.mergeReasoning(chunk.reasoningDetails, into: &round.reasoningDetails)
            for delta in chunk.toolCallDeltas {
                Self.merge(delta, into: &partial)
            }
            if let usage = chunk.usage { round.usage = usage }
            if let reason = chunk.finishReason {
                round.finishReason = reason
                sawTerminator = true
            }
        }

        // No `[DONE]` and no finish_reason: the connection was cut mid-reply. This matters because the
        // partial text has already streamed into the UI and would otherwise read as a complete, short
        // answer. A user-initiated Stop never lands here — cancellation throws out of the loop above.
        guard sawTerminator else {
            throw AICoachError.network("The reply was cut off mid-stream — what streamed so far may be "
                                       + "incomplete.")
        }

        round.toolCalls = partial.keys.sorted().compactMap { partial[$0] }
            .filter { !$0.name.isEmpty }
        return round
    }

    // MARK: - Pure (no network — unit-tested)

    /// Claude models behind OpenRouter cache only what is marked; the others cache on their own. Marks the
    /// system prompt (which carries the tools with it) and the question with its snapshot, both re-sent on
    /// every round of a question.
    static func cacheableWire(_ wire: [[String: Any]], model: String) -> [[String: Any]] {
        guard model.hasPrefix("anthropic/") else { return wire }
        var out = wire
        for role in ["system", "user"] {
            guard let i = out.lastIndex(where: { $0["role"] as? String == role }),
                  let text = out[i]["content"] as? String else { continue }
            out[i]["content"] = [["type": "text", "text": text, "cache_control": ["type": "ephemeral"]] as [String: Any]]
        }
        return out
    }

    /// The payload of one SSE line, or nil for the blanks, comments and `event:` lines around it.
    static func ssePayload(_ line: String) -> String? {
        guard line.hasPrefix("data:") else { return nil }
        let payload = line.dropFirst("data:".count).trimmingCharacters(in: .whitespaces)
        return payload.isEmpty ? nil : payload
    }

    /// One streamed chunk decomposed into what the loop needs. Everything is optional: a chunk may carry
    /// text, tool-call fragments, a finish reason, usage, or nothing at all (keep-alives).
    ///
    /// `usage` arrives in its OWN final chunk that carries no choices — which is why the choices guard
    /// can't come first, as it did before: it would have discarded every token count.
    static func parseChunk(_ obj: [String: Any])
        -> (text: String?, toolCallDeltas: [[String: Any]], finishReason: String?,
            sawReasoning: Bool, usage: CoachUsageLog.Round?, reasoningDetails: [[String: Any]]) {
        let usage = (obj["usage"] as? [String: Any]).map(parseOpenAIUsage)
        guard let choices = obj["choices"] as? [[String: Any]], let first = choices.first else {
            return (nil, [], nil, false, usage, [])
        }
        let delta = first["delta"] as? [String: Any] ?? [:]
        // Two spellings in the wild: OpenRouter normalises to `reasoning`, several gateways passing
        // through DeepSeek-style models emit `reasoning_content`. Either counts as "it thought".
        let reasoning = (delta["reasoning"] as? String) ?? (delta["reasoning_content"] as? String)
        // `refusal` is the model's own sentence declining, so it is shown like any other answer.
        return (delta["content"] as? String ?? delta["refusal"] as? String,
                delta["tool_calls"] as? [[String: Any]] ?? [],
                first["finish_reason"] as? String,
                !(reasoning ?? "").isEmpty,
                usage,
                delta["reasoning_details"] as? [[String: Any]] ?? [])
    }

    /// Token counts from an OpenAI-shaped `usage` object. `prompt_tokens` INCLUDES cached tokens, so the
    /// cached part is subtracted out to match Anthropic's split, where `input_tokens` excludes them —
    /// otherwise the same turn would report a different total depending on the provider.
    static func parseOpenAIUsage(_ usage: [String: Any]) -> CoachUsageLog.Round {
        let prompt = usage["prompt_tokens"] as? Int ?? 0
        let cached = ((usage["prompt_tokens_details"] as? [String: Any])?["cached_tokens"] as? Int) ?? 0
        return CoachUsageLog.Round(
            inputTokens: max(0, prompt - cached),
            cacheReadTokens: cached,
            cacheWriteTokens: 0,   // no OpenAI-shaped provider reports a separate cache-WRITE count
            outputTokens: usage["completion_tokens"] as? Int ?? 0
        )
    }

    /// One round in the loop's terms.
    static func coachRound(_ round: StreamedRound) -> CoachRound {
        var out = CoachRound(text: round.text, usage: round.usage)
        switch round.finishReason {
        case "length": out.ending = .truncated
        case "content_filter": out.ending = .refused
        default:
            out.calls = round.toolCalls.map { .init(id: $0.id, name: $0.name, input: decodeArguments($0.arguments)) }
        }
        var turn = assistantToolCallTurn(text: round.text, calls: round.toolCalls)
        if !round.reasoningDetails.isEmpty { turn["reasoning_details"] = round.reasoningDetails }
        out.echo = [turn]
        out.trace = "stop=\(round.finishReason ?? "none") reasoning=\(round.sawReasoning) calls=\(round.toolCalls.count)"
        return out
    }

    /// Put a round's reasoning back together. It arrives in pieces and goes back with the tool results as the
    /// blocks the model wrote, in order: a piece of the same block (same index and type) is joined to it, and
    /// anything else starts a block of its own.
    static func mergeReasoning(_ pieces: [[String: Any]], into blocks: inout [[String: Any]]) {
        for piece in pieces {
            guard let last = blocks.last, last["type"] as? String == piece["type"] as? String,
                  let index = piece["index"] as? Int, last["index"] as? Int == index, piece["data"] == nil else {
                blocks.append(piece)
                continue
            }
            var joined = last
            for (key, value) in piece where !(value is NSNull) {
                if key == "text" || key == "summary" {
                    joined[key] = ((last[key] as? String) ?? "") + ((value as? String) ?? "")
                } else {
                    joined[key] = value
                }
            }
            blocks[blocks.count - 1] = joined
        }
    }

    /// Reduce the accumulated tool-call transcript to a tool-less request body, folding gathered `tool`
    /// results into a closing user turn instead of discarding them: the closing instruction says "using the
    /// data gathered above", and dropping the tool turns must not make that a lie.
    static func closingWire(from wire: [[String: Any]],
                            instruction: String = CoachToolLoop.answerNow) -> [[String: Any]] {
        var out: [[String: Any]] = []
        var gathered: [String] = []
        for turn in wire {
            guard let role = turn["role"] as? String else { continue }
            if role == "tool" {
                if let c = turn["content"] as? String, !c.isEmpty { gathered.append(c) }
                continue
            }
            // An assistant turn whose content is nil (pure tool_calls, no accompanying text) contributes
            // nothing readable here and is dropped; its tool_calls have no matching endpoint anymore.
            if let s = turn["content"] as? String, !s.isEmpty {
                out.append(["role": role, "content": s])
            }
        }
        var closing = instruction
        if !gathered.isEmpty {
            closing = "Data gathered by the tools so far:\n\n" + gathered.joined(separator: "\n\n")
                + "\n\n" + closing
        }
        out.append(["role": "user", "content": closing])
        return out
    }

    /// Fold one `tool_calls` delta into the accumulator. Only the FIRST chunk of a call carries `id` and
    /// `function.name`; later ones carry `arguments` fragments alone, keyed by `index`. Appending
    /// unconditionally would therefore blank the name on the second chunk.
    static func merge(_ delta: [String: Any], into partial: inout [Int: StreamedToolCall]) {
        let index = (delta["index"] as? Int) ?? 0
        var call = partial[index] ?? StreamedToolCall(id: "", name: "", arguments: "")
        if let id = delta["id"] as? String, !id.isEmpty { call.id = id }
        if let fn = delta["function"] as? [String: Any] {
            if let name = fn["name"] as? String, !name.isEmpty { call.name = name }
            if let args = fn["arguments"] as? String { call.arguments += args }
        }
        partial[index] = call
    }

    /// Decode an accumulated `arguments` string. A model that streamed malformed JSON yields an empty
    /// input rather than throwing — the tool then reports what it needs, which is recoverable, whereas
    /// aborting the whole reply is not.
    static func decodeArguments(_ raw: String) -> [String: Any] {
        guard !raw.isEmpty,
              let obj = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any] else {
            return [:]
        }
        return obj
    }

    /// The assistant turn echoing this round's tool calls, in the shape the API requires back.
    /// `content` is `NSNull` rather than "" when the model emitted no text alongside the calls: the
    /// OpenAI schema expects null there, and some gateways reject an empty string.
    static func assistantToolCallTurn(text: String, calls: [StreamedToolCall]) -> [String: Any] {
        [
            "role": "assistant",
            "content": text.isEmpty ? NSNull() : text,
            "tool_calls": calls.map { call in
                ["id": call.id, "type": "function",
                 "function": ["name": call.name, "arguments": call.arguments]] as [String: Any]
            }
        ]
    }
}
