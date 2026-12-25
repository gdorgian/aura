#if os(iOS)
import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif
import llama

// MARK: - The on-device language models logging can use
//
// Our own small model once it is downloaded (`AuraPack.logReader`), then Apple's model. Without either, the
// rules and the usuals still do all of the logging, and nothing on screen says anything is missing.

@MainActor
enum NoopLogModels {
    static var current: LogModel? {
        if let file = AuraDownloads.shared.logReaderFile { return own(file) }
        return apple
    }

    private static let apple: LogModel? = {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) { return AppleLogModel() }
        #endif
        return nil
    }()

    /// Made once, so the loaded model stays warm between notes.
    private static var cached: GemmaLogModel?

    /// Leaving the app: the loaded model leaves memory now instead of up to a minute later. The next note loads it.
    static func release() {
        guard let cached else { return }
        Task { await cached.release() }
    }

    private static func own(_ file: URL) -> GemmaLogModel {
        if let cached { return cached }
        let made = GemmaLogModel(url: file)
        cached = made
        return made
    }
}

// MARK: - Our own model
//
// FunctionGemma trained in Tools/LogModelLab to read notes against the catalog's names. Its list of names is
// what it learned, so `knownItems` is not sent, and an item the wearer added themself is not one it can name.

private struct GemmaLogModel: LogModel {
    private let reader: GemmaLogReader

    init(url: URL) {
        reader = GemmaLogReader(url: url)
    }

    var isAvailable: Bool { true }
    func prewarm() async { await reader.load() }
    func release() async { await reader.release() }
    func read(_ text: String, knownItems: [String]) async -> [LogGuess] { await reader.read(text) }
}

private actor GemmaLogReader {
    private let url: URL
    private var model: OpaquePointer?
    private var context: OpaquePointer?
    private var sampler: UnsafeMutablePointer<llama_sampler>?
    private var unload: Task<Void, Never>?

    private static let backend: Void = { llama_backend_init() }()
    private static let longestAnswer = 120

    private struct Answer: Decodable {
        struct Entry: Decodable {
            var thing: String
            var count: Int?
            var minutes: Int?
            var millilitres: Int?
            var kg: Double?
            var lb: Double?
            var score: Int?
        }
        var entries: [Entry]
    }

    init(url: URL) { self.url = url }

    deinit {
        if let sampler { llama_sampler_free(sampler) }
        if let context { llama_free(context) }
        if let model { llama_model_free(model) }
    }

    func load() {
        keepForAWhile()
        guard model == nil else { return }
        _ = Self.backend
        var parameters = llama_model_default_params()
        #if targetEnvironment(simulator)
        parameters.n_gpu_layers = 0
        #else
        parameters.n_gpu_layers = -1
        #endif
        guard let loaded = url.path.withCString({ llama_model_load_from_file($0, parameters) }) else { return }
        var settings = llama_context_default_params()
        settings.n_ctx = 512
        settings.n_batch = 512
        settings.n_seq_max = 1
        guard let made = llama_init_from_model(loaded, settings) else {
            llama_model_free(loaded)
            return
        }
        guard let rules = llama_sampler_init_grammar(llama_model_get_vocab(loaded), LogModelAnswer.grammar, "root") else {
            llama_free(made)
            llama_model_free(loaded)
            return
        }
        let chain = llama_sampler_chain_init(llama_sampler_chain_default_params())
        llama_sampler_chain_add(chain, rules)
        llama_sampler_chain_add(chain, llama_sampler_init_greedy())
        model = loaded
        context = made
        sampler = chain
    }

    func read(_ text: String) -> [LogGuess] {
        load()
        guard let answer = answer(to: text), let data = answer.data(using: .utf8),
              let parsed = try? JSONDecoder().decode(Answer.self, from: data) else { return [] }
        return parsed.entries.map {
            LogGuess(thing: $0.thing, count: $0.count, millilitres: $0.millilitres, milligrams: nil,
                     minutes: $0.minutes, hour24: nil, kilograms: $0.kg, pounds: $0.lb, moodScore: $0.score)
        }
    }

    private func answer(to text: String) -> String? {
        guard let model, let context, let sampler else { return nil }
        let vocab = llama_model_get_vocab(model)
        let prompt = "<start_of_turn>user\nList what the person did or had as JSON. Only what they said.\n"
            + text + "<end_of_turn>\n<start_of_turn>model\n"
        let room = Int32(prompt.utf8.count) + 8
        var tokens = [llama_token](repeating: 0, count: Int(room))
        let made = llama_tokenize(vocab, prompt, Int32(prompt.utf8.count), &tokens, room, true, true)
        // The context holds the note and the longest answer, and a longer note is not a quick log.
        guard made > 0, made + Int32(Self.longestAnswer) < 512 else { return nil }
        tokens.removeLast(tokens.count - Int(made))

        llama_memory_clear(llama_get_memory(context), true)
        llama_sampler_reset(sampler)
        var bytes: [UInt8] = []
        let decoded = tokens.withUnsafeMutableBufferPointer {
            llama_decode(context, llama_batch_get_one($0.baseAddress, made))
        }
        guard decoded == 0 else { return nil }
        for _ in 0..<Self.longestAnswer {
            var token = llama_sampler_sample(sampler, context, -1)
            if llama_vocab_is_eog(vocab, token) { break }
            var piece = [CChar](repeating: 0, count: 64)
            let length = llama_token_to_piece(vocab, token, &piece, 64, 0, false)
            if length > 0 { bytes += piece.prefix(Int(length)).map { UInt8(bitPattern: $0) } }
            guard llama_decode(context, llama_batch_get_one(&token, 1)) == 0 else { return nil }
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    /// The model stays ready through a burst of notes, and leaves memory soon after.
    private func keepForAWhile() {
        unload?.cancel()
        unload = Task { [weak self] in
            try? await Task.sleep(for: .seconds(60))
            guard !Task.isCancelled else { return }
            await self?.release()
        }
    }

    func release() {
        unload?.cancel()
        if let sampler { llama_sampler_free(sampler) }
        if let context { llama_free(context) }
        if let model { llama_model_free(model) }
        sampler = nil
        context = nil
        model = nil
    }
}

#if canImport(FoundationModels)
@available(iOS 26.0, *)
@Generable
private struct ReadEntries {
    @Guide(description: "Each separate thing the person did or had. Only what they actually said.")
    var entries: [ReadEntry]
}

@available(iOS 26.0, *)
@Generable
private struct ReadEntry {
    @Guide(description: "The closest name from the list of known things.")
    var thing: String
    @Guide(description: "How many, only if they said a number.")
    var count: Int?
    @Guide(description: "Millilitres, only if they said an amount.")
    var millilitres: Int?
    @Guide(description: "Milligrams, only if they said an amount.")
    var milligrams: Int?
    @Guide(description: "How long in minutes, only if they said so.")
    var minutes: Int?
    @Guide(description: "The hour on a 24-hour clock, only if they said a time.")
    var hour24: Int?
    @Guide(description: "Their body weight in kilograms, only if they said a number in kilograms.")
    var kilograms: Double?
    @Guide(description: "Their body weight in pounds, only if they said a number in pounds.")
    var pounds: Double?
    @Guide(description: "How they feel, 1 awful to 5 great, only if they said how they feel.")
    var moodScore: Int?
}

@available(iOS 26.0, *)
private struct AppleLogModel: LogModel {
    private static let instructions = """
        You read short notes about someone's day and list what they did or had, for their health log. \
        Use the closest name from the known things. Leave out anything they did not say. Never guess a number.
        """

    var isAvailable: Bool { SystemLanguageModel.default.isAvailable }

    func prewarm() async {
        guard isAvailable else { return }
        LanguageModelSession(instructions: Self.instructions).prewarm()
    }

    func read(_ text: String, knownItems: [String]) async -> [LogGuess] {
        guard isAvailable else { return [] }
        let session = LanguageModelSession(instructions: Self.instructions)
        let prompt = "Known things: \(knownItems.joined(separator: ", ")).\nNote: \(text)"
        do {
            let response = try await session.respond(to: prompt, generating: ReadEntries.self,
                                                     options: GenerationOptions(sampling: .greedy, maximumResponseTokens: 200))
            return response.content.entries.map {
                LogGuess(thing: $0.thing, count: $0.count, millilitres: $0.millilitres, milligrams: $0.milligrams,
                         minutes: $0.minutes, hour24: $0.hour24, kilograms: $0.kilograms, pounds: $0.pounds, moodScore: $0.moodScore)
            }
        } catch {
            return []
        }
    }
}
#endif
#endif
