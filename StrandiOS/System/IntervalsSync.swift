#if os(iOS)
import Foundation
import Observation
import Security
import WhoopStore

/// Intervals.icu: the wearer pastes their own API key (intervals.icu → Settings → Developer Settings), and
/// sessions go there as FIT files with the strap's heart rate, the route, power and cadence. One key, no
/// sign-in page and no registered application, so nothing about Noop Aura is registered anywhere. The key
/// stays in this phone's Keychain and is sent only to intervals.icu.
///
/// Uploads go to `athlete/0`, which Intervals.icu reads as "the owner of this key". It hashes each file and
/// refuses one it already has, so a resend never makes a second copy; the session's natural key is still
/// remembered so it is not offered again. Like Strava, only sessions recorded here are sent automatically,
/// and only those ending after the moment of connecting.
@MainActor
@Observable
final class IntervalsSync {
    static let shared = IntervalsSync()

    enum Phase: Equatable {
        case idle
        case working(String)
        case done(String)
        case failed(String)
    }

    private(set) var phase: Phase = .idle
    private(set) var account: String?
    private(set) var lastSync: Date?
    private(set) var sentCount = 0
    var sendSessions: Bool { didSet { d.set(sendSessions, forKey: K.send) } }

    var isConnected: Bool { Keychain.read() != nil }
    var isBusy: Bool { if case .working = phase { return true } else { return false } }

    static let athlete = URL(string: "https://intervals.icu/api/v1/athlete/0")!

    private let d = UserDefaults.standard
    /// The last sync time, written every sync and shown by no `@AppStorage` view: kept in the quiet store.
    private let stamps = UserDefaults.bookkeeping(moving: [K.lastSync])
    private enum K {
        static let account = "intervals.account"
        static let lastSync = "intervals.lastSync"
        static let send = "intervals.sendSessions"
        /// Automatic sends count only sessions that end after this moment.
        static let since = "intervals.sendSince"
        /// Session natural key ("<startTs>|<sport>") → Intervals.icu activity id.
        static let sent = "intervals.sent"
    }

    private enum Failure: Error {
        case badKey
        case rejected(String)
    }

    private init() {
        sendSessions = d.object(forKey: K.send) as? Bool ?? true
        account = d.string(forKey: K.account)
        lastSync = stamps.object(forKey: K.lastSync) as? Date
        sentCount = sentMap.count
    }

    private var sentMap: [String: String] {
        get {
            access(keyPath: \.sentMap)
            return d.dictionary(forKey: K.sent) as? [String: String] ?? [:]
        }
        set {
            withMutation(keyPath: \.sentMap) { d.set(newValue, forKey: K.sent) }
            sentCount = newValue.count
        }
    }

    private static func key(startTs: Int, sport: String) -> String { "\(startTs)|\(sport)" }

    func activityId(startTs: Int, sport: String) -> String? { sentMap[Self.key(startTs: startTs, sport: sport)] }

    /// Drop a finished or failed line, so a reopened screen does not show the last attempt's result.
    func clearStatus() {
        if !isBusy { phase = .idle }
    }

    // MARK: - Key

    /// Check the key against the athlete it belongs to, then keep it. False when Intervals.icu refuses it.
    func connect(key: String) async -> Bool {
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, !isBusy else { return false }
        phase = .working("Checking the key")
        do {
            let data = try await request(URLRequest(url: Self.athlete), key: key)
            let name = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["name"] as? String
            guard Keychain.save(key) else { throw Failure.rejected("The key could not be saved on this phone") }
            account = name
            d.set(name, forKey: K.account)
            d.set(Int(Date().timeIntervalSince1970), forKey: K.since)
            phase = .done("Connected")
            return true
        } catch {
            phase = .failed(Self.message(for: error))
            return false
        }
    }

    /// Forget the key and what was sent. Nothing on Intervals.icu changes.
    func disconnect() {
        Keychain.clear()
        withMutation(keyPath: \.sentMap) {
            for k in [K.account, K.since, K.sent] { d.removeObject(forKey: k) }
            stamps.removeObject(forKey: K.lastSync)
        }
        account = nil
        lastSync = nil
        sentCount = 0
        phase = .idle
    }

    // MARK: - Sessions out

    func syncIfDue(repo: Repository, gap: TimeInterval = 15 * 60) async {
        guard isConnected, sendSessions, !isBusy else { return }
        if let lastSync, Date().timeIntervalSince(lastSync) < gap { return }
        await sync(repo: repo, quiet: true)
    }

    func sync(repo: Repository, quiet: Bool = false) async {
        guard isConnected, !isBusy, let store = await repo.storeHandle() else { return }
        let started = Date()
        if !quiet { phase = .working("Checking for new sessions") }
        do {
            var sent = 0
            for row in try await pending(store: store, repo: repo) {
                if !quiet { phase = .working("Sending \(WorkoutSource.displaySport(row.sport))") }
                if try await send(row, repo: repo) != nil { sent += 1 }
            }
            lastSync = started
            stamps.set(started, forKey: K.lastSync)
            phase = .done(sent == 0 ? "Up to date" : sent == 1 ? "1 session sent" : "\(sent) sessions sent")
        } catch {
            phase = .failed(Self.message(for: error))
        }
    }

    private func pending(store: WhoopStore, repo: Repository) async throws -> [WorkoutRow] {
        guard sendSessions else { return [] }
        let now = Int(Date().timeIntervalSince1970)
        let since = d.object(forKey: K.since) as? Int ?? now
        let rows = try await store.workouts(deviceId: repo.deviceId, from: since, to: now, limit: 200)
        let done = sentMap
        return rows.filter {
            $0.source == "manual" && !$0.sport.isEmpty && $0.endTs >= since && $0.endTs <= now - 60
                && done[Self.key(startTs: $0.startTs, sport: $0.sport)] == nil
        }
    }

    /// Send one session now, for the session sheet. Returns the Intervals.icu activity id.
    @discardableResult
    func sendOne(_ row: WorkoutRow, repo: Repository) async -> String? {
        guard isConnected, !isBusy else { return nil }
        phase = .working("Sending to Intervals.icu")
        do {
            let id = try await send(row, repo: repo)
            phase = id == nil ? .failed("Not enough heart rate or route to send this session.") : .done("Sent to Intervals.icu")
            return id
        } catch {
            phase = .failed(Self.message(for: error))
            return nil
        }
    }

    /// Upload one session as FIT. Nil when it carries neither heart rate nor a route.
    private func send(_ row: WorkoutRow, repo: Repository) async throws -> String? {
        let natural = Self.key(startTs: row.startTs, sport: row.sport)
        if let existing = sentMap[natural] { return existing }
        guard let key = Keychain.read() else { throw Failure.badKey }
        guard let file = await SessionExport.file(row, format: .fit, repo: repo) else { return nil }

        let boundary = "noopaura-\(UUID().uuidString)"
        var body = Data()
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"aura-\(row.startTs).fit\"\r\nContent-Type: application/octet-stream\r\n\r\n".utf8))
        body.append(file)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        var req = URLRequest(url: Self.athlete.appendingPathComponent("activities"))
        req.httpMethod = "POST"
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        req.httpBody = body
        let data = try await request(req, key: key)

        // An array of { icu_athlete_id, id }, one per activity the file made; empty for a file it already has.
        let made = (try? JSONSerialization.jsonObject(with: data) as? [[String: Any]]) ?? []
        let id = made.first.flatMap { ($0["id"] as? String) ?? ($0["id"] as? Int).map(String.init) } ?? ""
        var map = sentMap
        map[natural] = id
        sentMap = map
        return id
    }

    // MARK: - HTTP

    private func request(_ req: URLRequest, key: String) async throws -> Data {
        var req = req
        req.timeoutInterval = 30
        let auth = Data("API_KEY:\(key)".utf8).base64EncodedString()
        req.setValue("Basic \(auth)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await URLSession.shared.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 || status == 403 { throw Failure.badKey }
        guard (200..<300).contains(status) else { throw Failure.rejected("Intervals.icu answered \(status)") }
        return data
    }

    private static func message(for error: Error) -> String {
        switch error {
        case Failure.badKey: return "Intervals.icu did not accept the key. Copy it again from Developer Settings."
        case Failure.rejected(let line): return line
        default: return "Intervals.icu could not be reached. Check the connection and try again."
        }
    }

    // MARK: - Keychain

    private enum Keychain {
        static let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "com.noopapp.noop") + ".intervals",
            kSecAttrAccount as String: "api-key",
        ]
        static func read() -> String? {
            var q = query
            q[kSecReturnData as String] = true
            q[kSecMatchLimit as String] = kSecMatchLimitOne
            var result: CFTypeRef?
            guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess,
                  let data = result as? Data else { return nil }
            return String(data: data, encoding: .utf8)
        }
        static func save(_ key: String) -> Bool {
            SecItemDelete(query as CFDictionary)
            var attributes = query
            attributes[kSecValueData as String] = Data(key.utf8)
            attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            return SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess
        }
        static func clear() { SecItemDelete(query as CFDictionary) }
    }
}
#endif
