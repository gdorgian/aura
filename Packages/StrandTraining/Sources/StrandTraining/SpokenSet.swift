import Foundation

/// One set as it was said: "80 kilos for 8", "eight reps at 80, RPE 8", "same again". A plain parser over the words
/// the phone's own speech recognition returns. Anything it can't read one way only is nil, never a guess.
///
/// English, German, Spanish and Russian. Georgian is left out because iOS has no Georgian speech recognition.
public struct SpokenSet: Equatable, Sendable {
    public enum Unit: Sendable { case kilograms, pounds }

    public enum Load: Equatable, Sendable {
        /// The number on the bar, the bell or the machine.
        case weight(Double)
        case bodyweight
        /// On top of the body: a belt or a vest.
        case added(Double)
        /// Taken off the body by a machine or a band; nil when only "assisted" was said.
        case assisted(Double?)

        var amount: Double? {
            switch self {
            case .weight(let v), .added(let v): v
            case .assisted(let v): v
            case .bodyweight: nil
            }
        }
    }

    public var load: Load?
    /// Nil when no unit was said: the lifter's own.
    public var unit: Unit?
    public var reps: Int?
    public var rpe: Double?
    /// "Same again": what was not said comes from the set before.
    public var sameAsLast = false

    public static func languageIsSupported(_ code: String) -> Bool { Words.all[code] != nil }

    /// `language` is a two-letter code. Nil for nonsense, for numbers out of range, and for anything said two ways.
    public static func parse(_ text: String, language: String) -> SpokenSet? {
        guard let words = Words.all[language] else { return nil }
        var parser = SpokenSetParser(words: words, english: language == "en")
        return parser.parse(text)
    }

    // MARK: Fitting the exercise

    /// The number to store for this load on this exercise, in the unit it was said in. `.keep` when no load was said.
    /// `.mismatch` when the words don't fit the exercise, such as "assisted" on a barbell.
    public enum Fit: Equatable, Sendable { case keep, store(Double), mismatch }

    public func fit(_ semantics: ExerciseLoadSemantics?) -> Fit {
        let usesBody: Bool = switch semantics {
        case .addedBodyweight, .bodyweightOnly, .assistance, .notApplicable, nil: true
        case .totalExternalLoad, .perImplement, .machineValue: false
        }
        switch load {
        case nil: return .keep
        case .weight(let v): return .store(v)
        case .bodyweight: return usesBody ? .store(0) : .mismatch
        case .added(let v): return usesBody && semantics != .assistance ? .store(v) : .mismatch
        case .assisted(let v):
            guard semantics == .assistance else { return .mismatch }
            return v.map(Fit.store) ?? .keep
        }
    }
}

// MARK: - The words of each language

private struct Words {
    /// Phrases read as one word before anything else, longest first.
    var phrases: [(String, String)] = []
    var units: [String: Double] = [:]
    var teens: [String: Double] = [:]
    var tens: [String: Double] = [:]
    var hundreds: [String: Double] = [:]
    /// "eighty y two", "hundred and five": joins two parts of one number.
    var joins: Set<String> = []
    var point: Set<String> = []
    var reps: Set<String> = []
    var sets: Set<String> = []
    /// "at 80": the number after it is the weight.
    var at: Set<String> = []
    /// "for 8": the number after it is the reps.
    var times: Set<String> = []
    /// Words of no meaning between the parts.
    var filler: Set<String> = []

    static let kilos: Set<String> = ["kg", "kgs", "kilo", "kilos", "kilogram", "kilograms", "kilogramm", "kilogramme",
                                     "kilogrammes", "kilogramo", "kilogramos", "кг", "кило", "килограмм", "килограмма",
                                     "килограммов", "килограммах"]
    static let pounds: Set<String> = ["lb", "lbs", "pound", "pounds", "pfund", "libra", "libras", "фунт", "фунта", "фунтов"]

    static let all: [String: Words] = ["en": english, "de": german, "es": spanish, "ru": russian].mapValues(folded)

    /// Accents and case are dropped on both sides, so "Fünf" and "funf" are one word.
    static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).lowercased()
            .replacingOccurrences(of: "ß", with: "ss")
    }

    private static func folded(_ w: Words) -> Words {
        func f(_ d: [String: Double]) -> [String: Double] { Dictionary(d.map { (fold($0.key), $0.value) }) { a, _ in a } }
        func f(_ s: Set<String>) -> Set<String> { Set(s.map(fold)) }
        var out = w
        out.phrases = w.phrases.map { (fold($0.0), $0.1) }.sorted { $0.0.count > $1.0.count }
        out.units = f(w.units); out.teens = f(w.teens); out.tens = f(w.tens); out.hundreds = f(w.hundreds)
        out.joins = f(w.joins); out.point = f(w.point); out.reps = f(w.reps); out.sets = f(w.sets)
        out.at = f(w.at); out.times = f(w.times); out.filler = f(w.filler)
        return out
    }

    // The markers a phrase becomes. Not words of any language, so nothing said can be one.
    static let body = "<body>", plus = "<plus>", assist = "<assist>", same = "<same>", half = "<half>", rpe = "<rpe>",
               cross = "<x>", by = "<by>", aHalf = "<1.5>"

    static let english = Words(
        phrases: [("body weight", body), ("bodyweight", body), ("same again", same), ("same as last", same), ("same as before", same),
                  ("same weight", same), ("the same", same), ("same", same), ("again", same), ("repeat", same),
                  ("and a half", half), ("and half", half), ("r p e", rpe), ("rpe", rpe), ("our pe", rpe),
                  ("assisted", assist), ("assistance", assist), ("assist", assist), ("minus", assist),
                  ("plus", plus), ("added", plus), ("extra", plus), ("by", by)],
        units: ["zero": 0, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9],
        teens: ["ten": 10, "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16,
                "seventeen": 17, "eighteen": 18, "nineteen": 19],
        tens: ["twenty": 20, "thirty": 30, "forty": 40, "fourty": 40, "fifty": 50, "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90],
        joins: ["and"], point: ["point"],
        reps: ["rep", "reps", "repetition", "repetitions", "times"], sets: ["set", "sets"],
        at: ["at", "with"], times: ["for"], filler: ["a", "of", "and", "the", "on", "to", "is", "was", "that", "okay", "ok", "um", "uh"])

    static let german = Words(
        phrases: [("körpergewicht", body), ("eigengewicht", body), ("noch einmal", same), ("nochmal", same), ("noch mal", same),
                  ("das gleiche", same), ("das selbe", same), ("dasselbe", same), ("gleiches", same), ("gleiche", same), ("wie eben", same),
                  ("und ein halb", half), ("und einhalb", half), ("anderthalb", aHalf), ("r p e", rpe), ("rpe", rpe),
                  ("mit unterstützung", assist), ("unterstützung", assist), ("unterstützt", assist), ("assistiert", assist), ("minus", assist),
                  ("plus", plus), ("zusätzlich", plus), ("extra", plus), ("mal", cross)],
        units: ["null": 0, "eins": 1, "zwei": 2, "zwo": 2, "drei": 3, "vier": 4, "fünf": 5, "sechs": 6, "sieben": 7, "acht": 8, "neun": 9],
        teens: ["zehn": 10, "elf": 11, "zwölf": 12, "dreizehn": 13, "vierzehn": 14, "fünfzehn": 15, "sechzehn": 16,
                "siebzehn": 17, "achtzehn": 18, "neunzehn": 19],
        tens: ["zwanzig": 20, "dreißig": 30, "vierzig": 40, "fünfzig": 50, "sechzig": 60, "siebzig": 70, "achtzig": 80, "neunzig": 90],
        point: ["komma", "punkt"],
        reps: ["wiederholung", "wiederholungen", "wdh", "reps"], sets: ["satz", "sätze", "sätzen"],
        at: ["mit", "bei"], times: ["für", "auf"], filler: ["und", "das", "waren", "war", "okay", "ok", "äh", "ähm", "jeweils"])

    static let spanish = Words(
        phrases: [("peso corporal", body), ("sin peso", body), ("lo mismo", same), ("el mismo peso", same), ("mismo peso", same),
                  ("otra vez", same), ("igual", same), ("repite", same), ("y medio", half), ("y media", half),
                  ("r p e", rpe), ("rpe", rpe), ("con asistencia", assist), ("con ayuda", assist), ("asistencia", assist), ("ayuda", assist),
                  ("asistido", assist), ("asistida", assist), ("asistidas", assist), ("asistidos", assist), ("menos", assist),
                  ("más", plus), ("extra", plus), ("por", cross)],
        units: ["cero": 0, "un": 1, "uno": 1, "una": 1, "dos": 2, "tres": 3, "cuatro": 4, "cinco": 5, "seis": 6, "siete": 7, "ocho": 8, "nueve": 9],
        teens: ["diez": 10, "once": 11, "doce": 12, "trece": 13, "catorce": 14, "quince": 15, "dieciséis": 16, "diecisiete": 17,
                "dieciocho": 18, "diecinueve": 19, "veintiuno": 21, "veintiún": 21, "veintidós": 22, "veintitrés": 23, "veinticuatro": 24,
                "veinticinco": 25, "veintiséis": 26, "veintisiete": 27, "veintiocho": 28, "veintinueve": 29],
        tens: ["veinte": 20, "treinta": 30, "cuarenta": 40, "cincuenta": 50, "sesenta": 60, "setenta": 70, "ochenta": 80, "noventa": 90],
        hundreds: ["cien": 100, "ciento": 100, "doscientos": 200, "doscientas": 200, "trescientos": 300, "trescientas": 300,
                   "cuatrocientos": 400, "cuatrocientas": 400, "quinientos": 500, "quinientas": 500],
        joins: ["y"], point: ["coma", "punto"],
        reps: ["repetición", "repeticiones", "reps", "veces"], sets: ["serie", "series"],
        at: ["con"], times: ["para"], filler: ["a", "y", "de", "el", "la", "vale", "eh", "son", "fueron"])

    static let russian = Words(
        phrases: [("собственный вес", body), ("собственным весом", body), ("своим весом", body), ("свой вес", body), ("без веса", body),
                  ("то же самое", same), ("тоже самое", same), ("то же", same), ("так же", same), ("ещё раз", same), ("тот же вес", same),
                  ("повтори", same), ("снова", same), ("с половиной", half), ("полтора", aHalf), ("полторы", aHalf),
                  ("р п е", rpe), ("рпе", rpe), ("rpe", rpe), ("с помощью", assist), ("помощь", assist), ("с поддержкой", assist),
                  ("поддержка", assist), ("минус", assist), ("плюс", plus)],
        units: ["ноль": 0, "один": 1, "одно": 1, "одна": 1, "одного": 1, "два": 2, "две": 2, "двух": 2, "три": 3, "трёх": 3, "четыре": 4,
                "четырёх": 4, "пять": 5, "пяти": 5, "шесть": 6, "шести": 6, "семь": 7, "семи": 7, "восемь": 8, "восьми": 8, "девять": 9, "девяти": 9],
        teens: ["десять": 10, "десяти": 10, "одиннадцать": 11, "одиннадцати": 11, "двенадцать": 12, "двенадцати": 12, "тринадцать": 13,
                "четырнадцать": 14, "пятнадцать": 15, "пятнадцати": 15, "шестнадцать": 16, "семнадцать": 17, "восемнадцать": 18, "девятнадцать": 19],
        tens: ["двадцать": 20, "двадцати": 20, "тридцать": 30, "тридцати": 30, "сорок": 40, "сорока": 40, "пятьдесят": 50, "пятидесяти": 50,
               "шестьдесят": 60, "шестидесяти": 60, "семьдесят": 70, "семидесяти": 70, "восемьдесят": 80, "восьмидесяти": 80,
               "девяносто": 90, "девяноста": 90],
        hundreds: ["сто": 100, "ста": 100, "двести": 200, "триста": 300, "четыреста": 400, "пятьсот": 500],
        point: ["запятая", "точка"],
        reps: ["повтор", "повтора", "повторов", "повторения", "повторений", "повторение", "раз", "раза"], sets: ["подход", "подхода", "подходов"],
        at: ["с", "со"], times: ["по", "на"], filler: ["и", "а", "это", "было", "весом", "вес", "ну"])
}

// MARK: - The parser

private struct SpokenSetParser {
    let words: Words
    let english: Bool

    private enum Item: Equatable {
        case number(Double)
        case kilos, pounds, reps, sets, at, times, cross, by, body, plus, assist, same, rpe, other
    }

    init(words: Words, english: Bool) {
        self.words = words
        self.english = english
    }

    mutating func parse(_ text: String) -> SpokenSet? {
        guard let items = items(tokens(text)) else { return nil }
        return read(items)
    }

    // MARK: Words to items

    private func tokens(_ text: String) -> [String] {
        var s = Words.fold(text).replacingOccurrences(of: "½", with: " <half> ").replacingOccurrences(of: "1⁄2", with: " <half> ")
        // "82,5" and "82.5" are one number; a comma or a full stop anywhere else parts two.
        s = s.replacingOccurrences(of: #"(\d)[.,](\d)"#, with: "$1·$2", options: .regularExpression)
        s = s.replacingOccurrences(of: #"[×*]"#, with: " x ", options: .regularExpression)
        s = s.replacingOccurrences(of: #"(\d)([^\d·\s])"#, with: "$1 $2", options: .regularExpression)
        s = s.replacingOccurrences(of: #"([^\d·\s])(\d)"#, with: "$1 $2", options: .regularExpression)
        s = s.replacingOccurrences(of: #"[^\p{L}\p{N}·<>]+"#, with: " ", options: .regularExpression)
        s = " " + s.split(separator: " ").joined(separator: " ") + " "
        for (phrase, marker) in words.phrases {
            s = s.replacingOccurrences(of: " \(phrase) ", with: "  \(marker)  ")
        }
        return s.split(separator: " ").map(String.init)
    }

    /// Nil when a number is written in a way no weight is: "80.5.2".
    private func items(_ tokens: [String]) -> [Item]? {
        var out: [Item] = [], i = 0
        while i < tokens.count {
            if let (value, used) = number(tokens, at: i) {
                out.append(.number(value))
                i += used
                continue
            }
            let t = tokens[i]
            i += 1
            switch t {
            case _ where t.contains("·"): return nil
            case Words.half:
                // "80 kilos and a half": the half belongs to the number before the unit.
                guard out.count >= 2, out.last == .kilos || out.last == .pounds, case .number(let n) = out[out.count - 2] else { return nil }
                out[out.count - 2] = .number(n + 0.5)
            case Words.body: out.append(.body)
            case Words.plus: out.append(.plus)
            case Words.assist: out.append(.assist)
            case Words.same: out.append(.same)
            case Words.rpe: out.append(.rpe)
            case Words.cross, "x", "х": out.append(.cross)
            case Words.by: out.append(.by)
            case _ where Words.kilos.contains(t): out.append(.kilos)
            case _ where Words.pounds.contains(t): out.append(.pounds)
            case _ where words.reps.contains(t): out.append(.reps)
            case _ where words.sets.contains(t): out.append(.sets)
            case _ where words.at.contains(t): out.append(.at)
            case _ where words.times.contains(t): out.append(.times)
            case _ where words.filler.contains(t): break
            default: out.append(.other)
            }
        }
        return out
    }

    /// A number in digits or words from `start`, with its decimals and its half, and how many words it took.
    private func number(_ t: [String], at start: Int) -> (Double, Int)? {
        var i = start, value: Double
        if t[i] == Words.aHalf { return (1.5, 1) }
        if t[i].first?.isNumber == true {
            guard let v = Double(t[i].replacingOccurrences(of: "·", with: ".")) else { return nil }
            value = v
            i += 1
        } else if let (v, used) = wordNumber(t, at: i) {
            value = v
            i += used
        } else {
            return nil
        }
        if value == value.rounded(), i + 1 < t.count, words.point.contains(t[i]) {
            // "point five", "point two five", "point twenty five".
            var digits = "", j = i + 1
            while j < t.count, digits.count < 2, let d = words.units[t[j]] ?? Double(t[j]), d >= 0, d < 10, d == d.rounded() { digits += String(Int(d)); j += 1 }
            if digits.isEmpty, let (v, used) = number(t, at: j), v >= 10, v < 100, v == v.rounded() { digits = String(Int(v)); j += used }
            if let fraction = Double("0." + digits), !digits.isEmpty { return (value + fraction, j - start) }
        }
        if i < t.count, t[i] == Words.half { return (value + 0.5, i + 1 - start) }
        return (value, i - start)
    }

    private func wordNumber(_ t: [String], at start: Int) -> (Double, Int)? {
        if let v = german(t[start]) { return (v, 1) }
        var i = start, total = 0.0, any = false
        while i < t.count {
            var j = i
            if any, words.joins.contains(t[j]) { j += 1 }
            guard j < t.count else { break }
            let w = t[j], open = total.truncatingRemainder(dividingBy: 100) == 0, joined = j > i
            if !any, let h = words.hundreds[w] {
                total = h
            } else if english, !any, w == "hundred" || (w == "a" && j + 1 < t.count && t[j + 1] == "hundred") {
                total = 100
                if w == "a" { j += 1 }
            } else if english, any, !joined, w == "hundred", total >= 1, total < 10 {
                total *= 100
            } else if let v = words.tens[w] ?? words.teens[w], !any || (open && total >= 100) {
                total += v
            } else if english, any, !joined, let v = words.tens[w], total >= 1, total < 10 {
                // "two twenty five" is 225, as a bar is named in a gym.
                total = total * 100 + v
            } else if let v = words.units[w], !any || (v > 0 && ((open && total >= 100) || isOpenTen(total))) {
                total += v
            } else {
                break
            }
            any = true
            i = j + 1
        }
        return any ? (total, i - start) : nil
    }

    private func isOpenTen(_ v: Double) -> Bool {
        let rest = v.truncatingRemainder(dividingBy: 100)
        return rest >= 20 && rest.truncatingRemainder(dividingBy: 10) == 0
    }

    /// "zweiundachtzigeinhalb", "hundertfünf": German writes a number as one word.
    private func german(_ word: String) -> Double? {
        guard words.units["zwei"] != nil else { return nil }
        if let v = words.units[word] ?? words.teens[word] ?? words.tens[word] { return v }
        if word.hasSuffix("einhalb") {
            var stem = String(word.dropLast("einhalb".count))
            if stem.hasSuffix("und"), german(stem) == nil { stem = String(stem.dropLast(3)) }
            return german(stem).map { $0 + 0.5 }
        }
        if let r = word.range(of: "hundert") {
            let head = String(word[..<r.lowerBound])
            var tail = String(word[r.upperBound...])
            if tail.hasPrefix("und") { tail = String(tail.dropFirst(3)) }
            guard let h = head.isEmpty || head == "ein" ? 1 : words.units[head] else { return nil }
            guard let rest = tail.isEmpty ? 0 : german(tail), rest < 100 else { return nil }
            return h * 100 + rest
        }
        if let r = word.range(of: "und"), let ten = words.tens[String(word[r.upperBound...])] {
            let head = String(word[..<r.lowerBound])
            return (head == "ein" ? 1 : words.units[head]).map { $0 + ten }
        }
        return nil
    }

    // MARK: Items to a set

    private func read(_ all: [Item]) -> SpokenSet? {
        var set = SpokenSet()
        var weight: Double?, reps: Double?
        var loose: [(index: Int, value: Double)] = []
        // "3 sets of 10" is a plan, not a set.
        guard !all.contains(.sets) else { return nil }

        // Numbers that say what they are: a unit, "reps" or "RPE" beside them.
        for (i, item) in all.enumerated() {
            guard case .number(let v) = item else { continue }
            let next = i + 1 < all.count ? all[i + 1] : .other
            let before = i > 0 ? all[i - 1] : .other
            if before == .rpe {
                guard set.rpe == nil else { return nil }
                set.rpe = v
            } else if next == .kilos || next == .pounds {
                guard weight == nil else { return nil }
                weight = v
                set.unit = next == .kilos ? .kilograms : .pounds
            } else if next == .reps {
                guard reps == nil else { return nil }
                reps = v
            } else {
                loose.append((i, v))
            }
        }
        // "80 4 8": English speech often comes back with "for" as a 4.
        if english, let i = loose.firstIndex(where: { $0.value == 4 }),
           (weight != nil && reps == nil && loose.count == 2 && i == 0 && loose[0].index > 0 && [.kilos, .pounds].contains(all[loose[0].index - 1]))
            || (weight == nil && reps == nil && loose.count == 3 && i == 1) {
            loose.remove(at: i)
        }
        let explicit = weight != nil || reps != nil || set.rpe != nil
        // The words before a loose number place it: "at 80", "for 8", "plus 10".
        for n in loose where n.index > 0 {
            switch all[n.index - 1] {
            case .at, .plus, .assist:
                guard weight == nil else { return nil }
                weight = n.value
            case .times where loose.count == 1 || !(n.index == loose[0].index):
                guard reps == nil else { return nil }
                reps = n.value
            default: continue
            }
            loose.removeAll { $0.index == n.index }
        }
        // What is left goes in the order it is said: weight, then reps.
        let hasBody = all.contains(.body)
        for n in loose {
            if weight == nil, !hasBody, loose.count > 1 || reps != nil {
                // "3 by 10" is three sets of ten.
                let next = n.index + 1 < all.count ? all[n.index + 1] : .other
                if next == .by || next == .cross, n.value <= 6 { return nil }
                weight = n.value
            } else if reps == nil, weight != nil || hasBody || all.contains(.times) {
                reps = n.value
            } else {
                return nil
            }
        }

        if all.contains(.assist) { set.load = .assisted(weight) }
        else if hasBody || all.contains(.plus) { set.load = weight.map { .added($0) } ?? (hasBody ? .bodyweight : nil) }
        else { set.load = weight.map { .weight($0) } }
        set.sameAsLast = all.contains(.same)

        if let w = weight, !(0...1000).contains(w) { return nil }
        if let r = reps {
            guard r == r.rounded(), (1...100).contains(r) else { return nil }
            set.reps = Int(r)
        }
        if let e = set.rpe, !(1...10).contains(e) || (e * 2) != (e * 2).rounded() { return nil }
        // Two bare numbers in a sentence about something else are not a set.
        if !explicit, all.filter({ $0 == .other }).count > 2 { return nil }
        // "RPE" or "assisted" said with no number, and nothing else.
        guard set.load != nil || set.reps != nil || set.rpe != nil || set.sameAsLast else { return nil }
        if all.contains(.rpe), set.rpe == nil { return nil }
        return set
    }
}
