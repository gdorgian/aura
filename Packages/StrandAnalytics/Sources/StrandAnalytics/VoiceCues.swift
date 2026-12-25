import Foundation

/// What a recorded run or ride says out loud, and when: at every split (half or whole kilometre or mile),
/// the distance so far, the time, the last split's pace and, from the strap, the heart rate. Plus "Paused" /
/// "Resuming" when the session stops or starts. Pure: the app feeds it distance and state and speaks the
/// lines it returns, so wording and timing are tested without a speaker.
///
/// A line is made of ``Clip``s, the short recorded phrases Aura's own voices ship as audio files
/// (`Tools/voice-cues`). The same clips joined as text are what an Apple voice reads, so both say the same.
/// ``allClips`` is every clip a line can use; a test keeps the recorded set in step with it.
public struct VoiceCues: Sendable {
    public enum Interval: String, CaseIterable, Sendable {
        case halfKm, km, halfMile, mile
        public var meters: Double {
            switch self {
            case .halfKm: 500
            case .km: 1_000
            case .halfMile: 804.672
            case .mile: 1_609.344
            }
        }
        public var imperial: Bool { self == .halfMile || self == .mile }
    }

    /// One recorded phrase: a file name and what it says.
    public struct Clip: Sendable, Hashable, Codable {
        public let id: String
        public let text: String
    }

    /// Sentences of clips. Between clips the speaker leaves a breath; between sentences, a pause.
    public typealias Line = [[Clip]]

    public let interval: Interval
    public var includeHeartRate: Bool
    private var splitsDone = 0
    private var lastSplitAt: (meters: Double, seconds: Double) = (0, 0)

    public init(interval: Interval, includeHeartRate: Bool = true) {
        self.interval = interval
        self.includeHeartRate = includeHeartRate
    }

    /// The line to say when `meters` passes the next split, else nil. `seconds` is active (not paused) time.
    public mutating func progress(meters: Double, seconds: Double, bpm: Int?) -> Line? {
        let split = Int((meters / interval.meters).rounded(.down))
        guard split > splitsDone, meters > 0 else { return nil }
        let splitMeters = meters - lastSplitAt.meters
        let splitSeconds = seconds - lastSplitAt.seconds
        splitsDone = split
        lastSplitAt = (meters, seconds)

        let unit = interval.imperial ? 1_609.344 : 1_000.0
        let distance = (Double(split) * interval.meters / unit * 2).rounded() / 2
        var line: Line = [[Self.distance(distance, imperial: interval.imperial)],
                          [Self.lead("time", "Time,")] + Self.time(seconds)]
        if splitMeters > 0, splitSeconds > 0 {
            let pace = splitSeconds / (splitMeters / unit)
            line.append([Self.lead("pace", "Pace,")] + Self.time(pace)
                         + [interval.imperial ? Self.lead("per-mile", "per mile.") : Self.lead("per-km", "per kilometre.")])
        }
        if includeHeartRate, let bpm, (Self.heartRates).contains(bpm) {
            line.append([Self.lead("hr", "Heart rate,"), Self.heartRate(bpm)])
        }
        return line
    }

    public static let paused: Line = [[lead("paused", "Paused.")]]
    public static let resumed: Line = [[lead("resuming", "Resuming.")]]
    /// Following a planned route.
    public static let offRoute: Line = [[lead("off-route", "You're off the route.")]]
    public static let backOnRoute: Line = [[lead("back-on-route", "Back on route.")]]
    public static let newWayOffer: Line = [[lead("new-way-offer", "Want a new way to the finish? Tap New way.")]]
    public static let newWay: Line = [[lead("new-way", "New way to the finish.")]]

    /// The line as text, for an Apple voice and for tests.
    public static func text(_ line: Line) -> String {
        line.map { sentence -> String in
            let s = sentence.map(\.text).joined(separator: " ")
            return s.hasSuffix(".") ? s : s + "."
        }.joined(separator: " ")
    }

    // MARK: - Clips

    static let heartRates = 30...230

    /// Every clip a line can use, each once.
    public static var allClips: [Clip] {
        var out: [Clip] = []
        for half in 1...200 { out.append(distance(Double(half) / 2, imperial: false)) }
        for half in 1...120 { out.append(distance(Double(half) / 2, imperial: true)) }
        for n in 1...59 {
            out += [number(n), seconds2(n), minutes(n), seconds(n)]
        }
        for h in 1...9 { out.append(hours(h)) }
        for b in heartRates { out.append(heartRate(b)) }
        out += [lead("time", "Time,"), lead("pace", "Pace,"), lead("per-km", "per kilometre."),
                lead("per-mile", "per mile."), lead("hr", "Heart rate,")]
        out += paused.flatMap { $0 } + resumed.flatMap { $0 }
        out += [offRoute, backOnRoute, newWayOffer, newWay].flatMap { $0.flatMap { $0 } }
        return out
    }

    static func lead(_ id: String, _ text: String) -> Clip { Clip(id: "w-\(id)", text: text) }

    /// "Two kilometres." "Half a mile." "One and a half kilometres."
    static func distance(_ value: Double, imperial: Bool) -> Clip {
        let unit = imperial ? "mile" : "kilometre"
        let whole = Int(value)
        let half = value - Double(whole) >= 0.5
        let text: String
        if whole == 0 { text = "Half a \(unit)." }
        else if half { text = "\(capitalized(words(whole))) and a half \(unit)s." }
        else { text = "\(capitalized(words(whole))) \(unit)\(whole == 1 ? "" : "s")." }
        let id = (imperial ? "mi-" : "km-") + (half ? "\(whole).5" : "\(whole)")
        return Clip(id: id, text: text)
    }

    /// Time or pace, as a runner says it: "nine forty-two", "nine minutes", "forty seconds",
    /// "one hour five minutes".
    static func time(_ seconds: Double) -> [Clip] {
        let s = max(1, Int(seconds.rounded()))
        let h = s / 3600, m = (s % 3600) / 60, sec = s % 60
        if h > 0 { return [hours(min(h, 9))] + (m > 0 ? [minutes(m)] : []) }
        if m == 0 { return [Self.seconds(sec)] }
        if sec == 0 { return [minutes(m)] }
        return [number(m), seconds2(sec)]
    }

    static func number(_ n: Int) -> Clip { Clip(id: "n-\(n)", text: words(n)) }
    /// The seconds after minutes: "oh five", "forty-two".
    static func seconds2(_ n: Int) -> Clip { Clip(id: "ss-\(n)", text: n < 10 ? "oh \(words(n))" : words(n)) }
    static func minutes(_ n: Int) -> Clip { Clip(id: "min-\(n)", text: "\(words(n)) minute\(n == 1 ? "" : "s")") }
    static func seconds(_ n: Int) -> Clip { Clip(id: "sec-\(n)", text: "\(words(n)) second\(n == 1 ? "" : "s")") }
    static func hours(_ n: Int) -> Clip { Clip(id: "h-\(n)", text: "\(words(n)) hour\(n == 1 ? "" : "s")") }

    /// "one fifty-one", "one hundred", "one oh five", "ninety-eight".
    static func heartRate(_ n: Int) -> Clip {
        let text: String
        if n < 100 { text = words(n) }
        else if n % 100 == 0 { text = "\(words(n / 100)) hundred" }
        else { text = "\(words(n / 100)) \(n % 100 < 10 ? "oh " : "")\(words(n % 100))" }
        return Clip(id: "hr-\(n)", text: text + ".")
    }

    /// 0…99 in words.
    static func words(_ n: Int) -> String {
        let ones = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten",
                    "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen"]
        let tens = ["", "", "twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety"]
        if n < 20 { return ones[n] }
        if n < 100 { return tens[n / 10] + (n % 10 == 0 ? "" : "-" + ones[n % 10]) }
        return String(n)
    }

    static func capitalized(_ s: String) -> String { s.prefix(1).uppercased() + s.dropFirst() }
}
