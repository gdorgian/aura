import Foundation

/// How a reply ended, whatever the provider calls it. The engine turns everything but `complete` into a
/// plain sentence, in one place (`AICoachEngine.finishedText`).
enum CoachReplyEnding: Equatable {
    case complete
    /// Stopped at the output limit, so the text may break off, or never have started.
    case truncated
    /// The provider or the model declined. Text already shown is to be discarded.
    case refused
    /// No answer, even after the one retry.
    case empty
}

/// What one request of a turn brought back, already in the loop's terms.
struct CoachRound {
    struct Call {
        var id: String
        var name: String
        var input: [String: Any]
    }
    var text = ""
    var calls: [Call] = []
    var ending: CoachReplyEnding = .complete
    /// The turns to send back in front of the tool results, exactly as the provider wants them returned.
    var echo: [[String: Any]] = []
    var usage: CoachUsageLog.Round?
    /// Stop reason and block types, for the eval only. Never holds a word of the reply.
    var trace = ""
}

/// The one tool loop every provider runs: ask, run the tools the model wants, ask again, and never come back
/// without an answer when a second try could bring one. A provider supplies only its wire format.
///
/// A turn can end with nothing to read in four ways, and each used to be a hole in one provider or another:
/// - the model stops after the tool results without a word: asked once more, with the data in front of it;
/// - it spent its whole output limit thinking: the same request once more with a larger limit;
/// - it declined: asking the same again is useless, so the turn ends as `refused`;
/// - it is still asking for tools at the round cap: one last request that may not call any.
enum CoachToolLoop {
    static let maxRounds = 5

    /// Text written before a tool call and shorter than this is an opening line ("Let me look at your week"),
    /// not an answer. A longer one can be the whole answer, written next to a call that saves something.
    static let openingLineLimit = 160

    static let answerNow = "Answer now using the data gathered above. Do not request more tools."
    static let answerAfterBlank = "Your last reply held no answer. Answer the question now, in plain words, "
        + "using the data gathered above. Do not request more tools."
    static let answerPlainly = "Your last reply held no answer. Answer the question now, in plain words."

    static func isBlank(_ text: String) -> Bool {
        CoachFollowUps.split(text).body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// - Parameters:
    ///   - streaming: `true` returns everything that was shown; `false` returns the last round's text alone.
    ///   - cutoffNote: said instead of the app's own sentence when the limit was hit (a local server's advice).
    ///   - retryMaxTokens: the output limit after a reply that spent the first one without a word.
    ///   - send: one request. `closing` is set when this round may not call tools: the instruction to end on.
    ///   - results: the turns that answer the calls, in the provider's shape.
    static func run(
        wire start: [[String: Any]],
        streaming: Bool,
        cutoffNote: String? = nil,
        retryMaxTokens: Int = CoachOutputBudget.retryMaxTokens,
        runTool: (String, [String: Any]) async -> String,
        onDelta: @MainActor (String) -> Void,
        send: @escaping (_ wire: [[String: Any]], _ closing: String?, _ maxTokens: Int,
                        _ onDelta: (String) async -> Void) async throws -> CoachRound,
        results: ([(call: CoachRound.Call, output: String)]) -> [[String: Any]]
    ) async throws -> CoachToolReply {
        var wire = start
        var shown = ""
        var called: [String] = []
        var trace: [String] = []
        var closing: String?
        var maxTokens = CoachOutputBudget.maxTokens
        var rounds = 0
        var lastEnding = CoachReplyEnding.empty
        var retried = false

        func reply(_ text: String, _ ending: CoachReplyEnding) -> CoachToolReply {
            CoachToolReply(text: text, toolsUsed: called, ending: ending, trace: trace)
        }

        while true {
            if closing == nil, rounds >= maxRounds { closing = answerNow }
            var opened = false
            let round: CoachRound
            do {
                round = try await send(wire, closing, maxTokens) { delta in
                    // Two rounds' texts are two paragraphs, not one run-on sentence.
                    var piece = delta
                    if !opened, let last = shown.last, !last.isWhitespace { piece = "\n\n" + delta }
                    opened = true
                    shown += piece
                    await onDelta(piece)
                }
            } catch let AICoachError.server(code, _) where code == 400 && retried {
                // The retry itself was refused (a model with a lower output limit): what is known stands.
                return reply(streaming ? shown : "", lastEnding)
            }
            rounds += 1
            trace.append("\(round.trace) chars=\(round.text.count) out=\(round.usage?.outputTokens ?? 0)")

            if round.ending == .refused { return reply("", .refused) }

            if round.ending == .complete, !round.calls.isEmpty, closing == nil {
                wire += round.echo
                var answers: [(call: CoachRound.Call, output: String)] = []
                for call in round.calls {
                    let output = await runTool(call.name, call.input)
                    called.append(call.name)
                    answers.append((call, output))
                }
                wire += results(answers)
                continue
            }

            let answered = !isBlank(round.text) || (!isBlank(shown) && shown.count > openingLineLimit)
            if answered || retried {
                let ending = answered || round.ending == .truncated ? round.ending : .empty
                var text = streaming || isBlank(round.text) ? shown : round.text
                if ending == .truncated, let cutoffNote {
                    await onDelta(cutoffNote)
                    text += cutoffNote
                    return reply(text, .complete)
                }
                return reply(text, ending)
            }

            retried = true
            if round.ending == .truncated {
                lastEnding = .truncated
                maxTokens = retryMaxTokens
            } else {
                closing = called.isEmpty ? answerPlainly : answerAfterBlank
            }
        }
    }
}

/// A request body as bytes. The keys are sorted because Swift orders a dictionary differently on every launch,
/// and a provider's prompt cache only matches a prefix that is byte for byte the same.
func coachRequestBody(_ body: [String: Any]) throws -> Data {
    try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
}
