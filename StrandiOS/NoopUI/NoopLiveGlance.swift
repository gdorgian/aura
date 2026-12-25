import Combine
import Observation
import SwiftUI

/// The few strap facts the Aura screens draw.
///
/// `LiveState` publishes sixty-odd properties — the BLE log, R-R buffers, raw sample windows, offload
/// counters — and a view that observes it re-renders on every one of them: dozens of times a second
/// during a sync. The shell and Today used to observe it directly, so the whole app re-laid itself out
/// behind every log line. Observe this instead. It republishes only when one of these values changes.
@MainActor
@Observable
final class NoopLiveGlance {
    private(set) var connected = false
    private(set) var bonded = false
    /// No strap is connected and the Fitbit is sending heart rate (`FitbitLiveLink`).
    private(set) var fitbitLive = false
    /// A live heart rate may be shown: from a connected strap, or from the Fitbit.
    var showsHeartRate: Bool { connected || fitbitLive }
    /// Heart rate lives in its own object: it changes every few seconds, and everything that observes
    /// the glance (the shell, Today) would otherwise re-render with it. Only the views that show it
    /// observe `heart`, through `NoopLiveBPMReader`.
    let heart = NoopLiveHeart()
    /// The newest heart rate the screens may show, read without observing it.
    var heartRate: Int? { heart.bpmStore }
    /// Whole percent, so a millivolt wobble that rounds to the same figure redraws nothing.
    private(set) var batteryPercent: Int? = nil
    /// A history offload is running: the battery pill draws its sync line.
    private(set) var syncing = false
    /// On the charger and taking charge.
    private(set) var charging = false

    /// The strap's newest heart rate, kept while the screens are not told of it.
    @ObservationIgnored private var latestHeartRate: Int?
    @ObservationIgnored private var bound: ObjectIdentifier?
    @ObservationIgnored private var subscriptions: Set<AnyCancellable> = []

    /// Idempotent: binding the same `LiveState` twice keeps the first subscription.
    func bind(to live: LiveState) {
        let id = ObjectIdentifier(live)
        guard bound != id else { return }
        bound = id
        subscriptions.removeAll()

        connected = live.connected
        bonded = live.bonded
        heart.bpm = live.heartRate
        latestHeartRate = live.heartRate
        batteryPercent = live.batteryPct.map { Int($0.rounded()) }
        syncing = live.backfilling
        charging = live.charging == true

        live.connectedChanges.removeDuplicates().receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.connected = $0 }.store(in: &subscriptions)
        live.bondedChanges.removeDuplicates().receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.bonded = $0 }.store(in: &subscriptions)
        FitbitLiveLink.shared.streamingChanges.removeDuplicates().receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.fitbitLive = $0 }.store(in: &subscriptions)
        // Heart rate reaches the screens only while someone can see them: a strap that streams it all day
        // otherwise rebuilt the whole app on every beat with the phone locked. The Live Activity reads
        // `LiveState` itself and keeps every beat. Back in the foreground, the latest value lands at once.
        live.heartRateChanges.removeDuplicates().receive(on: DispatchQueue.main)
            .sink { [weak self] in
                self?.latestHeartRate = $0
                if UIApplication.shared.applicationState == .active { self?.heart.bpm = $0 }
            }.store(in: &subscriptions)
        NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in
                guard let self, self.heart.bpm != self.latestHeartRate else { return }
                self.heart.bpm = self.latestHeartRate
            }.store(in: &subscriptions)
        live.batteryPctChanges.map { $0.map { Int($0.rounded()) } }.removeDuplicates().receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.batteryPercent = $0 }.store(in: &subscriptions)
        // Read after the hop, when both are settled: between two passes of one backlog the sync goes on.
        Publishers.Merge(live.backfillingChanges, live.syncChainContinuesChanges).receive(on: DispatchQueue.main)
            .sink { [weak self, weak live] _ in
                guard let self, let live else { return }
                let now = live.backfilling || live.syncChainContinues || NoopStrapDemo.current == .syncing
                if self.syncing != now { self.syncing = now }
            }.store(in: &subscriptions)
        live.chargingChanges.map { $0 == true }.removeDuplicates().receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.charging = $0 }.store(in: &subscriptions)
    }
}


/// What the strap is doing, in one value every screen reads the same way.
///
/// Derived from `LiveState`, never stored: the Bluetooth layer keeps setting its own flags, so the
/// connection path is untouched. Before this, each screen read `connected` alone and called a 5.0/MG
/// that streamed heart rate without a secure bond "Connected and reading", though history could not
/// sync; and the pairing guidance the Bluetooth layer writes reached no screen.
enum StrapStatus: Equatable {
    case offline
    /// The link is up; the strap has not started sending yet.
    case connecting
    /// A 5.0/MG streams heart rate over the open profile without the secure bond: no history, no buzz.
    case liveHeartRateOnly
    case ready
    case syncing
    case needsYou(StrapProblem)

    @MainActor init(_ live: LiveState) {
        #if DEBUG
        // Simulator check of the locked-strap notice: `--noop-strap-held`.
        if CommandLine.arguments.contains("--noop-strap-held") { self = .needsYou(.historyHeld); return }
        #endif
        self = Self.resolve(connected: live.connected, bonded: live.bonded, encryptedBond: live.encryptedBond,
                            backfilling: live.backfilling, pairingHint: live.pairingHint,
                            reconnectGuide: live.reconnectGuide, needsReboot: live.strapNeedsReboot,
                            historyHeld: StrapHistoryHold.isHeld(historyEmpty: live.historySyncExperimental,
                                                                 firmware: live.strapFirmware,
                                                                 lockStatus: live.strapLockStatus))
    }

    /// Pure, so the precedence is testable: a problem the person has to act on wins, then a running sync.
    /// A held history wins over a sync too: the strap's offloads keep running and return nothing.
    static func resolve(connected: Bool, bonded: Bool, encryptedBond: Bool, backfilling: Bool,
                        pairingHint: String?, reconnectGuide: String?, needsReboot: Bool,
                        historyHeld: Bool = false) -> StrapStatus {
        if reconnectGuide != nil { return .needsYou(.pairingReset) }
        if let hint = pairingHint { return .needsYou(StrapProblem(pairingHint: hint)) }
        if connected && needsReboot { return .needsYou(.behind) }
        guard connected else { return .offline }
        if historyHeld { return .needsYou(.historyHeld) }
        if backfilling { return .syncing }
        guard bonded else { return .connecting }
        return encryptedBond ? .ready : .liveHeartRateOnly
    }

    /// The status line in Strap controls.
    var title: String {
        switch self {
        case .offline: String(localized: "Disconnected")
        case .connecting: String(localized: "Connecting…")
        case .liveHeartRateOnly: String(localized: "Live heart rate only")
        case .ready: String(localized: "Connected and reading")
        case .syncing: String(localized: "Syncing history")
        case .needsYou(let problem): problem.title
        }
    }

    /// The link is up, whatever else is going on.
    var isLinked: Bool {
        switch self {
        case .offline: false
        case .needsYou(let problem): problem == .behind || problem == .handshakeOff || problem == .historyHeld
        default: true
        }
    }
}

/// A strap problem only the person can fix, from the guidance the Bluetooth layer writes.
enum StrapProblem: Equatable {
    /// The strap refuses the secure bond: still held by the WHOOP app, or an old phone pairing.
    case refusesToPair
    /// Same, and Aura stopped retrying.
    case pairingPaused
    /// The handshake never completes, so Aura switched it off and keeps live heart rate.
    case handshakeOff
    /// The strap never answers the handshake; Aura stopped retrying.
    case handshakeUnanswered
    /// The strap's pairing was reset (firmware update or the WHOOP app), so it must be paired again.
    case pairingReset
    /// The strap holds newer data that is not coming across.
    case behind
    /// The strap's firmware holds its stored history back until a WHOOP certificate is on it.
    case historyHeld
    /// A WHOOP 4.0 refuses the secure bond. Its own case: the 4.0 has no tap-until-blue pairing mode.
    case whoop4Refused

    /// The Bluetooth layer writes these hints as text from `BondRefusalGiveUp`; matching its own
    /// functions keeps that layer untouched. Any other hint is the plain refusal.
    init(pairingHint hint: String) {
        switch hint {
        case BondRefusalGiveUp.helloSuppressedHint(): self = .handshakeOff
        case BondRefusalGiveUp.pausedHintHandshakeUnanswered(): self = .handshakeUnanswered
        case BondRefusalGiveUp.pausedHint(): self = .pairingPaused
        case BondRefusalGiveUp.whoop4RefusedHint(): self = .whoop4Refused
        default: self = .refusesToPair
        }
    }

    var title: String {
        switch self {
        case .refusesToPair: String(localized: "Your strap won't pair")
        case .pairingPaused: String(localized: "Aura stopped trying to pair")
        case .handshakeOff: String(localized: "Live heart rate only")
        case .handshakeUnanswered: String(localized: "Your strap doesn't answer")
        case .pairingReset: String(localized: "Pair your strap again")
        case .behind: String(localized: "Strap data is stuck")
        case .historyHeld: String(localized: "Strap is holding its history")
        case .whoop4Refused: String(localized: "Your strap won't pair securely")
        }
    }

    var detail: String {
        switch self {
        case .refusesToPair, .pairingPaused:
            String(localized: "The WHOOP app may still hold it, or this iPhone has an old pairing. Close the WHOOP app. Tap the strap until its lights flash blue. If it is listed in Settings › Bluetooth, choose Forget This Device. Then tap Reconnect.")
        case .handshakeOff:
            String(localized: "The secure link never completes, so Aura keeps only heart rate. History, motion, skin temperature, SpO₂ and breathing wait until it pairs. Tap the strap until its lights flash blue, then tap Reconnect.")
        case .handshakeUnanswered:
            String(localized: "The secure link never completes and drops after a few seconds, so Aura stopped retrying to save both batteries. Tap Reconnect to try again. If it keeps happening, share your strap log.")
        case .pairingReset:
            String(localized: "A WHOOP update or the WHOOP app reset its pairing. Close the WHOOP app. Forget the strap in Settings › Bluetooth. Tap the strap until its lights flash blue, then tap Reconnect.")
        case .behind:
            String(localized: "Your strap holds newer data that isn't coming across. Aura is trying to recover it. If it lasts, restarting the strap usually clears it.")
        case .historyHeld:
            String(localized: "This strap's firmware keeps its stored history until a WHOOP membership renews it. Your data in Aura is safe. Charging or pairing again won't change this. Live heart rate still records while the strap stays connected, and Aura builds your sleep from it, less exactly.")
        case .whoop4Refused:
            String(localized: "Aura can see the strap, but it refuses the encrypted connection, so history can't sync. The WHOOP app may still hold it, or this iPhone has an old pairing. Close the WHOOP app. If the strap is listed in Settings › Bluetooth, choose Forget This Device. Then tap Reconnect.")
        }
    }
}

/// The strap's heart rate, on its own so a new beat redraws only the views that show it.
@MainActor
@Observable
final class NoopLiveHeart {
    fileprivate(set) var bpm: Int? {
        get { access(keyPath: \.bpm); return bpmStore }
        set { withMutation(keyPath: \.bpm) { bpmStore = newValue } }
    }
    /// The same value, read without observing it (`NoopLiveGlance.heartRate`).
    @ObservationIgnored fileprivate var bpmStore: Int?
}

/// Hands its content the live heart rate, nil while the strap is away or when `off` (a past day).
/// Only this view observes the heart rate, so a new one redraws its content and nothing around it.
struct NoopLiveBPMReader<Content: View>: View {
    var off = false
    @ViewBuilder let content: (Int?) -> Content
    @Environment(NoopLiveGlance.self) private var glance

    var body: some View {
        Reading(glance: glance, heart: glance.heart, off: off, content: content)
    }

    private struct Reading: View {
        var glance: NoopLiveGlance
        let heart: NoopLiveHeart
        let off: Bool
        let content: (Int?) -> Content

        var body: some View { content(off || !glance.showsHeartRate ? nil : heart.bpm) }
    }
}
