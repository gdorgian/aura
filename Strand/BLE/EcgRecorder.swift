import Foundation
import Observation
import WhoopProtocol
import WhoopStore

// MARK: - One WHOOP MG ECG reading, from the first command to the saved result
//
// The recording sequence is ported from OpenStrap Edge (MIT, Copyright (c) 2026 OpenStrap),
// `lib/ecg/ecg_controller.dart` and the ECG lists in `lib/ble/ble_engine.dart` at 71b7761b; the licence
// notice is in NOTICE. The reading's state machine is `EcgReadingSession`.
//
//   PREPARE  123 wrist, 139 live filtered ECG on, 125 save raw ECG on
//   START    20 abort history, 124 generation start
//   RESTART  20 abort history, 124 generation restart (only when the strap asks for it)
//   CLEANUP  124 stop, 139 off, 125 off (always all three, whatever the earlier ones answered)
//
// Each command waits for its own reply (5 s, no resend). The may-be-running latch goes down BEFORE the
// first ON write and is cleared only after a fully answered cleanup, so a strap left generating by a
// crash or a lost link is stopped on the next connection before anything else. Every exit (done, cancel,
// leaving the app, link loss, a failed command, the time limit) runs the cleanup exactly once, and the
// final result shows only after it.

@MainActor
@Observable
final class EcgRecorder {
    static let shared = EcgRecorder()

    enum Phase: Equatable {
        case idle
        case notReady            // no MG connected with the full bond
        case preparing
        case waiting             // the strap is on: fingers to the clasp
        case recording
        case contactLost
        case saving
        case stopping
        case done(readingId: String)
        case unreadable(reasons: [String])
        case inconclusiveRetry
        case cancelled
        case failed(String)

        var isRunning: Bool {
            switch self {
            case .preparing, .waiting, .recording, .contactLost, .saving, .stopping: return true
            default: return false
            }
        }
    }

    enum Wrist: String, CaseIterable {
        case left, right
        var selection: Whoop5Ecg.WristSelection { self == .left ? .left : .right }
    }

    private(set) var phase: Phase = .idle
    /// The strap's progress through the reading, 0 to 100.
    private(set) var progress = 0
    private(set) var liveHeartRate: Int?
    private(set) var interruptions = 0
    /// The newest samples for the live trace, 100 a second, at most `liveSeconds` of them.
    private(set) var liveSamples: [Int16] = []
    static let liveSeconds = 4
    /// Contact losses that end a reading.
    static let maxInterruptions = EcgReadingSession.maxInterruptions

    /// The wrist the strap is on, remembered between readings.
    var wrist: Wrist {
        get { Wrist(rawValue: UserDefaults.standard.string(forKey: Self.wristKey) ?? "") ?? .left }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: Self.wristKey) }
    }
    private static let wristKey = "aura.ecg.wrist"

    /// Opcode 124's restart argument, as OpenStrap sends it for the strap's explicit restart signal
    /// (`01 03`). The protocol notes say 3 also starts; a distinct restart behaviour is not established.
    static let restartArg: UInt8 = 3

    /// The longest a reading may take from START, waiting for contact included.
    static let timeLimit: TimeInterval = 120

    @ObservationIgnored private weak var ble: BLEManager?
    @ObservationIgnored private var repo: Repository?
    @ObservationIgnored private var session = EcgReadingSession()
    @ObservationIgnored private var retriesUsed = 0
    @ObservationIgnored private var linkGeneration = 0
    @ObservationIgnored private var armed = false
    @ObservationIgnored private var restartInFlight = false
    @ObservationIgnored private var cleanedUp = true
    @ObservationIgnored private var windowStart: Date?
    @ObservationIgnored private var run = 0
    @ObservationIgnored private var timer: Task<Void, Never>?

    /// Wire the recorder to the link once at launch, before the first connection's sync.
    func attach(ble: BLEManager, repo: Repository) {
        self.ble = ble
        self.repo = repo
        ble.onEcgPacket = { [weak self] packet in self?.onPacket(packet) }
        ble.onEcgLinkDown = { [weak self] in self?.onLinkDown() }
        ble.onEcgRecoveryNeeded = { [weak self] in Task { await self?.recover() } }
    }

    /// True when the connected strap can take a reading now.
    var canRecord: Bool { ble?.ecgRecorderReady ?? false }

    // MARK: Entry points

    func start() async {
        guard !phase.isRunning, let ble else { return }
        run &+= 1
        let token = run
        reset()
        guard ble.ecgRecorderReady else { phase = .notReady; return }
        session = EcgReadingSession(retriesUsed: retriesUsed)
        linkGeneration = ble.ecgLinkGeneration
        phase = .preparing
        ble.setEcgRecordingHold(true)
        cleanedUp = false
        // Down before the first ON write, so a strap left on by a crash is stopped next time.
        ble.setEcgMayBeRunning(true)

        let prepared = await runList([(.selectWrist, wrist.selection.rawValue),
                                      (.toggleLabradorFiltered, 1),
                                      (.toggleLabradorRawSave, 1)], abortFirst: false)
        guard stillCurrent(token) else { return }
        guard prepared else { return await finish(token, .failed("prepare")) }

        armed = true
        let started = await runList([(.toggleLabradorDataGeneration, Whoop5Ecg.ControlSignal.start.rawValue)],
                                    abortFirst: true)
        guard stillCurrent(token) else { return }
        guard started else {
            armed = false
            return await finish(token, .failed("start"))
        }
        if phase == .preparing { phase = .waiting }
        timer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.timeLimit))
            guard !Task.isCancelled else { return }
            await self?.finish(token, .failed("timeout"))
        }
    }

    /// After a first inconclusive result: one more reading, after which inconclusive is final.
    func retry() async {
        guard phase == .inconclusiveRetry else { return }
        retriesUsed = 1
        await start()
        retriesUsed = 0
    }

    /// Cancel, or the app left the foreground: stop the strap.
    func cancel() async {
        guard phase.isRunning else { return }
        run &+= 1
        await finish(run, .cancelled)
    }

    /// Back to idle once the result was seen.
    func dismiss() {
        guard !phase.isRunning else { return }
        reset()
        phase = .idle
    }

    // MARK: Packets

    private func onPacket(_ packet: LabradorR17) {
        guard armed, !restartInFlight, let ble, ble.ecgLinkGeneration == linkGeneration else { return }
        liveSamples.append(contentsOf: packet.samples)
        let keep = Self.liveSeconds * EcgReading.sampleRateHz
        if liveSamples.count > keep { liveSamples.removeFirst(liveSamples.count - keep) }

        let hadWindow = !session.window.isEmpty
        let step = session.reduce(packet)
        session = step.session
        if !hadWindow, !session.window.isEmpty, windowStart == nil { windowStart = Date() }
        if packet.progress.raw <= 100 { progress = Int(packet.progress.raw) }
        liveHeartRate = packet.liveHR > 0 ? Int(packet.liveHR) : nil
        interruptions = session.interruptions
        switch session.phase {
        case .waiting: if phase != .preparing { phase = .waiting }
        case .active: phase = .recording
        case .contactLost: phase = .contactLost
        case .done: break
        }
        let token = run
        for effect in step.effects {
            switch effect {
            case .sendRestart: Task { await restart(token) }
            case .fail(let reason): Task { await finish(token, .failed(reason)) }
            case .finished(let outcome): Task { await handle(token, outcome) }
            }
        }
    }

    private func restart(_ token: Int) async {
        guard !restartInFlight else { return }
        restartInFlight = true
        let ok = await runList([(.toggleLabradorDataGeneration, Self.restartArg)],
                               abortFirst: true)
        guard stillCurrent(token) else { return }
        restartInFlight = false
        if !ok { await finish(token, .failed("restart")) }
    }

    private func handle(_ token: Int, _ outcome: EcgReadingOutcome) async {
        armed = false
        timer?.cancel()
        switch outcome.end {
        case .unreadable:
            await finish(token, .unreadable(reasons: outcome.terminal.unreadable.reasons))
        case .inconclusiveOfferRetry:
            await finish(token, .inconclusiveRetry)
        case .completed, .inconclusiveFinal:
            phase = .saving
            let reading = buildReading(outcome)
            do {
                guard let store = await repo?.storeHandle() else { throw CancellationError() }
                try await store.saveEcgReading(reading)
            } catch {
                guard stillCurrent(token) else { return }
                return await finish(token, .failed("save"))
            }
            guard stillCurrent(token) else { return }
            await finish(token, .done(readingId: reading.id))
        }
    }

    private func buildReading(_ outcome: EcgReadingOutcome) -> NewEcgReading {
        let now = Date()
        let start = windowStart ?? now
        let t = outcome.terminal
        return NewEcgReading(
            id: "ecg_\(Int(start.timeIntervalSince1970 * 1000))_\(t.strapSeconds)",
            deviceId: repo?.deviceId ?? "my-whoop",
            wrist: wrist.rawValue, start: start, end: now,
            strapTerminalTs: Int(t.strapSeconds), resultCode: Int(t.arrhythmiaCheckResultRaw),
            category: outcome.savedCategory.rawValue,
            averageHr: t.averageHR > 0 ? Int(t.averageHR) : nil,
            variabilityRaw: t.variabilityRaw.map(Int.init), quality: Int(t.signalQualityRaw),
            unreadableMask: Int(t.unreadable.raw), interruptions: session.interruptions,
            status: outcome.end == .inconclusiveFinal ? "inconclusive" : "completed",
            packets: session.window.map {
                .init(sequence: Int($0.sequence), strapSeconds: $0.strapSeconds.map(Int.init),
                      strapSubseconds: $0.subseconds.map(Int.init), samples: $0.isPlaceholder ? nil : $0.samples)
            })
    }

    // MARK: Link

    private func onLinkDown() {
        guard phase.isRunning else { return }
        // The strap may still be generating; the latch stays, and the next connection stops it.
        run &+= 1
        armed = false
        timer?.cancel()
        cleanedUp = true
        phase = .failed("disconnected")
    }

    /// A new link found a capture latched: stop the strap, then let the sync run.
    private func recover() async {
        guard let ble, !phase.isRunning else { return }
        ble.setEcgRecordingHold(true)
        let ok = await cleanupList()
        if ok { ble.setEcgMayBeRunning(false) }
        ble.setEcgRecordingHold(false)
        ble.requestSync(.connect)
    }

    // MARK: Lists

    /// Send each command in order, each waiting for its reply. Attempt-all: a failed member does not stop
    /// the rest. True only when every member succeeded.
    private func runList(_ members: [(WhoopCommand, UInt8)], abortFirst: Bool) async -> Bool {
        guard let ble else { return false }
        var ok = true
        if abortFirst, await ble.sendEcgAbortHistoryAwaited() != true { ok = false }
        for (command, arg) in members where await ble.sendEcgAwaited(command, arg: arg) != true { ok = false }
        return ok
    }

    private func cleanupList() async -> Bool {
        await runList([(.toggleLabradorDataGeneration, Whoop5Ecg.ControlSignal.stop.rawValue),
                       (.toggleLabradorFiltered, 0),
                       (.toggleLabradorRawSave, 0)], abortFirst: false)
    }

    /// THE one exit. Cleanup runs once per reading; the final phase is set only after it, so a result never
    /// shows while the strap is still on.
    private func finish(_ token: Int, _ final: Phase) async {
        guard token == run else { return }
        armed = false
        restartInFlight = false
        timer?.cancel()
        timer = nil
        guard let ble else { phase = final; return }
        if !cleanedUp {
            cleanedUp = true
            phase = .stopping
            if await cleanupList() { ble.setEcgMayBeRunning(false) }
            ble.setEcgRecordingHold(false)
            if case .done = final { ble.requestSync(.manual) }
        }
        phase = final
    }

    private func stillCurrent(_ token: Int) -> Bool { token == run && phase.isRunning }

    private func reset() {
        progress = 0
        liveHeartRate = nil
        interruptions = 0
        liveSamples = []
        windowStart = nil
        armed = false
        restartInFlight = false
    }
}
