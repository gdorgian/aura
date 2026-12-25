#if os(iOS)
import Foundation
import AuthenticationServices
import CryptoKit
import Observation
import os
import Security
import UIKit
import WhoopProtocol
import WhoopStore
import StrandImport
import StrandAnalytics

/// The Google Health API link for a Fitbit (every health value from Google). Signed in
/// with sleep and activity, it carries the Fitbit's whole record: nights and naps with their stages, heart rate
/// a minute at a time, HRV, resting HR, SpO₂, breathing, skin temperature, steps, active energy, workouts and VO₂
/// max, and the tracker's battery; Apple Health's copy of the Fitbit is then not read (`carriesFitbit`). A sign-in from
/// before that has only the health metrics: the Fitbit reads through Apple Health and Google adds its HRV, skin
/// temperature and older resting HR, until the user signs in again. A workout Apple Health holds too is shown
/// once (`WorkoutSource.dropFitbitCopies`). Everything lands in the `fitbitHealthSource` rows (`FitbitStore`).
///
/// Bring-your-own Google client: the build carries a Google Cloud OAuth client ID (iOS type) in
/// `GOOGLE_HEALTH_CLIENT_ID` (gitignored `Config/BundleIdSecrets.xcconfig`). Without one the link is hidden.
/// Sign-in runs in the system browser sheet with PKCE; the tokens live in the Keychain only.
@MainActor
@Observable
final class GoogleHealthLink: NSObject, ASWebAuthenticationPresentationContextProviding {
    static let shared = GoogleHealthLink()

    enum State: Equatable {
        case signedOut
        case connected
        /// The sign-in ended (a Google client in testing mode gives one week); signing in again restores it.
        case needsSignIn
    }

    private(set) var state: State
    private(set) var isBusy = false
    private(set) var lastSync: Date?
    private(set) var lastError: String?
    /// Signed in without sleep and activity (a sign-in from before 27 Nov 2026): signing in again brings them.
    private(set) var needsMoreAccess = false

    /// Everything Aura asks Google for, all read-only.
    static var scopes: String { GoogleHealthSync.Scope.allCases.map(\.rawValue).joined(separator: " ") }
    private static let lastSyncKey = "noop.googleHealth.lastSync"
    private static let backfilledKey = "noop.googleHealth.backfilled"
    /// Whether the workouts have had their long read; a sign-in from before Aura read them still gets it.
    static let workoutsBackfilledKey = "noop.googleHealth.workoutsBackfilled"
    /// The same for VO₂ max. Its own mark, so a refusal of one does not make the other read months every time.
    static let vo2MaxBackfilledKey = "noop.googleHealth.vo2MaxBackfilled"
    /// When the last two weeks were last read whole.
    private static let lastWholeReadKey = "noop.googleHealth.lastWholeRead"
    /// Whether the first long read is done; after it a sync reads its last 14 days at most.
    static var isBackfilled: Bool { UserDefaults.standard.bool(forKey: backfilledKey) }
    private static let needsSignInKey = "noop.googleHealth.needsSignIn"
    static let signInNoticedKey = "noop.googleHealth.signInNoticed"
    private static let carriesFitbitKey = "noop.googleHealth.carriesFitbit"
    private static let trackerBatteryKey = "noop.googleHealth.trackerBattery"
    private static let trackerBatteryStatusKey = "noop.googleHealth.trackerBatteryStatus"
    private static let trackerLastSyncKey = "noop.googleHealth.trackerLastSync"

    /// True while Google is signed in with sleep and activity: the Fitbit's whole record comes from Google, and
    /// `HealthKitBridge` leaves Apple Health's copy of it alone, so nothing counts twice.
    nonisolated static var carriesFitbit: Bool { UserDefaults.standard.bool(forKey: carriesFitbitKey) }

    /// The tracker's battery, 0-100, as of its last sync with the Google Health app.
    var trackerBattery: Int? { UserDefaults.standard.object(forKey: Self.trackerBatteryKey) as? Int }
    /// Google's word for it: High, Medium, Low or Empty.
    var trackerBatteryStatus: String? { UserDefaults.standard.string(forKey: Self.trackerBatteryStatusKey) }
    /// When the tracker last synced with the Google Health app.
    var trackerLastSync: Date? { UserDefaults.standard.object(forKey: Self.trackerLastSyncKey) as? Date }
    /// The first sync after connecting reads back this far.
    private static let backfillDays = 180
    private static let syncInterval: TimeInterval = 30 * 60

    /// The Google OAuth client ID: the wearer's own (`ownClientId`, made with the guide in Settings › Google Health),
    /// else the build's, else nil.
    static var clientId: String? { ownClientId ?? buildClientId }
    static var isConfigured: Bool { clientId != nil }

    /// The build's client ID (`GoogleHealthClientId`), or nil when this build has none.
    static var buildClientId: String? {
        #if DEBUG
        // `--noop-no-google-client`: a build without its own client, as a public build is, to check the setup guide.
        if CommandLine.arguments.contains("--noop-no-google-client") { return nil }
        #endif
        guard let raw = Bundle.main.object(forInfoDictionaryKey: "GoogleHealthClientId") as? String else { return nil }
        let id = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return id.isEmpty || id.hasPrefix("$(") ? nil : id
    }

    static let ownClientIdKey = "noop.googleHealth.clientId"
    /// The client ID the wearer pasted in, from their own Google Cloud project.
    static var ownClientId: String? {
        UserDefaults.standard.string(forKey: ownClientIdKey).flatMap { isValidClientId($0) ? $0 : nil }
    }

    /// An iOS client's ID as Google shows it: "<number>-<letters>.apps.googleusercontent.com".
    static func isValidClientId(_ id: String) -> Bool {
        let parts = id.split(separator: "-", maxSplits: 1)
        return id.hasSuffix(".apps.googleusercontent.com") && parts.count == 2
            && parts[0].allSatisfy(\.isNumber) && !id.contains(where: \.isWhitespace)
    }

    /// Saves the wearer's own client ID, or with nil forgets it. A sign-in made with another client is ended,
    /// since its tokens belong to that client.
    func setOwnClientId(_ id: String?) {
        let clean = id?.trimmingCharacters(in: .whitespacesAndNewlines)
        if state != .signedOut, clean != Self.clientId { disconnect() }
        if let clean, Self.isValidClientId(clean) {
            UserDefaults.standard.set(clean, forKey: Self.ownClientIdKey)
        } else {
            UserDefaults.standard.removeObject(forKey: Self.ownClientIdKey)
        }
    }

    /// An iOS client's redirect: its ID reversed, as a URL scheme.
    static func redirectScheme(clientId: String) -> String {
        clientId.split(separator: ".").reversed().joined(separator: ".")
    }

    @ObservationIgnored private var anchor: ASPresentationAnchor?

    override init() {
        let stored = Tokens.load() != nil
        state = !stored ? .signedOut : UserDefaults.standard.bool(forKey: Self.needsSignInKey) ? .needsSignIn : .connected
        super.init()
        // After `super.init`: an optional starts as nil, so this is a second write, made by the setter, which needs
        // `self` whole. Nothing observes it yet.
        lastSync = UserDefaults.standard.object(forKey: Self.lastSyncKey) as? Date
        #if DEBUG
        // `--noop-google-needs-sign-in`: a lapsed sign-in on a simulator, for the notice and Today's card. Each
        // launch with it tells the lapse once.
        if CommandLine.arguments.contains("--noop-google-needs-sign-in") {
            state = .needsSignIn
            UserDefaults.standard.removeIfPresent(forKey: Self.signInNoticedKey)
            signInEnded()
        }
        #endif
        updateAccess()
    }

    /// One notice per lapse (finding 3 of the Fitbit plan, 16 Dec 2026): true the first time a lapse is seen, then
    /// false until a sign-in re-arms it (`rearmSignInNotice`). Nothing while signed in or never linked.
    nonisolated static func signInNoticeDue(_ state: State, defaults: UserDefaults = .standard) -> Bool {
        guard state == .needsSignIn, !defaults.bool(forKey: signInNoticedKey) else { return false }
        defaults.set(true, forKey: signInNoticedKey)
        return true
    }

    nonisolated static func rearmSignInNotice(defaults: UserDefaults = .standard) {
        defaults.removeIfPresent(forKey: signInNoticedKey)
    }

    /// The sign-in ended: tell it once, outside Settings, or the Fitbit's data stops without a word.
    private func signInEnded() {
        guard Self.enabled, Self.signInNoticeDue(state) else { return }
        Task { await AuraNotices.googleSignInEnded() }
    }

    /// Sets `needsMoreAccess` and `carriesFitbit` from the state and what the stored sign-in was granted.
    private func updateAccess() {
        let granted = state == .connected ? (Tokens.load()?.granted ?? []) : []
        let whole = granted.contains(.sleep) && granted.contains(.activity)
        needsMoreAccess = state == .connected && !whole
        UserDefaults.standard.setIfChanged(whole, forKey: Self.carriesFitbitKey)
    }

    // MARK: Sign-in

    func connect(repo: Repository) async {
        guard let clientId = Self.clientId, !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        lastError = nil
        do {
            anchor = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                .flatMap(\.windows).first { $0.isKeyWindow }
            let verifier = Self.randomURLSafe(bytes: 32)
            let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64URLEncoded
            let state = UUID().uuidString
            let scheme = Self.redirectScheme(clientId: clientId)
            let redirect = "\(scheme):/oauth2redirect"
            var comps = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
            comps.queryItems = [
                .init(name: "client_id", value: clientId),
                .init(name: "redirect_uri", value: redirect),
                .init(name: "response_type", value: "code"),
                .init(name: "scope", value: Self.scopes),
                .init(name: "code_challenge", value: challenge),
                .init(name: "code_challenge_method", value: "S256"),
                .init(name: "state", value: state),
                .init(name: "prompt", value: "consent"),
            ]
            let callback: URL = try await withCheckedThrowingContinuation { cont in
                // A session that fails to start can still call its handler; a second resume is a crash.
                let answered = OSAllocatedUnfairLock(initialState: false)
                @Sendable func once(_ result: Result<URL, Error>) {
                    if !answered.withLock({ was in defer { was = true }; return was }) { cont.resume(with: result) }
                }
                let session = ASWebAuthenticationSession(url: comps.url!, callbackURLScheme: scheme) { url, error in
                    once(url.map(Result.success) ?? .failure(error ?? LinkError.cancelled))
                }
                session.presentationContextProvider = self
                if !session.start() { once(.failure(LinkError.cancelled)) }
            }
            let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
            func item(_ name: String) -> String? { items.first { $0.name == name }?.value }
            guard item("state") == state, let code = item("code"), !code.isEmpty else {
                throw LinkError.google(item("error") ?? "no code")
            }
            let tokens = try await Self.tokenRequest([
                "grant_type": "authorization_code", "code": code, "client_id": clientId,
                "redirect_uri": redirect, "code_verifier": verifier,
            ], keepingRefresh: nil)
            guard tokens.save() else { throw LinkError.google("Keychain write failed") }
            UserDefaults.standard.set(false, forKey: Self.needsSignInKey)
            UserDefaults.standard.set(false, forKey: Self.backfilledKey)
            UserDefaults.standard.removeIfPresent(forKey: Self.workoutsBackfilledKey)
            UserDefaults.standard.removeIfPresent(forKey: Self.vo2MaxBackfilledKey)
            Self.rearmSignInNotice()
            self.state = .connected
            updateAccess()
            await sync(repo: repo, force: true)
        } catch LinkError.cancelled {
            return
        } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
            return
        } catch {
            lastError = error.localizedDescription
        }
    }

    func disconnect() {
        Tokens.clear()
        for key in [Self.lastSyncKey, Self.lastWholeReadKey, Self.workoutsBackfilledKey, Self.vo2MaxBackfilledKey,
                    Self.trackerBatteryKey, Self.trackerBatteryStatusKey, Self.trackerLastSyncKey] {
            UserDefaults.standard.removeObject(forKey: key)
        }
        UserDefaults.standard.set(false, forKey: Self.needsSignInKey)
        Self.rearmSignInNotice()
        state = .signedOut
        updateAccess()
        lastSync = nil
        lastError = nil
    }

    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated { anchor ?? ASPresentationAnchor() }
    }

    // MARK: Sync

    /// Parses a Google reply off the main thread: a 14-day page of minute heart rate held the screen for 3.4 s
    /// (seen on a phone), and a first read brings months of them.
    nonisolated private static func parsed<T: Sendable>(_ parse: @escaping @Sendable () throws -> T) async throws -> T {
        try await Task.detached(priority: .utility) { try parse() }.value
    }

    /// Reads the Fitbit from Google and stores it. With sleep and activity signed in, that is its whole record
    /// (`syncWholeRecord`); a sign-in with the health metrics only adds HRV, skin temperature and resting HR to the
    /// days Apple Health wrote. Runs at most every half hour unless `force`; the first sync after a sign-in reads
    /// `backfillDays` back, a later one as far as `readStart` says.
    static let enabledKey = "noop.google.enabled"

    /// Aura reads the Fitbit from Google (a switch of its own, beside the Bluetooth one).
    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: enabledKey) }
    }

    /// The Google Health switch as the page shows it.
    private(set) var enabledSwitch = GoogleHealthLink.enabled

    func setEnabled(_ on: Bool) {
        Self.enabled = on
        enabledSwitch = on
    }

    /// True while Aura reads Google without being opened (`HealthWritebackBackgroundScheduler`). The first long read
    /// needs more time than iOS gives in the background.
    var readsAlone: Bool { Self.enabled && state == .connected && Self.isBackfilled }

    /// True when the read changed something stored. Otherwise the scoring pass has nothing to do.
    @discardableResult
    func sync(repo: Repository, force: Bool = false) async -> Bool {
        guard Self.syncIsDue(enabled: Self.enabled, state: state, isBusy: isBusy, force: force, lastSync: lastSync,
                             now: Date()) else { return false }
        guard let store = await repo.storeHandle() else { return false }
        isBusy = true
        defer { isBusy = false }
        let granted = Tokens.load()?.granted ?? []
        let whole = granted.contains(.sleep) && granted.contains(.activity)
        let backfilled = UserDefaults.standard.bool(forKey: Self.backfilledKey)
        let now = Date()
        let lastWhole = UserDefaults.standard.object(forKey: Self.lastWholeReadKey) as? Date
        let twoWeeks = Self.wholeReadIsDue(force: force, lastWhole: lastWhole, now: now)
        let from = Self.readStart(backfilled: backfilled, whole: twoWeeks, now: now)
        let fromDay = Repository.localDayKey(from)
        do {
            var days: [String: GoogleHealthDay] = [:]
            let kinds: [GoogleHealthDaily.Kind] = whole
                ? GoogleHealthDaily.Kind.nightly : [.heartRateVariability, .restingHeartRate, .skinTemperature]
            for kind in kinds {
                var page: String?
                repeat {
                    let data = try await authorizedGet(GoogleHealthDaily.listURL(kind, fromDay: fromDay, pageToken: page))
                    let current = days
                    (days, page) = try await Self.parsed {
                        var folded = current
                        let next = try GoogleHealthDaily.fold(data, kind: kind, into: &folded)
                        return (folded, next)
                    }
                } while page != nil
            }
            let changed: Bool
            if whole {
                changed = try await syncWholeRecord(days: days, from: from, fromDay: fromDay, now: now, firstRead: !backfilled,
                                                    store: store)
            } else {
                let existing = try await store.dailyMetrics(deviceId: Repository.fitbitHealthSource, from: fromDay,
                                                            to: "9999-12-31")
                let rows = Self.merged(days, into: existing)
                changed = rows.contains { !existing.contains($0) }
                if !rows.isEmpty { _ = try await store.upsertDailyMetrics(rows, deviceId: Repository.fitbitHealthSource) }
            }
            // The battery is a nicety: a failed read of it never fails the sync.
            if granted.contains(.settings) { try? await syncTracker() }
            // The scoring pass does not watch these rows; this makes the next one read them.
            if changed { IntelligenceEngine.forgetAnalyzeWatermark() }
            UserDefaults.standard.setIfChanged(true, forKey: Self.backfilledKey)
            if !backfilled || twoWeeks { UserDefaults.standard.set(now, forKey: Self.lastWholeReadKey) }
            lastSync = Date()
            UserDefaults.standard.set(lastSync, forKey: Self.lastSyncKey)
            lastError = nil
            return changed
        } catch LinkError.signInEnded {
            UserDefaults.standard.set(true, forKey: Self.needsSignInKey)
            state = .needsSignIn
            updateAccess()
            signInEnded()
        } catch {
            // iOS took a background read's time back: the next read covers it, and it is no error to show.
            if !Task.isCancelled { lastError = error.localizedDescription }
        }
        return false
    }

    /// Whether `sync` reads now: switched on and signed in, not already reading, and the last read over half an hour
    /// ago. `force` skips the wait and a running read.
    nonisolated static func syncIsDue(enabled: Bool, state: State, isBusy: Bool, force: Bool, lastSync: Date?,
                                      now: Date) -> Bool {
        guard enabled, state == .connected, !isBusy || force else { return false }
        guard !force, let lastSync else { return true }
        return now.timeIntervalSince(lastSync) >= syncInterval
    }

    /// Whether a sync reads the last two weeks whole: the first one of each day, and one the wearer
    /// asked for. The others read today and the two days before it (every half hour read all fourteen). A value
    /// Google corrects within that short window lands with the next sync,
    /// an older one with the first sync of the next day.
    nonisolated static func wholeReadIsDue(force: Bool, lastWhole: Date?, now: Date,
                                           calendar: Calendar = .current) -> Bool {
        guard !force, let lastWhole, lastWhole <= now else { return true }
        return !calendar.isDate(lastWhole, inSameDayAs: now)
    }

    /// Where a sync starts reading. A short read starts at a midnight, so no day is read in part.
    nonisolated static func readStart(backfilled: Bool, whole: Bool, now: Date, calendar: Calendar = .current) -> Date {
        guard backfilled else { return now.addingTimeInterval(-Double(backfillDays) * 86_400) }
        guard !whole else { return now.addingTimeInterval(-14 * 86_400) }
        let today = calendar.startOfDay(for: now)
        return calendar.date(byAdding: .day, value: -2, to: today) ?? today.addingTimeInterval(-2 * 86_400)
    }

    /// `days` written onto the Fitbit's stored rows. HRV and skin temperature come only from Google, so
    /// Google's value is taken; resting HR, SpO₂ and breathing from Apple Health stay when they are there,
    /// Google's fill a gap (SpO₂ and breathing were read and then dropped here until 6 Dec 2026, so the strap's
    /// nights never got the Fitbit's).
    nonisolated static func merged(_ days: [String: GoogleHealthDay], into existing: [DailyMetric]) -> [DailyMetric] {
        let byDay = Dictionary(existing.map { ($0.day, $0) }, uniquingKeysWith: { _, last in last })
        return days.keys.sorted().compactMap { day in
            guard let g = days[day] else { return nil }
            let r = byDay[day]
            guard g.hrvMs != nil || g.restingHr != nil || g.nightlySkinC != nil || g.spo2Pct != nil
                    || g.respRateBpm != nil else { return nil }
            return DailyMetric(
                day: day, totalSleepMin: r?.totalSleepMin, efficiency: r?.efficiency, deepMin: r?.deepMin,
                remMin: r?.remMin, lightMin: r?.lightMin, disturbances: r?.disturbances,
                restingHr: r?.restingHr ?? g.restingHr, avgHrv: g.hrvMs ?? r?.avgHrv, recovery: r?.recovery,
                strain: r?.strain, exerciseCount: r?.exerciseCount, spo2Pct: r?.spo2Pct ?? g.spo2Pct,
                skinTempDevC: g.skinDeviationC ?? r?.skinTempDevC, respRateBpm: r?.respRateBpm ?? g.respRateBpm,
                steps: r?.steps, activeKcalEst: r?.activeKcalEst, spo2Red: r?.spo2Red, spo2Ir: r?.spo2Ir,
                avgSdnn: r?.avgSdnn, skinTempC: g.nightlySkinC ?? r?.skinTempC, sleepHrOnly: r?.sleepHrOnly)
        }
    }

    /// The Fitbit's nights and naps, day totals and heart rate from `from` on, written as its own rows with the
    /// daily values already in `days`. Heart rate is read 14 days a request; each window it returns replaces
    /// what was stored for that window, so the minutes from Google never sit beside older Apple Health samples.
    /// True when anything stored changed. Each write runs in a task of its own, so a background read that iOS stops
    /// never removes rows without writing the new ones.
    private func syncWholeRecord(days: [String: GoogleHealthDay], from: Date, fromDay: String, now: Date,
                                 firstRead: Bool, store: WhoopStore) async throws -> Bool {
        var days = days
        var nights: [GoogleHealthSync.Night] = []
        var page: String?
        repeat {
            let data = try await authorizedGet(GoogleHealthSync.sleepURL(fromDay: fromDay, pageToken: page))
            let read = try await Self.parsed { try GoogleHealthSync.nights(data) }
            nights += read.nights
            page = read.next
        } while page != nil
        for type in GoogleHealthSync.dayTotalTypes {
            var windowStart = from
            while windowStart < now {
                let windowEnd = min(now, windowStart.addingTimeInterval(Double(GoogleHealthSync.dayTotalWindowDays - 1) * 86_400))
                var next: String?
                repeat {
                    let body = GoogleHealthSync.dayTotalBody(fromDay: Repository.localDayKey(windowStart),
                                                             toDay: Repository.localDayKey(windowEnd), pageToken: next)
                    let data = try await authorizedPost(GoogleHealthSync.dayTotalURL(type), body: body)
                    let current = days
                    (days, next) = try await Self.parsed {
                        var folded = current
                        let next = try GoogleHealthSync.dayTotals(data, type: type, into: &folded)
                        return (folded, next)
                    }
                } while next != nil
                windowStart = windowEnd.addingTimeInterval(86_400)
            }
        }

        // Each wake day's main night is the one Google marks; a day without a mark takes its longest night.
        var main: [String: WearableSleepSession] = [:]
        for night in nights where night.isMain {
            let day = Repository.localDayKey(night.session.end)
            if (main[day]?.totalSleepMin ?? -1) < (night.session.totalSleepMin ?? 0) { main[day] = night.session }
        }
        for (day, night) in HealthSleepNights.mainNights(nights.map(\.session)) where main[day] == nil { main[day] = night }
        let fitbitDays = days.mapValues { g in
            FitbitStore.Day(restingHr: g.restingHr.map(Double.init), spo2: g.spo2Pct, respRate: g.respRateBpm,
                            steps: g.steps.map(Double.init), activeKcal: g.activeKcal, hrv: g.hrvMs,
                            skinTempDevC: g.skinDeviationC, skinTempC: g.nightlySkinC)
        }
        // The window covers every night returned, including one that began the evening before `fromDay`.
        let windowStart = min(from, nights.map(\.session.start).min() ?? from)
        let mainNights = main, sessions = nights.map(\.session)
        var changed = try await Task {
            try await FitbitStore.store(days: fitbitDays, mainNights: mainNights, nights: sessions,
                                        start: windowStart, end: now, store: store)
        }.value

        // Beside a strap, which measures it, the Fitbit's minute heart rate is not read at all. A strap still
        // paired, not one that once connected: a Fitbit worn alone after the strap went keeps its heart rate.
        let besideStrap = !NoopStraps.paired((try? DeviceRegistryStore(dbQueue: store.registryWriter).all()) ?? []).isEmpty
        var hrStart = besideStrap ? now : firstRead ? from : max(from, now.addingTimeInterval(-2 * 86_400))
        // A first read keeps every minute it brought, so the history's Effort and worn time are scored from it.
        var history: [WearableHeartPoint] = []
        while hrStart < now {
            let hrEnd = min(now, hrStart.addingTimeInterval(Double(GoogleHealthSync.heartRateWindowDays) * 86_400))
            var points: [WearableHeartPoint] = []
            var next: String?
            repeat {
                let data = try await authorizedPost(
                    GoogleHealthSync.heartRateURL, body: GoogleHealthSync.heartRateBody(from: hrStart, to: hrEnd, pageToken: next))
                let read = try await Self.parsed { try GoogleHealthSync.heartRate(data) }
                points += read.points
                next = read.next
            } while next != nil
            if !points.isEmpty {
                let source = Repository.fitbitHealthSource
                let from = Int(hrStart.timeIntervalSince1970), to = Int(hrEnd.timeIntervalSince1970)
                let read = points.map { HRSample(ts: $0.ts, bpm: $0.bpm) }
                let news = try await Task {
                    let before = try await store.hrFingerprint(deviceId: source, from: from, to: to)
                    try await store.deleteHrSamples(deviceId: source, from: from, to: to)
                    _ = try await store.insert(Streams(hr: read), deviceId: source)
                    return try await store.hrFingerprint(deviceId: source, from: from, to: to) != before
                }.value
                changed = changed || news
                if firstRead { history += points }
            }
            hrStart = hrEnd
        }
        // The scoring pass covers its last three weeks; a first read brings months, so their Charge, Effort and
        // worn time are scored here, against the Fitbit's whole history (exports included).
        if firstRead {
            let profile = ProfileStore.persistedUserProfile
            let measured = UserDefaults.standard.string(forKey: MaxHeartRate.measuredLevelKey).flatMap { MaxHeartRate.Level(stored: $0) }
            let maxHR = MaxHeartRate.resolve(override: nil, age: profile.age, measured: measured?.bpm).bpm
            try await WearableImporter.scoreStoredHistory(store: store, deviceId: Repository.fitbitHealthSource,
                                                          heartRate: history, maxHR: maxHR, sex: profile.sex)
        }
        // A read below can still end the sync (a stopped background read, an ended sign-in), and the next one finds
        // these rows unchanged: the scoring pass is told of them first.
        if changed || firstRead { IntelligenceEngine.forgetAnalyzeWatermark() }
        let workouts = try await Self.besideTheRecord(key: Self.workoutsBackfilledKey, from: from, now: now) {
            try await self.syncWorkouts(from: $0, now: now, store: store)
        }
        if workouts { IntelligenceEngine.forgetAnalyzeWatermark() }
        // No score reads the Fitbit's VO₂ max, so it is no news for the scoring pass.
        _ = try await Self.besideTheRecord(key: Self.vo2MaxBackfilledKey, from: from, now: now) {
            try await self.syncVO2Max(from: $0, store: store)
            return false
        }
        return changed || firstRead || workouts
    }

    /// Runs a read that must never cost the record its nights and heart rate: a refusal or a reply Aura cannot read
    /// counts as no news and is tried again next time. Only an ended sign-in or a stopped background read goes
    /// on. The first read under `key` goes `backfillDays` back, and counts as done once it is stored.
    static func besideTheRecord(key: String, from: Date, now: Date, defaults: UserDefaults = .standard,
                                read: (Date) async throws -> Bool) async throws -> Bool {
        let done = defaults.bool(forKey: key)
        do {
            let changed = try await read(done ? from : readStart(backfilled: false, whole: true, now: now))
            defaults.setIfChanged(true, forKey: key)
            return changed
        } catch LinkError.signInEnded {
            throw LinkError.signInEnded
        } catch {
            if Task.isCancelled { throw error }
            return false
        }
    }

    /// The Fitbit's workouts from the day of `from` on. Stored only once every page is read, so a failed page
    /// removes nothing.
    private func syncWorkouts(from: Date, now: Date, store: WhoopStore) async throws -> Bool {
        let start = Calendar.current.startOfDay(for: from)
        let fromDay = Repository.localDayKey(start.addingTimeInterval(-43_200))
        var sessions: [GoogleHealthSync.Session] = []
        var page: String?
        repeat {
            let data = try await authorizedGet(GoogleHealthSync.exerciseURL(fromDay: fromDay, pageToken: page))
            let read = try await Self.parsed { try GoogleHealthSync.workouts(data) }
            sessions += read.sessions
            page = read.next
        } while page != nil
        let all = sessions, profile = ProfileStore.persistedUserProfile
        return try await Task {
            try await FitbitStore.storeWorkouts(all, start: start, end: now, profile: profile, store: store)
        }.value
    }

    /// Google's own VO₂ max for each day, kept as the Fitbit's `vo2max`. Aura's estimate is another series
    /// (`vo2max_est`) and Apple Health's goes before this one (`Repository.sourceCandidates`).
    private func syncVO2Max(from: Date, store: WhoopStore) async throws {
        var days: [String: GoogleHealthDay] = [:]
        var page: String?
        repeat {
            let data = try await authorizedGet(GoogleHealthDaily.listURL(.vo2Max, fromDay: Repository.localDayKey(from), pageToken: page))
            let current = days
            (days, page) = try await Self.parsed {
                var folded = current
                let next = try GoogleHealthDaily.fold(data, kind: .vo2Max, into: &folded)
                return (folded, next)
            }
        } while page != nil
        let points = days.sorted { $0.key < $1.key }.compactMap { day, figures in
            figures.vo2max.map { MetricPoint(day: day, key: "vo2max", value: $0) }
        }
        if !points.isEmpty { _ = try await store.upsertMetricSeries(points, deviceId: Repository.fitbitHealthSource) }
    }

    /// The paired tracker's battery and last sync, kept for the Fitbit's page, and its model name.
    private func syncTracker() async throws {
        let devices = try GoogleHealthSync.devices(try await authorizedGet(GoogleHealthSync.pairedDevicesURL))
        guard let tracker = devices.first(where: \.isTracker) else { return }
        let defaults = UserDefaults.standard
        defaults.setIfChanged(tracker.batteryLevel, forKey: Self.trackerBatteryKey)
        defaults.setIfChanged(tracker.batteryStatus, forKey: Self.trackerBatteryStatusKey)
        defaults.setIfChanged(tracker.lastSync, forKey: Self.trackerLastSyncKey)
        if let model = tracker.model { defaults.setIfChanged(model, forKey: Repository.fitbitModelKey) }
    }

    // MARK: Requests

    private func authorizedGet(_ url: URL) async throws -> Data {
        try await authorized(URLRequest(url: url))
    }

    /// A JSON POST (the rollup reads).
    private func authorizedPost(_ url: URL, body: Data) async throws -> Data {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        return try await authorized(request)
    }

    private func authorized(_ base: URLRequest) async throws -> Data {
        var token = try await accessToken(forceRefresh: false)
        for attempt in 0..<2 {
            var request = base
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            let (data, response) = try await URLSession.shared.data(for: request)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            if code == 401, attempt == 0 {
                token = try await accessToken(forceRefresh: true)
                continue
            }
            guard (200..<300).contains(code) else {
                throw LinkError.google("HTTP \(code): \(String(data: data.prefix(300), encoding: .utf8) ?? "")")
            }
            return data
        }
        throw LinkError.signInEnded
    }

    private func accessToken(forceRefresh: Bool) async throws -> String {
        guard let tokens = Tokens.load() else { throw LinkError.signInEnded }
        if !forceRefresh, Date() < tokens.expiresAt.addingTimeInterval(-60) { return tokens.accessToken }
        guard let refresh = tokens.refreshToken, let clientId = Self.clientId else { throw LinkError.signInEnded }
        let fresh = try await Self.tokenRequest(["grant_type": "refresh_token", "refresh_token": refresh,
                                                 "client_id": clientId], keepingRefresh: refresh,
                                                keepingScope: tokens.scope)
        guard fresh.save() else { throw LinkError.google("Keychain write failed") }
        return fresh.accessToken
    }

    /// POSTs to Google's token endpoint. A refused refresh (`invalid_grant`) means the sign-in ended.
    private static func tokenRequest(_ fields: [String: String], keepingRefresh: String?,
                                     keepingScope: String? = nil) async throws -> Tokens {
        var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        request.httpBody = fields.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? $0.value)" }
            .joined(separator: "&").data(using: .utf8)
        let (data, response) = try await URLSession.shared.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        guard (200..<300).contains(code), let access = body["access_token"] as? String else {
            if body["error"] as? String == "invalid_grant" { throw LinkError.signInEnded }
            throw LinkError.google("token HTTP \(code): \(body["error"] as? String ?? "")")
        }
        let expiresIn = (body["expires_in"] as? NSNumber)?.doubleValue ?? 3_600
        return Tokens(accessToken: access, refreshToken: body["refresh_token"] as? String ?? keepingRefresh,
                      expiresAt: Date().addingTimeInterval(expiresIn),
                      scope: body["scope"] as? String ?? keepingScope)
    }

    private static func randomURLSafe(bytes count: Int) -> String {
        var bytes = [UInt8](repeating: 0, count: count)
        _ = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        return Data(bytes).base64URLEncoded
    }

    enum LinkError: LocalizedError {
        case cancelled
        case signInEnded
        case google(String)
        var errorDescription: String? {
            switch self {
            case .cancelled: return String(localized: "Sign-in cancelled")
            case .signInEnded: return String(localized: "Sign in to Google Health again")
            case .google(let detail): return detail
            }
        }
    }

    /// The OAuth tokens, kept as one Keychain item that never leaves this device.
    struct Tokens: Codable {
        let accessToken: String
        let refreshToken: String?
        let expiresAt: Date
        /// The permissions Google granted, space-separated; nil in a sign-in stored before 27 Nov 2026.
        var scope: String?

        /// What this sign-in may read. One stored before Google gave its scopes back asked for the health
        /// metrics only.
        var granted: Set<GoogleHealthSync.Scope> {
            guard let scope else { return [.metrics] }
            return Set(scope.split(separator: " ").compactMap { GoogleHealthSync.Scope(rawValue: String($0)) })
        }

        private static var query: [String: Any] {
            [kSecClass as String: kSecClassGenericPassword,
             kSecAttrService as String: "com.noop.googlehealth",
             kSecAttrAccount as String: "oauth-tokens"]
        }

        func save() -> Bool {
            guard let data = try? JSONEncoder().encode(self) else { return false }
            SecItemDelete(Self.query as CFDictionary)
            var attrs = Self.query
            attrs[kSecValueData as String] = data
            attrs[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            return SecItemAdd(attrs as CFDictionary, nil) == errSecSuccess
        }

        static func load() -> Tokens? {
            var q = query
            q[kSecReturnData as String] = kCFBooleanTrue
            q[kSecMatchLimit as String] = kSecMatchLimitOne
            var item: CFTypeRef?
            guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
            return try? JSONDecoder().decode(Tokens.self, from: data)
        }

        static func clear() { SecItemDelete(query as CFDictionary) }
    }
}

private extension Data {
    var base64URLEncoded: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
#endif
