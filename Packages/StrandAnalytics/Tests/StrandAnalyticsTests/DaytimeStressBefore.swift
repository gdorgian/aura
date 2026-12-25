import Foundation
import WhoopProtocol
@testable import StrandAnalytics

/// How a day's stress was scored before its hours were kept (24 December 2026): every stream of the day bucketed
/// from the start. Kept word for word as the reference the scoring is held to in `DaytimeStressFinishedHoursTests`.
extension DaytimeStress {
    private static func bucketBefore(_ localTs: Int, phase: Int) -> Int {
        floorDiv(localTs - phase, bucketSeconds) * bucketSeconds + phase
    }

    static func scoredBefore(hr: [HRSample], rr: [RRInterval],
                                        gravity: [GravitySample],
                                        tzOffsetSeconds: Int, mode: ScoringMode,
                                        includeTimeline: Bool,
                                        asleep: [ClosedRange<Int>] = []) -> Result {
        guard !hr.isEmpty else { return .empty }

        func isAsleep(_ bucket: Int) -> Bool {
            guard !asleep.isEmpty else { return false }
            let start = bucket - tzOffsetSeconds, end = start + bucketSeconds
            return asleep.contains { r in
                min(end, r.upperBound) - max(start, r.lowerBound) >= bucketSeconds / 2
            }
        }

        func hrBuckets(_ phase: Int) -> [Int: [Double]] {
            var m: [Int: [Double]] = [:]
            for s in hr { m[bucketBefore(s.ts + tzOffsetSeconds, phase: phase), default: []].append(Double(s.bpm)) }
            return m
        }
        func rrBuckets(_ phase: Int) -> [Int: [Double]] {
            var m: [Int: [Double]] = [:]
            for s in rr { m[bucketBefore(s.ts + tzOffsetSeconds, phase: phase), default: []].append(Double(s.rrMs)) }
            return m
        }
        let hrByBucket = hrBuckets(0)
        let rrByBucket = rrBuckets(0)

        struct HourAgg { let bucket: Int; let meanHR: Double?; let rmssd: Double?; let nHR: Int }
        func aggregate(_ hrGrid: [Int: [Double]], _ rrGrid: [Int: [Double]]) -> [HourAgg] {
            let ordered = hrGrid.keys.sorted()
            var out: [HourAgg] = []
            out.reserveCapacity(ordered.count)
            for b in ordered {
                let hrs = hrGrid[b] ?? []
                let mHR = hrs.count >= minHourHRSamples ? mean(hrs) : nil
                let rrRes = HRVAnalyzer.analyze(rawRR: rrGrid[b] ?? [])
                out.append(HourAgg(bucket: b, meanHR: mHR, rmssd: rrRes.rmssd, nHR: hrs.count))
            }
            return out
        }
        let aggs = aggregate(hrByBucket, rrByBucket)

        let activity = gravity.isEmpty ? [] : WorkoutDetector.activitySeries(gravity)
        func activeFractions(_ phase: Int) -> [Int: Double] {
            var out: [Int: Double] = [:]
            guard !activity.isEmpty else { return out }
            var counts: [Int: (active: Int, total: Int)] = [:]
            for p in activity {
                let bucket = bucketBefore(p.ts + tzOffsetSeconds, phase: phase)
                var e = counts[bucket] ?? (0, 0)
                e.total += 1
                if p.intensity > WorkoutDetector.motionThreshold { e.active += 1 }
                counts[bucket] = e
            }
            for (b, e) in counts where e.total > 0 {
                out[b] = Double(e.active) / Double(e.total)
            }
            return out
        }
        let activeFracByBucket = activeFractions(0)
        func isAmbulatory(_ bucket: Int) -> Bool {
            (activeFracByBucket[bucket] ?? 0) >= activityMaskFraction
        }

        let refHR: Double?
        let sdHR: Double
        let refRMSSD: Double?
        let sdRMSSD: Double
        let hrOnlyFallback: Bool
        switch mode {
        case .dayRelative:
            let referenceAggs = aggs.filter { isWakingHour($0.bucket) && !isAsleep($0.bucket) && !isAmbulatory($0.bucket) }
            let hrMeans = referenceAggs.compactMap { $0.meanHR }
            let rmssdVals = referenceAggs.compactMap { $0.rmssd }
            refHR = calmReference(hrMeans, calmIsLow: true)         // calm HR is LOW
            refRMSSD = calmReference(rmssdVals, calmIsLow: false)   // calm HRV is HIGH
            sdHR = std(hrMeans, mean: mean(hrMeans))
            sdRMSSD = std(rmssdVals, mean: mean(rmssdVals))
            hrOnlyFallback = false

        case .baselineRelative(let hrBaseline, let rmssdBaseline):
            refHR = hrBaseline.baseline
            sdHR = Self.marginToSigma(marginBPM: baselineRelativeHighMarginBPM, atBand: highBandFloor)
            if let rmssdBaseline {
                refRMSSD = rmssdBaseline.baseline
                sdRMSSD = Baselines.sigma(rmssdBaseline)
                hrOnlyFallback = false
            } else {
                refRMSSD = nil
                sdRMSSD = 0
                hrOnlyFallback = true
            }
        }

        let sleepAggs = aggs.filter { isAsleep($0.bucket) && !isAmbulatory($0.bucket) }
        let sleepHR = sleepAggs.compactMap { $0.meanHR }
        let sleepRMSSD = sleepAggs.compactMap { $0.rmssd }
        let sleepRefHR = calmReference(sleepHR, calmIsLow: true)
        let sleepRefRMSSD = calmReference(sleepRMSSD, calmIsLow: false)
        let sleepSdHR = max(std(sleepHR, mean: mean(sleepHR)), Baselines.daytimeHRCfg.floorSpread)
        let sleepSdRMSSD = max(std(sleepRMSSD, mean: mean(sleepRMSSD)), Baselines.metricCfg["daytime_rmssd"]!.floorSpread)

        func scoreGrid(_ gridAggs: [HourAgg], _ activeFrac: [Int: Double]) -> [HourPoint] {
            func ambulatory(_ bucket: Int) -> Bool {
                (activeFrac[bucket] ?? 0) >= activityMaskFraction
            }
            var points: [HourPoint] = []
            points.reserveCapacity(gridAggs.count)
            for a in gridAggs {
            guard isWakingHour(a.bucket) || isAsleep(a.bucket) else { continue }
            let hourOfDay = floorDiv(a.bucket, bucketSeconds) % 24
            let wallStart = a.bucket - tzOffsetSeconds
            let shadow = ambulatory(a.bucket - bucketSeconds)
                && a.meanHR != nil && refHR != nil && a.meanHR! > refHR! + postActivityShadowBPM
            let masked = a.meanHR != nil && (ambulatory(a.bucket) || shadow)
            let asleepHour = isAsleep(a.bucket)
            let level: Double? = (a.meanHR != nil && !masked)
                ? squash(asleepHour
                    ? rawScore(hr: a.meanHR, meanHR: sleepRefHR, sdHR: sleepSdHR,
                               rmssd: a.rmssd, meanRMSSD: sleepRefRMSSD, sdRMSSD: sleepSdRMSSD)
                        - log(3 / sleepCalmLevel - 1)
                    : rawScore(hr: a.meanHR, meanHR: refHR, sdHR: sdHR,
                               rmssd: a.rmssd, meanRMSSD: refRMSSD, sdRMSSD: sdRMSSD))
                : nil
            points.append(HourPoint(hour: hourOfDay, startTs: wallStart,
                                    level: level, meanHR: a.meanHR, rmssd: a.rmssd,
                                    maskedForActivity: masked))
            }
            return points
        }
        let points = scoreGrid(aggs, activeFracByBucket)
        let activityMaskedHours = points.reduce(0) { $0 + ($1.maskedForActivity ? 1 : 0) }

        let timeline: [HourPoint] = {
            guard includeTimeline,
                  timelineStepSeconds > 0, timelineStepSeconds < bucketSeconds else { return points }
            let midAggs = aggregate(hrBuckets(timelineStepSeconds), rrBuckets(timelineStepSeconds))
            return (points + scoreGrid(midAggs, activeFractions(timelineStepSeconds)))
                .sorted { $0.startTs < $1.startTs }
        }()

        let scored = points.compactMap { p -> (HourPoint, Double)? in p.level.map { (p, $0) } }
        guard !scored.isEmpty else {
            return points.isEmpty ? .empty
                : Result(hours: points, sustainedHigh: false, sustainedRun: 0,
                         dayMean: nil, peak: nil, activityMaskedHours: activityMaskedHours,
                         highStressMinutes: 0, hrOnlyFallback: hrOnlyFallback, timeline: timeline)
        }

        var run = 0
        for (_, lvl) in scored.reversed() {
            if lvl >= highBandFloor { run += 1 } else { break }
        }
        let sustained = run >= sustainedHours

        let dayMean = mean(scored.map { $0.1 })
        let peak = scored.max { $0.1 < $1.1 }?.0

        let highStressMinutes = scored.filter { $0.1 >= highBandFloor }.count * (bucketSeconds / 60)

        return Result(hours: points, sustainedHigh: sustained, sustainedRun: run,
                      dayMean: dayMean, peak: peak, activityMaskedHours: activityMaskedHours,
                      highStressMinutes: highStressMinutes, hrOnlyFallback: hrOnlyFallback,
                      timeline: timeline)
    }
}
