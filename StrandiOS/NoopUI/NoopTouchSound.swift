#if os(iOS)
import AVFoundation

/// A soft sound with a haptic (Settings › Look and feel › Touch sounds, off by default). Made by
/// `Tools/aura-touch-sounds.py`. Played in the ambient category: the silent switch mutes it and music keeps playing.
@MainActor
enum NoopTouchSound {
    nonisolated static let key = "noop.touchSounds"

    enum Sound: String, CaseIterable {
        case tick = "touch-tick", lift = "touch-lift", save = "touch-save"
        case add = "touch-add", remove = "touch-remove", done = "touch-done"
    }

    /// `after` is the haptic's own delay, so both land together.
    static func play(_ kind: NoopHaptics.Kind, after delay: TimeInterval = 0) {
        guard let sound = sound(for: kind) else { return }
        play(sound, after: delay)
    }

    static func play(_ sound: Sound, after delay: TimeInterval = 0) {
        // A session's voice cues and the microphone own the phone's audio while they run.
        guard UserDefaults.standard.bool(forKey: key), AppModel.shared?.activeWorkout == nil, !WorkoutVoiceCues.micIsOpen else { return }
        deck.play(sound.rawValue, after: delay)
    }

    /// Nil for a workout's own signals, which are felt without looking, and for the moments that have a reward
    /// sound or a long pattern of their own.
    static func sound(for kind: NoopHaptics.Kind) -> Sound? {
        switch kind {
        case .tick, .pass, .edge: .tick
        case .lift, .grab, .enterEdit: .lift
        case .land, .settle, .save, .pageTurn: .save
        case .add, .plop: .add
        case .remove, .cancel: .remove
        case .hydrated, .paired, .syncDone, .syncBig: .done
        default: nil
        }
    }

    private static let deck = Deck()

    /// The players, on a queue of their own: starting audio can wait for iOS, and a tap must not.
    private final class Deck: @unchecked Sendable {
        private let queue = DispatchQueue(label: "aura.touch-sound", qos: .userInteractive)
        private var players: [String: AVAudioPlayer] = [:]

        func play(_ name: String, after delay: TimeInterval) {
            queue.async { [self] in
                let session = AVAudioSession.sharedInstance()
                if session.category != .ambient { try? session.setCategory(.ambient) }
                if players[name] == nil, let url = Bundle.main.url(forResource: name, withExtension: "caf") {
                    players[name] = try? AVAudioPlayer(contentsOf: url)
                }
                guard let player = players[name] else { return }
                player.currentTime = 0
                if delay > 0 { player.play(atTime: player.deviceCurrentTime + delay) } else { player.play() }
            }
        }
    }
}
#endif
