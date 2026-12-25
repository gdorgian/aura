import Foundation

// MARK: - Every name a report prints for a marker
//
// Laboratory reports name the same marker in many languages, but most also print the international
// short name (HGB, PLT, WBC, ALT…), so the short names carry the most weight here. The long names
// cover English, Greek, German, French, Spanish, Italian, Portuguese and Russian. Matching ignores
// case and accents, and a name must stand alone (it never matches inside a longer word), so "MCH"
// never matches "MCHC". The longest matching name wins.
//
// The white-cell types are listed once each under their base name: whether a row is the percentage
// or the count is decided by its unit (see `LabReportReader`).

public enum MarkerNames {
    /// Names for the white-cell types, by base. The reader picks `_pct` or `_abs` from the unit.
    static let differential: [String: [String]] = [
        "neutrophils": ["Neutrophils", "Neutrophil", "Segmented neutrophils", "NEUT", "NEU", "NE", "Ουδετερόφιλα", "Πολυμορφοπύρηνα Ουδετερόφιλα", "Neutrophile", "Neutrophiles", "Neutrófilos", "Neutrofili", "Нейтрофилы"],
        "lymphocytes": ["Lymphocytes", "Lymphocyte", "LYMPH", "LYM", "LY", "Λεμφοκύτταρα", "Lymphozyten", "Linfocitos", "Linfociti", "Linfócitos", "Лимфоциты"],
        "monocytes": ["Monocytes", "Monocyte", "MONO", "MON", "MO", "Μονοπύρηνα", "Μονοκύτταρα", "Monozyten", "Monocitos", "Monociti", "Monócitos", "Моноциты"],
        "eosinophils": ["Eosinophils", "Eosinophil", "EOS", "EO", "Ηωσινόφιλα", "Πολυμορφοπύρηνα Ηωσινόφιλα", "Eosinophile", "Éosinophiles", "Eosinófilos", "Eosinofili", "Эозинофилы"],
        "basophils": ["Basophils", "Basophil", "BASO", "BAS", "BA", "Βασεόφιλα", "Πολυμορφοπύρηνα Βασεόφιλα", "Basophile", "Basophiles", "Basófilos", "Basofili", "Базофилы"],
    ]

    /// Short names that are too short to trust on their own: they count only with a `%` or `#`
    /// straight after them ("LY%", "NE#"), as cell counters print them.
    static let differentialNeedsSign: Set<String> = ["NE", "LY", "MO", "EO", "BA", "NEU", "LYM", "MON", "BAS"]

    static let byKey: [String: [String]] = [
        // Full blood count
        "rbc": ["RBC", "Red blood cells", "Red blood cell count", "Erythrocytes", "Ερυθρά αιμοσφαίρια", "Ερυθρά", "Erythrozyten", "Hématies", "Globules rouges", "Eritrocitos", "Hematíes", "Globuli rossi", "Eritrociti", "Hemácias", "Эритроциты"],
        "haemoglobin": ["HGB", "Hb", "Hgb", "Haemoglobin", "Hemoglobin", "Αιμοσφαιρίνη", "Hämoglobin", "Hémoglobine", "Hemoglobina", "Emoglobina", "Гемоглобин"],
        "hematocrit": ["HCT", "Hct", "Ht", "Haematocrit", "Hematocrit", "Αιματοκρίτης", "Hämatokrit", "Hématocrite", "Hematocrito", "Ematocrito", "Hematócrito", "Гематокрит"],
        "mcv": ["MCV", "Mean corpuscular volume", "Μέσος όγκος ερυθρών", "Μέσος Όγκος Ερυθρών", "VGM", "VCM", "Volume globulaire moyen", "Volumen corpuscular medio", "Volume corpuscolare medio"],
        "mch": ["MCH", "Mean corpuscular haemoglobin", "Mean corpuscular hemoglobin", "Μέση Πυκνότητα Αιμοσφαιρίνης", "TCMH", "HCM", "Hemoglobina corpuscular media", "Emoglobina corpuscolare media"],
        "mchc": ["MCHC", "Mean corpuscular haemoglobin concentration", "Mean corpuscular hemoglobin concentration", "Μέση Περιεκτικότητα Αιμοσφαιρίνης", "CCMH", "CHCM", "Concentración de hemoglobina corpuscular media"],
        "rdw": ["RDW", "RDW-CV", "RDW CV", "Red cell distribution width", "Εύρος Κατανομής Ερυθρών", "Erythrozytenverteilungsbreite", "IDR", "ADE", "Indice de distribution des globules rouges", "Amplitud de distribución eritrocitaria"],
        "rdw_sd": ["RDW-SD", "RDW SD"],
        "platelets": ["PLT", "Platelets", "Platelet count", "Thrombocytes", "Αιμοπετάλια", "Thrombozyten", "Plaquettes", "Plaquetas", "Piastrine", "Trombociti", "Тромбоциты"],
        "mpv": ["MPV", "Mean platelet volume", "Μέσος όγκος αιμοπεταλίων", "VPM", "Volume plaquettaire moyen", "Volumen plaquetario medio", "Volume piastrinico medio"],
        "pdw": ["PDW", "Platelet distribution width", "Εύρος κατανομής αιμοπεταλίων"],
        "plateletcrit": ["PCT", "Plateletcrit", "Thrombocrit", "Αιμοπεταλιοκρίτης"],
        "reticulocytes": ["RET", "Reticulocytes", "Δικτυοερυθροκύτταρα", "Retikulozyten", "Réticulocytes", "Reticulocitos", "Reticolociti"],
        "esr": ["ESR", "Erythrocyte sedimentation rate", "Sed rate", "ΤΚΕ", "Ταχύτητα Καθίζησης Ερυθρών", "BSG", "BSR", "Blutsenkung", "VS", "Vitesse de sédimentation", "VSG", "Velocidad de sedimentación", "СОЭ"],
        "wbc": ["WBC", "White blood cells", "White blood cell count", "Leukocytes", "Leucocytes", "Λευκά αιμοσφαίρια", "Λευκά", "Leukozyten", "Globules blancs", "Leucocitos", "Globuli bianchi", "Leucociti", "Leucócitos", "Лейкоциты"],
        // Sugar
        // Only a label that says fasting: a random or unlabelled glucose is kept under its printed name.
        "fasting_glucose": ["Fasting glucose", "Fasting blood glucose", "Fasting plasma glucose", "Glucose fasting", "Glucose, fasting", "Glucose (fasting)", "FBG", "FPG", "Γλυκόζη νηστείας", "Σάκχαρο νηστείας", "Nüchternglukose", "Nüchtern-Glukose", "Glukose nüchtern", "Glycémie à jeun", "Glucose à jeun", "Glucosa en ayunas", "Glucosa basal", "Glicemia a digiuno", "Glicose em jejum", "Glicemia de jejum", "Глюкоза натощак"],
        "hba1c": ["HbA1c", "A1c", "Hb A1c", "Glycated haemoglobin", "Glycated hemoglobin", "Γλυκοζυλιωμένη αιμοσφαιρίνη", "Γλυκοζυλιωμένη", "Hémoglobine glyquée", "Hemoglobina glicada", "Emoglobina glicata", "Гликированный гемоглобин"],
        "insulin": ["Insulin", "Ινσουλίνη", "Insuline", "Insulina", "Инсулин"],
        // Lipids
        "total_cholesterol": ["CHOL", "Total cholesterol", "Cholesterol", "Χοληστερίνη", "Ολική Χοληστερόλη", "Χοληστερόλη", "Gesamtcholesterin", "Cholestérol total", "Colesterol total", "Colesterolo totale", "Общий холестерин"],
        "ldl": ["LDL", "LDL-C", "LDL cholesterol", "LDL-χοληστερόλη", "LDL Χοληστερίνη", "LDL-Cholesterin", "Cholestérol LDL", "Colesterol LDL", "Colesterolo LDL"],
        "hdl": ["HDL", "HDL-C", "HDL cholesterol", "HDL-χοληστερόλη", "HDL Χοληστερίνη", "HDL-Cholesterin", "Cholestérol HDL", "Colesterol HDL", "Colesterolo HDL"],
        "triglycerides": ["TG", "TRIG", "Triglycerides", "Τριγλυκερίδια", "Triglyceride", "Triglycérides", "Triglicéridos", "Trigliceridi", "Triglicerídeos", "Триглицериды"],
        "non_hdl": ["Non-HDL", "Non HDL cholesterol", "Non-HDL cholesterol"],
        "vldl": ["VLDL", "VLDL cholesterol"],
        "custom_apob": ["ApoB", "Apo B", "Apolipoprotein B", "Απολιποπρωτεΐνη Β"],
        "apoa1": ["ApoA1", "Apo A1", "Apo A-I", "Apolipoprotein A1", "Απολιποπρωτεΐνη Α1"],
        "lpa": ["Lp(a)", "Lipoprotein(a)", "Lipoprotein (a)", "Λιποπρωτεΐνη α", "Λιποπρωτεΐνη (α)"],
        // Kidney
        "creatinine": ["CREA", "CREAT", "Creatinine", "Κρεατινίνη", "Kreatinin", "Créatinine", "Creatinina", "Креатинин"],
        "egfr": ["eGFR", "GFR", "Estimated GFR", "eGFR CKD-EPI", "Ρυθμός σπειραματικής διήθησης"],
        "urea": ["Urea", "Ουρία", "Harnstoff", "Urée", "Ureia", "Мочевина"],
        "bun": ["BUN", "Blood urea nitrogen", "Άζωτο ουρίας"],
        "uric_acid": ["Uric acid", "UA", "Ουρικό οξύ", "Harnsäure", "Acide urique", "Ácido úrico", "Acido urico", "Мочевая кислота"],
        "cystatin_c": ["Cystatin C", "Κυστατίνη C", "Cystatine C", "Cistatina C"],
        // Liver
        "alt": ["ALT", "SGPT", "GPT", "ALAT", "Alanine aminotransferase", "Αλανινική αμινοτρανσφεράση", "TGP", "Аланинаминотрансфераза", "АЛТ"],
        "ast": ["AST", "SGOT", "GOT", "ASAT", "Aspartate aminotransferase", "Ασπαρτική αμινοτρανσφεράση", "TGO", "Аспартатаминотрансфераза", "АСТ"],
        "ggt": ["GGT", "γ-GT", "Gamma-GT", "γGT", "Gamma glutamyl transferase", "Γ-γλουταμυλοτρανσφεράση", "GGTP"],
        "alp": ["ALP", "ALK PHOS", "Alkaline phosphatase", "Αλκαλική φωσφατάση", "Alkalische Phosphatase", "AP", "Phosphatases alcalines", "PAL", "Fosfatasa alcalina", "FA", "Fosfatasi alcalina", "Fosfatase alcalina", "Щелочная фосфатаза"],
        "albumin": ["ALB", "Albumin", "Λευκωματίνη", "Αλβουμίνη", "Albumine", "Albúmina", "Albumina", "Альбумин"],
        "total_protein": ["TP", "Total protein", "Ολικά λευκώματα", "Gesamteiweiß", "Gesamtprotein", "Protéines totales", "Proteínas totales", "Proteine totali", "Общий белок"],
        "globulin": ["Globulin", "Globulins", "Σφαιρίνες", "Globuline", "Globulinas"],
        "bilirubin_total": ["TBIL", "T-BIL", "Total bilirubin", "Bilirubin", "Χολερυθρίνη", "Ολική χολερυθρίνη", "Gesamtbilirubin", "Bilirubine totale", "Bilirrubina total", "Bilirubina totale", "Общий билирубин"],
        "bilirubin_direct": ["DBIL", "D-BIL", "Direct bilirubin", "Conjugated bilirubin", "Άμεση χολερυθρίνη", "Direktes Bilirubin", "Bilirubine directe", "Bilirrubina directa", "Bilirubina diretta", "Прямой билирубин"],
        "ldh": ["LDH", "LD", "Lactate dehydrogenase", "Γαλακτική αφυδρογονάση", "Laktatdehydrogenase", "Lactate déshydrogénase", "Lactato deshidrogenasa", "ЛДГ"],
        // Electrolytes and minerals
        "sodium": ["Na", "Na+", "Sodium", "Νάτριο", "Natrium", "Sodio", "Sódio", "Натрий"],
        "potassium": ["K", "K+", "Potassium", "Κάλιο", "Kalium", "Potasio", "Potassio", "Potássio", "Калий"],
        "chloride": ["Cl", "Cl-", "Chloride", "Χλώριο", "Chlorid", "Chlorure", "Cloruro", "Cloro", "Хлор"],
        "bicarbonate": ["HCO3", "Bicarbonate", "CO2", "Διττανθρακικά", "Bikarbonat", "Bicarbonato"],
        "calcium": ["Ca", "Calcium", "Ασβέστιο", "Kalzium", "Calcio", "Cálcio", "Кальций"],
        "magnesium": ["Mg", "Magnesium", "Μαγνήσιο", "Magnésium", "Magnesio", "Magnésio", "Магний"],
        "phosphate": ["P", "PO4", "Phosphate", "Phosphorus", "Φώσφορος", "Phosphat", "Phosphore", "Fósforo", "Fosforo", "Фосфор"],
        "zinc": ["Zn", "Zinc", "Ψευδάργυρος", "Zink", "Zinco", "Цинк"],
        // Iron
        "ferritin": ["FERR", "Ferritin", "Φερριτίνη", "Ferritine", "Ferritina", "Ферритин"],
        "iron": ["Fe", "Iron", "Serum iron", "Σίδηρος", "Σίδηρος ορού", "Eisen", "Fer", "Fer sérique", "Hierro", "Ferro", "Железо"],
        "transferrin_saturation": ["TSAT", "Transferrin saturation", "Κορεσμός τρανσφερρίνης", "Transferrinsättigung", "Saturation de la transferrine", "Saturación de transferrina"],
        "tibc": ["TIBC", "Total iron binding capacity", "Ολική σιδηροδεσμευτική ικανότητα", "Ολική Σιδηροδεσμευτική Ικανότητα", "CTF", "Capacité totale de fixation du fer"],
        "transferrin": ["Transferrin", "Τρανσφερρίνη", "Transferrine", "Transferrina", "Трансферрин"],
        // Vitamins
        "vitamin_d": ["Vitamin D", "Vitamin D3", "25-OH Vitamin D", "25-OH Vitamin D3", "25-Hydroxyvitamin D", "25-Hydroxyvitamin D3", "25-Hydroxy vitamin D", "25(OH)D3", "25-Υδροξυβιταμίνη D", "25-Υδροξυβιταμίνη D3", "25-Υδροξυ-βιταμίνη D3", "25(OH)D", "25-OH-D", "Vit D", "Βιταμίνη D", "Βιταμίνη D3", "25-υδροξυ-βιταμίνη D", "Vitamine D", "Vitamina D", "Витамин D"],
        "vitamin_b12": ["Vitamin B12", "B12", "Vit B12", "Cobalamin", "Βιταμίνη B12", "Βιταμίνη Β12", "Vitamine B12", "Vitamina B12", "Витамин B12"],
        "folate": ["Folate", "Folic acid", "Φυλλικό οξύ", "Folsäure", "Acide folique", "Ácido fólico", "Acido folico", "Фолиевая кислота"],
        "homocysteine": ["Homocysteine", "HCY", "Ομοκυστεΐνη", "Homocystein", "Homocystéine", "Homocisteína", "Omocisteina"],
        // Thyroid
        "tsh": ["TSH", "Thyrotropin", "Θυρεοειδοτρόπος ορμόνη", "Θυρεοτρόπος ορμόνη", "ТТГ"],
        "free_t4": ["FT4", "Free T4", "fT4", "Free thyroxine", "Ελεύθερη θυροξίνη", "Ελεύθερη Τ4", "Freies T4", "T4 libre", "T4 libera", "Свободный Т4"],
        "free_t3": ["FT3", "Free T3", "fT3", "Free triiodothyronine", "Ελεύθερη τριιωδοθυρονίνη", "Ελεύθερη Τ3", "Freies T3", "T3 libre", "T3 libera", "Свободный Т3"],
        "total_t4": ["T4", "TT4", "Total T4", "Thyroxine", "Θυροξίνη"],
        "total_t3": ["T3", "TT3", "Total T3", "Triiodothyronine", "Τριιωδοθυρονίνη"],
        "anti_tpo": ["Anti-TPO", "TPO Ab", "Anti TPO", "TPOAb", "Αντι-TPO", "Αντιθυρεοειδικά αντισώματα TPO"],
        // Hormones
        "testosterone": ["Testosterone", "Total testosterone", "Τεστοστερόνη", "Ολική τεστοστερόνη", "Testosteron", "Testosterona", "Тестостерон"],
        "free_testosterone": ["Free testosterone", "Ελεύθερη τεστοστερόνη", "Freies Testosteron", "Testostérone libre", "Testosterona libre"],
        "shbg": ["SHBG", "Sex hormone binding globulin"],
        "estradiol": ["E2", "Estradiol", "Oestradiol", "Οιστραδιόλη", "Östradiol", "Œstradiol", "Estradiolo", "Эстрадиол"],
        "progesterone": ["Progesterone", "Προγεστερόνη", "Progesteron", "Progestérone", "Progesterona", "Прогестерон"],
        "lh": ["LH", "Luteinizing hormone", "Ωχρινοτρόπος ορμόνη"],
        "fsh": ["FSH", "Follicle stimulating hormone", "Θυλακιοτρόπος ορμόνη"],
        "prolactin": ["PRL", "Prolactin", "Προλακτίνη", "Prolactine", "Prolactina", "Пролактин"],
        "cortisol": ["Cortisol", "Κορτιζόλη", "Kortisol", "Cortisolo", "Кортизол"],
        "dhea_s": ["DHEA-S", "DHEAS", "DHEA-SO4", "DHEA sulfate", "Θειική δεϋδροεπιανδροστερόνη"],
        "igf1": ["IGF-1", "IGF1", "IGF-I", "Somatomedin C", "Σωματομεδίνη C"],
        "psa": ["PSA", "Total PSA", "Prostate specific antigen", "Προστατικό ειδικό αντιγόνο", "Ολικό PSA"],
        // Inflammation, muscle, pancreas, heart
        "crp": ["CRP", "hs-CRP", "hsCRP", "C reactive protein", "C-reactive protein", "C-αντιδρώσα πρωτεΐνη", "C-Αντιδρώσα Πρωτεΐνη", "C-reaktives Protein", "Protéine C réactive", "Proteína C reactiva", "Proteina C reattiva", "С-реактивный белок", "СРБ"],
        "custom_creatine_kinase": ["CK", "CPK", "Creatine kinase", "Κρεατινική κινάση", "Κρεατινοφωσφοκινάση", "Kreatinkinase", "Créatine kinase", "Creatina quinasa", "Creatinchinasi", "Креатинкиназа"],
        "amylase": ["AMY", "Amylase", "Αμυλάση", "Amilasa", "Amilasi", "Амилаза"],
        "lipase": ["LIP", "Lipase", "Λιπάση", "Lipasa", "Lipasi", "Липаза"],
        "nt_probnp": ["NT-proBNP", "NTproBNP"],
        // Clotting
        "pt": ["PT", "Prothrombin time", "Χρόνος προθρομβίνης", "Quick", "Temps de prothrombine", "Tiempo de protrombina", "Tempo di protrombina", "Протромбиновое время"],
        "inr": ["INR"],
        "aptt": ["aPTT", "APTT", "PTT", "Partial thromboplastin time", "Χρόνος μερικής θρομβοπλαστίνης", "Χρόνος ενεργοποιημένης μερικής θρομβοπλαστίνης", "АЧТВ"],
        "fibrinogen": ["Fibrinogen", "Ινωδογόνο", "Fibrinogène", "Fibrinógeno", "Fibrinogeno", "Фибриноген"],
        "d_dimer": ["D-dimer", "D-Dimer", "D-dimers", "D-διμερή", "D-Dimere", "D-dímero", "D-dimero", "Д-димер"],
        // Blood pressure and the rest of the original list
        "bp_systolic": ["Systolic", "SBP"],
        "bp_diastolic": ["Diastolic", "DBP"],
    ]

    /// Names read as a marker but kept under the label the report printed ("Random glucose", "Glucose"),
    /// because the name alone does not say which marker it is: a glucose without "fasting" may be random.
    static let keptAsPrinted: [String] = ["GLU", "Glucose", "Blood glucose", "Γλυκόζη", "Σάκχαρο", "Glukose", "Glycémie", "Glucosa", "Glicemia", "Glicose", "Глюкоза"]

    /// Single letters and two-letter symbols are element symbols ("K", "Na", "P") that also appear as
    /// ordinary words and unit letters. They count only when the row has nothing else to go on.
    static let weak: Set<String> = ["K", "K+", "P", "Na", "Na+", "Cl", "Cl-", "Ca", "Mg", "Fe", "Zn", "LD", "TP", "UA", "AP", "FA", "PT", "E2", "VS", "CK", "CO2", "Ht", "Hb", "GLU", "TG"]
}
