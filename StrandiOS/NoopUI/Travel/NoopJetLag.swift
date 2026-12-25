#if os(iOS)
import Observation
import SwiftUI
import MapKit
import UserNotifications
import StrandAnalytics
import WhoopStore

// The jet lag plan: a trip in, a plan built from the wearer's own sleep and body clock,
// rebuilt every morning from how they actually slept. Setup, the plan, Today's card and its reminders.

extension Notification.Name {
    /// Opens the jet lag plan, or its setup when no trip is planned.
    static let noopOpenJetLag = Notification.Name("noop.jetlag.open")
}

enum NoopJetLagTone {
    static let tint = Color(hex: 0x7FA8E8)
}

/// Presents the plan (or its setup) wherever `.noopOpenJetLag` is posted: Add › More, Today's card, Svea.
struct NoopJetLagPresenter: ViewModifier {
    let repo: Repository
    @State private var open = false

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $open, onDismiss: {
                NoopJetLagModel.shared.prefill = nil
                NoopJetLagModel.shared.endDemo(repo: repo)
            }) {
                NoopJetLagSheet { open = false }
                    .environment(repo)
                    .noopSheet()
            }
            .onReceive(NotificationCenter.default.publisher(for: .noopOpenJetLag)) { _ in open = true }
            // `--noop-auto-shots` only: the walk opens the plan by name with a trip held in memory, and closes it with nil.
            .onReceive(NoopAutoScroll.shotSheets) { name in
                if name == "jetlag" {
                    NoopJetLagModel.shared.showDemo()
                    open = true
                } else if name == nil, open {
                    open = false
                }
            }
            #if DEBUG
            // `--noop-jetlag`: open the plan (or its setup) at launch, for checking it.
            .task {
                guard CommandLine.arguments.contains("--noop-jetlag") else { return }
                try? await Task.sleep(for: .seconds(2))
                open = true
            }
            #endif
    }
}

// MARK: - Words

enum NoopJetLagText {
    static func title(_ kind: JetLagCoach.ItemKind) -> String {
        switch kind {
        case .sleep: String(localized: "Sleep")
        case .stayAwake: String(localized: "Stay awake")
        case .seekLight: String(localized: "Seek bright light")
        case .anyLight: String(localized: "Light does not matter")
        case .avoidLight: String(localized: "Keep light dim")
        case .shortNap: String(localized: "Short nap")
        case .longNap: String(localized: "Longer nap")
        case .caffeine: String(localized: "Coffee window")
        case .training: String(localized: "Good time to train")
        case .melatonin: String(localized: "Melatonin window")
        }
    }

    static func symbol(_ kind: JetLagCoach.ItemKind) -> String {
        switch kind {
        case .sleep: "moon.zzz.fill"
        case .stayAwake: "eye.fill"
        case .seekLight: "sun.max.fill"
        case .anyLight: "circle.lefthalf.filled"
        case .avoidLight: "sunglasses.fill"
        case .shortNap, .longNap: "powersleep"
        case .caffeine: "cup.and.saucer.fill"
        case .training: "figure.run"
        case .melatonin: "clock.fill"
        }
    }

    static func tint(_ kind: JetLagCoach.ItemKind) -> Color {
        switch kind {
        case .sleep: NoopHTMLColor.night
        case .stayAwake: NoopHTMLColor.blueLight
        case .seekLight: NoopHTMLColor.warm
        case .anyLight: NoopHTMLColor.faint
        case .avoidLight: Color(hex: 0x8C96A8)
        case .shortNap, .longNap: NoopHTMLColor.nightLight
        case .caffeine: Color(hex: 0xC99A6B)
        case .training: NoopHTMLColor.green
        case .melatonin: NoopHTMLColor.blush
        }
    }

    /// Why the item sits where it does, and what to do on the plane.
    static func why(_ item: JetLagCoach.Item, direction: JetLagCoach.Direction, dest: String) -> String {
        if item.inFlight {
            switch item.kind {
            case .seekLight: return String(localized: "On the plane: a bright screen or your seat light, as close as you can get.")
            case .avoidLight: return String(localized: "On the plane: an eye mask, or sunglasses with the blind open.")
            case .sleep: return String(localized: "Sleep on the plane if you can; an eye mask and earplugs help.")
            default: break
            }
        }
        switch item.kind {
        case .seekLight:
            if item.dark == true { return String(localized: "The sun is down then: bright lamps indoors do the same job.") }
            return direction == .delay
                ? String(localized: "Light before your body clock's low point moves it later, toward \(dest) time.")
                : String(localized: "Light after your body clock's low point moves it earlier, toward \(dest) time.")
        case .avoidLight:
            // Sunglasses only when the sun is up at the place for part of the block.
            return item.dark == false
                ? String(localized: "Light now would push your clock the wrong way: dim lights inside, sunglasses outside.")
                : String(localized: "Light now would push your clock the wrong way: screens low, lamps dim.")
        case .anyLight:
            return String(localized: "Light now moves your clock very little either way.")
        case .sleep:
            return String(localized: "Moved a little each night, as far as your clock can follow.")
        case .stayAwake:
            return String(localized: "Sleep now would fall at the wrong time for your body clock. Keep the screen bright and walk the aisle.")
        case .shortNap:
            return String(localized: "Up to \(item.maxMinutes ?? JetLagCoach.shortNapMinutes) minutes takes the edge off without costing tonight's sleep.")
        case .longNap:
            return String(localized: "After a landing or a short night, up to \(item.maxMinutes ?? JetLagCoach.longNapMinutes) minutes, early in the window.")
        case .caffeine:
            return String(localized: "Coffee helps you stay up while your clock catches up; stop six hours before bed.")
        case .training:
            return String(localized: "A moderate session now helps move your body clock the same way as the light plan.")
        case .melatonin:
            return String(localized: "Only a time window, never a dose. Check with a pharmacist first.")
        }
    }

    /// Why a day moved from what the plan expected the night before.
    static func reason(_ r: JetLagCoach.Reason) -> String {
        switch r {
        case .sleptLater: String(localized: "You slept later than planned, so the plan moved.")
        case .wokeEarlier: String(localized: "You woke earlier than planned, so the plan moved.")
        case .noData: String(localized: "No night recorded, so the plan took half a step.")
        case .otherCause: String(localized: "A drink or illness explains the night, so the plan took half a step.")
        case .lowRecovery: String(localized: "Recovery was low, so today's step is smaller.")
        case .poorNight: String(localized: "The night was short or restless, so today's step is smaller.")
        }
    }

    // One formatter per zone and pattern: the plan's rows redraw once a minute, and a new formatter each time
    // is the costliest part of a row. DateFormatter is safe to read from any thread.
    private static let lock = NSLock()
    nonisolated(unsafe) private static var formatters: [String: DateFormatter] = [:]

    static func formatter(_ pattern: String, zone: String) -> DateFormatter {
        lock.lock(); defer { lock.unlock() }
        let key = zone + "|" + pattern
        if let f = formatters[key] { return f }
        let f = DateFormatter()
        f.timeZone = TimeZone(identifier: zone) ?? .current
        f.dateFormat = pattern
        formatters[key] = f
        return f
    }

    static func clock(_ date: Date, zone: String) -> String {
        formatter(AppClock.uses24Hour ? "HH:mm" : "h:mm a", zone: zone).string(from: date)
    }

    static func range(_ item: JetLagCoach.Item, zone: String) -> String {
        "\(clock(item.start, zone: zone)) – \(clock(item.end, zone: zone))"
    }

    /// "Thu 18 Dec", in the zone given.
    static func date(_ date: Date, zone: String) -> String {
        formatter("EEE d MMM", zone: zone).string(from: date)
    }

    static func hours(_ h: Double) -> String {
        let r = (h * 2).rounded() / 2
        return r == r.rounded() ? "\(Int(r))" : String(format: "%.1f", locale: AppLanguage.activeLocale, r)
    }

    /// The text with the space after the hours a no-break one, so "7 h" never splits across lines ("You are in
    /// Tokyo, 7 / h ahead", 18 Dec 2026). The catalog strings stay as they are.
    static func keepingHours(_ text: String, _ hours: String) -> String {
        guard let r = text.range(of: hours + " ") else { return text }
        return text.replacingCharacters(in: r, with: hours + "\u{00A0}")
    }

    /// The place's first part: "Tokyo" from "Tokyo, Japan".
    static func short(_ name: String) -> String { name.components(separatedBy: ",").first ?? name }
}

// MARK: - Destination search (with the place's time zone)

enum NoopJetLagPlaces {
    struct Place: Hashable {
        let name: String
        let zone: String
        /// Where it is, for the weather; Apple's and Open-Meteo's results both carry it.
        var lat: Double? = nil
        var lon: Double? = nil
    }

    /// Apple's place match first (it knows regions: "Lapland, Finland"), then Open-Meteo's towns of that name.
    /// Open-Meteo alone held only towns, so a region like Lapland was missing.
    static func search(_ text: String) async -> [Place] {
        let q = text.trimmingCharacters(in: .whitespaces)
        guard q.count >= 2 else { return [] }
        async let apple = applePlaces(q)
        async let towns = openMeteoPlaces(q)
        var seen = Set<String>()
        return (await apple + towns).filter { seen.insert($0.name).inserted }.prefix(8).map { $0 }
    }

    private static func applePlaces(_ q: String) async -> [Place] {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = q
        // Addresses only: with places of interest on, "Lapland" found an airport in Sweden instead.
        request.resultTypes = [.address]
        guard let response = try? await MKLocalSearch(request: request).start() else { return [] }
        return response.mapItems.compactMap { item in
            guard let zone = item.timeZone?.identifier else { return nil }
            let label = label(item)
            let at: CLLocationCoordinate2D
            if #available(iOS 26.0, *) { at = item.location.coordinate } else { at = item.placemark.coordinate }
            return label.isEmpty ? nil : Place(name: label, zone: zone, lat: at.latitude, lon: at.longitude)
        }
    }

    private static func openMeteoPlaces(_ q: String) async -> [Place] {
        guard var url = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search") else { return [] }
        url.queryItems = [.init(name: "name", value: q), .init(name: "count", value: "8"), .init(name: "format", value: "json")]
        guard let u = url.url, let (data, _) = try? await URLSession.shared.data(from: u),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = obj["results"] as? [[String: Any]] else { return [] }
        return results.compactMap { r in
            guard let name = r["name"] as? String, let zone = r["timezone"] as? String, TimeZone(identifier: zone) != nil else { return nil }
            let label = ([name] + [r["country"] as? String].compactMap { $0 }.filter { $0 != name }).joined(separator: ", ")
            return Place(name: label, zone: zone, lat: r["latitude"] as? Double, lon: r["longitude"] as? Double)
        }
    }

    private static func label(_ item: MKMapItem) -> String {
        let name = item.name ?? ""
        let country: String?
        if #available(iOS 26.0, *) {
            country = item.addressRepresentations?.regionName
        } else {
            country = item.placemark.country
        }
        return ([name] + [country].compactMap { $0 }.filter { !name.contains($0) }).joined(separator: ", ")
    }
}

// MARK: - Reminders

enum NoopJetLagReminders {
    static let prefix = "jetlag-"

    /// One reminder's words, from its item; built on the main actor before iOS gets them.
    static func words(_ r: JetLagCoach.Reminder, in s: JetLagCoach.Schedule) -> (title: String, body: String)? {
        guard s.days.indices.contains(r.day) else { return nil }
        let day = s.days[r.day]
        guard let item = s.days.lazy.flatMap(\.items).first(where: { $0.id == r.itemID }) else { return nil }
        let start = NoopJetLagText.clock(item.start, zone: day.zone), end = NoopJetLagText.clock(item.end, zone: day.zone)
        switch r.kind {
        case .planStart:
            return (String(localized: "Your jet lag plan starts"),
                    String(localized: "First step at \(start): \(NoopJetLagText.title(item.kind))."))
        case .windDown:
            return (String(localized: "Time to wind down"), String(localized: "Dim the lights. Sleep at \(start)."))
        case .seekLight:
            let title = item.inFlight ? String(localized: "Bright screen or seat light soon")
                : item.dark == true ? String(localized: "Bright indoor light soon") : String(localized: "Bright light soon")
            return (title, String(localized: "From \(start) to \(end), at least \(item.minutesPerHour ?? JetLagCoach.lightMinutesPerHour) minutes in every hour."))
        case .avoidLight:
            return item.inFlight
                ? (String(localized: "Eye mask soon"), String(localized: "From \(start) to \(end).") )
                : (String(localized: "Keep light dim soon"), item.dark == false ? String(localized: "From \(start) to \(end). Sunglasses outside.")
                    : String(localized: "From \(start) to \(end). Screens low, lamps dim."))
        case .melatonin:
            return (String(localized: "Melatonin window soon"), String(localized: "From \(start) to \(end), if you chose to use it."))
        case .caffeineCutoff:
            return (String(localized: "Last coffee now"), String(localized: "Caffeine after this keeps you up tonight."))
        }
    }

    /// Replaces the pending jet lag reminders with `requests` (empty: none). Local notifications at absolute
    /// times, so they work in flight mode and across time zones. The plan already keeps the quiet hours of each day's
    /// own zone (`JetLagCoach.reminders`).
    static func replace(with requests: [(id: String, at: Date, title: String, body: String)], now: Date = Date()) {
        let desk = NoticeDesk.shared
        UNUserNotificationCenter.current().getPendingNotificationRequests { pending in
            // The desk's own, and any an earlier version gave iOS directly.
            desk.remove(Array(Set(pending.map(\.identifier).filter { $0.hasPrefix(prefix) }).union(desk.ids(prefix: prefix))),
                        keepingMoved: !requests.isEmpty)
            for r in requests where r.at > now {
                let content = UNMutableNotificationContent()
                content.title = r.title
                content.body = r.body
                content.sound = .default
                content.opens("jetlag")
                let trigger = UNTimeIntervalNotificationTrigger(timeInterval: r.at.timeIntervalSince(now), repeats: false)
                desk.add(UNNotificationRequest(identifier: prefix + r.id, content: content, trigger: trigger), at: r.at,
                         .suggestion(rank: 1, usefulFor: 30 * 60, keepsOwnQuiet: true))
            }
        }
    }
}

// MARK: - The model

@MainActor
@Observable
final class NoopJetLagModel {
    static let shared = NoopJetLagModel()
    private(set) var record: JetLagTripRecord?
    /// The schedule, built once per change of its inputs (`Inputs`), never per draw.
    private(set) var schedule: JetLagCoach.Schedule? { didSet { scheduleRevision &+= 1 } }
    /// Counts the schedule's changes, so the reminders can tell a new schedule without comparing it.
    @ObservationIgnored private var scheduleRevision = 0

    /// What the schedule is built from. A reload with the same inputs (most of the syncs of a day) builds nothing.
    private struct Inputs: Equatable {
        var record: JetLagTripRecord
        var nights: Int
        var lastSleepEnd: Int?
        var recovery: Double?
        var caffeine: [Date]
        var illness: Bool
        /// A planned night is read some hours after its wake: the hour lets it be read without a new sync.
        var hour: Int
    }
    @ObservationIgnored private var built: Inputs?
    /// The reminders last handed to iOS; the same list is not handed again.
    @ObservationIgnored private var scheduled: [JetLagCoach.Reminder]?
    /// What `scheduled` was worked out from, and its first reminder's time: the list stands until one of them moves.
    @ObservationIgnored private var remindedBasis: JetLagTrips.ReminderBasis?
    @ObservationIgnored private var remindedFirstFire: Date?
    /// The stored trip's bytes and what they decode to: decoded again only when the bytes changed.
    @ObservationIgnored private var tripData: Data?
    @ObservationIgnored private var tripStored: JetLagTripRecord?
    /// The caffeine log as last read and its times in order: sorted again only when the log changed.
    @ObservationIgnored private var intakesRead: [CaffeineIntake]?
    @ObservationIgnored private var caffeineTimes: [Date] = []
    /// `--noop-auto-shots` only: a trip held in memory for the walk's picture. Never saved, no reminders.
    @ObservationIgnored private var demo: JetLagTripRecord?

    @ObservationIgnored private var reloading = false
    @ObservationIgnored private var reloadAgain = false

    /// Today calls this on every sync and every return: a value is written only when it changed, so its readers
    /// redraw only then. A call that comes while one runs makes the running one go once more, so two never build
    /// at the same time.
    func reload(repo: Repository) async {
        guard !reloading else { reloadAgain = true; return }
        reloading = true
        defer { reloading = false }
        repeat {
            reloadAgain = false
            await reloadOnce(repo: repo)
        } while reloadAgain
    }

    private func reloadOnce(repo: Repository) async {
        let loaded = demo ?? storedTrip()
        if loaded != record { record = loaded }
        guard let record else {
            if schedule != nil { schedule = nil }
            built = nil
            remind(nil)
            share(nil, nil)
            await readTravel(repo: repo)
            return
        }
        if demo != nil {
            let next = JetLagCoach.schedule(trip: record.trip, baseline: record.baseline)
            if next != schedule { schedule = next }
            return
        }
        let level = AppModel.shared?.illnessSignal?.level
        let intakes = CaffeineLogStore.shared.intakes
        if intakes != intakesRead {
            intakesRead = intakes
            caffeineTimes = intakes.map(\.at).sorted()
        }
        let caffeine = caffeineTimes
        let inputs = Inputs(record: record, nights: repo.sleeps.count, lastSleepEnd: repo.sleeps.lazy.map(\.endTs).max(),
                            recovery: repo.days.last?.recovery, caffeine: caffeine,
                            illness: level == .raised || level == .alreadyUnwell,
                            hour: Int(Date().timeIntervalSince1970 / 3600))
        if inputs != built || schedule == nil {
            let next = await repo.jetLagSchedule(record, caffeine: caffeine, illnessNow: inputs.illness)
            built = inputs
            if next != schedule { schedule = next }
        }
        if let schedule {
            let current = JetLagTrips.isCurrent(schedule) ? schedule : nil
            remind(current)
            share(current, record)
            noticeOnLocalTime(record, schedule)
        }
        await readTravel(repo: repo)
    }

    /// "Jet lag, day 3 of about 6" on the Recovery and Sleep pages; nil off a trip.
    private(set) var tripDay: TripDay?
    struct TripDay: Equatable { var day: Int; var about: Int }

    /// Hands the current plan to the rest of Aura (step C): the alarm, bedtime, caffeine and the illness check read
    /// its effect, the score pages its day; then the Live Activity (step D). The alarm is armed again only when the
    /// plan's sleeps moved.
    private func share(_ s: JetLagCoach.Schedule?, _ record: JetLagTripRecord?) {
        let now = Date()
        if JetLagTrips.setEffect(s.flatMap(JetLagTrips.effect)) { AppModel.shared?.applySmartAlarm() }
        let day = s.flatMap { s in record.flatMap { JetLagTrips.tripDay(s, trip: $0.trip, at: now) } }.map { TripDay(day: $0.day, about: $0.about) }
        if day != tripDay { tripDay = day }
        NoopJetLagLiveActivity.shared.update(s, record: record, now: now)
    }

    /// The stored trip, decoded again only when its stored bytes changed (a save, a restore).
    private func storedTrip() -> JetLagTripRecord? {
        let data = UserDefaults.standard.data(forKey: JetLagTrips.storageKey)
        if data != tripData {
            tripData = data
            tripStored = JetLagTrips.decode(data)
        }
        return tripStored
    }

    /// The reminders of the whole remaining plan, the first `JetLagTrips.maxReminders` by time, in the quiet hours
    /// of Settings; nothing when there is no current plan. Worked out again only when the schedule or the quiet
    /// hours changed or the first reminder fired (`JetLagTrips.remindersDue`); handed to iOS only when the list changed.
    private func remind(_ s: JetLagCoach.Schedule?) {
        let quietHours = JetLagTrips.quietHours()
        let basis = JetLagTrips.ReminderBasis(schedule: s == nil ? nil : scheduleRevision, quiet: quietHours)
        let now = Date()
        guard JetLagTrips.remindersDue(basis, last: remindedBasis, firstFire: remindedFirstFire, now: now) else { return }
        remindedBasis = basis
        let list = s.map { JetLagTrips.pending($0, now: now, quiet: quietHours) } ?? []
        remindedFirstFire = list.first?.fire
        guard list != scheduled else { return }
        scheduled = list
        let requests: [(id: String, at: Date, title: String, body: String)] = s.map { s in
            list.compactMap { r in
                NoopJetLagReminders.words(r, in: s).map { (id: "\(r.kind.rawValue)-\(r.itemID)", at: r.fire, title: $0.title, body: $0.body) }
            }
        } ?? []
        NoopJetLagReminders.replace(with: requests)
    }

    /// Kept out of the standard store: the trip (by its creation second) the "on local time" notice went out for.
    static let onLocalNoticedKey = "noop.jetlag.onLocalNoticed"

    /// "You are on local time", once per trip, when two measured nights in a row held on local time.
    private func noticeOnLocalTime(_ record: JetLagTripRecord, _ s: JetLagCoach.Schedule) {
        guard s.onLocalTimeDay != nil else { return }
        let trip = Int(record.created.timeIntervalSince1970)
        guard Self.quiet.object(forKey: Self.onLocalNoticedKey) as? Int != trip else { return }
        Self.quiet.setIfChanged(trip, forKey: Self.onLocalNoticedKey)
        let dest = NoopJetLagText.short(record.trip.destName)
        Self.notify(id: "travel-on-local", title: String(localized: "You are on local time"),
                    body: String(localized: "Your sleep held on \(dest) time two nights in a row."))
    }

    /// The two questions after the trip, answered (1 to 5 each) or skipped. Kept with the trip.
    func answerFeedback(felt: Int, followed: Int) {
        guard demo == nil, var r = record else { return }
        r.feedback = JetLagCoach.TripFeedback(felt: felt, followed: followed, answered: Date())
        JetLagTrips.save(r)
    }

    func skipFeedback() {
        guard demo == nil, var r = record else { return }
        r.feedbackSkipped = true
        JetLagTrips.save(r)
    }

    func end(repo: Repository) {
        guard demo == nil else { return }
        // Ending a trip answers the change it was for: the travel card does not ask about it again.
        if let newest = zones.last { Self.quiet.setIfChanged(Int(newest.since), forKey: Self.answeredKey) }
        JetLagTrips.save(nil)
        Task { await reload(repo: repo) }
    }

    // MARK: The walk's picture

    /// `--noop-auto-shots`: a trip to Tokyo (New York when the phone keeps Tokyo's clock) that left 30 hours ago,
    /// from a wearer who sleeps 23:00 to 07:00, held in memory only: the stored trip, its reminders and the zone
    /// bookkeeping stay as they are.
    func showDemo() {
        guard let r = Self.demoRecord(now: Date()) else { return }
        // The reload after the picture must build the stored trip's schedule again, not keep this one.
        built = nil
        demo = r
        record = r
        schedule = JetLagCoach.schedule(trip: r.trip, baseline: r.baseline)
    }

    /// The walk's trip (see `showDemo`); also drives the Live Activity under `--noop-jetlag-live`.
    static func demoRecord(now: Date) -> JetLagTripRecord? {
        let home = currentZone()
        let tokyo = !TravelZones.sameClock(home.identifier, "Asia/Tokyo", at: now)
        var cal = Calendar(identifier: .gregorian); cal.timeZone = home
        let lastWake = cal.date(bySettingHour: 7, minute: 0, second: 0, of: now.addingTimeInterval(-2 * 86_400)) ?? now
        let nights = (0..<14).map { back -> JetLagCoach.Night in
            let end = lastWake.addingTimeInterval(-Double(back) * 86_400)
            return JetLagCoach.Night(start: end.addingTimeInterval(-8 * 3600), end: end, efficiency: 0.9)
        }
        guard let baseline = JetLagCoach.baseline(nights: nights, home: home) else { return nil }
        let departure = now.addingTimeInterval(-30 * 3600)
        let trip = JetLagCoach.Trip(homeZone: home.identifier, destZone: tokyo ? "Asia/Tokyo" : "America/New_York",
                                    destName: tokyo ? String(localized: "Tokyo, Japan") : String(localized: "New York, United States"),
                                    departure: departure, arrival: departure.addingTimeInterval(13 * 3600),
                                    destBedMinute: 23 * 60, destWakeMinute: 7 * 60, pace: .balanced, preDays: 0,
                                    homePlace: DayWeather.place.map { JetLagCoach.Place(latitude: $0.lat, longitude: $0.lon) },
                                    destPlace: tokyo ? JetLagCoach.Place(latitude: 35.68, longitude: 139.69)
                                                     : JetLagCoach.Place(latitude: 40.71, longitude: -74.01))
        return JetLagTripRecord(trip: trip, baseline: baseline, created: now)
    }

    /// The walk's picture is taken: back to the stored trip.
    func endDemo(repo: Repository) {
        guard demo != nil else { return }
        demo = nil
        Task { await reload(repo: repo) }
    }

    // MARK: Travel noticed

    /// The phone's time zone history, oldest first (`TravelZones`).
    private(set) var zones: [TimeZoneRow] = []
    /// A change of 3 h or more that no trip covers and the wearer has not answered: Today's travel card.
    private(set) var offer: TravelZones.Change?
    /// The offer brought the phone back to the zone the wearer lives in: the card reads as coming home.
    private(set) var offerHome = false
    /// Set when the travel card opens the setup: it starts filled in from this change.
    var prefill: TravelZones.Change?
    @ObservationIgnored private var noting = false
    @ObservationIgnored private var noteAgain = false

    /// The `since` of the newest change already acted on (its notification, or the plan home started).
    static let handledKey = "noop.jetlag.zoneHandled"
    /// The `since` of the change the wearer answered: "Not now", a plan built from it, or the trip ended.
    static let answeredKey = "noop.jetlag.zoneAnswered"
    /// The local day Today's card was hidden for ("Hide").
    static let hiddenKey = "noop.jetlag.hiddenDay"
    /// Bookkeeping no view reads, kept out of the standard store so a write redraws nothing. Opened once per process.
    nonisolated static let quiet = UserDefaults.bookkeeping(moving: [onLocalNoticedKey, handledKey, answeredKey, hiddenKey])
    /// The day Today's card is hidden for. Held here, so Today redraws when it is hidden: the bookkeeping store
    /// tells no view.
    private(set) var hiddenDay = NoopJetLagModel.quiet.string(forKey: NoopJetLagModel.hiddenKey)

    func hideToday() {
        let day = Repository.localDayKey(Date())
        Self.quiet.setIfChanged(day, forKey: Self.hiddenKey)
        if hiddenDay != day { hiddenDay = day }
    }

    /// The zone the phone is in now. `--noop-fake-zone <identifier>` sets the app's zone at launch.
    static func currentZone() -> TimeZone {
        // The fake sets the app's default zone; `TimeZone.current` stays the system's, so the default is read here.
        if CommandLine.arguments.contains("--noop-fake-zone") { return NSTimeZone.default }
        // The system zone is cached by the process; read it fresh after a change made while Aura was away.
        NSTimeZone.resetSystemTimeZone()
        return TimeZone.current
    }

    /// At start, on every return and when iOS says the zone changed: writes the zone into the history and, once
    /// the nights are loaded, reads what the change means. No timer, no polling.
    func noteZone(repo: Repository) async {
        // A call that comes while one runs (iOS's notice during the return) makes the running one read again.
        guard !noting else { noteAgain = true; return }
        noting = true
        defer { noting = false }
        repeat {
            noteAgain = false
            let zone = Self.currentZone()
            // The store appends only a new zone. With the history held, the same zone needs no write transaction
            // behind the strap sync's writes; the first call of a process reads the store.
            if TravelZones.endsIn(zones, identifier: zone.identifier) { continue }
            guard let history = await repo.recordTimeZone(zone) else { return }
            if history != zones { zones = history }
        } while noteAgain
        // Before the nights load, Today's own reload reads the change.
        if repo.loaded { await reload(repo: repo) }
    }

    /// What the newest zone change means, once per change: the plan home starts by itself, or the wearer hears
    /// of the trip; then the travel card's state.
    private func readTravel(repo: Repository) async {
        if zones.isEmpty, let history = await repo.recordTimeZone(Self.currentZone()), history != zones { zones = history }
        guard let newest = zones.last else { return }
        let fresh = Self.quiet.object(forKey: Self.handledKey) as? Int != Int(newest.since)
        if fresh, newest.since > 0 {
            Self.quiet.setIfChanged(Int(newest.since), forKey: Self.handledKey)
            if let record, let schedule, record.trip.homeward != true, JetLagTrips.isCurrent(schedule),
               TravelZones.returnedHome(zones, homeZone: record.trip.homeZone, after: record.trip.departure) {
                startHome(record, schedule, at: Date(timeIntervalSince1970: TimeInterval(newest.since)))
                await reload(repo: repo)
                return
            }
        }
        let next = travelOffer()
        let home = next.map { TravelZones.comesHome($0, history: zones) } ?? false
        if next != offer { offer = next }
        if home != offerHome { offerHome = home }
        if fresh, let next, TravelZones.announces(next, now: Date()) {
            Self.notify(id: "travel-zone", title: Self.offerTitle(next, home: home),
                        body: home ? String(localized: "Open Aura for a plan that brings your body clock back to home time.")
                                   : String(localized: "Open Aura for a plan that moves your body clock to the time there."))
        }
    }

    /// The newest 3 h+ change of the last three weeks, unless answered or already covered by the current trip's clock.
    private func travelOffer() -> TravelZones.Change? {
        guard let change = TravelZones.latestChange(zones), TravelZones.offers(change, now: Date()),
              Self.quiet.object(forKey: Self.answeredKey) as? Int != Int(change.to.since) else { return nil }
        if let record, let schedule, JetLagTrips.isCurrent(schedule),
           TravelZones.sameClock(record.trip.destZone, change.to.identifier, at: change.at) { return nil }
        return change
    }

    /// The phone is home again during a trip: the plan home from the same trip, from where the clock is now.
    private func startHome(_ record: JetLagTripRecord, _ schedule: JetLagCoach.Schedule, at: Date) {
        let leg = JetLagCoach.returnLeg(outbound: record.trip, homeBaseline: record.baseline, schedule: schedule, at: at)
        JetLagTrips.save(JetLagTripRecord(trip: leg.trip, baseline: leg.baseline, created: Date()))
        Self.notify(id: "travel-home", title: String(localized: "Welcome back to \(leg.trip.destName)"),
                    body: String(localized: "Aura started your plan home. Open it for today's light and sleep."))
    }

    /// Back in the zone the wearer lives in with no trip built: the plan back from the trip the zone history
    /// implies (`JetLagCoach.impliedTrip`), read against the nights slept there. False when the nights before the
    /// trip are too few for a baseline; the setup then opens empty.
    func planWayBack(_ change: TravelZones.Change, repo: Repository) async -> Bool {
        guard let home = TravelZones.livesIn(zones), let homeZone = TimeZone(identifier: home.identifier),
              let probe = repo.jetLagBaseline(before: Date(timeIntervalSince1970: TimeInterval(change.from.since)), home: homeZone)
        else { return false }
        // The usual sleep stops at the flight out, as for a trip built before it.
        var out = JetLagCoach.impliedTrip(home: home.identifier, homecoming: change, baseline: probe)
        guard let baseline = repo.jetLagBaseline(before: out.departure, home: homeZone) else { return false }
        out = JetLagCoach.impliedTrip(home: home.identifier, homecoming: change, baseline: baseline)
        out.homePlace = DayWeather.place.map { JetLagCoach.Place(latitude: $0.lat, longitude: $0.lon) }
        let schedule = await repo.jetLagSchedule(JetLagTripRecord(trip: out, baseline: baseline, created: Date()), now: change.at)
        let leg = JetLagCoach.returnLeg(outbound: out, homeBaseline: baseline, schedule: schedule, at: change.at)
        Self.quiet.setIfChanged(Int(change.to.since), forKey: Self.answeredKey)
        offer = nil
        JetLagTrips.save(JetLagTripRecord(trip: leg.trip, baseline: leg.baseline, created: Date()))
        return true
    }

    /// "You are in Tokyo, 7 h ahead", or "Back in Athens" when the phone came back to the zone the wearer lives in.
    static func offerTitle(_ change: TravelZones.Change, home: Bool) -> String {
        let city = TravelZones.city(change.to.identifier), hours = NoopJetLagText.hours(abs(change.hours))
        if home { return String(localized: "Back in \(city)") }
        return NoopJetLagText.keepingHours(change.hours > 0 ? String(localized: "You are in \(city), \(hours) h ahead")
                                                            : String(localized: "You are in \(city), \(hours) h behind"), hours)
    }

    /// "Not now" on the travel card: this change is not asked about again.
    func answerOffer() {
        guard let offer else { return }
        Self.quiet.setIfChanged(Int(offer.to.since), forKey: Self.answeredKey)
        self.offer = nil
    }

    /// One notification, only when notifications are allowed for Aura; never asks for the permission.
    nonisolated private static func notify(id: String, title: String, body: String) {
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            guard settings.authorizationStatus == .authorized else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            // Each one names the plan: the travel offer, the plan home, being on local time.
            content.opens("jetlag")
            center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
        }
    }
}

// MARK: - Today's card

struct NoopJetLagStackCard: View {
    let model: NoopJetLagModel
    let open: () -> Void

    static func shows(_ model: NoopJetLagModel, now: Date = Date()) -> Bool {
        guard let schedule = model.schedule, JetLagTrips.isCurrent(schedule, now: now) else { return false }
        return model.hiddenDay != Repository.localDayKey(now)
    }

    var body: some View {
        if let schedule = model.schedule, let record = model.record {
            // Advice for the hour: the line changes as the day goes (light, nap, coffee cut-off, dim, bed), once a minute.
            TimelineView(.everyMinute) { ctx in
                let line = NoopJetLagAdvice.now(schedule, at: ctx.date)
                let meter = NoopJetLagAdvice.meterLine(schedule, record, at: ctx.date)
                NoopNoticeCard(tint: line.kind.map(NoopJetLagText.tint) ?? NoopJetLagTone.tint,
                               eyebrow: NoopJetLagAdvice.eyebrow(schedule, record, at: ctx.date),
                               title: line.title,
                               message: meter.isEmpty ? line.detail : line.detail + ". " + meter,
                               decline: "Hide",
                               accept: "Open",
                               onDecline: {
                                   NoopHaptics.play(.cancel)
                                   model.hideToday()
                               },
                               onAccept: open, onOpen: open,
                               card: .jetLagStep(symbol: line.kind.map(NoopJetLagText.symbol))) {
                    Image(systemName: line.kind.map(NoopJetLagText.symbol) ?? "airplane")
                }
            }
        }
    }
}

/// The phone moved 3 h or more and no trip covers it: one line, a plan filled in from the two
/// zones, or "Not now" for this change. Back in the zone the wearer lives in, it reads as coming home and plans the
/// way back from the nights away.
struct NoopTravelOfferCard: View {
    let model: NoopJetLagModel
    let change: TravelZones.Change
    let home: Bool
    @Environment(Repository.self) private var repo

    var body: some View {
        NoopNoticeCard(tint: NoopJetLagTone.tint,
                       eyebrow: String(localized: "Jet lag"),
                       title: NoopJetLagModel.offerTitle(change, home: home),
                       message: home
                           ? String(localized: "Your body clock may still be on \(TravelZones.city(change.from.identifier)) time. Aura can plan the way back from your nights there.")
                           : String(localized: "Aura can plan your light and sleep from your nights at home, so your body clock catches up."),
                       decline: "Not now",
                       accept: "Plan it",
                       onDecline: {
                           NoopHaptics.play(.cancel)
                           model.answerOffer()
                       },
                       onAccept: plan, onOpen: plan, card: .travelOffer(home: home)) {
            Image(systemName: home ? "house.fill" : "airplane")
        }
    }

    private func plan() {
        guard home else {
            model.prefill = change
            NotificationCenter.default.post(name: .noopOpenJetLag, object: nil)
            return
        }
        Task {
            // Too few nights before the trip for a plan back: the setup opens, empty.
            _ = await model.planWayBack(change, repo: repo)
            NotificationCenter.default.post(name: .noopOpenJetLag, object: nil)
        }
    }
}

// MARK: - The plan

struct NoopJetLagSheet: View {
    let close: () -> Void
    private let model = NoopJetLagModel.shared
    @Environment(Repository.self) private var repo
    @State private var confirmingEnd = false
    /// The items whose reason is open. Closed by default: a day reads as what to do and when.
    @State private var opened: Set<String> = []
    /// Later days that are unfolded. Only today is open: the sheet answers "what do I do now".
    @State private var unfolded: Set<Int> = []
    /// The two questions after the trip; 0 is not answered yet.
    @State private var felt = 0
    @State private var followed = 0

    var body: some View {
        Group {
            if let schedule = model.schedule, let record = model.record, !Self.forcesSetup, model.prefill == nil {
                planView(schedule, record)
            } else {
                NoopJetLagSetup(close: close)
            }
        }
        .task { await model.reload(repo: repo) }
    }

    /// `--noop-jetlag-setup`: the setup even with a trip planned, for checking it (Debug only).
    private static var forcesSetup: Bool {
        #if DEBUG
        CommandLine.arguments.contains("--noop-jetlag-setup")
        #else
        false
        #endif
    }

    private func planView(_ s: JetLagCoach.Schedule, _ record: JetLagTripRecord) -> some View {
        let dest = NoopJetLagText.short(record.trip.destName)
        let destZone = TimeZone(identifier: record.trip.destZone) ?? .current
        return ScrollView {
            // A minute is the finest the plan moves: everything live redraws once a minute, no more.
            TimelineView(.everyMinute) { ctx in
                // The day lived: after midnight and before its sleep ends it is still the evening's day.
                let today = JetLagCoach.livingDay(s, at: ctx.date)
                VStack(alignment: .leading, spacing: NoopSpace.m) {
                    nowHero(s, record, dest: dest, zone: destZone, at: ctx.date)
                    if s.mode == .homeTime { homeTimeCard }
                    if s.onLocalTimeDay != nil { onLocalCard(dest: dest) }
                    if JetLagTrips.asksFeedback(record, s, now: ctx.date) { feedbackCard }
                    if let today { todayCard(s.days[today], schedule: s, dest: dest, at: ctx.date) }
                    upcoming(s, after: today ?? (s.days.last.map { ctx.date >= $0.start } == true ? s.days.count : -1), dest: dest)
                    Text("Built from published sleep science and your own nights. Not medical advice, and not clinically tested.")
                        .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopQuietInk())
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, NoopSpace.s)
                    NoopActionButton(title: "End this trip", systemImage: "xmark", variant: .secondary) { confirmingEnd = true }
                }
            }
            .padding(.horizontal, NoopSpace.l)
            .padding(.bottom, NoopSpace.xxl)
        }
        .noopSheetHeader { NoopSheetHeader(title: String(localized: "Jet lag · \(dest)")) { close() } }
        .background {
            TimelineView(.everyMinute) { ctx in
                NoopJetLagSky(zone: destZone, date: ctx.date, showsBody: false).overlay(Color.black.opacity(0.4))
            }
            .ignoresSafeArea()
        }
        .confirmationDialog("End this trip?", isPresented: $confirmingEnd) {
            Button("End trip", role: .destructive) { model.end(repo: repo) }
        } message: { Text("The plan and its reminders stop. Your sleep data stays.") }
    }

    // MARK: Now

    /// The top of the plan: the destination's sky and time, what to do this minute in one large line, then the
    /// meter: hours still to go along the plan's way, the day local time is expected, and how sure that is.
    private func nowHero(_ s: JetLagCoach.Schedule, _ record: JetLagTripRecord, dest: String, zone: TimeZone, at now: Date) -> some View {
        let line = NoopJetLagAdvice.now(s, at: now)
        let meter = JetLagCoach.meter(s, at: now)
        return VStack(alignment: .leading, spacing: NoopSpace.s) {
            HStack(alignment: .firstTextBaseline) {
                Text(dest).font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(.white.opacity(0.9))
                Spacer()
                Text("\(NoopJetLagOffset.clock(zone, at: now)) there").font(NoopHTMLFont.sans(NoopType.caption, weight: .medium))
                    .foregroundStyle(.white.opacity(0.8)).monospacedDigit()
            }
            HStack(alignment: .center, spacing: NoopSpace.s) {
                if let kind = line.kind {
                    Image(systemName: NoopJetLagText.symbol(kind))
                        .font(.system(size: 18, weight: .semibold)).foregroundStyle(NoopHTMLColor.canvas)
                        .frame(width: 40, height: 40).background(NoopJetLagText.tint(kind), in: Circle())
                        .contentTransition(.symbolEffect(.replace))
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(line.title).font(NoopHTMLFont.outfit(NoopType.title2, weight: .medium)).foregroundStyle(.white)
                        .fixedSize(horizontal: false, vertical: true)
                        .contentTransition(.opacity)
                    Text(line.detail).font(NoopHTMLFont.sans(NoopType.footnote, weight: .medium)).foregroundStyle(.white.opacity(0.85))
                        .monospacedDigit()
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.top, NoopSpace.xs)
            if let meter {
                NoopJetLagFlightArc(progress: meter.legHours > 0 ? min(1, max(0, 1 - meter.toGo / meter.legHours)) : 1,
                                    from: record.trip.homeward == true ? TravelZones.city(record.trip.homeZone) : String(localized: "travel.home", defaultValue: "Home", comment: "Where the trip started: the home city, not the home screen"),
                                    to: meter.reached ? dest : String(localized: "\(NoopJetLagText.hours(meter.toGo)) h to go"))
                    .padding(.top, NoopSpace.xs)
                VStack(alignment: .leading, spacing: 2) {
                    Text(NoopJetLagAdvice.byLine(meter, dest: dest))
                        .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(.white)
                    if !meter.reached, meter.onLocalBy != nil {
                        Text(meter.spreadDays <= 1
                             ? String(localized: "Give or take a day: your body clock is an estimate from your sleep.")
                             : String(localized: "Give or take \(meter.spreadDays) days: your body clock is an estimate from your sleep."))
                            .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(.white.opacity(0.8))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .padding(NoopSpace.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            NoopJetLagSky(zone: zone, date: now, showsBody: false).clipShape(NoopJetLagGlass.shape)
        }
        .overlay(NoopJetLagGlass.shape.strokeBorder(.white.opacity(0.14), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.3), radius: 16, y: 8)
        .accessibilityElement(children: .combine)
    }

    /// A stay under three days: the body stays on home time, and the plan is for staying alert.
    private var homeTimeCard: some View {
        resultRow(symbol: "house.fill", tint: NoopJetLagTone.tint,
                  title: String(localized: "Short stay: your body stays on home time"),
                  detail: String(localized: "Moving your clock for under three days would leave it half way when you fly home. The plan keeps you alert instead: when to sleep, nap and stop coffee."))
    }

    private func onLocalCard(dest: String) -> some View {
        resultRow(symbol: "checkmark.seal.fill", tint: NoopHTMLColor.green,
                  title: String(localized: "On \(dest) time"),
                  detail: String(localized: "Two measured nights in a row within an hour of \(dest) time."))
    }

    private func resultRow(symbol: String, tint: Color, title: String, detail: String) -> some View {
        HStack(spacing: NoopSpace.s) {
            Image(systemName: symbol).font(.system(size: 22)).foregroundStyle(tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text(detail).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(NoopSpace.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(NoopJetLagGlass(tint: tint))
    }

    // MARK: After the trip

    /// Two questions, once, after the last day; skippable. Kept with the trip; nothing reads them yet.
    private var feedbackCard: some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            Text("How did the trip go?").font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
            scale(String(localized: "How hard were the first days?"), $felt,
                  low: String(localized: "Not at all"), high: String(localized: "Very hard"))
            scale(String(localized: "How much of the plan could you follow?"), $followed,
                  low: String(localized: "None"), high: String(localized: "All of it"))
            HStack(spacing: NoopSpace.s) {
                NoopActionButton(title: "Skip", variant: .secondary, size: .medium) { model.skipFeedback() }
                NoopActionButton(title: "Save", size: .medium, enabled: felt > 0 && followed > 0) {
                    NoopHaptics.play(.save)
                    model.answerFeedback(felt: felt, followed: followed)
                }
            }
        }
        .padding(NoopSpace.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(NoopJetLagGlass(tint: NoopJetLagTone.tint))
    }

    private func scale(_ question: String, _ value: Binding<Int>, low: String, high: String) -> some View {
        VStack(alignment: .leading, spacing: NoopSpace.xs) {
            Text(question).font(NoopHTMLFont.sans(NoopType.footnote, weight: .medium)).foregroundStyle(NoopHTMLColor.inkSoft)
                .fixedSize(horizontal: false, vertical: true)
            NoopTabs(options: (1...5).map { ("\($0)", $0) }, selection: value)
            HStack { Text(low); Spacer(); Text(high) }
                .font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopQuietInk())
        }
    }

    // MARK: Today

    private func todayCard(_ day: JetLagCoach.PlanDay, schedule: JetLagCoach.Schedule, dest: String, at now: Date) -> some View {
        let started = now >= day.start
        return VStack(alignment: .leading, spacing: NoopSpace.s) {
            HStack(alignment: .firstTextBaseline) {
                Text(started ? String(localized: "Today") : String(localized: "Starts \(NoopJetLagText.date(day.start, zone: day.zone))"))
                    .font(NoopHTMLFont.outfit(NoopType.title3, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
                Spacer()
                Text("Day \(day.index + 1) of \(schedule.days.count)").font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.copy)
            }
            dayDetail(day, schedule: schedule, dest: dest, at: now)
        }
        .padding(NoopSpace.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(NoopJetLagGlass(tint: NoopJetLagTone.tint))
    }

    /// A day's lines, strip and items: the same on today's card and on an unfolded later day.
    @ViewBuilder
    private func dayDetail(_ day: JetLagCoach.PlanDay, schedule: JetLagCoach.Schedule, dest: String, at now: Date) -> some View {
        if let dark = day.darkUntil {
            Label(String(localized: "If you wake early, keep it dark until \(NoopJetLagText.clock(dark, zone: day.zone))"), systemImage: "moon.fill")
                .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.night)
                .fixedSize(horizontal: false, vertical: true)
        }
        NoopJetLagDayStrip(day: day, now: now)
        if let reason = day.reason {
            Label(NoopJetLagText.reason(reason), systemImage: "arrow.triangle.2.circlepath")
                .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.warm)
                .fixedSize(horizontal: false, vertical: true)
        }
        if let late = day.lateCaffeine.last {
            Label(String(localized: "Coffee at \(NoopJetLagText.clock(late, zone: day.zone)) was after the cut-off; it may keep you up tonight."),
                  systemImage: "cup.and.saucer")
                .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.warm)
                .fixedSize(horizontal: false, vertical: true)
        }
        // "Light does not matter" shows only while it is the line at the top, so that line is always a row here.
        let lead = JetLagCoach.current(schedule, at: now)?.item.id
        VStack(spacing: 2) {
            ForEach(day.items.filter { $0.kind != .anyLight || $0.id == lead }) { item in
                itemRow(item, day: day, direction: day.direction == .none ? (schedule.legs.first?.direction ?? .none) : day.direction,
                        dest: dest, at: now)
            }
        }
    }

    // MARK: Later days, folded

    @ViewBuilder
    private func upcoming(_ s: JetLagCoach.Schedule, after today: Int, dest: String) -> some View {
        let later = s.days.filter { $0.index > today }
        if !later.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                NoopSectionLabel("Coming up").padding(.horizontal, NoopSpace.m).padding(.top, NoopSpace.m).padding(.bottom, NoopSpace.xs)
                ForEach(Array(later.enumerated()), id: \.element.id) { i, day in
                    if i > 0 { Divider().overlay(Color.white.opacity(0.08)).padding(.leading, NoopSpace.m) }
                    laterDay(day, schedule: s, dest: dest)
                }
            }
            .padding(.bottom, NoopSpace.xs)
            .modifier(NoopJetLagGlass())
        }
    }

    private func laterDay(_ day: JetLagCoach.PlanDay, schedule: JetLagCoach.Schedule, dest: String) -> some View {
        let open = unfolded.contains(day.index)
        let light = day.items.first { $0.kind == .seekLight }
        let bed = JetLagCoach.sleepSpan(day)
        let summary = [light.map { String(localized: "Light \(NoopJetLagText.clock($0.start, zone: day.zone))") },
                       bed.map { String(localized: "Bed \(NoopJetLagText.clock($0.start, zone: day.zone))") }]
            .compactMap { $0 }.joined(separator: " · ")
        return VStack(alignment: .leading, spacing: NoopSpace.s) {
            Button {
                withAnimation(NoopMotion.reveal) {
                    if open { unfolded.remove(day.index) } else { unfolded.insert(day.index) }
                }
            } label: {
                HStack(spacing: NoopSpace.s) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(NoopJetLagText.date(day.start, zone: day.zone)).font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                        Text(summary).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy).monospacedDigit()
                    }
                    Spacer()
                    Text("Day \(day.index + 1)").font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopQuietInk())
                    Image(systemName: "chevron.down").font(.system(size: 12, weight: .semibold)).foregroundStyle(NoopQuietInk())
                        .rotationEffect(.degrees(open ? 180 : 0))
                }
                .frame(minHeight: 52)
                .contentShape(Rectangle())
            }
            .buttonStyle(NoopHTMLPressStyle())
            if open {
                VStack(alignment: .leading, spacing: NoopSpace.s) {
                    dayDetail(day, schedule: schedule, dest: dest, at: .distantPast)
                }
                .padding(.bottom, NoopSpace.s)
                .transition(.opacity)
            }
        }
        .padding(.horizontal, NoopSpace.m)
    }

    // MARK: An item

    /// Icon, name and time. The item under way now is lit; past ones fade; the reason opens on a tap.
    private func itemRow(_ item: JetLagCoach.Item, day: JetLagCoach.PlanDay, direction: JetLagCoach.Direction, dest: String, at now: Date) -> some View {
        let isNow = item.start <= now && now < item.end
        let past = item.end <= now
        let tint = NoopJetLagText.tint(item.kind)
        let title = item.kind == .seekLight && item.dark == true && !item.inFlight
            ? String(localized: "Bright indoor light") : NoopJetLagText.title(item.kind)
        // A nap's span is the window it may fall in, not its length: its cap is a caption under the title. Both lines
        // fit the row's 44 pt, so nap rows are as tall as the others.
        let cap = item.kind == .shortNap || item.kind == .longNap
            ? String(localized: "Up to \(item.maxMinutes ?? JetLagCoach.shortNapMinutes) min") : nil
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: NoopSpace.s) {
                Image(systemName: NoopJetLagText.symbol(item.kind))
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(NoopHTMLColor.canvas)
                    .frame(width: 28, height: 28).background(tint, in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                    if let cap {
                        Text(cap).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy).lineLimit(1)
                    }
                }
                if item.inFlight { Image(systemName: "airplane").font(.system(size: 10)).foregroundStyle(NoopQuietInk()) }
                Spacer()
                // The item under way: the chip sits under its time, so the title keeps its one line.
                VStack(alignment: .trailing, spacing: 2) {
                    Text(NoopJetLagText.range(item, zone: day.zone)).font(NoopHTMLFont.sans(NoopType.caption)).monospacedDigit()
                        .foregroundStyle(NoopHTMLColor.inkSoft)
                    if isNow {
                        Text("Now").font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .bold)).foregroundStyle(NoopHTMLColor.canvas).lineLimit(1).minimumScaleFactor(0.8)
                            .padding(.horizontal, 7).padding(.vertical, 2).background(tint, in: Capsule())
                    }
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
            .noopPressableCard {
                withAnimation(NoopMotion.reveal) {
                    if opened.contains(item.id) { opened.remove(item.id) } else { opened.insert(item.id) }
                }
            }
            .accessibilityHint(Text("Shows why"))
            if opened.contains(item.id) {
                Text(NoopJetLagText.why(item, direction: direction, dest: dest))
                    .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 40)
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, isNow ? NoopSpace.s : 0)
        .background(isNow ? tint.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .opacity(past ? 0.45 : 1)
    }
}

/// "Jet lag, day 3 of about 6" under the Recovery and Sleep titles during a trip (step C): a low score then reads
/// as the trip, not a bare number. A tap opens the plan. Nothing off a trip.
struct NoopJetLagDayLine: View {
    var body: some View {
        if let d = NoopJetLagModel.shared.tripDay {
            Button { NotificationCenter.default.post(name: .noopOpenJetLag, object: nil) } label: {
                Label(String(localized: "Jet lag, day \(d.day) of about \(d.about)"), systemImage: "airplane")
                    .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                    .foregroundStyle(NoopJetLagTone.tint)
                    .frame(minHeight: 44)
            }
            .buttonStyle(NoopHTMLPressStyle())
            .accessibilityHint(Text("Opens your jet lag plan"))
            .frame(maxWidth: .infinity)
            .noopFirstColumn()
        }
    }
}

/// What to do this minute, in words: the one line on Today's card and at the top of the plan. The item comes from
/// `JetLagCoach.current`; this only words it.
enum NoopJetLagAdvice {
    struct Line: Equatable {
        let title: String; let detail: String; let kind: JetLagCoach.ItemKind?
    }

    /// The step of the plan in front at `t`; Today's card comes back when it changes, even if hidden by a swipe.
    static func step(_ s: JetLagCoach.Schedule, at t: Date) -> String {
        guard let c = JetLagCoach.current(s, at: t) else { return "done" }
        return (c.running ? "" : "next-") + c.item.id
    }

    static func now(_ s: JetLagCoach.Schedule, at t: Date) -> Line {
        guard let c = JetLagCoach.current(s, at: t) else {
            return Line(title: String(localized: "Your plan is done"), detail: String(localized: "Sleep on local time from here."), kind: nil)
        }
        let item = c.item, zone = c.day.zone
        let span = NoopJetLagText.range(item, zone: zone)
        let end = NoopJetLagText.clock(item.end, zone: zone)
        guard c.running else {
            return Line(title: String(localized: "Next: \(NoopJetLagText.title(item.kind))"),
                        detail: String(localized: "\(when(item.start, zone: zone, at: t)) · in \(Self.span(item.start.timeIntervalSince(t)))"),
                        kind: item.kind)
        }
        switch item.kind {
        case .sleep:
            return Line(title: item.inFlight ? String(localized: "Sleep on the plane") : String(localized: "Sleep now"),
                        detail: String(localized: "Wake at \(end)"), kind: .sleep)
        case .stayAwake:
            return Line(title: String(localized: "Stay awake on the plane"),
                        detail: String(localized: "Until \(end) · a bright screen or seat light helps"), kind: .stayAwake)
        case .seekLight:
            let title = item.inFlight ? String(localized: "Bright screen or seat light now")
                : item.dark == true ? String(localized: "Bright indoor light now") : String(localized: "Get bright light now")
            return Line(title: title, detail: String(localized: "\(span) · at least \(item.minutesPerHour ?? JetLagCoach.lightMinutesPerHour) minutes in every hour"),
                        kind: .seekLight)
        case .avoidLight:
            return Line(title: item.inFlight ? String(localized: "Eye mask on") : String(localized: "Keep the lights dim"),
                        detail: item.inFlight ? span : item.dark == false ? String(localized: "\(span) · sunglasses outside")
                            : String(localized: "\(span) · screens low, lamps dim"), kind: .avoidLight)
        case .melatonin:
            return Line(title: String(localized: "Melatonin window"), detail: String(localized: "\(span) · only if you chose to use it"), kind: .melatonin)
        case .shortNap, .longNap:
            return Line(title: String(localized: "A nap is fine now"),
                        detail: String(localized: "Up to \(item.maxMinutes ?? JetLagCoach.shortNapMinutes) min, until \(end)"), kind: item.kind)
        case .caffeine:
            return Line(title: String(localized: "Last coffee by \(end)"),
                        detail: String(localized: "\(Self.span(item.end.timeIntervalSince(t))) left, then none until morning"), kind: .caffeine)
        case .training:
            return Line(title: String(localized: "Good time to train"), detail: String(localized: "\(span) · a moderate session"), kind: .training)
        case .anyLight:
            return Line(title: String(localized: "Light does not matter now"), detail: String(localized: "Until \(end)"), kind: .anyLight)
        }
    }

    /// The small line over Today's card.
    static func eyebrow(_ s: JetLagCoach.Schedule, _ record: JetLagTripRecord, at t: Date) -> String {
        let n = (JetLagCoach.livingDay(s, at: t) ?? s.days.count - 1) + 1, of = s.days.count
        if record.trip.homeward == true {
            return s.onLocalTimeDay != nil ? String(localized: "Back home · on local time") : String(localized: "Back home · day \(n) of \(of)")
        }
        if s.onLocalTimeDay != nil { return String(localized: "Jet lag · on local time") }
        if let first = s.days.first, t < first.start {
            return String(localized: "Jet lag · starts \(NoopJetLagText.date(first.start, zone: first.zone))")
        }
        return s.mode == .homeTime ? String(localized: "Short stay · day \(n) of \(of)") : String(localized: "Jet lag · day \(n) of \(of)")
    }

    /// The meter in one short line for Today's card: "4 h to go, Tokyo time by Thu 18 Dec".
    static func meterLine(_ s: JetLagCoach.Schedule, _ record: JetLagTripRecord, at t: Date) -> String {
        if s.mode == .homeTime { return String(localized: "Your body stays on home time") }
        guard let m = JetLagCoach.meter(s, at: t) else { return "" }
        let dest = NoopJetLagText.short(record.trip.destName)
        if m.reached { return String(localized: "On \(dest) time") }
        guard let by = m.onLocalBy, let zone = m.onLocalZone else { return String(localized: "\(NoopJetLagText.hours(m.toGo)) h to go") }
        return String(localized: "\(NoopJetLagText.hours(m.toGo)) h to go, \(dest) time by \(NoopJetLagText.date(by, zone: zone))")
    }

    /// The meter's line on the plan: the day local time is expected.
    static func byLine(_ m: JetLagCoach.Meter, dest: String) -> String {
        if m.reached { return String(localized: "On \(dest) time") }
        guard let by = m.onLocalBy, let zone = m.onLocalZone else { return String(localized: "\(NoopJetLagText.hours(m.toGo)) h to go") }
        return String(localized: "\(dest) time by \(NoopJetLagText.date(by, zone: zone))")
    }

    /// "9:30 AM", or "Wed 9:30 AM" when it is not today.
    private static func when(_ d: Date, zone: String, at t: Date) -> String {
        var cal = Calendar.current; cal.timeZone = TimeZone(identifier: zone) ?? .current
        if cal.isDate(d, inSameDayAs: t) { return NoopJetLagText.clock(d, zone: zone) }
        return NoopJetLagText.formatter("EEE", zone: zone).string(from: d) + " " + NoopJetLagText.clock(d, zone: zone)
    }

    /// "40 min", "2 h 10 min", "2 days".
    static func span(_ seconds: TimeInterval) -> String {
        let m = max(1, Int(seconds / 60))
        if m < 60 { return String(localized: "\(m) min") }
        if m >= 48 * 60 { return String(localized: "\(m / 1440) days") }
        return m % 60 == 0 ? String(localized: "\(m / 60) h") : String(localized: "\(m / 60) h \(m % 60) min")
    }
}

// MARK: - City search

/// Aura's one city search: jet lag, the weather sky and Water's hot days. A glass field and
/// glass rows, each with that place's sky now, its time and how far it is from yours. Regions too ("Lapland").
struct NoopCitySearch: View {
    @Binding var query: String
    var prompt = String(localized: "City or region")
    var autofocus = false
    let onPick: (NoopJetLagPlaces.Place) -> Void
    @State private var places: [NoopJetLagPlaces.Place] = []
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: NoopSpace.xs) {
            HStack(spacing: NoopSpace.s) {
                Image(systemName: "magnifyingglass").font(.system(size: 17, weight: .semibold)).foregroundStyle(.white.opacity(0.7))
                TextField(prompt, text: $query)
                    .font(NoopHTMLFont.sans(NoopType.body)).foregroundStyle(.white)
                    .autocorrectionDisabled()
                    .focused($focused)
                    .submitLabel(.search)
            }
            .padding(.horizontal, NoopSpace.m)
            .frame(minHeight: 56)
            .modifier(NoopJetLagGlass())
            ForEach(Array(places.enumerated()), id: \.element) { i, p in
                row(p)
                    .transition(.opacity.combined(with: .offset(y: 8)))
                    .animation(NoopMotion.reveal.delay(Double(i) * 0.03), value: places)
            }
        }
        .task(id: query) {
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            let found = await NoopJetLagPlaces.search(query)
            withAnimation(NoopMotion.reveal) { places = found }
        }
        .onAppear { if autofocus { focused = true } }
    }

    private func row(_ p: NoopJetLagPlaces.Place) -> some View {
        let zone = TimeZone(identifier: p.zone) ?? .current
        return Button {
            focused = false
            places = []
            onPick(p)
        } label: {
            HStack(spacing: NoopSpace.s) {
                NoopJetLagSky(zone: zone, date: Date())
                    .frame(width: 40, height: 40).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(p.name).font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(.white)
                    Text(NoopJetLagOffset.text(zone)).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(.white.opacity(0.7))
                }
                Spacer()
                Text(NoopJetLagOffset.clock(zone)).font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.9)).monospacedDigit()
            }
            .padding(.horizontal, NoopSpace.s)
            .frame(minHeight: 60)
            .contentShape(Rectangle())
            .modifier(NoopJetLagGlass())
        }
        .buttonStyle(NoopHTMLPressStyle())
    }
}

// MARK: - Look

/// The trip's cards: clear Liquid Glass over the destination's sky, so the sky shows through.
/// A frosted card before iOS 26; Reduce Transparency makes the glass solid by itself.
struct NoopJetLagGlass: ViewModifier {
    var tint: Color? = nil
    static let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.glassEffect(.clear.tint(tint.map { $0.opacity(0.2) } ?? .black.opacity(0.24)), in: Self.shape)
        } else {
            content.background(.ultraThinMaterial, in: Self.shape)
        }
    }
}


/// The destination's own sky at its hour now: travel should feel like travel, not a form.
struct NoopJetLagSky: View {
    let zone: TimeZone
    let date: Date
    /// The sun or moon; off behind large text, where it would sit under the words.
    var showsBody = true

    var body: some View {
        let hour = Self.hour(date, zone)
        ZStack {
            LinearGradient(colors: Self.colors(hour), startPoint: .top, endPoint: .bottom)
            if hour < 6 || hour >= 20 {
                Canvas { ctx, size in
                    for i in 0..<28 {
                        let x = CGFloat((i * 73 + 11) % 100) / 100 * size.width
                        let y = CGFloat((i * 37 + 5) % 62) / 100 * size.height
                        let r: CGFloat = i % 5 == 0 ? 1.8 : 1.1
                        ctx.fill(Path(ellipseIn: CGRect(x: x, y: y, width: r, height: r)),
                                 with: .color(.white.opacity(0.35 + Double(i % 3) * 0.2)))
                    }
                }
            }
            // The sun or the moon, where it would stand at that hour.
            if showsBody { GeometryReader { geo in
                let day = hour >= 6 && hour < 20
                let t = day ? (hour - 6) / 14 : ((hour + 4).truncatingRemainder(dividingBy: 24)) / 10
                // Sized to the sky it sits in, so a small preview gets a small sun.
                let side = min(day ? 34 : 22, min(geo.size.width, geo.size.height) * (day ? 0.24 : 0.18))
                Circle()
                    .fill(day ? Color(hex: 0xFFE7A8) : Color(hex: 0xE8ECF7))
                    .frame(width: side, height: side)
                    .shadow(color: (day ? Color(hex: 0xFFD27A) : .white).opacity(0.6), radius: side * 0.7)
                    .position(x: geo.size.width * (0.12 + 0.76 * t), y: geo.size.height * (0.42 - 0.3 * sin(.pi * t)))
            } }
        }
    }

    static func hour(_ d: Date, _ z: TimeZone) -> Double {
        var c = Calendar(identifier: .gregorian); c.timeZone = z
        let k = c.dateComponents([.hour, .minute], from: d)
        return Double(k.hour ?? 0) + Double(k.minute ?? 0) / 60
    }

    static func colors(_ h: Double) -> [Color] {
        switch h {
        case ..<5: [Color(hex: 0x0A0F26), Color(hex: 0x1C2452)]
        case ..<8: [Color(hex: 0x2C3266), Color(hex: 0xD98A78)]
        case ..<17: [Color(hex: 0x2D69B0), Color(hex: 0x86BFE6)]
        case ..<20: [Color(hex: 0x473877), Color(hex: 0xE8935A)]
        default: [Color(hex: 0x0A0F26), Color(hex: 0x1C2452)]
        }
    }
}

/// "2 h ahead of you", "1 h 30 min behind you", "Same time as you".
enum NoopJetLagOffset {
    static func minutes(_ zone: TimeZone, at date: Date = Date()) -> Int {
        (zone.secondsFromGMT(for: date) - TimeZone.current.secondsFromGMT(for: date)) / 60
    }

    static func text(_ zone: TimeZone, at date: Date = Date()) -> String {
        let m = minutes(zone, at: date)
        guard m != 0 else { return String(localized: "Same time as you") }
        let a = abs(m), h = a / 60, r = a % 60
        let span = r == 0 ? String(localized: "\(h) h") : h == 0 ? String(localized: "\(r) min") : String(localized: "\(h) h \(r) min")
        return m > 0 ? String(localized: "\(span) ahead of you") : String(localized: "\(span) behind you")
    }

    static func clock(_ zone: TimeZone, at date: Date = Date()) -> String {
        var style = Date.FormatStyle(date: .omitted, time: .shortened); style.timeZone = zone
        return date.formatted(style)
    }
}

/// Home to destination as a flight path; the plane sits where your body clock is now.
struct NoopJetLagFlightArc: View {
    let progress: Double
    let from: String
    let to: String

    var body: some View {
        VStack(spacing: 6) {
            GeometryReader { geo in
                let w = geo.size.width, h = geo.size.height
                let p0 = CGPoint(x: 6, y: h - 4), p1 = CGPoint(x: w - 6, y: h - 4), c = CGPoint(x: w / 2, y: -h * 0.55)
                let t = min(1, max(0, progress))
                let path = Path { $0.move(to: p0); $0.addQuadCurve(to: p1, control: c) }
                let point = CGPoint(x: (1 - t) * (1 - t) * p0.x + 2 * (1 - t) * t * c.x + t * t * p1.x,
                                    y: (1 - t) * (1 - t) * p0.y + 2 * (1 - t) * t * c.y + t * t * p1.y)
                let tangent = CGPoint(x: 2 * (1 - t) * (c.x - p0.x) + 2 * t * (p1.x - c.x),
                                      y: 2 * (1 - t) * (c.y - p0.y) + 2 * t * (p1.y - c.y))
                ZStack {
                    path.stroke(.white.opacity(0.35), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [2, 5]))
                    path.trim(from: 0, to: t).stroke(.white, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    Circle().fill(.white).frame(width: 7, height: 7).position(p0)
                    Circle().strokeBorder(.white, lineWidth: 1.5).frame(width: 9, height: 9).position(p1)
                    Image(systemName: "airplane")
                        .font(.system(size: 17, weight: .semibold)).foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.3), radius: 4, y: 2)
                        .rotationEffect(.radians(atan2(tangent.y, tangent.x)))
                        .position(point)
                }
            }
            .frame(height: 46)
            HStack {
                Text(from); Spacer(); Text(to)
            }
            .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold))
            .foregroundStyle(.white.opacity(0.85))
        }
        .accessibilityHidden(true)
    }
}

/// The destination card: its sky, its time now, how far it is from yours, and the flight between.
struct NoopJetLagHero<Accessory: View>: View {
    let name: String
    let zone: TimeZone
    /// How far your body clock has moved, 0...1. Before a plan, 0: the plane is still at home.
    var progress: Double = 0
    let line: String
    @ViewBuilder var accessory: Accessory

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { ctx in
            VStack(alignment: .leading, spacing: NoopSpace.s) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name).font(NoopHTMLFont.outfit(NoopType.title2, weight: .medium)).foregroundStyle(.white)
                            .lineLimit(1).minimumScaleFactor(0.7)
                        Text("\(NoopJetLagOffset.clock(zone, at: ctx.date)) there · \(NoopJetLagOffset.text(zone, at: ctx.date))")
                            .font(NoopHTMLFont.sans(NoopType.caption, weight: .medium)).foregroundStyle(.white.opacity(0.85))
                            .monospacedDigit()
                    }
                    Spacer(minLength: 0)
                    accessory
                }
                NoopJetLagFlightArc(progress: progress, from: String(localized: "travel.home", defaultValue: "Home", comment: "Where the trip started: the home city, not the home screen"), to: name)
                    .padding(.top, NoopSpace.xs)
                Text(line).font(NoopHTMLFont.sans(NoopType.footnote, weight: .medium)).foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(NoopSpace.l)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background { NoopJetLagSky(zone: zone, date: ctx.date).clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous)) }
            .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(.white.opacity(0.14), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.35), radius: 18, y: 10)
        }
        .accessibilityElement(children: .combine)
    }
}

/// One day of the plan as lived, from its wake to the end of its sleep on whole hours (`JetLagCoach.stripSpan`), in
/// that day's time: light, dark, sleep and the coffee cut-off in their colours.
struct NoopJetLagDayStrip: View {
    let day: JetLagCoach.PlanDay
    /// The minute the line marks; the distant past on a day not lived yet.
    let now: Date

    /// Sleep, stay awake and the three light levels as the thick band; naps, coffee, training and melatonin as thin marks on it.
    private static let thin: Set<JetLagCoach.ItemKind> = [.shortNap, .longNap, .caffeine, .training, .melatonin]

    var body: some View {
        let edges = JetLagCoach.stripSpan(day)
        let start = edges.start, span = edges.end.timeIntervalSince(edges.start)
        VStack(spacing: 4) {
            GeometryReader { geo in
                let w = geo.size.width
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.06))
                    ForEach(day.items.filter { !Self.thin.contains($0.kind) } + day.items.filter { Self.thin.contains($0.kind) }) { item in
                        let a = max(0, item.start.timeIntervalSince(start)) / span
                        let b = min(span, item.end.timeIntervalSince(start)) / span
                        let thin = Self.thin.contains(item.kind)
                        if b > a {
                            Capsule().fill(NoopJetLagText.tint(item.kind).opacity(thin ? 0.7 : item.kind == .anyLight ? 0.35 : 0.9))
                                .frame(width: max(4, w * (b - a)), height: thin ? 4 : 10)
                                .offset(x: w * a)
                        }
                    }
                    if now >= start, now < start.addingTimeInterval(span) {
                        Capsule().fill(.white).frame(width: 2, height: 16)
                            .offset(x: w * now.timeIntervalSince(start) / span - 1)
                    }
                }
                .frame(height: 16)
                .frame(maxHeight: .infinity)
            }
            .frame(height: 16)
            HStack {
                Text(Self.clock(edges.start, day.zone)); Spacer()
                Text(Self.clock(edges.middle, day.zone)); Spacer()
                Text(Self.clock(edges.end, day.zone))
            }
            .font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopQuietInk()).monospacedDigit()
        }
        .accessibilityHidden(true)
    }

    private static func clock(_ d: Date, _ zone: String) -> String {
        var style = Date.FormatStyle().hour(.defaultDigits(amPM: .abbreviated)); style.timeZone = TimeZone(identifier: zone) ?? .current
        return d.formatted(style)
    }
}

// MARK: - Setup

struct NoopJetLagSetup: View {
    let close: () -> Void
    @Environment(Repository.self) private var repo
    private let model = NoopJetLagModel.shared

    @State private var query = ""
    @State private var place: NoopJetLagPlaces.Place?
    @State private var departure = Calendar.current.date(byAdding: .day, value: 3, to: Date()).map { Calendar.current.date(bySettingHour: 10, minute: 0, second: 0, of: $0) ?? $0 } ?? Date()
    @State private var arrival = Calendar.current.date(byAdding: .day, value: 3, to: Date()).map { Calendar.current.date(bySettingHour: 20, minute: 0, second: 0, of: $0) ?? $0 } ?? Date()
    @State private var bed = Calendar.current.date(bySettingHour: 23, minute: 0, second: 0, of: Date()) ?? Date()
    @State private var wake = Calendar.current.date(bySettingHour: 7, minute: 0, second: 0, of: Date()) ?? Date()
    @State private var pace: JetLagCoach.Pace = .balanced
    @State private var preDays = 0
    /// The flight home, when known: a stay under three days keeps home time.
    @State private var knowsReturn = false
    @State private var returnDate = Calendar.current.date(byAdding: .day, value: 10, to: Date()) ?? Date()
    /// Melatonin timing, off by default: the plan then shows a time window only, never a dose.
    @State private var melatonin = false
    /// "Arrive adjusted": the days before the flight that land the wearer on local time, or the most that fit.
    @State private var adjusted: JetLagCoach.ArriveAdjusted?
    @State private var baseline: JetLagCoach.Baseline?
    @State private var nightsSeen = 0
    /// The flight already taken to the chosen place, read from the zone history: home is the zone before it,
    /// and the usual sleep comes from the nights before it. Nil for a trip still to come.
    @State private var arrived: TravelZones.Change?

    private var destZone: TimeZone { place.flatMap { TimeZone(identifier: $0.zone) } ?? .current }
    private var homeZone: TimeZone { arrived.flatMap { TimeZone(identifier: $0.from.identifier) } ?? .current }

    private var draft: JetLagCoach.Trip? {
        guard let place else { return nil }
        var cal = Calendar.current
        func minute(_ d: Date) -> Int { cal.component(.hour, from: d) * 60 + cal.component(.minute, from: d) }
        cal.timeZone = .current
        let landing = max(arrival, departure.addingTimeInterval(1800))
        // Home's place is the weather place, unless the trip was already flown: that place may be the destination.
        let home = arrived == nil ? DayWeather.place.map { JetLagCoach.Place(latitude: $0.lat, longitude: $0.lon) } : nil
        let there = place.lat.flatMap { lat in place.lon.map { JetLagCoach.Place(latitude: lat, longitude: $0) } }
        return JetLagCoach.Trip(homeZone: homeZone.identifier, destZone: place.zone, destName: place.name,
                                departure: departure, arrival: landing,
                                destBedMinute: minute(bed), destWakeMinute: minute(wake), pace: pace, preDays: preDays,
                                homePlace: home, destPlace: there, returnAt: knowsReturn ? max(returnDate, landing) : nil,
                                melatonin: melatonin ? true : nil)
    }

    /// The setup in four short steps, one question each (the long form was a dead screen).
    @State private var step = 0
    /// Counts the wearer's own step changes, so the prefill's jump to the last step does not buzz.
    @State private var stepsTaken = 0
    @State private var infoOpen: String?
    private static let stepCount = 4

    var body: some View {
        VStack(spacing: 0) {
            if baseline != nil, place != nil { dots.padding(.top, NoopSpace.xs) }
            ScrollView {
                VStack(alignment: .leading, spacing: NoopSpace.l) {
                    if let baseline {
                        switch step {
                        case 0: whereTo
                        case 1: flight
                        case 2: sleepThere
                        default: paceStep(baseline)
                        }
                    } else {
                        tooFew
                    }
                }
                .padding(.horizontal, NoopSpace.l)
                .padding(.top, NoopSpace.s)
                .padding(.bottom, NoopSpace.xxl)
                .id(step)
                .transition(.asymmetric(insertion: .opacity.combined(with: .offset(x: 24)), removal: .opacity.combined(with: .offset(x: -24))))
            }
            .noopScrollFade(bottom: baseline != nil && place != nil ? NoopSpace.l : 0)
            .scrollDismissesKeyboard(.interactively)
            if baseline != nil, place != nil { footer }
        }
        .noopSheetHeader { NoopSheetHeader(title: "Plan for jet lag") { close() } }
        .background {
            TimelineView(.everyMinute) { ctx in
                NoopJetLagSky(zone: place == nil ? .current : destZone, date: ctx.date, showsBody: false).overlay(Color.black.opacity(0.42))
            }
            .ignoresSafeArea()
            .animation(NoopMotion.reveal, value: place)
        }
        .sensoryFeedback(.selection, trigger: stepsTaken)
        // Again when the nights arrive: opened right after launch, the sleep had not loaded yet and the setup
        // said "0 so far" for good. Once there is a baseline it is left alone, so edits are kept.
        .task(id: repo.refreshSeq) {
            // From the travel card: the place and landing are the change Aura saw, and the setup opens on its last
            // step, so one tap builds the plan; Back edits it. The departure is a guess the wearer can correct.
            if let change = model.prefill, place == nil {
                place = NoopJetLagPlaces.Place(name: TravelZones.city(change.to.identifier), zone: change.to.identifier)
                arrival = change.at
                departure = change.at.addingTimeInterval(-(abs(change.hours) + 2) * 3600)
                step = Self.stepCount - 1
            }
            guard baseline == nil else { return }
            loadBaseline()
        }
        // A place the phone already moved to by a 3 h+ change changes where home is: the baseline follows.
        .onChange(of: place) { _, _ in
            let next = place.flatMap { TravelZones.arrived(at: $0.zone, history: model.zones, now: Date()) }
            guard next != arrived else { return }
            arrived = next
            loadBaseline()
        }
    }

    /// The usual sleep from the nights before the flight (or before now for a trip still to come), and the
    /// starting bed and wake times from it.
    private func loadBaseline() {
        if let place, arrived == nil { arrived = TravelZones.arrived(at: place.zone, history: model.zones, now: Date()) }
        let before = TravelZones.baselineCutoff(now: Date(), departure: arrived == nil ? nil : departure, arrived: arrived)
        nightsSeen = repo.jetLagNights().filter { $0.end < before && $0.end > before.addingTimeInterval(-15 * 86_400) }.count
        baseline = repo.jetLagBaseline(before: before, home: homeZone)
        guard let b = baseline else { return }
        // The usual sleep, as clock times at home, is the starting destination schedule.
        let wakeLocal = Date()
        let cal = Calendar.current
        let wakeHour = (b.tminUTC + b.tminToWake + Double(homeZone.secondsFromGMT()) / 3600).truncatingRemainder(dividingBy: 24)
        let bedHour = (wakeHour - b.usualMinutes / 60 + 24).truncatingRemainder(dividingBy: 24)
        func at(_ h: Double) -> Date {
            let m = Int((h * 60 / 15).rounded()) * 15
            return cal.date(bySettingHour: (m / 60) % 24, minute: m % 60, second: 0, of: wakeLocal) ?? wakeLocal
        }
        wake = at(wakeHour); bed = at(bedHour)
    }

    // MARK: Steps

    private var dots: some View {
        HStack(spacing: 6) {
            ForEach(0..<Self.stepCount, id: \.self) { i in
                Capsule().fill(.white.opacity(i <= step ? 0.9 : 0.25)).frame(width: i == step ? 18 : 6, height: 6)
            }
        }
        .animation(NoopMotion.reveal, value: step)
        .accessibilityLabel(Text("Step \(step + 1) of \(Self.stepCount)"))
    }

    private var footer: some View {
        HStack(spacing: NoopSpace.s) {
            if step > 0 {
                NoopActionButton(title: "Back", variant: .secondary) { go(step - 1) }
                    .frame(maxWidth: 120)
            }
            if step < Self.stepCount - 1 {
                NoopActionButton(title: "Next") { go(step + 1) }
            } else if let draft, let baseline {
                NoopActionButton(title: "Build my plan", systemImage: "airplane") { build(draft, baseline) }
            }
        }
        .padding(.horizontal, NoopSpace.l)
        .padding(.bottom, NoopSpace.s)
    }

    private func go(_ next: Int) {
        let target = max(0, min(Self.stepCount - 1, next))
        guard target != step else { return }
        stepsTaken += 1
        withAnimation(NoopMotion.reveal) { step = target }
    }

    private func title(_ text: String) -> some View {
        Text(text).font(NoopHTMLFont.outfit(NoopType.title1, weight: .medium)).foregroundStyle(.white)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// One line of help, opened by ⓘ only.
    private func info(_ id: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: NoopSpace.xs) {
            Button {
                withAnimation(NoopMotion.reveal) { infoOpen = infoOpen == id ? nil : id }
            } label: {
                Label(String(localized: "Why"), systemImage: "info.circle")
                    .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold)).foregroundStyle(.white.opacity(0.75))
                    .frame(minHeight: 32)
            }
            .buttonStyle(NoopHTMLPressStyle())
            if infoOpen == id {
                Text(text).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(.white.opacity(0.8))
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity)
            }
        }
    }

    // 1. Where to
    @ViewBuilder private var whereTo: some View {
        title(String(localized: "Where are you flying?"))
        if let place {
            NoopJetLagHero(name: place.name.components(separatedBy: ",").first ?? place.name, zone: destZone,
                           line: Self.shiftLine(destZone, from: homeZone)) {
                Button("Change") { withAnimation(NoopMotion.reveal) { self.place = nil }; query = "" }
                    .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 12).frame(minHeight: 32)
                    .background(.white.opacity(0.18), in: Capsule())
                    .frame(minHeight: 44)
            }
            .transition(.opacity.combined(with: .scale(scale: 0.96)))
        } else {
            NoopCitySearch(query: $query, autofocus: true) { p in
                withAnimation(NoopMotion.reveal) { place = p }
                query = p.name
                // A guess from the distance to start from; the wearer sets the real landing.
                arrival = departure.addingTimeInterval(Self.guessedFlight(to: p) * 3600)
                Task { try? await Task.sleep(for: .milliseconds(450)); go(1) }
            }
            if query.isEmpty {
                Text("Your plan starts from your own nights and moves your body clock to the time there.")
                    .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(.white.opacity(0.75))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // 2. When you fly
    @ViewBuilder private var flight: some View {
        title(String(localized: "When do you fly?"))
        VStack(spacing: 0) {
            // Already landed: the flight is in the past, up to three days before the change.
            DatePicker("Leaves, your time", selection: $departure, in: (arrived.map { $0.at.addingTimeInterval(-3 * 86_400) } ?? Date())...,
                       displayedComponents: [.date, .hourAndMinute])
                .environment(\.timeZone, homeZone)
                .frame(minHeight: 52)
            Divider().overlay(Color.white.opacity(0.1))
            DatePicker("Lands, \(destZone.abbreviation() ?? "local") time", selection: $arrival, in: departure..., displayedComponents: [.date, .hourAndMinute])
                .environment(\.timeZone, destZone)
                .frame(minHeight: 52)
            Divider().overlay(Color.white.opacity(0.1))
            NoopToggleRow(title: "I know when I fly home", isOn: $knowsReturn.animation(NoopMotion.reveal))
                .onChange(of: knowsReturn) { _, on in
                    if on, returnDate <= arrival { returnDate = arrival.addingTimeInterval(7 * 86_400) }
                }
            if knowsReturn {
                Divider().overlay(Color.white.opacity(0.1))
                DatePicker("Flies home, \(destZone.abbreviation() ?? "local") time", selection: $returnDate, in: arrival...,
                           displayedComponents: [.date, .hourAndMinute])
                    .environment(\.timeZone, destZone)
                    .frame(minHeight: 52)
            }
        }
        .font(NoopHTMLFont.sans(NoopType.footnote, weight: .medium)).foregroundStyle(.white)
        .tint(NoopJetLagTone.tint)
        .padding(.horizontal, NoopSpace.m)
        .modifier(NoopJetLagGlass())
        let hours = max(0, arrival.timeIntervalSince(departure)) / 3600
        let dest = place.map { $0.name.components(separatedBy: ",").first ?? $0.name } ?? ""
        VStack(alignment: .leading, spacing: NoopSpace.xs) {
            // Both clocks, so a landing time typed in your own time shows at once ("0 h in the
            // air" for a 2 h flight to a place 2 h ahead).
            Text("Lands \(NoopJetLagOffset.clock(destZone, at: arrival)) in \(dest), \(NoopJetLagOffset.clock(.current, at: arrival)) your time")
                .font(NoopHTMLFont.sans(NoopType.footnote, weight: .medium)).foregroundStyle(.white.opacity(0.85))
                .monospacedDigit()
            Label(String(localized: "About \(NoopJetLagText.hours(hours)) h in the air"), systemImage: "airplane")
                .font(NoopHTMLFont.sans(NoopType.footnote, weight: .medium)).foregroundStyle(.white.opacity(0.8))
            if hours < 0.75 {
                Text("That's under an hour in the air. The landing time is \(dest)'s time, \(NoopJetLagOffset.text(destZone, at: arrival).lowercased()).")
                    .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.warm)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // 3. Your sleep there
    @ViewBuilder private var sleepThere: some View {
        title(String(localized: "Your sleep there"))
        VStack(spacing: 0) {
            DatePicker("Bed", selection: $bed, displayedComponents: .hourAndMinute).frame(minHeight: 52)
            Divider().overlay(Color.white.opacity(0.1))
            DatePicker("Wake", selection: $wake, displayedComponents: .hourAndMinute).frame(minHeight: 52)
        }
        .font(NoopHTMLFont.sans(NoopType.footnote, weight: .medium)).foregroundStyle(.white)
        .tint(NoopJetLagTone.tint)
        .padding(.horizontal, NoopSpace.m)
        .modifier(NoopJetLagGlass())
        Text("From your usual nights, in local time there.")
            .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(.white.opacity(0.75))
    }

    // 4. How fast
    @ViewBuilder private func paceStep(_ baseline: JetLagCoach.Baseline) -> some View {
        title(String(localized: "How fast?"))
        if let draft {
            let options = JetLagCoach.options(trip: draft, baseline: baseline)
            let shift = JetLagCoach.shift(trip: draft, baseline: baseline)
            VStack(alignment: .leading, spacing: NoopSpace.s) {
                NoopTabs(options: options.map { o in (String(localized: "\(name(o.pace)) · \(o.days) d"), o.pace) }, selection: $pace)
                Text(shift.direction == .none ? String(localized: "Your clock is already about right for this trip.")
                     : String(localized: "Your clock moves \(NoopJetLagText.hours(shift.hours)) h \(shift.direction == .advance ? String(localized: "earlier") : String(localized: "later")).") )
                    .font(NoopHTMLFont.sans(NoopType.footnote, weight: .medium)).foregroundStyle(.white)
                info("pace", String(localized: "Balanced is the best trade between days and how far you get; Aggressive asks more of each day."))
            }
            .padding(NoopSpace.m)
            .modifier(NoopJetLagGlass())
            // The days before the flight that land the wearer on local time, worked out once per change of the trip.
            .task(id: AdjustInputs(trip: { var t = draft; t.preDays = 0; return t }(), lead: lead)) {
                let next = JetLagCoach.arriveAdjusted(trip: draft, baseline: baseline, daysBefore: lead)
                if next != adjusted { adjusted = next }
            }

            if lead > 0 {
                VStack(alignment: .leading, spacing: NoopSpace.xs) {
                    if let a = adjusted {
                        NoopChip(title: "Arrive adjusted", systemImage: "airplane.arrival", isOn: preDays == a.days) {
                            preDays = preDays == a.days ? 0 : a.days
                        }
                        Text(Self.arriveLine(a, dest: NoopJetLagText.short(draft.destName)))
                            .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(.white.opacity(0.8))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Stepper(preDays == 0 ? String(localized: "Start on landing") : String(localized: "Start \(preDays) days before you fly"),
                            value: $preDays, in: 0...min(JetLagCoach.maxPreDays, lead))
                        .font(NoopHTMLFont.sans(NoopType.footnote, weight: .medium)).foregroundStyle(.white)
                        .frame(minHeight: 44)
                    info("start", String(localized: "Starting at home means you land part-way there, but your bed and wake times move while work and family still keep home time."))
                }
                .padding(NoopSpace.m)
                .modifier(NoopJetLagGlass())
            }
            if knowsReturn, returnDate.timeIntervalSince(arrival) < JetLagCoach.shortStayHours * 3600 {
                Text("Under three days there: Aura keeps your body on home time and plans for staying alert.")
                    .font(NoopHTMLFont.sans(NoopType.footnote, weight: .medium)).foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
            }
            NoopToggleRow(title: "Melatonin timing",
                          subtitle: "The plan then shows only a time window, never a dose. Check with a pharmacist first.",
                          isOn: $melatonin)
                .padding(NoopSpace.m)
                .modifier(NoopJetLagGlass())
            Text("Not for pregnancy, a sleep disorder, or medicines that must be taken at set times: ask your doctor first.")
                .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(.white.opacity(0.6))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Whole days from today to the departure day: how many can be spent shifting at home.
    private var lead: Int {
        max(0, Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: Date()),
                                               to: Calendar.current.startOfDay(for: departure)).day ?? 0)
    }

    /// What the offer is worked out from: the trip without its own days before, and the days left.
    private struct AdjustInputs: Equatable {
        var trip: JetLagCoach.Trip
        var lead: Int
    }

    /// "Start 2 days before you fly and land on Tbilisi time." or how far the most that fits gets.
    static func arriveLine(_ a: JetLagCoach.ArriveAdjusted, dest: String) -> String {
        if a.full {
            return a.days == 1 ? String(localized: "Start the day before you fly and land on \(dest) time.")
                               : String(localized: "Start \(a.days) days before you fly and land on \(dest) time.")
        }
        let h = NoopJetLagText.hours(a.hoursCloser)
        return a.days == 1 ? String(localized: "Start the day before: you land \(h) h closer, the plan finishes it there.")
                           : String(localized: "Start \(a.days) days before: you land \(h) h closer, the plan finishes it there.")
    }

    /// Hours in the air, guessed from the distance between the weather place (home) and the destination: about
    /// 800 km an hour plus half an hour on the ground. Twelve hours when either place is unknown.
    static func guessedFlight(to dest: NoopJetLagPlaces.Place) -> Double {
        guard let lat = dest.lat, let lon = dest.lon, let home = DayWeather.place else { return 12 }
        let r = Double.pi / 180
        let a = sin((lat - home.lat) * r / 2) * sin((lat - home.lat) * r / 2)
            + cos(home.lat * r) * cos(lat * r) * sin((lon - home.lon) * r / 2) * sin((lon - home.lon) * r / 2)
        let km = 6371 * 2 * atan2(sqrt(a), sqrt(1 - a))
        return ((km / 800 + 0.5) * 2).rounded() / 2
    }

    /// What the trip asks of your clock, said before any plan exists.
    static func shiftLine(_ zone: TimeZone, from home: TimeZone) -> String {
        let m = (zone.secondsFromGMT() - home.secondsFromGMT()) / 60
        guard abs(m) >= 60 else { return String(localized: "Your body clock already fits this trip.") }
        let h = NoopJetLagText.hours(Double(abs(m)) / 60)
        return m > 0 ? String(localized: "Your body clock moves \(h) h earlier. Aura plans it from your own nights.")
                     : String(localized: "Your body clock moves \(h) h later. Aura plans it from your own nights.")
    }

    private var tooFew: some View {
        VStack(alignment: .leading, spacing: NoopSpace.xs) {
            Text("Aura needs a week of your sleep first").font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
            Text("The plan starts from your usual nights: \(JetLagCoach.minNights) are needed, \(nightsSeen) so far. Wear your device to bed and come back.")
                .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(NoopSpace.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(NoopJetLagGlass())
    }

    private func name(_ pace: JetLagCoach.Pace) -> String {
        switch pace {
        case .light: String(localized: "Light")
        case .balanced: String(localized: "Balanced")
        case .aggressive: String(localized: "Aggressive")
        }
    }

    private func build(_ trip: JetLagCoach.Trip, _ baseline: JetLagCoach.Baseline) {
        NoopHaptics.play(.save)
        var baseline = baseline
        if let arrived {
            // Landed already: the usual sleep stops at the departure as finally set, never on a travel night.
            let before = TravelZones.baselineCutoff(now: Date(), departure: trip.departure, arrived: arrived)
            baseline = repo.jetLagBaseline(before: before, home: homeZone) ?? baseline
            NoopJetLagModel.quiet.setIfChanged(Int(arrived.to.since), forKey: NoopJetLagModel.answeredKey)
        }
        model.prefill = nil
        JetLagTrips.save(JetLagTripRecord(trip: trip, baseline: baseline, created: Date()))
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        Task { await model.reload(repo: repo) }
    }
}
#endif
