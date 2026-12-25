import Foundation
import Combine
import Observation
import CoreBluetooth

/// Step 6b of the Fitbit work: the Fitbit's live heart rate and firmware, read straight from
/// the device over its standard heart-rate and device-information services, beside the Google Health app.
///
/// What a probe found on a real Air: it advertises as "Google Fitbit Air" with the heart-rate
/// service, is not in iOS's list of connected devices, and needs no pairing or key. It sends about one reading a
/// second without a workout, with no R-R intervals. It has no standard battery service.
///
/// Its own `CBCentralManager`, so the strap path is untouched. It runs while Aura is open or a workout is being
/// recorded. A connected strap always wins: the Fitbit's heart rate is written to `LiveState` only while no strap is
/// connected. Nothing is stored here; the Fitbit's heart-rate history comes from Google.
@MainActor
@Observable
final class FitbitLiveLink: NSObject {
    static let shared = FitbitLiveLink()

    /// The Fitbit is sending heart rate and Aura is showing it.
    ///
    /// `streamingChanges` is for the Combine code that follows it (`NoopLiveGlance`, the Live Activity banner): it
    /// sends in the setter, before the value lands, on every write, and replays the current value on subscribe.
    private(set) var streaming: Bool {
        get { access(keyPath: \.streaming); return streamingStore }
        set {
            streamingChanges.send(newValue)
            withMutation(keyPath: \.streaming) { streamingStore = newValue }
        }
    }
    @ObservationIgnored private var streamingStore = false
    let streamingChanges = CurrentValueSubject<Bool, Never>(false)

    static let firmwareKey = "noop.fitbit.firmware"
    static let peripheralKey = "noop.fitbit.peripheral"

    /// The firmware the Fitbit last reported, e.g. "67.20001.253.2".
    static var firmware: String? { UserDefaults.standard.string(forKey: firmwareKey) }

    private static let heartRate = CBUUID(string: "180D")
    private static let measurement = CBUUID(string: "2A37")
    private static let deviceInfo = CBUUID(string: "180A")
    private static let firmwareRevision = CBUUID(string: "2A26")
    private static let scanSeconds: TimeInterval = 30

    @ObservationIgnored private weak var live: LiveState?
    @ObservationIgnored private var central: CBCentralManager?
    @ObservationIgnored private var device: CBPeripheral?
    @ObservationIgnored private var needs: Set<Need> = []
    private var active: Bool { !needs.isEmpty }
    @ObservationIgnored private var held = false
    @ObservationIgnored private var strapWatch: AnyCancellable?

    /// A device whose name says Fitbit. "… Air" alone is no sign: a MacBook Air is named so too.
    nonisolated static func isFitbit(name: String?) -> Bool {
        (name ?? "").lowercased().contains("fitbit")
    }

    /// The firmware revision string as the device sends it, without padding.
    nonisolated static func firmware(from data: Data) -> String? {
        let text = String(decoding: data, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\0")))
        return text.isEmpty ? nil : text
    }

    static let bluetoothKey = "noop.fitbit.bluetooth"

    /// Aura talks to the Fitbit over Bluetooth: live heart rate, the alarm buzz, Buzz my Fitbit and the battery
    /// check (beside a strap the link ran the phone hot, and a heart-rate switch alone left the
    /// alarm's link on all evening). Off by default once a strap has connected; on for a Fitbit worn alone.
    /// Settings › Your Fitbit.
    static var bluetoothOn: Bool {
        get {
            let d = UserDefaults.standard
            return d.object(forKey: bluetoothKey) as? Bool ?? !strapHasConnected
        }
        set { UserDefaults.standard.set(newValue, forKey: bluetoothKey) }
    }

    /// A strap has connected on this phone at least once.
    static var strapHasConnected: Bool {
        UserDefaults.standard.string(forKey: BLEManager.lastConnectedPeripheralKey) != nil
    }

    /// Who may run the link: someone with a Fitbit, or a phone that has already met one, with the link on.
    static var wanted: Bool {
        bluetoothOn && (NoopStraps.hasFitbit || UserDefaults.standard.string(forKey: peripheralKey) != nil)
    }

    /// The Bluetooth switch as the page shows it.
    private(set) var bluetoothSwitch = FitbitLiveLink.bluetoothOn

    /// Turns the Fitbit's Bluetooth link on or off. Off ends the alarm's background link now. The caller
    /// plans the wake alarm again (`AppModel.applySmartAlarm`), so the phone alarm matches.
    func setBluetooth(_ on: Bool) {
        Self.bluetoothOn = on
        bluetoothSwitch = on
        if Self.wanted { start() } else { stop() }
        if !on { FitbitAlarm.shared.plan(wake: nil) }
    }

    func attach(live: LiveState) {
        guard self.live !== live else { return }
        self.live = live
        // A strap that connects takes the heart rate back at once.
        strapWatch = live.connectedChanges.removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self] connected in
            guard let self else { return }
            if connected { self.stop() } else if self.active { self.start() }
        }
    }

    // MARK: Finding it

    /// Where the link stands, for the setup page and Settings › Your Fitbit › Bluetooth link.
    enum Link: Equatable { case off, new, looking, missed, denied, radioOff, away, connected }

    private(set) var connected = false
    private(set) var looking = false
    private var missed = false
    private var radio: CBManagerState = .unknown
    /// The wearer asked for a search: it runs beside a strap too, and before Aura knows of any Fitbit.
    @ObservationIgnored private var finding = false
    @ObservationIgnored private var scanID = 0

    var link: Link {
        let radio = radio
        if connected { return .connected }
        if [.denied, .restricted].contains(CBCentralManager.authorization) { return .denied }
        if !bluetoothSwitch { return .off }
        if radio == .poweredOff { return .radioOff }
        if looking { return .looking }
        if missed { return .missed }
        return UserDefaults.standard.string(forKey: Self.peripheralKey) == nil ? .new : .away
    }

    /// Looks for a Fitbit nearby for 30 s, a new one too. The first time, this is what brings iOS's Bluetooth question.
    func find() {
        if !bluetoothSwitch { setBluetooth(true) }
        stop()
        finding = true
        missed = false
        looking = true
        start()
    }

    private func scan(_ central: CBCentralManager) {
        looking = true
        scanID += 1
        let id = scanID
        central.scanForPeripherals(withServices: [Self.heartRate])
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.scanSeconds) { [weak self] in
            guard let self, self.scanID == id, self.looking else { return }
            self.central?.stopScan()
            self.looking = false
            guard self.finding else { return }
            self.finding = false
            self.missed = true
            // The one Aura knows may still come back in reach.
            if UserDefaults.standard.string(forKey: Self.peripheralKey) != nil { self.start() }
        }
    }

    /// What runs the link: Aura is open, a workout is being recorded, or a session's pulses (`FitbitAirLink.plan`) are
    /// to come. Behind the lock the heart rate it brings is what keeps Aura awake to send them.
    enum Need { case open, workout, timer, lift, cues }

    func need(_ need: Need, _ on: Bool) {
        guard needs.contains(need) != on else { return }
        if on { needs.insert(need) } else { needs.remove(need) }
        if active { start() } else { stop() }
    }

    /// A connected strap is on the wrist and takes the buzz.
    var strapTakesBuzz: Bool { live.map { $0.bonded && $0.worn } ?? false }

    /// A buzz or battery read has the Fitbit (`FitbitAirLink`): live heart rate pauses until it is done.
    func hold(_ on: Bool) {
        held = on
        if on { stop() } else { start() }
    }

    private func start() {
        guard !held, finding || (active && Self.wanted && live?.connected != true) else { return }
        guard let central else {
            // iOS's Bluetooth question comes only when the wearer asks for the search (`find`), after a page has said why.
            guard finding || CBCentralManager.authorization != .notDetermined else { return }
            central = CBCentralManager(delegate: self, queue: .main)
            return   // continues in centralManagerDidUpdateState
        }
        guard central.state == .poweredOn, device == nil else { return }
        if !finding, let saved = UserDefaults.standard.string(forKey: Self.peripheralKey).flatMap(UUID.init(uuidString:)),
           let known = central.retrievePeripherals(withIdentifiers: [saved]).first {
            connect(known)
        } else {
            scan(central)
        }
    }

    private func stop() {
        central?.stopScan()
        finding = false
        if looking { looking = false }
        if connected { connected = false }
        if let device { central?.cancelPeripheralConnection(device) }
        device = nil
        stopFeeding()
    }

    private func connect(_ p: CBPeripheral) {
        central?.stopScan()
        if looking { looking = false }
        device = p
        p.delegate = self
        central?.connect(p)
    }

    private func stopFeeding() {
        guard streaming else { return }
        streaming = false
        if live?.connected != true { live?.clearLiveHeartRate() }
    }

    /// One heart-rate packet from the Fitbit: shown only while no strap is connected.
    func receive(measurement bytes: [UInt8]) {
        guard let live, !live.connected, let reading = StandardHeartRate.parse(bytes),
              reading.hr >= 30, reading.hr <= 220 else { return }
        live.heartRate = reading.hr
        live.noteReadableHeartRate()
        FitbitAlarm.shared.hear(bpm: reading.hr)
        if !streaming { streaming = true }
    }
}

extension FitbitLiveLink: @preconcurrency CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        radio = central.state
        if central.state == .poweredOn { start() } else {
            device = nil
            // A search asked for before iOS's Bluetooth question is answered goes on after the answer.
            if CBCentralManager.authorization != .notDetermined, central.state != .unknown, central.state != .resetting {
                finding = false
                looking = false
            }
            connected = false
            stopFeeding()
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let name = peripheral.name ?? advertisementData[CBAdvertisementDataLocalNameKey] as? String
        guard device == nil, Self.isFitbit(name: name) else { return }
        connect(peripheral)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        UserDefaults.standard.set(peripheral.identifier.uuidString, forKey: Self.peripheralKey)
        connected = true
        missed = false
        finding = false
        // Found beside a strap: the strap keeps the heart rate, so the link closes once the firmware is read.
        if live?.connected == true {
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
                if let self, self.live?.connected == true { self.stop() }
            }
        }
        peripheral.discoverServices([Self.heartRate, Self.deviceInfo])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        device = nil
        if finding { finding = false; missed = true }
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard peripheral == device else { return }
        connected = false
        stopFeeding()
        // Out of range or the Fitbit restarted: wait for it to come back while Aura still wants it.
        if active, live?.connected != true { central.connect(peripheral) } else { device = nil }
    }
}

extension FitbitLiveLink: @preconcurrency CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        for service in peripheral.services ?? [] {
            if service.uuid == Self.heartRate {
                peripheral.discoverCharacteristics([Self.measurement], for: service)
            } else if service.uuid == Self.deviceInfo {
                peripheral.discoverCharacteristics([Self.firmwareRevision], for: service)
            }
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        for ch in service.characteristics ?? [] {
            if ch.uuid == Self.measurement { peripheral.setNotifyValue(true, for: ch) }
            if ch.uuid == Self.firmwareRevision { peripheral.readValue(for: ch) }
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard error == nil, let value = characteristic.value else { return }
        if characteristic.uuid == Self.measurement {
            receive(measurement: [UInt8](value))
        } else if characteristic.uuid == Self.firmwareRevision, let firmware = Self.firmware(from: value) {
            UserDefaults.standard.set(firmware, forKey: Self.firmwareKey)
        }
    }
}
