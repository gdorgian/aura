import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Apple's on-device model as an option for Svea: free, needs no key, and nothing leaves the phone. Far
/// weaker than a cloud model, and Settings says so. It has a small window and no tools here, so it gets
/// short rules and the newest part of what it is given.
struct AppleOnDeviceClient: AIProviderClient {
    private static let rules = """
    You are a health coach reading one person's own data. Only state numbers that appear in the text you \
    are given, with their day. If a number is not there, say you do not have it. Never guess or diagnose. \
    Keep answers under 100 words.
    """
    /// The style chosen in How it talks, as one short line before the fixed rules: the cloud preamble is too
    /// long for this window. Read on every send, so a new choice applies to the next message.
    static func instructions(for persona: CoachPersona) -> String {
        "Coaching style: \(persona.subtitle).\n\n" + rules
    }
    /// The model's window is about 4,000 tokens, shared with its instructions and its answer.
    private static let maxInput = 7_000

    static var isAvailable: Bool {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, macOS 26.0, *) { return SystemLanguageModel.default.isAvailable }
        #endif
        return false
    }

    func send(key: String, model: String, systemPrompt: String,
              messages: [(role: ChatMessage.Role, content: String)], session: URLSession) async throws -> String {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, macOS 26.0, *), Self.isAvailable {
            let text = messages.suffix(3).map(\.content).joined(separator: "\n\n")
            let languageSession = LanguageModelSession(instructions: Self.instructions(for: .current))
            return try await languageSession.respond(to: String(text.suffix(Self.maxInput))).content
        }
        #endif
        throw AICoachError.noKey
    }

    func fetchModels(key: String, session: URLSession) async throws -> [String] { [AIProvider.appleOnDevice.defaultModel] }
}
