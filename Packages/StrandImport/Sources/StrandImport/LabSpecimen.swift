import Foundation

// MARK: - Blood or urine
//
// A urine section prints the same names as the blood sections ("Protein", "Glucose", "Leukocytes"), and
// only its heading says which sample they come from. Rows under a urine heading are kept under a urine key,
// and rows whose sample is not clear are left out and counted: a missed result can be typed in, a urine
// value inside a blood history cannot be seen.

public enum LabSpecimen: Sendable, Equatable { case blood, urine, unclear }

/// One page of a report: its results, how many were left out, and the sample the page ended in.
public struct LabPageRead: Sendable, Equatable {
    public let results: [LabReadCandidate]
    public let words: [LabWordResult]
    /// Rows with a result that were left out because the page does not say which sample they are from.
    public let leftOut: Int
    /// What a next page without a heading of its own starts in. A urine section may or may not go on.
    public let nextPage: LabSpecimen
}

extension LabReportReader {
    /// Reads one page. `specimens` gives the sample of each row when the reader of the page already knows
    /// it (an AI read); otherwise the page's own headings decide.
    public static func readPage(rows: [String], startingIn start: LabSpecimen = .blood,
                                specimens known: [LabSpecimen]? = nil) -> LabPageRead {
        let all = candidates(rows: rows)
        let numeric = Set(all.map(\.rowIndex))
        let words = readWords(rows: rows, skipping: numeric)
        let result = numeric.union(words.map(\.rowIndex))
        var state = start
        var specimens: [LabSpecimen] = []
        for (index, row) in rows.enumerated() {
            let text = folded(row)
            if !result.contains(index) {
                state = heading(text, in: state)
            } else if state == .blood, isUrineOnly(text) {
                // A urine test under no urine heading: the rows after it may be urine too.
                state = .unclear
            }
            specimens.append(known.map { $0.indices.contains(index) ? $0[index] : .unclear } ?? state)
        }

        var leftOut = Set<Int>()
        func place<R>(_ found: R, row: Int, name: String, asPrinted: Bool, urine: (R) -> R?) -> R? {
            let text = folded(rows[row])
            let own = isUrineOnly(text) || isUrine(text)
            // Its own printed name says that it is urine, wherever it stands. A blood marker's name found in such
            // a row ("WBC casts", "Albumin/Creatinine ratio") does not count.
            if own, asPrinted, isUrineOnly(text) || isUrine(folded(name)) { return found }
            switch own ? .urine : specimens[row] {
            case .blood: return found
            case .urine: if let kept = urine(found) { return kept }
            case .unclear: break
            }
            leftOut.insert(row)
            return nil
        }
        let results = all.compactMap { place($0, row: $0.rowIndex, name: $0.displayName, asPrinted: $0.match == .printed) { underUrine($0, row: rows[$0.rowIndex]) } }
        let printed = words.compactMap { place($0, row: $0.rowIndex, name: $0.displayName, asPrinted: true) { $0.underUrine } }
        var seen = Set<String>()
        return LabPageRead(results: results.filter { seen.insert($0.markerKey).inserted },
                           words: printed.filter { seen.insert($0.markerKey).inserted },
                           leftOut: leftOut.count, nextPage: state == .blood ? .blood : .unclear)
    }

    private static func folded(_ row: String) -> String { row.folding(options: .diacriticInsensitive, locale: nil) }

    /// The sample after a row that holds no result.
    private static func heading(_ text: String, in state: LabSpecimen) -> LabSpecimen {
        func has(_ pattern: String) -> Bool { text.range(of: pattern, options: .regularExpression) != nil }
        let blood = has(bloodHeading)
        func isShort(_ part: String) -> Bool { part.split { !$0.isLetter && !$0.isNumber }.count <= 6 }
        if has(urineWord) {
            let title = text.components(separatedBy: "|").contains { isUrine($0) && isShort($0) }
            return title && !blood && !has(bloodWord) ? .urine : .unclear
        }
        guard state != .blood else { return .blood }
        let number = firstNumber(in: text) != nil
        // Back to blood only on a clear title: the panel's name, alone or beside the table's column titles.
        if blood {
            let others = text.components(separatedBy: "|").filter { $0.range(of: bloodHeading, options: .regularExpression) == nil }
            let title = others.allSatisfy { cell in
                !cell.contains { $0.isLetter } || cell.range(of: columnTitle, options: .regularExpression) != nil
            }
            return title && !number && !text.contains(":") && isShort(text.components(separatedBy: "|")[0]) ? .blood : .unclear
        }
        // Inside a urine section, a heading Aura does not know may start another sample. A table's own
        // column titles, and the parts of a urine test, do not.
        let isHeading = isShort(text) && !number && !text.contains("|") && !text.contains(":")
            && text.filter(\.isLetter).count >= 4
        return isHeading && !has(columnTitle) && !has(urinePart) && !isUrineOnly(text) ? .unclear : state
    }

    private static func isUrineOnly(_ text: String) -> Bool {
        let head = text.components(separatedBy: "|")[0]
        return head.range(of: urineOnly, options: .regularExpression) != nil
    }

    /// The names of blood panels. Words that also turn up in urine findings ("lipid droplets", "plasma cells",
    /// "traces of blood") count only in the form a title has.
    private static let bloodHeading = "(?i)"
        + "ha?ematology|ha?emogram|(?:full|complete) blood|(?<!white )(?<!red )blood count|blood (?:tests?\\s*$|chem|panel|work)"
        + "|(?<![\\p{L}])(?:cbc|fbc)(?![\\p{L}])|(?<![\\p{L}])(?:serum|plasma)(?: (?:bio)?chemistry)?\\s*(?:\\||$)"
        + "|(?<![\\p{L}])lipids?(?: panel| profile)?\\s*(?:\\||$)|thyroid (?:function|panel|profile|tests|hormones)"
        + "|(?<![\\p{L}])hormones?(?: panel| profile| tests)?\\s*(?:\\||$)|coagulation|liver function"
        + "|(?:εξεταση|εξετασεις|γενικη|αναλυση) αιματος|αιματολογικ|λιπιδαιμικ|θυρεοειδικ|ορμονικ|ορμονες|πηκτικο|ηπατικος ελεγχος"
        + "|blutbild|blutuntersuchung|gerinnung|schilddrusen|leberwerte|hamatologie"
        + "|bilan sanguin|hematologie|numeration formule|bilan lipidique"
        + "|hematologia|analisis de sangre|quimica sanguinea|perfil lipidico"
        + "|emocromo|ematologia|(?:esame|esami|analisi) del sangue|profilo lipidico"
        + "|анализ крови|биохимия крови|гематология|коагулограмма|гормоны|липидный|липидограмма"

    /// Any mention of blood: beside a urine word it makes the title unclear.
    private static let bloodWord = "(?i)(?<![\\p{L}])(?:serum|plasma|blood|αιμα|αιματος|ορου|blut|sang|sangre|sangue|suero|siero|кров|сыворотк)"

    private static let columnTitle = "(?i)result|parameter|reference|value|(?<![\\p{L}])(?:tests?|units?|range|method|name)(?![\\p{L}])|παραμετρ|τιμη|τιμες|αποτελεσμ|μοναδ|εξεταση *$|ergebnis|einheit|referenz|messwert|valeur|unite|resultat|resultad|valor|unidad|risultat|valore|unita|показател|результат|единиц|норма"

    private static let urinePart = "(?i)microscop|mikroskop|macroscop|sediment|dipstick|test strip|physical|μικροσκοπ|φυσικ|γενικοι χαρακτηρες|ιζημα|teststreifen|bandelette|tira reactiva|микроскоп|осадок"

    /// Tests that only a urine sample has.
    private static let urineOnly = "(?i)(?:alb|prot|λευκωμ|αλβουμ|πρωτε|альбум|белок)\\p{L}*\\s*(?:[/:-]|to)?\\s*(?:creat|kreat|κρεατ|креат)|micro ?album|mikroalbum|μικρο(?:λευκωμ|αλβουμ)|микроальбум|nitrit|specific gravity|urobilin|epitheli|(?<![\\p{L}])(?:casts?|colou?r|clarity|turbidity|appearance)(?![\\p{L}])|leu[ck]o[ck]yte esterase|νιτρωδ|ειδικο βαρος|ουροχολιν|επιθηλι|κυλινδρ|χρωμα(?![\\p{L}])|χροια|διαυγεια|(?<![\\p{L}])οψη|spezifisches gewicht|(?<![\\p{L}])(?:farbe|trubung|couleur|colore)(?![\\p{L}])|densite urin|^\\W*densidade?(?![\\p{L}])|peso specifico|нитрит|удельный вес|относительная плотность|уробилин|эпители|цилиндр|(?<![\\p{L}])цвет(?![\\p{L}])|прозрачност"
}
