import Foundation

// MARK: - Blood age (Levine PhenoAge, 2018)
//
// Phenotypic age from nine routine blood markers and chronological age: Levine ME et al., "An epigenetic
// biomarker of aging for lifespan and healthspan", Aging 10(4):573–591, 2018 (doi 10.18632/aging.101414),
// with the equation as corrected in Liu Z et al., PLoS Med 16(2):e1002760, 2019. Trained on NHANES III
// mortality. It needs all nine markers from one blood draw; there is no partial version.
//
// Units are the paper's: albumin g/L, creatinine µmol/L, glucose mmol/L, CRP mg/dL (natural log taken
// here), lymphocytes %, MCV fL, RDW %, alkaline phosphatase U/L, white cells 1000 cells/µL.

public enum PhenoAge {
    public struct Inputs: Equatable, Sendable {
        public var albuminGL: Double
        public var creatinineUmolL: Double
        public var glucoseMmolL: Double
        public var crpMgDL: Double
        public var lymphocytePct: Double
        public var mcvFL: Double
        public var rdwPct: Double
        public var alkalinePhosphataseUL: Double
        public var wbcThousandPerUL: Double
        public var ageYears: Double

        public init(albuminGL: Double, creatinineUmolL: Double, glucoseMmolL: Double, crpMgDL: Double,
                    lymphocytePct: Double, mcvFL: Double, rdwPct: Double, alkalinePhosphataseUL: Double,
                    wbcThousandPerUL: Double, ageYears: Double) {
            self.albuminGL = albuminGL
            self.creatinineUmolL = creatinineUmolL
            self.glucoseMmolL = glucoseMmolL
            self.crpMgDL = crpMgDL
            self.lymphocytePct = lymphocytePct
            self.mcvFL = mcvFL
            self.rdwPct = rdwPct
            self.alkalinePhosphataseUL = alkalinePhosphataseUL
            self.wbcThousandPerUL = wbcThousandPerUL
            self.ageYears = ageYears
        }
    }

    static let gamma = 0.0076927

    /// Phenotypic age in years, or nil when an input is out of the model's reach (CRP of zero or below,
    /// a result that leaves the mortality score at 0 or 1).
    public static func years(_ x: Inputs) -> Double? {
        guard x.crpMgDL > 0, x.ageYears > 0 else { return nil }
        let xb = -19.9067
            - 0.0336 * x.albuminGL
            + 0.0095 * x.creatinineUmolL
            + 0.1953 * x.glucoseMmolL
            + 0.0954 * log(x.crpMgDL)
            - 0.0120 * x.lymphocytePct
            + 0.0268 * x.mcvFL
            + 0.3306 * x.rdwPct
            + 0.00188 * x.alkalinePhosphataseUL
            + 0.0554 * x.wbcThousandPerUL
            + 0.0804 * x.ageYears
        // Ten-year mortality score from the Gompertz model.
        let mortality = 1 - exp(-exp(xb) * (exp(120 * gamma) - 1) / gamma)
        guard mortality > 0, mortality < 1 else { return nil }
        let age = 141.50225 + log(-0.00553 * log(1 - mortality)) / 0.090165
        return age.isFinite ? age : nil
    }
}
