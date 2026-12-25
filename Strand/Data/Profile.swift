import Foundation
import Combine
import Observation
import SwiftUI
import StrandAnalytics

/// User profile (age/sex/body metrics/HR-max) persisted in UserDefaults.
/// Powers HR zones, calories and recovery baselines.
@MainActor
extension Notification.Name {
    /// A weigh-in was saved somewhere other than the Body screen (the log, Hevy), so the profile weight is
    /// checked against the newest reading (`ProfileStore.adoptWeight`).
    static let noopWeightRecorded = Notification.Name("noop.weightRecorded")
}

extension Notification {
    /// A `noopWeightRecorded` with a date as `object` (Hevy's rows, which carry a date and no time) is for that
    /// day; one without was weighed now. Only a weigh-in dated today marks today's weigh-in done.
    func isWeighInToday(calendar: Calendar = .current, now: Date = Date()) -> Bool {
        guard let day = object as? Date else { return true }
        return calendar.isDate(day, inSameDayAs: now)
    }
}

@Observable
final class ProfileStore {
    /// Canonical source of truth for age (#146): a date of birth, so age advances on its own instead
    /// of silently going stale until the user remembers to bump a number. `age` is derived from this.
    var dateOfBirth: Date {
        didSet {
            d.set(dateOfBirth, forKey: K.dateOfBirth)
            // Mirror the DERIVED age under the legacy `profile.age` key so the `.noopbak` backup
            // whitelist (which carries an Int age, not a Date) keeps exporting a correct value with no
            // change to the cross-platform backup contract. `BackupSettings.apply` clears
            // `profile.dateOfBirth` on restore so a restored Int age re-derives the DOB here.
            d.set(age, forKey: K.legacyAge)
        }
    }
    var sex: String { didSet { d.set(sex, forKey: K.sex) } }          // "male" | "female" | "nonbinary"
    var weightKg: Double { didSet { d.set(weightKg, forKey: K.weight) } }
    var heightCm: Double { didSet { d.set(heightCm, forKey: K.height) } }
    /// Optional waist circumference (cm); 0 = not set. Only used to ALSO show an estimated VO₂max
    /// alongside Fitness Age — the Fitness Age itself does not need it (the body term cancels).
    var waistCm: Double { didSet { d.set(waistCm, forKey: K.waist) } }
    /// 0 = auto-estimate from age.
    var hrMaxOverride: Int { didSet { d.set(hrMaxOverride, forKey: K.hrMax) } }
    // ── HR zone bands ───────────────────────────────────────────────────────────────────────────
    // Three stored fields rather than one, because the two custom modes hold DIFFERENT quantities
    // (fractions vs bpm) and a wearer who tries both should not lose the first set by switching. The
    // mode picks which is live; the other simply waits. Always written through
    // ``setHRZoneConfig(_:)``, which validates — nothing else should touch these raw.
    //
    // Display-only: these bands change time-in-zone, the live readout and what the coach prescribes,
    // never the Effort score. See the header of `HRZones.swift` for why that separation is load-bearing.

    // ── Personal zones (PersonalZones.swift) ─────────────────────────────────────────────────
    /// Build the automatic zones on the heart-rate reserve once a resting floor exists. Default ON:
    /// display only, so it never changes a score, and it is what the wearer's own data says.
    var zonesFromResting: Bool { didSet { d.set(zonesFromResting, forKey: K.zonesFromResting) } }
    /// The resting floor those zones stand on (bpm), refreshed by the app from the last fourteen nights;
    /// 0 until there are fourteen.
    var zoneRestingFloor: Double { didSet { d.set(zoneRestingFloor, forKey: K.zoneRestingFloor) } }
    /// Where `hrMaxOverride` came from: "measured" when it was a held peak the wearer accepted, "" when
    /// they typed it. Lets the screen say "seen on you" rather than "set by you".
    var hrMaxSource: String { didSet { d.set(hrMaxSource, forKey: K.hrMaxSource) } }
    /// Local day ("yyyy-MM-dd") the accepted held peak was first reached, for the screen's line.
    var hrMaxMeasuredDay: String { didSet { d.set(hrMaxMeasuredDay, forKey: K.hrMaxMeasuredDay) } }
    /// A higher maximum the wearer turned down; it is not offered again until a higher one shows.
    var hrMaxDeclined: Int { didSet { d.set(hrMaxDeclined, forKey: K.hrMaxDeclined) } }

    /// `HRZoneConfig.Mode.rawValue` — "auto" (default), "percent" or "bpm".
    var zoneModeRaw: String { didSet { d.set(zoneModeRaw, forKey: K.zoneMode) } }
    /// Five lower bounds as PERCENTS, `HRZoneEdges`' comma form ("55,65,75,85,92"). "" = never set.
    var zonePercentEdgesRaw: String { didSet { d.set(zonePercentEdgesRaw, forKey: K.zonePercentEdges) } }
    /// Five lower bounds in BPM, same comma form ("110,130,150,170,184"). "" = never set.
    var zoneBpmEdgesRaw: String { didSet { d.set(zoneBpmEdgesRaw, forKey: K.zoneBpmEdges) } }
    /// Step-calibration divisor (#139/#132): counter ticks per real step for the @57 motion
    /// counter. 1.0 = raw pass-through (default — no behavior change). Clamped 0.5–30.0
    /// (WHOOP 5/MG motion-counter overcount can reach ~24×, so the ceiling has to be high).
    var stepTicksPerStep: Double {
        didSet { d.set(min(max(stepTicksPerStep, 0.5), 30.0), forKey: K.stepScale) }
    }

    // ── Steps ESTIMATE calibration (WHOOP 4.0; StepsEstimateEngine) ─────────────────────────────
    // Written by IntelligenceEngine each analytics pass from the auto-fit against phone steps, and
    // read by the Settings/Steps screen to display + adjust the calibration. `stepsManualCoefficient`
    // is the ONLY user-settable field (0 = auto-fit; > 0 = manual override fed into calibrate()); the
    // other three are fitted outputs, surfaced read-only.
    /// Fitted (or manually-set) steps-per-unit-of-motion coefficient last persisted by the engine.
    var stepsCalibrationCoefficient: Double { didSet { d.set(stepsCalibrationCoefficient, forKey: K.stepsCoeff) } }
    /// How many calibration days fed the last auto-fit (0 when purely manual / not yet fit).
    var stepsCalibrationSampleDays: Int { didSet { d.set(stepsCalibrationSampleDays, forKey: K.stepsSampleDays) } }
    /// 0–1 trust in the last fit (1.0 for a manual coefficient).
    var stepsCalibrationConfidence: Double { didSet { d.set(stepsCalibrationConfidence, forKey: K.stepsConfidence) } }
    /// True when the persisted coefficient came from the user's manual override, not an auto-fit.
    var stepsCalibrationManual: Bool { didSet { d.set(stepsCalibrationManual, forKey: K.stepsManualFlag) } }
    /// User-set manual coefficient. 0 = auto-fit (nil to the engine); > 0 = manual override.
    var stepsManualCoefficient: Double { didSet { d.set(max(0, stepsManualCoefficient), forKey: K.stepsManualCoeff) } }
    /// #1816: true when the strap has banked ANY motion (gravity samples → `dayMotionIntensity > 0`)
    /// in the calibration scan window. Written by `IntelligenceEngine` on every analytics pass so it
    /// tracks a fresh strap's first sync without a separate query. The Today tile reads this to decide
    /// whether "Need N more days where your phone also counted steps" is the honest caption or a lie:
    /// a step estimate is `motion * coefficient`, so with the motion half missing neither the estimate
    /// nor the fit moves however many phone-counted days the user collects. The caption that names only
    /// the phone half is actively misleading — it sent a field reporter to enter Apple Health steps by
    /// hand expecting calibration to start, which it cannot without strap motion. Twin of Android's
    /// `ProfileStore.stepsHasBankedMotion`.
    var stepsHasBankedMotion: Bool { didSet { d.set(stepsHasBankedMotion, forKey: K.stepsHasMotion) } }

    // ── Profile picture (optional, on-device only) ──────────────────────────────────────────────
    /// The user's chosen profile photo as JPEG bytes, or nil for the default SF-Symbol fallback.
    /// LOCAL APP STORAGE — this lives in UserDefaults and is deliberately excluded from `.noopbak`
    /// and Coach payloads. Always set via ``setAvatar(_:)`` (which downscales) rather than written
    /// directly, so the persisted blob stays small (~256px).
    var avatarImageData: Data? {
        didSet {
            if let avatarImageData { d.set(avatarImageData, forKey: K.avatar) }
            else { d.removeObject(forKey: K.avatar) }
        }
    }

    // ── Name (optional, on-device only) ─────────────────────────────────────────────────────────
    /// What the user wants to be called — used ONLY to personalise the Today greeting
    /// ("Good morning, Marc"). Empty = no name set, and every surface falls back to the bare greeting.
    /// LOCAL-ONLY and deliberately NOT part of the `.noopbak` whitelist: the backup contract is
    /// byte-identical across Swift and Kotlin, and a cosmetic greeting isn't worth widening it (a
    /// restore simply starts again with no name). It is not included in `.noopbak`.
    var name: String {
        didSet {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { d.removeObject(forKey: K.name) } else { d.set(trimmed, forKey: K.name) }
        }
    }

    private let d = UserDefaults.standard
    private enum K {
        static let name = "profile.name"
        static let dateOfBirth = "profile.dateOfBirth"
        /// Pre-#146 age key. No longer the source of truth; kept mirrored from `dateOfBirth` so the
        /// cross-platform `.noopbak` whitelist keeps round-tripping an Int age unchanged.
        static let legacyAge = "profile.age"
        static let sex = "profile.sex", weight = "profile.weightKg"
        static let height = "profile.heightCm", hrMax = "profile.hrMaxOverride"
        static let zoneMode = "profile.zoneMode"
        static let zonePercentEdges = "profile.zonePercentEdges"
        static let zoneBpmEdges = "profile.zoneBpmEdges"
        static let zonesFromResting = "profile.zonesFromResting"
        static let zoneRestingFloor = "profile.zoneRestingFloor"
        static let hrMaxSource = "profile.hrMaxSource"
        static let hrMaxMeasuredDay = "profile.hrMaxMeasuredDay"
        static let hrMaxDeclined = "profile.hrMaxDeclined"
        /// Upstream ryanbr/noop's single custom-zone key. READ ONLY here — see the import in `init`.
        static let hrZoneThresholds = "profile.hrZoneThresholds"
        static let stepScale = "profile.stepTicksPerStep"
        static let waist = "profile.waistCm"
        static let stepsCoeff = "profile.stepsCalibrationCoefficient"
        static let stepsSampleDays = "profile.stepsCalibrationSampleDays"
        static let stepsConfidence = "profile.stepsCalibrationConfidence"
        static let stepsManualFlag = "profile.stepsCalibrationManual"
        static let stepsManualCoeff = "profile.stepsManualCoefficient"
        static let stepsHasMotion = "profile.stepsHasBankedMotion"
        static let avatar = "profile.avatarImageData"
    }

    init() {
        // #146 age migration. `dateOfBirth` is authoritative whenever it exists, so age advances on
        // its own. A pre-#146 install — or a `.noopbak` restore, which writes only the legacy Int age
        // and clears any stale DOB (see `BackupSettings.apply`) — has no DOB yet, so derive one from
        // the stored age. Nothing stored → the age-30 default. Deliberately NO equality heuristic: a
        // present DOB is never second-guessed against the mirrored age (doing so would re-freeze age
        // every birthday, the exact staleness #146 fixes).
        let resolvedDOB: Date
        if let dob = d.object(forKey: K.dateOfBirth) as? Date {
            resolvedDOB = dob
        } else if let legacyAge = d.object(forKey: K.legacyAge) as? Int {
            resolvedDOB = Self.dateOfBirth(forAge: legacyAge)
        } else {
            resolvedDOB = Self.dateOfBirth(forAge: 30)
        }
        dateOfBirth = resolvedDOB
        // `didSet` doesn't fire for the initial assignment inside `init`, so persist the resolved DOB
        // and its mirrored age explicitly — otherwise a migrated/derived DOB never reaches storage
        // until the user next edits it. Written from the LOCAL (not `self.dateOfBirth`, which Swift
        // forbids reading before every stored property is initialized).
        d.setIfChanged(resolvedDOB, forKey: K.dateOfBirth)
        d.setIfChanged(Self.years(from: resolvedDOB, to: Date()), forKey: K.legacyAge)
        sex = d.string(forKey: K.sex) ?? "male"
        weightKg = d.object(forKey: K.weight) as? Double ?? 75
        heightCm = d.object(forKey: K.height) as? Double ?? 178
        waistCm = d.object(forKey: K.waist) as? Double ?? 0
        hrMaxOverride = d.object(forKey: K.hrMax) as? Int ?? 0
        zonesFromResting = d.object(forKey: K.zonesFromResting) as? Bool ?? true
        zoneRestingFloor = d.object(forKey: K.zoneRestingFloor) as? Double ?? 0
        hrMaxSource = d.string(forKey: K.hrMaxSource) ?? ""
        hrMaxMeasuredDay = d.string(forKey: K.hrMaxMeasuredDay) ?? ""
        hrMaxDeclined = d.object(forKey: K.hrMaxDeclined) as? Int ?? 0
        var mode = d.string(forKey: K.zoneMode) ?? HRZoneConfig.Mode.auto.rawValue
        let percentRaw = d.string(forKey: K.zonePercentEdges) ?? ""
        var bpmRaw = d.string(forKey: K.zoneBpmEdges) ?? ""
        // Adopt upstream's single-key custom zones when this fork has none of its own — a restore from
        // an upstream-written `.noopbak`, or a user migrating from that build. Their key holds five
        // inclusive bpm starts, which is exactly this fork's `.bpm` mode. Read-only and idempotent:
        // nothing is written back, so the wearer's own edits (which fill the keys above) always win,
        // and re-running this on every launch cannot drift. Validity is not judged here — the resolver
        // degrades an unusable set to the conventional bands on its own.
        if mode == HRZoneConfig.Mode.auto.rawValue, percentRaw.isEmpty, bpmRaw.isEmpty,
           let imported = d.string(forKey: K.hrZoneThresholds).flatMap(HRZoneEdges.decodeValues),
           imported.count == 5 {
            bpmRaw = HRZoneEdges.encodeValues(imported)
            mode = HRZoneConfig.Mode.bpm.rawValue
        }
        zoneModeRaw = mode
        zonePercentEdgesRaw = percentRaw
        zoneBpmEdgesRaw = bpmRaw
        stepTicksPerStep = min(max(d.object(forKey: K.stepScale) as? Double ?? 1.0, 0.5), 30.0)
        stepsCalibrationCoefficient = d.object(forKey: K.stepsCoeff) as? Double ?? 0
        stepsCalibrationSampleDays = d.object(forKey: K.stepsSampleDays) as? Int ?? 0
        stepsCalibrationConfidence = d.object(forKey: K.stepsConfidence) as? Double ?? 0
        stepsCalibrationManual = d.object(forKey: K.stepsManualFlag) as? Bool ?? false
        stepsManualCoefficient = max(0, d.object(forKey: K.stepsManualCoeff) as? Double ?? 0)
        stepsHasBankedMotion = d.object(forKey: K.stepsHasMotion) as? Bool ?? false
        avatarImageData = d.data(forKey: K.avatar)
        name = d.string(forKey: K.name) ?? ""
    }

    /// The persisted body weight, read WITHOUT constructing a store (#goal-journey-freeze).
    ///
    /// `init()` deliberately WRITES (it mirrors the #146-derived age under the legacy key), so building a
    /// throwaway `ProfileStore()` just to read one number mutates UserDefaults as a side effect. Done
    /// inside a SwiftUI `body` — as an old goal card did, once per goal card per pass
    /// — that invalidates any `@AppStorage` in the same view and forces an extra layout pass. This
    /// accessor is a plain read: same key, same default, no writes, no `@Published`, no actor hop.
    nonisolated static var persistedWeightKg: Double {
        UserDefaults.standard.object(forKey: K.weight) as? Double ?? 75
    }

    /// The persisted body as the analytics profile, read the same way (no store, no writes), for readers
    /// that need a BMR without a `ProfileStore` in reach (`DayEnergy`). Same keys and defaults as `init`.
    nonisolated static var persistedUserProfile: UserProfile {
        let d = UserDefaults.standard
        let age: Int
        if let dob = d.object(forKey: K.dateOfBirth) as? Date { age = years(from: dob, to: Date()) }
        else { age = d.object(forKey: K.legacyAge) as? Int ?? 30 }
        return UserProfile(weightKg: d.object(forKey: K.weight) as? Double ?? 75,
                           heightCm: d.object(forKey: K.height) as? Double ?? 178,
                           age: Double(age), sex: d.string(forKey: K.sex) ?? "male",
                           stepTicksPerStep: min(max(d.object(forKey: K.stepScale) as? Double ?? 1.0, 0.5), 30.0))
    }

    /// The trimmed name, or nil when none is set — what greeting surfaces read so they never have to
    /// repeat the trim-and-check dance (and can never render "Good morning, ").
    var displayName: String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    // MARK: - Profile picture

    /// The profile photo as a SwiftUI `Image`, or nil when none is set. Aura's You header and record
    /// draw it directly; upstream's own surfaces use `ProfileAvatarView`.
    var avatarImage: Image? {
        guard let data = avatarImageData, let img = PlatformImage(data: data) else { return nil }
        return Image(platformImage: img)
    }

    /// Whether a profile photo is set.
    var hasAvatar: Bool { avatarImageData != nil }

    /// Set the profile photo from raw image bytes (e.g. from a `PhotosPicker` / `NSOpenPanel`),
    /// downscaling to a small square so the persisted UserDefaults blob stays tiny. Passing nil
    /// clears it. If downscaling can't decode the bytes, the originals are stored as-is rather than
    /// dropping the user's pick. To remove a photo, pass nil or call ``clearAvatar()``.
    func setAvatar(_ data: Data?) {
        guard let data else { avatarImageData = nil; return }
        // Downscale to ~256px before persisting; fall back to the raw bytes if decoding fails so a
        // valid-but-unusual image still saves rather than silently dropping.
        avatarImageData = AvatarImage.downscaledJPEG(from: data, maxDimension: 256) ?? data
    }

    /// Remove the profile photo (reverts the header / Settings to the default icon).
    func clearAvatar() { avatarImageData = nil }

    /// "Newest wins" (replacing "Health always wins"): the profile weight is the most recent
    /// weigh-in from any source (Apple Health, a scale, one typed on Body, the log, Hevy). The weight typed in
    /// onboarding stands only until the first reading. Unrealistic readings (10 kg or less) are ignored.
    func adoptWeight(kg: Double) {
        guard kg > 10, kg < 400, abs(kg - weightKg) > 0.005 else { return }
        weightKg = kg
    }

    /// The manual override to feed into `StepsEstimateEngine.calibrate(_:manualOverride:)`:
    /// nil when 0 (auto-fit), the positive value otherwise.
    var stepsManualOverride: Double? { stepsManualCoefficient > 0 ? stepsManualCoefficient : nil }

    /// Current age in whole years, derived from `dateOfBirth` (#146) rather than a number the user has
    /// to remember to update. Every existing caller (HR zones, calories, Fitness/Body Age) reads this
    /// unchanged.
    var age: Int { Self.years(from: dateOfBirth, to: Date()) }

    /// Whole years elapsed `from`→`to` (floor — a birthday not yet reached this year doesn't count).
    nonisolated static func years(from: Date, to: Date) -> Int {
        Calendar.current.dateComponents([.year], from: from, to: to).year ?? 0
    }

    /// Exact years elapsed `from`→`to`, with the share of the year since the last birthday (34 years
    /// 11 months reads 34.9). For age gaps, where whole years would add up to a year of error.
    nonisolated static func exactYears(from: Date, to: Date) -> Double {
        to.timeIntervalSince(from) / (365.2425 * 86_400)
    }

    /// Today is the wearer's birthday, when they picked one. A picked birthday is kept at midnight; one worked out
    /// from an age (`dateOfBirth(forAge:)`) has the time it was made at, and its day says nothing.
    func isBirthday(_ now: Date = Date(), calendar: Calendar = .current) -> Bool {
        guard dateOfBirth == calendar.startOfDay(for: dateOfBirth) else { return false }
        let a = calendar.dateComponents([.month, .day], from: dateOfBirth), b = calendar.dateComponents([.month, .day], from: now)
        return a.month == b.month && a.day == b.day
    }

    /// A date of birth `age` whole years before today, anchored to today's month/day so the derived
    /// age is exactly `age`. Used to migrate a stored manual age and to seed the DOB picker.
    nonisolated static func dateOfBirth(forAge age: Int) -> Date {
        Calendar.current.date(byAdding: .year, value: -age, to: Date()) ?? Date()
    }

    /// Bounds for the DOB picker, matching the old 13...100 age `Stepper` range so a pick can't derive
    /// an out-of-range age.
    nonisolated static var dateOfBirthRange: ClosedRange<Date> {
        dateOfBirth(forAge: 100)...dateOfBirth(forAge: 13)
    }

    /// The effective HRmax an EFFORT score is computed against, resolved exactly as `AnalyticsEngine`
    /// resolves it: the manual override when one is set, else Tanaka from age, else nil.
    ///
    /// Deliberately not `hrMax` below, which answers a different question and differs from this one in
    /// two ways: it rounds Tanaka to an Int, and for an age-less profile it returns 208 rather than nil.
    /// A day scored through it would not match the day the engine stored either.
    ///
    /// #2460: today's live Effort is computed in the Today views rather than read from the scored day,
    /// and both of them passed Tanaka here with no reference to the override. Because the ring shows
    /// `StrainScorer.effectiveEffort(live:stored:)`, which is `max(live, stored)`, and an override is
    /// normally set BECAUSE the real maximum is above the formula, the Tanaka value was not merely
    /// different, it was always the larger of the two and so always the one displayed. The setting
    /// therefore did nothing until the day stopped being today. Both views now read this, so the live
    /// value and the stored day are scored against one number.
    var effortHRmax: Double? {
        resolvedMaxHR.bpm
    }

    /// The maximum heart rate every reader shares: a manual setting, else the level measured in workouts,
    /// else the age formula.
    var resolvedMaxHR: MaxHeartRate.Resolved {
        let level = MaxHeartRate.Level(stored: d.string(forKey: MaxHeartRate.measuredLevelKey))
        return MaxHeartRate.resolve(overrideBpm: hrMaxOverride, age: Double(age), measured: level?.bpm)
    }

    var hrMax: Int { resolvedMaxHR.wholeBpm }

    // MARK: - HR zone bands

    /// The stored zone configuration, decoded. An unparseable stored value yields empty bounds, which
    /// the resolver treats as `.auto` — a hand-edited defaults plist or a truncated restore costs the
    /// customisation, never a broken partition.
    var hrZoneConfig: HRZoneConfig {
        HRZoneConfig(
            mode: HRZoneConfig.Mode(rawValue: zoneModeRaw) ?? .auto,
            percentLowerBounds: (HRZoneEdges.decodeValues(zonePercentEdgesRaw) ?? []).map { $0 / 100.0 },
            bpmLowerBounds: HRZoneEdges.decodeValues(zoneBpmEdgesRaw) ?? [])
    }

    /// Whether the resolved zones are actually the user's own — false for `.auto` and for a custom mode
    /// whose stored bounds no longer validate, so the UI never claims a customisation the zones don't
    /// honour.
    var hasCustomHRZones: Bool { hrZoneConfig.isCustom(maxHR: Double(hrMax)) }

    /// **The one HR-zone resolver.** Every surface that buckets a heart rate — the live readout, the
    /// in-workout zone card, the Health hero card, workout time-in-zone, the coach's `get_zone_minutes`
    /// — reads THIS, so they cannot disagree about where a zone starts. Before it existed, the live
    /// readout used the profile's HRmax while `Repository.workoutZoneMinutes` built its zones from age
    /// alone and `HealthView` carried its own hardcoded table: three answers for one question.
    var hrZoneSet: HRZoneSet {
        if let personal = personalZoneSet { return personal }
        return HRZones.zones(config: hrZoneConfig, maxHR: Double(hrMax),
                             autoSource: hrMaxOverride > 0 ? "manual" : resolvedMaxHR.source.rawValue)
    }

    /// The automatic zones on the heart-rate reserve, when the wearer is on automatic zones, has not
    /// turned this off and fourteen nights have given a resting floor. Source "reserve".
    var personalZoneSet: HRZoneSet? {
        guard hrZoneConfig.mode == .auto, zonesFromResting, zoneRestingFloor > 0,
              let bounds = ReserveZones.lowerBounds(resting: zoneRestingFloor, maxHR: Double(hrMax))
        else { return nil }
        let set = HRZones.zones(config: HRZoneConfig(mode: .bpm, percentLowerBounds: [], bpmLowerBounds: bounds),
                                maxHR: Double(hrMax), autoSource: "reserve")
        return HRZoneSet(zones: set.zones, maxHR: set.maxHR, source: "reserve")
    }

    /// Take a held peak as the maximum. Effort scores from it from now on; days already scored keep theirs.
    func acceptMeasuredMax(_ bpm: Int, day: String) {
        hrMaxOverride = bpm
        hrMaxSource = "measured"
        hrMaxMeasuredDay = day
    }

    /// Set the maximum by hand, or clear it (0) back to the estimate.
    func setManualMax(_ bpm: Int) {
        hrMaxOverride = bpm
        hrMaxSource = ""
        hrMaxMeasuredDay = ""
    }

    /// Store a validated configuration. Returns false (and changes nothing) when the mode's bounds
    /// aren't a legal partition, so an invalid edit can never reach storage. Writes ONLY the mode's own
    /// bounds, leaving the other mode's stored set intact — switching percent → bpm → percent must not
    /// silently discard the first set of numbers the user typed.
    @discardableResult
    func setHRZoneConfig(_ config: HRZoneConfig) -> Bool {
        switch config.mode {
        case .auto:
            zoneModeRaw = HRZoneConfig.Mode.auto.rawValue
            return true
        case .percent:
            guard HRZones.validatedEdges(lowerPercents: config.percentLowerBounds) != nil else { return false }
            zonePercentEdgesRaw = HRZoneEdges.encodeValues(config.percentLowerBounds.map { $0 * 100.0 })
            zoneModeRaw = HRZoneConfig.Mode.percent.rawValue
            return true
        case .bpm:
            guard HRZones.validatedBpmEdges(lowerBpm: config.bpmLowerBounds,
                                            maxHR: Double(hrMax)) != nil else { return false }
            zoneBpmEdgesRaw = HRZoneEdges.encodeValues(config.bpmLowerBounds)
            zoneModeRaw = HRZoneConfig.Mode.bpm.rawValue
            return true
        }
    }

    /// Whether the cycle-awareness opt-in applies to this profile (#801). Cycle phase is read from the
    /// MENSTRUAL skin-temperature shift, so the opt-in (the Health card + the Automations toggle) is only
    /// offered to profiles it can apply to and is NOT shown for male profiles. `sex` is the free String
    /// "male" | "female" | "nonbinary"; we gate by excluding "male" (case-insensitive) so any non-male
    /// value, including unrecognised ones, still sees the opt-in rather than being silently excluded.
    var cycleAwarenessApplies: Bool { Self.cycleAwarenessApplies(sex: sex) }

    /// Pure form of ``cycleAwarenessApplies`` for the given `sex` token, so the gate can be unit-tested
    /// without a live store / UserDefaults. `nonisolated` because it is a pure function over its argument
    /// (no actor state), so the gate and its tests can call it from any context.
    nonisolated static func cycleAwarenessApplies(sex: String) -> Bool {
        sex.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() != "male"
    }

    /// Whether the cycle-awareness OFFER should be VISIBLE for a profile: eligible by sex AND not hidden
    /// by the user's "not for me" opt-out. `hidden` is USER-controlled and never age-derived — a
    /// respectful hide, not an assumption about menopause. Pure, so the combined gate is unit-testable.
    nonisolated static func cycleAwarenessVisible(sex: String, hidden: Bool) -> Bool {
        cycleAwarenessApplies(sex: sex) && !hidden
    }
}
