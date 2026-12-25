#if os(iOS)
import AuraPackCrypto
import CryptoKit
import Foundation
import Observation
import ZIPFoundation

// MARK: - Downloads Aura fetches only when asked
//
// The exercise videos and the log reader model made the app 791 MB, too big for many phones to install or
// update. Both now come from public release assets on gdorgian/aura, pinned here by exact address, size and
// SHA-256: nothing leaves the phone but the download request, and a file is used only after its hash
// matches. They live in Application Support, out of iCloud backup, and can be deleted in Settings › Your
// data › Storage. `Tools/aura-release.sh` checks these pins against the files it uploads.
//
// Once asked for, a download finishes whatever happens: it runs in a background URLSession, so it goes on
// when the page closes, Aura is in the background, the phone is locked or iOS ends Aura. iOS waits out a
// dropped network itself; a failed transfer goes on from its resume data. When it ends with Aura closed,
// iOS wakes Aura (`AuraDownloadSession`), which checks the hash and puts the files in place there and then.
//
// Both packs are encrypted (`AuraPackCipher`) under plain names: the public files are noise without the key,
// which only Aura's release build carries (`AuraPackKey`, written at build time from the gitignored
// Config/secrets.pack-key). Each is opened on the phone once, after its hash matched.

enum AuraPack: String, CaseIterable, Identifiable, Sendable {
    case exerciseVideos, logReader

    var id: String { rawValue }

    var url: URL {
        switch self {
        case .exerciseVideos:
            URL(string: "https://github.com/gdorgian/aura/releases/download/data-2/aura-data-a.bin")!
        case .logReader:
            URL(string: "https://github.com/gdorgian/aura/releases/download/data-2/aura-data-b.bin")!
        }
    }

    var sha256: String {
        switch self {
        case .exerciseVideos: "4f1024e67d2b42aaef3e9888c360876d79f0a1c6babb029e7c1f0d94d1cd518a"
        case .logReader: "5f894119cbd65b22e24fb33042c3b01c02d72b63034bb38e57a89cce0f77eeca"
        }
    }

    var bytes: Int64 {
        switch self {
        case .exerciseVideos: 435_862_687
        case .logReader: 253_134_921
        }
    }

    var title: String {
        switch self {
        case .exerciseVideos: String(localized: "Exercise videos")
        case .logReader: String(localized: "Log reader")
        }
    }

    var detail: String {
        switch self {
        case .exerciseVideos: String(localized: "a video for every exercise in the guide")
        case .logReader: String(localized: "reads what you type in Add, on this phone")
        }
    }

    var symbol: String {
        switch self {
        case .exerciseVideos: "play.rectangle.fill"
        case .logReader: "text.viewfinder"
        }
    }

    /// Stamps that also mean installed: the first packs (plain files, to 12.2.5) put the same files in place,
    /// so phones that have them keep them.
    var stamps: Set<String> { [sha256, Self.firstStamps[self]!] }

    static let firstStamps: [AuraPack: String] = [
        .exerciseVideos: "5baf6e19012f1b5f3669f868f2830ab3d51a2d8784f27fea97e2fa194df7b3a5",
        .logReader: "efa9cea71c929584942c52576b66303149ee21f71c805591c41adbd16a6b44b4",
    ]

    var sizeText: String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }

    /// The pack's folder, which holds its files and the `ready` stamp.
    var folder: URL { AuraDownloads.root.appendingPathComponent(rawValue, isDirectory: true) }
}

/// One pack's state on this phone. Views that show progress read `fraction`; everything else reads `phase`,
/// so a running download redraws only the progress line. The transfer itself is `AuraDownloadSession`'s.
@MainActor
@Observable
final class AuraPackDownload {
    enum Phase: Equatable { case absent, downloading, installing, ready }

    let pack: AuraPack
    private(set) var phase: Phase = .absent
    private(set) var fraction = 0.0
    /// Why the last try stopped, shown until the next one.
    private(set) var problem: String?
    /// The wearer pressed Stop: a late progress report must not bring the bar back.
    @ObservationIgnored private var stopped = false

    init(pack: AuraPack) {
        self.pack = pack
        if AuraDownloads.isReady(pack) { phase = .ready }
    }

    func start() {
        guard phase == .absent else { return }
        if let needed = AuraDownloads.shortfall(pack) {
            problem = AuraDownloads.describe(AuraDownloads.Failure.space(needed: needed))
            return
        }
        problem = nil
        stopped = false
        fraction = 0
        phase = .downloading
        AuraDownloadSession.shared.begin(pack)
    }

    /// Stops the download; what came in is kept, and the next start goes on from there.
    func cancel() {
        guard phase == .downloading else { return }
        stopped = true
        phase = .absent
        fraction = 0
        AuraDownloadSession.shared.stop(pack)
    }

    /// Removes the pack. The folder is moved aside at once and emptied in the background.
    func delete() {
        guard phase == .ready else { return }
        phase = .absent
        AuraDownloads.shared.changed(pack)
        AuraDownloads.removeInstalled(pack)
    }

    // MARK: From the session

    /// A running transfer reported in, also one found again after a relaunch.
    func progressed(_ value: Double) {
        guard !stopped, phase == .absent || phase == .downloading else { return }
        phase = .downloading
        fraction = value
    }

    func installing() {
        guard phase != .ready else { return }
        phase = .installing
    }

    func finished(_ error: Error?) {
        if let error {
            guard phase != .ready else { return }
            phase = .absent
            fraction = 0
            problem = AuraDownloads.describe(error)
        } else {
            phase = .ready
            problem = nil
            AuraDownloads.shared.changed(pack)
        }
    }
}

@MainActor
@Observable
final class AuraDownloads {
    static let shared = AuraDownloads()

    let videos = AuraPackDownload(pack: .exerciseVideos)
    let logReader = AuraPackDownload(pack: .logReader)
    /// The video files on the phone, by name without `.mp4`, read once when the pack is ready.
    private(set) var hqNames: Set<String> = []
    private(set) var clipNames: Set<String> = []

    private init() {
        AuraDownloads.sweepLeftovers()
        if videos.phase == .ready { listVideos() }
        // A transfer still running from before (another page, or before iOS ended Aura) shows its progress.
        AuraDownloadSession.shared.reportRunning()
    }

    func download(_ pack: AuraPack) -> AuraPackDownload {
        switch pack {
        case .exerciseVideos: videos
        case .logReader: logReader
        }
    }

    fileprivate func changed(_ pack: AuraPack) {
        guard pack == .exerciseVideos else { return }
        listVideos()
    }

    /// The installed video for this file name in `hq` or `clip`, or nil.
    func video(_ name: String, hq: Bool) -> URL? {
        guard (hq ? hqNames : clipNames).contains(name) else { return nil }
        return AuraPack.exerciseVideos.folder.appendingPathComponent(hq ? "hq" : "clip", isDirectory: true)
            .appendingPathComponent(name + ".mp4")
    }

    /// The log reader model's file, once it is installed and checked.
    var logReaderFile: URL? {
        logReader.phase == .ready ? AuraPack.logReader.folder.appendingPathComponent("aura-log-reader.gguf") : nil
    }

    private func listVideos() {
        func names(_ sub: String) -> Set<String> {
            guard videos.phase == .ready else { return [] }
            let dir = AuraPack.exerciseVideos.folder.appendingPathComponent(sub, isDirectory: true)
            let files = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
            return Set(files.filter { $0.hasSuffix(".mp4") }.map { String($0.dropLast(4)) })
        }
        hqNames = names("hq")
        clipNames = names("clip")
    }

    // MARK: Files

    nonisolated static var root: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appendingPathComponent("AuraDownloads", isDirectory: true)
    }

    private nonisolated static func stamp(_ pack: AuraPack) -> URL {
        pack.folder.appendingPathComponent("ready")
    }

    /// Where a stopped or failed transfer keeps what it had, to go on from there.
    nonisolated static func resumeFile(_ pack: AuraPack) -> URL {
        root.appendingPathComponent(".resume-\(pack.rawValue)")
    }

    private nonisolated static func staged(_ pack: AuraPack) -> URL {
        root.appendingPathComponent(".download-\(pack.rawValue)")
    }

    /// Held while files are put in place and while leftovers are swept, so a sweep never takes a file an
    /// install (perhaps one iOS woke Aura for) is working on.
    private nonisolated static let filesLock = NSLock()

    /// Ready means installed whole: the stamp is written last and names the pinned hash (or an earlier one).
    nonisolated static func isReady(_ pack: AuraPack) -> Bool {
        (try? String(contentsOf: stamp(pack), encoding: .utf8)).map(pack.stamps.contains) ?? false
    }

    /// Whether a leftover in the downloads folder goes: resume data and installed packs stay; working files
    /// from a cut-short install, a half-deleted pack and a pack without the current stamp go.
    nonisolated static func isLeftover(_ name: String, ready: Set<String>) -> Bool {
        !(name.hasPrefix(".resume-") || ready.contains(name))
    }

    /// Listed and removed in the background, under the files lock.
    private nonisolated static func sweepLeftovers() {
        DispatchQueue.global(qos: .utility).async {
            filesLock.lock(); defer { filesLock.unlock() }
            let fm = FileManager.default
            guard let items = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return }
            let ready = Set(AuraPack.allCases.filter(isReady).map(\.rawValue))
            for item in items where isLeftover(item.lastPathComponent, ready: ready) {
                try? fm.removeItem(at: item)
            }
        }
    }

    nonisolated static func prepareRoot() throws {
        var dir = root
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try dir.setResourceValues(values)
    }

    fileprivate nonisolated static func removeInstalled(_ pack: AuraPack) {
        let fm = FileManager.default
        let trash = root.appendingPathComponent(".trash-\(UUID().uuidString)", isDirectory: true)
        guard (try? fm.moveItem(at: pack.folder, to: trash)) != nil else {
            try? fm.removeItem(at: pack.folder)
            return
        }
        Task.detached(priority: .utility) { try? FileManager.default.removeItem(at: trash) }
    }

    // MARK: Check and install

    enum Failure: Error {
        case space(needed: Int64), server(Int), mismatch, transfer
    }

    /// The bytes still missing for this pack: it is opened beside itself (and the video zip then unpacked beside
    /// itself), so it needs its size twice, and a margin on top for iOS. Nil when there is room.
    nonisolated static func shortfall(_ pack: AuraPack) -> Int64? {
        let needed = pack.bytes * 2 + 200_000_000
        let free = (try? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
            .volumeAvailableCapacityForImportantUsage ?? Int64.max
        return free >= needed ? nil : needed
    }

    nonisolated static func describe(_ error: Error) -> String {
        switch error {
        case Failure.space(let needed):
            String(localized: "Not enough free space. It needs \(ByteCountFormatter.string(fromByteCount: needed, countStyle: .file)).")
        case Failure.mismatch:
            String(localized: "The download was damaged. Try again.")
        case Failure.server(let status):
            String(localized: "GitHub answered \(status). Try again later.")
        default:
            String(localized: "The download stopped. Try again.")
        }
    }

    /// Moves a finished transfer's file in (it is gone once the session's callback returns), checks its size
    /// and hash, opens and unpacks it or moves it into the pack's folder, then writes the stamp.
    nonisolated static func install(_ pack: AuraPack, from location: URL) throws {
        filesLock.lock(); defer { filesLock.unlock() }
        let fm = FileManager.default
        try prepareRoot()
        let file = staged(pack)
        try? fm.removeItem(at: file)
        try fm.moveItem(at: location, to: file)
        defer { try? fm.removeItem(at: file) }
        let size = (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize.map(Int64.init) ?? -1
        guard size == pack.bytes, try sha256(of: file) == pack.sha256 else { throw Failure.mismatch }
        let incoming = root.appendingPathComponent(".incoming-\(pack.rawValue)", isDirectory: true)
        try? fm.removeItem(at: incoming)
        try fm.createDirectory(at: incoming, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: incoming) }
        // Opened first; the pack goes before the video zip is unpacked, so the peak stays at twice its size.
        let opened = root.appendingPathComponent(".open-\(pack.rawValue)")
        defer { try? fm.removeItem(at: opened) }
        guard let key = packKey, (try? AuraPackCipher.decrypt(file, to: opened, key: key)) != nil else { throw Failure.mismatch }
        try fm.removeItem(at: file)
        switch pack {
        case .exerciseVideos:
            try fm.unzipItem(at: opened, to: incoming)
        case .logReader:
            try fm.moveItem(at: opened, to: incoming.appendingPathComponent("aura-log-reader.gguf"))
        }
        try? fm.removeItem(at: pack.folder)
        try fm.moveItem(at: incoming, to: pack.folder)
        try pack.sha256.write(to: stamp(pack), atomically: true, encoding: .utf8)
    }

    /// The packs' key, put back together from the two masked halves the build writes. Nil in a build without
    /// Config/secrets.pack-key, which then cannot open the packs.
    private nonisolated static var packKey: SymmetricKey? {
        let (masked, mask) = AuraPackKey.parts
        guard masked.count == 32, mask.count == 32 else { return nil }
        return SymmetricKey(data: zip(masked, mask).map { $0 ^ $1 })
    }

    /// SHA-256 of a file read in 1 MB pieces, so a 400 MB file never sits in memory.
    nonisolated static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - The transfer

/// What to do when a transfer ends with an error, kept apart so it can be tested without a network.
enum AuraDownloadRetry: Equatable {
    /// Go on from the resume data.
    case resume
    /// Start again from the pinned address (a fresh GitHub link; resume data holds one that expires).
    case restart
    /// Tell the wearer; keep any resume data for their next try.
    case give
    /// The wearer stopped it: keep the resume data, say nothing.
    case quiet

    static let resumeLimit = 3
    static let restartLimit = 2

    static func next(stoppedByWearer: Bool, hasResumeData: Bool, resumes: Int, restarts: Int) -> AuraDownloadRetry {
        if stoppedByWearer { return .quiet }
        if hasResumeData, resumes < resumeLimit { return .resume }
        if restarts < restartLimit { return .restart }
        return .give
    }
}

/// The one background session for both packs, as `NoopUpdateDownloads` does for app updates. Each task
/// names its pack in `taskDescription`. iOS keeps the transfer going with Aura closed and relaunches Aura in
/// the background when it ends (`handleEventsForBackgroundURLSession`, which calls `attach`); the finished
/// file is checked and put in place inside the callback, before iOS is told the events are handled.
final class AuraDownloadSession: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    static let shared = AuraDownloadSession()
    static let identifier = (Bundle.main.bundleIdentifier ?? "com.noopapp.noop") + ".packs"

    /// iOS's handler for a wake with finished tasks. Called once the session has reported them.
    private var finishEvents: (() -> Void)?

    private let lock = NSLock()
    private var madeSession: URLSession?
    /// Packs the wearer stopped, so their cancellation is not retried or reported.
    private var stopping: Set<AuraPack> = []
    private var resumes: [AuraPack: Int] = [:]
    private var restarts: [AuraPack: Int] = [:]
    private var lastPercent: [AuraPack: Int] = [:]

    /// Made once, under a lock and never on the main thread at launch: making a background session waits on
    /// iOS's download service (the 0x8BADF00D that `NoopUpdateDownloads` documents).
    private var session: URLSession {
        lock.lock(); defer { lock.unlock() }
        if let madeSession { return madeSession }
        let config = URLSessionConfiguration.background(withIdentifier: Self.identifier)
        config.isDiscretionary = false
        config.sessionSendsLaunchEvents = true
        // The wearer saw the size when they asked, so cellular is fine.
        config.allowsCellularAccess = true
        config.allowsExpensiveNetworkAccess = true
        config.allowsConstrainedNetworkAccess = true
        let made = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        madeSession = made
        return made
    }

    /// At launch and on a background wake: makes the session, so tasks still running report here.
    func attach(finishEvents: (() -> Void)? = nil) {
        if let finishEvents { lock.lock(); self.finishEvents = finishEvents; lock.unlock() }
        DispatchQueue.global(qos: .utility).async { _ = self.session }
    }

    private func pack(of task: URLSessionTask) -> AuraPack? {
        task.taskDescription.flatMap(AuraPack.init(rawValue:))
    }

    private func onMain(_ pack: AuraPack, _ change: @escaping @MainActor @Sendable (AuraPackDownload) -> Void) {
        Task { @MainActor in change(AuraDownloads.shared.download(pack)) }
    }

    /// Starts the pack, or goes on with the task already running for it. Resume data from a stop or a
    /// failure is used first.
    func begin(_ pack: AuraPack) {
        lock.lock(); stopping.remove(pack); resumes[pack] = nil; restarts[pack] = nil; lastPercent[pack] = nil; lock.unlock()
        DispatchQueue.global(qos: .userInitiated).async {
            let session = self.session
            session.getAllTasks { tasks in
                if let running = tasks.first(where: { self.pack(of: $0) == pack && $0.state != .completed && $0.state != .canceling }) {
                    running.resume()
                    return
                }
                // Stopped before the task was made.
                self.lock.lock(); let stopped = self.stopping.remove(pack) != nil; self.lock.unlock()
                guard !stopped else { return }
                try? AuraDownloads.prepareRoot()
                let saved = AuraDownloads.resumeFile(pack)
                let data = try? Data(contentsOf: saved)
                try? FileManager.default.removeItem(at: saved)
                let task = data.map { session.downloadTask(withResumeData: $0) } ?? session.downloadTask(with: pack.url)
                task.taskDescription = pack.rawValue
                task.resume()
            }
        }
    }

    /// Stops the pack's task, keeping what came in.
    func stop(_ pack: AuraPack) {
        lock.lock(); stopping.insert(pack); lock.unlock()
        session.getAllTasks { tasks in
            for task in tasks where self.pack(of: task) == pack {
                guard let download = task as? URLSessionDownloadTask else { task.cancel(); continue }
                download.cancel { data in Self.keep(data, for: pack) }
            }
        }
    }

    /// Tells the pages about transfers that were running before they looked.
    func reportRunning() {
        DispatchQueue.global(qos: .utility).async {
            self.session.getAllTasks { tasks in
                for task in tasks where task.state == .running || task.state == .suspended {
                    guard let pack = self.pack(of: task) else { continue }
                    let value = min(1, Double(task.countOfBytesReceived) / Double(pack.bytes))
                    self.onMain(pack) { $0.progressed(value) }
                }
            }
        }
    }

    private static func keep(_ data: Data?, for pack: AuraPack) {
        guard let data else { return }
        try? AuraDownloads.prepareRoot()
        try? data.write(to: AuraDownloads.resumeFile(pack), options: .atomic)
    }

    // MARK: URLSessionDownloadDelegate

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard let pack = pack(of: downloadTask) else { return }
        // Whole percents, so the page redraws at most a hundred times.
        let percent = Int(min(100, max(0, totalBytesWritten * 100 / max(1, pack.bytes))))
        lock.lock()
        let changed = lastPercent[pack] != percent
        lastPercent[pack] = percent
        lock.unlock()
        guard changed else { return }
        onMain(pack) { $0.progressed(Double(percent) / 100) }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let pack = pack(of: downloadTask) else { return }
        // A transfer iOS resumed ends with 206, so any 2xx is the whole file.
        let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            // An expired link answers 403 (or 404): fetch a fresh one rather than give up.
            if retry(pack, decision: .next(stoppedByWearer: false, hasResumeData: false, resumes: 0, restarts: restartCount(pack)),
                     resumeData: nil) { return }
            onMain(pack) { $0.finished(AuraDownloads.Failure.server(status)) }
            return
        }
        try? FileManager.default.removeItem(at: AuraDownloads.resumeFile(pack))
        onMain(pack) { $0.installing() }
        // The file is checked and unpacked here, before this returns: the temporary file goes away after, and
        // on a background wake iOS keeps Aura running until the session's events are handled.
        // Time to finish if Aura goes to the background meanwhile: iOS keeps Aura running while the
        // activity's block waits for the install.
        let installed = DispatchSemaphore(value: 0)
        ProcessInfo.processInfo.performExpiringActivity(withReason: "Aura download install") { expired in
            if !expired { installed.wait() }
        }
        let result: Error?
        do { try AuraDownloads.install(pack, from: location); result = nil } catch { result = error }
        installed.signal()
        lock.lock(); resumes[pack] = nil; restarts[pack] = nil; lock.unlock()
        onMain(pack) { $0.finished(result) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error = error as NSError?, let pack = pack(of: task) else { return }
        let data = error.userInfo[NSURLSessionDownloadTaskResumeData] as? Data
        lock.lock()
        let stopped = stopping.remove(pack) != nil
        // Only the wearer's Stop is quiet: a transfer iOS cancelled (Aura swiped away) goes on from its data.
        let decision = AuraDownloadRetry.next(stoppedByWearer: stopped,
                                              hasResumeData: data != nil, resumes: resumes[pack, default: 0],
                                              restarts: restarts[pack, default: 0])
        lock.unlock()
        if retry(pack, decision: decision, resumeData: data) { return }
        Self.keep(data, for: pack)
        if decision == .give { onMain(pack) { $0.finished(AuraDownloads.Failure.transfer) } }
    }

    private func restartCount(_ pack: AuraPack) -> Int {
        lock.lock(); defer { lock.unlock() }
        return restarts[pack, default: 0]
    }

    /// Starts the next try the decision asks for. True when it did.
    private func retry(_ pack: AuraPack, decision: AuraDownloadRetry, resumeData: Data?) -> Bool {
        let task: URLSessionDownloadTask
        lock.lock()
        switch decision {
        case .resume:
            guard let resumeData else { lock.unlock(); return false }
            resumes[pack, default: 0] += 1
            lock.unlock()
            task = session.downloadTask(withResumeData: resumeData)
        case .restart:
            restarts[pack, default: 0] += 1
            lock.unlock()
            task = session.downloadTask(with: pack.url)
        case .give, .quiet:
            lock.unlock()
            return false
        }
        task.taskDescription = pack.rawValue
        task.resume()
        return true
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        lock.lock()
        let done = finishEvents
        finishEvents = nil
        lock.unlock()
        if let done { DispatchQueue.main.async(execute: done) }
    }
}
#endif
