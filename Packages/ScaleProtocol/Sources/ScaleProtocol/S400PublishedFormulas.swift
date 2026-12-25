import Foundation

/// Body composition for the S400 from published equations, for wearers who do not want Xiaomi's own numbers.
///
/// It uses the low band, which is close to the 50 kHz all the sources measured at. They measured from hand to foot
/// and the S400 measures from foot to foot, so treat the result as an estimate. It holds for adults of 18 to 94
/// years (Sun et al. 2003 studied 12 to 94), at 200 to 1500 ohm. Skeletal muscle ends at 86 years, the oldest
/// person in Janssen et al. 2000. Nil outside that, or when the result is no living person's.
/// No published equation gives visceral fat, body age or a score from these inputs, so they stay empty.
public enum S400PublishedFormulas {
    static let adultAges = 18...94
    static let muscleAges = 18...86

    // Make-up of the fat-free body as assumed by Wang et al., Am J Physiol Endocrinol Metab 2003;284:E267-E273:
    // water 0.737, protein 0.194, bone mineral 0.056, other mineral 0.012. These are averages, not something the
    // scale measured.
    static let proteinShare = 0.194

    public static func compute(_ i: S400Inputs) -> S400Composition? {
        let user = ScaleUser(age: i.age, male: i.male, heightCm: i.heightCm)
        // Fat-free mass and water: Sun et al. 2003. Muscle: Janssen et al. 2000. Resting energy: Cunningham 1991.
        // The equations themselves are in `StandardImpedance`.
        guard adultAges.contains(i.age), BodyLimits.knowsBody(user),
              i.weightKg > 0, i.weightKg.isFinite, StandardImpedance.bodyRange.contains(i.lowOhm),
              let e = StandardImpedance.estimate(weightKg: i.weightKg, resistance: i.lowOhm, user: user)
        else { return nil }

        var c = S400Composition.empty
        c.bodyFatPercent = e.fatPercent
        c.fatMassKg = i.weightKg - e.fatFreeKg
        c.fatFreeMassKg = e.fatFreeKg
        if e.waterKg > 0, e.waterKg < e.fatFreeKg {
            c.waterKg = e.waterKg
            c.waterPercent = 100 * e.waterKg / i.weightKg
        }
        if muscleAges.contains(i.age), e.skeletalMuscleKg > 0, e.skeletalMuscleKg < e.fatFreeKg {
            c.skeletalMuscleKg = e.skeletalMuscleKg
        }
        c.proteinKg = proteinShare * e.fatFreeKg
        c.proteinPercent = 100 * proteinShare * e.fatFreeKg / i.weightKg
        let bone = StandardImpedance.boneShare * e.fatFreeKg
        if BodyLimits.boneKg.contains(bone) { c.boneKg = bone }
        c.basalMetabolismKcal = e.restingKcal
        return c
    }
}
