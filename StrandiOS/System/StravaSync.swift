#if os(iOS)
import Foundation
import Observation
import os
import Security
import AuthenticationServices
import UIKit
import StrandImport
import WhoopStore

/// Strava, kept in step with Noop Aura through the wearer's own Strava API application.
///
/// The wearer makes an API application at strava.com/settings/api (its callback domain set to
/// `localhost`) and pastes its Client ID and Secret here. Noop Aura signs in with Strava's own consent page,
/// keeps the tokens in this phone's Keychain and refreshes them itself. No server sits in between: the
/// repository is public, so a shared application secret could not be shipped, and a wearer's own
/// application is what Strava allows without review (one athlete: its owner).
///
/// Out: each session logged here (source `manual`, with a sport) after the moment Strava was connected is
/// uploaded once as a TCX file carrying the strap's second-by-second heart rate and the route when one was
/// recorded, then given its Strava sport type. Each upload carries an external id, so Strava refuses a
/// second copy, and the session's natural key is remembered so it is never offered again.
///
/// In: Strava activities arrive as read-only sessions (source and namespace `strava`), with Strava's own name,
/// distance, calories and heart-rate summary, and their GPS stream stored as a timed route, so the session
/// screen draws the map and kilometre splits. Heart-rate samples are not copied: the strap's own trace for
/// the window is what the session screen charts, and a second HR source would compete with it for the day.
/// The first sync reads the last `firstWindowDays`; every later one re-reads the last week, so a rename,
/// sport change or deletion on Strava follows. An activity Noop Aura sent never comes back as a copy.
@MainActor
@Observable
final class StravaSync: NSObject, ASWebAuthenticationPresentationContextProviding {
    static let shared = StravaSync()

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
    private(set) var receivedCount = 0
    var sendSessions: Bool { didSet { d.set(sendSessions, forKey: K.send) } }

    var isConnected: Bool { Keychain.read(Tokens.self, account: Keychain.tokens) != nil }
    var isBusy: Bool { if case .working = phase { return true } else { return false } }

    /// The redirect Strava sends the consent result to. Its host must equal the application's callback
    /// domain, which is why the wearer is asked to set that to `localhost`.
    static let redirectURI = "noopaura://localhost/strava"
    static let callbackScheme = "noopaura"
    static let scopes = "read,activity:read_all,activity:write"

    private let d = UserDefaults.standard
    /// The last sync time, written every sync and shown by no `@AppStorage` view: kept in the quiet store.
    private let stamps = UserDefaults.bookkeeping(moving: [K.lastSync])
    private enum K {
        static let account = "strava.account"
        static let lastSync = "strava.lastSync"
        static let send = "strava.sendSessions"
        /// Uploads count only sessions that end after this moment, so connecting never floods Strava.
        static let since = "strava.sendSince"
        /// Session natural key ("<startTs>|<sport>") → Strava activity id.
        static let sent = "strava.sent"
        /// Strava activity id (as a string) → "<startTs>|<sport>" of the session it arrived as.
        static let received = "strava.received"
    }

    /// The namespace and `source` of sessions that came from Strava.
    static let sourceId = WorkoutSource.stravaSource
    /// How far back the first sync reads. Each activity costs two requests of Strava's 100 per 15 minutes.
    static let firstWindowDays = 30
    /// Every later sync re-reads this window, so edits and deletions on Strava follow.
    static let refreshWindowDays = 7

    struct App: Codable, Equatable { var clientId: String; var clientSecret: String }
    struct Tokens: Codable, Equatable { var access: String; var refresh: String; var expiresAt: Int }

    @ObservationIgnored private var anchor: ASPresentationAnchor?

    private override init() {
        sendSessions = d.object(forKey: K.send) as? Bool ?? true
        account = d.string(forKey: K.account)
        lastSync = stamps.object(forKey: K.lastSync) as? Date
        super.init()
        sentCount = sentMap.count
        receivedCount = receivedMap.count
    }

    var receivedMap: [String: String] {
        get {
            access(keyPath: \.receivedMap)
            return (d.dictionary(forKey: K.received) as? [String: String]) ?? [:]
        }
        set { withMutation(keyPath: \.receivedMap) { d.set(newValue, forKey: K.received) }; receivedCount = newValue.count }
    }

    /// The Strava activity a session that came from Strava belongs to.
    func receivedActivityId(startTs: Int, sport: String) -> Int? {
        let key = Self.key(startTs: startTs, sport: sport)
        return receivedMap.first { $0.value == key }.flatMap { Int($0.key) }
    }

    var sentMap: [String: Int] {
        get {
            access(keyPath: \.sentMap)
            return (d.dictionary(forKey: K.sent) as? [String: Int]) ?? [:]
        }
        set { withMutation(keyPath: \.sentMap) { d.set(newValue, forKey: K.sent) }; sentCount = newValue.count }
    }

    /// The Strava activity a session was sent as, for "View in Strava".
    func activityId(startTs: Int, sport: String) -> Int? {
        sentMap[Self.key(startTs: startTs, sport: sport)]
    }

    static func key(startTs: Int, sport: String) -> String { "\(startTs)|\(sport)" }

    // MARK: - Connect

    /// Keep the application's credentials, run Strava's consent page, exchange the code for tokens.
    func connect(clientId: String, clientSecret: String, repo: Repository) async -> Bool {
        let app = App(clientId: clientId.trimmingCharacters(in: .whitespacesAndNewlines),
                      clientSecret: clientSecret.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !app.clientId.isEmpty, !app.clientSecret.isEmpty else { return false }
        phase = .working("Opening Strava")
        do {
            let code = try await authorize(app)
            phase = .working("Signing in")
            let response = try await tokenRequest(app, fields: ["code": code, "grant_type": "authorization_code"])
            guard Keychain.save(app, account: Keychain.app), Keychain.save(response.tokens, account: Keychain.tokens) else {
                phase = .failed("The sign-in could not be stored on this phone.")
                return false
            }
            account = response.athlete ?? "your Strava account"
            d.set(account, forKey: K.account)
            if d.object(forKey: K.since) == nil { d.set(Int(Date().timeIntervalSince1970), forKey: K.since) }
            // Leave the working phase first, or `sync` sees a sync already running and returns at once.
            phase = .idle
            await sync(repo: repo)
            return true
        } catch Failure.cancelled {
            phase = .idle
            return false
        } catch {
            phase = .failed(Self.message(for: error))
            return false
        }
    }

    /// Forget the sign-in and the application. Nothing on Strava changes. Sessions that came from Strava
    /// stay unless `removeReceived`.
    func disconnect(removeReceived: Bool, repo: Repository) async {
        Keychain.clear(account: Keychain.tokens)
        Keychain.clear(account: Keychain.app)
        if removeReceived, let store = await repo.storeHandle() {
            for key in receivedMap.values { await removeSession(key, store: store) }
            await repo.refresh()
        }
        withMutation(keyPath: \.sentMap) {
            withMutation(keyPath: \.receivedMap) {
                for key in [K.account, K.since, K.sent, K.received] { d.removeObject(forKey: key) }
                stamps.removeObject(forKey: K.lastSync)
            }
        }
        account = nil
        lastSync = nil
        sentCount = 0
        receivedCount = 0
        phase = .idle
    }

    private func authorize(_ app: App) async throws -> String {
        var comps = URLComponents(string: "https://www.strava.com/oauth/mobile/authorize")!
        let state = UUID().uuidString
        comps.queryItems = [
            .init(name: "client_id", value: app.clientId),
            .init(name: "redirect_uri", value: Self.redirectURI),
            .init(name: "response_type", value: "code"),
            .init(name: "approval_prompt", value: "auto"),
            .init(name: "scope", value: Self.scopes),
            .init(name: "state", value: state),
        ]
        guard let url = comps.url else { throw Failure.rejected("bad client id") }
        anchor = Self.keyWindow()
        let callback: URL = try await withCheckedThrowingContinuation { cont in
            // A session that fails to start can still call its handler; a second resume is a crash.
            let answered = OSAllocatedUnfairLock(initialState: false)
            @Sendable func once(_ result: Result<URL, Error>) {
                if !answered.withLock({ was in defer { was = true }; return was }) { cont.resume(with: result) }
            }
            let session = ASWebAuthenticationSession(url: url, callbackURLScheme: Self.callbackScheme) { url, error in
                if let url { once(.success(url)) }
                else if (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin { once(.failure(Failure.cancelled)) }
                else { once(.failure(Failure.rejected(error?.localizedDescription ?? "no answer"))) }
            }
            session.presentationContextProvider = self
            if !session.start() { once(.failure(Failure.rejected("the sign-in page did not open"))) }
        }
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let q = Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
        guard q["state"] == state else { throw Failure.rejected("state mismatch") }
        if q["error"] == "access_denied" { throw Failure.cancelled }
        guard let code = q["code"], !code.isEmpty else { throw Failure.rejected(q["error"] ?? "no code") }
        let granted = Set((q["scope"] ?? "").split(separator: ",").map(String.init))
        guard granted.contains("activity:write"), granted.contains("activity:read_all") else { throw Failure.scope }
        return code
    }

    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated { anchor ?? ASPresentationAnchor() }
    }

    private static func keyWindow() -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        return scene?.keyWindow ?? scene?.windows.first ?? ASPresentationAnchor()
    }

    // MARK: - Tokens

    private struct TokenResponse { var tokens: Tokens; var athlete: String? }

    private func tokenRequest(_ app: App, fields: [String: String]) async throws -> TokenResponse {
        var request = URLRequest(url: URL(string: "https://www.strava.com/oauth/token")!, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Self.form(fields.merging(["client_id": app.clientId, "client_secret": app.clientSecret]) { a, _ in a })
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw Failure.status(status) }
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let access = obj["access_token"] as? String, let refresh = obj["refresh_token"] as? String,
              let expires = obj["expires_at"] as? Int else { throw Failure.rejected("no tokens in the answer") }
        let athlete = (obj["athlete"] as? [String: Any]).map {
            [$0["firstname"] as? String, $0["lastname"] as? String].compactMap { $0 }.joined(separator: " ")
        }
        return TokenResponse(tokens: Tokens(access: access, refresh: refresh, expiresAt: expires),
                             athlete: athlete?.isEmpty == false ? athlete : nil)
    }

    /// A token good for at least another minute, refreshed when it is not.
    private func accessToken() async throws -> String {
        guard let tokens = Keychain.read(Tokens.self, account: Keychain.tokens),
              let app = Keychain.read(App.self, account: Keychain.app) else { throw Failure.notConnected }
        if tokens.expiresAt > Int(Date().timeIntervalSince1970) + 60 { return tokens.access }
        let refreshed = try await tokenRequest(app, fields: ["refresh_token": tokens.refresh, "grant_type": "refresh_token"])
        _ = Keychain.save(refreshed.tokens, account: Keychain.tokens)
        return refreshed.tokens.access
    }

    // MARK: - Sync

    /// Sync when the last one is more than `gap` old. Called on every foreground.
    func syncIfDue(repo: Repository, gap: TimeInterval = 15 * 60) async {
        guard isConnected, !isBusy else { return }
        if let lastSync, Date().timeIntervalSince(lastSync) < gap { return }
        await sync(repo: repo, quiet: true)
    }

    func sync(repo: Repository, quiet: Bool = false) async {
        guard isConnected, !isBusy, let store = await repo.storeHandle() else { return }
        let started = Date()
        if !quiet { phase = .working("Checking for new sessions") }
        do {
            var sent = 0
            if sendSessions { sent = try await sendNew(store: store, repo: repo, quiet: quiet) }
            let (added, removed) = try await receive(store: store, repo: repo, quiet: quiet)
            lastSync = started
            stamps.set(started, forKey: K.lastSync)
            if added + removed > 0 {
                NoopFitnessModel.markChanged()
                await repo.refresh()
            }
            var parts: [String] = []
            if added > 0 { parts.append(added == 1 ? "1 activity in" : "\(added) activities in") }
            if removed > 0 { parts.append("\(removed) removed") }
            if sent > 0 { parts.append(sent == 1 ? "1 session sent" : "\(sent) sessions sent") }
            phase = .done(parts.isEmpty ? "Up to date" : parts.joined(separator: " · "))
        } catch {
            phase = .failed(Self.message(for: error))
        }
    }

    // MARK: - Sessions out

    /// The sessions eligible to send: logged here, with a sport, finished, and not sent before.
    private func pending(store: WhoopStore, repo: Repository) async throws -> [WorkoutRow] {
        let now = Int(Date().timeIntervalSince1970)
        let since = d.object(forKey: K.since) as? Int ?? now
        let rows = try await store.workouts(deviceId: repo.deviceId, from: since, to: now, limit: 200)
        let done = sentMap
        return rows.filter {
            $0.source == "manual" && !$0.sport.isEmpty && $0.endTs >= since && $0.endTs <= now - 60
                && done[Self.key(startTs: $0.startTs, sport: $0.sport)] == nil
        }
    }

    private func sendNew(store: WhoopStore, repo: Repository, quiet: Bool) async throws -> Int {
        var count = 0
        for row in try await pending(store: store, repo: repo) {
            if !quiet { phase = .working("Sending \(WorkoutSource.displaySport(row.sport))") }
            if try await send(row, repo: repo) != nil { count += 1 }
        }
        return count
    }

    /// Send one session now, for the session sheet's "Send to Strava". Returns the Strava activity id.
    @discardableResult
    func sendOne(_ row: WorkoutRow, repo: Repository) async -> Int? {
        guard isConnected, !isBusy else { return nil }
        phase = .working("Sending to Strava")
        do {
            let id = try await send(row, repo: repo)
            phase = id == nil ? .failed("Not enough heart rate or route to send this session.") : .done("Sent to Strava")
            return id
        } catch {
            phase = .failed(Self.message(for: error))
            return nil
        }
    }

    /// Upload one session. Nil when it carries neither heart rate nor a route (Strava would show nothing).
    private func send(_ row: WorkoutRow, repo: Repository) async throws -> Int? {
        let key = Self.key(startTs: row.startTs, sport: row.sport)
        if let existing = sentMap[key] { return existing }
        // A multisport workout goes as a FIT with one session per leg, which Strava splits into one
        // activity per leg; everything else as TCX.
        let multisport = !WorkoutLegStore.load(startTs: row.startTs, sport: row.sport).isEmpty
        let format: SessionExport.Format = multisport ? .fit : .tcx
        guard let file = await SessionExport.file(row, format: format, repo: repo) else { return nil }
        let type = StravaSport.type(for: row.sport)
        let token = try await accessToken()
        let name = StravaSport.title(for: row.sport, startTs: row.startTs)
        let uploadId = try await upload(file, format: format, name: name,
                                        externalId: "noopaura-\(row.startTs)-\(type)", token: token)
        let activity = try await waitForActivity(uploadId: uploadId, token: token)
        // The file's sport is coarse; give the activity its real type. A refusal leaves Strava's guess.
        // A multisport file already names each leg's sport.
        if !multisport {
            _ = try? await call("PUT", "/activities/\(activity)", token: token, form: ["sport_type": type])
        }
        var map = sentMap
        map[key] = activity
        sentMap = map
        return activity
    }

    private func upload(_ file: Data, format: SessionExport.Format, name: String, externalId: String,
                        token: String) async throws -> Int {
        let boundary = "noopaura-\(UUID().uuidString)"
        var body = Data()
        func field(_ name: String, _ value: String) {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8))
        }
        field("data_type", format.rawValue)
        field("name", name)
        field("description", "Heart rate from the strap, recorded with Aura.")
        field("external_id", externalId)
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(externalId).\(format.rawValue)\"\r\nContent-Type: \(format == .tcx ? "application/xml" : "application/octet-stream")\r\n\r\n".utf8))
        body.append(file)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        let data = try await call("POST", "/uploads", token: token, body: body,
                                  contentType: "multipart/form-data; boundary=\(boundary)")
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let id = (obj["id"] as? Int) ?? (obj["id_str"] as? String).flatMap(Int.init) else {
            throw Failure.rejected("Strava did not accept the file")
        }
        return id
    }

    /// Strava processes an upload asynchronously; poll until it names the activity. A duplicate (same file
    /// or external id already on Strava) counts as done and returns the activity it duplicates.
    private func waitForActivity(uploadId: Int, token: String) async throws -> Int {
        for _ in 0..<20 {
            try await Task.sleep(nanoseconds: 1_500_000_000)
            let data = try await call("GET", "/uploads/\(uploadId)", token: token)
            guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            if let activity = obj["activity_id"] as? Int { return activity }
            if let error = obj["error"] as? String, !error.isEmpty {
                if let dup = Self.duplicateActivity(in: error) { return dup }
                throw Failure.rejected(error)
            }
        }
        throw Failure.rejected("Strava is still processing the session. It will be checked again at the next sync.")
    }

    /// "… duplicate of <a href='/activities/123'>…" → 123.
    static func duplicateActivity(in error: String) -> Int? {
        guard error.localizedCaseInsensitiveContains("duplicate"),
              let range = error.range(of: #"activities/(\d+)"#, options: .regularExpression) else { return nil }
        return Int(error[range].split(separator: "/").last ?? "")
    }

    // MARK: - Activities in

    /// Read Strava's activities in the window and store each as a session. Returns (added or changed, removed).
    private func receive(store: WhoopStore, repo: Repository, quiet: Bool) async throws -> (Int, Int) {
        let token = try await accessToken()
        let now = Int(Date().timeIntervalSince1970)
        let days = lastSync == nil ? Self.firstWindowDays : Self.refreshWindowDays
        let after = now - days * 86_400
        var listed: [[String: Any]] = []
        var page = 1
        repeat {
            if !quiet { phase = .working(page == 1 ? "Reading Strava" : "Reading Strava · page \(page)") }
            let data = try await call("GET", "/athlete/activities", token: token,
                                      query: ["after": "\(after)", "per_page": "50", "page": "\(page)"])
            let items = (try? JSONSerialization.jsonObject(with: data) as? [[String: Any]]) ?? []
            listed += items
            if items.count < 50 { break }
            page += 1
        } while page <= 10

        let mine = Set(sentMap.values)
        var received = receivedMap
        var seen = Set<String>()
        var added = 0
        for item in listed {
            guard let activity = StravaActivity(item) else { continue }
            let id = String(activity.id)
            seen.insert(id)
            // Sent from here: Noop Aura's own session is already the record.
            if mine.contains(activity.id) || activity.externalId?.hasPrefix("noopaura-") == true { continue }
            let key = Self.key(startTs: activity.startTs, sport: activity.sport)
            if received[id] == key { continue }     // unchanged since the last read
            if !quiet { phase = .working("Bringing in \(activity.name)") }
            let detail = try? await call("GET", "/activities/\(activity.id)", token: token)
            let calories = detail.flatMap { (try? JSONSerialization.jsonObject(with: $0) as? [String: Any])?["calories"] as? Double }
            let streams = try? await call("GET", "/activities/\(activity.id)/streams", token: token,
                                          query: ["keys": "time,latlng,altitude", "key_by_type": "true"])
            // A rename or sport change moves the natural key: drop the old row first.
            if let old = received[id], old != key { await removeSession(old, store: store) }
            try await store.upsertWorkouts([activity.row(calories: calories)], deviceId: Self.sourceId)
            if let route = streams.flatMap({ activity.route(streams: $0) }) {
                RouteStore.store(route, startTs: activity.startTs, sport: activity.sport)
            }
            received[id] = key
            added += 1
        }
        // Deleted on Strava: in the window, read before, not listed now.
        var removed = 0
        for (id, key) in received where !seen.contains(id) {
            guard let start = Int(key.split(separator: "|").first ?? ""), start >= after else { continue }
            await removeSession(key, store: store)
            received[id] = nil
            removed += 1
        }
        receivedMap = received
        return (added, removed)
    }

    private func removeSession(_ key: String, store: WhoopStore) async {
        let parts = key.split(separator: "|", maxSplits: 1).map(String.init)
        guard parts.count == 2, let start = Int(parts[0]) else { return }
        _ = try? await store.deleteWorkouts(deviceId: Self.sourceId, sport: parts[1], from: start, to: start)
        RouteStore.remove(startTs: start, sport: parts[1])
    }

    // MARK: - HTTP

    private static let baseURL = "https://www.strava.com/api/v3"

    private func call(_ method: String, _ path: String, token: String, query: [String: String] = [:],
                      body: Data? = nil, contentType: String? = nil, form: [String: String]? = nil) async throws -> Data {
        var components = URLComponents(string: Self.baseURL + path)
        if !query.isEmpty { components?.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) } }
        guard let url = components?.url else { throw Failure.offline }
        var request = URLRequest(url: url, timeoutInterval: 60)
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let form {
            request.httpBody = Self.form(form)
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        } else if let body {
            request.httpBody = body
            if let contentType { request.setValue(contentType, forHTTPHeaderField: "Content-Type") }
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw Failure.status(status) }
        return data
    }

    private static func form(_ fields: [String: String]) -> Data {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return Data(fields.sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? $0.value)" }
            .joined(separator: "&").utf8)
    }

    enum Failure: Error {
        case offline, cancelled, scope, notConnected
        case status(Int)
        case rejected(String)
    }

    private static func message(for error: Error) -> String {
        switch error {
        case Failure.scope:
            return "Strava needs both boxes ticked: view your activities and upload them. Connect again and leave them on."
        case Failure.status(400), Failure.status(401):
            return "Strava did not accept the Client ID or Secret. Copy both again from strava.com/settings/api."
        case Failure.status(403): return "Strava refused the request. Check the application's callback domain is localhost."
        case Failure.status(429): return "Strava asked Aura to slow down. Try again in fifteen minutes."
        case Failure.status(let code) where code >= 500: return "Strava is not answering right now. Try again later."
        case Failure.status(let code): return "Strava turned the request down (\(code))."
        case Failure.rejected(let why): return "Strava: \(why)"
        case Failure.notConnected: return "Strava is not connected."
        default: return "Strava could not be reached. Check the connection and try again."
        }
    }

    // MARK: - Keychain

    private enum Keychain {
        static let service = (Bundle.main.bundleIdentifier ?? "com.noopapp.noop") + ".strava"
        static let app = "api-application"
        static let tokens = "oauth-tokens"

        static func query(_ account: String) -> [String: Any] {
            [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
             kSecAttrAccount as String: account]
        }
        static func read<T: Decodable>(_ type: T.Type, account: String) -> T? {
            var q = query(account)
            q[kSecReturnData as String] = true
            q[kSecMatchLimit as String] = kSecMatchLimitOne
            var result: CFTypeRef?
            guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess,
                  let data = result as? Data else { return nil }
            return try? JSONDecoder().decode(T.self, from: data)
        }
        static func save<T: Encodable>(_ value: T, account: String) -> Bool {
            guard let data = try? JSONEncoder().encode(value) else { return false }
            SecItemDelete(query(account) as CFDictionary)
            var attributes = query(account)
            attributes[kSecValueData as String] = data
            attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            return SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess
        }
        static func clear(account: String) { SecItemDelete(query(account) as CFDictionary) }
    }
}

/// One activity from Strava's list, with what Noop Aura keeps of it.
struct StravaActivity {
    let id: Int
    let name: String
    let sportType: String
    let startTs: Int
    let elapsed: Int
    let moving: Int?
    let distanceM: Double?
    let elevationM: Double?
    let avgHr: Int?
    let maxHr: Int?
    let kilojoules: Double?
    let externalId: String?

    var sport: String { StravaSport.aura(for: sportType) }

    init?(_ o: [String: Any]) {
        guard let id = (o["id"] as? Int) ?? (o["id"] as? NSNumber)?.intValue,
              let start = (o["start_date"] as? String).flatMap({ ISO8601DateFormatter().date(from: $0) }),
              let elapsed = o["elapsed_time"] as? Int, elapsed > 0 else { return nil }
        self.id = id
        name = (o["name"] as? String) ?? "Strava activity"
        sportType = (o["sport_type"] as? String) ?? (o["type"] as? String) ?? "Workout"
        startTs = Int(start.timeIntervalSince1970)
        self.elapsed = elapsed
        moving = o["moving_time"] as? Int
        distanceM = (o["distance"] as? Double).flatMap { $0 > 0 ? $0 : nil }
        elevationM = (o["total_elevation_gain"] as? Double).flatMap { $0 > 0 ? $0 : nil }
        avgHr = (o["average_heartrate"] as? Double).map { Int($0.rounded()) }
        maxHr = (o["max_heartrate"] as? Double).map { Int($0.rounded()) }
        kilojoules = o["kilojoules"] as? Double
        externalId = o["external_id"] as? String
    }

    /// Strava's name leads the note, so the session reads as the wearer titled it there.
    func row(calories: Double?) -> WorkoutRow {
        var note = "Strava · \(name)"
        if let e = elevationM { note += " · \(Int(e.rounded())) m climbed" }
        // Strava reports a ride's work in kJ; kcal burned is close to the same number (≈25 % efficiency).
        let kcal = calories.flatMap { $0 > 0 ? $0 : nil } ?? kilojoules
        return WorkoutRow(startTs: startTs, endTs: startTs + elapsed, sport: sport, source: StravaSync.sourceId,
                          durationS: Double(moving ?? elapsed), energyKcal: kcal, avgHr: avgHr, maxHr: maxHr,
                          strain: nil, distanceM: distanceM, zonesJSON: nil, notes: note, steps: nil, kcalTyped: nil, avgHrTyped: nil)
    }

    /// The GPS stream as a timed route, so the session screen can draw the map and the splits.
    func route(streams data: Data) -> WorkoutRoute? {
        guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let latlng = (o["latlng"] as? [String: Any])?["data"] as? [[Double]],
              let time = (o["time"] as? [String: Any])?["data"] as? [Int],
              latlng.count >= 2, latlng.count == time.count else { return nil }
        // Strava's altitude stream, when the activity has one, shapes the elevation profile.
        let altitude = ((o["altitude"] as? [String: Any])?["data"] as? [Double]).flatMap { $0.count == time.count ? $0 : nil }
        var points: [WorkoutRoutePoint] = []
        points.reserveCapacity(latlng.count)
        var lastMs: Int64 = 0
        for (i, (pair, offset)) in zip(latlng, time).enumerated() where pair.count == 2 {
            let ms = Int64(startTs + offset) * 1000
            guard ms > lastMs else { continue }
            points.append(WorkoutRoutePoint(lat: pair[0], lon: pair[1], accuracyM: 5, tMs: ms, altM: altitude?[i]))
            lastMs = ms
        }
        let line = points.map { RouteMath.LatLng($0.lat, $0.lon) }
        guard line.count >= 2 else { return nil }
        return WorkoutRoute(polyline: RouteMath.encode(line), distanceM: distanceM ?? RouteMath.totalMeters(line),
                            points: points)
    }
}

/// Noop Aura's sport names mapped onto Strava's `sport_type` vocabulary, plus the activity title.
enum StravaSport {
    static func type(for sport: String) -> String {
        let s = sport.lowercased()
        let table: [(String, String)] = [
            ("trail", "TrailRun"), ("run", "Run"), ("cycl", "Ride"), ("bik", "Ride"), ("ride", "Ride"),
            ("walk", "Walk"), ("hik", "Hike"), ("swim", "Swim"), ("row", "Rowing"), ("yoga", "Yoga"),
            ("pilates", "Pilates"), ("strength", "WeightTraining"), ("lift", "WeightTraining"),
            ("weight", "WeightTraining"), ("hiit", "HighIntensityIntervalTraining"), ("crossfit", "Crossfit"),
            ("elliptical", "Elliptical"), ("stair", "StairStepper"), ("tennis", "Tennis"),
            ("padel", "Padel"), ("squash", "Squash"), ("badminton", "Badminton"), ("ski", "AlpineSki"),
            ("snowboard", "Snowboard"), ("climb", "RockClimbing"), ("golf", "Golf"), ("soccer", "Soccer"),
            ("football", "Soccer"), ("skat", "IceSkate"), ("surf", "Surfing"),
        ]
        return table.first { s.contains($0.0) }?.1 ?? "Workout"
    }

    /// Strava's `sport_type` as the sport name Noop Aura and Apple Health already use, so the same activity
    /// arriving from both collapses into one session (cross-source dedup matches on the sport).
    static func aura(for type: String) -> String {
        switch type {
        case "Run", "TrailRun", "VirtualRun": return "Running"
        case "Ride", "VirtualRide", "MountainBikeRide", "GravelRide", "EBikeRide", "EMountainBikeRide", "Velomobile":
            return "Cycling"
        case "Walk": return "Walking"
        case "Hike": return "Hiking"
        case "Swim": return "Swimming"
        case "WeightTraining": return LiftingImporter.sport
        case "Rowing", "VirtualRow": return "Rowing"
        case "HighIntensityIntervalTraining": return "HIIT"
        case "StairStepper": return "Stair climber"
        case "Workout": return "Activity"
        default:
            // "RockClimbing" → "Rock Climbing".
            var out = ""
            for ch in type {
                if ch.isUppercase, !out.isEmpty { out.append(" ") }
                out.append(ch)
            }
            return out.isEmpty ? "Activity" : out
        }
    }

    static func tcx(for type: String) -> TCXExporter.Sport {
        switch type {
        case "Run", "TrailRun", "Walk", "Hike": return .running
        case "Ride": return .biking
        default: return .other
        }
    }

    /// "Morning Run", "Evening Strength Training": Strava's own naming style, in the session's local time.
    static func title(for sport: String, startTs: Int) -> String {
        let hour = Calendar.current.component(.hour, from: Date(timeIntervalSince1970: TimeInterval(startTs)))
        let part = hour < 5 ? "Night" : hour < 12 ? "Morning" : hour < 17 ? "Afternoon" : hour < 21 ? "Evening" : "Night"
        let name = WorkoutSource.displaySport(sport)
        return "\(part) \(name == "Running" ? "Run" : name == "Cycling" ? "Ride" : name)"
    }
}
#endif
