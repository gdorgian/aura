#if os(iOS)
import Foundation
import Observation
import StrandAnalytics
import StrandFitness
import WhoopStore

/// Your ages, measured, for the production shell: ONE engine —
/// `VitalityEngine` — for the hero, its band and its drivers, from one call per window through
/// `IntelligenceEngine.vitalityInputs`, the shared input builder. The stored weekly `body_age` series
/// is NOT read: it is written from a different input set (no VO₂max, the duration-proxy regularity),
/// so drawing it beside these drivers would put two engines' answers on one screen.
struct NoopAgesRecord: Equatable {
    struct Driver: Equatable, Identifiable, Codable {
        let key: String
        let name: String
        /// Signed modelled years (negative takes years off).
        let years: Double
        var id: String { key }
    }

    /// The last seven days' result; nil until the engine has its three inputs and the age is the wearer's.
    var bodyAge: Double?
    var chronoAge: Int = 0
    /// The same age in exact years, from the date of birth. Nil on a record saved before it existed.
    var chronoAgeYears: Double?
    /// The age every body-age gap is measured against: exact years, whole years as the fallback.
    var exactChronoAge: Double { chronoAgeYears ?? Double(chronoAge) }
    var band: Double = VitalityEngine.bandYears
    var drivers: [Driver] = []
    struct AgeWeek: Equatable, Codable { var end: Date; var age: Double }
    struct PaceWeek: Equatable { var end: Date; var pace: AgingPace.Result? }
    /// Up to ten weekly results from the same engine, oldest → newest, with each week's last day.
    var history: [AgeWeek] = []
    /// The stored weekly Fitness Age and VO₂max estimate — a separate question the design keeps apart.
    var fitnessAge: Double?
    var vo2max: Double?
    /// Number of usable factors in the current seven-day VitalityEngine window. This is the
    /// actual gate for this build, not the prototype BioAge model's 28-instrument fixture.
    var factorsAvailable = 0
    /// Recorded nights in the same window; Body Age also waits for `VitalityEngine.minNights`.
    var nightsAvailable = 0
    /// Recorded nights in all. Below `VitalityEngine.calibrationNights` Body Age is calibrating.
    var totalNights = 0
    /// This week's figure while calibrating, drawn greyed; nil once `bodyAge` is a reading.
    var provisionalAge: Double?
    var calibrating: Bool { totalNights < VitalityEngine.calibrationNights }
    var buildReason: String {
        if !loaded { return String(localized: "Checking recorded signals") }
        if chronoAge <= 0 { return String(localized: "Confirm your profile") }
        if calibrating { return String(localized: "Calibrating \u{00B7} \(totalNights) of \(VitalityEngine.calibrationNights) nights") }
        if factorsAvailable >= VitalityEngine.minFactors, nightsAvailable < VitalityEngine.minNights {
            return String(localized: "\(nightsAvailable) of \(VitalityEngine.minNights) nights this week")
        }
        return String(localized: "\(min(factorsAvailable, VitalityEngine.minFactors)) of \(VitalityEngine.minFactors) model factors")
    }
    /// Each factor's engine input per week, oldest → newest, over 26 weeks (the six-month average and
    /// the driver's ten-week line), keyed like `Contribution.key`. Nil for a week without that input.
    var weeklyInputs: [String: [Double?]] = [:]
    /// Each factor's signed years per week, on the same 26 weeks, from the engine's own contributions:
    /// Your ages shows a past week's factors as they stood then. Nil for a week without that input.
    var weeklyYears: [String: [Double?]] = [:]
    /// This week's engine inputs, kept so Your ages can run the engine again with one input changed
    /// (the "what if" on each factor). Nil until there is a body age.
    var currentInputs: VitalityEngine.Inputs?
    var weeklyInputDates: [Date] = []
    /// Each factor's best 4-week average in the last year, which caps what Your ages suggests
    /// (`AgeLevers`). Missing for a factor with too little history.
    var bests: [String: Double] = [:]
    /// The change worth the most in the next four weeks; nil when nothing would take years off.
    var lever: AgesPlan.Move?
    /// Pace of aging fitted over up to a year of weekly estimates; nil below eight of them.
    var pace: AgingPace.Result?
    var paceWeeks = 0
    /// Pace of aging as it stood at the end of each of the last 12 weeks, each fitted only from the
    /// estimates that existed by then. Nil for a week with too few estimates.
    var paceHistory: [PaceWeek] = []
    var loaded = false

    /// One of the six inputs Body Age reads, with how much of its seven-day window recorded it.
    struct InputCover: Equatable, Identifiable {
        enum State { case reading, partial, notRead }
        let key: String
        let name: String
        let cover: String
        let state: State
        var id: String { key }
    }
    var inputs: [InputCover] = []
    /// What the latest blood test moves body age by this week, in years (0 without a fresh test).
    var bloodYears: Double = 0
    /// The day of the latest complete blood test, for the freshness line on Trends.
    var bloodTestDate: Date?

    /// Every measure body age can read: the six from the strap, the workout, body and lifestyle ones, and blood.
    static let allInputs = 13
    /// How sure this week's body age is, 0–1: each of the 13 measures' confidence, a missing one counting 0. Nil
    /// before there is a body age.
    var confidence: Double?

    /// Body age is worked out once a week, from the last full week (Monday to Sunday): the end
    /// of that week, and when the next one lands.
    static func weekEnd(_ now: Date) -> Date {
        var cal = Calendar.current
        cal.firstWeekday = 2
        let start = cal.dateInterval(of: .weekOfYear, for: now)?.start ?? cal.startOfDay(for: now)
        return start.addingTimeInterval(-1)
    }
    static func nextUpdate(_ now: Date) -> Date { weekEnd(now).addingTimeInterval(1 + 7 * 86_400) }

    /// The measures this week's body age read, counted from the same list "How this is figured" shows.
    var inputsRead: Int { (inputs + otherInputs).filter { $0.state != .notRead }.count }

    /// The measures past the strap's six, each read or not and why, for "How this is figured". Read from this week's
    /// drivers and inputs, so it says exactly what counted.
    var otherInputs: [InputCover] {
        let i = currentInputs
        func row(_ key: String, _ name: String, read: Bool, _ yes: String, _ no: String) -> InputCover {
            .init(key: key, name: name, cover: read ? yes : no, state: read ? .reading : .notRead)
        }
        var out = [
            row("exercise", String(localized: "Exercise minutes"), read: i?.exerciseMinutesPerWeek != nil,
                String(localized: "from your workouts, last 4 weeks"), String(localized: "no workout recorded in 4 weeks")),
            row("strength", String(localized: "Strength training"), read: i?.strengthMinutesPerWeek != nil,
                String(localized: "from your workouts, last 4 weeks"), String(localized: "no workout recorded in 4 weeks")),
            row("nutrition", String(localized: "Nutrition"), read: i?.foodScore != nil,
                String(localized: "your food score, last 4 weeks"), String(localized: "needs 7 days of logged meals in 4 weeks")),
            row("alcohol", String(localized: "Alcohol"), read: i?.alcoholGramsPerWeek != nil,
                String(localized: "from logged drinks, or your usual"), String(localized: "no drink logged, no usual given")),
            row("smoking", String(localized: "Smoking"), read: i?.smoking != nil,
                String(localized: "from your answer"), String(localized: "not answered yet")),
            row("body", String(localized: "Waist or body fat"), read: i?.waistToHeight != nil || i?.bodyFatPercent != nil,
                String(localized: "from your measurements"), String(localized: "switched off, or no recent weigh-ins")),
        ]
        let blood: InputCover
        if abs(bloodYears) >= 0.05, let tested = bloodTestDate {
            let months = Calendar.current.dateComponents([.month], from: tested, to: Date()).month ?? 0
            blood = .init(key: "blood", name: String(localized: "Blood test"),
                          cover: months < 1 ? String(localized: "this month") : String(localized: "\(months) months old"),
                          state: months < 3 ? .reading : .partial)
        } else if bloodTestDate != nil {
            blood = .init(key: "blood", name: String(localized: "Blood test"), cover: String(localized: "over a year old, not counted"), state: .notRead)
        } else {
            blood = .init(key: "blood", name: String(localized: "Blood test"), cover: String(localized: "needs all nine markers from one test"), state: .notRead)
        }
        out.append(blood)
        return out
    }

    /// A factor's input in the unit its driver screen prints.
    static func value(of key: String, in inputs: VitalityEngine.Inputs) -> Double? {
        switch key {
        case "rhr": inputs.restingHR
        case "vo2max": inputs.vo2max
        case "consistency": inputs.sleepConsistency.map { $0 * 100 }
        case "steps": inputs.steps.map { $0 / 1000 }
        case "hrv": inputs.rmssd
        case "waist": inputs.waistToHeight
        case "bodyfat": inputs.bodyFatPercent
        case "sleep": inputs.sleepHours
        case "exercise": inputs.exerciseMinutesPerWeek
        case "strength": inputs.strengthMinutesPerWeek
        case "alcohol": inputs.alcoholGramsPerWeek
        case "nutrition": inputs.foodScore
        default: nil
        }
    }

    /// The wearer's best 4-week average per factor, from up to a year of weekly inputs, oldest first. Workouts,
    /// drinks and food read only the last 26 weeks, which is how far back the load fetches them. A figure given
    /// in the profile or in setup is not something they reached: it never counts.
    static func bests(_ year: [VitalityEngine.Inputs?], keys: [String], waistMeasured: Bool) -> [String: Double] {
        var out: [String: Double] = [:]
        for key in keys where key != "waist" || waistMeasured {
            let better: AgeLevers.Better = switch key {
            case "rhr", "waist", "bodyfat", "alcohol": .lower
            case "sleep": .near(7.5)
            default: .higher
            }
            let logged = ["exercise", "strength", "alcohol", "nutrition"].contains(key)
            let weekly = (logged ? Array(year.suffix(26)) : year).map { week -> Double? in
                guard let week, key != "alcohol" || week.confidence["alcohol"] == 1 else { return nil }
                return value(of: key, in: week)
            }
            out[key] = AgeLevers.best(weekly, better: better, monthly: logged || key == "bodyfat")
        }
        return out
    }

    /// The change worth the most over the next four weeks, among those whose shown figure moves.
    func biggestLever() -> AgesPlan.Move? {
        guard bodyAge != nil, let currentInputs else { return nil }
        return AgesPlan.candidates(AgesData.factors(self), inputs: currentInputs, weeks: 4)
            .first { $0.factor.show($0.from) != $0.factor.show($0.to) }
    }

    /// The design's driver names for the engine's factor keys.
    static func name(for key: String, fallback: String) -> String {
        switch key {
        case "vo2max": "Cardio fitness"
        case "consistency": "Sleep regularity"
        case "rhr": "Resting heart rate"
        case "steps": "Daily movement"
        case "hrv": String(localized: "HRV vs your age")
        case "waist": String(localized: "Waist to height")
        case "bodyfat": String(localized: "Body fat")
        case "exercise": String(localized: "Exercise minutes")
        case "strength": String(localized: "Strength training")
        case "alcohol": String(localized: "Alcohol")
        case "nutrition": String(localized: "Nutrition")
        case "smoking": String(localized: "Smoking")
        default: fallback
        }
    }

    /// The metric sheet that holds a factor's history. Nil for the waist, which lives in Fitness › Body.
    static func metricID(for key: String) -> String? {
        switch key {
        case "rhr": "my-whoop:rhr"
        case "hrv": "my-whoop:hrv"
        case "vo2max": "my-whoop:vo2max_est"
        case "sleep": "my-whoop:sleep_total_min"
        case "consistency": "my-whoop:sleep_consistency"
        case "steps": "my-whoop:steps"
        case "bodyfat": "apple-health:body_fat"
        default: nil
        }
    }

    /// The wearer's smoking answer for body age (`VitalityEngine.Smoking` raw value); empty when unanswered.
    static let smokingKey = "noop.ages.smoking"

    /// The waist-to-height factor in body age: off by default, switched on in Settings > Scores.
    static let bodyShapeKey = "noop.ages.bodyShape"
    static var bodyShapeOn: Bool { UserDefaults.standard.bool(forKey: bodyShapeKey) }

    /// A weekly result may only use an estimate that existed by that week's end. Series from
    /// `exploreSeries` are sorted by day; a single current estimate would leak future VO₂max into
    /// every historical Body Age and driver input.
    static func latestValue(in series: [(day: String, value: Double)],
                            from earliestDay: String, through latestDay: String) -> Double? {
        series.last { $0.day >= earliestDay && $0.day <= latestDay }?.value
    }
}

#if DEBUG
extension NoopAgesRecord {
    static func sample(now: Date) -> NoopAgesRecord {
        var r = NoopAgesRecord()
        r.loaded = true
        r.chronoAge = 34
        r.totalNights = 120
        r.weeklyInputDates = (0..<26).reversed().compactMap { Calendar.current.date(byAdding: .day, value: -7 * $0, to: now) }
        func weeks(_ start: Double, _ end: Double) -> [Double?] {
            (0..<26).map { i in start + (end - start) * Double(i) / 25 + sin(Double(i) * 1.7) * abs(end - start) * 0.15 }
        }
        r.weeklyInputs = ["consistency": weeks(58, 62), "steps": weeks(5.4, 6.0), "sleep": weeks(6.6, 6.9),
                          "hrv": weeks(52, 58), "rhr": weeks(58, 55), "vo2max": weeks(45, 46.5),
                          "exercise": weeks(110, 160), "strength": weeks(15, 40), "alcohol": weeks(200, 150), "nutrition": weeks(55, 68)]
        if bodyShapeOn { r.weeklyInputs["waist"] = weeks(0.55, 0.53) }
        // Years per week through the engine's formulas (VO₂max and HRV against fixed sample norms).
        let perLn = 0.75 / (log(2.0) / 8)
        func years(_ key: String, _ v: Double) -> Double {
            switch key {
            case "rhr": (v - VitalityEngine.restingHRNorm(forAge: 34, sex: "")) / 10 * 0.100 * perLn
            case "consistency": (0.75 - min(max(v / 100, 0), 1)) * 0.450 * perLn
            case "steps": min(max(7 - min(max(v, 0), 11), -4), 4) * 0.064 * perLn
            case "sleep": min(max(abs(v - 7.5) - 0.5, 0), 3) * 0.110 * perLn
            case "vo2max": min(max((39 - v) / 3.5, -4), 4) * 0.130 * perLn
            case "hrv": min(max((48 - v) / 48, -1), 1) * 0.160 * perLn
            case "waist": min(max((v - 0.5) / 0.1, 0), 3) * log(1.24) * perLn
            case "exercise": VitalityEngine.exerciseLnHazard(minutesPerWeek: v) * perLn
            case "strength": VitalityEngine.strengthLnHazard(minutesPerWeek: v) * perLn
            case "alcohol": VitalityEngine.alcoholLnHazard(gramsPerWeek: v) * perLn
            case "nutrition": VitalityEngine.nutritionLnHazard(score: v) * perLn
            default: 0
            }
        }
        for (key, values) in r.weeklyInputs { r.weeklyYears[key] = values.map { $0.map { years(key, $0) } } }
        let names = ["consistency": "Sleep regularity", "steps": "Daily movement", "sleep": "Sleep duration",
                     "hrv": "HRV vs your age", "rhr": "Resting heart rate", "vo2max": "Cardio fitness",
                     "exercise": "Exercise minutes", "strength": "Strength training", "alcohol": "Alcohol",
                     "nutrition": "Nutrition"]
            .merging(bodyShapeOn ? ["waist": "Waist to height"] : [:]) { a, _ in a }
        r.drivers = names.map { key, name in Driver(key: key, name: name, years: (r.weeklyYears[key]?.last ?? 0) ?? 0) }
            .sorted { abs($0.years) > abs($1.years) }
        let total = { (i: Int) in r.weeklyYears.values.reduce(0) { $0 + (($1[i]) ?? 0) } }
        // Every sample week blends in the sample's blood test (31, fresh), as the current week does.
        let wB = VitalityEngine.bloodWeight(age: 34), wW = 1 - wB
        r.history = (16..<26).map { AgeWeek(end: r.weeklyInputDates[$0], age: ((34 + total($0)) * wW + 31 * wB) / (wW + wB)) }
        r.bodyAge = r.history.last?.age
        let year = 365.2425 * 86_400
        let pacePoints: [(date: Date, age: Double)] = (0..<40).reversed().compactMap { back in
            guard let end = Calendar.current.date(byAdding: .day, value: -7 * back, to: now) else { return nil }
            // A wearer aging about 0.8 years per year, with week-to-week noise.
            return (end, 32 - Double(back) * 7 * 86_400 / year * 0.8 + sin(Double(back) * 2.1) * 0.25)
        }
        r.paceWeeks = pacePoints.count
        r.pace = AgingPace.estimate(pacePoints)
        r.paceHistory = (0..<12).reversed().compactMap { back in
            guard let end = Calendar.current.date(byAdding: .day, value: -7 * back, to: now) else { return nil }
            return PaceWeek(end: end, pace: AgingPace.estimate(pacePoints.filter { $0.date <= end }))
        }
        r.factorsAvailable = 6
        r.nightsAvailable = 7
        r.inputs = [
            .init(key: "rhr", name: "Resting heart rate", cover: "7 of 7 nights", state: .reading),
            .init(key: "vo2max", name: "Cardio fitness", cover: "estimated 3 days ago", state: .reading),
            .init(key: "sleep", name: "Sleep duration", cover: "7 of 7 nights", state: .reading),
            .init(key: "consistency", name: "Sleep regularity", cover: "7 of 7 nights", state: .reading),
            .init(key: "hrv", name: "HRV", cover: "6 of 7 nights", state: .partial),
            .init(key: "steps", name: "Daily movement", cover: "7 of 7 days", state: .reading),
        ]
        r.fitnessAge = 29
        r.vo2max = 46.5
        r.currentInputs = VitalityEngine.Inputs(chronoAge: 34, restingHR: 55,
                                                restingHRNorm: VitalityEngine.restingHRNorm(forAge: 34, sex: ""), vo2max: 46.5, expectedVO2max: 39,
                                                sleepHours: 6.9, sleepConsistency: 0.62, rmssd: 58, rmssdNorm: 48,
                                                steps: 6000, nightsObserved: 7,
                                                waistToHeight: bodyShapeOn ? 0.53 : nil,
                                                bodyFatReference: 25,
                                                // The sample's last week, so the current result matches its history.
                                                exerciseMinutesPerWeek: (r.weeklyInputs["exercise"]?.last ?? nil),
                                                strengthMinutesPerWeek: (r.weeklyInputs["strength"]?.last ?? nil),
                                                alcoholGramsPerWeek: (r.weeklyInputs["alcohol"]?.last ?? nil),
                                                // A blood test two months old, three years under the sample's age.
                                                bloodAge: 31, bloodFreshness: VitalityEngine.bloodFreshness(days: 60),
                                                foodScore: (r.weeklyInputs["nutrition"]?.last ?? nil),
                                                smoking: VitalityEngine.Smoking(rawValue: UserDefaults.standard.string(forKey: smokingKey) ?? ""))
        if let s = r.currentInputs?.smoking {
            let c = VitalityEngine.contributions(VitalityEngine.Inputs(chronoAge: 34, smoking: s)).first { $0.key == "smoking" }
            r.drivers.append(Driver(key: "smoking", name: "Smoking", years: c.map(VitalityEngine.ageEffectYears(for:)) ?? 0))
        }
        r.bodyAge = r.currentInputs.flatMap(VitalityEngine.compute)?.bodyAge ?? r.bodyAge
        r.bloodYears = r.currentInputs.flatMap(VitalityEngine.compute)?.bloodYears ?? 0
        r.confidence = 0.82
        // Better months than now, so the sample has levers; the factors left out have no cap.
        r.bests = ["steps": 7.6, "sleep": 7.3, "consistency": 71, "rhr": 53, "hrv": 61]
        r.lever = r.biggestLever()
        if let age = r.bodyAge, !r.history.isEmpty { r.history[r.history.count - 1].age = age }
        return r
    }
}
#endif

/// This week's body-age years per engine factor, for the measure sheet's hero (Body hub step 1, 27 Nov
/// 2026), so a sheet shows the same years as Your ages without running the engine again.
@MainActor @Observable final class NoopAgesYears {
    static let shared = NoopAgesYears()
    private(set) var byKey: [String: Double] = [:]
    /// This week's record, for Svea's plan drafts (`SveaAgesPlan`), which run without the page.
    private(set) var record: NoopAgesRecord?
    func update(_ r: NoopAgesRecord) {
        record = r
        byKey = Dictionary(r.drivers.map { ($0.key, $0.years) }, uniquingKeysWith: { a, _ in a })
    }
}

/// The week's body-age change and the factor that moved it most, saved whenever Your ages loads, for the
/// Sunday notice (`AuraNotices`), which runs without the page.
/// A page that wants Your ages asks here; Trends (kept alive between tabs) watches it and opens its sheet.
@MainActor @Observable final class NoopAgesLink {
    static let shared = NoopAgesLink()
    private(set) var requests = 0
    var pending = false
    func open() { pending = true; requests += 1 }
}

struct AgesWeekRecap: Codable, Equatable {
    let bodyAge: Double
    let change: Double
    let mover: String?
    let end: Date
    static let key = "noop.ages.weekRecap"

    static func save(from r: NoopAgesRecord) {
        guard let age = r.bodyAge, r.history.count >= 2 else { UserDefaults.standard.removeIfPresent(forKey: key); return }
        let now = r.history[r.history.count - 1], before = r.history[r.history.count - 2]
        guard now.end.timeIntervalSince(before.end) < 8 * 86_400 else { UserDefaults.standard.removeIfPresent(forKey: key); return }
        let change = now.age - before.age
        // The factor whose years moved most in the same direction as the change.
        let mover = r.drivers.compactMap { d -> (String, Double)? in
            guard let w = r.weeklyYears[d.key], w.count >= 2, let a = w[w.count - 1], let b = w[w.count - 2] else { return nil }
            return (d.name, a - b)
        }
        .filter { change < 0 ? $0.1 < 0 : $0.1 > 0 }
        .max { abs($0.1) < abs($1.1) }?.0
        let recap = AgesWeekRecap(bodyAge: age, change: change, mover: mover, end: now.end)
        // Compared as values, not bytes: the same recap can encode with its keys in another order.
        guard recap != load() else { return }
        UserDefaults.standard.set(try? JSONEncoder().encode(recap), forKey: key)
        // Monday's body age lands after Today has looked: its card checks again.
        NotificationCenter.default.post(name: changed, object: nil)
    }

    /// Posted when a new recap is saved.
    static let changed = Notification.Name("noop.ages.weekRecapChanged")

    static func load() -> AgesWeekRecap? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(AgesWeekRecap.self, from: $0) }
    }
}

/// Saved with what Trends' hero and markers draw (`NoopTrendsSnapshot`). `loaded` stays out, so a seeded record
/// still counts as not loaded.
extension NoopAgesRecord: Codable {
    enum CodingKeys: String, CodingKey {
        case bodyAge, chronoAge, chronoAgeYears, drivers, history, pace, paceWeeks, confidence, bloodTestDate
    }
}

@MainActor
@Observable
final class NoopAgesStore {
    private(set) var record = NoopAgesRecord() { didSet { revision &+= 1 } }
    /// Counts the record's changes: a hidden tab is redrawn only when this moves (`NoopHeldWhenHidden`).
    @ObservationIgnored private(set) var revision = 0

    /// The record last saved (`NoopTrendsSnapshot`), drawn until the first load replaces it.
    func seed(_ saved: NoopAgesRecord) {
        guard !record.loaded else { return }
        record = saved
        NoopAgeTone.shared.update(bodyAge: saved.bodyAge, chronoAge: saved.exactChronoAge)
    }

    func load(from repo: Repository, profile: ProfileStore, now: Date = Date()) async {
        // The calibration count runs to today: nights after last Sunday count at once.
        let today = now
        // Weekly, not daily: everything below reads the last full week, so the number holds until Monday.
        let now = NoopAgesRecord.weekEnd(now)
        #if DEBUG
        // `--noop-ages-sample`: a full record (34, reading about 31, six factors, 26 weeks) for checking
        // Your ages on a simulator whose data cannot give the engine its three factors.
        // Also kept on through the debug default `noop.debug.agesSample`, so a simulator opened from its home
        // screen shows Your ages full.
        if CommandLine.arguments.contains("--noop-ages-sample") || UserDefaults.standard.bool(forKey: "noop.debug.agesSample") {
            let sample = NoopAgesRecord.sample(now: now)
            if sample != record { record = sample }
            AgesWeekRecap.save(from: record)
            AgesTargets.shared.refresh(from: record)
            NoopAgesYears.shared.update(record)
            return
        }
        #endif
        guard repo.loaded else { return }
        var next = NoopAgesRecord()
        // Waist measurements, oldest first, for the optional waist-to-height factor (Settings > Scores).
        var waists: [(ts: Int, cm: Double)] = []
        var fats: [(ts: Int, percent: Double)] = []
        if let store = await repo.storeHandle() {
            let logged = (try? await store.bodyMeasurements(deviceId: repo.deviceId)) ?? []
            let rows = await NoopFitnessBodyScreen.mergingHealth(logged, store: store)
            waists = rows.filter { $0.kind == .waist && $0.value > 0 }.map { ($0.ts, $0.value) }.sorted { $0.ts < $1.ts }
            fats = rows.filter { $0.kind == .bodyFat && $0.value > 0 }.map { ($0.ts, $0.value) }.sorted { $0.ts < $1.ts }
        }
        let calendar = Calendar.current
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.dateFormat = "yyyy-MM-dd"
        // Fetch enough history for the 26-week driver trend, then select an as-of value for
        // each week. The existing 120-day lookback still bounds how long a prior estimate can
        // be carried forward; no week can borrow a later sample.
        let vo2Series = await repo.exploreSeries(key: "vo2max_est", source: "my-whoop", days: 490)

        // Coverage of the seven days the current result reads, per input. It needs no age, so the
        // first-week screen can show what is still missing before the profile is confirmed.
        if let start = calendar.date(byAdding: .day, value: -6, to: calendar.startOfDay(for: now)) {
            let window = repo.days.filter { $0.day >= Repository.localDayKey(start) && $0.day <= Repository.localDayKey(now) }
            func cover(_ key: String, _ name: String, _ unit: String, _ has: (DailyMetric) -> Bool) -> NoopAgesRecord.InputCover {
                let n = window.filter(has).count
                return n == 0
                    ? .init(key: key, name: name, cover: String(localized: "nothing recorded in 7 \(unit)"), state: .notRead)
                    : .init(key: key, name: name, cover: String(localized: "\(n) of 7 \(unit)"), state: n < 7 ? .partial : .reading)
            }
            // The same 120-day reach the estimate itself is allowed.
            let vo2Age = vo2Series.last.flatMap { parser.date(from: $0.day) }
                .map { calendar.dateComponents([.day], from: $0, to: calendar.startOfDay(for: now)).day ?? 0 }
            let vo2: NoopAgesRecord.InputCover = switch vo2Age {
            case nil: .init(key: "vo2max", name: "Cardio fitness", cover: "no estimate yet", state: .notRead)
            case let d? where d > 120:
                .init(key: "vo2max", name: String(localized: "Cardio fitness"), cover: String(localized: "last estimated \(d) days ago, too old to use"), state: .notRead)
            case 0?: .init(key: "vo2max", name: "Cardio fitness", cover: "estimated today", state: .reading)
            case 1?: .init(key: "vo2max", name: "Cardio fitness", cover: "estimated yesterday", state: .reading)
            case let d?: .init(key: "vo2max", name: String(localized: "Cardio fitness"), cover: String(localized: "estimated \(d) days ago"), state: .reading)
            }
            next.inputs = [
                cover("rhr", String(localized: "Resting heart rate"), String(localized: "nights")) { $0.restingHr != nil },
                vo2,
                cover("sleep", String(localized: "Sleep duration"), String(localized: "nights")) { ($0.totalSleepMin ?? 0) > 0 },
                cover("consistency", String(localized: "Sleep regularity"), String(localized: "nights")) { ($0.totalSleepMin ?? 0) > 0 },
                cover("hrv", "HRV", String(localized: "nights")) { $0.avgHrv != nil },
                cover("steps", String(localized: "Daily movement"), String(localized: "days")) { $0.steps != nil },
            ]
        }

        // An unconfirmed profile's age is an example; an age model over it is not the wearer's.
        let dateOfBirth = profile.dateOfBirth
        let age = ProfileStore.years(from: dateOfBirth, to: now)
        guard UserDefaults.standard.bool(forKey: "noop.energy.profileConfirmed"), age > 0 else {
            next.loaded = true
            if next != record { record = next }
            return
        }
        let sex = profile.sex
        next.chronoAge = age
        next.chronoAgeYears = ProfileStore.exactYears(from: dateOfBirth, to: now)
        let fitnessAgeSeries = await repo.exploreSeries(key: "fitness_age", source: "my-whoop", days: 120)
        // Recorded workouts for the two workout factors, enough for 26 weekly windows of 28 days each.
        let workouts = await repo.workoutRows(days: 220)
        let zoneSet = profile.hrZoneSet
        // Logged drinks over the same reach, and every complete blood test, for the alcohol factor and the
        // blood blend.
        let logFrom = calendar.date(byAdding: .day, value: -220, to: now) ?? now
        let drinks = await repo.logEntries(from: Repository.localDayKey(logFrom), to: Repository.localDayKey(now))
            .filter { $0.item == "alcohol" }
            .compactMap { e -> (day: String, count: Double)? in (e.day, max(0, e.amount ?? 1)) }
        // Each logged day's food score, against today's targets as the Nutrition trends score them.
        let foodTargets = NutritionNow.targets(repo: repo, profile: profile, day: Repository.localDayKey(now),
                                               goals: NutritionGoals.load()).targets
        let foodScores: [(day: String, score: Double)] = await repo.foodDays(from: Repository.localDayKey(logFrom),
                                                                             to: Repository.localDayKey(now))
            .compactMap { day, food in
                FoodQuality.score(foods: food.foods.map(\.food), targets: foodTargets).score.map { (day, Double($0)) }
            }
        let labBook = NoopLabBook()
        await labBook.load(store: await repo.storeHandle(), deviceId: repo.deviceId)
        let bloodTests = NoopBloodAge.history(states: Dictionary(labBook.markers.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a }),
                                              dateOfBirth: dateOfBirth)
        let sessions = await repo.allSleepSessions()

        func asOf(_ series: [(day: String, value: Double)], endingOn end: Date) -> Double? {
            guard let start = calendar.date(byAdding: .day, value: -120, to: end) else { return nil }
            return NoopAgesRecord.latestValue(in: series, from: Repository.localDayKey(start),
                                              through: Repository.localDayKey(end))
        }
        next.vo2max = asOf(vo2Series, endingOn: now)
        next.fitnessAge = asOf(fitnessAgeSeries, endingOn: now)

        /// The newest waist measured by `end` and within the 90 days before it, over height; the profile's
        /// waist when nothing was logged. Nil while the factor is off or there is no height.
        /// A scale's body fat: the mean of the weigh-ins in the 30 days to `end`, and only with at least
        /// three, since one bioimpedance reading can be several points off.
        func bodyFat(endingOn end: Date) -> Double? {
            guard NoopAgesRecord.bodyShapeOn else { return nil }
            let to = Int(end.timeIntervalSince1970), from = to - 30 * 86_400
            let recent = fats.filter { $0.ts <= to && $0.ts >= from }.map(\.percent)
            return recent.count >= 3 ? recent.reduce(0, +) / Double(recent.count) : nil
        }
        func waistToHeight(endingOn end: Date) -> Double? {
            guard NoopAgesRecord.bodyShapeOn, profile.heightCm > 100 else { return nil }
            let to = Int(end.timeIntervalSince1970), from = to - 90 * 86_400
            if let w = waists.last(where: { $0.ts <= to && $0.ts >= from }) { return w.cm / profile.heightCm }
            return waists.isEmpty && profile.waistCm > 0 ? profile.waistCm / profile.heightCm : nil
        }
        /// Exercise and strength minutes a week over the 28 days to `end`, from recorded workouts. Each cardio
        /// workout counts in the zone of its average heart rate, as the Effort screens place a session with
        /// no stream: zones 2–3 count once, 4–5 twice (WHO 2020); zone 1 is not exercise. Nil for both when
        /// no workout was recorded, so not logging workouts never reads as doing none.
        func workoutMinutes(endingOn end: Date) -> (exercise: Double?, strength: Double?) {
            let to = Int(end.timeIntervalSince1970), from = to - 28 * 86_400
            let window = workouts.filter { $0.startTs > from && $0.startTs <= to }
            guard !window.isEmpty else { return (nil, nil) }
            var moderate = 0.0, vigorous = 0.0, strength = 0.0
            for w in window {
                let minutes = (w.durationS ?? Double(w.endTs - w.startTs)) / 60
                guard minutes > 0, minutes < 600 else { continue }
                if CardioModality.of(sport: w.sport) == .strength { strength += minutes; continue }
                guard let avg = w.avgHr, let zone = zoneSet.zones.last(where: { Double(avg) >= $0.lower })?.number else { continue }
                if zone >= 4 { vigorous += minutes } else if zone >= 2 { moderate += minutes }
            }
            return ((moderate + 2 * vigorous) / 4, strength / 4)
        }
        /// Grams of alcohol a week over the 28 days to `end`, a logged drink being 14 g. Nil when no drink
        /// was logged then: no log is not evidence of none, and none adds nothing anyway.
        func alcoholGrams(endingOn end: Date) -> Double? {
            guard let start = calendar.date(byAdding: .day, value: -27, to: calendar.startOfDay(for: end)) else { return nil }
            let first = Repository.localDayKey(start), last = Repository.localDayKey(end)
            let window = drinks.filter { $0.day >= first && $0.day <= last }
            // No drink logged: the drinks a week given in setup, when there is one.
            guard !window.isEmpty else {
                let typical = UserDefaults.standard.object(forKey: AgesSetupAnswers.drinksKey) as? Double
                return typical.map { $0 * 14 }
            }
            return window.reduce(0) { $0 + $1.count } * 14 / 4
        }
        /// The mean food score over the 28 days to `end`, from at least 7 scored days; nil with fewer, so a
        /// few logged meals never stand for a diet.
        func foodScore(endingOn end: Date) -> Double? {
            guard let start = calendar.date(byAdding: .day, value: -27, to: calendar.startOfDay(for: end)) else { return nil }
            let first = Repository.localDayKey(start), last = Repository.localDayKey(end)
            let window = foodScores.filter { $0.day >= first && $0.day <= last }.map(\.score)
            return window.count >= 7 ? window.reduce(0, +) / Double(window.count) : nil
        }
        /// How sure each measure is that week, 0–1 : a daily measure by the days it was read, full at 5 of 7; VO₂
        /// max by how old the estimate is; body fat by weigh-ins; workouts and food by how much was logged; a
        /// drink default given in setup at half. Smoking, an answer, counts in full.
        func confidence(days: [DailyMetric], endingOn end: Date) -> [String: Double] {
            func share(_ n: Int, of full: Double) -> Double { min(Double(n) / full, 1) }
            var c: [String: Double] = [
                "rhr": share(days.filter { $0.restingHr != nil }.count, of: 5),
                "hrv": share(days.filter { $0.avgHrv != nil }.count, of: 5),
                "sleep": share(days.filter { ($0.totalSleepMin ?? 0) > 0 }.count, of: 5),
                "consistency": share(days.filter { ($0.totalSleepMin ?? 0) > 0 }.count, of: 5),
                "steps": share(days.filter { $0.steps != nil }.count, of: 5),
            ]
            let endKey = Repository.localDayKey(end)
            if let last = vo2Series.last(where: { $0.day <= endKey }), let date = parser.date(from: last.day) {
                let age = end.timeIntervalSince(date) / 86_400
                c["vo2max"] = age <= 30 ? 1 : max(0, 1 - (age - 30) / 90)
            }
            let to = Int(end.timeIntervalSince1970)
            c["bodyfat"] = share(fats.filter { $0.ts <= to && $0.ts >= to - 30 * 86_400 }.count, of: 5)
            let sessions = workouts.filter { $0.startTs > to - 28 * 86_400 && $0.startTs <= to }.count
            c["exercise"] = share(sessions, of: 4)
            c["strength"] = share(sessions, of: 4)
            if let start = calendar.date(byAdding: .day, value: -27, to: calendar.startOfDay(for: end)) {
                let first = Repository.localDayKey(start)
                c["nutrition"] = share(foodScores.filter { $0.day >= first && $0.day <= endKey }.count, of: 14)
                c["alcohol"] = drinks.contains { $0.day >= first && $0.day <= endKey } ? 1 : 0.5
            }
            return c
        }
        func inputs(endingOn end: Date) -> VitalityEngine.Inputs? {
            guard let start = calendar.date(byAdding: .day, value: -6, to: calendar.startOfDay(for: end)) else { return nil }
            let ageAtEnd = ProfileStore.years(from: dateOfBirth, to: end)
            guard ageAtEnd > 0 else { return nil }
            // Day keys sort as text, so the window is two string comparisons: the same days as
            // parsing every key at local midnight, without a parse per day per window (that cost a
            // quarter of a second on the main thread opening Trends, profiled 25 Oct 2026).
            let firstKey = Repository.localDayKey(start), lastKey = Repository.localDayKey(end)
            let days = repo.days.filter { $0.day >= firstKey && $0.day <= lastKey && parser.date(from: $0.day) != nil }
            let from = Int(start.timeIntervalSince1970), to = Int(end.timeIntervalSince1970)
            let windowSessions = sessions.filter { $0.endTs >= from && $0.endTs <= to }
                .map { (start: $0.effectiveStartTs, end: $0.endTs) }
            // Exact age, so body age climbs with the days instead of jumping a year at each birthday.
            var built = IntelligenceEngine.vitalityInputs(
                days: days, age: ProfileStore.exactYears(from: dateOfBirth, to: end), sex: sex,
                vo2max: asOf(vo2Series, endingOn: end), sleepSessions: windowSessions)
            built.waistToHeight = waistToHeight(endingOn: end)
            (built.exerciseMinutesPerWeek, built.strengthMinutesPerWeek) = workoutMinutes(endingOn: end)
            built.alcoholGramsPerWeek = alcoholGrams(endingOn: end)
            built.foodScore = foodScore(endingOn: end)
            built.smoking = VitalityEngine.Smoking(rawValue: UserDefaults.standard.string(forKey: NoopAgesRecord.smokingKey) ?? "")
            built.confidence = confidence(days: days, endingOn: end)
            // The latest complete blood test by then, weighed by how old it is at that week's end.
            if let test = bloodTests.last(where: { $0.date <= end }) {
                built.bloodAge = test.years
                built.bloodFreshness = VitalityEngine.bloodFreshness(days: end.timeIntervalSince(test.date) / 86_400)
            }
            if built.waistToHeight == nil, let bf = bodyFat(endingOn: end) {
                built.bodyFatPercent = bf
                built.bodyFatReference = VitalityEngine.bodyFatReference(sex: sex)
            }
            return built
        }
        func result(endingOn end: Date) -> VitalityEngine.Result? {
            inputs(endingOn: end).flatMap(VitalityEngine.compute)
        }

        let currentInputs = inputs(endingOn: now)
        next.factorsAvailable = currentInputs.map { VitalityEngine.contributions($0).count } ?? 0
        next.nightsAvailable = currentInputs?.nightsObserved ?? 0
        next.totalNights = Set(repo.days.filter { ($0.totalSleepMin ?? 0) > 0 && $0.day <= Repository.localDayKey(today) }
            .map(\.day)).count
        if next.calibrating {
            next.provisionalAge = currentInputs.flatMap(VitalityEngine.compute)?.bodyAge
        } else if let now7 = currentInputs.flatMap(VitalityEngine.compute) {
            next.bodyAge = now7.bodyAge
            next.bloodYears = now7.bloodYears
            next.bloodTestDate = bloodTests.last?.date
            // The 13 measures, each its confidence or 0 when not read; blood by how fresh its test is.
            if let inputs = currentInputs {
                let read = Set(VitalityEngine.contributions(inputs).map(\.key))
                let keys = ["rhr", "vo2max", "sleep", "consistency", "hrv", "steps", "exercise", "strength",
                            "nutrition", "alcohol", "smoking"]
                var total = keys.reduce(0.0) { $0 + (read.contains($1) ? (inputs.confidence[$1] ?? 1) : 0) }
                total += read.contains("waist") || read.contains("bodyfat")
                    ? (inputs.confidence["bodyfat"].flatMap { read.contains("bodyfat") ? $0 : nil } ?? 1) : 0
                total += abs(now7.bloodYears) >= 0.05 ? (inputs.bloodFreshness ?? 0) : 0
                next.confidence = total / 13
            }
            next.currentInputs = currentInputs
            next.band = now7.bandYears
            next.drivers = now7.contributions
                .map { NoopAgesRecord.Driver(key: $0.key, name: NoopAgesRecord.name(for: $0.key, fallback: $0.label),
                                             years: VitalityEngine.ageEffectYears(for: $0)) }
                .sorted { abs($0.years) > abs($1.years) }
        }
        next.history = (0..<10).reversed().compactMap { weeksBack in
            guard let end = calendar.date(byAdding: .day, value: -7 * weeksBack, to: now),
                  let r = result(endingOn: end) else { return nil }
            return NoopAgesRecord.AgeWeek(end: end, age: r.bodyAge)
        }
        let year = (0..<52).reversed().compactMap { calendar.date(byAdding: .day, value: -7 * $0, to: now) }
            .map { (end: $0, inputs: inputs(endingOn: $0)) }
        next.weeklyInputDates = year.suffix(26).map(\.end)
        let weeks = year.suffix(26).map(\.inputs)
        let weekContributions = weeks.map { $0.map(VitalityEngine.contributions) }
        for key in next.drivers.map(\.key) {
            next.weeklyInputs[key] = weeks.map { $0.flatMap { NoopAgesRecord.value(of: key, in: $0) } }
            next.weeklyYears[key] = weekContributions.map { week in
                week?.first { $0.key == key }.map(VitalityEngine.ageEffectYears(for:))
            }
        }
        next.bests = NoopAgesRecord.bests(year.map(\.inputs), keys: next.drivers.map(\.key), waistMeasured: !waists.isEmpty)
        next.lever = next.biggestLever()
        // Pace of aging: a year of weekly estimates. The model reads exact age (`inputs`), so a birthday
        // inside the year doesn't read as a one-year jump.
        let pacePoints: [(date: Date, age: Double)] = year.compactMap { week in
            week.inputs.flatMap(VitalityEngine.compute).map { (week.end, $0.bodyAge) }
        }
        next.paceWeeks = pacePoints.count
        next.pace = AgingPace.estimate(pacePoints)
        next.paceHistory = (0..<12).reversed().compactMap { weeksBack in
            guard let end = calendar.date(byAdding: .day, value: -7 * weeksBack, to: now) else { return nil }
            return NoopAgesRecord.PaceWeek(end: end, pace: AgingPace.estimate(pacePoints.filter { $0.date <= end }))
        }
        if next.bodyAge != nil {
            // For Turning Back (`TrophyHistory`): each week's body age less the wearer's age then, newer weeks only.
            TrophyHistoryLog.record { h in
                for w in next.history where w.end > h.ageGap.last?.date ?? .distantPast {
                    let gap = w.age - ProfileStore.exactYears(from: dateOfBirth, to: w.end)
                    TrophyHistory.daily(&h.ageGap, (gap * 100).rounded() / 100, at: w.end, calendar: calendar)
                }
            }
        }
        next.loaded = true
        if next != record { record = next }
        NoopAgeTone.shared.update(bodyAge: next.bodyAge, chronoAge: next.exactChronoAge)
        AgesWeekRecap.save(from: next)
        AgesTargets.shared.refresh(from: next)
        NoopAgesYears.shared.update(next)
    }
}
#endif
