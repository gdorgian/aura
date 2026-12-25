import Foundation
import AVFoundation
import StrandAnalytics

/// Spoken cues during a recorded run or ride (Settings › Fitness › Voice cues, off unless turned on): each
/// split's distance, time, pace and heart rate, and "Paused" / "Resuming". Speaks over music by lowering
/// it, not stopping it, and gives the audio back as soon as the line ends. The words are ``VoiceCues``.
///
/// Two kinds of voice. Aura's own (``AuraVoice``) are recorded clips that ship with the app
/// (`Resources/VoiceCues`, made by `Tools/voice-cues/render.py` with Kokoro), joined with short breaths: no
/// model runs on the phone. Apple's Premium voices, when the wearer has downloaded one, read the same line.
@MainActor
final class WorkoutVoiceCues: NSObject, AVSpeechSynthesizerDelegate {
    static let enabledKey = "noop.voiceCues.on"
    static let intervalKey = "noop.voiceCues.interval"
    static let heartRateKey = "noop.voiceCues.heartRate"
    /// "aura:<name>" for one of Aura's voices, else an Apple voice identifier. Empty: Aura's first voice.
    static let voiceKey = "noop.voiceCues.voice"
    /// While the wearer is being listened to, a cue is skipped: it would take the audio session from the microphone,
    /// and be heard as their words.
    static var micIsOpen = false

    struct AuraVoice: Identifiable, Equatable {
        let id: String
        let name: String
        let detail: String
        var key: String { "aura:\(id)" }
    }

    static let auraVoices = [AuraVoice(id: "af_heart", name: "Heart", detail: "Warm, American"),
                             AuraVoice(id: "am_michael", name: "Michael", detail: "Calm, American")]

    /// Apple's Premium voices on this iPhone, in the wearer's language.
    static func premiumVoices() -> [AVSpeechSynthesisVoice] {
        let lang = String((Locale.preferredLanguages.first ?? "en-US").prefix(2))
        return AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix(lang) && $0.quality == .premium }
            .sorted { $0.name < $1.name }
    }

    /// Aura's voices speak English; anywhere else the cues use Apple's.
    static var auraSpeaksLanguage: Bool { (Locale.preferredLanguages.first ?? "en").hasPrefix("en") }

    /// The chosen voice: Aura's, or an installed Apple one. Falls back to Aura's first, then to Apple.
    static func chosen(_ d: UserDefaults = .standard) -> (aura: AuraVoice?, apple: AVSpeechSynthesisVoice?) {
        let key = d.string(forKey: voiceKey) ?? ""
        if let v = auraVoices.first(where: { $0.key == key }), auraSpeaksLanguage { return (v, nil) }
        if !key.isEmpty, !key.hasPrefix("aura:"), let v = AVSpeechSynthesisVoice(identifier: key) { return (nil, v) }
        if auraSpeaksLanguage { return (auraVoices[0], nil) }
        return (nil, premiumVoices().first ?? AVSpeechSynthesisVoice(language: Locale.preferredLanguages.first))
    }

    /// The chosen voice's name, for the settings row.
    static var chosenName: String {
        let c = chosen()
        return c.aura?.name ?? c.apple?.name ?? "Heart"
    }

    private let synth = AVSpeechSynthesizer()
    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private var format: AVAudioFormat?
    private var cues: VoiceCues?

    override init() {
        super.init()
        synth.delegate = self
        engine.attach(node)
    }

    static func interval(_ d: UserDefaults = .standard) -> VoiceCues.Interval {
        d.string(forKey: intervalKey).flatMap(VoiceCues.Interval.init(rawValue:)) ?? .km
    }

    /// Start a session's cues, when the switch is on.
    func arm() {
        let d = UserDefaults.standard
        guard d.bool(forKey: Self.enabledKey) else { cues = nil; return }
        cues = VoiceCues(interval: Self.interval(d),
                         includeHeartRate: d.object(forKey: Self.heartRateKey) as? Bool ?? true)
    }

    func disarm() {
        cues = nil
        synth.stopSpeaking(at: .word)
        node.stop()
    }

    func progress(meters: Double, activeSeconds: Double, bpm: Int?) {
        guard var c = cues, let line = c.progress(meters: meters, seconds: activeSeconds, bpm: bpm) else { return }
        cues = c
        say(line)
    }

    func paused(_ paused: Bool) {
        guard cues != nil else { return }
        say(paused ? VoiceCues.paused : VoiceCues.resumed)
    }

    /// A line that has to be heard whatever the split cues are set to: following a planned route.
    func announce(_ line: VoiceCues.Line) {
        say(line)
    }

    /// A sample line in one voice, for the picker.
    func preview(aura: AuraVoice? = nil, apple: AVSpeechSynthesisVoice? = nil) {
        var sample = VoiceCues(interval: .km)
        guard let line = sample.progress(meters: 2_000, seconds: 582, bpm: 151) else { return }
        say(line, aura: aura, apple: apple)
    }

    /// A line in plain words, read by an Apple voice: a lift's cue names an exercise and a weight, which Aura's own
    /// recorded voices have no clips for. `english` is read instead when the phone has no voice for the app's language,
    /// so an English voice never reads a script it cannot say.
    func speak(_ text: String, english: String) {
        guard !Self.micIsOpen else { return }
        let lang = String((Locale.preferredLanguages.first ?? "en").prefix(2))
        let voiced = lang == "en" || AVSpeechSynthesisVoice.speechVoices().contains { $0.language.hasPrefix(lang) }
        synth.stopSpeaking(at: .immediate)
        node.stop()
        activateAudio()
        let apple = Self.chosen().apple
        speakApple(voiced ? text : english,
                   voice: voiced ? apple : (apple?.language.hasPrefix("en") == true ? apple : AVSpeechSynthesisVoice(language: "en-US")))
    }

    private func say(_ line: VoiceCues.Line, aura: AuraVoice? = nil, apple: AVSpeechSynthesisVoice? = nil) {
        guard !Self.micIsOpen else { return }
        synth.stopSpeaking(at: .immediate)
        node.stop()
        activateAudio()
        let pick: (aura: AuraVoice?, apple: AVSpeechSynthesisVoice?) = aura == nil && apple == nil ? Self.chosen() : (aura, apple)
        if let voice = pick.aura, play(line, voice: voice) { return }
        speakApple(VoiceCues.text(line), voice: pick.apple)
    }

    private func speakApple(_ text: String, voice: AVSpeechSynthesisVoice?) {
        let u = AVSpeechUtterance(string: text)
        u.voice = voice ?? Self.premiumVoices().first ?? AVSpeechSynthesisVoice(language: Locale.preferredLanguages.first)
        u.rate = AVSpeechUtteranceDefaultSpeechRate * 0.96
        u.preUtteranceDelay = 0.15
        synth.speak(u)
    }

    /// Breath between clips in a sentence, and the pause between sentences, in seconds.
    private static let breath = 0.07
    private static let sentenceGap = 0.28

    /// Queue the line's clips with breaths between them. False when a clip is missing, so the caller speaks
    /// it with an Apple voice instead of skipping a word.
    private func play(_ line: VoiceCues.Line, voice: AuraVoice) -> Bool {
        var buffers: [AVAudioPCMBuffer] = []
        for (i, sentence) in line.enumerated() {
            for (j, clip) in sentence.enumerated() {
                guard let url = Bundle.main.url(forResource: clip.id, withExtension: "m4a",
                                                subdirectory: "VoiceCues/\(voice.id)"),
                      let file = try? AVAudioFile(forReading: url),
                      let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat,
                                                    frameCapacity: AVAudioFrameCount(file.length)),
                      (try? file.read(into: buffer)) != nil else { return false }
                if format == nil || format != buffer.format {
                    engine.stop()
                    engine.disconnectNodeOutput(node)
                    engine.connect(node, to: engine.mainMixerNode, format: buffer.format)
                    format = buffer.format
                }
                buffers.append(buffer)
                let last = i == line.count - 1 && j == sentence.count - 1
                if !last, let gap = silence(j == sentence.count - 1 ? Self.sentenceGap : Self.breath) { buffers.append(gap) }
            }
        }
        if !engine.isRunning { try? engine.start() }
        guard engine.isRunning else { return false }
        for (i, b) in buffers.enumerated() {
            if i == buffers.count - 1 {
                node.scheduleBuffer(b, completionCallbackType: .dataPlayedBack) { [weak self] _ in
                    Task { @MainActor in self?.releaseAudio() }
                }
            } else {
                node.scheduleBuffer(b)
            }
        }
        node.play()
        return true
    }

    private func silence(_ seconds: Double) -> AVAudioPCMBuffer? {
        guard let format, let b = AVAudioPCMBuffer(pcmFormat: format,
                                                   frameCapacity: AVAudioFrameCount(seconds * format.sampleRate)) else { return nil }
        b.frameLength = b.frameCapacity
        return b
    }

    private func activateAudio() {
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .voicePrompt,
                                                         options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
        try? AVAudioSession.sharedInstance().setActive(true)
        #endif
    }

    private func releaseAudio() {
        #if os(iOS)
        guard !synth.isSpeaking else { return }
        // The engine lets go of the audio before the session does, or iOS refuses to deactivate it.
        if engine.isRunning { engine.pause() }
        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
        #endif
    }

    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in self.releaseAudio() }
    }
}
