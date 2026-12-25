import Foundation
import Security

/// Smart-scale keys in a backup. They live in this phone's keychain, so a fresh install loses them, and some
/// scales can only be read with one (a tester lost theirs on a reinstall, 2 Nov 2026). Only Aura's own scale
/// items cross: the S400 bind key and each scale driver's saved state. On by default; the wearer can leave
/// them out of backups they share.
enum BackupScaleKeys {
    static let entryName = "scale-keys.plist"
    static let optInKey = "backup.includeScaleKeys"
    static let maxBytes: Int64 = 64 * 1024

    private static let bindKeyService = "noop.scale.s400"
    private static let driverPrefix = "noop.scale.driver."

    static var included: Bool {
        get { UserDefaults.standard.object(forKey: optInKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: optInKey) }
    }

    static func isScaleService(_ service: String) -> Bool {
        service == bindKeyService || service.hasPrefix(driverPrefix)
    }

    /// The scale items in this phone's keychain, by service.
    private static func stored() -> [String: Data] {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecReturnAttributes as String: true,
                                    kSecReturnData as String: true,
                                    kSecMatchLimit as String: kSecMatchLimitAll]
        var out: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess,
              let items = out as? [[String: Any]] else { return [:] }
        var values: [String: Data] = [:]
        for item in items {
            guard let service = item[kSecAttrService as String] as? String, isScaleService(service),
                  let data = item[kSecValueData as String] as? Data else { continue }
            values[service] = data
        }
        return values
    }

    /// Part of Delete my account: every scale's key and what its driver saved.
    static func removeAll() {
        for service in stored().keys {
            SecItemDelete([kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service] as CFDictionary)
        }
    }

    /// The scale items as a property list, or nil when there are none.
    static func encode() -> Data? {
        let values = stored()
        guard !values.isEmpty else { return nil }
        return try? PropertyListSerialization.data(fromPropertyList: values, format: .binary, options: 0)
    }

    /// Puts the backup's scale items back in this phone's keychain. Anything else in the file is ignored, and an
    /// unreadable file changes nothing.
    static func apply(_ data: Data) {
        guard let values = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Data] else { return }
        for (service, value) in values where isScaleService(service) {
            SecItemDelete([kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service] as CFDictionary)
            let item: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                       kSecAttrService as String: service,
                                       kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
                                       kSecValueData as String: value]
            SecItemAdd(item as CFDictionary, nil)
        }
    }
}
