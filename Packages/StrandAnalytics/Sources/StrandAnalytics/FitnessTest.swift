import Foundation

/// A fitness test done at home, and the published table it is compared with, where a good one is free to use.
///
/// Every number below was read at the study itself on 24 Dec 2026:
/// - Grip: Dodds et al. 2014, PLoS ONE 9(12):e113637, Table 2. Twelve British studies, 60,803 readings, the best
///   squeeze of either hand in kg. CC BY.
/// - Chair stand: Grgic et al. 2026, GeroScience, doi 10.1007/s11357-025-01863-8, Tables 2 and 3.
///   45,470 people aged 50 and over in 14 European countries, whole seconds. CC BY 4.0.
/// - Balance: Seino et al. 2014, PLoS ONE 9(6):e99487, Tables 5 and 6, one leg with eyes open, the better of two
///   tries, stopped at 60 s. 3,229 people in Japan aged 65 and over, quintiles. CC BY. Its oldest group (85 and
///   over) is 27 men and 48 women, too few to compare with, so it is left out.
/// - Dead hang: no study with a table for adults was found, so it is never compared.
public enum FitnessTest: String, CaseIterable, Codable, Sendable, Identifiable {
    case grip, deadHang, chairStand, balance

    public var id: String { rawValue }
    /// Five stands are quicker when you are fitter; the other three are better higher.
    public var lowerIsBetter: Bool { self == .chairStand }
    public var isTimed: Bool { self != .grip }
    /// The balance test stops here, so its results compare with the study's.
    public var stopsAt: Double? { self == .balance ? 60 : nil }
    /// What can be kept: kilograms for grip, seconds for the rest.
    public var plausible: ClosedRange<Double> {
        switch self {
        case .grip: 1...120
        case .deadHang: 1...3600
        case .chairStand: 2...180
        case .balance: 0.5...60
        }
    }

    public func best(_ values: [Double]) -> Double? { lowerIsBetter ? values.min() : values.max() }

    public struct Reference: Equatable, Sendable {
        /// The ages the row is for; one age when the study gives the value at that exact age.
        public let ages: ClosedRange<Int>
        public let male: Bool
        /// The middle of the group: half of it for grip, six in ten for the chair stand and balance.
        public let usual: ClosedRange<Double>
    }

    public enum Standing: Equatable, Sendable { case better, usual, worse }

    public enum Comparison: Equatable, Sendable {
        case table(Reference)
        /// The table needs an age, and a sex it has a column for.
        case needsProfile
        /// The study did not measure people of this age.
        case outsideAges(ClosedRange<Int>)
        case noTable
    }

    /// `age` and `male` are nil when the wearer has not said.
    public func comparison(age: Int?, male: Bool?) -> Comparison {
        switch self {
        case .deadHang: return .noTable
        case .grip:
            guard let age, let male else { return .needsProfile }
            guard (18...92).contains(age),
                  let row = Self.gripRows.min(by: { abs($0.age - age) < abs($1.age - age) }) else { return .outsideAges(18...92) }
            let c = male ? row.men : row.women
            return .table(Reference(ages: row.age...row.age, male: male, usual: c.p25...c.p75))
        case .chairStand:
            guard let age, let male else { return .needsProfile }
            guard age <= 100, let row = Self.chairRows.last(where: { $0.from <= age }) else { return .outsideAges(50...100) }
            let c = male ? row.men : row.women
            return .table(Reference(ages: row.from...row.to, male: male, usual: c.fast...c.slow))
        case .balance:
            guard let age, let male else { return .needsProfile }
            guard age <= 84, let row = Self.balanceRows.last(where: { $0.from <= age }) else { return .outsideAges(65...84) }
            let c = male ? row.men : row.women
            return .table(Reference(ages: row.from...row.to, male: male, usual: c.p20...c.p80))
        }
    }

    /// Where a result falls against the usual range. The grip and chair tables are in whole kilograms and seconds,
    /// so the result is read the same way: 12.3 s is inside 7 to 12.
    public func standing(_ value: Double, in reference: Reference) -> Standing {
        let read = self == .balance ? value : value.rounded()
        if reference.usual.contains(read) { return .usual }
        return (read > reference.usual.upperBound) == lowerIsBetter ? .worse : .better
    }

    // MARK: Tables

    typealias Middle = (p25: Double, p75: Double)
    /// Kilograms at the exact ages the study gives.
    static let gripRows: [(age: Int, men: Middle, women: Middle)] = [
        (20, (35, 46), (24, 32)),
        (25, (41, 55), (26, 35)),
        (30, (44, 58), (27, 35)),
        (35, (45, 58), (27, 35)),
        (40, (44, 57), (27, 35)),
        (45, (42, 56), (26, 34)),
        (50, (41, 54), (25, 33)),
        (55, (40, 53), (23, 32)),
        (60, (39, 51), (22, 31)),
        (65, (37, 48), (21, 29)),
        (70, (34, 44), (20, 27)),
        (75, (31, 41), (18, 25)),
        (80, (27, 37), (16, 23)),
        (85, (24, 33), (14, 20)),
        (90, (20, 29), (11, 17)),
    ]

    /// Seconds: the study's 80th percentile (faster) and the 20th (slower).
    typealias Seconds = (fast: Double, slow: Double)
    static let chairRows: [(from: Int, to: Int, men: Seconds, women: Seconds)] = [
        (50, 54, (7, 12), (7, 12)),
        (55, 59, (7, 12), (8, 13)),
        (60, 64, (8, 13), (8, 14)),
        (65, 69, (8, 14), (9, 15)),
        (70, 74, (8, 15), (9, 15)),
        (75, 79, (9, 15), (9, 17)),
        (80, 84, (10, 17), (11, 18)),
        (85, 89, (10, 18), (12, 20)),
        (90, 100, (11, 18), (12, 21)),
    ]

    /// Seconds on one leg: where the lowest fifth ends and the highest begins. 60 is the study's limit.
    typealias Fifths = (p20: Double, p80: Double)
    static let balanceRows: [(from: Int, to: Int, men: Fifths, women: Fifths)] = [
        (65, 69, (25, 60), (29, 60)),
        (70, 74, (15, 60), (12, 60)),
        (75, 79, (7, 60), (6, 60)),
        (80, 84, (4, 60), (3, 39)),
    ]
}
