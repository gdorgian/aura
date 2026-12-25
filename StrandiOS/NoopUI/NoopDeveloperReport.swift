import SwiftUI
import CryptoKit
import CommonCrypto
import WhoopStore
import ZIPFoundation

/// The sleep report a tester sends the developer: the strap's samples for the chosen days, the app's nights, the
/// tester's sleep marks and check-ins, phone use and the strap log, zipped and sealed with a password
/// the app makes and shows once. The file and the password travel separately, so the file alone reveals nothing.
///
/// Format of `report.aura`: "AURARPT1", 16-byte salt, iterations and chunk size (UInt32, big-endian), then the
/// zip in 4 MB chunks, each `[UInt32 length][AES-GCM sealed box]` with the chunk number and a last-chunk flag as
/// associated data, so a chunk cannot be dropped, moved or cut off unnoticed. Key: PBKDF2-HMAC-SHA256.
enum DeveloperReport {
    static let ranges: [(label: String, days: Int?)] = [("7 days", 7), ("14 days", 14), ("30 days", 30),
                                                         ("60 days", 60), ("90 days", 90), ("All", nil)]
    static let iterations: UInt32 = 210_000
    static let chunkSize = 4 << 20
    static let magic = Data("AURARPT1".utf8)

    struct Made { let file: URL; let password: String }

    /// The reports being made right now, and those of them whose sheet closed, so nobody will see the password.
    @MainActor private static var running: Set<ReportRun> = []
    @MainActor private static var abandoned: Set<ReportRun> = []

    /// The sheet closed: a report still being made goes as soon as it is finished. One that was finished stays,
    /// because the app it was shared to may still be reading it. That one, and what a crash cut off, goes before
    /// a report made an hour or more later (`ReportRun.removeOld`), or with `NoopScratch.purge` at launch.
    @MainActor static func sheetClosed() { abandoned = running }

    /// Builds `export.zip` in this report's own folder. Checks the free space first and leaves nothing behind when it
    /// does not get to the end.
    @MainActor
    static func make(days: Int?, repo: Repository, live: LiveState) async throws -> Made {
        guard let store = await repo.storeHandle() else { throw ReportError.noStore }
        let now = Int(Date().timeIntervalSince1970)
        let since = days.map { now - $0 * 86_400 } ?? 0
        let scratch = NoopScratch.directory()
        ReportRun.removeOld(in: scratch, running: running)
        let run = ReportRun(in: scratch)
        running.insert(run)
        defer { running.remove(run); abandoned.remove(run) }
        // As for a backup: the copy, and the zip made from it beside it.
        let required = BackupSpace.requiredForBackup(recordBytes: try await store.researchCopyBytes(since: since))
        if let refusal = spaceRefusal(required, near: scratch) { throw refusal }
        do {
            defer { try? FileManager.default.removeItem(at: run.work) }
            let made = try await build(run, days: days, now: now, since: since, store: store, repo: repo, live: live)
            if abandoned.contains(run) { try? FileManager.default.removeItem(at: run.folder) }
            return made
        } catch {
            try? FileManager.default.removeItem(at: run.folder)
            guard DataBackup.isDiskFull(error) else { throw error }
            throw spaceRefusal(required, near: scratch) ?? ReportError.noSpace(String(localized: "This phone ran out of free space while the report was made, so nothing was saved. Storage shows what can go."))
        }
    }

    private static func spaceRefusal(_ required: Int64, near scratch: URL) -> ReportError? {
        guard let available = DataBackup.availableBytes(near: scratch.path),
              BackupSpace.shortfall(required: required, available: available) != nil else { return nil }
        let need = ByteCountFormatter.string(fromByteCount: required, countStyle: .file)
        let free = ByteCountFormatter.string(fromByteCount: available, countStyle: .file)
        return .noSpace(String(localized: "The report needs about \(need) of free space while it is made, and this phone has \(free). Storage shows what can go."))
    }

    /// Runs the heavy steps off the main actor.
    @MainActor
    private static func build(_ run: ReportRun, days: Int?, now: Int, since: Int, store: WhoopStore, repo: Repository, live: LiveState) async throws -> Made {
        let work = run.work, out = run.out
        let fm = FileManager.default
        try fm.createDirectory(at: work, withIntermediateDirectories: true)

        try await store.exportResearchCopy(to: work.appendingPathComponent("aura-data.sqlite"), since: since)
        let nights = work.appendingPathComponent("night-model", isDirectory: true)
        try fm.createDirectory(at: nights, withIntermediateDirectories: true)
        // Time the wearer marked "This wasn't sleep": labels for the new sleep reading.
        if fm.fileExists(atPath: NotSleepMarks.url.path) {
            try? fm.copyItem(at: NotSleepMarks.url, to: nights.appendingPathComponent("not-sleep.json"))
        }
        // "How did you sleep?": the wearer's own word for each night it was asked.
        if fm.fileExists(atPath: MorningCheckIns.url.path) {
            try? fm.copyItem(at: MorningCheckIns.url, to: nights.appendingPathComponent("morning-checkin.json"))
        }
        // iOS's own MetricKit reports (`NoopMetricReports`, the last 30): where each hang was stuck, CPU and GPU
        // time, energy and display figures. The performance half of the report.
        if let reports = NoopMetricReports.folder, fm.fileExists(atPath: reports.path) {
            try? fm.copyItem(at: reports, to: work.appendingPathComponent("metrickit", isDirectory: true))
        }
        let phone = PhoneUse.events().filter { $0.t >= since }
            .map { "{\"t\":\($0.t),\"e\":\"\($0.unlock ? "unlock" : "lock")\"}\n" }.joined()
        try Data(phone.utf8).write(to: work.appendingPathComponent("phone-use.jsonl"))
        // "How's your energy?" and "How do you feel now?": the wearer's own score to fit the Energy curve against.
        let firstDay = Repository.localDayKey(Date(timeIntervalSince1970: TimeInterval(since)))
        let felt = await repo.feltEnergy(from: firstDay, to: Repository.localDayKey(Date().addingTimeInterval(86_400)))
        try Data(FeltEnergy.jsonl(felt).utf8).write(to: work.appendingPathComponent("felt-energy.jsonl"))
        let extra = await DebugDataDiagnostics.dynamicLines(repo: repo)
        try Data(live.exportableLogText(extraHeaderLines: extra).utf8).write(to: work.appendingPathComponent("strap-log.txt"))
        let info: [String: Any] = [
            "app_version": Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "",
            "build": Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "",
            "ios": UIDevice.current.systemVersion, "device_id": repo.deviceId,
            "since": since, "made": now, "days": days ?? -1,
            "utc_offset_s": TimeZone.current.secondsFromGMT(), "time_zone": TimeZone.current.identifier,
        ]
        try JSONSerialization.data(withJSONObject: info, options: [.prettyPrinted, .sortedKeys])
            .write(to: work.appendingPathComponent("info.json"))

        let password = makePassword()
        try await Task.detached(priority: .userInitiated) {
            let inner = work.appendingPathComponent("report.zip")
            let zip = try Archive(url: inner, accessMode: .create)
            // File by file, folders included: ZIPFoundation adds a folder entry without what is inside it.
            let files = fm.enumerator(atPath: work.path)?.compactMap { $0 as? String } ?? []
            for name in files where name != "report.zip" {
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: work.appendingPathComponent(name).path, isDirectory: &isDir), !isDir.boolValue else { continue }
                try zip.addEntry(with: name, relativeTo: work, compressionMethod: .deflate)
            }
            // It is in the zip now; gone, it leaves its room to the sealed file and the outer zip.
            try fm.removeItem(at: work.appendingPathComponent("aura-data.sqlite"))
            let sealed = work.appendingPathComponent("report.aura")
            try seal(inner, to: sealed, password: password)
            try fm.removeItem(at: inner)
            try Data(readme.utf8).write(to: work.appendingPathComponent("README.txt"))
            let outer = try Archive(url: out, accessMode: .create)
            try outer.addEntry(with: "README.txt", relativeTo: work, compressionMethod: .deflate)
            try outer.addEntry(with: "report.aura", relativeTo: work, compressionMethod: .none)
        }.value
        return Made(file: out, password: password)
    }

    enum ReportError: LocalizedError {
        case noStore, crypto
        /// The report did not fit on this phone; the sheet offers Storage.
        case noSpace(String)
        var errorDescription: String? {
            switch self {
            case .noStore: String(localized: "The local store could not be opened.")
            case .crypto: String(localized: "The report could not be sealed.")
            case .noSpace(let message): message
            }
        }
    }

    static let readme = """
    Aura sleep report

    report.aura is your strap's data for the days you chose, sealed with a password. It opens only with that
    password, which Aura showed you once. Send this zip to the developer, and the password in a separate
    message. Nothing else on your phone is in it: no chats, journal, photos or workouts, only your 1 to 5
    energy answers. It also holds iOS's own reports of how Aura ran on your phone (speed, freezes, battery), to
    make it faster and cooler.
    """

    /// 20 letters and digits without look-alikes (0/O, 1/I/L), in four groups: about 99 bits.
    static func makePassword() -> String {
        let alphabet = Array("ABCDEFGHJKMNPQRSTUVWXYZ23456789")
        var rng = SystemRandomNumberGenerator()
        let chars = (0..<20).map { _ in alphabet[Int.random(in: 0..<alphabet.count, using: &rng)] }
        return stride(from: 0, to: 20, by: 5).map { String(chars[$0..<$0 + 5]) }.joined(separator: "-")
    }

    static func key(_ password: String, salt: Data, iterations: UInt32) throws -> SymmetricKey {
        var derived = [UInt8](repeating: 0, count: 32)
        let pw = Array(password.utf8)
        let status = salt.withUnsafeBytes { s in
            CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), password, pw.count,
                                 s.bindMemory(to: UInt8.self).baseAddress, salt.count,
                                 CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), iterations, &derived, derived.count)
        }
        guard status == kCCSuccess else { throw ReportError.crypto }
        return SymmetricKey(data: derived)
    }

    static func seal(_ src: URL, to dst: URL, password: String) throws {
        var salt = Data(count: 16)
        guard salt.withUnsafeMutableBytes({ SecRandomCopyBytes(kSecRandomDefault, 16, $0.baseAddress!) }) == errSecSuccess
        else { throw ReportError.crypto }
        let key = try key(password, salt: salt, iterations: iterations)
        FileManager.default.createFile(atPath: dst.path, contents: nil)
        let input = try FileHandle(forReadingFrom: src), output = try FileHandle(forWritingTo: dst)
        defer { try? input.close(); try? output.close() }
        func be(_ v: UInt32) -> Data { withUnsafeBytes(of: v.bigEndian) { Data($0) } }
        try output.write(contentsOf: magic + salt + be(iterations) + be(UInt32(chunkSize)))
        let total = (try FileManager.default.attributesOfItem(atPath: src.path)[.size] as? NSNumber)?.intValue ?? 0
        var index: UInt64 = 0, done = 0
        repeat {
            let chunk = try input.read(upToCount: chunkSize) ?? Data()
            done += chunk.count
            let last = done >= total
            let aad = withUnsafeBytes(of: index.bigEndian) { Data($0) } + Data([last ? 1 : 0])
            guard let box = try AES.GCM.seal(chunk, using: key, authenticating: aad).combined else { throw ReportError.crypto }
            try output.write(contentsOf: be(UInt32(box.count)) + box)
            index += 1
            if last { break }
        } while true
    }
}

/// Choose the days, make the report, then the password and the share button.
struct NoopDeveloperReportSheet: View {
    let repo: Repository
    let live: LiveState
    let close: () -> Void
    let openStorage: () -> Void
    @State private var days: Int? = 14
    @State private var working = false
    @State private var made: DeveloperReport.Made?
    @State private var failure: String?
    @State private var failureOffersStorage = false
    @State private var copied = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if let made { result(made) } else { setup }
            }
            .padding(.horizontal, NoopSpace.l)
            .padding(.bottom, NoopSpace.xxl)
        }
        .noopSheetHeader { NoopSheetHeader(title: "Sleep report", close: close) }
    }

    private var setup: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Helps make sleep detection better, and Aura faster and cooler. It holds your strap's data for the days you choose, the nights Aura read, your answers to \u{201C}which is closer?\u{201D} and \u{201C}how did you sleep?\u{201D}, and iOS's reports of how Aura ran. No chats, journal, photos or workouts.")
                .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                .fixedSize(horizontal: false, vertical: true)
            NoopSectionLabel("How many days").padding(.horizontal, 2)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 8)], spacing: 8) {
                ForEach(DeveloperReport.ranges, id: \.label) { range in
                    NoopChip(title: range.label, isOn: days == range.days) { days = range.days }
                }
            }
            Text("Two weeks is the most useful. More days make a larger file.")
                .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopQuietInk())
            if let failure {
                Text(failure.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.warm)
                    .fixedSize(horizontal: false, vertical: true)
                if failureOffersStorage {
                    NoopActionButton(title: "Open Storage", systemImage: "internaldrive", variant: .secondary, size: .medium, action: openStorage)
                }
            }
            NoopActionButton(title: working ? "Making the report…" : "Make the report", systemImage: "lock.fill",
                             variant: .primary, enabled: !working) { make() }
        }
    }

    private func result(_ made: DeveloperReport.Made) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Your password").font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold))
                .noopCapsTracking(0.9).textCase(String.noopHasCaps ? .uppercase : nil).foregroundStyle(NoopQuietInk())
            Text(made.password.noopLocalized)
                .font(.system(size: 22, weight: .semibold, design: .monospaced))
                .foregroundStyle(NoopHTMLColor.ink)
                .textSelection(.enabled)
                .minimumScaleFactor(0.7)
                .lineLimit(1)
            NoopActionButton(title: copied ? "Copied" : "Copy the password", systemImage: copied ? "checkmark" : "doc.on.doc",
                             variant: .secondary, size: .medium) {
                UIPasteboard.general.string = made.password
                NoopHaptics.play(.tick)
                copied = true
            }
            VStack(alignment: .leading, spacing: 8) {
                step(1, "Share export.zip with the developer on Discord.")
                step(2, "Send the password in a separate message.")
                step(3, "Only that password opens the file. Aura shows it this once and does not keep it.")
            }
            NoopActionButton(title: "Share export.zip", systemImage: "square.and.arrow.up", variant: .primary) {
                FileExport.exportFile(at: made.file, suggestedName: "export.zip")
            }
        }
    }

    private func step(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(n)").font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.night)
            Text(text.noopLocalized).font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.inkSoft)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func make() {
        working = true
        failure = nil
        failureOffersStorage = false
        Task {
            defer { working = false }
            do { made = try await DeveloperReport.make(days: days, repo: repo, live: live) } catch {
                if case DeveloperReport.ReportError.noSpace = error { failureOffersStorage = true }
                failure = (error as? DeveloperReport.ReportError)?.errorDescription
                    ?? String(localized: "The report was not made. Close Aura, open it again and try once more.")
                DataBackup.note("sleep report: \(error)")
            }
        }
    }
}
