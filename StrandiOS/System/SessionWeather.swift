import Foundation
import WhoopStore

/// The weather during a session with a route: temperature, feels-like, wind and the sky, from Open-Meteo
/// (open-meteo.com, free, no key, no account). Off unless the wearer turns it on, because it is the one
/// thing here that sends anything about a session off the phone: the route's start, rounded to about
/// 1 km, and the session's date. Nothing is asked for while Route privacy hides all maps. Each session
/// is looked up once and kept, so opening it again costs nothing.
enum SessionWeather {
    struct Reading: Codable, Equatable {
        var tempC: Double
        var feelsC: Double?
        var windKmh: Double?
        /// WMO weather code: 0 clear, 1–3 cloud, 45–48 fog, 51–67 drizzle and rain, 71–77 snow,
        /// 80–82 showers, 95–99 thunder.
        var code: Int?
    }

    static let enabledKey = "noop.weather.on"
    private static let cacheKey = "noop.weather.cache"
    /// Up to 400 readings, rewritten with each new one and shown by no `@AppStorage` view: kept in the quiet store.
    private static let store = UserDefaults.bookkeeping(moving: [cacheKey])
    /// Two decimals of a degree: about 1.1 km north–south.
    static func rounded(_ degrees: Double) -> Double { (degrees * 100).rounded() / 100 }

    static var enabled: Bool { UserDefaults.standard.bool(forKey: enabledKey) }

    static func cached(_ row: WorkoutRow) -> Reading? {
        cache[RouteStore.key(startTs: row.startTs, sport: row.sport)]
    }

    /// The session's weather, from the cache or one request. Nil when off, hidden, routeless or offline.
    static func reading(for row: WorkoutRow) async -> Reading? {
        // Off means off: weather kept from before is not shown either.
        guard enabled else { return nil }
        if let hit = cached(row) { return hit }
        guard !RoutePrivacyStore.rule(sessionStart: row.startTs).hideAll,
              let route = RouteStore.load(startTs: row.startTs, sport: row.sport),
              let start = RouteMath.decode(route.polyline).first else { return nil }
        let mid = row.startTs + max(0, row.endTs - row.startTs) / 2
        guard let reading = await fetch(lat: rounded(start.lat), lon: rounded(start.lon), at: mid) else { return nil }
        var map = cache
        map[RouteStore.key(startTs: row.startTs, sport: row.sport)] = reading
        if map.count > 400 { map = Dictionary(uniqueKeysWithValues: map.sorted { $0.key > $1.key }.prefix(400).map { ($0.key, $0.value) }) }
        if let data = try? JSONEncoder().encode(map) { store.set(data, forKey: cacheKey) }
        return reading
    }

    private static var cache: [String: Reading] {
        store.data(forKey: cacheKey).flatMap { try? JSONDecoder().decode([String: Reading].self, from: $0) } ?? [:]
    }

    /// The forecast service keeps the last few months; the archive answers older days.
    private static func fetch(lat: Double, lon: Double, at ts: Int) async -> Reading? {
        let day = Date(timeIntervalSince1970: TimeInterval(ts)).formatted(.iso8601.year().month().day())
        let recent = Date().timeIntervalSince1970 - Double(ts) < 80 * 86_400
        let host = recent ? "https://api.open-meteo.com/v1/forecast" : "https://archive-api.open-meteo.com/v1/archive"
        guard var url = URLComponents(string: host) else { return nil }
        url.queryItems = [
            .init(name: "latitude", value: String(format: "%.2f", lat)),
            .init(name: "longitude", value: String(format: "%.2f", lon)),
            .init(name: "hourly", value: "temperature_2m,apparent_temperature,wind_speed_10m,weather_code"),
            .init(name: "start_date", value: day), .init(name: "end_date", value: day),
            .init(name: "timezone", value: "GMT"),
        ]
        guard let u = url.url else { return nil }
        var req = URLRequest(url: u)
        req.timeoutInterval = 15
        guard let (data, response) = try? await URLSession.shared.data(for: req),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let hourly = obj["hourly"] as? [String: Any],
              let times = hourly["time"] as? [String] else { return nil }
        // Hours are "yyyy-MM-ddTHH:mm" in GMT; take the one nearest the session's middle.
        let hour = Calendar(identifier: .gregorian).dateComponents(in: TimeZone(identifier: "GMT")!, from: Date(timeIntervalSince1970: TimeInterval(ts)))
        let i = min(times.count - 1, max(0, (hour.hour ?? 0) + ((hour.minute ?? 0) >= 30 ? 1 : 0)))
        func value(_ key: String) -> Double? { (hourly[key] as? [Any]).flatMap { i < $0.count ? $0[i] as? Double : nil } }
        guard let temp = value("temperature_2m") else { return nil }
        return Reading(tempC: temp, feelsC: value("apparent_temperature"), windKmh: value("wind_speed_10m"),
                       code: value("weather_code").map { Int($0) })
    }

    /// The SF Symbol and a word for the sky, by WMO code.
    static func sky(_ code: Int?) -> (symbol: String, word: String) {
        switch code ?? -1 {
        case 0: ("sun.max.fill", String(localized: "weather.clear", defaultValue: "Clear", comment: "Weather during a workout: a clear sky"))
        case 1, 2: ("cloud.sun.fill", String(localized: "Partly cloudy", comment: "Weather during a workout"))
        case 3: ("cloud.fill", String(localized: "Cloudy", comment: "Weather during a workout"))
        case 45, 48: ("cloud.fog.fill", String(localized: "Fog", comment: "Weather during a workout"))
        case 51...57: ("cloud.drizzle.fill", String(localized: "Drizzle", comment: "Weather during a workout"))
        case 61...67, 80...82: ("cloud.rain.fill", String(localized: "Rain", comment: "Weather during a workout"))
        case 71...77, 85, 86: ("cloud.snow.fill", String(localized: "Snow", comment: "Weather during a workout"))
        case 95...99: ("cloud.bolt.rain.fill", String(localized: "Thunder", comment: "Weather during a workout"))
        default: ("thermometer.medium", String(localized: "Weather", comment: "Weather during a workout"))
        }
    }
}
