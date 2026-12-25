import Foundation

/// Which progress photos a `.noopbak` may carry. The rows ride the database, the images are files beside it, so
/// without this a restore brings back entries with no picture. Written only when the wearer switches it on: these
/// are photos of their body, and backups get shared. A build that does not know the entries ignores them.
public enum BackupProgressPhotos {
    public static let optInKey = "backup.includeProgressPhotos"
    public static let entryFolder = "progress-photos"
    public static let maxPhotoBytes: Int64 = 32 * 1_048_576

    /// The file name for a backup entry path, or nil when it is not a photo this app could have written. Names
    /// are `<UUID>.jpg`, so a crafted entry cannot reach another file.
    public static func photoName(forEntry path: String) -> String? {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, parts[0] == entryFolder else { return nil }
        let name = String(parts[1])
        guard name.hasSuffix(".jpg"), UUID(uuidString: String(name.dropLast(4))) != nil else { return nil }
        return name
    }
}
