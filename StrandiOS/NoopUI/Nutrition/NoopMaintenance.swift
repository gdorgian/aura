import Foundation
import WhoopStore
import StrandAnalytics

// NoopMaintenance — the calories that keep your weight steady, from day one (`MaintenanceModel`): it starts
// from the strap's measured burn, or the profile without a strap, and moves to what logged food against the
// weight trend shows as weigh-ins and logged days accumulate. Weekly figures for the chart.

struct NoopMaintenance: Equatable {
    struct Point: Equatable {
        let day: Date
        let kcal: Double
        let low: Double
        let high: Double
        /// The week had a weight trend behind it, not the first guess alone.
        let measured: Bool
    }

    /// Nil only without a usable profile and without any data.
    let estimate: MaintenanceModel.Estimate?
    /// One figure a week, oldest first, ending yesterday.
    let history: [Point]
    /// The weeks with a weight trend behind them: a first guess alone is a flat line that says nothing.
    var chart: [Point] { history.filter(\.measured) }

    /// The daily calories for a weekly change in weight, in kg (negative to lose), at this body's energy per kilo.
    static func target(_ maintenance: Double, kgPerWeek: Double, kcalPerKg: Double) -> Double {
        maintenance + kgPerWeek * kcalPerKg / 7
    }

    /// Read once a day: nine runs over sixteen weeks is too much for every visit to Nutrition.
    @MainActor private static var cache: (day: String, value: NoopMaintenance)?

    /// Drops today's kept estimate, after a mark that changes what counts.
    @MainActor static func forget() { cache = nil }

    /// Today's estimate once it has been read, for a caller that cannot wait for it.
    @MainActor static var kept: MaintenanceModel.Estimate? {
        guard let cache, cache.day == Repository.localDayKey(Date()) else { return nil }
        return cache.value.estimate
    }

    @MainActor static func today(repo: Repository, profile: UserProfile) async -> NoopMaintenance {
        let day = Repository.localDayKey(Date())
        if let cache, cache.day == day { return cache.value }
        let value = await read(repo: repo, profile: profile)
        cache = (day, value)
        return value
    }
    private static let weeks = 8

    @MainActor static func read(repo: Repository, profile: UserProfile, now: Date = Date()) async -> NoopMaintenance {
        let cal = Calendar.current
        let span = MaintenanceModel.windowDays + weeks * 7
        guard let yesterday = cal.date(byAdding: .day, value: -1, to: now),
              let start = cal.date(byAdding: .day, value: -span, to: now) else {
            return NoopMaintenance(estimate: nil, history: [])
        }
        let from = Repository.localDayKey(start), to = Repository.localDayKey(yesterday)
        let food = await repo.foodDays(from: from, to: to)
        let marks = (try? await repo.storeHandle()?.foodDayMarks(deviceId: LogBook.deviceId, from: from, to: to)) ?? [:]
        // Only days logged in full count (`isCompleteFoodDay`).
        let eaten = food.filter { key, _ in Repository.isCompleteFoodDay(key, food: food, marks: marks) }.mapValues(\.kcal)
        // The wearable's burn and how much of the day it saw: an imported day was measured all day.
        var days: [MaintenanceModel.Day] = []
        for back in 1...span {
            guard let d = cal.date(byAdding: .day, value: -back, to: now) else { continue }
            let key = Repository.localDayKey(d)
            let summary = NoopCycleDay.energy(days: repo.days, key: key, profile: profile, now: now, isPast: true,
                                              sources: repo.energySources)
            let worn = repo.activeKcalDays.contains(key) ? 1 : repo.strapWornSecondsByDay[key].map { min(1, $0 / 86_400) }
            days.append(.init(day: key, intakeKcal: eaten[key], burnKcal: summary.totalBurnedSoFar, wornShare: worn))
        }
        var weighIns: [(day: String, kg: Double)] = []
        var bodyFat: Double?
        if let store = await repo.storeHandle() {
            let logged = (try? await store.bodyMeasurements(deviceId: repo.deviceId)) ?? []
            let rows = await NoopFitnessBodyScreen.mergingHealth(logged, store: store)
            let from = start.timeIntervalSince1970
            for r in rows.sorted(by: { $0.ts < $1.ts }) where TimeInterval(r.ts) >= from {
                let key = Repository.localDayKey(Date(timeIntervalSince1970: TimeInterval(r.ts)))
                // A weigh-in whose water may be off stays out of the trend.
                if r.kind == .weight, r.waterReasons.isEmpty { weighIns.append((key, r.value)) }
                if r.kind == .bodyFat { bodyFat = r.value }
            }
        }
        let ends: [Date] = (0...weeks).reversed().compactMap { cal.date(byAdding: .day, value: -7 * $0, to: now) }
        let (fat, weights) = (bodyFat, weighIns)
        return await Task.detached(priority: .utility) {
            func estimate(on end: Date) -> MaintenanceModel.Estimate? {
                MaintenanceModel.estimate(days: days, weighIns: weights, bodyFatPercent: fat, profile: profile,
                                          today: Repository.localDayKey(end))
            }
            let history = ends.compactMap { end in
                estimate(on: end).flatMap { e in
                    cal.date(byAdding: .day, value: -1, to: end).map { Point(day: $0, kcal: e.kcal, low: e.low, high: e.high,
                                                                          measured: e.stage != .starting) }
                }
            }
            return NoopMaintenance(estimate: estimate(on: now), history: history)
        }.value
    }
}

#if os(iOS)
import SwiftUI
import Charts

/// Maintenance week by week: the estimate as a line, its likely range as a band behind it.
struct NoopMaintenanceChart: View {
    let points: [NoopMaintenance.Point]
    let tone: Color
    @AppStorage(NoopTrendStyle.key) private var trendStyle = ""

    var body: some View {
        let lows = points.map(\.low), highs = points.map(\.high)
        let floor = ((lows.min() ?? 0) / 100).rounded(.down) * 100
        let ceiling = ((highs.max() ?? 0) / 100).rounded(.up) * 100
        let domain = floor...max(ceiling, floor + 100)
        let bars = trendStyle == NoopTrendStyle.bars
        let width = NoopTrendStyle.barWidth(points.map(\.day))
        Chart(points, id: \.day) { p in
            AreaMark(x: .value("Week", p.day), yStart: .value("Low", p.low), yEnd: .value("High", p.high))
                .foregroundStyle(tone.opacity(0.14))
                .interpolationMethod(.monotone)
            if bars {
                BarMark(x: .value("Week", p.day), yStart: .value("Floor", floor), yEnd: .value("kcal", p.kcal), width: .fixed(width))
                    .foregroundStyle(tone)
                    .cornerRadius(3)
            } else {
                LineMark(x: .value("Week", p.day), y: .value("kcal", p.kcal))
                    .foregroundStyle(tone)
                    .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .interpolationMethod(.monotone)
            }
        }
        .chartYScale(domain: domain)
        .chartXAxis {
            AxisMarks(values: .stride(by: .weekOfYear, count: 2)) { _ in
                AxisValueLabel(format: .dateTime.day().month(.abbreviated))
                    .font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopQuietInk())
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { _ in
                AxisGridLine().foregroundStyle(Color.white.opacity(0.06))
                AxisValueLabel().font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopQuietInk())
            }
        }
        .frame(height: 120)
        .noopChartVoice(String(localized: "Maintenance")) {
            let value: (Double) -> String = { String(localized: "\(Int($0.rounded()).formatted()) kcal a day") }
            return NoopChartVoice(title: String(localized: "Maintenance"), dated: points.map { ($0.day, $0.kcal) },
                                  usual: points.last.map { String(localized: "Likely between \(value($0.low)) and \(value($0.high))") },
                                  value: value)
        }
    }
}
#endif
