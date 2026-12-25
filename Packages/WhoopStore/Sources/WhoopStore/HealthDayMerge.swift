import Foundation
import GRDB

/// The kinds of day value a read of Apple Health can answer for.
public struct HealthDayFields: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let steps = HealthDayFields(rawValue: 1 << 0)
    public static let activeKcal = HealthDayFields(rawValue: 1 << 1)
    public static let basalKcal = HealthDayFields(rawValue: 1 << 2)
    public static let vo2max = HealthDayFields(rawValue: 1 << 3)
    public static let avgHr = HealthDayFields(rawValue: 1 << 4)
    public static let maxHr = HealthDayFields(rawValue: 1 << 5)
    public static let weight = HealthDayFields(rawValue: 1 << 6)
    public static let restingHr = HealthDayFields(rawValue: 1 << 7)
    public static let hrv = HealthDayFields(rawValue: 1 << 8)
    public static let spo2 = HealthDayFields(rawValue: 1 << 9)
    public static let respRate = HealthDayFields(rawValue: 1 << 10)
    public static let sleep = HealthDayFields(rawValue: 1 << 11)
}

extension WhoopStore {
    /// Writes days of Apple Health into `appleDaily` and `dailyMetric`. A value replaces the stored one. An absent
    /// value leaves the stored one alone, because it can mean "not read" as well as "nothing there": a weigh-in from
    /// years ago says nothing about that day's steps. Only the `gone` fields, on days from `goneFrom` on, are
    /// known to be read and empty, and those are cleared.
    ///
    /// `emptyDaysFrom`: the read reached every day from here on, so a stored day it did not bring had its last value
    /// deleted, and loses its `gone` fields too. nil leaves such days alone.
    ///
    /// Both tables are written in one transaction, and a row that would not change is not written.
    /// Returns how many days hold the values now.
    @discardableResult
    public func mergeHealthDays(apple: [AppleDaily], daily: [DailyMetric], gone: HealthDayFields = [],
                                goneFrom: String = "", emptyDaysFrom: String? = nil, deviceId: String) async throws -> Int {
        let days = apple.map(\.day) + daily.map(\.day)
        guard let earliest = days.min(), let latest = days.max() else { return 0 }
        let first = min(earliest, emptyDaysFrom ?? earliest), last = emptyDaysFrom == nil ? latest : "9999-12-31"
        return try syncWrite { db in
            let oldApple = Dictionary(try Self.appleDaily(deviceId: deviceId, from: first, to: last, in: db)
                .map { ($0.day, $0) }, uniquingKeysWith: { a, _ in a })
            let oldDaily = Dictionary(try Self.dailyMetrics(deviceId: deviceId, from: first, to: last, in: db)
                .map { ($0.day, $0) }, uniquingKeysWith: { a, _ in a })
            let steps = Dictionary(apple.map { ($0.day, $0.steps) }, uniquingKeysWith: { _, b in b })
            func cleared(on day: String) -> HealthDayFields { day >= goneFrom ? gone : [] }

            var appleNew = apple, dailyNew = daily
            if let emptyDaysFrom, !gone.isEmpty {
                let brought = Set(days)
                func missing(_ day: String) -> Bool { day >= emptyDaysFrom && !brought.contains(day) }
                appleNew += oldApple.keys.filter(missing).map {
                    AppleDaily(day: $0, steps: nil, activeKcal: nil, basalKcal: nil, vo2max: nil, avgHr: nil, maxHr: nil,
                               walkingHr: nil, weightKg: nil)
                }
                dailyNew += oldDaily.keys.filter(missing).map {
                    DailyMetric(day: $0, totalSleepMin: nil, efficiency: nil, deepMin: nil, remMin: nil, lightMin: nil,
                                disturbances: nil, restingHr: nil, avgHrv: nil, recovery: nil, strain: nil,
                                exerciseCount: nil)
                }
            }
            let appleRows = appleNew.compactMap { new -> AppleDaily? in
                guard let old = oldApple[new.day] else { return new }
                let row = Self.merged(new, over: old, gone: cleared(on: new.day))
                return row == old ? nil : row
            }
            let dailyRows = dailyNew.compactMap { new -> DailyMetric? in
                guard let old = oldDaily[new.day] else { return new }
                let row = Self.merged(new, over: old, gone: cleared(on: new.day), healthSteps: steps[new.day] ?? nil)
                return row == old ? nil : row
            }
            _ = try Self.upsertAppleDaily(appleRows, deviceId: deviceId, in: db)
            _ = try Self.upsertDailyMetrics(dailyRows, deviceId: deviceId, in: db)
            return Set(days).count
        }
    }

    private static func merged(_ new: AppleDaily, over old: AppleDaily, gone: HealthDayFields) -> AppleDaily {
        func pick<T>(_ a: T?, _ b: T?, _ field: HealthDayFields) -> T? { a ?? (gone.contains(field) ? nil : b) }
        return AppleDaily(day: new.day, steps: pick(new.steps, old.steps, .steps),
                          activeKcal: pick(new.activeKcal, old.activeKcal, .activeKcal),
                          basalKcal: pick(new.basalKcal, old.basalKcal, .basalKcal),
                          vo2max: pick(new.vo2max, old.vo2max, .vo2max),
                          avgHr: pick(new.avgHr, old.avgHr, .avgHr), maxHr: pick(new.maxHr, old.maxHr, .maxHr),
                          walkingHr: new.walkingHr ?? old.walkingHr,
                          weightKg: pick(new.weightKg, old.weightKg, .weight))
    }

    private static func merged(_ new: DailyMetric, over old: DailyMetric, gone: HealthDayFields,
                               healthSteps: Int?) -> DailyMetric {
        func pick<T>(_ a: T?, _ b: T?, _ field: HealthDayFields) -> T? { a ?? (gone.contains(field) ? nil : b) }
        let restingHr = pick(new.restingHr, old.restingHr, .restingHr)
        let avgHrv = pick(new.avgHrv, old.avgHrv, .hrv)
        // Recovery is worked out from these two, so it holds only as long as they do.
        let sameNight = restingHr == old.restingHr && avgHrv == old.avgHrv
        // Only a file import puts the day's steps here. Once there, the count follows Health.
        let steps = new.steps ?? (old.steps == nil ? nil : pick(healthSteps, old.steps, .steps))
        return DailyMetric(
            day: new.day, totalSleepMin: pick(new.totalSleepMin, old.totalSleepMin, .sleep),
            efficiency: new.efficiency ?? old.efficiency,
            deepMin: pick(new.deepMin, old.deepMin, .sleep), remMin: pick(new.remMin, old.remMin, .sleep),
            lightMin: pick(new.lightMin, old.lightMin, .sleep), disturbances: new.disturbances ?? old.disturbances,
            restingHr: restingHr, avgHrv: avgHrv, recovery: new.recovery ?? (sameNight ? old.recovery : nil),
            strain: new.strain ?? old.strain, exerciseCount: new.exerciseCount ?? old.exerciseCount,
            spo2Pct: pick(new.spo2Pct, old.spo2Pct, .spo2), skinTempDevC: new.skinTempDevC ?? old.skinTempDevC,
            respRateBpm: pick(new.respRateBpm, old.respRateBpm, .respRate), steps: steps,
            activeKcalEst: new.activeKcalEst ?? old.activeKcalEst, spo2Red: new.spo2Red ?? old.spo2Red,
            spo2Ir: new.spo2Ir ?? old.spo2Ir,
            avgSdnn: new.avgHrv == nil ? pick(new.avgSdnn, old.avgSdnn, .hrv) : new.avgSdnn,
            skinTempC: new.skinTempC ?? old.skinTempC, sleepHrOnly: new.sleepHrOnly ?? old.sleepHrOnly)
    }
}
