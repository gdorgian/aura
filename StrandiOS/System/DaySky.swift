import Foundation

/// The sky over Today: the weather now where the wearer is, read from Open-Meteo for the place the water
/// goal already uses (`DayWeather`). Off by default; turned on in Settings › Look and feel. At most one request
/// every 30 minutes, sending only that place (a city's centre, or a position rounded to about 1 km).
enum DaySky {
    /// What the sky looks like, from the WMO weather code.
    enum Condition: String, Codable, CaseIterable {
        case clear, partly, cloudy, fog, drizzle, rain, downpour, snow, storm

        static func from(wmo code: Int) -> Condition {
            switch code {
            case 0: .clear
            case 1, 2: .partly
            case 3: .cloudy
            case 45, 48: .fog
            case 51...57: .drizzle
            case 65, 67, 82: .downpour
            case 61...67, 80, 81: .rain
            case 71...77, 85, 86: .snow
            case 95...99: .storm
            default: .cloudy
            }
        }

        /// Rain of any kind falling.
        var isWet: Bool { [.drizzle, .rain, .downpour, .storm].contains(self) }

        var symbol: String {
            switch self {
            case .clear: "sun.max.fill"
            case .partly: "cloud.sun.fill"
            case .cloudy: "cloud.fill"
            case .fog: "cloud.fog.fill"
            case .drizzle: "cloud.drizzle.fill"
            case .rain: "cloud.rain.fill"
            case .downpour: "cloud.heavyrain.fill"
            case .snow: "cloud.snow.fill"
            case .storm: "cloud.bolt.rain.fill"
            }
        }
    }

    /// Where the sun is: the seven lights the sky changes through. Dawn is the first 45 minutes after sunrise,
    /// golden the last hour before sunset, blue the 40 minutes after it.
    enum Light: String, Codable, CaseIterable {
        case dawn, morning, noon, evening, golden, blue, night

        /// A sun for this light when the real one cannot be worked out (no place, or a forced sky).
        var typicalSun: (altitude: Double, azimuth: Double) {
            switch self {
            case .dawn: (3, 115)
            case .morning: (18, 135)
            case .noon: (32, 180)
            case .evening: (14, 228)
            case .golden: (4, 242)
            case .blue: (-4, 250)
            case .night: (-25, 300)
            }
        }

        static func at(_ date: Date, isDay: Bool, sunrise: Date?, sunset: Date?) -> Light {
            if let sunrise, let sunset {
                let fromRise = date.timeIntervalSince(sunrise), toSet = sunset.timeIntervalSince(date)
                if fromRise >= 0 && fromRise < 45 * 60 { return .dawn }
                if toSet > 0 && toSet <= 60 * 60 { return .golden }
                if toSet <= 0 && toSet > -40 * 60 { return .blue }
                if fromRise < 0 || toSet <= 0 { return .night }
            } else if !isDay { return .night }
            switch Calendar.current.component(.hour, from: date) {
            case ..<10: return .morning
            case 10..<16: return .noon
            default: return .evening
            }
        }
    }

    struct Now: Codable, Equatable {
        var condition: Condition
        let tempC: Double
        let isDay: Bool
        let at: Date
        let place: String
        // Added with the wider sky; a reading kept before them decodes with none.
        var windKmh: Double?
        var sunrise: Date?
        var sunset: Date?
        // Added with the lit clouds (3 Dec 2026): cover per layer 0...1, the wind's direction (degrees it comes
        // from), and the place, for the sun's real position.
        var cloudLow: Double?
        var cloudMid: Double?
        var cloudHigh: Double?
        var windFrom: Double?
        var visibilityM: Double?
        var lat: Double?
        var lon: Double?
        /// Rain or snow in the last 15 minutes, mm (Open-Meteo `precipitation`; added 5 Dec 2026).
        var precipMm: Double?

        /// How hard it is raining, mm an hour, when the reading says.
        var rainPerHour: Double? { precipMm.map { $0 * 4 } }
        /// Snow in the last 15 minutes, cm (Open-Meteo `snowfall`; added 5 Dec 2026).
        var snowCm: Double?
        /// How hard it is snowing, cm an hour, when the reading says.
        var snowPerHour: Double? { snowCm.map { $0 * 4 } }
        /// Of the rain in the last 15 minutes, the mm that fell as showers from heaped cloud (Open-Meteo
        /// `showers`, convective), not from a wide steady deck (added 11 Dec 2026; nil in older readings).
        var showersMm: Double?

        var windy: Bool { (windKmh ?? 0) >= 30 }
        var hot: Bool { tempC >= 30 }
        /// Cloud in each layer: the reading's, or from the weather code when the reading has none.
        var layers: Clouds {
            #if DEBUG
            // `--noop-clouds 30,80,20`: low, mid and high cover in percent.
            if let i = CommandLine.arguments.firstIndex(of: "--noop-clouds"), i + 1 < CommandLine.arguments.count {
                let v = CommandLine.arguments[i + 1].split(separator: ",").compactMap { Double($0) }.map { $0 / 100 }
                if v.count == 3 { return Clouds(low: v[0], mid: v[1], high: v[2]) }
            }
            #endif
            if let cloudLow, let cloudMid, let cloudHigh { return Clouds(low: cloudLow, mid: cloudMid, high: cloudHigh) }
            return Clouds.typical(condition)
        }

        /// Where the sun is: its height above the horizon and its compass bearing, both in degrees.
        func sun(at date: Date = Date()) -> (altitude: Double, azimuth: Double) {
            #if DEBUG
            if let i = CommandLine.arguments.firstIndex(of: "--noop-sun"), i + 1 < CommandLine.arguments.count {
                let v = CommandLine.arguments[i + 1].split(separator: ",").compactMap { Double($0) }
                if v.count == 2 { return (v[0], v[1]) }
            }
            #endif
            if let lat, let lon { return DaySky.sunPosition(at: date, lat: lat, lon: lon) }
            return light(at: date).typicalSun
        }

        /// The moon now, at the reading's place (Athens's latitude when a forced sky has none).
        func moon(at date: Date = Date()) -> DaySky.Moon {
            #if DEBUG
            // `--noop-moon 30,200,12`: height, bearing and age in days (0 new, 14.8 full).
            if let i = CommandLine.arguments.firstIndex(of: "--noop-moon"), i + 1 < CommandLine.arguments.count {
                let v = CommandLine.arguments[i + 1].split(separator: ",").compactMap { Double($0) }
                if v.count == 3 {
                    let turn = (v[2] / 29.53).truncatingRemainder(dividingBy: 1) * 360
                    let e = turn <= 180 ? turn : 360 - turn
                    return DaySky.Moon(altitude: v[0], azimuth: v[1], illumination: (1 - cos(e * .pi / 180)) / 2,
                                       elongation: e, waxing: turn < 180)
                }
            }
            #endif
            // `--noop-sky clear-night-fullmoon`, in every build: a full moon 40° up in the south.
            if let i = CommandLine.arguments.firstIndex(of: "--noop-sky"), i + 1 < CommandLine.arguments.count,
               CommandLine.arguments[i + 1].split(separator: "-").contains("fullmoon") {
                return DaySky.Moon(altitude: 40, azimuth: 180, illumination: 1, elongation: 180, waxing: false)
            }
            return DaySky.moon(at: date, lat: lat ?? 37.98, lon: lon ?? 23.73)
        }

        func light(at date: Date = Date()) -> Light {
            // In every build: the phone's lag recordings run the shipped build under a fixed sky.
            if let i = CommandLine.arguments.firstIndex(of: "--noop-sky"), i + 1 < CommandLine.arguments.count {
                let parts = CommandLine.arguments[i + 1].split(separator: "-").map(String.init)
                if parts.count > 1, let forced = Light(rawValue: parts[1]) { return forced }
            }
            return .at(date, isDay: isDay, sunrise: sunrise, sunset: sunset)
        }
    }

    // MARK: Rainbow

    /// Whether the weather now can put a rainbow in the sky (11 Dec 2026: the old rule drew one through
    /// every winter hour of rain with broken cloud). A bow needs the sun shining on falling rain behind the
    /// wearer: in practice a shower passing while the sky toward the sun is open, never a steady frontal
    /// rain under a closed deck, and never drizzle, whose drops are too small to split the colours.
    /// - `showersMm`: the share of the rain that fell as showers decides showers against steady rain; a
    ///   reading without it (older ones) gives no bow.
    /// - Rain, not sleet or snow: above 3 °C.
    /// - The sun 2° to 40° up: the bow's top stands 42° less the sun's height above the horizon.
    /// - An open sky toward the sun: no closed or near-closed deck, and gaps through the low and mid cloud.
    /// - Light rain where the wearer is: in the heart of a heavy shower the sun is hidden.
    static func rainbowWeather(condition: Condition, sunAltitude: Double, clouds: Clouds, tempC: Double,
                               precipMm: Double?, showersMm: Double?) -> Bool {
        guard condition == .rain, tempC > 3, (2...40).contains(sunAltitude) else { return false }
        guard let showersMm, showersMm >= 0.05 else { return false }
        let precip = max(precipMm ?? 0, showersMm)
        guard showersMm / precip > 0.5, precip * 4 <= 6 else { return false }
        let deck = max(clouds.low, clouds.mid)
        return deck < 0.75 && (1 - clouds.low) * (1 - clouds.mid) > 0.3
    }

    /// Whether the weather now can put a 22° halo round the sun or a bright moon: an even sheet of high ice cloud
    /// (cirrostratus) with almost no cloud below it, never in rain, snow or fog. A halo is an uncommon sight, so the
    /// veil must be near-closed (it showed too often at 55% high cover with 40% below).
    static func haloWeather(condition: Condition, clouds: Clouds) -> Bool {
        [.clear, .partly, .cloudy].contains(condition) && clouds.high >= 0.8 && max(clouds.low, clouds.mid) <= 0.15
    }

    /// The least lit share of the moon that a halo rings: only a bright moon lights the veil enough to show one.
    static let haloMoonLit = 0.7

    /// How long one rainbow shows after a reading: a bow lasts minutes, as long as a shower takes to pass
    /// with the sun on it, so it fades long before the next reading 30 minutes later.
    static let rainbowSpan: TimeInterval = 10 * 60

    /// Lunar eclipses with an umbral phase, 2026-2030, from NASA's five-millennium catalogue (greatest eclipse
    /// UTC, umbral magnitude, partial phase in minutes; read 5 Dec 2026). A penumbral eclipse barely shows and
    /// is left out. Durations marked ~ are rounded from the catalogue.
    static let lunarEclipses: [(greatest: Date, magnitude: Double, partialMinutes: Double)] = [
        ("2026-03-03T11:34:52Z", 1.151, 207), ("2026-08-28T04:14:04Z", 0.930, 198),
        ("2028-01-12T04:14:13Z", 0.066, 56), ("2028-07-06T18:20:57Z", 0.389, 140),
        ("2028-12-31T16:53:15Z", 1.246, 209), ("2029-06-26T03:23:22Z", 1.844, 220),
        ("2029-12-20T22:43:12Z", 1.117, 213), ("2030-06-15T18:34:34Z", 0.502, 144),
    ].compactMap { raw in ISO8601DateFormatter().date(from: raw.0).map { ($0, raw.1, raw.2) } }

    /// How much of the moon the earth's shadow covers at `date`, 0...1 (1: the whole disc, a total eclipse).
    static func eclipseShadow(at date: Date) -> Double {
        #if DEBUG
        // `--noop-eclipse 0.6`: the shadow over that share of the moon.
        if let i = CommandLine.arguments.firstIndex(of: "--noop-eclipse"), i + 1 < CommandLine.arguments.count,
           let v = Double(CommandLine.arguments[i + 1]) { return min(1, max(0, v)) }
        #endif
        for e in lunarEclipses {
            let half = e.partialMinutes * 30
            let off = abs(date.timeIntervalSince(e.greatest))
            guard off < half else { continue }
            // The shadow's edge crosses the disc at an even pace: deepest at greatest eclipse.
            return min(1, e.magnitude * (1 - off / half) * 1.15)
        }
        return 0
    }

    // MARK: Fog

    /// Fog is air you cannot see 1 km through, mist 1 to 5 km. A model's fog code is trusted below 2 km, a margin
    /// over the 1 km line for the model's coarse visibility; above it the eye sees a sky, not fog (11 Dec 2026:
    /// a fog code with 37 km visibility drew fog over a clear night).
    static let fogVisibilityM: Double = 2000

    /// Whether the visibility allows fog. A reading without one keeps what the weather code says.
    static func fogSeen(visibilityM: Double?) -> Bool { visibilityM.map { $0 < fogVisibilityM } ?? true }

    /// The sky by its cover alone, as `blend` names it when no weather stands out.
    static func coverCondition(total: Double) -> Condition { total < 0.15 ? .clear : total < 0.65 ? .partly : .cloudy }

    /// A reading's fog checked against its visibility: a fog code the visibility contradicts falls through to
    /// the sky its cloud gives, the three layers overlapping at random. Kept readings are checked as they are
    /// read, so one taken before this rule stops showing fog without waiting for the next reading.
    static func fogChecked(_ now: Now) -> Now {
        guard now.condition == .fog, !fogSeen(visibilityM: now.visibilityM) else { return now }
        var checked = now
        let c = now.layers
        checked.condition = coverCondition(total: 1 - (1 - c.low) * (1 - c.mid) * (1 - c.high))
        return checked
    }

    /// Cloud cover in the three layers of sky, each 0...1: low heaps, mid sheets, high streaks.
    struct Clouds: Equatable {
        var low: Double
        var mid: Double
        var high: Double

        /// What each weather code usually looks like, for a reading without layers.
        static func typical(_ c: Condition) -> Clouds {
            switch c {
            case .clear: Clouds(low: 0, mid: 0, high: 0.1)
            case .partly: Clouds(low: 0.35, mid: 0.1, high: 0.3)
            // The weather code for "overcast": a closed deck.
            case .cloudy: Clouds(low: 0.7, mid: 0.97, high: 0.3)
            case .fog: Clouds(low: 0.9, mid: 0.3, high: 0)
            case .drizzle: Clouds(low: 0.8, mid: 0.8, high: 0.2)
            case .rain, .snow: Clouds(low: 0.9, mid: 0.9, high: 0.3)
            case .downpour, .storm: Clouds(low: 1, mid: 1, high: 0.5)
            }
        }
    }

    /// The sun's height and compass bearing (degrees from north, clockwise) at a place: the low-precision
    /// formulas of the Astronomical Almanac, good to about a hundredth of a degree for a sky picture.
    static func sunPosition(at date: Date, lat: Double, lon: Double) -> (altitude: Double, azimuth: Double) {
        let n = daysFromJ2000(date)
        let (long, lat0) = (sunLongitude(n), 0.0)
        return horizontal(eclipticLong: long, eclipticLat: lat0, n: n, lat: lat, lon: lon)
    }

    /// The moon now: where it stands, how much of it is lit, and whether it is growing.
    struct Moon: Equatable {
        var altitude: Double
        var azimuth: Double
        /// The lit part of the disc, 0 at new moon to 1 at full.
        var illumination: Double
        /// Angle between the moon and the sun seen from here, 0...180 degrees.
        var elongation: Double
        var waxing: Bool
    }

    /// The moon's place and phase: the main terms of its orbit (Meeus, ch. 47), about half a degree, plus
    /// its parallax, which lowers it by up to a degree near the horizon.
    static func moon(at date: Date, lat: Double, lon: Double) -> Moon {
        let rad = Double.pi / 180
        let n = daysFromJ2000(date)
        let l = 218.316 + 13.176396 * n
        let m = (134.963 + 13.064993 * n) * rad
        let f = (93.272 + 13.229350 * n) * rad
        let d = (297.850 + 12.190749 * n) * rad
        let ms = (357.529 + 0.98560028 * n) * rad
        let long = wrap(l + 6.289 * sin(m) + 1.274 * sin(2 * d - m) + 0.658 * sin(2 * d)
                        + 0.214 * sin(2 * m) - 0.186 * sin(ms) - 0.114 * sin(2 * f))
        let latE = 5.128 * sin(f)
        var pos = horizontal(eclipticLong: long, eclipticLat: latE, n: n, lat: lat, lon: lon)
        pos.altitude -= 0.95 * cos(pos.altitude * rad)
        let gap = wrap(long - sunLongitude(n))
        let elong = acos(cos(latE * rad) * cos(gap * rad)) / rad
        return Moon(altitude: pos.altitude, azimuth: pos.azimuth, illumination: (1 - cos(elong * rad)) / 2,
                    elongation: elong, waxing: gap < 180)
    }

    private static func wrap(_ x: Double) -> Double { let r = x.truncatingRemainder(dividingBy: 360); return r < 0 ? r + 360 : r }
    private static func daysFromJ2000(_ date: Date) -> Double { date.timeIntervalSince1970 / 86_400 + 2_440_587.5 - 2_451_545.0 }

    /// The sun's ecliptic longitude, degrees.
    private static func sunLongitude(_ n: Double) -> Double {
        let anomaly = wrap(357.528 + 0.9856003 * n) * Double.pi / 180
        return wrap(280.460 + 0.9856474 * n + 1.915 * sin(anomaly) + 0.020 * sin(2 * anomaly))
    }

    /// A point on the sky (right ascension and declination, degrees) to height and bearing at a place and time.
    static func horizontal(ra: Double, dec: Double, at date: Date, lat: Double, lon: Double) -> (altitude: Double, azimuth: Double) {
        let rad = Double.pi / 180
        let n = daysFromJ2000(date)
        let hour = (wrap(280.46061837 + 360.98564736629 * n + lon) - ra) * rad
        let d = dec * rad, phi = lat * rad
        let alt = asin(sin(phi) * sin(d) + cos(phi) * cos(d) * cos(hour))
        let az = atan2(-cos(d) * sin(hour), sin(d) * cos(phi) - cos(d) * sin(phi) * cos(hour))
        return (alt / rad, wrap(az / rad))
    }

    /// A point on the galaxy's own map (longitude l, latitude b, degrees) to right ascension and declination,
    /// J2000: the north galactic pole stands at 192.85948°, +27.12825°.
    static func equatorial(galacticL l: Double, b: Double) -> (ra: Double, dec: Double) {
        let rad = Double.pi / 180
        let poleRA = 192.85948 * rad, poleDec = 27.12825 * rad, ncp = 122.93192 * rad
        let lr = l * rad, br = b * rad
        let dec = asin(sin(br) * sin(poleDec) + cos(br) * cos(poleDec) * cos(ncp - lr))
        let ra = poleRA + atan2(cos(br) * sin(ncp - lr), sin(br) * cos(poleDec) - cos(br) * sin(poleDec) * cos(ncp - lr))
        return (wrap(ra / rad), dec / rad)
    }

    /// The year's main meteor showers: their peak night and the point in the sky their meteors fly from.
    struct Shower {
        let name: String
        let month: Int
        let day: Int
        let ra: Double
        let dec: Double
        /// Meteors an hour under a dark sky at the peak, roughly: how often one crosses the sky.
        let rate: Double
    }

    /// Radiants from the International Meteor Organization's calendar (checked 3 Dec 2026); the Geminids' and
    /// Ursids' are from memory, as are the rates.
    static let showers: [Shower] = [
        Shower(name: "Quadrantids", month: 1, day: 3, ra: 229.5, dec: 49.5, rate: 110),
        Shower(name: "Lyrids", month: 4, day: 22, ra: 271, dec: 34, rate: 18),
        Shower(name: "Eta Aquariids", month: 5, day: 6, ra: 338, dec: -1, rate: 50),
        Shower(name: "Perseids", month: 8, day: 12, ra: 48, dec: 57.6, rate: 100),
        Shower(name: "Orionids", month: 10, day: 21, ra: 95, dec: 15.5, rate: 20),
        Shower(name: "Leonids", month: 11, day: 17, ra: 152, dec: 21.8, rate: 15),
        Shower(name: "Geminids", month: 12, day: 14, ra: 112, dec: 32, rate: 150),
        Shower(name: "Ursids", month: 12, day: 22, ra: 217, dec: 75, rate: 10),
    ]

    /// The shower peaking on the night of `date` (a day either side counts), if any.
    static func shower(on date: Date, calendar: Calendar = .current) -> Shower? {
        #if DEBUG
        if let i = CommandLine.arguments.firstIndex(of: "--noop-shower"), i + 1 < CommandLine.arguments.count {
            return showers.first { $0.name == CommandLine.arguments[i + 1] }
        }
        #endif
        // A night belongs to the evening it starts on: before noon is still last night.
        let evening = calendar.component(.hour, from: date) < 12 ? calendar.date(byAdding: .day, value: -1, to: date) ?? date : date
        let year = calendar.component(.year, from: evening)
        return showers.first { s in
            guard let peak = calendar.date(from: DateComponents(year: year, month: s.month, day: s.day)) else { return false }
            let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: peak), to: calendar.startOfDay(for: evening)).day ?? 99
            return abs(days) <= 1
        }
    }

    // MARK: Aurora

    /// The Earth's magnetic latitude of a place: its angle from the magnetic equator, from the geomagnetic
    /// north pole at about 80.8° N, 72.8° W (IGRF, 2025; from memory, and it drifts a little each year).
    static func magneticLatitude(lat: Double, lon: Double) -> Double {
        let rad = Double.pi / 180
        let poleLat = 80.8 * rad, poleLon = -72.8 * rad
        let s = sin(lat * rad) * sin(poleLat) + cos(lat * rad) * cos(poleLat) * cos(lon * rad - poleLon)
        return asin(s) / rad
    }

    /// How far inside the aurora's reach a place is, in degrees of magnetic latitude: above 0 it shows on the
    /// poleward horizon, higher the further in. The reach is about 66° less 3° for each step of Kp, a rule of
    /// thumb (from memory) that puts Kp 9 at about 39°, as the May 2024 storm reached northern Greece.
    static func auroraReach(kp: Double, lat: Double, lon: Double) -> Double {
        abs(magneticLatitude(lat: lat, lon: lon)) - (66 - 3 * kp)
    }

    private static let kpKey = "noop.today.sky.kp"   // "kp|unix seconds of the reading"

    /// Its own store for the readings kept: each new reading is a new value, and a write to
    /// `UserDefaults.standard` redraws every view holding `@AppStorage` (8 Dec 2026).
    private static let store = UserDefaults.bookkeeping(moving: [nowKey, kpKey])

    /// The planetary Kp index for now, as last read (at most three hours old), or nil.
    static var kp: Double? {
        #if DEBUG
        if let i = CommandLine.arguments.firstIndex(of: "--noop-kp"), i + 1 < CommandLine.arguments.count {
            return Double(CommandLine.arguments[i + 1])
        }
        #endif
        let v = (store.string(forKey: kpKey) ?? "").split(separator: "|").compactMap { Double($0) }
        guard v.count == 2, Date().timeIntervalSince1970 - v[1] < 3 * 3600 else { return nil }
        return v[0]
    }

    /// Reads NOAA's Kp for the three hours now (observed, or forecast when not yet observed), at most every
    /// three hours. Sends nothing but the request.
    static func refreshKp(now date: Date = Date()) async {
        guard kp == nil, let url = URL(string: "https://services.swpc.noaa.gov/products/noaa-planetary-k-index-forecast.json")
        else { return }
        var req = URLRequest(url: url)
        req.timeoutInterval = 15
        guard let (data, response) = try? await URLSession.shared.data(for: req),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        let current = rows.last { row in
            guard let tag = row["time_tag"] as? String, let start = f.date(from: tag) else { return false }
            return start <= date
        }
        guard let value = (current?["kp"] as? NSNumber)?.doubleValue else { return }
        store.setIfChanged("\(value)|\(date.timeIntervalSince1970)", forKey: kpKey)
    }

    /// A point on the ecliptic to height and bearing at a place.
    private static func horizontal(eclipticLong: Double, eclipticLat: Double, n: Double, lat: Double, lon: Double)
        -> (altitude: Double, azimuth: Double) {
        let rad = Double.pi / 180
        let lam = eclipticLong * rad, beta = eclipticLat * rad
        let eps = (23.439 - 0.0000004 * n) * rad
        let ra = atan2(sin(lam) * cos(eps) - tan(beta) * sin(eps), cos(lam))
        let dec = asin(sin(beta) * cos(eps) + cos(beta) * sin(eps) * sin(lam))
        let hour = wrap(280.46061837 + 360.98564736629 * n + lon) * rad - ra
        let phi = lat * rad
        let alt = asin(sin(phi) * sin(dec) + cos(phi) * cos(dec) * cos(hour))
        let az = atan2(-cos(dec) * sin(hour), sin(dec) * cos(phi) - cos(dec) * sin(phi) * cos(hour))
        return (alt / rad, wrap(az / rad))
    }

    /// What stands under the sky, when the wearer picks one (off by default). `daily` turns through the five,
    /// one a day.
    enum Land: String, CaseIterable {
        case none, daily, mountains, hills, sea, city, forest

        static let scenes: [Land] = [.mountains, .sea, .forest, .hills, .city]

        var title: String {
            switch self {
            case .none: String(localized: "Off")
            case .daily: String(localized: "A new one each day")
            case .mountains: String(localized: "Mountains")
            case .hills: String(localized: "Hills")
            case .sea: String(localized: "Sea")
            case .city: String(localized: "City")
            case .forest: String(localized: "Forest")
            }
        }

        /// The scene to draw on `date`: the chosen one, or today's turn.
        func scene(on date: Date = Date()) -> Land {
            guard self == .daily else { return self }
            let day = Calendar.current.ordinality(of: .day, in: .era, for: date) ?? 0
            return Self.scenes[day % Self.scenes.count]
        }
    }

    static let landKey = "noop.today.sky.land"

    static var land: Land {
        #if DEBUG
        if let i = CommandLine.arguments.firstIndex(of: "--noop-land"), i + 1 < CommandLine.arguments.count,
           let forced = Land(rawValue: CommandLine.arguments[i + 1]) { return forced }
        #endif
        return Land(rawValue: UserDefaults.standard.string(forKey: landKey) ?? "") ?? .none
    }

    static let enabledKey = "noop.today.sky"
    private static let nowKey = "noop.today.sky.now"

    /// The switch in every theme with a background of its own: off until the wearer turns it on there, and off again with
    /// the next theme.
    static let themedKey = "noop.today.sky.themed"

    /// The weather sky under the theme now. Aura, Dials and Donuts share one switch, the other themes the second.
    static var enabled: Bool {
        get { UserDefaults.standard.bool(forKey: key(for: .current)) }
        set { UserDefaults.standard.set(newValue, forKey: key(for: .current)) }
    }

    static func key(for theme: NoopHeroFamily) -> String { theme.wearsSky ? enabledKey : themedKey }

    /// `--noop-sky-off clouds,weather,drops,edges,finish`: parts of the sky left out, to measure on the phone what
    /// each costs (7 Dec 2026). `finish` is the sky's saturation and its fade into the page.
    static let testOff: Set<String> = {
        guard let i = CommandLine.arguments.firstIndex(of: "--noop-sky-off"), i + 1 < CommandLine.arguments.count else { return [] }
        return Set(CommandLine.arguments[i + 1].split(separator: ",").map(String.init))
    }()

    /// The sky `--noop-sky` asks for, built once: built at each read it carried a new time, so every refresh on
    /// Today kept a "new" sky and redrew the page, and the refresh fetched the weather under it (8 Dec 2026).
    private static let forced: Now? = {
        // `--noop-sky rain-evening[-windy][-hot|-cold][-mm6][-cm2][-vis300][-showers][-veil][-fullmoon]`: any sky, for checking each look without the weather;
        // `mm6` rains 6 mm an hour. In every build: the phone's lag recordings run the shipped build under a
        // fixed sky, because what a frame costs changes with the weather drawn behind the page (7 Dec 2026).
        if let i = CommandLine.arguments.firstIndex(of: "--noop-sky"), i + 1 < CommandLine.arguments.count {
            let parts = CommandLine.arguments[i + 1].split(separator: "-").map(String.init)
            let light = parts.count > 1 ? Light(rawValue: parts[1]) ?? .noon : .noon
            var forced = Now(condition: Condition(rawValue: parts.first ?? "") ?? .clear, tempC: parts.contains("hot") ? 34 : parts.contains("cold") ? -6 : 14,
                             isDay: light != .night && light != .blue, at: Date(), place: "Athens",
                             windKmh: parts.contains("windy") ? 40 : 8)
            if let mm = parts.first(where: { $0.hasPrefix("mm") }).flatMap({ Double($0.dropFirst(2)) }) {
                forced.precipMm = mm / 4
            }
            // `showers`: a shower passing with the sky open toward the sun, 1.2 mm an hour unless `mm` says,
            // under broken heaps: what a rainbow needs when the sun is 2° to 40° up (`rain-golden-showers`).
            if parts.contains("showers") {
                forced.precipMm = forced.precipMm ?? 0.3
                forced.showersMm = forced.precipMm
                forced.cloudLow = 0.45; forced.cloudMid = 0.15; forced.cloudHigh = 0.2
            }
            // `veil`: an even sheet of high ice cloud over clear air, what a 22° halo needs (`clear-morning-veil`).
            if parts.contains("veil") {
                forced.cloudLow = 0.05; forced.cloudMid = 0.05; forced.cloudHigh = 0.9
            }
            // `vis300`: 300 m visibility. Fog without it stays fog; `fog-night-vis36900` is a fog code the
            // visibility contradicts, which shows the sky its cloud gives.
            if let vis = parts.first(where: { $0.hasPrefix("vis") }).flatMap({ Double($0.dropFirst(3)) }) {
                forced.visibilityM = vis
            }
            // `cm2`: snows 2 cm an hour.
            if let cm = parts.first(where: { $0.hasPrefix("cm") }).flatMap({ Double($0.dropFirst(2)) }) {
                forced.snowCm = cm / 4
            }
            return fogChecked(forced)
        }
        return nil
    }()

    /// The last reading kept, when the sky is on and a place is set.
    static var now: Now? {
        guard enabled else { return nil }
        if let forced { return forced }
        guard DayWeather.source != .off, let data = store.data(forKey: nowKey) else { return nil }
        // The shell reads this in its body: decode only when the kept reading changed.
        if let decoded, decoded.data == data { return decoded.now }
        let now = (try? JSONDecoder().decode(Now.self, from: data)).map(fogChecked)
        decoded = now.map { (data, $0) }
        return now
    }

    /// The kept reading as last decoded, with the data it came from. Read on the main thread.
    nonisolated(unsafe) private static var decoded: (data: Data, now: Now)?

    /// The last try that kept no reading. An offline phone then waits 5 minutes before it asks again for the
    /// same place, instead of asking on every data notice.
    @MainActor private static var failedTry: (place: String?, at: Date)?

    /// Reads the weather now, at most every 30 minutes. Returns true when a new reading was kept.
    @MainActor
    static func refresh(now date: Date = Date()) async -> Bool {
        guard forced == nil, enabled, DayWeather.source != .off else { return false }
        // A new place reads at once; the same place at most every 30 minutes.
        if let last = now, last.place == DayWeather.place?.name, date.timeIntervalSince(last.at) < 30 * 60 { return false }
        if let failed = failedTry, failed.place == DayWeather.place?.name, date.timeIntervalSince(failed.at) < 5 * 60 {
            return false
        }
        let placeBefore = DayWeather.place?.name
        _ = await DayWeather.refresh(now: date)
        await refreshKp(now: date)
        guard let place = DayWeather.place, let read = await fetch(place) else {
            // A try cut short (the page left) is not a failure.
            if !Task.isCancelled { failedTry = (placeBefore, date) }
            return false
        }
        failedTry = nil
        let kept = Now(condition: read.condition, tempC: read.tempC, isDay: read.isDay, at: date, place: place.name,
                       windKmh: read.windKmh, sunrise: read.sunrise, sunset: read.sunset,
                       cloudLow: read.low, cloudMid: read.mid, cloudHigh: read.high, windFrom: read.windFrom,
                       visibilityM: read.visibility, lat: place.lat, lon: place.lon, precipMm: read.precipitation,
                       snowCm: read.snowfall, showersMm: read.showers)
        store.setIfChanged(try? JSONEncoder().encode(kept), forKey: nowKey)
        return true
    }

    private struct Read {
        let condition: Condition
        let tempC: Double
        let isDay: Bool
        let windKmh: Double?
        let sunrise: Date?
        let sunset: Date?
        let low: Double?, mid: Double?, high: Double?
        let windFrom: Double?
        let visibility: Double?
        let precipitation: Double?
        let snowfall: Double?
        let showers: Double?
    }

    /// One weather model's reading for the current hour.
    struct ModelRead: Equatable {
        let code: Int
        /// Cloud cover in all, low, middle and high, 0...1.
        let total: Double, low: Double, mid: Double, high: Double
        /// Millimetres in the hour.
        let precipitation: Double
        /// ECMWF's model: the steadiest of them, so its word counts twice when the models disagree on rain.
        let leading: Bool
        /// Millimetres in the quarter hour that fell as showers (convective).
        var showers: Double = 0
    }

    /// The weather models read side by side: Open-Meteo's best match alone called a drizzly,
    /// cloud-banded evening clear, while ECMWF had drizzle and the UK model 88 % cloud.
    static let blendModels = ["ecmwf_ifs025", "icon_seamless", "gfs_seamless", "meteofrance_seamless", "ukmo_seamless"]

    /// The models' current hour blended over the best-match reading: cloud is their average, so one model's
    /// clear sky no longer erases the cloud the others see. Storms, snow, rain and fog each show when at least
    /// two votes say so (ECMWF counts two), in that order, fog the best match reads before rain; rain as the kind the leading model or most of the wet
    /// ones give. What the best match itself reads still stands when the others are quiet. Fog counts only where
    /// the best match's visibility allows it (`fogSeen`).
    static func blend(best: Condition, bestPrecipitation: Double?, models: [ModelRead], visibilityM: Double? = nil)
        -> (condition: Condition, low: Double, mid: Double, high: Double, precipitation: Double?, showers: Double)? {
        guard !models.isEmpty else { return nil }
        let n = Double(models.count)
        let low = models.map(\.low).reduce(0, +) / n, mid = models.map(\.mid).reduce(0, +) / n
        let high = models.map(\.high).reduce(0, +) / n, total = models.map(\.total).reduce(0, +) / n
        func isSnow(_ c: Int) -> Bool { (71...77).contains(c) || (85...86).contains(c) }
        func isStorm(_ c: Int) -> Bool { (95...99).contains(c) }
        func isRainCode(_ c: Int) -> Bool { (51...67).contains(c) || (80...82).contains(c) }
        func votes(_ reads: [ModelRead]) -> Int { reads.reduce(0) { $0 + ($1.leading ? 2 : 1) } }
        let storm = models.filter { isStorm($0.code) }
        let snow = models.filter { isSnow($0.code) }
        let wet = models.filter { !isSnow($0.code) && !isStorm($0.code) && (isRainCode($0.code) || $0.precipitation >= 0.05) }
        let fog = models.filter { $0.code == 45 || $0.code == 48 }
        let wetPrecip = wet.isEmpty ? 0 : wet.map(\.precipitation).reduce(0, +) / Double(wet.count)
        let wetShowers = wet.isEmpty ? 0 : wet.map(\.showers).reduce(0, +) / Double(wet.count)
        let foggy = fogSeen(visibilityM: visibilityM)
        var condition: Condition
        if best == .storm || votes(storm) >= 2 {
            condition = .storm
        } else if best == .snow || (votes(snow) >= 2 && votes(snow) >= votes(wet)) {
            condition = .snow
        } else if best == .fog && foggy {
            condition = .fog
        } else if votes(wet) >= 2 {
            // The kind of rain: the leading model's when it is wet, otherwise the commonest among the wet ones.
            let code = { (r: ModelRead) in isRainCode(r.code) ? r.code : 51 }
            let pick = wet.first(where: \.leading).map(code)
                ?? Dictionary(grouping: wet.map(code), by: { $0 }).max { $0.value.count < $1.value.count }?.key ?? 51
            condition = Condition.from(wmo: pick)
        } else if best.isWet {
            condition = best
        } else if votes(fog) >= 2 && foggy {
            condition = .fog
        } else {
            condition = coverCondition(total: total)
        }
        let precip = condition.isWet ? max(bestPrecipitation ?? 0, wetPrecip) : bestPrecipitation
        return (condition, low, mid, high, precip, condition.isWet ? wetShowers : 0)
    }

    /// The current hour from each of `blendModels`. Nil when the request fails: the best match then stands alone.
    private static func fetchModels(_ place: DayWeather.Place) async -> [ModelRead]? {
        guard var url = URLComponents(string: "https://api.open-meteo.com/v1/forecast") else { return nil }
        url.queryItems = [
            .init(name: "latitude", value: String(format: "%.2f", place.lat)),
            .init(name: "longitude", value: String(format: "%.2f", place.lon)),
            .init(name: "minutely_15", value: "weather_code,cloud_cover,cloud_cover_low,cloud_cover_mid,cloud_cover_high,precipitation,showers"),
            .init(name: "models", value: blendModels.joined(separator: ",")),
            .init(name: "past_minutely_15", value: "1"),
            .init(name: "forecast_minutely_15", value: "1"),
            .init(name: "timezone", value: "auto"),
        ]
        guard let u = url.url else { return nil }
        var req = URLRequest(url: u)
        req.timeoutInterval = 15
        guard let (data, response) = try? await URLSession.shared.data(for: req),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rows = obj["minutely_15"] as? [String: Any] else { return nil }
        // The latest quarter hour that has passed: the first of the two rows asked for.
        func value(_ key: String, _ model: String) -> Double? {
            ((rows["\(key)_\(model)"] as? [Any])?.first as? NSNumber)?.doubleValue
        }
        let reads = blendModels.compactMap { m -> ModelRead? in
            guard let code = value("weather_code", m) else { return nil }
            return ModelRead(code: Int(code), total: (value("cloud_cover", m) ?? 0) / 100, low: (value("cloud_cover_low", m) ?? 0) / 100,
                             mid: (value("cloud_cover_mid", m) ?? 0) / 100, high: (value("cloud_cover_high", m) ?? 0) / 100,
                             precipitation: value("precipitation", m) ?? 0, leading: m == "ecmwf_ifs025",
                             showers: value("showers", m) ?? 0)
        }
        return reads.isEmpty ? nil : reads
    }

    private static func fetch(_ place: DayWeather.Place) async -> Read? {
        async let models = fetchModels(place)
        guard let best = await fetchBest(place) else { return nil }
        guard let reads = await models,
              let b = blend(best: best.condition, bestPrecipitation: best.precipitation, models: reads,
                                visibilityM: best.visibility) else { return best }
        return Read(condition: b.condition, tempC: best.tempC, isDay: best.isDay, windKmh: best.windKmh,
                    sunrise: best.sunrise, sunset: best.sunset, low: b.low, mid: b.mid, high: b.high,
                    windFrom: best.windFrom, visibility: best.visibility, precipitation: b.precipitation,
                    snowfall: best.snowfall, showers: max(best.showers ?? 0, b.showers))
    }

    private static func fetchBest(_ place: DayWeather.Place) async -> Read? {
        guard var url = URLComponents(string: "https://api.open-meteo.com/v1/forecast") else { return nil }
        url.queryItems = [
            .init(name: "latitude", value: String(format: "%.2f", place.lat)),
            .init(name: "longitude", value: String(format: "%.2f", place.lon)),
            .init(name: "current", value: "temperature_2m,weather_code,is_day,wind_speed_10m,wind_direction_10m,"
                  + "cloud_cover_low,cloud_cover_mid,cloud_cover_high,visibility,precipitation,snowfall,showers"),
            .init(name: "daily", value: "sunrise,sunset"),
            .init(name: "forecast_days", value: "1"),
            .init(name: "timezone", value: "auto"),
        ]
        guard let u = url.url else { return nil }
        var req = URLRequest(url: u)
        req.timeoutInterval = 15
        guard let (data, response) = try? await URLSession.shared.data(for: req),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let current = obj["current"] as? [String: Any],
              let temp = (current["temperature_2m"] as? NSNumber)?.doubleValue,
              let code = (current["weather_code"] as? NSNumber)?.intValue else { return nil }
        let isDay = ((current["is_day"] as? NSNumber)?.intValue ?? 1) == 1
        let wind = (current["wind_speed_10m"] as? NSNumber)?.doubleValue
        // Sunrise and sunset come as the place's local time ("2026-12-03T07:23"), with its offset beside them.
        let daily = obj["daily"] as? [String: Any]
        let offset = (obj["utc_offset_seconds"] as? NSNumber)?.intValue ?? 0
        func local(_ key: String) -> Date? {
            guard let raw = (daily?[key] as? [String])?.first else { return nil }
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "yyyy-MM-dd'T'HH:mm"
            f.timeZone = TimeZone(secondsFromGMT: offset)
            return f.date(from: raw)
        }
        func number(_ key: String) -> Double? { (current[key] as? NSNumber)?.doubleValue }
        return Read(condition: Condition.from(wmo: code), tempC: temp, isDay: isDay, windKmh: wind,
                    sunrise: local("sunrise"), sunset: local("sunset"),
                    low: number("cloud_cover_low").map { $0 / 100 }, mid: number("cloud_cover_mid").map { $0 / 100 },
                    high: number("cloud_cover_high").map { $0 / 100 },
                    windFrom: number("wind_direction_10m"), visibility: number("visibility"),
                    precipitation: number("precipitation"), snowfall: number("snowfall"), showers: number("showers"))
    }
}
