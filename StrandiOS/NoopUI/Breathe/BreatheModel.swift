import Combine
import Foundation
import StrandAnalytics
import StrandDesign
import WhoopStore
import SwiftUI

// MARK: - Breathe (Act 2 §2.8–2.12)
//
// Source of truth: the Breathe screens in `Noop Act 2 - The Day.dc.html`. Release reads the real
// `BreathProtocolCatalog`, drives the strap through `BiofeedbackController`, and scores the sweep with
// `ResonanceEngine`; the HTML's eighteen-row catalog, its sine-wave heart and its 5.5 result exist only
// under `--demo-seed`. Nothing on these five screens treats, diagnoses or claims a clinical effect.

/// One row of the catalog — a real protocol, the locked resonance pace, or the sweep itself.
struct NoopBreatheItem: Identifiable, Equatable {
    enum Kind: Equatable { case paced, guided, sweep }
    let id: String
    let name: String
    let detail: String
    let pattern: String
    /// Stage lengths in seconds, in order. Empty for guided protocols and the sweep.
    let stages: [NoopBreatheStage]
    let kind: Kind
    var sessionSeconds: Int = 360
    /// The catalog protocol the strap paces, when there is one.
    var source: BreathProtocol? = nil

    var cycleSeconds: Double { stages.reduce(0) { $0 + $1.seconds } }

    static func == (lhs: NoopBreatheItem, rhs: NoopBreatheItem) -> Bool { lhs.id == rhs.id }
}

struct NoopBreatheStage: Equatable {
    let phase: BreathPhase
    let seconds: Double
}

struct NoopBreatheGroup: Identifiable {
    let id: String
    let items: [NoopBreatheItem]
    let warning: String?
}

/// What a finished sweep found, persisted so `bfound` and `breathe` survive a relaunch.
struct NoopBreatheSweep: Codable, Equatable {
    struct Point: Codable, Equatable {
        let bpm: Double
        let amplitude: Double?
        /// Clean beat-to-beat intervals the pace was scored from; nil in a sweep saved before it was kept.
        var beats: Int? = nil
    }
    let points: [Point]
    let lockedBpm: Double?
    let date: Date

    /// No beat-to-beat timing arrived at any pace. The sweep scores the swing between heartbeats, so heart rate
    /// alone (a Fitbit sends nothing else) cannot find a pace.
    var heardNoBeats: Bool { !points.isEmpty && points.allSatisfy { $0.beats == 0 } }

    /// Why a sweep cannot start, or nil when it can. With the Fitbit as the only live source no beat timing will
    /// arrive, so the ten minutes would end with no pace. A connected strap always runs it.
    static func blockedReason(strapConnected: Bool, fitbitStreaming: Bool) -> String? {
        guard fitbitStreaming, !strapConnected else { return nil }
        return String(localized: "This test needs beat timing. A Fitbit sends only heart rate, so Aura can't run it.")
    }

    var peak: Point? {
        guard let lockedBpm else { return nil }
        return points.first { $0.bpm == lockedBpm }
    }

    /// How much harder the heart swung at the peak than at the best of the rest, in percent.
    var margin: Int? {
        guard let peak, let top = peak.amplitude else { return nil }
        let rest = points.filter { $0.bpm != peak.bpm }.compactMap(\.amplitude)
        guard let runnerUp = rest.max(), runnerUp > 0 else { return nil }
        return Int(((top / runnerUp - 1) * 100).rounded())
    }
}

@MainActor
@Observable
final class NoopBreatheSession {
    static let shared = NoopBreatheSession()

    /// Five candidates at the engine design's two-minute scoring window. The HTML fixture keeps
    /// its accelerated ninety-second wording, but Release runs the ten minutes it promises.
    static let sweepPaces: [Double] = [6.5, 6.0, 5.5, 5.0, 4.5]
    static let sweepSecondsPerPace = 120
    private static let sweepKey = "noop.breathe.sweep"

    private(set) var controller: BiofeedbackController?
    private(set) var samples: [Double] = []
    private(set) var paceSamples: [Double] = []
    private(set) var sessionStart: Date?
    private(set) var sweepStart: Date?
    private(set) var sweepPaceStart: Date?
    private(set) var sweepSwings: [Int: [Double]] = [:]
    /// Beat-to-beat timing arrived during this sweep. Set once, so the screen redraws for it once.
    private(set) var sweepHeardBeats = false
    private(set) var sweep: NoopBreatheSweep?
    /// The breath the player opens with instead of the wearer's chosen one, from a card that starts one by itself.
    /// Breathe's own Start clears it.
    @ObservationIgnored var once: String?
    /// Demo only: the HTML's `bfound` flag, set once its 30-second sweep settles.
    var demoFound = false

    @ObservationIgnored private var model: AppModel?
    @ObservationIgnored private var ticker: Timer?
    @ObservationIgnored private var sweepWatch: AnyCancellable?

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.sweepKey),
           let stored = try? JSONDecoder().decode(NoopBreatheSweep.self, from: data) {
            sweep = stored
        }
    }


    func attach(model: AppModel, live: LiveState) {
        guard controller == nil else { return }
        self.model = model
        let made = BiofeedbackController(model: model, live: live)
        controller = made
        sweepWatch = made.lastSweepChanges
            .compactMap { $0 }
            .sink { [weak self] result in self?.store(result) }
    }

    var strapCanBuzz: Bool { controller?.canBuzz ?? false }
    /// The cue reaches the wrist now: a strap, or a Fitbit whose channel is open.
    var wristCanBuzz: Bool { strapCanBuzz || FitbitAirLink.shared.cueing }
    /// Settings › Fitness › Session buzzes › Breathing buzzes.
    var buzzesOn: Bool { HapticPrefs.enabled(HapticPrefs.breathing) }

    /// The pace every resonance session uses: the locked one if a sweep found it.
    var lockedPace: Double? {
        return BiofeedbackPrefs.lockedPace
    }

    // MARK: Player

    func startSession(_ item: NoopBreatheItem) {
        stopTicker()
        samples = []
        paceSamples = []
        sessionStart = Date()
        if let controller {
            if let proto = item.source {
                controller.startProtocolSession(proto, sessionMs: item.sessionSeconds * 1000)
            } else if item.id == "noop.resonance", let bpm = lockedPace {
                let cycles = max(1, Int((Double(item.sessionSeconds) * bpm / 60).rounded()))
                controller.startResonanceSession(bpm: bpm, cycles: cycles)
            }
        }
        // The trace is sampled every 140 ms, as the HTML does, so it is read rather than drawn after the fact.
        ticker = Timer.scheduledTimer(withTimeInterval: 0.14, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.sampleHeart(for: item) }
        }
    }

    func endSession() {
        stopTicker()
        controller?.stop()
        if let sessionStart, Date().timeIntervalSince(sessionStart) >= 45 { NoopBiscuitStage.note(.breathed) }
        sessionStart = nil
    }

    private func sampleHeart(for item: NoopBreatheItem) {
        guard let start = sessionStart else { return }
        let t = Date().timeIntervalSince(start)
        let cycle = max(item.cycleSeconds, 1)
        let heart: Double?
        heart = model?.bpm.map(Double.init)
    
        guard let heart else { return }
        samples = Array((samples + [heart]).suffix(96))
        paceSamples = Array((paceSamples + [NoopBreathePacer.breath(item: item, at: t)]).suffix(96))
    }

    private func stopTicker() {
        ticker?.invalidate()
        ticker = nil
    }

    // MARK: Sweep

    func startSweep() {
        stopTicker()
        samples = []
        paceSamples = []
        sweepStart = Date()
        sweepPaceStart = Date()
        sweepSwings = [:]
        sweepHeardBeats = false
        lastSweepIndex = -1
        controller?.startSweep(quick: false, secondsPerPace: Self.sweepSecondsPerPace, paces: Self.sweepPaces)
        ticker = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.sampleSweep() }
        }
    
    }

    /// The step the sweep is on, 0-based, and how far through it (0…1).
    func sweepStep(at date: Date) -> (index: Int, progress: Double) {
        guard case let .resonanceSweep(_, index, _) = controller?.session else { return (0, 0) }
        let t = date.timeIntervalSince(sweepPaceStart ?? date)
        return (index, min(1, t / Double(Self.sweepSecondsPerPace)))
    }

    @ObservationIgnored private var lastSweepIndex = -1

    private func sampleSweep() {
        guard case let .resonanceSweep(_, index, _) = controller?.session else { return }
        if index != lastSweepIndex {
            lastSweepIndex = index
            sweepPaceStart = Date()
        }
        if let bpm = model?.bpm { sweepSwings[index, default: []].append(Double(bpm)) }
        if !sweepHeardBeats, model?.live.rr.isEmpty == false { sweepHeardBeats = true }
    }

    /// The live swing (max − min heart rate) seen at pace `index`, or nil with nothing measured.
    func measuredSwing(_ index: Int) -> Double? {
        guard let beats = sweepSwings[index], beats.count > 4,
              let hi = beats.max(), let lo = beats.min() else { return nil }
        return hi - lo
    }

    var sweepRunning: Bool {
        if case .resonanceSweep = controller?.session { return true }
        return false
    }

    func keepSweep() {
        stopTicker()
        controller?.keepSweep()
        NoopBiscuitStage.note(.breathed)
        sweepStart = nil
    }

    func cancelSweep() {
        stopTicker()
        controller?.stop()
        sweepStart = nil
    }

    private func store(_ result: ResonanceEngine.SweepResult) {
        stopTicker()
        let stored = NoopBreatheSweep(
            points: result.scores.map { .init(bpm: $0.bpm, amplitude: $0.rsaAmplitude, beats: $0.cleanBeats) },
            lockedBpm: result.didLock ? result.lockedBpm : nil,
            date: Date()
        )
        sweep = stored
        if let data = try? JSONEncoder().encode(stored) {
            UserDefaults.standard.set(data, forKey: Self.sweepKey)
        }
    }
}

enum NoopBreathePacer {
    /// Breath fullness 0…1 at `t` seconds: eased up through an inhale, held, eased down through an
    /// exhale. Guided protocols have no tempo and sit at the midpoint.
    static func breath(item: NoopBreatheItem, at t: Double) -> Double {
        state(item: item, at: t).breath
    }

    struct State {
        let breath: Double
        let phase: BreathPhase
        let secondsLeft: Int
    }

    /// The stage running `t` seconds in, counted from the start of the session, with its phase and length.
    static func stage(item: NoopBreatheItem, at t: Double) -> (index: Int, phase: BreathPhase, seconds: Double)? {
        let stages = item.stages.filter { $0.seconds > 0 }
        let cycle = stages.reduce(0) { $0 + $1.seconds }
        guard cycle > 0, t >= 0 else { return nil }
        let round = Int(t / cycle)
        var u = t - Double(round) * cycle
        for (i, stage) in stages.enumerated() {
            if u < stage.seconds { return (round * stages.count + i, stage.phase, stage.seconds) }
            u -= stage.seconds
        }
        return nil
    }

    static func state(item: NoopBreatheItem, at t: Double) -> State {
        let stages = item.stages.filter { $0.seconds > 0 }
        let cycle = stages.reduce(0) { $0 + $1.seconds }
        guard cycle > 0 else { return State(breath: 0.5, phase: .textOnly, secondsLeft: 0) }
        var u = t.truncatingRemainder(dividingBy: cycle)
        var level = 0.0
        for stage in stages {
            if u < stage.seconds {
                let p = u / stage.seconds
                let eased = 0.5 - 0.5 * cos(.pi * p)
                let breath: Double
                switch stage.phase {
                case .inhale: breath = eased
                case .exhale: breath = 1 - eased
                case .hold, .textOnly: breath = level
                }
                return State(breath: breath, phase: stage.phase, secondsLeft: max(1, Int(ceil(stage.seconds - u))))
            }
            u -= stage.seconds
            switch stage.phase {
            case .inhale: level = 1
            case .exhale: level = 0
            case .hold, .textOnly: break
            }
        }
        return State(breath: level, phase: stages.last?.phase ?? .inhale, secondsLeft: 1)
    }

    /// The HTML's sweep pacer: a sine at the candidate's own rate.
    static func sine(rate: Double, at t: Double) -> (breath: Double, inhaling: Bool) {
        let cycle = 60 / rate
        let u = t.truncatingRemainder(dividingBy: cycle) / cycle
        return (0.5 - 0.5 * cos(2 * .pi * u), u < 0.5)
    }
}

enum NoopBreatheCatalog {
    static let defaultID = "coherent_6_6"

    static func groups(lockedPace: Double?, demo: Bool) -> [NoopBreatheGroup] {
        demo ? demoGroups : liveGroups(lockedPace: lockedPace)
    }

    static func item(id: String, lockedPace: Double?, demo: Bool) -> NoopBreatheItem {
        let all = groups(lockedPace: lockedPace, demo: demo).flatMap(\.items)
        return all.first { $0.id == id && $0.kind != .sweep }
            ?? all.first { $0.id == (demo ? "demo.coherent" : defaultID) }
            ?? all[0]
    }

    /// The count word for the title — the catalog decides how many there are, not the design.
    static func countWord(_ groups: [NoopBreatheGroup]) -> String {
        // The HTML counts every row, the sweep included: eighteen.
        let n = groups.flatMap(\.items).count
        // Other languages take the digit, which needs no agreement.
        guard (Bundle.main.preferredLocalizations.first ?? "en").hasPrefix("en") else { return "\(n)" }
        let words = ["Zero", "One", "Two", "Three", "Four", "Five", "Six", "Seven", "Eight", "Nine", "Ten",
                     "Eleven", "Twelve", "Thirteen", "Fourteen", "Fifteen", "Sixteen", "Seventeen", "Eighteen",
                     "Nineteen", "Twenty"]
        if n < words.count { return words[n] }
        let units = ["", "-one", "-two", "-three", "-four", "-five", "-six", "-seven", "-eight", "-nine"]
        return n < 30 ? "Twenty" + units[n - 20] : "\(n)"
    }

    // MARK: Release — the real catalog, grouped by what each protocol is for

    private static let settle = ["relax_4_6", "coherent_6_6", "box_4_4_4_4", "four_seven_eight",
                                 "diaphragmatic_4_2_6", "deep_4_2_6", "qigong"]
    private static let lift = ["bhastrika", "kapalabhati", "breath_of_fire", "wim_hof", "holotropic",
                               "tummo", "shamanic", "presence_mid", "presence_punching"]

    private static func liveGroups(lockedPace: Double?) -> [NoopBreatheGroup] {
        let all = BreathProtocolCatalog.all.map(item(from:))
        var steady = all.filter { !settle.contains($0.id) && !lift.contains($0.id) }
        if let lockedPace {
            let half = 30 / lockedPace
            steady.insert(NoopBreatheItem(
                id: "noop.resonance", name: "Resonance",
                detail: "Whatever your sweep found. Locked to you.",
                pattern: "\(clock(half)) · \(clock(half))",
                stages: [.init(phase: .inhale, seconds: half), .init(phase: .exhale, seconds: half)],
                kind: .paced, sessionSeconds: 600
            ), at: 0)
        }
        return [
            NoopBreatheGroup(id: "To settle", items: settle.compactMap { id in all.first { $0.id == id } }, warning: nil),
            NoopBreatheGroup(id: "To steady", items: steady, warning: nil),
            NoopBreatheGroup(
                id: "To lift",
                items: lift.compactMap { id in all.first { $0.id == id } },
                warning: "These are forceful. Sitting or lying only, never while driving, and stop at the first sign of light-headedness."
            ),
            NoopBreatheGroup(id: "To measure", items: [sweepItem], warning: nil)
        ].filter { !$0.items.isEmpty }
    }

    private static func item(from proto: BreathProtocol) -> NoopBreatheItem {
        let stages = proto.stages.filter { $0.durationMs > 0 }
            .map { NoopBreatheStage(phase: $0.type, seconds: Double($0.durationMs) / 1000) }
        let guided = proto.mode == .guided || stages.isEmpty
        return NoopBreatheItem(
            id: proto.id,
            name: proto.title,
            detail: proto.subtitle,
            pattern: guided ? String(localized: "guided") : stages.map { clock($0.seconds) }.joined(separator: " · "),
            stages: stages,
            kind: guided ? .guided : .paced,
            sessionSeconds: max(60, proto.recommendedDurationMs / 1000),
            source: proto
        )
    }

    static func clock(_ seconds: Double) -> String {
        let rounded = (seconds * 10).rounded() / 10
        return rounded == rounded.rounded() ? String(Int(rounded)) : String(format: "%.1f", locale: AppLanguage.activeLocale, rounded)
    }

    private static let sweepItem = NoopBreatheItem(
        id: "noop.sweep", name: "Find your pace", detail: "The resonance sweep. Ten minutes, once.",
        pattern: "sweep", stages: [], kind: .sweep
    )

    // MARK: Demo — the HTML's `PROTOS`, verbatim

    private static func demo(_ id: String, _ name: String, _ detail: String, _ pattern: String, _ cycle: Double,
                             kind: NoopBreatheItem.Kind = .paced) -> NoopBreatheItem {
        // The prototype paces every row as half in, half out over its cycle.
        NoopBreatheItem(id: "demo." + id, name: name, detail: detail, pattern: pattern,
                        stages: [.init(phase: .inhale, seconds: cycle / 2), .init(phase: .exhale, seconds: cycle / 2)],
                        kind: kind)
    }

    private static let demoGroups: [NoopBreatheGroup] = [
        NoopBreatheGroup(id: "To settle", items: [
            demo("coherent", "Coherent 6-6", "Six seconds in, six out. The default until a sweep says otherwise.", "6 · 6", 12),
            demo("box", "Box", "Equal four counts. The one on today\u{2019}s orb.", "4 · 4 · 4 · 4", 16),
            demo("478", "4-7-8", "Long hold, longer out. For getting to sleep.", "4 · 7 · 8", 19),
            demo("diaphragmatic", "Diaphragmatic", "Slow and low, no counting to speak of.", "5 · 5", 10),
            demo("extended", "Extended exhale", "Twice as long out as in.", "4 · 8", 12)
        ], warning: nil),
        NoopBreatheGroup(id: "To steady", items: [
            demo("nostril", "Alternate Nostril", "Alternating sides, hands involved.", "4 · 4 · 4", 12),
            demo("buteyko", "Buteyko", "Reduced volume, light air hunger.", "3 · 3 · 6", 12),
            demo("resonance", "Resonance", "Whatever your sweep found. Locked to you.", "5.5 · 5.5", 11),
            demo("ujjayi", "Ujjayi", "Narrowed throat, audible and even.", "5 · 5", 10)
        ], warning: nil),
        NoopBreatheGroup(id: "To lift", items: [
            demo("bhastrika", "Bhastrika", "Forceful and fast, in and out.", "1 · 1", 2),
            demo("kapalabhati", "Kapalabhati", "Sharp exhales, passive inhales.", "0.5 · 1", 1.5),
            demo("fire", "Breath of fire", "Rapid and even through the nose.", "1 · 1", 2),
            demo("wimhof", "Wim Hof rounds", "Thirty deep breaths, then a hold.", "30 + hold", 3),
            demo("holotropic", "Holotropic", "Sustained fast breathing, long session.", "free", 3)
        ], warning: "These four are forceful. Sitting or lying only, never while driving, and stop at the first sign of light-headedness."),
        NoopBreatheGroup(id: "To measure", items: [
            NoopBreatheItem(id: "noop.sweep", name: "Find your pace", detail: "The resonance sweep. Ten minutes, once.",
                            pattern: "sweep", stages: [], kind: .sweep),
            demo("co2", "CO\u{2082} tolerance", "One comfortable hold, timed.", "hold", 10),
            demo("bolt", "BOLT score", "Breath-hold time after a normal exhale.", "hold", 10),
            demo("resting", "Resting check", "Two minutes of nothing, for a baseline.", "\u{2014}", 10)
        ], warning: nil)
    ]
}

/// Rates as the HTML says them: "Five and a half a minute".
enum NoopBreatheWords {
    static func half(_ value: Double) -> String {
        let halves = Int((value * 2).rounded())
        let whole = halves / 2
        let names = ["Zero", "One", "Two", "Three", "Four", "Five", "Six", "Seven", "Eight", "Nine", "Ten",
                     "Eleven", "Twelve", "Thirteen", "Fourteen", "Fifteen"]
        guard (Bundle.main.preferredLocalizations.first ?? "en").hasPrefix("en") else {
            return (Double(halves) / 2).formatted(.number.precision(.fractionLength(0...1)).locale(AppLanguage.activeLocale))
        }
        let base = whole < names.count ? names[whole] : "\(whole)"
        return halves % 2 == 0 ? base : base + " and a half"
    }

    static func rate(_ bpm: Double) -> String { String(format: "%.1f", locale: AppLanguage.activeLocale, bpm) }
}
