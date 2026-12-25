import Foundation

/// VO₂ max as a ladder for the wearer's age and sex: seven rungs cut at published population percentiles.
/// Pure and database-free.
///
/// Source: Kaminsky LA, Arena R, Myers J. "Reference Standards for Cardiorespiratory Fitness Measured With
/// Cardiopulmonary Exercise Testing: Data From the Fitness Registry and the Importance of Exercise National
/// Database". Mayo Clin Proc. 2015;90(11):1515–1523 (FRIEND). doi:10.1016/j.mayocp.2015.07.026.
/// Table 3, "Men from FRIEND" and "Women from FRIEND": measured VO₂max (mL·kg⁻¹·min⁻¹) from treadmill tests of
/// 7,783 people free of known cardiovascular disease, by decade from 20–29 to 70–79, at the 5th, 10th, 25th,
/// 50th, 75th, 90th and 95th percentiles. The 10th to 95th are used here, copied without change.
///
/// The rungs' names are Aura's. A person outside the table's ages is placed against its nearest decade, and the
/// caller says so. An unstated sex takes the midpoint of the two tables, as `VitalityEngine.vo2maxNorm` does.
public enum VO2MaxLadder {

    public enum Rung: Int, CaseIterable, Comparable, Sendable {
        /// Under the 10th percentile.
        case starting
        /// 10th to 25th.
        case building
        /// 25th to 50th.
        case active
        /// 50th to 75th.
        case trained
        /// 75th to 90th.
        case wellTrained
        /// 90th to 95th.
        case athletic
        /// 95th and over.
        case elite

        public static func < (a: Rung, b: Rung) -> Bool { a.rawValue < b.rawValue }

        /// The percentile the rung starts at; 0 for the first.
        public var fromPercentile: Int { [0, 10, 25, 50, 75, 90, 95][rawValue] }
    }

    public enum Sex: Sendable { case male, female, unstated }

    /// One decade of the table: the lower edge of each rung above the first, in mL/kg/min (10th, 25th, 50th,
    /// 75th, 90th, 95th percentile).
    public struct Decade: Equatable, Sendable {
        /// "20–29" … "70–79".
        public let ages: ClosedRange<Int>
        public let edges: [Double]
    }

    // Table 3, FRIEND, men: 10th, 25th, 50th, 75th, 90th, 95th.
    static let men: [Decade] = [
        Decade(ages: 20...29, edges: [32.1, 40.1, 48.0, 55.2, 61.8, 66.3]),
        Decade(ages: 30...39, edges: [30.2, 35.9, 42.4, 49.2, 56.5, 59.8]),
        Decade(ages: 40...49, edges: [26.8, 31.9, 37.8, 45.0, 52.1, 55.6]),
        Decade(ages: 50...59, edges: [22.8, 27.1, 32.6, 39.7, 45.6, 50.7]),
        Decade(ages: 60...69, edges: [19.8, 23.7, 28.2, 34.5, 40.3, 43.0]),
        Decade(ages: 70...79, edges: [17.1, 20.4, 24.4, 30.4, 36.6, 39.7]),
    ]

    // Table 3, FRIEND, women: 10th, 25th, 50th, 75th, 90th, 95th.
    static let women: [Decade] = [
        Decade(ages: 20...29, edges: [23.9, 30.5, 37.6, 44.7, 51.3, 56.0]),
        Decade(ages: 30...39, edges: [20.9, 25.3, 30.2, 36.1, 41.4, 45.8]),
        Decade(ages: 40...49, edges: [18.8, 22.1, 26.7, 32.4, 38.4, 41.7]),
        Decade(ages: 50...59, edges: [17.3, 19.9, 23.4, 27.6, 32.0, 35.9]),
        Decade(ages: 60...69, edges: [14.6, 17.2, 20.0, 23.8, 27.0, 29.4]),
        Decade(ages: 70...79, edges: [13.6, 15.6, 18.3, 20.8, 23.1, 24.1]),
    ]

    /// The table's decade for an age, clamped to 20–29 below and 70–79 above.
    public static func decade(age: Int, sex: Sex) -> Decade {
        let i = min(max((age - 20) / 10, 0), men.count - 1)
        switch sex {
        case .male: return men[i]
        case .female: return women[i]
        case .unstated:
            return Decade(ages: men[i].ages, edges: zip(men[i].edges, women[i].edges).map { (($0 + $1) / 2 * 10).rounded() / 10 })
        }
    }

    /// True when the age lies inside the table's 20 to 79.
    public static func covers(age: Int) -> Bool { (20...79).contains(age) }

    public struct Place: Equatable, Sendable {
        public let rung: Rung
        /// The next rung up and how far it is, in mL/kg/min; nil at the top.
        public let next: (rung: Rung, gap: Double)?

        public static func == (a: Place, b: Place) -> Bool {
            a.rung == b.rung && a.next?.rung == b.next?.rung && a.next?.gap == b.next?.gap
        }
    }

    /// Where a reading sits.
    public static func place(_ vo2max: Double, in decade: Decade) -> Place {
        let index = decade.edges.lastIndex { vo2max >= $0 }.map { $0 + 1 } ?? 0
        let rung = Rung(rawValue: index)!
        guard index < decade.edges.count, let up = Rung(rawValue: index + 1) else { return Place(rung: rung, next: nil) }
        return Place(rung: rung, next: (up, decade.edges[index] - vo2max))
    }

    /// The lower edge of each rung: 0 for the first, then the table's six edges.
    public static func floors(_ decade: Decade) -> [Double] { [0] + decade.edges }

    // MARK: A young estimate

    /// Weekly estimates before Aura calls its own VO₂ max settled. Aura's rule, not a published one: the
    /// estimate is written once a week from a week's resting heart rate, and four of them are a month.
    public static let settledAfterWeeks = 4

    /// Weeks still to go before the estimate settles, or nil once it has. `weeklyEstimates` counts the
    /// distinct weeks with an estimate.
    public static func weeksToSettle(weeklyEstimates: Int) -> Int? {
        weeklyEstimates >= settledAfterWeeks ? nil : settledAfterWeeks - max(0, weeklyEstimates)
    }
}
