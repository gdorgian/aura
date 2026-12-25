import Foundation
import Combine
import CoreBluetooth
import Observation

/// Step 7b of the Fitbit work: the buzz and the battery, straight from the Fitbit, over its
/// tracker channel with the public BOOTSTRAP key (`FitbitGoldenGate`). A probe proved it on a real Air:
/// one pulse at the wearer's own strength, the battery from `/md/606`, and Google Health syncing after the hand-back.
///
/// One job at a time, only when the wearer asks (each session briefly takes the channel from Google Health):
/// connect to the Fitbit Aura met for live heart rate, open the session, read the battery (and buzz), then hand the
/// channel back with a session that refuses every identity, so the Air resets the link and Google Health shakes
/// hands alone. The live heart-rate link pauses meanwhile.
@MainActor
@Observable
final class FitbitAirLink: NSObject {
    static let shared = FitbitAirLink()

    enum Status: Equatable {
        case idle
        case working(Job)
        case done(Job)
        case failed(String)
    }

    enum Job: Equatable { case buzz, battery, wake, cues }

    /// `statusChanges` is for `FitbitAlarm`, which follows a wake buzz to its end: it sends in the setter, before the
    /// value lands, on every write, and replays the current value on subscribe.
    private(set) var status: Status {
        get { access(keyPath: \.status); return statusStore }
        set {
            statusChanges.send(newValue)
            withMutation(keyPath: \.status) { statusStore = newValue }
        }
    }
    @ObservationIgnored private var statusStore = Status.idle
    let statusChanges = CurrentValueSubject<Status, Never>(.idle)

    // MARK: The battery the Fitbit itself reported

    static let batteryKey = "noop.fitbit.battery"
    static let chargingKey = "noop.fitbit.battery.charging"
    static let batteryAtKey = "noop.fitbit.battery.at"

    struct Battery: Equatable {
        var level: Int
        var charging: Bool
        var at: Date?
        /// Read from the Fitbit itself, not Google's last report.
        var own: Bool
    }

    /// The newer of the battery Google last heard from the tracker and the one the Fitbit itself reported.
    static func newest(google: Int?, googleAt: Date?, fitbit: Int?, fitbitCharging: Bool, fitbitAt: Date?) -> Battery? {
        let own = fitbit.map { Battery(level: $0, charging: fitbitCharging, at: fitbitAt, own: true) }
        let theirs = google.map { Battery(level: $0, charging: false, at: googleAt, own: false) }
        guard let own else { return theirs }
        guard let theirs else { return own }
        return (own.at ?? .distantPast) >= (theirs.at ?? .distantPast) ? own : theirs
    }

    static var battery: Battery? {
        let d = UserDefaults.standard
        return newest(google: GoogleHealthLink.shared.trackerBattery, googleAt: GoogleHealthLink.shared.trackerLastSync,
                      fitbit: d.object(forKey: batteryKey) as? Int, fitbitCharging: d.bool(forKey: chargingKey),
                      fitbitAt: d.object(forKey: batteryAtKey) as? Date)
    }

    /// Aura has met the Fitbit over Bluetooth (step 6b), so it can reach it.
    static var available: Bool { UserDefaults.standard.string(forKey: FitbitLiveLink.peripheralKey) != nil }

    // MARK: Job

    var isBusy: Bool { if case .working = status { return true } else { return false } }

    func buzz() {
        // The channel is open for a session: the pulse goes out on it.
        if status == .working(.cues) { if cues.ask(at: Date()) { schedule() }; return }
        run(.buzz)
    }
    /// The alarm (15 pulses were too light): about 60 s of pulses,
    /// then the wearer's strength back.
    func wake() {
        stopPulses = false
        // A session's pulses give way to the alarm, on the channel they already opened when it is still theirs.
        guard status == .working(.cues) else { run(.wake); return }
        status = .working(.wake)
        if phase == .handBack || closing { wakeOwed = true; return }
        job = .wake
        arm(120)
        cueWait?.cancel()
        if let own, !sending { pulse(Self.wakePattern(own: own), own: own) }
    }

    /// Stops a running wake buzz: the wearer's strength is put back at once.
    func stopWake() { stopPulses = true }
    @ObservationIgnored private var stopPulses = false

    /// Strengths for the wake buzz: each change is one pulse, so alternate and end on the wearer's own.
    nonisolated static func wakePattern(own: Int, pulses: Int = 30) -> [Int] {
        let other = own == 2 ? 3 : 2
        var out = (0..<pulses).map { $0 % 2 == 0 ? other : own }
        if out.last != own { out.append(own) }
        return out
    }
    func readBattery() { run(.battery) }

    // MARK: A session's pulses (`FitbitCues`)

    @ObservationIgnored private var cues = FitbitCues()
    @ObservationIgnored private var opening: Task<Void, Never>?
    @ObservationIgnored private var cueWait: Task<Void, Never>?
    /// The wearer's own strength, read once the channel is open for a session.
    @ObservationIgnored private var own: Int?
    @ObservationIgnored private var sending = false
    @ObservationIgnored private var closing = false
    @ObservationIgnored private var misses = 0
    @ObservationIgnored private var wakeOwed = false
    /// Not before this: a Fitbit that could not be reached is tried again after a breath, not at once.
    @ObservationIgnored private var restUntil = Date.distantPast
    /// The channel is open and a session's pulses reach the wrist.
    private(set) var cueing = false

    /// The Fitbit takes a session's pulses: Aura has met one, its Bluetooth link is on, and no strap is on the wrist.
    private var takesCues: Bool { FitbitAlarm.buzzes(strapBuzzes: FitbitLiveLink.shared.strapTakesBuzz) }

    /// The pulses of a timer, a lift's rest or a breathing session, whose times are known. Replaces the earlier
    /// ones of the same `source`; none ends them. The caller has asked its Settings switch.
    func plan(_ source: FitbitCues.Source, at dates: [Date]) {
        guard !dates.isEmpty || cues.planned[source] != nil else { return }
        cues.plan(source, at: dates)
        schedule()
    }

    /// One pulse as soon as the Fitbit can be reached, for a moment nobody could foresee.
    func cue() {
        if takesCues, cues.ask(at: Date()) { schedule() }
    }

    /// Opens the channel in time for the next pulse, or gives an open one its new plan.
    private func schedule() {
        opening?.cancel()
        opening = nil
        if isBusy {
            if job == .cues { nextPulse() }
            return   // any other job plans again when it ends
        }
        let now = Date()
        guard let next = cues.next(at: now) else { return }
        let wait = max(FitbitCues.opensIn(for: next, now: now), restUntil.timeIntervalSince(now))
        opening = Task { [weak self] in
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            guard !Task.isCancelled, let self else { return }
            guard self.takesCues else {
                // A strap has the buzz now: ask again for the next one.
                self.cues.taken(at: next)
                self.schedule()
                return
            }
            self.run(.cues)
        }
    }

    /// Sends the pulse that is due, waits for one that is close, or hands the channel back.
    private func nextPulse() {
        guard job == .cues, phase == .session, let own, !sending, !closing else { return }
        cueWait?.cancel()
        let now = Date()
        let next = misses < 2 ? cues.next(at: now) : nil
        guard let next, FitbitCues.waits(for: next, now: now) else { close(own); return }
        guard next <= now else {
            cueWait = Task { [weak self] in
                try? await Task.sleep(for: .seconds(next.timeIntervalSinceNow))
                if !Task.isCancelled { self?.nextPulse() }
            }
            return
        }
        cues.taken(at: now)
        sending = true
        request(FitbitCoAP.post, ["settings"], Self.onePulse(own)) { [weak self] m in
            guard let self else { return }
            self.sending = false
            self.misses = m?.code == 0x44 ? 0 : self.misses + 1
            if self.job == .wake { self.pulse(Self.wakePattern(own: own), own: own) } else { self.nextPulse() }
        }
    }

    /// The last pulse has had its moment: make sure the wearer's strength stayed, and hand back.
    private func close(_ own: Int) {
        closing = true
        let thisRun = runID
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self, self.runID == thisRun, self.phase == .session else { return }
            self.check(own)
        }
    }

    /// [other, own] in one message: one pulse at the wearer's own strength, which stays set.
    nonisolated static func onePulse(_ own: Int) -> Data { FitbitAirResources.haptics([own == 2 ? 3 : 2, own]) }

    private enum Phase { case connecting, session, handBack }

    private static let tracker = CBUUID(string: "ABBAFF00-E56A-484C-B832-8B17CF6CBFE8")
    private static let trackerTX = CBUUID(string: "ABBAFF01-E56A-484C-B832-8B17CF6CBFE8")
    private static let trackerRX = CBUUID(string: "ABBAFF02-E56A-484C-B832-8B17CF6CBFE8")

    @ObservationIgnored private var job: Job?
    @ObservationIgnored private var phase = Phase.connecting
    @ObservationIgnored private var outcome: Status = .idle
    @ObservationIgnored private var runID = 0
    @ObservationIgnored private var central: CBCentralManager?
    @ObservationIgnored private var air: CBPeripheral?
    @ObservationIgnored private var tx: CBCharacteristic?
    @ObservationIgnored private var rx: CBCharacteristic?
    @ObservationIgnored private var writes: [Data] = []
    private let gattlink = FitbitGattlink()
    @ObservationIgnored private var dtls = FitbitDTLSServer(key: { _ in nil })
    @ObservationIgnored private var stream = Data()
    @ObservationIgnored private var ipID: UInt16 = 0
    @ObservationIgnored private var attempts = 0
    @ObservationIgnored private var raceRetry = false
    @ObservationIgnored private var reconnected = false
    @ObservationIgnored private var messageID = UInt16.random(in: 0...0xffff)
    @ObservationIgnored private var waiting: [Data: (FitbitCoAP.Message?) -> Void] = [:]

    private func run(_ j: Job) {
        guard !isBusy, Self.available else { return }
        begin(j)
    }

    private func begin(_ j: Job) {
        job = j
        own = nil; sending = false; closing = false; misses = 0
        runID += 1
        status = .working(j)
        phase = .connecting
        attempts = 0
        reconnected = false
        outcome = .failed(String(localized: "Your Fitbit didn\u{2019}t answer. Keep it close and try again."))
        // A session keeps its live heart rate, as the alarm does: letting it go made the Air drop the link, and with
        // the phone locked it is what keeps Aura awake between two pulses.
        if j == .cues { FitbitLiveLink.shared.need(.cues, true) } else { FitbitLiveLink.shared.hold(true) }
        wire()
        if let central, central.state == .poweredOn { connect() }
        else if central == nil { central = CBCentralManager(delegate: self, queue: .main) }
        arm(j == .wake ? 120 : 40)
    }

    /// Ends the job if it is still running after `seconds`. A session whose channel opened has no such end: it lasts
    /// as long as its pulses are close together.
    private func arm(_ seconds: TimeInterval) {
        let thisRun = runID, started = job
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            guard let self, self.runID == thisRun, self.isBusy, self.job == started else { return }
            if started == .cues, self.own != nil { return }
            if self.phase == .session { self.handBack() } else { self.finish() }
        }
    }

    private func connect() {
        guard let id = UserDefaults.standard.string(forKey: FitbitLiveLink.peripheralKey).flatMap(UUID.init(uuidString:)),
              let p = central?.retrievePeripherals(withIdentifiers: [id]).first else { finish(); return }
        air = p
        p.delegate = self
        if p.state == .connected { p.discoverServices([Self.tracker]) } else { central?.connect(p) }
    }

    private func startSession() {
        guard isBusy, let air, phase != .handBack else { return }
        phase = .session
        attempts += 1
        raceRetry = false
        gattlink.maxPacket = air.maximumWriteValueLength(for: .withoutResponse)
        dtls = FitbitDTLSServer(key: { $0 == FitbitGoldenGate.bootstrapIdentity ? FitbitGoldenGate.bootstrapKey : nil })
        stream = Data()
        gattlink.reset()
        let attempt = attempts, thisRun = runID
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
            guard let self, self.runID == thisRun, self.attempts == attempt else { return }
            self.retry()
        }
    }

    private func retry() {
        guard phase == .session, !dtls.established else { return }
        if attempts < 3 { startSession() } else {
            outcome = .failed(String(localized: "Your Fitbit is busy with Google Health. Try again in a minute."))
            handBack()
        }
    }

    private func wire() {
        gattlink.write = { [weak self] packet in self?.write(packet) }
        gattlink.onReady = {}
        gattlink.onResetRequest = { [weak self] in
            guard let self else { return false }
            if self.phase == .handBack {
                // The Air reset the link after the refusal: go silent, Google Health takes over.
                DispatchQueue.main.async { self.finish() }
                return false
            }
            return true
        }
        gattlink.onData = { [weak self] data in
            guard let self else { return }
            self.stream += data
            for datagram in FitbitIP.take(from: &self.stream) { self.handle(self.dtls.receive(datagram)) }
        }
    }

    private func handle(_ events: [FitbitDTLSServer.Event]) {
        for event in events {
            switch event {
            case .send(let d):
                ipID &+= 1
                gattlink.send(FitbitIP.packet(d, id: ipID))
            case .established:
                if phase == .session { if job == .cues { readStrength() } else { readBatteryThenBuzz() } }
            case .app(let d):
                coap(d)
            case .failed where phase == .session && !dtls.established && dtls.identity != nil && !raceRetry:
                // We took the key exchange, but the Air's Finished was keyed to Google Health's answer: it won the
                // race (probe run 2, 28 Nov). Retry soon, not at the deadline.
                raceRetry = true
                let attempt = attempts, thisRun = runID
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                    guard let self, self.runID == thisRun, self.attempts == attempt else { return }
                    self.retry()
                }
            case .refused, .alert, .failed:
                break
            }
        }
    }

    private func coap(_ d: Data) {
        guard let m = FitbitCoAP.parse(d) else { return }
        if m.isRequest { sendApp(FitbitCoAP.answer(m)); return }
        if m.type == 0 { sendApp(FitbitCoAP.emptyAck(m.id)) }
        guard m.code != 0, let done = waiting.removeValue(forKey: m.token) else { return }
        done(m)
    }

    private func sendApp(_ coap: Data) {
        guard let record = dtls.send(app: coap) else { return }
        handle([.send(record)])
    }

    private func request(_ code: UInt8, _ path: [String], _ payload: Data = Data(),
                         done: @escaping (FitbitCoAP.Message?) -> Void) {
        messageID &+= 1
        let token = Data((0..<4).map { _ in UInt8.random(in: 0...255) })
        waiting[token] = done
        sendApp(FitbitCoAP.request(code, path: path, id: messageID, token: token, payload: payload))
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
            self?.waiting.removeValue(forKey: token)?(nil)
        }
    }

    private func readBatteryThenBuzz() {
        request(FitbitCoAP.get, ["md", "606"]) { [weak self] m in
            guard let self else { return }
            if let m, m.code == 0x45, let b = FitbitAirResources.battery(m.payload), let level = b.level, (0...100).contains(level) {
                let d = UserDefaults.standard
                d.set(level, forKey: Self.batteryKey)
                d.set(b.onCharger ?? false, forKey: Self.chargingKey)
                d.set(Date(), forKey: Self.batteryAtKey)
                if self.job == .battery { self.outcome = .done(.battery) }
            }
            if self.job == .battery { self.handBack() } else { self.readStrength() }
        }
    }

    private func readStrength() {
        request(FitbitCoAP.put, ["settings"], FitbitAirResources.readHaptics) { [weak self] m in
            guard let self else { return }
            guard let strength = m.flatMap({ FitbitAirResources.hapticStrength($0.payload) }) else {
                self.outcome = .failed(String(localized: "Your Fitbit\u{2019}s vibration is off or unreadable, so Aura didn\u{2019}t buzz it."))
                self.handBack(); return
            }
            if self.job == .wake { self.pulse(Self.wakePattern(own: strength), own: strength); return }
            if self.job == .cues {
                self.own = strength
                self.cueing = true
                self.nextPulse()
                return
            }
            self.request(FitbitCoAP.post, ["settings"], Self.onePulse(strength)) { [weak self] m in
                guard let self else { return }
                guard m?.code == 0x44 else { self.handBack(); return }
                self.outcome = .done(.buzz)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self.check(strength) }
            }
        }
    }

    /// One strength every 2 s: the Air pulses on each change (7a research), so the alarm is a run of pulses.
    private func pulse(_ steps: [Int], own: Int) {
        guard let next = steps.first, !stopPulses else { check(own); return }
        request(FitbitCoAP.post, ["settings"], FitbitAirResources.haptics([next])) { [weak self] m in
            guard let self else { return }
            if m?.code == 0x44 { self.outcome = .done(.wake) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.pulse(Array(steps.dropFirst()), own: own) }
        }
    }

    private func check(_ strength: Int) {
        request(FitbitCoAP.put, ["settings"], FitbitAirResources.readHaptics) { [weak self] m in
            guard let self else { return }
            if m.flatMap({ FitbitAirResources.hapticStrength($0.payload) }) == strength { self.handBack(); return }
            self.request(FitbitCoAP.post, ["settings"], FitbitAirResources.haptics([strength])) { [weak self] _ in
                self?.handBack()
            }
        }
    }

    private func handBack() {
        guard phase == .session else { finish(); return }
        phase = .handBack
        waiting = [:]
        dtls = FitbitDTLSServer(key: { _ in nil })
        stream = Data()
        gattlink.reset()
        let thisRun = runID
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
            guard let self, self.runID == thisRun, self.isBusy else { return }
            self.finish()
        }
    }

    private func finish() {
        guard isBusy else { return }
        gattlink.stop()
        writes = []
        if let air, let rx { air.setNotifyValue(false, for: rx) }
        if let air { central?.cancelPeripheralConnection(air) }
        air = nil; tx = nil; rx = nil
        waiting = [:]
        cueWait?.cancel()
        if cueing { cueing = false }
        if wakeOwed {
            wakeOwed = false
            if !stopPulses { begin(.wake); FitbitLiveLink.shared.need(.cues, false); return }
        }
        if job == .cues, own == nil { restUntil = Date().addingTimeInterval(5) }
        // A session's pulses come and go without a word on the Fitbit's page.
        status = job == .cues ? .idle : outcome
        FitbitLiveLink.shared.hold(false)
        FitbitLiveLink.shared.need(.cues, false)
        defer { schedule() }
        guard case .done = outcome else { return }   // a failure stays until the next try
        let thisRun = runID
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            guard let self, self.runID == thisRun, !self.isBusy else { return }
            self.status = .idle
        }
    }

    private func write(_ packet: Data) {
        guard isBusy else { return }
        writes.append(packet)
        drain()
    }

    private func drain() {
        guard let air, let tx else { return }
        while !writes.isEmpty {
            let p = writes[0]
            // Control packets need a reply: sent without one, the Air ignored them (probe run 1, 28 Nov).
            if p.first.map({ $0 & 0x80 != 0 }) == true, tx.properties.contains(.write) {
                writes.removeFirst()
                air.writeValue(p, for: tx, type: .withResponse)
                continue
            }
            guard air.canSendWriteWithoutResponse else { return }
            writes.removeFirst()
            air.writeValue(p, for: tx, type: .withoutResponse)
        }
    }
}

extension FitbitAirLink: @preconcurrency CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard isBusy, phase == .connecting else { return }
        if central.state == .poweredOn { connect() } else if central.state != .unknown, central.state != .resetting { finish() }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard peripheral == air else { return }
        peripheral.discoverServices([Self.tracker])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        if peripheral == air { finish() }
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard peripheral == air else { return }
        // The Air can drop the link as a job starts (alarm test, 28 Nov): reconnect once before giving up.
        if phase == .connecting, !reconnected {
            reconnected = true
            central.connect(peripheral)
            return
        }
        finish()
    }
}

extension FitbitAirLink: @preconcurrency CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard let s = peripheral.services?.first(where: { $0.uuid == Self.tracker }) else { finish(); return }
        peripheral.discoverCharacteristics([Self.trackerTX, Self.trackerRX], for: s)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        tx = service.characteristics?.first { $0.uuid == Self.trackerTX }
        rx = service.characteristics?.first { $0.uuid == Self.trackerRX }
        guard let rx, tx != nil else { finish(); return }
        peripheral.setNotifyValue(true, for: rx)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard characteristic.uuid == Self.trackerRX, phase == .connecting, isBusy else { return }
        if error != nil { finish(); return }
        startSession()
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard characteristic.uuid == Self.trackerRX, let value = characteristic.value, !value.isEmpty,
              phase == .session || phase == .handBack else { return }
        gattlink.receive(value)
    }

    func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) { drain() }
}
