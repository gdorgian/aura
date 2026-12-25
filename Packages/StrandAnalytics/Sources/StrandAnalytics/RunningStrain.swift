import Foundation
import WhoopProtocol

/// `StrainScorer.strain` of a session that grows by one reading at a time, without walking it again on each.
///
/// Every reading but the newest is already final: its weight is its own and its duration is the gap to the next.
/// Those are summed in the order `strain` sums them; the newest, whose duration is still the gap before it, is
/// added when the score is asked for. The same additions in the same order give the same score to the last bit.
public struct RunningStrain {
    private struct Recipe: Equatable {
        let maxHR: Double
        let restingHR: Double
        let method: StrainScorer.Method
        let female: Bool
    }

    private var recipe: Recipe?
    /// Readings taken in, the newest of them, and the summed load of all but the newest.
    private var count = 0
    private var last: HRSample?
    private var closed = 0.0
    /// Minutes between the newest two.
    private var lastGap = StrainScorer.fallbackSampleMin
    private var minTs = Int.max
    private var maxTs = Int.min

    public init() {}

    /// The strain of `samples`, equal to `StrainScorer.strain` of them. Only what was added since the last call is
    /// read; another session or another recipe starts from the first reading again.
    public mutating func strain(_ samples: [HRSample], maxHR: Double,
                                restingHR: Double = StrainScorer.defaultRestingHR,
                                method: StrainScorer.Method, sex: String) -> Double? {
        let wanted = Recipe(maxHR: maxHR, restingHR: restingHR, method: method,
                            female: sex.lowercased().hasPrefix("f"))
        if wanted != recipe || count > samples.count || (count > 0 && samples[count - 1] != last) {
            self = RunningStrain()
            recipe = wanted
        }
        for sample in samples[count...] { add(sample, wanted) }
        guard let last else { return nil }
        let enough = count >= StrainScorer.minReadings
            || (count >= StrainScorer.minSparseReadings && maxTs - minTs >= StrainScorer.minSpanSeconds)
        guard enough, maxHR > restingHR else { return nil }
        let trimp = closed + Self.rate(last, wanted) * lastGap
        return method == .curve ? StrainScorer.effortValue(load: trimp)
            : StrainScorer.trimpToStrain(trimp, denominator: StrainScorer.logMapDenominator(method: method, sex: sex))
    }

    private mutating func add(_ sample: HRSample, _ recipe: Recipe) {
        if let last {
            lastGap = StrainScorer.gapMinutes(from: last, to: sample)
            closed += Self.rate(last, recipe) * lastGap
        }
        last = sample
        count += 1
        minTs = min(minTs, sample.ts)
        maxTs = max(maxTs, sample.ts)
    }

    /// The load of one minute at this reading, as `effortLoad`, `edwardsTRIMP` and `banisterTRIMP` weigh it.
    private static func rate(_ sample: HRSample, _ recipe: Recipe) -> Double {
        let bpm = Double(sample.bpm), reserve = recipe.maxHR - recipe.restingHR
        switch recipe.method {
        case .curve:
            return StrainScorer.effortWeight(pctHRR: StrainScorer.pctHRR(bpm, restingHR: recipe.restingHR, hrReserve: reserve))
        case .edwards:
            return Double(StrainScorer.zoneWeight(bpm, restingHR: recipe.restingHR, hrReserve: reserve))
        case .banister:
            let b = recipe.female ? StrainScorer.banisterBWomen : StrainScorer.banisterBMen
            let x = StrainScorer.pctHRR(bpm, restingHR: recipe.restingHR, hrReserve: reserve) / 100.0
            guard x > 0 else { return 0 }
            return max(x * StrainScorer.banisterScale(forB: b) * exp(b * x)
                       - StrainScorer.banisterBaselineRatePerMinute(b: b), 0.0)
        }
    }
}
