import Foundation

// VitalityEngine.swift — a transparent 0–100 "Vitality" wellness score + an optional "Body Age in years".
//
// INDEPENDENT implementation of the published, peer-reviewed method WHOOP's "Healthspan / WHOOP Age" also
// uses (NOT medical advice; a wellness comparison, never a clinical biological age): map each wearable-
// measurable input to its published ALL-CAUSE-MORTALITY hazard ratio relative to a population reference,
// sum the log-hazards with an overlap correction (the inputs are correlated, so the naive sum overstates),
// and convert that combined hazard into a "years of aging" offset using the Gompertz mortality-rate
// doubling time (mortality roughly doubles every ~8 years, so 1 doubling of hazard ≈ 8 years of age).
//
// Body Age = chronological age + Δage. An average-for-their-age person nets ~0 and reads at their own age;
// healthier-than-average reads younger, less healthy reads older. Presented with a ±band and a hard
// "wellness trend, not a biological/clinical age" disclaimer, gated on a minimum number of inputs.
//
// Per-factor hazard ratios are taken from large cohorts / meta-analyses (UK Biobank, FRIEND, pooled
// step- and activity-mortality meta-analyses, sleep-regularity and HRV cohorts). They are deliberately
// CONSERVATIVE and the model is clamped, because this is a wellness estimate, not a diagnosis.
public enum VitalityEngine {

    // Gompertz: mortality-rate doubling time ≈ 8 years → ln(hazard) per year of age = ln(2)/8.
    static let lnHazardPerYear = 0.6931471805599453 / 8.0   // ≈ 0.0866
    /// Correlated inputs (fitness, RHR, activity all move together) → shrink the naive log-hazard sum so
    /// we don't multiply the same underlying signal several times. 0.75 is a deliberately gentle shrink.
    static let overlapShrink = 0.75
    /// Body Age is clamped to a sane band; Vitality maps Δage linearly around 50 (= "at your age").
    static let minBodyAge = 20.0, maxBodyAge = 90.0
    static let vitalityPerYear = 2.5   // each year younger than your age = +2.5 Vitality points

    /// The wearable inputs Vitality reads. All optional — the score uses whatever is present (≥ minFactors).
    public struct Inputs: Equatable, Sendable {
        public var chronoAge: Double
        public var restingHR: Double?          // bpm, lowest sustained 5-min HR in bed
        public var restingHRNorm: Double?      // age/sex reference on the same measure (`restingHRNorm(forAge:sex:)`)
        public var vo2max: Double?             // ml/kg/min (e.g. from FitnessAgeEngine)
        public var expectedVO2max: Double?     // age/sex-expected ml/kg/min (the reference for vo2max)
        public var sleepHours: Double?         // mean nightly sleep
        public var sleepConsistency: Double?   // 0–1 regularity (1 = perfectly regular)
        public var rmssd: Double?              // ms, nocturnal HRV
        public var rmssdNorm: Double?          // age/sex-normative RMSSD (the reference)
        public var steps: Double?              // mean daily steps
        /// Waist ÷ height, from a tape measure. Optional and slow-moving, so it never counts toward
        /// `minFactors`: body age still needs three wearable inputs.
        public var waistToHeight: Double?
        /// Body fat % (a scale's average over recent weigh-ins) and where it adds nothing for this wearer's
        /// sex. Read only when there is no waist, so the two never count the same fat twice, and only under
        /// 60. Like the waist, never counted toward `minFactors`.
        public var bodyFatPercent: Double?
        public var bodyFatReference: Double?
        /// Recorded nights in the window. Nil = not tracked (no night gate).
        public var nightsObserved: Int?
        /// Exercise per week from recorded workouts, in moderate-equivalent minutes: zones 2–3 count once,
        /// zones 4–5 twice (WHO 2020: one vigorous minute equals two moderate). Nil when no workout was
        /// recorded in the window, so someone who does not log workouts is not scored as inactive.
        public var exerciseMinutesPerWeek: Double?
        /// Strength training per week from recorded workouts, in minutes. Nil when nothing was recorded.
        public var strengthMinutesPerWeek: Double?
        /// Alcohol per week in grams, from logged drinks (14 g each). Nil when none were logged.
        public var alcoholGramsPerWeek: Double?
        /// The mean daily food score (1–100, Aura's AHEI-based score) over logged days. Nil with too few.
        public var foodScore: Double?
        /// What the wearer said about smoking; nil when not answered.
        public var smoking: Smoking?
        /// How sure each measure is, 0–1, by contribution key. A
        /// measure's effect is scaled by it, so a thin reading counts for part of its effect; a key not
        /// listed counts in full.
        public var confidence: [String: Double] = [:]
        /// Blood age (Levine PhenoAge) from the latest complete test, and how fresh that test is, 0–1. With
        /// both, body age is a weighted mean of the wearable estimate and blood age (see `compute`).
        public var bloodAge: Double?
        public var bloodFreshness: Double?
        public init(chronoAge: Double, restingHR: Double? = nil, restingHRNorm: Double? = nil, vo2max: Double? = nil,
                    expectedVO2max: Double? = nil, sleepHours: Double? = nil,
                    sleepConsistency: Double? = nil, rmssd: Double? = nil,
                    rmssdNorm: Double? = nil, steps: Double? = nil, nightsObserved: Int? = nil,
                    waistToHeight: Double? = nil, bodyFatPercent: Double? = nil, bodyFatReference: Double? = nil,
                    exerciseMinutesPerWeek: Double? = nil, strengthMinutesPerWeek: Double? = nil,
                    alcoholGramsPerWeek: Double? = nil, bloodAge: Double? = nil, bloodFreshness: Double? = nil,
                    foodScore: Double? = nil, smoking: Smoking? = nil) {
            self.chronoAge = chronoAge; self.restingHR = restingHR; self.restingHRNorm = restingHRNorm
            self.vo2max = vo2max
            self.expectedVO2max = expectedVO2max; self.sleepHours = sleepHours
            self.sleepConsistency = sleepConsistency; self.rmssd = rmssd
            self.rmssdNorm = rmssdNorm; self.steps = steps
            self.nightsObserved = nightsObserved
            self.waistToHeight = waistToHeight
            self.bodyFatPercent = bodyFatPercent
            self.bodyFatReference = bodyFatReference
            self.exerciseMinutesPerWeek = exerciseMinutesPerWeek
            self.strengthMinutesPerWeek = strengthMinutesPerWeek
            self.alcoholGramsPerWeek = alcoholGramsPerWeek
            self.bloodAge = bloodAge
            self.bloodFreshness = bloodFreshness
            self.foodScore = foodScore
            self.smoking = smoking
        }
    }

    /// One factor's contribution: its label and signed log-hazard vs the population reference
    /// (positive = ages you, negative = protective).
    public struct Contribution: Equatable, Sendable {
        public let key: String
        public let label: String
        public let lnHazard: Double
        public init(key: String, label: String, lnHazard: Double) {
            self.key = key; self.label = label; self.lnHazard = lnHazard
        }
    }

    public struct Result: Equatable, Sendable {
        public let vitality: Double        // 0–100 (50 = typical for your age)
        public let bodyAge: Double         // years, clamped
        public let chronoAge: Double
        public let deltaYears: Double      // chronoAge − bodyAge (positive = younger than your age)
        public let bandYears: Double
        public let contributions: [Contribution]   // for the "what's driving this" breakdown
        public let factorsUsed: Int
        /// What blood age moved body age by, in years (negative takes years off); 0 without a blood test.
        public let bloodYears: Double
        /// The mean confidence of the measures read (1 when none was given).
        public let confidence: Double
        public init(vitality: Double, bodyAge: Double, chronoAge: Double, deltaYears: Double,
                    bandYears: Double, contributions: [Contribution], factorsUsed: Int, bloodYears: Double = 0,
                    confidence: Double = 1) {
            self.vitality = vitality; self.bodyAge = bodyAge; self.chronoAge = chronoAge
            self.deltaYears = deltaYears; self.bandYears = bandYears
            self.contributions = contributions; self.factorsUsed = factorsUsed
            self.bloodYears = bloodYears
            self.confidence = confidence
        }
    }

    /// Minimum distinct factors before we'll show a number (honesty gate).
    public static let minFactors = 3
    /// Waist ÷ height where the waist factor starts adding years.
    public static let waistToHeightReference = 0.5
    /// Measures that refine body age but never make one on their own: the body measures and the two read
    /// from recorded workouts.
    public static let optionalBodyKeys: Set<String> = ["waist", "bodyfat", "exercise", "strength", "alcohol", "nutrition", "smoking"]

    /// Smoking, against never. Jha et al., NEJM 2013 (US NHIS, 202,248 adults): current smokers lose more than
    /// 10 years of life; quitting at 25–34, 35–44, 45–54 and 55–64 wins back about 10, 9, 6 and 4 of them. Past
    /// 64 the paper gives no figure, so 55-plus keeps the 55–64 one. Years are written as ln(hazard) through the
    /// Gompertz slope, so the overlap shrink leaves them a little under Jha's.
    /// Vaping alone counts nothing: no cohort has followed vapers long enough for a mortality figure, so it is
    /// recorded but left out rather than guessed.
    public enum Smoking: String, CaseIterable, Sendable {
        case never, quitBefore35, quit35to44, quit45to54, quit55Plus, current, vapeOnly
        public var yearsLost: Double {
            switch self {
            case .never, .quitBefore35, .vapeOnly: 0
            case .quit35to44: 1
            case .quit45to54: 4
            case .quit55Plus: 6
            case .current: 10
            }
        }
    }

    /// Diet against the middle. Shan et al., JAMA Intern Med 2023 (NHS and HPFS, 119,315 adults, 36 years):
    /// the Alternate Healthy Eating Index's top quintile against its bottom, HR 0.80 for all-cause death.
    /// Aura's food score is built on the same index (Chiuve 2012), so it is read as a rough percentile: 50
    /// adds nothing, and the ends (10 and 90, the quintile middles) sit half of ln(0.80) either side.
    public static func nutritionLnHazard(score s: Double) -> Double {
        (50 - min(max(s, 10), 90)) / 80 * log(1 / 0.80)
    }

    /// Alcohol against the lowest-risk level. Wood et al., Lancet 2018 (599,912 current drinkers, 83 cohorts):
    /// lowest all-cause mortality up to about 100 g a week, with no benefit below it; against that, life
    /// expectancy at 40 about 0.5 years shorter at 100–200 g, 1–2 years at 200–350 g, 4–5 years above 350 g.
    /// Those years, at each band's middle, are written as ln(hazard) through the Gompertz slope, so before
    /// the overlap shrink they read back as Wood's years. It never takes years off.
    public static func alcoholLnHazard(gramsPerWeek g: Double) -> Double {
        piecewise(max(0, g), [(100, 0), (150, 0.5 * lnHazardPerYear), (275, 1.5 * lnHazardPerYear),
                              (400, 4.5 * lnHazardPerYear)])
    }

    /// How much blood age weighs against the wearable estimate, by age: 0.3 at 30 and under, rising 0.02 a
    /// year to 0.7 from 50 (the wearable side mirrors it), so blood counts more as risk rises with age.
    public static func bloodWeight(age: Double) -> Double { clamp(0.3 + 0.02 * (age - 30), 0.3, 0.7) }

    /// A test's weight by its age in days: whole to 90, then 0.75, 0.5, 0.25 by quarter, none after a year.
    public static func bloodFreshness(days: Double) -> Double {
        days <= 90 ? 1 : days <= 181 ? 0.75 : days <= 273 ? 0.5 : days <= 365 ? 0.25 : 0
    }

    /// Piecewise-linear ln(hazard) through `points` (minutes, ln HR), held flat past both ends.
    private static func piecewise(_ x: Double, _ points: [(Double, Double)]) -> Double {
        guard let first = points.first, let last = points.last else { return 0 }
        if x <= first.0 { return first.1 }
        if x >= last.0 { return last.1 }
        for (a, b) in zip(points, points.dropFirst()) where x <= b.0 {
            return a.1 + (b.1 - a.1) * (x - a.0) / (b.0 - a.0)
        }
        return last.1
    }

    /// Exercise against the guideline minimum (150 min a week = 0). Lee et al., Circulation 2022 (NHS and
    /// HPFS, 116,221 adults, 30 years): meeting the moderate guideline vs none, about 21% lower all-cause
    /// mortality (HR ≈ 0.79, so none sits at ln(1/0.79) above the guideline); two to four times it, a further
    /// 3–13% lower (0.92 taken at 450 min); no clear further benefit from 600 min.
    public static func exerciseLnHazard(minutesPerWeek m: Double) -> Double {
        piecewise(max(0, m), [(0, log(1 / 0.79)), (150, 0), (450, log(0.92))])
    }

    /// Strength training against none (most adults do none, so none = 0). Momma et al., BJSM 2022 (16
    /// cohorts): a J-shaped curve, the largest drop, about 10–20% (0.85 taken), at 30–60 minutes a week,
    /// fading at higher volumes (back toward 0.95 by 240 minutes). It never adds years.
    public static func strengthLnHazard(minutesPerWeek m: Double) -> Double {
        piecewise(max(0, m), [(0, 0), (30, log(0.85)), (130, log(0.85)), (240, log(0.95))])
    }
    /// Body fat % with the lowest mortality (NHANES 1988–2011, Zhao et al. 2018, bioimpedance), by sex.
    /// Nil for anyone else: no source gives one.
    public static func bodyFatReference(sex: String) -> Double? {
        switch sex { case "male": 25; case "female": 35; default: nil }
    }
    /// Minimum recorded nights in the week. One night already yields three factors (resting HR, HRV,
    /// sleep), so the factor gate alone let a single night produce a Body Age.
    public static let minNights = 4
    /// Recorded nights in all before Body Age is shown as a reading. Until then it is calibrating: the
    /// app may show the weekly figure greyed as provisional, but never stores or reports it.
    public static let calibrationNights = 14
    public static let bandYears = 5.0

    /// Converts one signed log-hazard contribution through the same overlap correction and Gompertz
    /// years mapping as `compute`. Positive values add modelled years; negative values subtract them.
    /// This is a model attribution before the final 20...90 Body Age clamp, not an uncertainty bound.
    public static func ageEffectYears(for contribution: Contribution) -> Double {
        contribution.lnHazard * overlapShrink / lnHazardPerYear
    }

    private static func clamp(_ v: Double, _ lo: Double, _ hi: Double) -> Double { min(hi, max(lo, v)) }

    /// Seated, awake pulse minus the lowest sustained 5-min HR in bed, in bpm: office to mean night HR
    /// −10.4 (Böhm et al., J Hypertens 2020;38:2416) plus mean sleeping HR to lowest 5-min mean −7.3
    /// (measured on Walch et al. 2019, Apple Watch with polysomnography, 31 adults).
    public static let seatedToNightRestingHR = 17.7

    /// Reference resting HR by age and sex (bpm) on the measure Aura feeds in: the lowest sustained
    /// 5-min HR in bed. A person at the reference contributes 0.
    ///
    /// NHANES 2005-06 seated 60-s pulse, survey-weighted quadratic in age per sex (raw band means jump
    /// 2-3 SE between neighbours), at the band midpoints, minus 17.7 bpm:
    /// office to mean night HR −10.4 (Böhm et al., J Hypertens 2020;38:2416, 56,901 patients) and mean
    /// sleeping HR to lowest 5-min mean −7.3 (measured on Walch et al. 2019, Apple Watch with
    /// polysomnography, 31 adults). Piecewise-linear between band midpoints, held outside them.
    /// A non-binary or unstated sex takes the midpoint of the two curves, as `vo2maxNorm` does.
    public static func restingHRNorm(forAge age: Double, sex: String) -> Double {
        let male: [(Double, Double)] = [(24, 54.3), (35, 54.4), (45, 54.0), (55, 53.2), (65, 51.8), (75, 49.9), (82, 48.3)]
        let female: [(Double, Double)] = [(24, 61.3), (35, 58.7), (45, 56.6), (55, 54.9), (65, 53.4), (75, 52.3), (82, 51.7)]
        func interpolate(_ anchors: [(Double, Double)]) -> Double {
            if age <= anchors[0].0 { return anchors[0].1 }
            if age >= anchors[anchors.count - 1].0 { return anchors[anchors.count - 1].1 }
            for i in 1..<anchors.count where age <= anchors[i].0 {
                let (a0, v0) = anchors[i - 1]; let (a1, v1) = anchors[i]
                return v0 + (v1 - v0) * (age - a0) / (a1 - a0)
            }
            return anchors[anchors.count - 1].1
        }
        switch sex.lowercased() {
        case "male":   return interpolate(male)
        case "female": return interpolate(female)
        default:       return (interpolate(male) + interpolate(female)) / 2
        }
    }

    /// Nocturnal RMSSD ~50th-percentile by age (ms), piecewise-linear between decade anchors (the WHOOP-
    /// window norms banked in the spec — never mixed with daytime clinical norms). The reference for the
    /// HRV factor: a person at the age norm contributes 0.
    public static func rmssdNorm(forAge age: Double) -> Double {
        let anchors: [(Double, Double)] = [(20, 47), (30, 40), (40, 33), (50, 29), (60, 25), (70, 22), (80, 20)]
        if age <= anchors[0].0 { return anchors[0].1 }
        if age >= anchors[anchors.count - 1].0 { return anchors[anchors.count - 1].1 }
        for i in 1..<anchors.count where age <= anchors[i].0 {
            let (a0, v0) = anchors[i - 1]; let (a1, v1) = anchors[i]
            return v0 + (v1 - v0) * (age - a0) / (a1 - a0)
        }
        return anchors[anchors.count - 1].1
    }

    /// Age/sex 50th-percentile VO₂max (ml/kg/min), piecewise-linear between decade midpoints. The
    /// reference for the fitness factor: a person at their age norm contributes 0.
    ///
    /// Anchors are the FRIEND registry's treadmill percentiles (Kaminsky et al.), which is the same
    /// population the hazard coefficient above is quoted against. They are POPULATION norms, deliberately
    /// model-independent: `vo2max_est` may arrive from the Nes waist equation or the waist-free Uth
    /// HR-ratio fallback, and a reference derived from either one would cancel that model's own terms
    /// out of the comparison instead of measuring the person against anyone.
    ///
    /// A non-binary or unstated sex takes the midpoint of the two curves rather than defaulting to one:
    /// the honest answer is "between these", not "assume male".
    public static func vo2maxNorm(forAge age: Double, sex: String) -> Double {
        let male: [(Double, Double)] = [(25, 48.0), (35, 42.4), (45, 38.4), (55, 33.8), (65, 29.1), (75, 24.3)]
        let female: [(Double, Double)] = [(25, 37.6), (35, 33.6), (45, 30.2), (55, 26.7), (65, 23.4), (75, 20.0)]
        func interpolate(_ anchors: [(Double, Double)]) -> Double {
            if age <= anchors[0].0 { return anchors[0].1 }
            if age >= anchors[anchors.count - 1].0 { return anchors[anchors.count - 1].1 }
            for i in 1..<anchors.count where age <= anchors[i].0 {
                let (a0, v0) = anchors[i - 1]; let (a1, v1) = anchors[i]
                return v0 + (v1 - v0) * (age - a0) / (a1 - a0)
            }
            return anchors[anchors.count - 1].1
        }
        switch sex.lowercased() {
        case "male":   return interpolate(male)
        case "female": return interpolate(female)
        default:       return (interpolate(male) + interpolate(female)) / 2
        }
    }

    /// Sleep regularity (0–1) from a window of nightly sleep durations (hours): 1 − coefficient of
    /// variation, clamped. A rough but honest on-device proxy for the Sleep Regularity Index when we only
    /// have durations, not full timing. Fewer than 3 nights → nil (not enough to judge).
    public static func sleepConsistency(nightlyHours: [Double]) -> Double? {
        let xs = nightlyHours.filter { $0 > 0 }
        guard xs.count >= 3 else { return nil }
        let mean = xs.reduce(0, +) / Double(xs.count)
        guard mean > 0 else { return nil }
        let variance = xs.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(xs.count)
        let cv = variance.squareRoot() / mean
        return clamp(1 - cv, 0, 1)
    }

    /// Compute the per-factor log-hazard contributions present in `inputs`. Each references a population
    /// value, so an average person nets ~0. Published per-unit hazard ratios (conservative, clamped):
    ///   • Resting HR: +~10.5% all-cause mortality per +10 bpm (UK Biobank / meta-analyses), vs `restingHRNorm`.
    ///   • VO₂max: ~14% per MET (3.5 ml/kg/min) vs the age/sex-expected value (FRIEND). fitter = protective.
    ///   • Sleep duration: U-shaped, optimum ~7.5 h; only deviation beyond ±0.5 h adds hazard (~12%/h).
    ///   • Sleep regularity: most-regular vs least ≈ HR 0.70 (UK Biobank SRI). ref 0.75 of the 0–1 range.
    ///   • HRV (RMSSD): ~16% per relative SD below the age norm (lower HRV = higher hazard).
    ///   • Steps: ~12% per 1,000 steps/day up to ~7k, diminishing to ~11k (pooled step-mortality meta).
    ///   • Waist ÷ height: HR 1.24 per +0.1 (Jayedi et al., BMJ 2020, 72-cohort dose-response meta-analysis),
    ///     counted only above 0.5. The curve is U-shaped, so being thinner than that earns nothing.
    ///   • Body fat %, when there is no waist: HR 1.11 per +10 points (Int J Obes 2022, 35 cohorts), counted
    ///     above the sex's lowest-risk point (about 25% men, 35% women, NHANES 1988–2011, bioimpedance as a
    ///     scale measures it). Skipped from 60, where the meta-analysis found no clear effect (HR 0.92).
    public static func contributions(_ inputs: Inputs) -> [Contribution] {
        var out: [Contribution] = []
        if let rhr = inputs.restingHR, let ref = inputs.restingHRNorm {
            out.append(Contribution(key: "rhr", label: "Resting heart rate",
                                    lnHazard: ((rhr - ref) / 10) * 0.100))
        }
        if let vo2 = inputs.vo2max, let exp = inputs.expectedVO2max, exp > 0 {
            // (expected − vo2): if fitter than expected this is negative → protective.
            out.append(Contribution(key: "vo2max", label: "Cardio fitness",
                                    lnHazard: clamp((exp - vo2) / 3.5, -4, 4) * 0.130))
        }
        if let sh = inputs.sleepHours {
            let dev = max(0, abs(sh - 7.5) - 0.5)   // only deviation > ±0.5 h is a risk; optimum is neutral
            out.append(Contribution(key: "sleep", label: "Sleep duration",
                                    lnHazard: clamp(dev, 0, 3) * 0.110))
        }
        if let c = inputs.sleepConsistency {
            out.append(Contribution(key: "consistency", label: "Sleep regularity",
                                    lnHazard: (0.75 - clamp(c, 0, 1)) * 0.450))
        }
        if let h = inputs.rmssd, let norm = inputs.rmssdNorm, norm > 0 {
            out.append(Contribution(key: "hrv", label: "Heart-rate variability",
                                    lnHazard: clamp((norm - h) / norm, -1, 1) * 0.160))
        }
        if let w = inputs.waistToHeight, w > 0 {
            out.append(Contribution(key: "waist", label: "Waist to height",
                                    lnHazard: clamp((w - waistToHeightReference) / 0.1, 0, 3) * log(1.24)))
        }
        if inputs.waistToHeight == nil, inputs.chronoAge < 60,
           let bf = inputs.bodyFatPercent, let ref = inputs.bodyFatReference, bf > 0 {
            out.append(Contribution(key: "bodyfat", label: "Body fat",
                                    lnHazard: clamp((bf - ref) / 10, 0, 2) * log(1.11)))
        }
        if let m = inputs.exerciseMinutesPerWeek {
            out.append(Contribution(key: "exercise", label: "Exercise minutes", lnHazard: exerciseLnHazard(minutesPerWeek: m)))
        }
        if let m = inputs.strengthMinutesPerWeek {
            out.append(Contribution(key: "strength", label: "Strength training", lnHazard: strengthLnHazard(minutesPerWeek: m)))
        }
        if let g = inputs.alcoholGramsPerWeek {
            out.append(Contribution(key: "alcohol", label: "Alcohol", lnHazard: alcoholLnHazard(gramsPerWeek: g)))
        }
        if let s = inputs.smoking {
            out.append(Contribution(key: "smoking", label: "Smoking", lnHazard: s.yearsLost * lnHazardPerYear))
        }
        if let s = inputs.foodScore {
            out.append(Contribution(key: "nutrition", label: "Nutrition", lnHazard: nutritionLnHazard(score: s)))
        }
        if let s = inputs.steps {
            // Below ~7k each −1,000 steps adds hazard; protection caps near 11k (diminishing returns).
            let deficit = (7000 - clamp(s, 0, 11000)) / 1000
            out.append(Contribution(key: "steps", label: "Daily steps",
                                    lnHazard: clamp(deficit, -4, 4) * 0.064))
        }
        // A measure counts for as much of its effect as it is sure of.
        return out.map { c in
            guard let k = inputs.confidence[c.key] else { return c }
            return Contribution(key: c.key, label: c.label, lnHazard: c.lnHazard * min(max(k, 0), 1))
        }
    }

    /// Full Vitality + Body Age. Returns nil until at least `minFactors` inputs and `minNights` nights are present.
    public static func compute(_ inputs: Inputs) -> Result? {
        guard inputs.chronoAge > 0 else { return nil }
        let contribs = contributions(inputs)
        guard contribs.filter({ !optionalBodyKeys.contains($0.key) }).count >= minFactors else { return nil }
        if let n = inputs.nightsObserved, n < minNights { return nil }
        let sumLn = contribs.reduce(0) { $0 + $1.lnHazard } * overlapShrink
        let known = contribs.map { min(max(inputs.confidence[$0.key] ?? 1, 0), 1) }
        let meanConfidence = known.isEmpty ? 1 : known.reduce(0, +) / Double(known.count)
        let deltaAge = sumLn / lnHazardPerYear              // +ve = ages you
        let wearable = clamp(inputs.chronoAge + deltaAge, minBodyAge, maxBodyAge)
        // A fresh blood test joins as a weighted mean: blood age's weight grows with age and fades with the
        // test's age; the wearable side keeps the rest (`1 − bloodWeight`).
        var bodyAge = wearable
        if let blood = inputs.bloodAge, let fresh = inputs.bloodFreshness, fresh > 0 {
            // Both sides weigh by how sure they are: the wearable side by its measures' mean
            // confidence, so thin wearable data lets a fresh test count for more.
            let wB = bloodWeight(age: inputs.chronoAge) * min(fresh, 1)
            let wW = (1 - bloodWeight(age: inputs.chronoAge)) * max(meanConfidence, 0.05)
            bodyAge = clamp((wearable * wW + blood * wB) / (wW + wB), minBodyAge, maxBodyAge)
        }
        let delta = inputs.chronoAge - bodyAge              // +ve = younger than your age
        let vitality = clamp(50 + delta * vitalityPerYear, 0, 100)
        return Result(vitality: vitality, bodyAge: bodyAge, chronoAge: inputs.chronoAge,
                      deltaYears: delta, bandYears: bandYears, contributions: contribs,
                      factorsUsed: contribs.count, bloodYears: bodyAge - wearable, confidence: meanConfidence)
    }
}
