import Foundation

// MARK: - The full blood panels
//
// The markers a routine laboratory report prints, beyond the original thirty: the full blood count
// and white-cell types, liver, kidney, lipids, thyroid, hormones, electrolytes, clotting, iron and
// vitamins. Same rules as the original list: no reference ranges, no direction judgement. A report
// row that matches none of these is still kept, as a custom marker under its printed name.
//
// `custom_apob` and `custom_creatine_kinase` keep the keys the Biomarkers list already stores them
// under, so readings saved before this list existed stay on the same marker.

extension MarkerCatalog {
    private static let report = "From your own report (optional)"

    private static func blood(_ key: String, _ name: String, _ unit: String, _ decimals: Int) -> MarkerDefinition {
        .init(key: key, displayName: name, category: .bloodPanel, canonicalUnit: unit, decimals: decimals,
              referenceTextHint: report)
    }

    static let extended: [MarkerDefinition] = [
        // Full blood count
        blood("rbc", "Red blood cells", "10^12/L", 2),
        blood("hematocrit", "Haematocrit", "%", 1),
        blood("mcv", "MCV", "fL", 1),
        blood("mch", "MCH", "pg", 1),
        blood("mchc", "MCHC", "g/dL", 1),
        blood("rdw", "RDW", "%", 1),
        blood("rdw_sd", "RDW-SD", "fL", 1),
        blood("platelets", "Platelets", "10^9/L", 0),
        blood("mpv", "MPV", "fL", 1),
        blood("pdw", "PDW", "%", 1),
        blood("plateletcrit", "Plateletcrit", "%", 2),
        blood("reticulocytes", "Reticulocytes", "%", 2),
        blood("esr", "ESR", "mm/h", 0),
        // White cells and their types
        blood("wbc", "White blood cells", "10^9/L", 1),
        blood("neutrophils_pct", "Neutrophils", "%", 1),
        blood("lymphocytes_pct", "Lymphocytes", "%", 1),
        blood("monocytes_pct", "Monocytes", "%", 1),
        blood("eosinophils_pct", "Eosinophils", "%", 1),
        blood("basophils_pct", "Basophils", "%", 1),
        blood("neutrophils_abs", "Neutrophils (count)", "10^9/L", 2),
        blood("lymphocytes_abs", "Lymphocytes (count)", "10^9/L", 2),
        blood("monocytes_abs", "Monocytes (count)", "10^9/L", 2),
        blood("eosinophils_abs", "Eosinophils (count)", "10^9/L", 2),
        blood("basophils_abs", "Basophils (count)", "10^9/L", 2),
        // Sugar
        blood("insulin", "Insulin", "µIU/mL", 1),
        // Lipids
        blood("non_hdl", "Non-HDL cholesterol", "mmol/L", 2),
        blood("vldl", "VLDL cholesterol", "mmol/L", 2),
        blood("custom_apob", "ApoB", "g/L", 2),
        blood("apoa1", "ApoA1", "g/L", 2),
        blood("lpa", "Lipoprotein(a)", "nmol/L", 0),
        // Kidney
        blood("urea", "Urea", "mmol/L", 1),
        blood("bun", "BUN", "mg/dL", 0),
        blood("uric_acid", "Uric acid", "µmol/L", 0),
        blood("cystatin_c", "Cystatin C", "mg/L", 2),
        // Liver
        blood("alp", "Alkaline phosphatase", "U/L", 0),
        blood("albumin", "Albumin", "g/L", 1),
        blood("total_protein", "Total protein", "g/L", 1),
        blood("globulin", "Globulin", "g/L", 1),
        blood("bilirubin_total", "Bilirubin", "µmol/L", 1),
        blood("bilirubin_direct", "Direct bilirubin", "µmol/L", 1),
        blood("ldh", "LDH", "U/L", 0),
        // Electrolytes and minerals
        blood("chloride", "Chloride", "mmol/L", 0),
        blood("bicarbonate", "Bicarbonate", "mmol/L", 0),
        blood("calcium", "Calcium", "mmol/L", 2),
        blood("magnesium", "Magnesium", "mmol/L", 2),
        blood("phosphate", "Phosphate", "mmol/L", 2),
        blood("zinc", "Zinc", "µmol/L", 1),
        // Iron
        blood("tibc", "TIBC", "µmol/L", 0),
        blood("transferrin", "Transferrin", "g/L", 2),
        // Vitamins and others
        blood("homocysteine", "Homocysteine", "µmol/L", 1),
        // Thyroid
        blood("free_t3", "Free T3", "pmol/L", 1),
        blood("total_t4", "Total T4", "nmol/L", 0),
        blood("total_t3", "Total T3", "nmol/L", 2),
        blood("anti_tpo", "Anti-TPO", "IU/mL", 0),
        // Hormones
        blood("testosterone", "Testosterone", "nmol/L", 1),
        blood("free_testosterone", "Free testosterone", "pmol/L", 0),
        blood("shbg", "SHBG", "nmol/L", 0),
        blood("estradiol", "Oestradiol", "pmol/L", 0),
        blood("progesterone", "Progesterone", "nmol/L", 1),
        blood("lh", "LH", "IU/L", 1),
        blood("fsh", "FSH", "IU/L", 1),
        blood("prolactin", "Prolactin", "mIU/L", 0),
        blood("cortisol", "Cortisol", "nmol/L", 0),
        blood("dhea_s", "DHEA-S", "µmol/L", 1),
        blood("igf1", "IGF-1", "nmol/L", 1),
        blood("psa", "PSA", "ng/mL", 2),
        // Muscle, pancreas, heart
        blood("custom_creatine_kinase", "Creatine kinase", "U/L", 0),
        blood("amylase", "Amylase", "U/L", 0),
        blood("lipase", "Lipase", "U/L", 0),
        blood("nt_probnp", "NT-proBNP", "pg/mL", 0),
        // Clotting and inflammation
        blood("pt", "Prothrombin time", "s", 1),
        blood("inr", "INR", "", 2),
        blood("aptt", "aPTT", "s", 1),
        blood("fibrinogen", "Fibrinogen", "g/L", 2),
        blood("d_dimer", "D-dimer", "mg/L FEU", 2),
    ]
}
