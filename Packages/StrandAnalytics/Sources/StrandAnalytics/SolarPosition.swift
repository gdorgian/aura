import Foundation

// SolarPosition.swift — where the sun is, from UTC seconds and a place. Pure, no time zones, no calendar.
//
// NOAA's general solar position equations (fractional-year series for the equation of time and the
// declination; Spencer 1971 form). Accurate to a few minutes for sunrise and sunset between the polar
// circles, which is far finer than anything the body clock model can use.
public enum SolarPosition {

    /// The sun's centre is this far below the horizon at the published sunrise and sunset: 0.833 degrees
    /// for refraction and the sun's radius.
    public static let horizonDegrees = -0.833

    /// Sun elevation above the horizon in degrees at `utc` (seconds since 1970) and the place.
    public static func elevation(utc: TimeInterval, latitude: Double, longitude: Double) -> Double {
        let (eqTime, decl) = equation(utc: utc)
        let minutesOfDay = positiveRemainder(utc, 86_400) / 60
        let trueSolar = minutesOfDay + eqTime + 4 * longitude
        let hourAngle = (trueSolar / 4 - 180) * .pi / 180
        let lat = latitude * .pi / 180
        let cosZenith = sin(lat) * sin(decl) + cos(lat) * cos(decl) * cos(hourAngle)
        return 90 - acos(max(-1, min(1, cosZenith))) * 180 / .pi
    }

    /// True when the sun is above the horizon (sunrise to sunset).
    public static func isDaylight(utc: TimeInterval, latitude: Double, longitude: Double) -> Bool {
        elevation(utc: utc, latitude: latitude, longitude: longitude) > horizonDegrees
    }

    /// Sunrise and sunset (UTC seconds) of the UTC day that holds `utcDay`, for the place. Nil when the sun
    /// stays up all day or stays down all day.
    public static func sunTimes(utcDay: TimeInterval, latitude: Double, longitude: Double)
        -> (sunrise: TimeInterval, sunset: TimeInterval)? {
        let midnight = utcDay - positiveRemainder(utcDay, 86_400)
        // The series are evaluated near the place's solar noon, which is where both events are closest to.
        let noonGuess = midnight + (720 - 4 * longitude) * 60
        let (eqTime, decl) = equation(utc: noonGuess)
        let lat = latitude * .pi / 180
        let cosHA = cos((90 - horizonDegrees) * .pi / 180) / (cos(lat) * cos(decl)) - tan(lat) * tan(decl)
        guard cosHA >= -1, cosHA <= 1 else { return nil }
        let ha = acos(cosHA) * 180 / .pi
        let rise = 720 - 4 * (longitude + ha) - eqTime
        let set = 720 - 4 * (longitude - ha) - eqTime
        return (midnight + rise * 60, midnight + set * 60)
    }

    /// Equation of time (minutes) and declination (radians) at `utc`.
    static func equation(utc: TimeInterval) -> (eqTime: Double, declination: Double) {
        let days = (utc / 86_400).rounded(.down)
        let (year, dayOfYear) = yearAndDay(daysSince1970: Int(days))
        let leap = (year % 4 == 0 && year % 100 != 0) || year % 400 == 0
        let hour = positiveRemainder(utc, 86_400) / 3600
        let g = 2 * .pi / (leap ? 366 : 365) * (Double(dayOfYear - 1) + (hour - 12) / 24)
        let eq = 229.18 * (0.000075 + 0.001868 * cos(g) - 0.032077 * sin(g)
                           - 0.014615 * cos(2 * g) - 0.040849 * sin(2 * g))
        let decl = 0.006918 - 0.399912 * cos(g) + 0.070257 * sin(g) - 0.006758 * cos(2 * g)
            + 0.000907 * sin(2 * g) - 0.002697 * cos(3 * g) + 0.00148 * sin(3 * g)
        return (eq, decl)
    }

    /// The Gregorian year and day of year (1-based) of a day count from 1970-01-01 (civil-from-days).
    static func yearAndDay(daysSince1970 z0: Int) -> (year: Int, day: Int) {
        let z = z0 + 719_468
        let era = (z >= 0 ? z : z - 146_096) / 146_097
        let doe = z - era * 146_097
        let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)          // day of a March-based year, 0...365
        let mp = (5 * doy + 2) / 153
        let month = mp < 10 ? mp + 3 : mp - 9
        let year = yoe + era * 400 + (month <= 2 ? 1 : 0)
        let jan1 = daysFromCivil(year: year, month: 1, day: 1)
        return (year, z0 - jan1 + 1)
    }

    static func daysFromCivil(year y0: Int, month m: Int, day d: Int) -> Int {
        let y = m <= 2 ? y0 - 1 : y0
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let doy = (153 * (m > 2 ? m - 3 : m + 9) + 2) / 5 + d - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146_097 + doe - 719_468
    }

    static func positiveRemainder(_ a: Double, _ b: Double) -> Double {
        let r = a.truncatingRemainder(dividingBy: b)
        return r < 0 ? r + b : r
    }
}
