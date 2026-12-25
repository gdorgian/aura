import Foundation

// MARK: - What each blood marker is
//
// One short paragraph per marker for the sheet's About card: what it measures and what commonly moves
// it. Plain and general, never a diagnosis; the reading's meaning for one person belongs with a clinician.

enum NoopLabAbout {
    /// A short chip label where the full name is long.
    static func short(_ key: String) -> String? { shorts[key] }

    static func text(_ key: String) -> String? { texts[key] }

    private static let shorts: [String: String] = [
        "rbc": "RBC", "haemoglobin": "HGB", "hematocrit": "HCT", "platelets": "PLT", "wbc": "WBC",
        "neutrophils_pct": "NEU %", "lymphocytes_pct": "LYM %", "monocytes_pct": "MONO %", "eosinophils_pct": "EOS %",
        "basophils_pct": "BASO %", "neutrophils_abs": "NEU", "lymphocytes_abs": "LYM", "monocytes_abs": "MONO",
        "eosinophils_abs": "EOS", "basophils_abs": "BASO", "fasting_glucose": "Glucose",
        "total_cholesterol": "Cholesterol", "triglycerides": "TG", "alp": "ALP", "bilirubin_total": "Bilirubin",
        "bilirubin_direct": "Direct bili", "transferrin_saturation": "TSAT", "vitamin_b12": "B12",
        "custom_creatine_kinase": "CK", "total_protein": "Protein", "uric_acid": "Uric acid",
    ]

    private static let texts: [String: String] = [
        // Blood count
        "rbc": String(localized: "How many red blood cells carry oxygen in each drop of blood. It rises with altitude, dehydration and smoking, and falls with blood loss or low iron, B12 or folate."),
        "haemoglobin": String(localized: "The oxygen-carrying protein inside red blood cells. Endurance training, altitude and dehydration move it; low iron is the most common reason it falls."),
        "hematocrit": String(localized: "The share of your blood made up of red cells. It moves with haemoglobin and reads higher when you are dehydrated."),
        "mcv": String(localized: "The average size of your red blood cells. Small cells often go with low iron; large cells with low B12 or folate, or with alcohol."),
        "mch": String(localized: "The average amount of haemoglobin in one red blood cell. It follows cell size and falls with low iron."),
        "mchc": String(localized: "How concentrated the haemoglobin is inside your red cells. It is read together with MCV and MCH."),
        "rdw": String(localized: "How much your red cells vary in size. A rise can be an early sign that new cells are being made differently, for example while iron or B12 runs low."),
        "rdw_sd": String(localized: "How much your red cells vary in size, as a width in femtolitres. Read together with RDW-CV."),
        "platelets": String(localized: "Small cell fragments that start a clot. Infections, inflammation and recent hard exercise can move them for a while."),
        "mpv": String(localized: "The average size of your platelets. Younger platelets are larger, so it rises while the body is making many new ones."),
        "pdw": String(localized: "How much your platelets vary in size."),
        "plateletcrit": String(localized: "The share of your blood taken up by platelets, from their count and size."),
        "reticulocytes": String(localized: "Young red blood cells. They show how fast the bone marrow is making new red cells, for example after blood loss or when iron is replaced."),
        "esr": String(localized: "How fast red cells settle in a tube. It rises with inflammation and infection, slowly and without saying where."),
        // White cells
        "wbc": String(localized: "All your white blood cells, the immune system's cells. Infections, stress, hard exercise and some medicines raise it for a while."),
        "neutrophils_pct": String(localized: "The share of white cells that are neutrophils, the first responders to bacterial infection. Hard exercise and stress raise them for a few hours."),
        "lymphocytes_pct": String(localized: "The share of white cells that are lymphocytes, the cells behind antibodies and the response to viruses."),
        "monocytes_pct": String(localized: "The share of white cells that are monocytes, which clear damaged cells and germs. They can rise while recovering from an infection."),
        "eosinophils_pct": String(localized: "The share of white cells that are eosinophils. Allergies, asthma and parasites raise them."),
        "basophils_pct": String(localized: "The share of white cells that are basophils, a small group involved in allergic reactions."),
        "neutrophils_abs": String(localized: "How many neutrophils are in each drop of blood, the first responders to bacterial infection."),
        "lymphocytes_abs": String(localized: "How many lymphocytes are in each drop of blood, the cells behind antibodies and the response to viruses."),
        "monocytes_abs": String(localized: "How many monocytes are in each drop of blood, cells that clear damaged cells and germs."),
        "eosinophils_abs": String(localized: "How many eosinophils are in each drop of blood. Allergies, asthma and parasites raise them."),
        "basophils_abs": String(localized: "How many basophils are in each drop of blood, a small group involved in allergic reactions."),
        // Sugar
        "fasting_glucose": String(localized: "The sugar in your blood, best measured after a night without food. A recent meal, poor sleep and stress all raise it."),
        "hba1c": String(localized: "How much sugar has stuck to your haemoglobin, an average of your blood sugar over the last two to three months. One meal does not move it."),
        "insulin": String(localized: "The hormone that moves sugar from the blood into cells. A high fasting value can mean the body needs more of it to do the same work."),
        // Lipids
        "total_cholesterol": String(localized: "All the cholesterol carried in your blood, the sum of the LDL, HDL and other parts."),
        "ldl": String(localized: "Cholesterol carried by LDL particles, the kind that can build up in artery walls over years. Diet, genes and some medicines move it."),
        "hdl": String(localized: "Cholesterol carried by HDL particles, which take it back to the liver. Exercise tends to raise it."),
        "triglycerides": String(localized: "Fat carried in the blood. A recent meal, alcohol and sugar raise it, so it is best measured fasting."),
        "non_hdl": String(localized: "All cholesterol except HDL: the parts that can build up in arteries."),
        "vldl": String(localized: "Cholesterol in VLDL particles, which mostly carry triglycerides."),
        "custom_apob": String(localized: "The protein on every particle that can build up in arteries, so it counts those particles directly. Some clinicians prefer it to LDL."),
        "apoa1": String(localized: "The main protein of HDL particles."),
        "lpa": String(localized: "A cholesterol particle whose level is set mostly by your genes. It usually needs measuring only once."),
        // Liver
        "alt": String(localized: "An enzyme mostly from the liver. It rises when liver cells are under strain, for example with fatty liver, alcohol or some medicines, and also after very hard training."),
        "ast": String(localized: "An enzyme from the liver and from muscle. Hard training raises it for days, so it is read together with ALT and CK."),
        "ggt": String(localized: "A liver enzyme that is sensitive to alcohol and some medicines."),
        "alp": String(localized: "An enzyme from the liver and bones. It is higher while bones are growing or healing."),
        "albumin": String(localized: "The main protein in your blood, made by the liver. It keeps fluid inside the vessels and carries many substances."),
        "total_protein": String(localized: "All the protein in your blood: albumin and the globulins."),
        "globulin": String(localized: "Blood proteins other than albumin, including antibodies."),
        "bilirubin_total": String(localized: "A yellow substance from the normal breakdown of red cells, cleared by the liver. Fasting raises it a little, and some people run high all their life."),
        "bilirubin_direct": String(localized: "The part of bilirubin the liver has already processed."),
        "ldh": String(localized: "An enzyme found in almost every tissue. It rises when cells are damaged, including after hard exercise."),
        // Kidneys
        "creatinine": String(localized: "A waste product of muscle, cleared by the kidneys. More muscle, a large meat meal or creatine supplements raise it."),
        "egfr": String(localized: "An estimate of how much blood your kidneys filter each minute, worked out from creatinine, age and sex."),
        "urea": String(localized: "A waste product of protein, cleared by the kidneys. A high-protein diet and dehydration raise it."),
        "bun": String(localized: "The nitrogen in urea, a waste product of protein cleared by the kidneys."),
        "uric_acid": String(localized: "A waste product of purines, found in meat, seafood and beer. High levels can lead to gout."),
        "cystatin_c": String(localized: "A protein cleared by the kidneys. Unlike creatinine, muscle mass hardly moves it."),
        // Salts and minerals
        "sodium": String(localized: "The main salt in your blood. It is kept in a narrow range; drinking a lot of water fast can lower it."),
        "potassium": String(localized: "A salt that nerves and the heart need. A delayed or difficult blood draw can read it falsely high."),
        "chloride": String(localized: "A salt that moves with sodium and helps keep the blood's acid balance."),
        "bicarbonate": String(localized: "The blood's main buffer against acid."),
        "calcium": String(localized: "The calcium in your blood, kept steady for nerves, muscles and bones. It is read together with albumin."),
        "magnesium": String(localized: "A mineral muscles and nerves need. Blood holds only a small part of the body's magnesium."),
        "phosphate": String(localized: "A mineral that works with calcium in bones and in the body's energy."),
        "zinc": String(localized: "A trace mineral the immune system and wound healing need."),
        // Iron
        "ferritin": String(localized: "The body's iron store. It is the first to fall when iron runs low, and it also rises with inflammation, so a cold can hide a low store."),
        "iron": String(localized: "The iron in your blood right now. It changes through the day and with meals, so it is read together with ferritin and transferrin."),
        "transferrin_saturation": String(localized: "How much of the iron-carrying protein is loaded with iron."),
        "tibc": String(localized: "How much iron your blood could carry. It rises when the body is short of iron."),
        "transferrin": String(localized: "The protein that carries iron in the blood. It rises when the body is short of iron."),
        // Vitamins
        "vitamin_d": String(localized: "The vitamin your skin makes in sunlight, needed for bones and muscles. It is often lower at the end of winter."),
        "vitamin_b12": String(localized: "A vitamin from animal foods, needed for nerves and red blood cells. Vegans and people on some medicines can run low."),
        "folate": String(localized: "A B vitamin from leafy greens and beans, needed to make new cells."),
        "homocysteine": String(localized: "An amino acid that builds up when B12, folate or B6 run low."),
        // Thyroid
        "tsh": String(localized: "The pituitary's signal to the thyroid. It rises when the thyroid is slow and falls when it is too active."),
        "free_t4": String(localized: "The main thyroid hormone in its free, active form."),
        "free_t3": String(localized: "The most active thyroid hormone, in its free form."),
        "total_t4": String(localized: "All the T4 thyroid hormone in your blood, bound and free."),
        "total_t3": String(localized: "All the T3 thyroid hormone in your blood, bound and free."),
        "anti_tpo": String(localized: "Antibodies against a thyroid enzyme. They can show the immune system is acting on the thyroid."),
        // Hormones
        "testosterone": String(localized: "The main male sex hormone, also present in women. It is highest in the morning, and poor sleep and heavy training can lower it."),
        "free_testosterone": String(localized: "The part of testosterone not bound to proteins, which the body can use."),
        "shbg": String(localized: "The protein that binds sex hormones in the blood. It sets how much testosterone is free."),
        "estradiol": String(localized: "The main oestrogen. In women it changes through the cycle."),
        "progesterone": String(localized: "A hormone that rises after ovulation."),
        "lh": String(localized: "A pituitary hormone that drives the ovaries and testes."),
        "fsh": String(localized: "A pituitary hormone that drives egg and sperm production."),
        "prolactin": String(localized: "A pituitary hormone best known for milk production. Stress and a hard blood draw can raise it."),
        "cortisol": String(localized: "The main stress hormone. It is highest in the morning, so the time of the draw matters."),
        "dhea_s": String(localized: "A hormone from the adrenal glands that slowly falls with age."),
        "igf1": String(localized: "A growth factor that reflects growth hormone. It slowly falls with age."),
        "psa": String(localized: "A protein from the prostate. Cycling and ejaculation in the day or two before can raise it."),
        // Inflammation and muscle
        "crp": String(localized: "A protein the liver makes when there is inflammation. A cold or a hard training block raises it for days."),
        "custom_creatine_kinase": String(localized: "An enzyme that leaks from muscle. Hard or new training raises it a lot for several days."),
        "fibrinogen": String(localized: "A clotting protein that also rises with inflammation."),
        // Pancreas and heart
        "amylase": String(localized: "A digestive enzyme from the pancreas and salivary glands."),
        "lipase": String(localized: "A fat-digesting enzyme from the pancreas."),
        "nt_probnp": String(localized: "A protein the heart releases when its walls are stretched."),
        // Clotting
        "pt": String(localized: "How long the blood takes to clot through one pathway."),
        "inr": String(localized: "Prothrombin time put on a common scale, so results from different labs can be compared."),
        "aptt": String(localized: "How long the blood takes to clot through the other main pathway."),
        "d_dimer": String(localized: "A piece of a dissolved clot. It rises when the body has been forming and breaking down clots."),
    ]
}
