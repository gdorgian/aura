#if os(iOS)
import CoreBluetooth
import Foundation
import Security
import ScaleProtocol

/// The scale's bind key. It unlocks the wearer's own weigh-ins and stays in this phone's keychain.
enum NoopScaleKey {
    private static let service = "noop.scale.s400"

    static var isSaved: Bool { load() != nil }

    static func load() -> [UInt8]? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecReturnData as String: true,
                                    kSecMatchLimit as String: kSecMatchLimitOne]
        var out: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return Array(data)
    }

    /// False when the text is not a 32-character key.
    @discardableResult
    static func save(hex: String) -> Bool {
        guard let key = XiaomiS400Frame.bindKey(hex: hex.trimmingCharacters(in: .whitespacesAndNewlines)) else { return false }
        remove()
        let item: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                   kSecAttrService as String: service,
                                   kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
                                   kSecValueData as String: Data(key)]
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    static func remove() {
        SecItemDelete([kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service] as CFDictionary)
    }
}

/// Listens to the scale while Measure now is open, and never connects to it: the scale keeps working for
/// everyone else who shares it. The scan is unfiltered because iOS does not match the scale's data
/// frames by service, and its own central leaves the strap's connection alone.
@MainActor
final class NoopScaleListener: NSObject, CBCentralManagerDelegate {
    private static let knownMacKey = "noop.scale.s400.mac"
    /// Idle the scale sends up to 3 short frames a second; someone standing on it, 8 to 16.
    private static let surgeWindow: TimeInterval = 2
    private static let surgeCount = 11
    /// A weigh-in's frames arrive within 2 s. One with no resistance, as with socks, never completes.
    private static let flushAfter: Duration = .seconds(4)

    private let key: [UInt8]
    private let continuation: AsyncStream<NoopScaleEvent>.Continuation
    private var central: CBCentralManager?
    private var session = XiaomiS400Session()
    private var shortFrames: [TimeInterval] = []
    private var steppedOn = false
    private var finished = false
    private var flush: Task<Void, Never>?
    /// The scale's address: remembered once a frame proves it, otherwise taken from its short frame.
    private var mac: [UInt8]?
    private var macProven = false

    private init(key: [UInt8], continuation: AsyncStream<NoopScaleEvent>.Continuation) {
        self.key = key
        self.continuation = continuation
        super.init()
        if let saved = UserDefaults.standard.data(forKey: Self.knownMacKey) {
            mac = Array(saved)
            macProven = true
        }
    }

    static func events(key: [UInt8]) -> AsyncStream<NoopScaleEvent> {
        AsyncStream { continuation in
            let listener = NoopScaleListener(key: key, continuation: continuation)
            listener.central = CBCentralManager(delegate: listener, queue: .main)
            continuation.onTermination = { _ in
                Task { @MainActor in listener.stop() }
            }
        }
    }

    private func stop() {
        flush?.cancel()
        central?.stopScan()
        central = nil
    }

    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let state = central.state
        MainActor.assumeIsolated {
            switch state {
            case .poweredOn:
                central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
            case .poweredOff, .unauthorized, .unsupported:
                continuation.yield(.bluetoothUnavailable)
            default:
                break
            }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                                    advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard let services = advertisementData[CBAdvertisementDataServiceDataKey] as? [CBUUID: Data],
              let data = services[CBUUID(string: "FE95")], data.count >= 4, data[2] == 0xD5, data[3] == 0x3B else { return }
        let frame = Array(data)
        MainActor.assumeIsolated { handle(frame) }
    }

    private func handle(_ frame: [UInt8]) {
        guard !finished else { return }
        if frame.count == 11 {
            guard let seen = XiaomiS400Frame.macFromPlainFrame(frame) else { return }
            if macProven, seen != mac { return }
            if !macProven { mac = seen }
            noteShortFrame()
            return
        }
        guard let mac, let packet = XiaomiS400Frame.decode(frame, mac: mac, key: key) else { return }
        if !macProven {
            macProven = true
            UserDefaults.standard.set(Data(mac), forKey: Self.knownMacKey)
        }
        if let reading = session.ingest(packet, at: Date().timeIntervalSince1970) {
            finish(reading)
            return
        }
        flush?.cancel()
        flush = Task { [weak self] in
            try? await Task.sleep(for: Self.flushAfter)
            guard !Task.isCancelled, let self, let partial = self.session.flush() else { return }
            self.finish(partial)
        }
    }

    private func noteShortFrame() {
        guard !steppedOn else { return }
        let now = Date().timeIntervalSince1970
        shortFrames.append(now)
        shortFrames.removeAll { now - $0 > Self.surgeWindow }
        if shortFrames.count >= Self.surgeCount {
            steppedOn = true
            continuation.yield(.steppedOn)
        }
    }

    private func finish(_ reading: XiaomiS400Session.Reading) {
        finished = true
        flush?.cancel()
        continuation.yield(.reading(reading))
        continuation.finish()
    }
}
#endif
