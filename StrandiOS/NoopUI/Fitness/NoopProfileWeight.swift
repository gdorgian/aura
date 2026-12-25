import Foundation
import WhoopStore

/// The profile weight follows the newest weigh-in from any source: Apple
/// Health, a scale, one typed on Body or in the log, Hevy. Every screen that works from body weight (calories,
/// protein, the diet plan, water) reads the profile, so it reads the real weight once there is one.
@MainActor
enum NoopProfileWeight {
    static func sync(repo: Repository, profile: ProfileStore) async {
        guard let store = await repo.storeHandle() else { return }
        let logged = (try? await store.bodyMeasurements(deviceId: repo.deviceId)) ?? []
        let rows = await NoopFitnessBodyScreen.mergingHealth(logged, store: store)
        guard let reading = newest(rows) else { return }
        profile.adoptWeight(kg: reading.value)
    }

    /// Days of weigh-ins `writeToHealth` keeps in step with Apple Health. Older days are left as they are.
    nonisolated static let healthWindowDays = 7

    /// Writes the weigh-ins made in Aura in the last `healthWindowDays` days to Apple Health, each at its own
    /// time. Runs when a weigh-in is saved and when the app opens.
    static func writeToHealth(repo: Repository, health: HealthKitBridge, profile: ProfileStore) async {
        guard let store = await repo.storeHandle() else { return }
        let since = Calendar.current.startOfDay(for: Date().addingTimeInterval(-Double(healthWindowDays - 1) * 86_400))
        let logged = (try? await store.bodyMeasurements(deviceId: repo.deviceId)) ?? []
        let person = NoopScaleData.Person(age: profile.age, male: profile.sex.lowercased().hasPrefix("m"),
                                          heightCm: profile.heightCm)
        try? await health.writeWeighIns(healthSamples(logged, since: since, person: person), since: since)
    }

    /// One value a weigh-in puts in Apple Health, the way a scale's own app writes it.
    struct HealthSample: Equatable {
        enum Kind: String, CaseIterable { case weight = "bodyMass", bodyFat = "bodyFatPercentage",
                                                leanMass = "leanBodyMass", bmi = "bodyMassIndex" }
        struct Scale: Equatable { let manufacturer: String; let model: String }
        let kind: Kind
        let rowId: String
        let ts: Int
        /// kg for weight and lean mass, percent (0–100) for body fat, kg/m² for BMI.
        let value: Double
        /// The scale that measured it, shown as the sample's device; nil when typed or unknown.
        let scale: Scale?
        /// Typed by hand. Health marks such samples as entered by you.
        let userEntered: Bool
    }

    /// Every weigh-in made in Aura from `since` on gives its weight and, with a profile height, its BMI. A
    /// scale weigh-in adds body fat and lean (fat-free) mass, worked out as Trends works them out, and names
    /// the scale. Body fat typed on Body goes too. Water, muscle, bone, visceral fat and BMR have no Health type.
    static func healthSamples(_ rows: [BodyMeasurementRow], since: Date, person: NoopScaleData.Person) -> [HealthSample] {
        var out: [HealthSample] = []
        // A scale's body fat goes with its weigh-in; its own row, stored beside it, is the same reading.
        var scaleFat = Set<Int>()
        for row in healthWeighIns(rows, since: since) {
            let reading = NoopScaleData.healthReading(row, person: person)
            let scale = reading?.scale
            out.append(.init(kind: .weight, rowId: row.id, ts: row.ts, value: row.value, scale: scale,
                             userEntered: reading == nil))
            if person.heightCm > 50 {
                let bmi = row.value / pow(person.heightCm / 100, 2)
                out.append(.init(kind: .bmi, rowId: row.id, ts: row.ts, value: (bmi * 10).rounded() / 10,
                                 scale: scale, userEntered: false))
            }
            guard let c = reading?.composition else { continue }
            if let fat = c.bodyFatPercent, (2...75).contains(fat) {
                scaleFat.insert(row.ts)
                out.append(.init(kind: .bodyFat, rowId: row.id, ts: row.ts, value: (fat * 10).rounded() / 10,
                                 scale: scale, userEntered: false))
            }
            if let lean = c.fatFreeMassKg, lean > 10, lean < row.value {
                out.append(.init(kind: .leanMass, rowId: row.id, ts: row.ts, value: (lean * 10).rounded() / 10,
                                 scale: scale, userEntered: false))
            }
        }
        let start = Int(since.timeIntervalSince1970)
        for row in rows where row.kind == .bodyFat && !scaleFat.contains(row.ts) && !isFromOutside(row) && row.ts >= start && (2...75).contains(row.value) {
            out.append(.init(kind: .bodyFat, rowId: row.id, ts: row.ts, value: row.value, scale: nil, userEntered: true))
        }
        return out
    }

    /// The realistic weight readings made in Aura from `since` on. Readings from Health or Hevy are left out.
    nonisolated static func healthWeighIns(_ rows: [BodyMeasurementRow], since: Date) -> [BodyMeasurementRow] {
        rows.filter { $0.kind == .weight && $0.value > 10 && $0.value < 400 && !isFromOutside($0)
                      && $0.ts >= Int(since.timeIntervalSince1970) }
    }

    /// The most recent realistic weigh-in.
    nonisolated static func newest(_ rows: [BodyMeasurementRow]) -> BodyMeasurementRow? {
        rows.filter { $0.kind == .weight && $0.value > 10 && $0.value < 400 }.max { $0.ts < $1.ts }
    }

    /// A reading Apple Health or Hevy brought in. It already lives in Health, or Hevy owns it, so it is not
    /// written to Health.
    nonisolated static func isFromOutside(_ row: BodyMeasurementRow) -> Bool {
        row.id.hasPrefix(NoopFitnessBodyScreen.healthPrefix) || row.id.hasPrefix("hevy-")
    }
}
