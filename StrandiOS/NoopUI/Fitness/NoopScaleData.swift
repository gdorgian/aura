#if os(iOS)
import Foundation
import ScaleProtocol
import WhoopStore

/// What a scale weigh-in adds to the metric series Trends reads. The series are derived: the raw readings
/// live in the weight row's note, so switching formula rewrites them without losing anything.
enum NoopScaleData {
    static let source = "smart-scale"
    /// The series a first weigh-in pins to Trends, when that weigh-in has them. The rest stay in See all.
    static let pinnedKeys = ["scale_weight", "scale_body_fat", "scale_muscle", "scale_visceral", "scale_water_pct", "scale_metabolism"]
    static let autoPinnedKey = "noop.scale.autoPinned"

    /// Adds markers that have just got their first reading, each one only ever once, so a marker the
    /// owner unpins stays unpinned. Called from the view that owns the weigh-in, on the main actor.
    @MainActor
    static func pinNewMarkers(_ points: [MetricPoint], defaults: UserDefaults = .standard) {
        let done = (defaults.string(forKey: autoPinnedKey) ?? "").split(separator: ",").map(String.init)
        let keys = Set(points.map(\.key))
        let fresh = pinnedKeys.filter { keys.contains($0) }.map { source + ":" + $0 }.filter { !done.contains($0) }
        guard !fresh.isEmpty else { return }
        // The scale's weight and body fat pin as the one Weight and Body fat.
        let pins = fresh.map { NoopBodySeries.canonical[$0] ?? $0 }
        let raw = defaults.string(forKey: NoopMarkers.storageKey) ?? ""
        // "none" is how an emptied list is stored; decode reads it back as one unknown id.
        let pinned = NoopMarkers.decode(raw).filter { NoopMarkers.descriptor($0) != nil }
        defaults.set(NoopMarkers.encode(pinned + pins.filter { !pinned.contains($0) }), forKey: NoopMarkers.storageKey)
        defaults.set((done + fresh).joined(separator: ","), forKey: autoPinnedKey)
    }

    struct Person {
        let age: Int
        let male: Bool
        let heightCm: Double
    }

    // MARK: The body scan

    static let scanKey = "noop.scale.scan"

    /// The scan the wearer set their scale against, or nil. It is applied where a reading is shown; rows and notes
    /// keep what the scale measured.
    static var scan: ScanCalibration? {
        get {
            UserDefaults.standard.data(forKey: scanKey).flatMap { try? JSONDecoder().decode(ScanCalibration.self, from: $0) }
        }
        set {
            if let newValue, let data = try? JSONEncoder().encode(newValue) {
                UserDefaults.standard.set(data, forKey: scanKey)
            } else {
                UserDefaults.standard.removeObject(forKey: scanKey)
            }
        }
    }

    /// Only the S400 has more than one formula. The published equations changed on 25 Dec 2026, so their scans have a
    /// key of their own since then: one made with the earlier equations no longer counts, from a backup neither.
    static func scanKey(scale: String, formula: String?) -> String {
        guard scale == NoopScaleSettings.s400 else { return ScanCalibration.key(scale: scale, formula: nil) }
        // Without the fit every number comes from the published equations, whatever was chosen.
        let published = formula == NoopScaleSettings.published || !S400XiaomiFit.isInstalled
        return ScanCalibration.key(scale: scale, formula: published ? "published-2" : NoopScaleSettings.xiaomi)
    }

    private static func note(of row: BodyMeasurementRow) -> [String: Any]? {
        guard row.kind == .weight, let note = row.note else { return nil }
        return try? JSONSerialization.jsonObject(with: Data(note.utf8)) as? [String: Any]
    }

    /// Body rows with the scan applied to the body fat a scale measured. Typed and imported values are left alone.
    static func calibrated(_ rows: [BodyMeasurementRow], scan: ScanCalibration? = NoopScaleData.scan) -> [BodyMeasurementRow] {
        guard let scan else { return rows }
        var keys: [Int: String] = [:]
        for row in rows {
            guard let fields = note(of: row), let source = fields["source"] as? String else { continue }
            keys[row.ts] = scanKey(scale: source, formula: fields["formula"] as? String)
        }
        return rows.map { row in
            guard row.kind == .bodyFat, row.id == "body-bodyFat-\(row.ts)", let key = keys[row.ts] else { return row }
            var out = row
            out.value = scan.fat(row.value, key: key)
            return out
        }
    }

    /// What `scale` itself read as body fat on `day`, by formula, from that day's newest weigh-in on it.
    static func scaleFat(on day: String, scale: String, rows: [BodyMeasurementRow], person: Person) -> [String: Double] {
        let weighIns = rows.filter {
            Repository.localDayKey(Date(timeIntervalSince1970: TimeInterval($0.ts))) == day && note(of: $0)?["source"] as? String == scale
        }
        for row in weighIns.sorted(by: { $0.ts > $1.ts }) {
            var out: [String: Double] = [:]
            if let reading = reading(fromWeightRow: row) {
                for formula in [NoopScaleSettings.xiaomi, NoopScaleSettings.published] {
                    out[scanKey(scale: scale, formula: formula)] =
                        measured(reading, person: person, formula: formula)?.bodyFatPercent
                }
            } else if let fat = note(of: row)?["bodyFat"] as? Double {
                out[scanKey(scale: scale, formula: nil)] = fat
            }
            if !out.isEmpty { return out }
        }
        return [:]
    }

    static func composition(_ reading: XiaomiS400Session.Reading, person: Person, formula: String) -> S400Composition? {
        guard let c = measured(reading, person: person, formula: formula) else { return nil }
        return scan?.apply(to: c, weightKg: reading.weightKg,
                           key: scanKey(scale: NoopScaleSettings.s400, formula: formula)) ?? c
    }

    static func composition(_ m: ScaleMeasurement, scale: String) -> S400Composition? {
        guard let c = measured(m) else { return nil }
        return scan?.apply(to: c, weightKg: m.weightKg, key: scanKey(scale: scale, formula: nil)) ?? c
    }

    // MARK: What the scale measured

    static func measured(_ reading: XiaomiS400Session.Reading, person: Person, formula: String) -> S400Composition? {
        guard let low = reading.lowOhm else { return nil }
        let inputs = S400Inputs(age: person.age, male: person.male, heightCm: person.heightCm,
                                weightKg: reading.weightKg, lowOhm: low, highOhm: reading.highOhm)
        if formula == NoopScaleSettings.published { return S400PublishedFormulas.compute(inputs) }
        return S400XiaomiFit.compute(inputs) ?? S400PublishedFormulas.compute(inputs)
    }

    /// A driver's own values. What it calls muscle varies by maker, so it never counts as skeletal muscle.
    static func measured(_ m: ScaleMeasurement) -> S400Composition? {
        guard m.bodyFatPercent != nil else { return nil }
        var c = S400Composition.empty
        c.bodyFatPercent = m.bodyFatPercent
        c.fatMassKg = m.bodyFatPercent.map { m.weightKg * $0 / 100 }
        c.fatFreeMassKg = m.fatFreeMassKg ?? m.bodyFatPercent.map { m.weightKg * (1 - $0 / 100) }
        c.waterPercent = m.waterPercent
        c.waterKg = m.waterPercent.map { m.weightKg * $0 / 100 }
        c.softLeanMassKg = m.musclePercent.map { m.weightKg * $0 / 100 }
        c.boneKg = m.boneKg
        c.visceralFatLevel = m.visceralFat
        c.basalMetabolismKcal = m.basalMetabolismKcal
        return c
    }

    static func noteFields(_ m: ScaleMeasurement) -> [String: Any] {
        var fields: [String: Any] = [:]
        if let v = m.resistanceOhm { fields["lowOhm"] = v }
        if let v = m.heartRate { fields["heartRate"] = v }
        if let v = m.bodyFatPercent { fields["bodyFat"] = v }
        if let v = m.waterPercent { fields["water"] = v }
        if let v = m.musclePercent { fields["muscle"] = v }
        if let v = m.boneKg { fields["bone"] = v }
        if let v = m.basalMetabolismKcal { fields["metabolism"] = v }
        if let v = m.fatFreeMassKg { fields["fatFree"] = v }
        if let v = m.visceralFat { fields["visceral"] = v }
        return fields
    }

    private static func measurement(weightKg: Double, fields: [String: Any]) -> ScaleMeasurement {
        var m = ScaleMeasurement(weightKg: weightKg)
        m.resistanceOhm = fields["lowOhm"] as? Double
        m.heartRate = fields["heartRate"] as? Int
        m.bodyFatPercent = fields["bodyFat"] as? Double
        m.waterPercent = fields["water"] as? Double
        m.musclePercent = fields["muscle"] as? Double
        m.boneKg = fields["bone"] as? Double
        m.basalMetabolismKcal = fields["metabolism"] as? Double
        m.fatFreeMassKg = fields["fatFree"] as? Double
        m.visceralFat = fields["visceral"] as? Double
        return m
    }

    static func points(day: String, reading: XiaomiS400Session.Reading, person: Person, formula: String) -> [MetricPoint] {
        points(day: day, weightKg: reading.weightKg, heartRate: reading.heartRate, person: person,
               composition: composition(reading, person: person, formula: formula))
    }

    static func points(day: String, measurement m: ScaleMeasurement, scale: String, person: Person) -> [MetricPoint] {
        points(day: day, weightKg: m.weightKg, heartRate: m.heartRate, person: person,
               composition: composition(m, scale: scale))
    }

    private static func points(day: String, weightKg: Double, heartRate: Int?, person: Person, composition: S400Composition?) -> [MetricPoint] {
        var out = [MetricPoint(day: day, key: "scale_weight", value: weightKg)]
        func add(_ key: String, _ value: Double?) {
            if let value { out.append(MetricPoint(day: day, key: key, value: value)) }
        }
        if person.heightCm > 0 { add("scale_bmi", weightKg / pow(person.heightCm / 100, 2)) }
        add("scale_heart_rate", heartRate.map(Double.init))
        guard let c = composition else { return out }
        add("scale_body_fat", c.bodyFatPercent)
        add("scale_fat_mass", c.fatMassKg)
        add("scale_fat_free", c.fatFreeMassKg)
        add("scale_water", c.waterKg)
        add("scale_water_pct", c.waterPercent)
        add("scale_skeletal", c.skeletalMuscleKg)
        add("scale_muscle", c.softLeanMassKg)
        add("scale_protein", c.proteinKg)
        add("scale_protein_pct", c.proteinPercent)
        add("scale_bone", c.boneKg)
        add("scale_visceral", c.visceralFatLevel)
        add("scale_metabolism", c.basalMetabolismKcal)
        add("scale_body_age", c.bodyAge)
        add("scale_score", c.score)
        add("scale_waist_hip", c.waistHipRatio)
        add("scale_standard_weight", c.standardWeightKg)
        return out
    }

    /// The raw readings a weight row carries, when a scale wrote it.
    static func reading(fromWeightRow row: BodyMeasurementRow) -> XiaomiS400Session.Reading? {
        guard row.kind == .weight, let note = row.note,
              let fields = try? JSONSerialization.jsonObject(with: Data(note.utf8)) as? [String: Any],
              let source = fields["source"] as? String, source == NoopScaleSettings.s400 else { return nil }
        return .init(weightKg: row.value, lowOhm: fields["lowOhm"] as? Double, highOhm: fields["highOhm"] as? Double,
                     heartRate: fields["heartRate"] as? Int)
    }

    /// The scale and the body composition behind a stored weigh-in, for Apple Health. Nil for a typed one.
    /// The composition uses the formula the weigh-in was made with, as Trends does.
    static func healthReading(_ row: BodyMeasurementRow, person: Person)
        -> (scale: NoopProfileWeight.HealthSample.Scale?, composition: S400Composition?)? {
        guard row.kind == .weight, let note = row.note,
              let fields = try? JSONSerialization.jsonObject(with: Data(note.utf8)) as? [String: Any],
              let source = fields["source"] as? String else { return nil }
        let composition: S400Composition?
        if let reading = reading(fromWeightRow: row) {
            composition = person.heightCm > 50 && person.age > 0
                ? Self.composition(reading, person: person, formula: fields["formula"] as? String ?? NoopScaleSettings.xiaomi)
                : nil
        } else {
            composition = Self.composition(measurement(weightKg: row.value, fields: fields), scale: source)
        }
        var scale: NoopProfileWeight.HealthSample.Scale?
        if let entry = ScaleCatalog.entry(id: source) {
            scale = .init(manufacturer: entry.brand, model: entry.model)
        } else if source == NoopScaleSettings.s400 {
            scale = .init(manufacturer: "Xiaomi", model: "S400")
        }
        return (scale: scale, composition: composition)
    }

    /// Writes the series again from every stored weigh-in, oldest first: the newest of a day wins. False when the
    /// record could not be read or written.
    @discardableResult
    static func rebuild(store: WhoopStore, deviceId: String, person: Person, formula: String) async -> Bool {
        guard let rows = try? await store.bodyMeasurements(deviceId: deviceId) else { return false }
        let points = rows.sorted { $0.ts < $1.ts }.flatMap { row -> [MetricPoint] in
            let day = Repository.localDayKey(Date(timeIntervalSince1970: TimeInterval(row.ts)))
            if let reading = reading(fromWeightRow: row) {
                return Self.points(day: day, reading: reading, person: person, formula: formula)
            }
            guard row.kind == .weight, let note = row.note,
                  let fields = try? JSONSerialization.jsonObject(with: Data(note.utf8)) as? [String: Any],
                  let source = fields["source"] as? String else { return [] }
            return Self.points(day: day, measurement: measurement(weightKg: row.value, fields: fields), scale: source, person: person)
        }
        return (try? await store.upsertMetricSeries(points, deviceId: source)) != nil
    }

    /// The series worked out again after the formula or the scan changed, and shown at once.
    @MainActor
    static func recalculate(repo: Repository, person: Person, formula: String) async {
        guard let store = await repo.storeHandle() else { return }
        await rebuild(store: store, deviceId: repo.deviceId, person: person, formula: formula)
        repo.noteBodyChanged()
        await repo.refresh()
    }

    // MARK: The published equations of 25 Dec 2026

    static let publishedRebuiltKey = "noop.scale.publishedRebuiltAt"

    /// Values stored with the earlier published equations are worked out again once, and again after a backup came
    /// in, which can be from before the change. Nobody else has any.
    static func owesPublishedRebuild(formula: String?, scale: String?, rebuiltAt: Double, restoredAt: Double) -> Bool {
        formula == NoopScaleSettings.published && (scale ?? NoopScaleSettings.s400) == NoopScaleSettings.s400
            && (rebuiltAt == 0 || restoredAt >= rebuiltAt)
    }

    /// The body-fat rows stored beside weigh-ins made with the published equations whose value is no longer what those
    /// equations give, with the value they give now. A row the equations have no answer for is left out.
    static func publishedFatChanges(_ rows: [BodyMeasurementRow], person: Person) -> [BodyMeasurementRow] {
        let fatRows = Dictionary(rows.filter { $0.kind == .bodyFat }.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return rows.compactMap { weighIn in
            guard let reading = reading(fromWeightRow: weighIn),
                  note(of: weighIn)?["formula"] as? String == NoopScaleSettings.published,
                  var row = fatRows["body-bodyFat-\(weighIn.ts)"],
                  let fat = measured(reading, person: person, formula: NoopScaleSettings.published)?.bodyFatPercent,
                  fat != row.value else { return nil }
            row.value = fat
            return row
        }
    }

    /// True when it rewrote the values. Weigh-ins and their raw readings are only read. Marked done only once
    /// everything is stored, with the time it began, so a backup that lands meanwhile makes it run again.
    static func rebuildPublishedIfOwed(store: WhoopStore, deviceId: String, person: Person,
                                       defaults: UserDefaults = .standard) async -> Bool {
        let began = Date().timeIntervalSince1970
        guard person.heightCm > 50, person.age > 0,
              owesPublishedRebuild(formula: defaults.string(forKey: NoopScaleSettings.formulaKey),
                                   scale: defaults.string(forKey: NoopScaleSettings.modelKey),
                                   rebuiltAt: defaults.double(forKey: publishedRebuiltKey),
                                   restoredAt: defaults.double(forKey: "backup.lastRestoreAt")),
              let rows = try? await store.bodyMeasurements(deviceId: deviceId),
              rows.contains(where: { reading(fromWeightRow: $0)?.lowOhm != nil }),
              (try? await store.upsertBodyMeasurements(publishedFatChanges(rows, person: person))) != nil,
              await rebuild(store: store, deviceId: deviceId, person: person, formula: NoopScaleSettings.published)
        else { return false }
        defaults.set(began, forKey: publishedRebuiltKey)
        return true
    }

    /// Once a launch, when Aura has settled. A store file a restore has just replaced is left for the next launch.
    @MainActor
    static func rebuildPublishedWhenQuiet(repo: Repository, profile: ProfileStore) async {
        try? await Task.sleep(for: .seconds(20))
        guard !Task.isCancelled, !LiveStoreReplacement.happened,
              UserDefaults.standard.string(forKey: NoopScaleSettings.formulaKey) == NoopScaleSettings.published,
              let store = await repo.storeHandle() else { return }
        let person = Person(age: profile.age, male: profile.sex.lowercased().hasPrefix("m"), heightCm: profile.heightCm)
        if await rebuildPublishedIfOwed(store: store, deviceId: repo.deviceId, person: person) {
            repo.noteBodyChanged()
            await repo.refresh()
        }
    }
}
#endif
