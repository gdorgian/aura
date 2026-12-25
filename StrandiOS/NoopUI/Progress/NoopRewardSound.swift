#if os(iOS)
import AVFoundation
import StrandFitness

/// Aura's reward sounds (on by default). One switch, Settings › Notifications › Reward sounds.
/// Each cue is a short file in the app bundle named by `Cue.file` (`.caf`); a cue whose file is not there yet is
/// silent, so the cue list can ship before its sounds. Played in the ambient category: the ring/silent switch
/// mutes them and music keeps playing under them.
@MainActor
enum NoopRewardSound {
    enum Cue: Hashable {
        /// A count stepping by one (the streak's +1, a medal's count).
        case tick
        /// A medal landing, or a chest's look, by tier (1 … 5).
        case medal(Int)

        var file: String {
            switch self {
            case .tick: "reward-tick"
            case let .medal(tier): "reward-medal-\(tier)"
            }
        }

        /// How long after the cue starts its hit sounds, so a caller can start it that much before the moment it
        /// marks: the medal chord, Tier I to V. 0 for a cue that hits at once.
        var lead: TimeInterval {
            switch self {
            case let .medal(tier): [0.071, 0.132, 0.185, 0.224, 0.524][min(4, max(0, tier - 1))]
            default: 0
            }
        }
    }

    /// The `.medal` tier an award lands with: its own tier, a one-tier medal Gold, a rare one Aura.
    static func medalTier(_ award: String) -> Int? {
        guard let (t, tier) = ProgressRules.trophyTier(award) else { return nil }
        if t.family == .rare { return 5 }
        return t.isTiered ? tier : 3
    }

    nonisolated static let key = "noop.rewardSounds"
    static var on: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    private static var players: [String: AVAudioPlayer] = [:]
    /// File names looked for and not found, so a missing sound is looked for once.
    private static var missing: Set<String> = []

    /// Loads the cues a screen is about to play, so the first one starts on time.
    static func preload(_ cues: [Cue]) {
        guard on else { return }
        for cue in cues { _ = player(cue) }
    }

    static func play(_ cue: Cue) {
        guard on, let player = player(cue) else { return }
        // Ambient every time: a workout's voice cues leave the session in playback, which would ignore the silent
        // switch and stop the wearer's music. Rewards never play during a live workout, and the cues set their own.
        let session = AVAudioSession.sharedInstance()
        if session.category != .ambient { try? session.setCategory(.ambient) }
        player.currentTime = 0
        player.play()
    }

    /// Stops a cue that is playing, such as a coin's chord when it is put away.
    static func stop(_ cue: Cue) {
        players[cue.file]?.stop()
    }

    private static func player(_ cue: Cue) -> AVAudioPlayer? {
        let name = cue.file
        if let p = players[name] { return p }
        guard !missing.contains(name) else { return nil }
        guard let url = Bundle.main.url(forResource: name, withExtension: "caf"),
              let p = try? AVAudioPlayer(contentsOf: url) else {
            missing.insert(name)
            return nil
        }
        p.prepareToPlay()
        players[name] = p
        return p
    }
}
#endif
