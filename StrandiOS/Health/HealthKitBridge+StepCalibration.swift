#if os(iOS)
import Foundation
import HealthKit
import StrandAnalytics
import WhoopStore

// How many steps the active strap counts for each step the wearer's iPhone counts (22 Dec 2026). Read-only: the
// iPhone's own hourly steps against the strap's stored counter, in hours when the phone was clearly carried.

extension HealthKitBridge {
    static let stepCalibrationAtKey = "noop.strapSteps.measuredAt"
    private static let stepCalibrationDays = 28

    /// Measures the active strap, once a day at most unless `now` is asked for (its page is open).
    func calibrateStrapSteps(repo: Repository, now asked: Bool = false) async {
        let defaults = UserDefaults.standard
        guard asked || Date().timeIntervalSince1970 - defaults.double(forKey: Self.stepCalibrationAtKey) > 20 * 3_600,
              let whoopStore = await repo.storeHandle()
        else { return }
        let registry = DeviceRegistryStore(dbQueue: whoopStore.registryWriter)
        guard let id = try? registry.activeDeviceId(),
              await StrapSteps.counts((try? registry.all())?.first { $0.id == id }, store: whoopStore) else { return }
        let settings = StrapSteps.settings(id)
        let end = Date()
        let start = max(end.addingTimeInterval(-Double(Self.stepCalibrationDays) * 86_400),
                        Date(timeIntervalSince1970: TimeInterval(settings.movedAt ?? 0)))
        guard let phone = try? await iPhoneStepHours(start: start, end: end) else { return }
        let noFootfall = WorkoutCatalog.stepExclusionSpans(await repo.workoutRows(days: Self.stepCalibrationDays + 1, reconcileHrCap: 0))
        var hours: [StepHour] = []
        // Newest first, and only as many as the fit uses.
        for hour in phone.reversed() where hour.steps >= StepCalibration.minPhoneSteps {
            guard hours.count < StepCalibration.recentHours, !Task.isCancelled else { break }
            let span = hour.ts ..< hour.ts + 3_600
            guard TimeInterval(hour.ts) >= start.timeIntervalSince1970,
                  !noFootfall.contains(where: { $0.overlaps(span) }),
                  let samples = try? await whoopStore.stepSamples(deviceId: id, from: span.lowerBound, to: span.upperBound, limit: 4_000),
                  // The strap has to have recorded nearly all of the hour.
                  samples.count >= 3_240 else { continue }
            let shared = StepHour(day: Repository.localDayKey(Date(timeIntervalSince1970: TimeInterval(hour.ts))),
                                  counter: StepsCounter.stepsInWindow(samples, rule: .counter) ?? 0,
                                  walks: StepsCounter.stepsInWindow(samples, rule: .walks) ?? 0, phone: hour.steps)
            if shared.worn { hours.append(shared) }
        }
        guard !Task.isCancelled else { return }
        defaults.set(Date().timeIntervalSince1970, forKey: Self.stepCalibrationAtKey)
        StrapSteps.update(id) {
            // Moved while this ran: these hours belong to the old place.
            guard $0.placement == settings.placement, $0.movedAt == settings.movedAt else { return }
            $0.take(hours.reversed())
        }
    }

    /// The iPhone's own steps by clock hour, without a watch, another band or anything Aura wrote.
    private func iPhoneStepHours(start: Date, end: Date) async throws -> [(ts: Int, steps: Int)] {
        guard let type = HKQuantityType.quantityType(forIdentifier: .stepCount) else { return [] }
        let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
            HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate),
            Self.notNoopAuthored,
            HKQuery.predicateForObjects(withDeviceProperty: HKDevicePropertyKeyModel, allowedValues: ["iPhone"]),
        ])
        let anchor = Calendar.current.startOfDay(for: start)
        let read: Result<[(ts: Int, steps: Int)], Error> = try await awaitQuery { finish in
            let query = HKStatisticsCollectionQuery(quantityType: type, quantitySamplePredicate: predicate,
                                                    options: .cumulativeSum, anchorDate: anchor,
                                                    intervalComponents: DateComponents(hour: 1))
            query.initialResultsHandler = { _, results, error in
                if let error { finish(.failure(error)); return }
                var rows: [(ts: Int, steps: Int)] = []
                results?.enumerateStatistics(from: start, to: end) { stats, _ in
                    guard let sum = stats.sumQuantity() else { return }
                    rows.append((Int(stats.startDate.timeIntervalSince1970), Int(sum.doubleValue(for: .count()).rounded())))
                }
                finish(.success(rows))
            }
            return query
        }
        return try read.get()
    }
}
#endif
