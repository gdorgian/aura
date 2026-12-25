#if os(iOS)
import CoreBluetooth
import Foundation
import Security
import ScaleProtocol

/// What a scale's driver keeps between sessions. It can include keys, so it stays in this phone's keychain.
enum NoopScaleDriverStore {
    private static func service(_ id: String) -> String { "noop.scale.driver.\(id)" }

    static func load(_ id: String) -> [String: String] {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service(id),
                                    kSecReturnData as String: true,
                                    kSecMatchLimit as String: kSecMatchLimitOne]
        var out: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess, let data = out as? Data,
              let values = try? JSONDecoder().decode([String: String].self, from: data) else { return [:] }
        return values
    }

    static func save(_ values: [String: String], id: String) {
        SecItemDelete([kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service(id)] as CFDictionary)
        guard let data = try? JSONEncoder().encode(values) else { return }
        let item: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                   kSecAttrService as String: service(id),
                                   kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
                                   kSecValueData as String: data]
        SecItemAdd(item as CFDictionary, nil)
    }
}

/// Runs any scale in the catalogue while Measure now is open: listens to broadcast models, connects to the
/// others and does only what the driver returns. It has its own central, so the strap's link is left alone.
@MainActor
final class NoopScaleRunner: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    /// A broadcast reading still incomplete after this long is handed over as it stands.
    private static let quietAfter: Duration = .seconds(4)
    /// Stored weigh-ins older than this are history: they may be anyone's, so Measure now ignores them.
    private static let freshFor: TimeInterval = 120
    /// Lines one run may write to the report log, so a long scan cannot push the rest of the log out.
    private static let logCap = 200
    /// Names of other nearby devices a run lists, so a scale with an unexpected name can be spotted.
    private static let otherNamesCap = 30

    /// The last weigh-in put on record, so a scale that sends it again after a new start does not add it twice.
    /// The scale's stored copy can carry a time where the live weigh-in had none, so the time of saving counts too.
    static var lastSaved: (reading: ScaleMeasurement, at: Date)?

    private let id: String
    private let user: ScaleUser
    private let continuation: AsyncStream<NoopScaleEvent>.Continuation
    private var instance: ScaleDriverInstance
    private var saved: [String: String]
    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var locked: UUID?
    private var characteristics: [String: CBCharacteristic] = [:]
    private var servicesLeft = 0
    private var queue: [ScaleGattCommand] = []
    private var awaitingAnswer = false
    private var disconnectWhenDone = false
    private var steppedOn = false
    private var finished = false
    /// Measure now stopped listening: what still comes goes to `onLate`.
    private var closed = false
    private let onLate: (ScaleMeasurement) -> Void
    private var timer: Task<Void, Never>?
    private var quiet: Task<Void, Never>?
    private let log: (String) -> Void
    private var logged = 0
    private var otherNames: Set<String> = []
    private var lastFrame: String?

    private init(entry: ScaleCatalogEntry, user: ScaleUser, saved: [String: String],
                 continuation: AsyncStream<NoopScaleEvent>.Continuation, onLate: @escaping (ScaleMeasurement) -> Void,
                 log: @escaping (String) -> Void) {
        id = entry.id
        self.onLate = onLate
        self.user = user
        self.saved = saved
        self.continuation = continuation
        self.log = log
        instance = ScaleDriverFactory.make(entry, user: user, saved: saved)
        super.init()
        let kind = switch instance { case .broadcast: "broadcast"; case .gatt: "connect" }
        note("start \(entry.brand) \(entry.model) (\(entry.id), \(kind)), saved \(saved.keys.sorted())")
    }

    /// `log` gets the run's lines for the shake report: what was found, every frame in and out as hex,
    /// and what the driver made of it. Saved values (keys) are never written, only their names.
    /// `onLate` gets a weigh-in the driver still held when the listening was stopped.
    static func events(entry: ScaleCatalogEntry, user: ScaleUser, onLate: @escaping (ScaleMeasurement) -> Void,
                       log: @escaping (String) -> Void) -> AsyncStream<NoopScaleEvent> {
        AsyncStream { continuation in
            let runner = NoopScaleRunner(entry: entry, user: user, saved: NoopScaleDriverStore.load(entry.id),
                                         continuation: continuation, onLate: onLate, log: log)
            runner.central = CBCentralManager(delegate: runner, queue: .main)
            continuation.onTermination = { _ in
                Task { @MainActor in runner.stop() }
            }
        }
    }

    private func stop() {
        closed = true
        let connected = peripheral
        linkLost()
        let taken = finished
        finished = true
        note("stop: \(taken ? "reading taken" : "no reading"), other devices seen: \(otherNames.count)"
             + (otherNames.isEmpty ? "" : " \(otherNames.sorted())"))
        timer?.cancel()
        quiet?.cancel()
        central?.stopScan()
        if let connected { central?.cancelPeripheralConnection(connected) }
        central = nil
    }

    private var context: ScaleGattContext {
        ScaleGattContext(user: user, characteristics: Set(characteristics.keys.map { $0.split(separator: "/").last.map(String.init) ?? $0 }),
                         saved: saved)
    }

    private func note(_ line: String) {
        guard logged < Self.logCap else { return }
        logged += 1
        log("scale: " + (logged == Self.logCap ? "line limit reached, the rest of this run is not logged" : line))
    }

    private static func hex(_ bytes: [UInt8]) -> String {
        bytes.isEmpty ? "-" : bytes.map { String(format: "%02x", $0) }.joined()
    }

    private static func describe(_ ad: ScaleAdvertisement) -> String {
        var parts = ["name \"\(ad.name)\""]
        for (company, bytes) in ad.manufacturerData { parts.append("mfr \(String(format: "%04x", company)) \(hex(bytes))") }
        for (uuid, bytes) in ad.serviceData.sorted(by: { $0.key < $1.key }) { parts.append("svc \(uuid) \(hex(bytes))") }
        if !ad.serviceUUIDs.isEmpty { parts.append("uuids \(ad.serviceUUIDs)") }
        return parts.joined(separator: ", ")
    }

    private static func describe(_ m: ScaleMeasurement) -> String {
        var parts = [String(format: "%.2f kg", m.weightKg)]
        if let v = m.resistanceOhm { parts.append(String(format: "%.0f ohm", v)) }
        if let v = m.bodyFatPercent { parts.append(String(format: "fat %.1f%%", v)) }
        if let v = m.waterPercent { parts.append(String(format: "water %.1f%%", v)) }
        if let v = m.musclePercent { parts.append(String(format: "muscle %.1f%%", v)) }
        if let v = m.heartRate { parts.append("hr \(v)") }
        if let t = m.timestamp { parts.append("taken \(Int(Date().timeIntervalSince(t)))s ago") }
        return parts.joined(separator: ", ")
    }

    private func noteSteppedOn() {
        guard !steppedOn else { return }
        steppedOn = true
        continuation.yield(.steppedOn)
    }

    private func finish(_ measurement: ScaleMeasurement) {
        guard !finished else { return }
        finished = true
        note("reading: \(Self.describe(measurement))")
        timer?.cancel()
        quiet?.cancel()
        if closed { return onLate(measurement) }
        continuation.yield(.measured(measurement))
        continuation.finish()
    }

    /// The link is gone or about to be, whoever ended it. A driver may still hold a weigh-in, and hands it over here.
    private func linkLost() {
        guard peripheral != nil else { return }
        timer?.cancel()
        let last = context
        peripheral = nil
        characteristics = [:]
        queue = []
        awaitingAnswer = false
        disconnectWhenDone = false
        guard !finished, case .gatt(var driver) = instance else { return }
        let output = driver.disconnected(last)
        instance = .gatt(driver)
        take(output)
    }

    // MARK: Scanning

    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let state = central.state
        MainActor.assumeIsolated {
            note("bluetooth state \(state.rawValue)")
            switch state {
            case .poweredOn:
                central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
            case .poweredOff, .unauthorized, .unsupported:
                // No disconnect is reported when Bluetooth goes off.
                linkLost()
                if !finished { continuation.yield(.bluetoothUnavailable) }
            case .resetting:
                linkLost()
            default:
                break
            }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                                    advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let services = (advertisementData[CBAdvertisementDataServiceDataKey] as? [CBUUID: Data] ?? [:])
            .reduce(into: [String: [UInt8]]()) { $0[$1.key.uuidString] = Array($1.value) }
        let ad = ScaleAdvertisement(name: advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name,
                                    rawManufacturerData: (advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data).map(Array.init),
                                    serviceData: services,
                                    serviceUUIDs: (advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []).map(\.uuidString))
        let rssi = RSSI.intValue
        MainActor.assumeIsolated { discovered(peripheral, ad, rssi: rssi) }
    }

    private func discovered(_ found: CBPeripheral, _ ad: ScaleAdvertisement, rssi: Int) {
        guard !finished, locked == nil || locked == found.identifier else { return }
        switch instance {
        case .broadcast(var driver):
            guard locked != nil || driver.matches(ad) else { return seenOther(ad) }
            let result = driver.handle(ad, user: user)
            instance = .broadcast(driver)
            let frame = Self.describe(ad)
            if frame != lastFrame {
                lastFrame = frame
                note("frame rssi \(rssi), \(frame) -> \(result)")
            }
            switch result {
            case .ignored:
                break
            case .measuring:
                locked = found.identifier
                noteSteppedOn()
                armQuiet()
            case .finished(let measurement):
                finish(measurement)
            }
        case .gatt(var driver):
            guard peripheral == nil else { return }
            guard driver.matches(ad) else { return seenOther(ad) }
            note("found rssi \(rssi), \(Self.describe(ad)), connecting")
            driver.prepare(advertisement: ad)
            instance = .gatt(driver)
            locked = found.identifier
            peripheral = found
            found.delegate = self
            central?.stopScan()
            central?.connect(found)
        }
    }

    /// A device that is not this scale: its name once, so a report shows what the scale really calls itself.
    private func seenOther(_ ad: ScaleAdvertisement) {
        guard !ad.name.isEmpty, otherNames.count < Self.otherNamesCap else { return }
        otherNames.insert(ad.name)
    }

    private func armQuiet() {
        quiet?.cancel()
        quiet = Task { [weak self] in
            try? await Task.sleep(for: Self.quietAfter)
            guard !Task.isCancelled, let self, case .broadcast(var driver) = self.instance else { return }
            let reading = driver.flush(user: self.user)
            self.instance = .broadcast(driver)
            self.note("quiet for \(Self.quietAfter), \(reading == nil ? "nothing to hand over" : "handing over")")
            if let reading { self.finish(reading) }
        }
    }

    // MARK: Connected

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        MainActor.assumeIsolated {
            note("connected")
            noteSteppedOn()
            peripheral.discoverServices(nil)
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        MainActor.assumeIsolated {
            let services = peripheral.services ?? []
            note("services \(services.map(\.uuid.uuidString))" + (error.map { ", error \($0.localizedDescription)" } ?? ""))
            servicesLeft = services.count
            services.forEach { peripheral.discoverCharacteristics(nil, for: $0) }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        MainActor.assumeIsolated {
            for item in service.characteristics ?? [] {
                characteristics["\(service.uuid.uuidString)/\(item.uuid.uuidString)"] = item
            }
            servicesLeft -= 1
            guard servicesLeft == 0, case .gatt(var driver) = instance else { return }
            note("characteristics \(characteristics.keys.sorted())")
            let output = driver.connected(context)
            instance = .gatt(driver)
            apply(output)
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        let uuid = characteristic.uuid.uuidString
        let bytes = characteristic.value.map(Array.init) ?? []
        let failed = error != nil
        let reason = error?.localizedDescription
        MainActor.assumeIsolated {
            note("in \(uuid) \(Self.hex(bytes))" + (reason.map { ", error \($0)" } ?? ""))
            if awaitingAnswer {
                awaitingAnswer = false
                defer { sendNext() }
                guard !failed else { return }
                receive(uuid, bytes)
            } else if !failed {
                receive(uuid, bytes)
            }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        let reason = error?.localizedDescription
        MainActor.assumeIsolated {
            if let reason { note("write failed: \(reason)") }
            awaitingAnswer = false
            sendNext()
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        let reason = error?.localizedDescription
        MainActor.assumeIsolated {
            if let reason { note("subscribe failed: \(reason)") }
            awaitingAnswer = false
            sendNext()
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        let reason = error?.localizedDescription ?? "no reason given"
        MainActor.assumeIsolated {
            note("connect failed: \(reason)")
            linkLost()
            reopen()
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        let reason = error?.localizedDescription
        MainActor.assumeIsolated {
            note("disconnected" + (reason.map { ": \($0)" } ?? ""))
            linkLost()
            reopen()
        }
    }

    /// The scale went away without a reading: wait for it to come back.
    private func reopen() {
        guard !finished, let central else { return }
        note("scanning again")
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
    }

    private func receive(_ uuid: String, _ bytes: [UInt8]) {
        guard case .gatt(var driver) = instance else { return }
        let output = driver.received(characteristic: uuid, bytes: bytes, context)
        instance = .gatt(driver)
        apply(output)
    }

    private func take(_ output: ScaleGattOutput) {
        if !output.save.isEmpty {
            note("saved \(output.save.keys.sorted())")
            saved.merge(output.save) { _, new in new }
            NoopScaleDriverStore.save(saved, id: id)
        }
        let now = Date()
        let fresh = output.measurements.last { m in
            guard let taken = m.timestamp else { return true }
            let isSaved = Self.lastSaved.map { $0.reading.weightKg == m.weightKg && (taken == $0.reading.timestamp || taken <= $0.at) } ?? false
            return now.timeIntervalSince(taken) < Self.freshFor && !isSaved
        }
        for old in output.measurements where old != fresh {
            note("ignored stored reading: \(Self.describe(old))")
        }
        if let fresh { finish(fresh) }
    }

    private func apply(_ output: ScaleGattOutput) {
        take(output)
        if output.needsProfileAnswer, !finished {
            note("this scale needs a profile and its owner has not been asked, stopping")
            finished = true
            continuation.yield(.needsProfileAnswer)
            continuation.finish()
            return
        }
        queue += output.commands
        if output.finished { disconnectWhenDone = true }
        if let delay = output.wakeAfter {
            timer?.cancel()
            timer = Task { [weak self] in
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled, let self, case .gatt(var driver) = self.instance else { return }
                self.note("timer after \(delay)s")
                let next = driver.timerFired(self.context)
                self.instance = .gatt(driver)
                self.apply(next)
            }
        }
        if case .gatt(var driver) = instance, let answer = driver.answerPendingUserQuestion(context) {
            instance = .gatt(driver)
            apply(answer)
            return
        }
        if !awaitingAnswer { sendNext() }
    }

    /// Commands run one at a time. A characteristic this scale doesn't have is skipped.
    private func sendNext() {
        guard let peripheral else { return }
        while !awaitingAnswer, !queue.isEmpty {
            switch queue.removeFirst() {
            case .subscribe(let service, let uuid):
                guard let item = characteristics["\(service)/\(uuid)"] else { continue }
                awaitingAnswer = true
                note("subscribe \(service)/\(uuid)")
                peripheral.setNotifyValue(true, for: item)
            case .write(let service, let uuid, let bytes, let withResponse):
                guard let item = characteristics["\(service)/\(uuid)"] else {
                    note("skip write, no \(service)/\(uuid)")
                    continue
                }
                note("out \(uuid) \(Self.hex(bytes))\(withResponse ? "" : " (no response)")")
                awaitingAnswer = withResponse
                peripheral.writeValue(Data(bytes), for: item, type: withResponse ? .withResponse : .withoutResponse)
            case .read(let service, let uuid):
                guard let item = characteristics["\(service)/\(uuid)"] else { continue }
                awaitingAnswer = true
                note("read \(service)/\(uuid)")
                peripheral.readValue(for: item)
            case .disconnect:
                note("driver asked to disconnect")
                central?.cancelPeripheralConnection(peripheral)
                return
            }
        }
        if !awaitingAnswer, queue.isEmpty, disconnectWhenDone {
            central?.cancelPeripheralConnection(peripheral)
        }
    }
}
#endif
