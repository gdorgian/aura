#if os(iOS)
import SwiftUI
import StrandTraining

/// A set said out loud: listens until the lifter stops talking, then holds what it heard for one tap. Nothing is
/// written to the set before that tap.
@MainActor
@Observable
final class NoopLiftVoice {
    struct Heard: Equatable {
        var weightKg: Double?
        var reps: Int?
        var rpe: Double?
    }

    enum Phase: Equatable { case idle, listening, heard(Heard), unclear(String) }

    private(set) var phase = Phase.idle
    /// The set the numbers are for, fixed when the mic was tapped: a rest may end while the lifter talks.
    private(set) var target: LiftSlot?
    private(set) var words = ""

    let input: CoachVoiceInput
    /// The app's language, when Aura can read a set said in it.
    private let language: String
    @ObservationIgnored private var listening: Task<Void, Never>?

    /// Nil when this iPhone has no on-device speech for the app's language: the mic is then not shown, and audio is
    /// never sent anywhere instead.
    init?() {
        let locale = AppLanguage.activeLocale, code = locale.language.languageCode?.identifier ?? ""
        guard SpokenSet.languageIsSupported(code), let spoken = CoachVoiceInput.onDeviceLocale(for: locale) else { return nil }
        language = code
        input = CoachVoiceInput(locale: spoken)
    }

    /// `read` turns a parsed set into what the panel shows, as only the session knows the exercise and its last set.
    func start(for slot: LiftSlot, read: @escaping (SpokenSet) -> Phase) {
        cancel()
        target = slot
        words = ""
        input.startTranscribing { [weak self] in self?.words = $0 }
        guard input.isRecording else {
            phase = .unclear(input.statusMessage ?? String(localized: "The microphone is not available right now."))
            return
        }
        phase = .listening
        listening = Task { [weak self] in
            // Done a moment after the last word; given up on after a few seconds of silence.
            var last = "", quiet = 0.0, total = 0.0
            let step = 0.2
            while quiet < (last.isEmpty ? 6 : 1.4), total < 15 {
                try? await Task.sleep(for: .seconds(step))
                guard !Task.isCancelled, let self else { return }
                total += step
                quiet = self.words == last ? quiet + step : 0
                last = self.words
                if !self.input.isRecording { break }
            }
            self?.finish(read)
        }
    }

    private func finish(_ read: (SpokenSet) -> Phase) {
        listening = nil
        input.stopTranscribing { _ in }
        if let set = SpokenSet.parse(words, language: language) {
            phase = read(set)
        } else {
            phase = .unclear(words.isEmpty ? String(localized: "Nothing was heard.") : String(localized: "That did not read as a set."))
        }
    }

    /// Stops listening, if it is, and drops what was heard.
    func cancel() {
        listening?.cancel()
        listening = nil
        if input.isRecording { input.stopTranscribing { _ in } }
        phase = .idle
        target = nil
    }
}

/// Under the set being filled: the words as they are heard, then the set they make, with one tap to take it.
struct NoopLiftVoicePanel: View {
    let voice: NoopLiftVoice
    let units: UnitSystem
    /// "Bench press, set 2".
    let title: String
    /// The set is being worked: taking the numbers also logs it.
    let logs: Bool
    let retry: () -> Void
    let use: (NoopLiftVoice.Heard) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            HStack(alignment: .top, spacing: NoopSpace.s) {
                VStack(alignment: .leading, spacing: NoopSpace.xxs) {
                    Text(title).font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold)).foregroundStyle(NoopHTMLColor.warm)
                    content
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                Button { voice.cancel() } label: {
                    Image(systemName: "xmark").font(.system(size: 12, weight: .semibold)).foregroundStyle(NoopHTMLColor.copy)
                        .frame(width: 28, height: 28).noopHitTarget()
                }
                .buttonStyle(NoopHTMLPressStyle())
                .accessibilityLabel("Cancel")
            }
            switch voice.phase {
            case .heard(let set):
                NoopActionButton(title: logs ? "Log this set" : "Use these numbers", systemImage: "checkmark", size: .medium) { use(set) }
            case .unclear:
                NoopActionButton(title: "Try again", systemImage: "mic.fill", variant: .secondary, size: .medium, action: retry)
            default: EmptyView()
            }
        }
        .padding(NoopSpace.s)
        .background(NoopHTMLColor.warm.opacity(0.08), in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
        .environment(\.noopAccent, NoopAccent(fill: NoopHTMLColor.warm, ink: NoopHTMLColor.warmInk))
        .onChange(of: voice.phase) { _, phase in
            switch phase {
            case .heard(let set): AccessibilityNotification.Announcement(Self.line(set, units: units)).post()
            case .unclear(let why): AccessibilityNotification.Announcement(why).post()
            default: break
            }
        }
    }

    @ViewBuilder private var content: some View {
        switch voice.phase {
        case .idle: EmptyView()
        case .listening:
            Label(voice.words.isEmpty ? String(localized: "Listening. Try “80 for 8”.") : voice.words, systemImage: "waveform")
                .font(NoopHTMLFont.sans(NoopType.subhead)).foregroundStyle(NoopHTMLColor.inkSoft)
        case .heard(let set):
            Text(Self.line(set, units: units)).font(NoopHTMLFont.outfit(NoopType.title2, weight: .regular)).foregroundStyle(NoopHTMLColor.ink)
                .monospacedDigit()
            heardWords
        case .unclear(let why):
            Text(why).font(NoopHTMLFont.sans(NoopType.subhead)).foregroundStyle(NoopHTMLColor.inkSoft)
                .fixedSize(horizontal: false, vertical: true)
            if !voice.words.isEmpty { heardWords }
        }
    }

    private var heardWords: some View {
        Text("Heard: \(voice.words)").font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy).lineLimit(2)
    }

    /// "80 kg × 8 · RPE 8".
    static func line(_ set: NoopLiftVoice.Heard, units: UnitSystem) -> String {
        let weight = set.weightKg.map { "\(LiftFormat.shown(LiftFormat.display(fromKilograms: $0, system: units))) \(LiftFormat.weightUnit(units).noopLocalized)" }
        return "\(weight ?? "—") × \(set.reps.map { $0.formatted() } ?? "—")"
            + (set.rpe.map { " · RPE \(LiftFormat.shown($0))" } ?? "")
    }
}
#endif
