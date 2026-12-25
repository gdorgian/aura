import Foundation

/// The weights and limits the method pages state, read from the engines' own constants so a page can never
/// quote an old one. `ScoreMethodNumbersTests` pins each figure: a changed constant fails there, and the
/// page's words are then read again before the new figure ships.
public enum ScoreMethodNumbers {
    public enum Recovery {
        public static let hrv = RecoveryScorer.wHRV
        public static let restingHR = RecoveryScorer.wRHR
        public static let sleep = RecoveryScorer.wSleep
        public static let breathing = RecoveryScorer.wResp
        public static let skinTemperature = RecoveryScorer.wSkinTemp
        public static let greenFrom = Int(RecoveryScorer.bandYellowMax)
        public static let yellowFrom = Int(RecoveryScorer.bandRedMax)
        public static let firstNights = Baselines.minNightsSeed
        public static let settledNights = Baselines.minNightsTrust
        public static let staleDays = Baselines.staleDays
        /// What a night at your own normal on every input scores.
        public static var normalNight: Int {
            let b = RecoveryScorer.DriverBaseline(mean: 50, spread: 5)
            return Int((RecoveryScorer.recovery(hrv: 50, rhr: 50, resp: 50, hrvBaseline: b, rhrBaseline: b,
                                                respBaseline: b, sleepPerf: RecoveryScorer.sleepPerfCenter,
                                                skinTempDev: 0) ?? 0).rounded())
        }
        /// The sleep score that neither lifts nor lowers recovery.
        public static let neutralSleep = Int((RecoveryScorer.sleepPerfCenter * 100).rounded())
    }

    public enum Sleep {
        public static let duration = AnalyticsEngine.Rest.wDuration
        public static let efficiency = AnalyticsEngine.Rest.wEfficiency
        public static let regularity = AnalyticsEngine.Rest.wConsistency
        public static let deepAndREM = AnalyticsEngine.Rest.wRestorative
        public static let efficiencyZero = AnalyticsEngine.Rest.efficiencyZero
        public static let efficiencyFull = AnalyticsEngine.Rest.efficiencyFull
        public static let deepAndREMFull = AnalyticsEngine.Rest.restorativeTarget
        public static let deepFull = AnalyticsEngine.Rest.deepShareTarget
        public static let regularityDays = SleepRegularity.scoreWindowDays
        public static let adultNeedHours = Int(AnalyticsEngine.Rest.populationNeedFloorHours(age: 30))
        public static let teenNeedHours = Int(AnalyticsEngine.Rest.populationNeedFloorHours(age: 17))
        public static let maxNeedHours = AnalyticsEngine.Rest.maxNeedHours
        public static let needNights = AnalyticsEngine.Rest.minNeedNights
        public static let strainAddOnMinutes = Int(SleepNeed.strainAddOnCapMinutes)
        public static let debtMinutes = Int(SleepNeed.maxRepaymentMinutes)
    }

    /// The Aura day scale on the 0-100 axis.
    public enum Strain {
        private static func shown(_ on21: Double) -> Double { StrainScorer.effortValue(fromWhoopStrain: on21) }
        /// What ten more points of heart-rate reserve in the day's peak add.
        public static let peakPerTen = shown(DayStrainScorer.auraDayPeakSlope * 10)
        /// What ten more points of reserve in the day's average add, on a day worn in full.
        public static let averagePerTen = shown(DayStrainScorer.auraDayMeanSlope * 10)
        /// What comes off every day before the rest is added.
        public static let offset = shown(-DayStrainScorer.auraDayIntercept)
        /// The share of the workouts' joint score that is added.
        public static let workouts = DayStrainScorer.auraDaySessionWeight
        public static let workoutFloor = StrainScorer.effortFloor / 100
        public static let shortestMinutes = StrainScorer.minSpanSeconds / 60
        /// How many easier minutes one minute ten points higher counts for on the workout curve.
        public static let harderMinute = exp(StrainScorer.effortWeightBeta)
        public static let bridgedGapMinutes = DayStrainScorer.auraDayWornGapMinutes
    }

    public enum Stress {
        public static let highMarginBpm = Int(DaytimeStress.baselineRelativeHighMarginBPM)
        public static let highFrom = Int(DaytimeStress.highBandFloor)
        /// Where an hour at your own calm sits.
        public static let atCalm = DaytimeStress.squash(0)
        public static let firstDays = Baselines.minNightsSeed
        public static let calmShare = DaytimeStress.daytimeHRAggregatePercentile
        public static let movingShare = DaytimeStress.activityMaskFraction
        public static let minimumReadings = DaytimeStress.minHourHRSamples
        public static let fromHour = DaytimeStress.wakingStartHour
        public static let toHour = DaytimeStress.wakingEndHour
        public static let usesVariability = DaytimeStress.daytimeRMSSDScoringEnabled
    }

    public enum Energy {
        /// What a waking day of 16 hours takes, still and unstressed, from a usual night on.
        public static let wakingDay = Int((EnergyLevel.pressureScale * (1 - EnergyLevel.wakePressure)
            * (1 - exp(-16 / EnergyLevel.riseHours))).rounded())
        public static let movingReserve = EnergyLevel.movingReserve
        /// What an hour of hard training takes: 60 minutes at 80 % of heart-rate reserve, before drains ease.
        public static let hardHourMen = Int((EnergyLevel.exertionScale * 60 * 0.8 * 0.64 * exp(1.92 * 0.8)).rounded())
        public static let hardHourWomen = Int((EnergyLevel.exertionScale * 60 * 0.8 * 0.86 * exp(1.67 * 0.8)).rounded())
        public static let hardReserve = 0.8
        public static let stressFrom = Int(EnergyLevel.stressFrom)
        /// What an hour at the start of the High band takes while still.
        public static let stressedHour = Int((EnergyLevel.stressRate * (EnergyLevel.stressFrom - EnergyLevel.calmReference) * 60).rounded())
        public static let calmHour = Int((EnergyLevel.restRate * 60).rounded())
        public static let easesBelow = 25
        public static let staleMinutes = Int(EnergyLevel.staleAfter / 60)
    }

    public enum BodyAge {
        public static let strapMeasures = 6
        public static let minMeasures = VitalityEngine.minFactors
        public static let minNights = VitalityEngine.minNights
        public static let firstNights = VitalityEngine.calibrationNights
        public static let band = Int(VitalityEngine.bandYears)
        public static let doublingYears = Int((log(2) / VitalityEngine.lnHazardPerYear).rounded())
        public static let overlapShare = VitalityEngine.overlapShrink
        public static let youngest = Int(VitalityEngine.minBodyAge)
        public static let oldest = Int(VitalityEngine.maxBodyAge)
        public static let bestSleepHours = 7.5
        public static let stepsReference = 7_000
        public static let stepsCap = 11_000
        public static let bloodShareYoung = VitalityEngine.bloodWeight(age: 30)
        public static let bloodShareOlder = VitalityEngine.bloodWeight(age: 50)
    }

    public enum Readiness {
        private typealias Engine = HRVReadiness
        public static let averageNights = Engine.rollWindow
        public static let normalNights = Engine.longWindow
        public static let shortNormalNights = Engine.longWindowFallback
        /// Half of the usual night-to-night spread, either side of the average.
        public static let bandShare = Engine.swcK
        public static let firstNights = Engine.minNights
        public static let watchNights = Engine.cvTrendWindow
        public static let lowest = Int(Baselines.hrvCfg.minVal)
        public static let highest = Int(Baselines.hrvCfg.maxVal)
    }
}
