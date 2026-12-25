import SwiftUI
import StrandAnalytics
import StrandImport

// MARK: - Blood age
//
// PhenoAge from the Lab Book: the nine markers from one draw (all dated the same day, none carried over
// from another test), converted to the paper's units, and your age on that day. It is its own number,
// beside the strap's ages and never mixed into them: a test is one moment every few months.

enum NoopBloodAge {
    enum Result: Equatable {
        /// `years` is the blood age; `realAge` your age on the test day.
        case ready(years: Double, realAge: Double, tested: Date)
        /// No complete test: the fullest one, with what counts in it and why the rest does not.
        case missing(BloodAgePanel.Draw)
        /// No confirmed date of birth to measure against.
        case noProfile

        /// The markers without a usable result, in the paper's order; the pages' counts and lists come from here.
        var gaps: [BloodAgePanel.Gap] {
            if case let .missing(draw) = self { return draw.gaps }
            return []
        }

        var isReady: Bool { if case .ready = self { true } else { false } }

        /// How many of the nine count.
        var counted: Int { keys.count - gaps.count }

        /// Some results are there but do not count: their unit, their value, their day or a printed limit; or all nine
        /// count and still give no age.
        var hasUnusable: Bool {
            guard case let .missing(draw) = self else { return false }
            return draw.gaps.isEmpty || draw.gaps.contains { $0.reason != .absent }
        }
    }

    /// The nine markers, in the paper's order.
    static let keys = BloodAgePanel.keys

    /// After this a test is old enough to suggest a new one.
    static let staleDays = 183.0

    /// One complete test: its date, its nine values in the paper's units, and the Blood age.
    struct Test: Equatable {
        let date: Date
        let values: [String: Double]
        let years: Double
        let realAge: Double
    }

    @MainActor
    private static func readings(_ states: [String: NoopLabMarkerState]) -> [String: [BloodAgePanel.Reading]] {
        Dictionary(uniqueKeysWithValues: keys.map { key in
            (key, (states[key]?.history ?? []).map { .init(day: $0.day, value: $0.value, unit: $0.unit, limit: $0.limit) })
        })
    }

    static func inputs(_ v: [String: Double], age: Double) -> PhenoAge.Inputs? {
        guard let albumin = v["albumin"], let creatinine = v["creatinine"], let glucose = v["fasting_glucose"],
              let crp = v["crp"], let lymph = v["lymphocytes_pct"], let mcv = v["mcv"], let rdw = v["rdw"],
              let alp = v["alp"], let wbc = v["wbc"] else { return nil }
        return .init(albuminGL: albumin, creatinineUmolL: creatinine, glucoseMmolL: glucose, crpMgDL: crp,
                     lymphocytePct: lymph, mcvFL: mcv, rdwPct: rdw, alkalinePhosphataseUL: alp,
                     wbcThousandPerUL: wbc, ageYears: age)
    }

    private static func realAge(at date: Date, dateOfBirth: Date) -> Double {
        date.timeIntervalSince(dateOfBirth) / (365.2425 * 86_400)
    }

    private static var profileConfirmed: Bool { UserDefaults.standard.bool(forKey: "noop.energy.profileConfirmed") }

    /// Every complete test, oldest first: each day all nine markers were measured on.
    @MainActor
    static func history(states: [String: NoopLabMarkerState], dateOfBirth: Date?) -> [Test] {
        guard let dateOfBirth, profileConfirmed else { return [] }
        var tests: [Test] = []
        for draw in BloodAgePanel.draws(readings(states)) {
            guard let date = draw.day.flatMap({ HistoryDateWindow.date(dayKey: $0) }) else { continue }
            let v = draw.values
            let age = realAge(at: date, dateOfBirth: dateOfBirth)
            guard age > 0, let input = inputs(v, age: age), let years = PhenoAge.years(input) else { continue }
            tests.append(Test(date: date, values: v, years: years, realAge: age))
        }
        return tests
    }

    /// Blood age from the newest complete draw. A later partial retest (CRP alone) does not move it; with no
    /// complete draw, what the fullest one still needs.
    @MainActor
    static func compute(states: [String: NoopLabMarkerState], dateOfBirth: Date?) -> Result {
        if let test = history(states: states, dateOfBirth: dateOfBirth).last {
            return .ready(years: test.years, realAge: test.realAge, tested: test.date)
        }
        let draw = BloodAgePanel.fullest(readings(states))
        guard draw.gaps.isEmpty else { return .missing(draw) }
        guard let dateOfBirth, profileConfirmed,
              let tested = draw.day.flatMap({ HistoryDateWindow.date(dayKey: $0) }),
              realAge(at: tested, dateOfBirth: dateOfBirth) > 0 else { return .noProfile }
        return .missing(draw)
    }

    /// What moved Blood age most between two tests: each marker swapped alone from the old value to the
    /// new, in years, largest first.
    @MainActor
    static func drivers(from old: Test, to new: Test) -> [(name: String, years: Double)] {
        guard let base = inputs(old.values, age: old.realAge).flatMap(PhenoAge.years) else { return [] }
        return keys.compactMap { key -> (String, Double)? in
            var v = old.values
            v[key] = new.values[key]
            guard let moved = inputs(v, age: old.realAge).flatMap(PhenoAge.years) else { return nil }
            return (name(key), moved - base)
        }
        .filter { abs($0.1) >= 0.05 }
        .sorted { abs($0.1) > abs($1.1) }
    }

    @MainActor static func name(_ key: String) -> String { NoopLabBook.name(for: key) }

    /// A result in the paper's unit; nil when the unit is not one Blood age accepts for the marker.
    static func convert(key: String, value: Double, unit: String) -> Double? {
        BloodAgePanel.convert(key: key, value: value, unit: unit)
    }
}

extension NoopMetric {
    /// Blood age as a sheet metric: one point per complete test, judged against your real age then.
    @MainActor
    static func bloodAge(_ tests: [NoopBloodAge.Test]) -> NoopMetric? {
        guard let latest = tests.last else { return nil }
        let points = tests.map { test in
            NoopMetricPoint(date: test.date, value: test.years,
                            source: String(localized: "real age \(test.realAge.formatted(.number.precision(.fractionLength(1))))"))
        }
        let age = latest.realAge
        let values = tests.map(\.years) + [age]
        let low = (values.min() ?? age) - 6, high = (values.max() ?? age) + 6
        var about = [String(localized: "Blood age is Levine's PhenoAge (2018): nine routine blood markers and your age, weighted by how strongly each predicted mortality in about 10,000 adults followed for over 20 years. Under your real age means your blood looks like that of younger people.")]
        if tests.count >= 2 {
            let moved = NoopBloodAge.drivers(from: tests[tests.count - 2], to: latest).prefix(3)
            if !moved.isEmpty {
                let list = moved.map { m in
                    String(localized: "\(m.name) \(m.years > 0 ? "+" : "−")\(abs(m.years).formatted(.number.precision(.fractionLength(1)))) years")
                }.formatted(.list(type: .and))
                about.append(String(localized: "Since your last test, what moved it most: \(list)."))
            }
        }
        about.append(String(localized: "It is a statistical estimate, not a diagnosis."))
        var metric = NoopMetric(id: "lab.bloodage", title: String(localized: "Blood age"), short: String(localized: "Blood age"),
                                unit: String(localized: "years"), decimals: 1, higherIsBetter: false,
                                zones: [.init(label: String(localized: "Younger"), range: -1e9..<age, color: NoopHTMLColor.green),
                                        .init(label: String(localized: "Older"), range: age..<1e9, color: NoopHTMLColor.warm)],
                                scale: low...high,
                                about: about.joined(separator: "\n\n"), value: { _ in nil },
                                zoneCaption: String(localized: "Against your real age on the day of your latest test"),
                                points: { points })
        metric.ranges = NoopMetricRange.lab
        return metric
    }
}

/// The Blood age card, on Biomarkers and on the Ages page.
struct NoopBloodAgeCard: View {
    let result: NoopBloodAge.Result
    /// Every complete test, oldest first, for the comparison and the sheet.
    var tests: [NoopBloodAge.Test] = []
    /// Opens the lab picker, for the markers still needed.
    var addResults: (() -> Void)? = nil
    /// Without its own card and label: inside the Blood row on Your ages, which already names it.
    var bare = false
    @Environment(Repository.self) private var repo
    @State private var sheetOpen = false

    var body: some View {
        Group {
            if bare { content } else { NoopHTMLCard(radius: 24, padding: 16) { content } }
        }
        .multilineTextAlignment(.leading)
        .contentShape(Rectangle())
        .noopPressableCard(if: !tests.isEmpty) { sheetOpen = true }
        .sheet(isPresented: $sheetOpen) {
            if let metric = NoopMetric.bloodAge(tests) {
                NoopMetricSheet(metrics: [metric], selectedID: metric.id)
                    .environment(repo)
                    .noopSheet()
            }
        }
    }

    private var content: some View {
            VStack(alignment: .leading, spacing: 10) {
                if !bare { NoopSectionLabel("Blood age", color: NoopHTMLColor.warm) }
                switch result {
                case let .ready(years, realAge, tested):
                    let gap = realAge - years
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(years.formatted(.number.precision(.fractionLength(1))))
                            .font(NoopHTMLFont.outfit200(54)).tracking(-2.2).monospacedDigit()
                        Text("years").font(NoopHTMLFont.sans(13)).foregroundStyle(NoopHTMLColor.copy)
                    }
                    Text(abs(gap) < 0.5 ? String(localized: "About your real age on the day of the test.")
                         : gap > 0 ? String(localized: "\(abs(gap).formatted(.number.precision(.fractionLength(1)))) years younger than your real age on the day of the test.")
                         : String(localized: "\(abs(gap).formatted(.number.precision(.fractionLength(1)))) years older than your real age on the day of the test."))
                        .font(NoopHTMLFont.sans(13.5, weight: .medium))
                        .foregroundStyle(gap >= -0.5 ? NoopHTMLColor.green : NoopHTMLColor.warm)
                        .fixedSize(horizontal: false, vertical: true)
                    if tests.count >= 2 {
                        let previous = tests[tests.count - 2]
                        let change = years - previous.years
                        Text(abs(change) < 0.05
                             ? String(localized: "The same as at your test of \(previous.date.formatted(.dateTime.day().month(.wide).year())).")
                             : String(localized: "\(abs(change).formatted(.number.precision(.fractionLength(1)))) years \(change < 0 ? String(localized: "younger") : String(localized: "older")) than at your test of \(previous.date.formatted(.dateTime.day().month(.wide).year())), when it was \(previous.years.formatted(.number.precision(.fractionLength(1)))).")
                        )
                            .font(NoopHTMLFont.sans(12.5)).foregroundStyle(change <= 0 ? NoopHTMLColor.green : NoopHTMLColor.warm)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    let days = Date().timeIntervalSince(tested) / 86_400
                    Text(days > NoopBloodAge.staleDays
                         ? String(localized: "From your test of \(tested.formatted(.dateTime.day().month(.wide).year())). That is over six months ago; a new test keeps it current.")
                         : String(localized: "From your test of \(tested.formatted(.dateTime.day().month(.wide).year())), nine markers and your age, after Levine's PhenoAge (2018)."))
                        .font(NoopHTMLFont.sans(11.5)).foregroundStyle(NoopHTMLColor.copy).lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                case let .missing(draw):
                    Text("Blood age needs nine markers from one test.")
                        .font(NoopHTMLFont.sans(13.5, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
                    ForEach(Self.needs(draw), id: \.self) { line in
                        Text(verbatim: line)
                            .font(NoopHTMLFont.sans(12)).foregroundStyle(NoopHTMLColor.copy).lineSpacing(3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let addResults {
                        Button("Add results", action: addResults).buttonStyle(NoopGoalWarmButtonStyle())
                    }
                case .noProfile:
                    Text("Confirm your date of birth in your profile, and Blood age is worked out from your results.")
                        .font(NoopHTMLFont.sans(12.5)).foregroundStyle(NoopHTMLColor.copy).lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// What the fullest test holds, then each kind of gap with its markers and what to do about it.
    private static func needs(_ draw: BloodAgePanel.Draw) -> [String] {
        func list(_ names: [String]) -> String? { names.isEmpty ? nil : names.formatted(.list(type: .and)) }
        func names(_ reason: BloodAgePanel.Reason) -> String? {
            list(draw.gaps.filter { $0.reason == reason }.map { NoopBloodAge.name($0.key).noopLocalized })
        }
        let otherDays = list(draw.gaps.compactMap { gap in
            guard case let .otherDay(day) = gap.reason else { return nil }
            return "\(NoopBloodAge.name(gap.key).noopLocalized) (\(date(day)))"
        })
        let misfits = list(draw.gaps.compactMap { gap in
            guard case let .range(value, unit) = gap.reason else { return nil }
            return "\(NoopBloodAge.name(gap.key).noopLocalized) (\(value.formatted(.number.precision(.fractionLength(0...4)))) \(NoopLabUnit.pretty(unit)))"
        })
        return [
            draw.values.isEmpty ? nil : draw.day.map { String(localized: "Your test of \(date($0)) has \(draw.values.count) of the nine.") },
            otherDays.map { String(localized: "From another day: \($0). If it was the same test, correct the date of its report; if not, take all nine in one test.") },
            names(.unit).map { String(localized: "Unit missing or unknown: \($0). Add that report again with the same date, with the units in the picture.") },
            misfits.map { String(localized: "Value and unit do not fit: \($0). Compare both with your report. Correct a wrong number in Edit results; for a wrong unit, add the report again with the same date.") },
            names(.inexact).map { String(localized: "No exact number: \($0). A limit such as >10, or a 0, cannot be counted. Ask your lab for the exact result.") },
            names(.absent).map { String(localized: "Still needed: \($0). A standard blood count and chemistry panel has them all.") },
            draw.gaps.isEmpty ? String(localized: "These nine results give no blood age. Check them against your report.") : nil,
        ].compactMap { $0 }
    }

    private static func date(_ day: String) -> String {
        HistoryDateWindow.date(dayKey: day)?.formatted(.dateTime.day().month(.wide).year()) ?? day
    }
}
