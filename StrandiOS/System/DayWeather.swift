import Foundation
import CoreLocation
import StrandAnalytics

/// Today's high temperature for the water goal's hot-day share, from Open-Meteo (open-meteo.com, free, no key,
/// no account), the service session weather already uses. Off unless the wearer picks a source:
///  • a city, chosen once by name (the name typed is sent to Open-Meteo's search);
///  • rough location, the phone's position rounded to a hundredth of a degree, about 1 km (0.1° named the wrong part
/// of town). With approximate location only, iOS has already blurred it by a few km.
///    Only the rounded position leaves the phone, to Open-Meteo. It is not named: the label stays "Near me".
/// The same read brings the hours of the day, for Biscuit's umbrella and scarf (`hours`).
/// One request a day per place; each day's high is kept so a past day reads the goal it had.
enum DayWeather {
    enum Source: String, CaseIterable { case off, city, location }

    struct Place: Codable, Equatable, Hashable {
        var name: String
        var lat: Double
        var lon: Double
    }

    private static let sourceKey = "noop.water.heat.source"
    private static let placeKey = "noop.water.heat.place"
    private static let highsKey = "noop.water.heat.highs"
    private static let fetchedKey = "noop.water.heat.fetched"
    /// Each day's mean temperature, mean humidity and the place's altitude, for the water need.
    private static let conditionsKey = "noop.water.heat.conditions"

    /// One hour of today's forecast.
    struct Hour: Codable, Equatable {
        var at: Date
        var code: Int
        var tempC: Double
        var windKmh: Double
        var isDay: Bool
    }

    private static let hoursKey = "noop.weather.hours"
    @MainActor private static var hoursRead: [Hour]?

    /// Today's hours at the place, oldest first, as last read. Empty while weather is off.
    @MainActor
    static var hours: [Hour] {
        guard source != .off else { return [] }
        if let hoursRead { return hoursRead }
        let kept = UserDefaults.bookkeeping(moving: []).data(forKey: hoursKey).flatMap { try? JSONDecoder().decode([Hour].self, from: $0) } ?? []
        hoursRead = kept
        return kept
    }

    static var source: Source {
        get { Source(rawValue: UserDefaults.standard.string(forKey: sourceKey) ?? "") ?? .off }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: sourceKey)
            if newValue == .off { UserDefaults.standard.removeObject(forKey: fetchedKey) }
        }
    }

    /// The city picked, or the rounded position last read.
    static var place: Place? {
        get { UserDefaults.standard.data(forKey: placeKey).flatMap { try? JSONDecoder().decode(Place.self, from: $0) } }
        set {
            UserDefaults.standard.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: placeKey)
            UserDefaults.standard.removeObject(forKey: fetchedKey)
        }
    }

    /// The high kept for a local day (yyyy-MM-dd), when weather is on.
    static func high(day: String) -> Double? {
        guard source != .off else { return nil }
        return highs[day]
    }

    private static var highs: [String: Double] {
        (UserDefaults.standard.dictionary(forKey: highsKey) as? [String: Double]) ?? [:]
    }

    /// The weather kept for a local day, when weather is on.
    static func conditions(day: String) -> HydrationEngine.Weather? {
        guard source != .off, let v = conditionsMap[day], v.count == 3 else { return nil }
        return HydrationEngine.Weather(meanC: v[0], humidity: v[1], altitudeM: v[2])
    }

    private static var conditionsMap: [String: [Double]] {
        (UserDefaults.standard.dictionary(forKey: conditionsKey) as? [String: [Double]]) ?? [:]
    }

    /// Reads today's high once a day per place. Rough location is read first, when that is the source.
    /// Returns true when a new high was stored, so the goal can be re-read.
    @MainActor
    static func refresh(now: Date = Date()) async -> Bool {
        guard source != .off else { return false }
        if source == .location {
            // Read at the existing refresh points only; the place moves when the wearer really moved.
            guard let c = await RoughLocation.current() else { return false }
            let next = rounded(c)
            if replaces(place, with: next) { place = next }
        }
        guard let place else { return false }
        let day = Repository.localDayKey(now)
        // "3|" since the read also takes the day's hours (25 Dec 2026), so today is read again.
        let stamp = "3|\(day)|\(place.lat)|\(place.lon)"
        guard UserDefaults.standard.string(forKey: fetchedKey) != stamp,
              let read = await fetch(place) else { return false }
        // Ten weeks is all the water history reads.
        func kept<V>(_ map: [String: V]) -> [String: V] {
            map.count > 70 ? Dictionary(uniqueKeysWithValues: map.sorted { $0.key > $1.key }.prefix(70).map { ($0.key, $0.value) }) : map
        }
        var map = highs
        map[day] = read.high
        UserDefaults.standard.set(kept(map), forKey: highsKey)
        if let weather = read.weather {
            var c = conditionsMap
            c[day] = [weather.meanC, weather.humidity, weather.altitudeM]
            UserDefaults.standard.set(kept(c), forKey: conditionsKey)
        }
        hoursRead = read.hours
        UserDefaults.bookkeeping(moving: []).set(try? JSONEncoder().encode(read.hours), forKey: hoursKey)
        UserDefaults.standard.set(stamp, forKey: fetchedKey)
        return true
    }

    /// How far the wearer must move before the kept place is read again: past a 1 km cell's jitter.
    static let moveMetres: Double = 1_500

    /// The position as it leaves the phone: a hundredth of a degree, about 1 km.
    static func rounded(_ c: CLLocationCoordinate2D) -> Place {
        Place(name: "", lat: (c.latitude * 100).rounded() / 100, lon: (c.longitude * 100).rounded() / 100)
    }

    /// Whether a new rounded position takes the kept place's: none kept, a named one (a city picked before, or a
    /// neighbourhood name an earlier build kept), one kept at the old 0.1° (about 10 km, before 20 Dec 2026), or a
    /// move past `moveMetres`.
    static func replaces(_ kept: Place?, with new: Place) -> Bool {
        guard let kept, kept.name.isEmpty else { return true }
        func tenth(_ v: Double) -> Bool { abs(v * 10 - (v * 10).rounded()) < 1e-6 }
        if tenth(kept.lat) && tenth(kept.lon) { return kept.lat != new.lat || kept.lon != new.lon }
        return CLLocation(latitude: kept.lat, longitude: kept.lon)
            .distance(from: CLLocation(latitude: new.lat, longitude: new.lon)) > moveMetres
    }

    private static func fetch(_ place: Place) async -> (high: Double, weather: HydrationEngine.Weather?, hours: [Hour])? {
        guard var url = URLComponents(string: "https://api.open-meteo.com/v1/forecast") else { return nil }
        url.queryItems = [
            .init(name: "latitude", value: String(format: "%.2f", place.lat)),
            .init(name: "longitude", value: String(format: "%.2f", place.lon)),
            .init(name: "daily", value: "temperature_2m_max,temperature_2m_mean,relative_humidity_2m_mean"),
            .init(name: "hourly", value: "weather_code,temperature_2m,wind_speed_10m,is_day"),
            .init(name: "forecast_days", value: "1"),
            .init(name: "timezone", value: "auto"),
        ]
        guard let obj = await json(url.url),
              let daily = obj["daily"] as? [String: Any],
              let high = (daily["temperature_2m_max"] as? [Any])?.first as? Double else { return nil }
        let mean = (daily["temperature_2m_mean"] as? [Any])?.first as? Double
        let humidity = ((daily["relative_humidity_2m_mean"] as? [Any])?.first as? NSNumber)?.doubleValue
        let altitude = (obj["elevation"] as? NSNumber)?.doubleValue ?? 0
        let hours = hours(obj)
        guard let mean, let humidity else { return (high, nil, hours) }
        return (high, HydrationEngine.Weather(meanC: mean, humidity: humidity, altitudeM: max(0, altitude)), hours)
    }

    /// The hours of a forecast answer. Its times are the place's own clock, `utc_offset_seconds` from UTC.
    static func hours(_ obj: [String: Any]) -> [Hour] {
        guard let hourly = obj["hourly"] as? [String: Any], let times = hourly["time"] as? [String] else { return [] }
        let clock = DateFormatter()
        clock.locale = Locale(identifier: "en_US_POSIX")
        clock.timeZone = TimeZone(secondsFromGMT: (obj["utc_offset_seconds"] as? NSNumber)?.intValue ?? 0)
        clock.dateFormat = "yyyy-MM-dd'T'HH:mm"
        func value(_ key: String, _ i: Int) -> Double? {
            guard let row = hourly[key] as? [Any], i < row.count else { return nil }
            return (row[i] as? NSNumber)?.doubleValue
        }
        return times.enumerated().compactMap { i, time in
            guard let at = clock.date(from: time), let code = value("weather_code", i), let temp = value("temperature_2m", i) else { return nil }
            return Hour(at: at, code: Int(code), tempC: temp, windKmh: value("wind_speed_10m", i) ?? 0, isDay: value("is_day", i) != 0)
        }
    }

    private static func json(_ url: URL?) async -> [String: Any]? {
        guard let url else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 15
        guard let (data, response) = try? await URLSession.shared.data(for: req),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }
}

/// One position, read once: about 100 m when the wearer granted precise location, else iOS's approximate one.
/// It is rounded before it leaves the phone (`DayWeather.rounded`). Never continuous, never in the background.
@MainActor
final class RoughLocation: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var done: CheckedContinuation<CLLocationCoordinate2D?, Never>?
    /// Held until it answers: nothing else keeps it while the system looks.
    private static var active: RoughLocation?

    static func current() async -> CLLocationCoordinate2D? {
        let r = RoughLocation()
        active = r
        return await withCheckedContinuation { c in
            r.done = c
            r.start()
        }
    }

    private func start() {
        manager.delegate = self
        setAccuracy(manager)
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .denied, .restricted: finish(nil)
        default: manager.requestLocation()
        }
    }

    /// Precise only as far as the wearer already allowed: no prompt for full accuracy.
    private func setAccuracy(_ m: CLLocationManager) {
        m.desiredAccuracy = m.accuracyAuthorization == .fullAccuracy ? kCLLocationAccuracyHundredMeters : kCLLocationAccuracyReduced
    }

    private func finish(_ c: CLLocationCoordinate2D?) {
        done?.resume(returning: c)
        done = nil
        manager.delegate = nil
        Self.active = nil
    }

    nonisolated func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        let status = m.authorizationStatus
        Task { @MainActor in
            switch status {
            case .denied, .restricted: finish(nil)
            case .authorizedWhenInUse, .authorizedAlways:
                setAccuracy(manager)
                manager.requestLocation()
            default: break
            }
        }
    }

    nonisolated func locationManager(_ m: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let c = locations.last?.coordinate
        Task { @MainActor in finish(c) }
    }

    nonisolated func locationManager(_ m: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in finish(nil) }
    }
}
