import Foundation

// MARK: - What moves a marker
//
// Shown on a marker's sheet only when the latest result is outside the range its lab printed. Written
// once and reviewed, so it works offline and never improvises: general, well-established habits that
// move each marker, and when to retest. No doses and no diagnoses. For markers where being out of range
// can matter quickly, the card says to see a doctor instead of giving tips.

struct NoopLabGuide {
    var low: [String] = []
    var high: [String] = []
    /// See a doctor promptly rather than act on tips, when low or high.
    var urgentLow = false
    var urgentHigh = false
    /// When a retest shows a change.
    var retest: String? = nil
}

enum NoopLabGuidance {
    static func guide(_ key: String) -> NoopLabGuide? { guides[key] }

    private static let guides: [String: NoopLabGuide] = [
        // Vitamins and iron
        "vitamin_d": .init(
            low: [String(localized: "Talk to a doctor about the best way to raise your vitamin D."),
                  String(localized: "Oily fish (salmon, sardines, mackerel), egg yolks and fortified foods."),
                  String(localized: "Supplements are common and effective; ask a doctor or pharmacist which dose suits you.")],
            high: [String(localized: "Usually from supplements. Pause them and talk to a doctor before restarting.")],
            retest: String(localized: "It moves slowly: retest after 2–3 months.")),
        "vitamin_b12": .init(
            low: [String(localized: "B12 comes from meat, fish, eggs and dairy; vegans need fortified foods or a supplement."),
                  String(localized: "Some medicines (metformin, stomach-acid tablets) lower it; tell your doctor if you take them.")],
            retest: String(localized: "Retest after about 3 months.")),
        "folate": .init(
            low: [String(localized: "Leafy greens, beans, lentils, citrus and fortified bread or cereal."),
                  String(localized: "Alcohol lowers it.")],
            retest: String(localized: "Retest after about 3 months.")),
        "ferritin": .init(
            low: [String(localized: "Red meat, liver, lentils, beans and spinach; vitamin C at the same meal helps you absorb it."),
                  String(localized: "Tea and coffee with meals block iron; have them between meals."),
                  String(localized: "Heavy periods, frequent blood donation and endurance running all use iron; worth raising with a doctor.")],
            high: [String(localized: "Inflammation, a recent illness or alcohol raise ferritin. If it stays high, a doctor can check why.")],
            retest: String(localized: "Iron stores refill slowly: retest after about 3 months.")),
        "iron": .init(
            low: [String(localized: "Read it with ferritin: serum iron changes through the day and with meals.")],
            retest: String(localized: "Retest with ferritin, in the morning, fasted.")),
        "transferrin_saturation": .init(
            low: [String(localized: "Usually goes with low iron stores; see ferritin.")],
            high: [String(localized: "If it stays high on a repeat test, ask a doctor; it can point to iron overload.")]),
        // Blood sugar and fats
        "fasting_glucose": .init(
            high: [String(localized: "Make sure the test was fasted: even a small breakfast raises it."),
                   String(localized: "Regular movement, especially a walk after meals, lowers it."),
                   String(localized: "Fewer sugary drinks and refined carbs; more fibre, protein and vegetables."),
                   String(localized: "Sleep and stress matter: short nights raise morning glucose.")],
            retest: String(localized: "Retest fasted; HbA1c shows the 3-month average.")),
        "hba1c": .init(
            high: [String(localized: "Daily movement and a walk after meals lower it over weeks."),
                   String(localized: "Fewer sugary drinks and refined carbs; more fibre and protein."),
                   String(localized: "Losing weight, if you have some to lose, lowers it.")],
            retest: String(localized: "It reflects 3 months: retest after 3 months.")),
        "ldl": .init(
            high: [String(localized: "Less saturated fat (fatty meat, butter, cheese, coconut oil); more olive oil, nuts and fish."),
                   String(localized: "Soluble fibre: oats, beans, lentils, apples."),
                   String(localized: "Regular exercise and, if you have some to lose, weight loss.")],
            retest: String(localized: "Retest after 2–3 months of changes.")),
        "total_cholesterol": .init(
            high: [String(localized: "Read it with LDL and HDL: a high total from high HDL is not a concern."),
                   String(localized: "Less saturated fat, more fibre, regular exercise.")],
            retest: String(localized: "Retest after 2–3 months.")),
        "hdl": .init(
            low: [String(localized: "Regular aerobic exercise raises it."),
                  String(localized: "Not smoking, and losing weight if you have some to lose."),
                  String(localized: "Olive oil, nuts and oily fish in place of refined carbs.")],
            retest: String(localized: "Retest after about 3 months.")),
        "triglycerides": .init(
            high: [String(localized: "Make sure the test was fasted: a meal raises it for hours."),
                   String(localized: "Less alcohol, sugar and refined carbs."),
                   String(localized: "Oily fish twice a week and regular exercise lower it.")],
            retest: String(localized: "Retest fasted after 2–3 months.")),
        "custom_apob": .init(
            high: [String(localized: "The same habits that lower LDL lower ApoB: less saturated fat, more fibre, regular exercise.")],
            retest: String(localized: "Retest after 2–3 months.")),
        // Liver and muscle
        "alt": .init(
            high: [String(localized: "Very hard training in the days before can raise it; retest after a few easy days."),
                   String(localized: "Alcohol, extra weight around the waist and some medicines raise it."),
                   String(localized: "If it stays high on a repeat test, a doctor can check the liver.")],
            retest: String(localized: "Retest after a week without hard training or alcohol.")),
        "ast": .init(
            high: [String(localized: "Hard training raises it for days; read it with ALT and CK."),
                   String(localized: "If it stays high after rest, a doctor can check why.")],
            retest: String(localized: "Retest after a week without hard training.")),
        "ggt": .init(
            high: [String(localized: "Alcohol is the most common reason; a few alcohol-free weeks usually lower it.")],
            retest: String(localized: "Retest after 4–6 weeks.")),
        "custom_creatine_kinase": .init(
            high: [String(localized: "Hard or new training raises it a lot for several days; it is usually not a concern."),
                   String(localized: "If you have dark urine or severe muscle pain, see a doctor the same day.")],
            retest: String(localized: "Retest after 5–7 days of rest.")),
        "bilirubin_total": .init(
            high: [String(localized: "Fasting raises it a little; some people run high all their life (Gilbert's), which is harmless."),
                   String(localized: "If your skin or eyes look yellow, see a doctor.")]),
        // Kidneys and others
        "creatinine": .init(
            high: [String(localized: "More muscle, a big meat meal or creatine supplements raise it; that is not a kidney problem."),
                   String(localized: "Drink enough before the test; dehydration raises it."),
                   String(localized: "If it stays high on a repeat test, a doctor can check your kidneys.")],
            retest: String(localized: "Retest well hydrated, without creatine or a big meat meal the day before.")),
        "uric_acid": .init(
            high: [String(localized: "Less beer, red meat, organ meat and sugary drinks."),
                   String(localized: "Drink more water; lose weight if you have some to lose.")],
            retest: String(localized: "Retest after about 3 months.")),
        "crp": .init(
            high: [String(localized: "A cold, an injury or hard training raise it for days; retest when you are well."),
                   String(localized: "If it stays high when you feel well, ask a doctor.")],
            retest: String(localized: "Retest 2–3 weeks after any illness.")),
        "tsh": .init(
            low: [String(localized: "Thyroid results need a doctor to read them; book a visit.")],
            high: [String(localized: "Thyroid results need a doctor to read them; book a visit.")]),
        "homocysteine": .init(
            high: [String(localized: "B12, folate and B6 lower it: leafy greens, beans, eggs, fish.")],
            retest: String(localized: "Retest after about 3 months.")),
        "testosterone": .init(
            low: [String(localized: "Sleep 7–9 hours; short sleep lowers it."),
                  String(localized: "Strength training, enough food and less alcohol help."),
                  String(localized: "Test in the morning; it is lowest later in the day. If it stays low, see a doctor.")],
            retest: String(localized: "Retest in the morning, after a normal night's sleep.")),
        "mcv": .init(
            low: [String(localized: "Small red cells often go with low iron; check ferritin.")],
            high: [String(localized: "Large red cells often go with low B12 or folate, or alcohol; check B12 and folate.")]),
        "rdw": .init(
            high: [String(localized: "Often an early sign of low iron, B12 or folate; check those markers.")]),
        "eosinophils_pct": .init(
            high: [String(localized: "Allergies and asthma raise them, often in pollen season. If they stay high, ask a doctor.")]),
        "lymphocytes_pct": .init(
            low: [String(localized: "Hard training, stress and short sleep lower them for a while; retest when rested.")],
            high: [String(localized: "A recent viral infection often raises them for a while; retest when you are well.")]),
        "neutrophils_pct": .init(
            high: [String(localized: "Hard exercise, stress or an infection raise them; retest when rested and well.")]),
        // See a doctor
        "potassium": .init(urgentLow: true, urgentHigh: true),
        "sodium": .init(urgentLow: true, urgentHigh: true),
        "calcium": .init(urgentLow: true, urgentHigh: true),
        "haemoglobin": .init(
            high: [String(localized: "Dehydration, altitude and smoking raise it; retest well hydrated.")],
            urgentLow: true),
        "platelets": .init(urgentLow: true, urgentHigh: true),
        "wbc": .init(urgentLow: true, urgentHigh: true),
        "neutrophils_abs": .init(urgentLow: true),
        "egfr": .init(urgentLow: true),
        "inr": .init(urgentLow: true, urgentHigh: true),
        "nt_probnp": .init(urgentHigh: true),
        "d_dimer": .init(urgentHigh: true),
    ]
}
