import Foundation

/// The `.noopbak` entries for lab report pages: `lab-reports/<yyyy-MM-dd>/<report id>/<millis>.jpg`, one folder
/// per report inside its date's folder, mirroring the app's `LabReports` folder (`LabReportFolders`). Backups from
/// before 12.3.1 hold `lab-reports/<yyyy-MM-dd>/<millis>.jpg`, one folder per date; they still restore, as that
/// date's `legacy` report. On unless the wearer turns it off: the pages are part of their lab
/// record. The results themselves are in the database either way.
public enum BackupLabReports {
    public static let optInKey = "backup.includeLabReports"
    public static let includedByDefault = true

    /// Whether backups carry the pages: the wearer's choice, or on when they never made one.
    public static func isIncluded(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: optInKey) as? Bool ?? includedByDefault
    }
    public static let entryFolder = "lab-reports"
    public static let maxPageBytes: Int64 = 32 * 1_048_576

    /// The report day, report folder and file name for a backup entry path, or nil when it is not a page this app
    /// could have written. The day must be a real `yyyy-MM-dd` key, the report folder an id the app makes (nil for
    /// a backup from before 12.3.1) and the name one the app writes, so a crafted entry cannot reach another file.
    public static func page(forEntry path: String) -> (day: String, report: String?, name: String)? {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3 || parts.count == 4, parts[0] == entryFolder, isDay(parts[1]) else { return nil }
        let day = parts[1], name = parts[parts.count - 1]
        let report = parts.count == 4 ? parts[2] : nil
        if let report, !LabReportFolders.isReportFolder(report) { return nil }
        // A document report's title and note, the empty mark that lists a report typed in by hand, and the
        // list of a report's own results.
        if name == "info.json" || name == "typed" || name == LabReportFolders.markersFile { return (day, report, name) }
        guard name.hasSuffix(".jpg"),
              !name.dropLast(4).isEmpty, name.dropLast(4).allSatisfy(\.isASCII), name.dropLast(4).allSatisfy(\.isNumber)
        else { return nil }
        return (day, report, name)
    }

    /// A report date folder's name: `yyyy-MM-dd`.
    static func isDay(_ name: String) -> Bool {
        name.range(of: "^(19|20)[0-9]{2}-[01][0-9]-[0-3][0-9]$", options: .regularExpression) != nil
    }
}
