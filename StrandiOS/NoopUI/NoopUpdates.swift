#if os(iOS)
import Observation
import SwiftUI
import UIKit
import UserNotifications
import WhoopProtocol

// MARK: - The center

/// Aura's releases, the wearer's channel, and the IPA downloads. iOS lets a sideloaded app fetch its next
/// IPA but never install it, so the job ends with the file saved and the wearer told.
@MainActor
@Observable
final class NoopUpdateCenter {
    static let shared = NoopUpdateCenter()

    enum Job: Equatable {
        case idle
        case downloading(Double)
        case saved(path: String, place: String)
        case failed(String)
    }

    /// A release picked to read, for `.sheet(item:)`.
    struct Choice: Identifiable, Equatable {
        let release: AuraRelease
        var id: Int { release.build }
    }

    private(set) var releases: [AuraRelease] = []
    private(set) var loading = false
    private(set) var failed = false
    private(set) var jobs: [Int: Job] = [:]
    var presented: Choice?

    static let betasKey = "updates.betas"
    private static let savedKey = "updates.savedFiles"
    private static let folderKey = "updates.folderBookmark"
    private static let folderNameKey = "updates.folderName"

    var betas: Bool {
        access(keyPath: \.betas)
        return UserDefaults.standard.bool(forKey: Self.betasKey)
    }

    /// The releases this wearer sees, the build they run always among them.
    var visible: [AuraRelease] {
        releases.filter { !$0.prerelease || betas || $0.build == UpdateWatch.installedBuild }
    }

    /// The newest release past the installed build on the wearer's channel.
    var newest: AuraRelease? {
        AuraRelease.onChannel(releases, betas: betas)
            .filter { $0.build > UpdateWatch.installedBuild }
            .max { $0.build < $1.build }
    }

    private init() {
        let saved = UserDefaults.standard.dictionary(forKey: Self.savedKey) as? [String: [String]] ?? [:]
        for (build, file) in saved where file.count == 2 {
            if let b = Int(build), FileManager.default.fileExists(atPath: file[0]) {
                jobs[b] = .saved(path: file[0], place: file[1])
            }
        }
    }

    /// When the list was last read in full.
    @ObservationIgnored private var readAt = Date.distantPast

    /// The Versions page: a list read in the last 10 minutes is not asked for again. The Check button and the
    /// automatic check always ask. An unchanged list costs no download then: iOS keeps the last answer and GitHub
    /// says it still holds (measured 24 Dec 2026: 0 bytes instead of 38 KB, after a new launch too).
    func refreshIfOld() async {
        guard releases.isEmpty || Date().timeIntervalSince(readAt) > 600 else { return }
        await refresh()
    }

    func refresh() async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        let fresh = await UpdateChecker.fetchAuraReleases()
        failed = fresh.isEmpty
        if !fresh.isEmpty {
            releases = fresh.sorted { $0.build > $1.build }
            readAt = Date()
        }
        #if DEBUG
        // Simulator check of a download that didn't finish: `--noop-update-failed`, with
        // `--noop-update-low-space` for the storage message.
        if CommandLine.arguments.contains("--noop-update-failed"), let first = releases.first, presented == nil {
            jobs[first.build] = .failed("Cannot create file")
            presented = Choice(release: first)
        }
        #endif
    }

    func setBetas(_ on: Bool) {
        withMutation(keyPath: \.betas) { UserDefaults.standard.set(on, forKey: Self.betasKey) }
        UpdateWatch.channelChanged()
    }

    func present(build: Int) {
        Task {
            if releases.isEmpty { await refresh() }
            if let release = releases.first(where: { $0.build == build }) { presented = Choice(release: release) }
        }
    }

    // MARK: Downloading

    func job(_ build: Int) -> Job { jobs[build] ?? .idle }

    func download(_ release: AuraRelease) {
        guard let url = release.ipaURL else { return }
        jobs[release.build] = .downloading(0)
        NoopUpdateDownloads.shared.start(url: url, build: release.build, version: release.version,
                                         beta: release.prerelease, fileName: release.ipaName ?? url.lastPathComponent)
    }

    /// Whole percents only: every view that shows the job redraws on each change (Today's card included).
    func progressed(build: Int, fraction: Double) {
        if case .downloading(let last) = jobs[build], Int(last * 100) == Int(fraction * 100) { return }
        jobs[build] = .downloading(fraction)
    }

    func finished(build: Int, version: String, beta: Bool, path: String, place: String) {
        jobs[build] = .saved(path: path, place: place)
        var saved = UserDefaults.standard.dictionary(forKey: Self.savedKey) as? [String: [String]] ?? [:]
        saved[String(build)] = [path, place]
        UserDefaults.standard.set(saved, forKey: Self.savedKey)
        UpdateWatch.notify(id: "noop.update.saved.\(build)",
                           title: String(localized: "Aura \(version)\(beta ? " Beta" : "") is downloaded"),
                           body: String(localized: "It's in \(place). Sign it the way you usually do."))
    }

    func failedDownload(build: Int, reason: String) { jobs[build] = .failed(reason) }

    /// Every Aura release, for when a download from inside the app won't finish.
    static let allReleases = URL(string: "https://github.com/gdorgian/aura/releases")!

    /// The space a download of `release` needs when the phone has less than that free, else nil. The file
    /// lands in a temporary place and is then copied into Files, so it needs about twice its size.
    static func spaceNeeded(for release: AuraRelease) -> Int64? {
        guard release.ipaSize > 0 else { return nil }
        let need = release.ipaSize * 2
        #if DEBUG
        if CommandLine.arguments.contains("--noop-update-low-space") { return need }
        #endif
        let values = try? URL(fileURLWithPath: NSHomeDirectory())
            .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        guard let free = values?.volumeAvailableCapacityForImportantUsage, free < need else { return nil }
        return need
    }

    /// Opens Files on the saved IPA.
    func showInFiles(path: String) {
        let escaped = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path
        let fallback = URL(string: "shareddocuments://")!
        UIApplication.shared.open(URL(string: "shareddocuments://" + escaped) ?? fallback) { opened in
            if !opened { UIApplication.shared.open(fallback) }
        }
    }

    // MARK: Where files go

    /// The folder the wearer chose once, or nil for the app's own folder in Files.
    nonisolated static func chosenFolderBookmark() -> Data? { UserDefaults.standard.data(forKey: folderKey) }
    var folderName: String {
        access(keyPath: \.folderName)
        return UserDefaults.standard.string(forKey: Self.folderNameKey) ?? "Aura"
    }

    /// Keeps the folder for later downloads, or says why it can't: a choice that silently did nothing was
    /// reported on 12.1.5. The folder is written to once here, so a folder Aura may not write into is
    /// caught now rather than at the end of a 300 MB download.
    @discardableResult
    func chooseFolder(_ url: URL) -> String? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let probe = url.appendingPathComponent(".aura-write-test")
        do {
            try Data().write(to: probe)
            try? FileManager.default.removeItem(at: probe)
        } catch {
            NSLog("Aura update folder not writable: %@", error.localizedDescription)
            return String(localized: "Aura can't save into \(url.lastPathComponent). Pick a folder inside it, or another one.")
        }
        let data: Data
        do {
            data = try url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
        } catch {
            NSLog("Aura update folder bookmark failed: %@", error.localizedDescription)
            return String(localized: "Aura couldn't keep \(url.lastPathComponent): \(error.localizedDescription)")
        }
        folderChanged {
            UserDefaults.standard.set(data, forKey: Self.folderKey)
            UserDefaults.standard.set(url.lastPathComponent, forKey: Self.folderNameKey)
        }
        return nil
    }

    /// Back to Aura's own folder in Files.
    func useOwnFolder() {
        folderChanged {
            UserDefaults.standard.removeObject(forKey: Self.folderKey)
            UserDefaults.standard.removeObject(forKey: Self.folderNameKey)
        }
    }

    var hasChosenFolder: Bool {
        access(keyPath: \.hasChosenFolder)
        return Self.chosenFolderBookmark() != nil
    }

    /// The folder's name and whether one is chosen both live in UserDefaults: a write to them tells their readers.
    private func folderChanged(_ write: () -> Void) {
        withMutation(keyPath: \.folderName) { withMutation(keyPath: \.hasChosenFolder, write) }
    }

    /// IPAs in the app's own folder for builds already installed are 380 MB of nothing.
    func clearInstalledDownloads() {
        let installed = UpdateWatch.installedBuild
        let folder = NoopUpdateDownloads.ownFolder
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.pathExtension == "ipa" {
            guard let tail = file.deletingPathExtension().lastPathComponent.components(separatedBy: "-aura.").last,
                  let build = Int(tail), build <= installed else { continue }
            try? FileManager.default.removeItem(at: file)
            jobs[build] = nil
        }
    }
}

// MARK: - The background session

/// A background URLSession, so a 380 MB file keeps coming with the app closed. The session and its
/// delegate must exist before iOS reports a finished task, which may be on a fresh launch.
final class NoopUpdateDownloads: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    static let shared = NoopUpdateDownloads()

    /// iOS's handler for a wake with finished tasks. Called once the session has reported them.
    var backgroundCompletion: (() -> Void)?

    static let identifier = (Bundle.main.bundleIdentifier ?? "com.noopapp.noop") + ".updates"

    /// Files, On My iPhone, Aura, Downloads. File sharing is on, so the wearer sees it.
    static var ownFolder: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let folder = docs.appendingPathComponent("Downloads", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// Made once, under a lock: creating a background session waits on iOS's download service, which can
    /// take seconds on a busy phone. On the main thread at launch that wait tripped iOS's 30-second
    /// launch watchdog (0x8BADF00D in StrandiOSApp.init).
    private let sessionLock = NSLock()
    private var madeSession: URLSession?
    private var session: URLSession {
        sessionLock.lock(); defer { sessionLock.unlock() }
        if let madeSession { return madeSession }
        let config = URLSessionConfiguration.background(withIdentifier: Self.identifier)
        config.isDiscretionary = false
        config.sessionSendsLaunchEvents = true
        let made = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        madeSession = made
        return made
    }

    /// A plain session for when iOS's download service can't make its temporary file (NSURLErrorCannotCreateFile,
    /// two testers on 17 Nov and 3 Dec 2026, every retry the same): this one downloads in the app's own process,
    /// so it needs Aura open until it finishes.
    private var madePlainSession: URLSession?
    private var plainSession: URLSession {
        sessionLock.lock(); defer { sessionLock.unlock() }
        if let madePlainSession { return madePlainSession }
        let made = URLSession(configuration: .default, delegate: self, delegateQueue: nil)
        madePlainSession = made
        return made
    }

    /// Make the session at launch, off the main thread, so tasks still running report to this delegate.
    func attach() { DispatchQueue.global(qos: .utility).async { _ = self.session } }

    private struct Ticket: Codable {
        let build: Int
        let version: String
        let beta: Bool
        let fileName: String
        /// The release's own address. GitHub hands the file out through a link that expires within
        /// minutes, so a download resumed after a long pause must start again from here. Optional: tickets
        /// written by 12.1.5 have none.
        var source: String?
    }

    func start(url: URL, build: Int, version: String, beta: Bool, fileName: String) {
        let task = session.downloadTask(with: url)
        let ticket = Ticket(build: build, version: version, beta: beta, fileName: (fileName as NSString).lastPathComponent,
                            source: url.absoluteString)
        task.taskDescription = (try? JSONEncoder().encode(ticket)).flatMap { String(data: $0, encoding: .utf8) }
        task.resume()
    }

    /// A dropped connection resumes from where it stopped, this many times, before the wearer is told.
    private static let resumeLimit = 3
    private var resumes: [Int: Int] = [:]
    /// Fresh starts after a dead link, on top of the resumes.
    private static let restartLimit = 2
    private var restarts: [Int: Int] = [:]
    private let lock = NSLock()

    private func ticket(_ task: URLSessionTask) -> Ticket? {
        task.taskDescription?.data(using: .utf8).flatMap { try? JSONDecoder().decode(Ticket.self, from: $0) }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard let ticket = ticket(downloadTask), totalBytesExpectedToWrite > 0 else { return }
        let fraction = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
        Task { @MainActor in NoopUpdateCenter.shared.progressed(build: ticket.build, fraction: fraction) }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let ticket = ticket(downloadTask) else { return }
        // The temporary file is gone when this returns, so it moves here, not in a Task. A download iOS
        // resumed after an interruption finishes with 206, so any 2xx is a whole file.
        let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            // An expired link answers 403 (or 404) after a long pause: fetch a fresh one rather than give up.
            if restart(ticket, after: String(localized: "GitHub answered \(status)"), in: session) { return }
            fail(ticket, String(localized: "GitHub answered \(status)"))
            return
        }
        let saved: (url: URL, place: String)
        switch Self.move(location, named: ticket.fileName) {
        case .success(let s): saved = s
        case .failure(let error):
            fail(ticket, String(localized: "it couldn't be saved to Files (\(error.localizedDescription))"))
            return
        }
        lock.lock(); resumes[ticket.build] = nil; restarts[ticket.build] = nil; lock.unlock()
        Task { @MainActor in
            NoopUpdateCenter.shared.finished(build: ticket.build, version: ticket.version, beta: ticket.beta,
                                             path: saved.url.path, place: saved.place)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error = error as NSError?, let ticket = ticket(task) else { return }
        // Pick up where it stopped rather than start the 300 MB again.
        if let data = error.userInfo[NSURLSessionDownloadTaskResumeData] as? Data {
            lock.lock()
            let tries = resumes[ticket.build, default: 0]
            if tries < Self.resumeLimit { resumes[ticket.build] = tries + 1 }
            lock.unlock()
            if tries < Self.resumeLimit {
                let next = session.downloadTask(withResumeData: data)
                next.taskDescription = task.taskDescription
                next.resume()
                return
            }
        }
        // iOS's download service couldn't make its file: try once more in the app's own session.
        if error.code == NSURLErrorCannotCreateFile, session !== plainSession,
           let source = ticket.source, let url = URL(string: source) {
            NSLog("Aura update download moving to the app's own session (%@)", error.localizedDescription)
            let next = plainSession.downloadTask(with: url)
            next.taskDescription = task.taskDescription
            next.resume()
            return
        }
        if error.code != NSURLErrorCancelled, restart(ticket, after: error.localizedDescription, in: session) { return }
        fail(ticket, error.localizedDescription)
    }

    /// Starts the download again from the release's own address (a fresh link), a limited number of
    /// times. True when it did.
    private func restart(_ ticket: Ticket, after reason: String, in session: URLSession) -> Bool {
        guard let source = ticket.source, let url = URL(string: source) else { return false }
        lock.lock()
        let tries = restarts[ticket.build, default: 0]
        if tries < Self.restartLimit { restarts[ticket.build] = tries + 1 }
        lock.unlock()
        guard tries < Self.restartLimit else { return false }
        NSLog("Aura update download restarting (%@), try %d", reason, tries + 1)
        let task = session.downloadTask(with: url)
        task.taskDescription = (try? JSONEncoder().encode(ticket)).flatMap { String(data: $0, encoding: .utf8) }
        task.resume()
        return true
    }

    private func fail(_ ticket: Ticket, _ reason: String) {
        NSLog("Aura update download failed: %@", reason)
        lock.lock(); resumes[ticket.build] = nil; restarts[ticket.build] = nil; lock.unlock()
        Task { @MainActor in NoopUpdateCenter.shared.failedDownload(build: ticket.build, reason: reason) }
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        let done = backgroundCompletion
        backgroundCompletion = nil
        if let done { DispatchQueue.main.async(execute: done) }
    }

    /// To the chosen folder when it can still be reached, otherwise the app's own. A move into another
    /// provider's folder can fail where a copy works, so each place tries both, and the last error is
    /// kept to tell the wearer (and the log) what went wrong.
    private static func move(_ location: URL, named name: String) -> Result<(url: URL, place: String), Error> {
        let fm = FileManager.default
        var lastError: Error = CocoaError(.fileWriteUnknown)
        func place(into folder: URL) -> URL? {
            let target = folder.appendingPathComponent(name)
            try? fm.removeItem(at: target)
            do { try fm.moveItem(at: location, to: target); return target } catch { lastError = error }
            do { try fm.copyItem(at: location, to: target); return target } catch { lastError = error }
            return nil
        }
        if let data = NoopUpdateCenter.chosenFolderBookmark() {
            var stale = false
            do {
                let folder = try URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale)
                let scoped = folder.startAccessingSecurityScopedResource()
                defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
                if let target = place(into: folder) { return .success((target, folder.lastPathComponent)) }
                NSLog("Aura update: chosen folder refused the file: %@", lastError.localizedDescription)
            } catch {
                NSLog("Aura update: chosen folder unreachable: %@", error.localizedDescription)
            }
        }
        if let target = place(into: ownFolder) { return .success((target, "Files, in Aura's Downloads")) }
        NSLog("Aura update: could not save the file: %@", lastError.localizedDescription)
        return .failure(lastError)
    }
}

// MARK: - The release sheet

/// A release to read and fetch. An official one gets the lit page; a beta gets what's new and what's fixed.
struct NoopReleaseSheet: View {
    let release: AuraRelease
    let close: () -> Void

    var body: some View {
        let notes = AuraReleaseNotes(body: release.body, translations: release.translations)
        if release.prerelease {
            NoopBetaNotes(release: release, notes: notes, close: close)
        } else {
            WhatsNewReleasePage(release: release, notes: notes, close: close)
        }
    }
}

private struct NoopBetaNotes: View {
    let release: AuraRelease
    let notes: AuraReleaseNotes
    let close: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NoopSpace.l) {
                if notes.new.isEmpty && notes.fixed.isEmpty {
                    Text(release.notes.noopLocalized)
                        .font(NoopHTMLFont.sans(NoopType.footnote))
                        .foregroundStyle(NoopHTMLColor.copy)
                        .fixedSize(horizontal: false, vertical: true)
                }
                list("What's new", notes.new)
                list("What's fixed", notes.fixed)
            }
            .padding(.horizontal, NoopSpace.l)
            .padding(.top, NoopSpace.s)
            .padding(.bottom, NoopSpace.xl)
        }
        .scrollIndicators(.hidden)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            NoopUpdateFooter(release: release, close: close)
                .padding(.horizontal, NoopSpace.l)
                .padding(.vertical, NoopSpace.s)
                .background(NoopHTMLColor.canvas.ignoresSafeArea(edges: .bottom))
        }
        .noopSheetHeader {
            NoopSheetHeader(title: String(localized: "\(WhatsNewView.shortVersion(release.version)) Beta"), subtitle: String(localized: "Build \(release.build)"), close: close)
        }
        .background(NoopCanvasFill())
        .preferredColorScheme(.dark)
    }

    @ViewBuilder
    private func list(_ title: String, _ lines: [String]) -> some View {
        if !lines.isEmpty {
            VStack(alignment: .leading, spacing: NoopSpace.xs) {
                NoopSectionLabel(title)
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    Text(line.noopLocalized)
                        .font(NoopHTMLFont.sans(NoopType.footnote))
                        .foregroundStyle(NoopHTMLColor.ink)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.vertical, 2)
                }
            }
        }
    }
}

/// Download, its progress, and where the file went. One tap; nothing leaves the app.
struct NoopUpdateFooter: View {
    let release: AuraRelease
    let close: () -> Void
    private let center = NoopUpdateCenter.shared
    @Environment(AppModel.self) private var model
    /// A report of the failed download, opened over this sheet.
    @State private var report: NoopBugReportDraft?

    private var size: String {
        ByteCountFormatter.string(fromByteCount: release.ipaSize, countStyle: .file)
    }

    var body: some View {
        VStack(spacing: NoopSpace.xs) {
            switch center.job(release.build) {
            case .downloading(let fraction):
                ProgressView(value: fraction)
                    .tint(NoopHTMLColor.blue)
                    .accessibilityLabel("Downloading")
                Text(fraction > 0 ? String(localized: "\(Int(fraction * 100))% of \(size). You can leave the app.") : String(localized: "Starting. You can leave the app."))
                    .font(NoopHTMLFont.sans(NoopType.caption)).monospacedDigit()
                    .foregroundStyle(NoopHTMLColor.copy)
                    .frame(minHeight: 44)
            case .saved(let path, let place):
                Text("Saved to \(place). Sign it the way you usually do.")
                    .font(NoopHTMLFont.sans(NoopType.caption))
                    .foregroundStyle(NoopHTMLColor.copy)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                NoopActionButton(title: "Show in Files") { center.showInFiles(path: path) }
            case .failed(let reason):
                failed(reason)
            case .idle:
                if release.build == UpdateWatch.installedBuild {
                    NoopActionButton(title: "Done", action: close)
                } else if release.ipaURL == nil {
                    Text("This release has no IPA attached.")
                        .font(NoopHTMLFont.sans(NoopType.caption))
                        .foregroundStyle(NoopHTMLColor.copy)
                    NoopActionButton(title: "Done", action: close)
                } else {
                    downloadButton
                }
            }
        }
        .environment(\.noopAccent, .of(NoopHTMLColor.blue))
        .sheet(item: $report) { draft in
            NoopBugReportSheet(draft: draft, logText: { model.live.exportableLogText() }) { report = nil }
                .noopSheet([.large])
        }
    }

    /// A download that didn't finish: why, when the phone is short of space; then another way to get it,
    /// and a report so it can be fixed.
    @ViewBuilder private func failed(_ reason: String) -> some View {
        let need = NoopUpdateCenter.spaceNeeded(for: release)
        Group {
            if let need {
                Text("Your iPhone needs about \(ByteCountFormatter.string(fromByteCount: need, countStyle: .file)) free for this download. Free some space, then try again.")
            } else {
                Text("The download didn't finish (\(reason)). Get it from GitHub instead, and send a report so it can be fixed.")
            }
        }
        .font(NoopHTMLFont.sans(NoopType.caption))
        .foregroundStyle(NoopHTMLColor.copy)
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        downloadButton
        HStack(spacing: NoopSpace.xs) {
            NoopActionButton(title: "Open on GitHub", variant: .secondary, size: .medium) {
                NoopHaptics.play(.tick)
                UIApplication.shared.open(release.url)
            }
            NoopActionButton(title: "Report it", variant: .secondary, size: .medium) {
                NoopHaptics.play(.tick)
                report = NoopBugReportDraft.capture(
                    note: String(localized: "The update to \(release.version) (build \(release.build)) didn't download: \(reason)."))
            }
        }
    }

    private var downloadButton: some View {
        NoopActionButton(title: release.ipaSize > 0 ? String(localized: "Download, \(size)") : String(localized: "Download")) {
            NoopHaptics.play(.add)
            center.download(release)
        }
    }
}

// MARK: - Every version

/// Aura's own releases, read from its GitHub. Betas appear only on the beta channel.
struct NoopAuraVersions: View {
    private let center = NoopUpdateCenter.shared
    @State private var chosen: NoopUpdateCenter.Choice?

    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            Text("Every version")
                .font(NoopHTMLFont.outfit(NoopType.title2)).tracking(-0.6)
                .foregroundStyle(NoopHTMLColor.ink)
                .padding(.top, NoopSpace.xl)
                .accessibilityAddTraits(.isHeader)
            if center.visible.isEmpty {
                Text(center.loading ? "Reading Aura's releases." : "Couldn't reach GitHub. Check your connection and try again.")
                    .font(NoopHTMLFont.sans(NoopType.footnote))
                    .foregroundStyle(NoopHTMLColor.copy)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(center.visible.enumerated()), id: \.element.build) { index, release in
                        if index > 0 { Divider().overlay(NoopHTMLColor.border) }
                        Button { chosen = .init(release: release) } label: { row(release) }
                            .buttonStyle(NoopHTMLPressStyle())
                    }
                }
                .padding(.horizontal, NoopSpace.m)
                .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
            }
        }
        .padding(.horizontal, NoopSpace.l)
        .task { await center.refreshIfOld() }
        .sheet(item: $chosen) { choice in
            NoopReleaseSheet(release: choice.release) { chosen = nil }.noopSheet()
        }
    }

    private func row(_ release: AuraRelease) -> some View {
        HStack(spacing: NoopSpace.s) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Aura \(WhatsNewView.shortVersion(release.version))\(release.prerelease ? " Beta" : "")")
                    .font(NoopHTMLFont.sans(NoopType.subhead, weight: .medium))
                    .foregroundStyle(NoopHTMLColor.ink)
                Text(verbatim: release.build == UpdateWatch.installedBuild ? String(localized: "Build \(release.build), installed") : String(localized: "Build \(release.build)"))
                    .font(NoopHTMLFont.sans(NoopType.footnote)).monospacedDigit()
                    .foregroundStyle(NoopHTMLColor.copy)
            }
            Spacer(minLength: 0)
            NoopChevron()
        }
        .frame(minHeight: 64)
        .contentShape(Rectangle())
    }
}

// MARK: - Updates page

/// Everything about getting a new version: its own page in Settings (6 Nov 2026, it was buried in About),
/// and the same content as a sheet where a release notice opens it.
struct NoopUpdatesSheet: View {
    let close: () -> Void
    /// Set when the page is pushed from Settings: a back header instead of the sheet's close.
    var back: (() -> Void)? = nil

    var body: some View {
        ScrollView {
            VStack(spacing: NoopSpace.m) {
                if let back {
                    NoopBackHeader(label: "Settings", action: back)
                        .padding(.horizontal, -2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                NoopUpdatesRows()
            }
            .padding(.horizontal, NoopSpace.l)
            .padding(.top, NoopSpace.s)
            .padding(.bottom, NoopSpace.xl)
        }
        .scrollIndicators(.hidden)
        .modifier(NoopUpdatesChrome(pushed: back != nil, close: close))
        .background(NoopCanvasFill())
        .preferredColorScheme(.dark)
    }
}

/// The Updates page's two cards: checking and the versions, then how new versions arrive. Also the rows of the
/// Settings spread on a split window (the iPhone Duo open), beside Settings' pages.
struct NoopUpdatesRows: View {
    private let center = NoopUpdateCenter.shared
    @State private var checked = false
    @State private var picking = false
    /// Why the last folder choice didn't take, shown under the row.
    @State private var folderNote: String?
    @State private var versionsOpen = false
    @State private var chosen: NoopUpdateCenter.Choice?
    @AppStorage(UpdateWatch.Keys.enabled) private var daily = UpdateAvailability.defaultEnabled

    private var status: String? {
        if center.loading { return "Checking" }
        guard checked else { return nil }
        return center.failed ? "Couldn't reach GitHub" : "Up to date"
    }

    var body: some View {
        VStack(spacing: NoopSpace.m) {
            card {
                Button { check() } label: {
                    line("Check now", symbol: NoopSettingsGlyph.sync.rawValue, tint: NoopHTMLColor.blue) {
                        if let status {
                            Text(status.noopLocalized).font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                        }
                    }
                }
                .buttonStyle(NoopHTMLPressStyle())
                Divider().overlay(NoopHTMLColor.border)
                line("Every version", symbol: NoopSettingsGlyph.list.rawValue, tint: Color(hex: 0x6F8FAF)) { NoopChevron() }
                    .contentShape(Rectangle())
                    .noopPressableCard { versionsOpen = true }
                Divider().overlay(NoopHTMLColor.border)
                // The way around a download that won't finish in the app.
                Button { UIApplication.shared.open(NoopUpdateCenter.allReleases) } label: {
                    line("All releases on GitHub", symbol: NoopSettingsGlyph.external.rawValue, tint: Color(hex: 0x6F8FAF)) {
                        Image(systemName: "arrow.up.right").font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(NoopQuietInk())
                    }
                }
                .buttonStyle(NoopHTMLPressStyle())
            }
            card {
                line("Look for new versions", symbol: NoopSettingsGlyph.clock.rawValue, tint: NoopHTMLColor.green) {
                    NoopA5TintToggle(isOn: daily, tint: NoopHTMLColor.blue) { daily.toggle() }
                        .accessibilityLabel("Look for new versions")
                }
                Divider().overlay(NoopHTMLColor.border)
                line("Beta updates too", symbol: NoopSettingsGlyph.beta.rawValue, tint: Color(hex: 0xE7B73C)) {
                    NoopA5TintToggle(isOn: center.betas, tint: NoopHTMLColor.blue) { center.setBetas(!center.betas) }
                        .accessibilityLabel("Beta updates too")
                }
                Divider().overlay(NoopHTMLColor.border)
                Button { picking = true } label: {
                    line("Save to", symbol: NoopSettingsGlyph.folder.rawValue, tint: NoopHTMLColor.blue) {
                        Text(center.folderName.noopLocalized).font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy).lineLimit(1).minimumScaleFactor(0.85)
                        NoopChevron()
                    }
                }
                .buttonStyle(NoopHTMLPressStyle())
                .contextMenu {
                    if center.hasChosenFolder {
                        Button("Use Aura's own folder", systemImage: "arrow.uturn.backward") { center.useOwnFolder() }
                    }
                }
                if let folderNote {
                    Text(folderNote.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.warm)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.bottom, NoopSpace.s)
                }
            }
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { result in
            switch result {
            case .success(let url): folderNote = center.chooseFolder(url)
            case .failure(let error): folderNote = String(localized: "The folder couldn't be opened: \(error.localizedDescription)")
            }
        }
        .sheet(item: $chosen) { choice in
            NoopReleaseSheet(release: choice.release) { chosen = nil }.noopSheet()
        }
        .sheet(isPresented: $versionsOpen) {
            ScrollView { NoopAuraVersions().padding(.bottom, NoopSpace.xl) }
                .scrollIndicators(.hidden)
                .background(NoopCanvasFill())
                .preferredColorScheme(.dark)
                .presentationDragIndicator(.visible)
                .noopSheetPane()
        }
    }

    private func check() {
        Task {
            await center.refresh()
            checked = true
            if let newest = center.newest { chosen = .init(release: newest) }
        }
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: 0) { content() }
            .padding(.horizontal, NoopSpace.m)
            .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
    }

    private func line<Trailing: View>(_ title: String, symbol: String, tint: Color, @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: 13) {
            NoopIconTile(symbol: symbol, tint: tint)
            // The title takes the room the trailing control leaves; beside a spacer it got half of it.
            Text(title.noopLocalized).font(NoopHTMLFont.sans(NoopType.subhead)).foregroundStyle(NoopHTMLColor.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
            trailing()
        }
        .frame(minHeight: 50)
        .contentShape(Rectangle())
    }
}

/// The sheet's pinned header, or nothing on the pushed page (its back header scrolls with it).
private struct NoopUpdatesChrome: ViewModifier {
    let pushed: Bool
    let close: () -> Void
    func body(content: Content) -> some View {
        if pushed {
            content.safeAreaPadding(.top, 46)
        } else {
            content.noopSheetHeader { NoopSheetHeader(title: "Updates", close: close) }
        }
    }
}
#endif
