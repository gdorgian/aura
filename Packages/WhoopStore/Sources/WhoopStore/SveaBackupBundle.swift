import Foundation

/// The wearer's chats, plans, goals and memories with Svea, as one extra entry in a `.noopbak`. Written only when
/// they switch it on, because these can hold personal health conversations and backups get shared. API keys live
/// in the keychain and are never part of this. A build that does not know the entry ignores it, and a backup
/// without it leaves this phone's own chats alone.
public enum SveaBackupBundle {
    public static let entryName = "svea.plist"
    /// The wearer's choice. Off until they turn it on; it stays with this phone rather than the backup.
    public static let optInKey = "backup.includeSvea"

    static let fileNames = ["coach-conversations.json", "coach-conversations-older.json", "coach-plans.json"]
    static let defaultsKeys = ["ai.memory.facts", "ai.goals", "coach.identity"]

    /// Everything Svea keeps, or nil when there is nothing yet.
    public static func encode(directory: URL, defaults: UserDefaults) -> Data? {
        var files: [String: Data] = [:]
        for name in fileNames {
            if let data = try? Data(contentsOf: directory.appendingPathComponent(name)) { files[name] = data }
        }
        var values: [String: Any] = [:]
        for key in defaultsKeys {
            if let value = defaults.object(forKey: key) { values[key] = value }
        }
        guard !files.isEmpty || !values.isEmpty else { return nil }
        return try? PropertyListSerialization.data(fromPropertyList: ["files": files, "defaults": values],
                                                   format: .binary, options: 0)
    }

    /// Puts back what the entry carries. Only the known names are written, so a crafted backup cannot reach
    /// another file, and an unreadable entry changes nothing: it can never fail a restore.
    public static func apply(_ data: Data, directory: URL, defaults: UserDefaults) {
        guard let root = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
        else { return }
        let files = root["files"] as? [String: Data] ?? [:]
        if !files.isEmpty { try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true) }
        for name in fileNames {
            if let file = files[name] { try? file.write(to: directory.appendingPathComponent(name), options: .atomic) }
        }
        let values = root["defaults"] as? [String: Any] ?? [:]
        for key in defaultsKeys {
            if let value = values[key] { defaults.set(value, forKey: key) }
        }
    }
}
