import Foundation

/// Tool-calling and streaming for Google Gemini — the last provider stuck on the pre-baked context path,
/// unable to reach `propose_plan`, `remember_fact`, `plot_metric` or any of the other tools, and showing
/// nothing until the whole reply had arrived.
///
/// It was left out when the OpenAI-shaped providers got tools, for a stated reason: "own wire format, a
/// second test surface for one provider". That was a cost judgement, not an impossibility, and this is
/// the file that pays it. Kept separate from `Gemini.swift` (the upstream-shaped base client) so tracking
/// upstream never conflicts here.
///
/// Three things genuinely differ from the OpenAI shape, and each has bitten this integration:
///   • the SCHEMA is a subset — see `CoachTool.geminiSchema`; an unsupported keyword rejects the whole
///     request, so every tool disappears rather than one degrading;
///   • a tool result goes back as a `functionResponse` part whose `response` must be an OBJECT, so the
///     tool's plain-text output is wrapped rather than sent as a bare string;
///   • roles are `user` / `model` (never `assistant`), and the function-result turn rides as `user`.
extension GeminiClient: ToolCallingClient, StreamingToolClient {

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
        await CoachUsageLog.beginTurnFromProvider()
        return try await rounds(key: key, model: model, systemPrompt: systemPrompt, messages: messages,
                                tools: tools, runTool: runTool, streaming: true, onDelta: onDelta,
                                session: session)
    }

    private func rounds(
        key: String, model: String, systemPrompt: String,
        messages: [(role: ChatMessage.Role, content: String)], tools: [CoachTool],
        runTool: (String, [String: Any]) async -> String,
        streaming: Bool, onDelta: @MainActor (String) -> Void, session: URLSession
    ) async throws -> CoachToolReply {
        try await CoachToolLoop.run(
            wire: Self.contents(from: messages), streaming: streaming, runTool: runTool, onDelta: onDelta,
            send: { contents, closing, maxTokens, onText in
                // A closing round goes without tools, the gathered data folded into its last turn.
                let body = Self.requestBody(
                    systemPrompt: systemPrompt,
                    contents: closing.map { Self.closingContents(from: contents, instruction: $0) } ?? contents,
                    tools: closing == nil ? tools : [], maxTokens: maxTokens)
                let fold = try await streamRound(req: Self.request(key: key, model: model, body: body, streaming: true),
                                                 session: session, onDelta: onText)
                if streaming, let usage = fold.usage { await CoachUsageLog.recordFromProvider(usage) }
                return fold.round
            },
            results: { answers in [Self.functionResponseTurn(for: answers)] })
    }

    /// One streamed round over `:streamGenerateContent?alt=sse`. Gemini can repeat full candidate
    /// snapshots while streaming; function calls are therefore merged snapshot-safely rather than naively
    /// appended (which can shift call positions and drop required thought signatures).
    private func streamRound(
        req: URLRequest,
        session: URLSession,
        onDelta: (String) async -> Void
    ) async throws -> StreamFold {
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
            default: throw AICoachError.server(http.statusCode,
                                               providerErrorMessage(from: Data(raw.utf8)))
            }
        }

        var fold = StreamFold()
        for try await line in bytes.lines {
            guard let payload = OpenRouterClient.ssePayload(line),
                  let obj = try? JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any]
            else { continue }
            if let text = try fold.apply(obj) { await onDelta(text) }
        }

        // Nothing decodable at all means the stream failed rather than finished.
        guard fold.sawAnything else {
            throw AICoachError.network("The reply was cut off mid-stream — nothing arrived.")
        }
        return fold
    }

    /// One streamed reply put back together, chunk by chunk. Pure — unit-tested.
    struct StreamFold {
        private var text = ""
        private var calls: [GeminiFunctionCall] = []
        private var finishReason: String?
        private var blocked = false
        private(set) var sawAnything = false
        private(set) var usage: CoachUsageLog.Round?

        /// Fold one chunk in; returns the text to show, if any. Throws the provider's message on an error
        /// that arrives inside the stream.
        mutating func apply(_ chunk: [String: Any]) throws -> String? {
            if chunk["error"] != nil { throw emptyReplyError(chunk) }
            sawAnything = true
            if let reason = (chunk["candidates"] as? [[String: Any]])?.first?["finishReason"] as? String {
                finishReason = reason
            }
            // The question itself was blocked: there is no candidate at all, only this.
            if (chunk["promptFeedback"] as? [String: Any])?["blockReason"] != nil { blocked = true }
            if let u = chunk["usageMetadata"] as? [String: Any] { usage = GeminiClient.parseUsage(u) }
            let parsed = GeminiClient.parseCandidate(chunk)
            calls = GeminiClient.mergeStreamCalls(existing: calls, incoming: parsed.calls)
            text += parsed.text
            return parsed.text.isEmpty ? nil : parsed.text
        }

        var round: CoachRound {
            var out = CoachRound(text: text, usage: usage)
            switch finishReason {
            case _ where blocked: out.ending = .refused
            case "SAFETY", "RECITATION", "BLOCKLIST", "PROHIBITED_CONTENT", "SPII": out.ending = .refused
            case "MAX_TOKENS": out.ending = .truncated
            // No finish reason on the last chunk means the model had not stopped: the stream was cut.
            case nil where calls.isEmpty: out.ending = .truncated
            // Everything else, a malformed function call included, is a reply that came to its end.
            default:
                out.calls = calls.map { .init(id: "", name: $0.name, input: $0.args) }
                out.echo = [GeminiClient.modelTurn(for: calls)]
            }
            out.trace = "stop=\(blocked ? "blocked" : finishReason ?? "none") calls=\(calls.count)"
            return out
        }
    }

    // MARK: - Pure wire building (no network — unit-tested)

    /// Chat turns in Gemini's shape. Roles are `user` / `model`; there is no `assistant`.
    static func contents(from messages: [(role: ChatMessage.Role, content: String)]) -> [[String: Any]] {
        messages.map { m in
            ["role": m.role == .assistant ? "model" : "user", "parts": [["text": m.content]]]
        }
    }

    /// The request body. `maxOutputTokens` stays at Gemini's own 4096: it counts THINKING tokens against
    /// that cap, so the smaller visible-reply budget the other providers use starves a thinking model
    /// into an empty reply (see `Gemini.send`).
    static func requestBody(systemPrompt: String,
                            contents: [[String: Any]],
                            tools: [CoachTool],
                            maxTokens: Int = CoachOutputBudget.maxTokens) -> [String: Any] {
        // `generationConfig` is annotated rather than left to inference: an un-annotated
        // `["temperature": 0.6, "maxOutputTokens": 4096]` infers as `[String: Double]`, quietly making
        // the token cap a Double. It serialises the same either way, but it reads as an Int and anything
        // inspecting it should find one.
        let generationConfig: [String: Any] = ["temperature": 0.6, "maxOutputTokens": maxTokens]
        var body: [String: Any] = [
            "system_instruction": ["parts": [["text": systemPrompt]]],
            "contents": contents,
            "generationConfig": generationConfig
        ]
        if !tools.isEmpty {
            body["tools"] = [["functionDeclarations": tools.map { $0.geminiFunctionSpec }]]
        }
        return body
    }

    /// Built via `URL(string:)`, not `appendingPathComponent`: the latter percent-encodes the ":" in
    /// ":generateContent" on some Foundation versions and the API rejects `%3A` (same reason as
    /// `Gemini.send`).
    static func request(key: String, model: String,
                        body: [String: Any], streaming: Bool) -> URLRequest {
        let verb = streaming ? ":streamGenerateContent?alt=sse" : ":generateContent"
        let url = URL(string: "\(AIProvider.gemini.endpoint.absoluteString)/\(model)\(verb)")
        var req = URLRequest(url: url ?? AIProvider.gemini.endpoint)
        req.httpMethod = "POST"
        req.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? coachRequestBody(body)
        return req
    }

    /// Text and function calls out of one response (or one streamed chunk). Text can span several parts —
    /// a thinking model emits more than one — so they are joined rather than first-matched.
    static func parseCandidate(_ json: [String: Any]) -> (text: String, calls: [GeminiFunctionCall]) {
        guard let candidates = json["candidates"] as? [[String: Any]],
              let first = candidates.first,
              let content = first["content"] as? [String: Any],
              let parts = content["parts"] as? [[String: Any]] else {
            return ("", [])
        }
        // A part marked `thought` is the model's scratch work, never the answer.
        let text = parts.filter { $0["thought"] as? Bool != true }.compactMap { $0["text"] as? String }.joined()
        let calls: [GeminiFunctionCall] = parts.compactMap { part -> GeminiFunctionCall? in
            guard let fn = part["functionCall"] as? [String: Any],
                  let name = fn["name"] as? String, !name.isEmpty else { return nil }
            let signatureAndKey = Self.extractThoughtSignature(part: part, functionCall: fn)
            return GeminiFunctionCall(name: name,
                                      args: fn["args"] as? [String: Any] ?? [:],
                                      thoughtSignature: signatureAndKey.signature,
                                      thoughtSignatureKey: signatureAndKey.key)
        }
        return (text, calls)
    }

    /// The model turn echoing its own function calls — required before the matching results.
    /// The thought signature (when present) must be echoed back in the same part as the function call.
    static func modelTurn(for calls: [GeminiFunctionCall]) -> [String: Any] {
        ["role": "model",
         "parts": calls.map { call in
             var part: [String: Any] = ["functionCall": ["name": call.name, "args": call.args]]
             if let thoughtSignature = call.thoughtSignature, !thoughtSignature.isEmpty {
                 part[call.thoughtSignatureKey ?? "thoughtSignature"] = thoughtSignature
             }
             return part
         }]
    }

    /// The results of one round in one turn. `response` MUST be an object here, so the tool's plain text is
    /// wrapped in `{"result": …}` rather than sent bare — a bare string is rejected.
    /// The turn's role is `user`: Gemini has no separate tool role in the REST shape.
    static func functionResponseTurn(for answers: [(call: CoachRound.Call, output: String)]) -> [String: Any] {
        ["role": "user", "parts": answers.map {
            ["functionResponse": ["name": $0.call.name, "response": ["result": $0.output]]] as [String: Any]
        }]
    }

    /// Token counts. `promptTokenCount` includes the cached part, split out to match `parseOpenAIUsage`;
    /// thinking is billed as output.
    static func parseUsage(_ usage: [String: Any]) -> CoachUsageLog.Round {
        let prompt = usage["promptTokenCount"] as? Int ?? 0
        let cached = usage["cachedContentTokenCount"] as? Int ?? 0
        return CoachUsageLog.Round(inputTokens: max(0, prompt - cached), cacheReadTokens: cached, cacheWriteTokens: 0,
                                   outputTokens: (usage["candidatesTokenCount"] as? Int ?? 0)
                                       + (usage["thoughtsTokenCount"] as? Int ?? 0))
    }

    /// Reduce an accumulated tool transcript to a tool-less closing request, folding the gathered results
    /// into a final user turn instead of discarding them — the Gemini twin of `closingWire`. Without it
    /// the closing instruction ("using the data gathered above") would be a lie.
    static func closingContents(from contents: [[String: Any]],
                                instruction: String = CoachToolLoop.answerNow) -> [[String: Any]] {
        var out: [[String: Any]] = []
        var gathered: [String] = []
        for turn in contents {
            let parts = turn["parts"] as? [[String: Any]] ?? []
            for part in parts {
                if let fr = part["functionResponse"] as? [String: Any],
                   let response = fr["response"] as? [String: Any],
                   let result = response["result"] as? String, !result.isEmpty {
                    gathered.append(result)
                }
            }
            let texts = parts.compactMap { $0["text"] as? String }.filter { !$0.isEmpty }
            if !texts.isEmpty {
                out.append(["role": turn["role"] ?? "user", "parts": texts.map { ["text": $0] }])
            }
        }
        var closing = instruction
        if !gathered.isEmpty {
            closing = "Data gathered by the tools so far:\n\n" + gathered.joined(separator: "\n\n")
                + "\n\n" + closing
        }
        out.append(["role": "user", "parts": [["text": closing]]])
        return out
    }

    /// Gemini may provide signatures either at part level (`thoughtSignature`/`thought_signature`) or
    /// nested under `functionCall` on some bridges. Preserve whichever key was present.
    static func extractThoughtSignature(part: [String: Any], functionCall: [String: Any])
        -> (signature: String?, key: String?) {
        if let signature = part["thoughtSignature"] as? String, !signature.isEmpty {
            return (signature, "thoughtSignature")
        }
        if let signature = part["thought_signature"] as? String, !signature.isEmpty {
            return (signature, "thought_signature")
        }
        if let signature = functionCall["thoughtSignature"] as? String, !signature.isEmpty {
            return (signature, "thoughtSignature")
        }
        if let signature = functionCall["thought_signature"] as? String, !signature.isEmpty {
            return (signature, "thought_signature")
        }
        return (nil, nil)
    }

    /// Merge streamed call snapshots without duplicating calls or losing signatures.
    static func mergeStreamCalls(existing: [GeminiFunctionCall], incoming: [GeminiFunctionCall]) -> [GeminiFunctionCall] {
        guard !incoming.isEmpty else { return existing }
        if incoming.count >= existing.count
            && zip(existing, incoming).allSatisfy({ $0.matchesIdentity(of: $1) }) {
            return incoming
        }
        if existing.count > incoming.count
            && zip(incoming, existing).allSatisfy({ $0.matchesIdentity(of: $1) }) {
            return existing
        }
        var merged = existing
        for call in incoming {
            if let idx = merged.firstIndex(where: { $0.matchesIdentity(of: call) }) {
                if merged[idx].thoughtSignature == nil, call.thoughtSignature != nil {
                    merged[idx] = call
                }
            } else {
                merged.append(call)
            }
        }
        return merged
    }
}

/// One function call Gemini asked for. Unlike the OpenAI shape, `args` arrives as a decoded object, not
/// a JSON string split across chunks — nothing to reassemble.
struct GeminiFunctionCall: Equatable {
    let name: String
    let args: [String: Any]
    let thoughtSignature: String?
    let thoughtSignatureKey: String?

    init(name: String,
         args: [String: Any],
         thoughtSignature: String? = nil,
         thoughtSignatureKey: String? = nil) {
        self.name = name
        self.args = args
        self.thoughtSignature = thoughtSignature
        self.thoughtSignatureKey = thoughtSignatureKey
    }

    static func == (lhs: GeminiFunctionCall, rhs: GeminiFunctionCall) -> Bool {
        lhs.name == rhs.name
            && NSDictionary(dictionary: lhs.args).isEqual(to: rhs.args)
            && lhs.thoughtSignature == rhs.thoughtSignature
            && lhs.thoughtSignatureKey == rhs.thoughtSignatureKey
    }

    func matchesIdentity(of other: GeminiFunctionCall) -> Bool {
        name == other.name && NSDictionary(dictionary: args).isEqual(to: other.args)
    }
}
