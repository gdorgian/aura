import Foundation
import Combine
import CoreBluetooth
import WhoopProtocol

/// Step 8b of the Fitbit work: Aura's alarm buzzes the Fitbit when no strap holds it.
///
/// The Air refuses `/alarms` on the BOOTSTRAP key, so Aura sends the buzz itself (`FitbitAirLink.wake()`).
/// iOS runs a suspended app only for Bluetooth events, so while Aura is in the background with an alarm in the
/// next 16 hours it stays subscribed to the Fitbit's heart rate (about one reading a second) and buzzes on the
/// first reading at or after the wake. In the foreground a timer does it. Heart rate stays on during the buzz:
/// turning it off made the Air drop the link (8a, 28 Nov). Opening Aura or stopping the alarm stops the pulses.
/// The phone alarm (`WakeAlarm`) still follows, as the safety net if iOS ended Aura overnight.
@MainActor
final class FitbitAlarm: NSObject {
    static let shared = FitbitAlarm()

    private static let wakeKey = "noop.fitbit.alarm.wake"
    private static let firedKey = "noop.fitbit.alarm.fired"
    private static let heartRate = CBUUID(string: "180D")
    private static let measurement = CBUUID(string: "2A37")
    private static let lead: TimeInterval = 16 * 3600

    /// The Fitbit buzzes for the alarm: Aura has met one, and no strap holds the alarm.
    /// Off with the Fitbit's Bluetooth link, which also ends its background link to the Fitbit.
    static func buzzes(strapBuzzes: Bool) -> Bool { !strapBuzzes && FitbitAirLink.available && FitbitLiveLink.bluetoothOn }

    /// The wake to buzz for, if it has not buzzed yet.
    static func pending(wake: Date?, fired: Date?) -> Date? {
        guard let wake else { return nil }
        if let fired, abs(fired.timeIntervalSince(wake)) < 1 { return nil }
        return wake
    }

    /// The wake the Fitbit will buzz for, if Aura's alarm has one for it.
    static var plannedWake: Date? {
        let d = UserDefaults.standard
        return pending(wake: d.object(forKey: wakeKey) as? Date, fired: d.object(forKey: firedKey) as? Date)
    }

    private var wake: Date? {
        let d = UserDefaults.standard
        return Self.pending(wake: d.object(forKey: Self.wakeKey) as? Date, fired: d.object(forKey: Self.firedKey) as? Date)
    }

    /// The Fitbit's live heart rate over the last hour, for the smart-wake sweep (`AppModel.wakeWindowTick`). In
    /// memory only: Google's copy arrives too late to judge the minutes before the wake.
    private(set) var heard: [HRSample] = []

    /// One live reading from the Fitbit: this alarm's own link in the background, `FitbitLiveLink` in the foreground.
    func hear(bpm: Int) {
        guard (30...220).contains(bpm) else { return }
        let ts = Int(Date().timeIntervalSince1970)
        heard.append(HRSample(ts: ts, bpm: bpm))
        // Trim once a minute, not on every reading.
        let cutoff = ts - Int(WakeWindow.lookbackSeconds)
        if let first = heard.first, first.ts < cutoff - 60 { heard.removeAll { $0.ts < cutoff } }
    }

    private var active = true
    private var timer: Timer?
    private var central: CBCentralManager?
    private var air: CBPeripheral?
    private var keeping = false
    private var ringing: AnyCancellable?

    /// The alarm's next wake for the Fitbit, or nil when it should not buzz.
    func plan(wake: Date?) {
        let d = UserDefaults.standard
        let old = d.object(forKey: Self.wakeKey) as? Date
        if let wake { d.setIfChanged(wake, forKey: Self.wakeKey) } else { d.removeIfPresent(forKey: Self.wakeKey) }
        if old != wake { d.removeIfPresent(forKey: Self.firedKey) }
        refresh()
    }

    /// Aura came to the foreground (`true`) or went to the background (`false`).
    func scene(active on: Bool) {
        active = on
        if on, FitbitAirLink.shared.status == .working(.wake) { FitbitAirLink.shared.stopWake() }
        refresh()
    }

    /// The alarm was stopped (on the phone or in Aura).
    func stopRinging() {
        if FitbitAirLink.shared.status == .working(.wake) { FitbitAirLink.shared.stopWake() }
    }

    private func refresh() {
        timer?.invalidate(); timer = nil
        guard let wake, wake.timeIntervalSinceNow < Self.lead else { release(); return }
        if active {
            release()
            timer = Timer.scheduledTimer(withTimeInterval: max(0, wake.timeIntervalSinceNow), repeats: false) { _ in
                Task { @MainActor in FitbitAlarm.shared.fireIfDue() }
            }
        } else {
            keepAwake()
        }
    }

    private func fireIfDue() {
        guard let wake, Date() >= wake else { return }
        UserDefaults.standard.setIfChanged(wake, forKey: Self.firedKey)
        timer?.invalidate(); timer = nil
        FitbitAirLink.shared.wake()
        // Keep the heart rate (and so Aura) going until the buzz is over, then let the Fitbit go.
        ringing = FitbitAirLink.shared.statusChanges.dropFirst().sink { status in
            if case .working = status { return }
            Task { @MainActor in
                FitbitAlarm.shared.ringing = nil
                FitbitAlarm.shared.refresh()
            }
        }
    }

    // MARK: Staying awake on the Fitbit's heart rate

    private func keepAwake() {
        guard !keeping else { return }
        keeping = true
        if let central, central.state == .poweredOn { connect() }
        else if central == nil { central = CBCentralManager(delegate: self, queue: .main) }
    }

    private func release() {
        guard keeping, ringing == nil else { return }
        keeping = false
        if let air { central?.cancelPeripheralConnection(air) }
        air = nil
    }

    private func connect() {
        guard keeping, air == nil,
              let id = UserDefaults.standard.string(forKey: FitbitLiveLink.peripheralKey).flatMap(UUID.init(uuidString:)),
              let p = central?.retrievePeripherals(withIdentifiers: [id]).first else { return }
        air = p
        p.delegate = self
        central?.connect(p)
    }
}

extension FitbitAlarm: @preconcurrency CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if central.state == .poweredOn { connect() } else { air = nil }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        peripheral.discoverServices([Self.heartRate])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        if keeping { central.connect(peripheral) }
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        // Out of range or the Fitbit restarted: a pending connect completes when it is back.
        if keeping, peripheral == air { central.connect(peripheral) }
    }
}

extension FitbitAlarm: @preconcurrency CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard let s = peripheral.services?.first(where: { $0.uuid == Self.heartRate }) else { return }
        peripheral.discoverCharacteristics([Self.measurement], for: s)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard let ch = service.characteristics?.first(where: { $0.uuid == Self.measurement }) else { return }
        peripheral.setNotifyValue(true, for: ch)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard characteristic.uuid == Self.measurement else { return }
        if let value = characteristic.value, let reading = StandardHeartRate.parse([UInt8](value)) { hear(bpm: reading.hr) }
        guard ringing == nil else { return }
        fireIfDue()
    }
}
