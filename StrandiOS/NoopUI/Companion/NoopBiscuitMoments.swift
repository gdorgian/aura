#if os(iOS)
import Biscuit
import Observation
import SwiftUI

// What the tab-bar Biscuit reacts to (`BiscuitTopic`), what it says about it, and the limits it keeps
// (`BiscuitDiary`). It acts everything out on the bar (`NoopTabBiscuit`), never on a page.

extension BiscuitTopic {
    var title: String {
        switch self {
        case .weather: "Weather"
        case .water: "Water"
        case .training: "Training and wins"
        case .cheer: "Cheering you up"
        case .day: "Morning and evening"
        }
    }

    var detail: String {
        switch self {
        case .weather: "Umbrella, scarf and sunglasses, a little ahead of time."
        case .water: "Drinks when you log one. Dries out when your log is behind."
        case .training: "Workouts, trophies, goals, records and breathing."
        case .cheer: "Comes closer on a hard day."
        case .day: "Stretches, weekends, birthdays and bed."
        }
    }
}

/// Something that has just happened, for Biscuit to answer once the bar can be seen.
enum NoopBiscuitCue: Equatable {
    case drink(HydrationDrink, ml: Int)
    case waterGoal, workout, trophy, goal, best, breathed
    /// A hard moment it answers with a hug and no words, so nothing on the screen tells what it was.
    case gentle
    case lowMood

    var topic: BiscuitTopic {
        switch self {
        case .drink, .waterGoal: .water
        case .workout, .trophy, .goal, .best, .breathed: .training
        case .gentle, .lowMood: .cheer
        }
    }

    /// Nil for a drink it has nothing to say about.
    var moment: BiscuitMoment? {
        switch self {
        case .drink(let drink, let ml):
            switch drink {
            case .beer, .wine: nil
            case .coffee, .tea: .coffee
            default: ml >= 300 ? .drink : .sip
            }
        case .waterGoal: .splash
        case .workout: .pant
        case .trophy: .proud
        case .goal, .best: .party
        case .breathed: .breathe
        case .gentle, .lowMood: .comfort
        }
    }

    /// What it goes on wearing afterwards, for a while.
    var look: BiscuitLook? {
        switch self {
        case .workout: .sweatband
        case .trophy: .rosette
        default: nil
        }
    }

    var lines: [String] {
        switch self {
        case .goal: NoopBiscuitLines.goal
        case .best: NoopBiscuitLines.best
        case .lowMood: NoopBiscuitLines.lowMood
        default: []
        }
    }

    /// How long it still answers this: a finished lift is closed long after its record fell.
    var expires: TimeInterval { topic == .water ? 600 : 3600 }
}

/// Short lines for the bubble. One is said when Biscuit has not said it for three weeks; otherwise it only acts.
enum NoopBiscuitLines {
    static let rainSoon = ["Rain on the way. My umbrella's ready.", "Looks like rain soon. Take yours too?", "I smell rain."]
    static let coldSoon = ["Getting colder soon. Scarf on.", "Take a layer. It's cooling down."]
    static let hardDay = ["Slow days count too.", "We'll take it easy. I'm good at that.", "Nothing to prove today.", "Small steps. I'm right here."]
    static let stress = ["Busy one. A slow breath with me?", "Shoulders down. I'll do it too.", "Let's look out of a window for a bit."]
    static let missed = ["Not every goal lands. New week, new go.", "That one got away. We go again.", "You showed up. I like that part."]
    static let streak = ["Streaks end. Your best stays yours.", "A new run starts with one day.", "Day one again. I like day ones."]
    static let lowMood = ["I'm here. No need to do anything.", "Rough one? Sit with me a while.", "You can poke me. It's fine today."]
    static let goal = ["Goal reached. I saw that!", "You did it. I'm doing a little dance.", "That's the one. Nicely done."]
    static let best = ["A new best! Look at you.", "You've never done that before.", "New best. I need a bigger hat."]
    static let weekend = ["It's the weekend. No hurry.", "Slow morning? I vote yes."]
    static let birthday = ["Happy birthday! I wore the hat.", "Happy birthday! Today is yours."]
}

/// What Biscuit carries from page to page: the bar goes away on some, and its view with it.
@MainActor
@Observable
final class NoopBiscuitMemory {
    struct Pending: Equatable { let cue: NoopBiscuitCue, at: Date }
    /// What has just happened that it has not answered yet, oldest first.
    var pending: [Pending] = []
    /// When something last happened that it must not hop at.
    @ObservationIgnored var still = Date.distantPast
    /// Worn since a workout or a trophy, until it comes off again.
    @ObservationIgnored var worn: (look: BiscuitLook, until: Date)?
    /// Its umbrella has opened in this rain.
    @ObservationIgnored var umbrellaUp = false
    /// The day's water, for wearers who log it; nil for everyone else.
    @ObservationIgnored var water: HydrationDay?
    @ObservationIgnored var waterRead: (seq: Int, at: Date)?
}

@MainActor
enum NoopBiscuitStage {
    /// Something has just happened. It is kept until Biscuit can answer it: the bar, and Biscuit with it, is away on
    /// the live workout, the lift log and the breathing player.
    static func note(_ cue: NoopBiscuitCue) {
        guard NoopAISwitches.biscuitOn else { return }
        // Nothing hops at a hard moment, or at a drink it says nothing about.
        if cue.moment == nil || cue.moment == .comfort { memory.still = Date() }
        guard allows(cue.topic), let moment = cue.moment else { return }
        // One drink stands for a few in a row, and one of each thing it does.
        memory.pending.removeAll { cue.topic == .water && $0.cue.topic == .water && $0.cue != .waterGoal || $0.cue.moment == moment }
        memory.pending.append(.init(cue: cue, at: Date()))
    }

    static let memory = NoopBiscuitMemory()

    static func allows(_ topic: BiscuitTopic) -> Bool {
        NoopAISwitches.biscuitOn && !NoopBiscuitStyle.shared.topicsOff.contains(topic)
    }

    // MARK: Diary

    private static let diaryKey = "noop.biscuit.diary.2"
    private static var kept: BiscuitDiary?

    static var diary: BiscuitDiary {
        get {
            if let kept { return kept }
            let read = UserDefaults.bookkeeping(moving: []).data(forKey: diaryKey)
                .flatMap { try? JSONDecoder().decode(BiscuitDiary.self, from: $0) } ?? BiscuitDiary()
            kept = read
            return read
        }
        set {
            guard newValue != kept else { return }
            kept = newValue
            if let data = try? JSONEncoder().encode(newValue) { UserDefaults.bookkeeping(moving: []).set(data, forKey: diaryKey) }
        }
    }

    /// Takes a turn for something of its own (`BiscuitDiary.claim`).
    static func claim(_ topic: BiscuitTopic, _ name: String, every hours: Double, turn: Bool = false, now: Date = Date()) -> Bool {
        guard allows(topic) else { return false }
        return diary.claim(name, every: hours * 3600, turn: turn, liveliness: NoopBiscuitStyle.shared.liveliness,
                           on: NoopBiscuitTalk.dayKey(now), now: now)
    }

    /// Takes the turn for an answer that comes once in a while (`BiscuitDiary.answer`).
    static func answer(_ topic: BiscuitTopic, _ name: String, every hours: Double, now: Date = Date()) -> Bool {
        guard allows(topic) else { return false }
        return diary.answer(name, every: hours * 3600, on: NoopBiscuitTalk.dayKey(now), now: now)
    }

    /// Room for one more line today. All but the evening's own leave it its place until it has been said.
    static func maySpeak(evening: Bool = false, now: Date = Date()) -> Bool {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains(where: { $0 == "--noop-biscuit-line" || $0 == "--biscuit-showcase" }) { return true }
        #endif
        let today = NoopBiscuitTalk.dayKey(now), talk = NoopBiscuitStyle.shared.talk
        guard talk != .quiet else { return false }
        return diary.maySpeak(on: today, keep: evening || NoopBiscuitTalk.lastEvening == today ? 0 : 1,
                              limit: talk == .chatty ? 5 : BiscuitDiary.linesPerDay)
    }

    // MARK: Weather

    struct Weather: Equatable {
        var sky: BiscuitSky
        var isDay: Bool
        /// What the next three hours bring first.
        var sign: BiscuitSky.Sign?
    }

    /// The weather outside, from what Aura has already read: the drawn sky's reading while it is under an hour old,
    /// else this hour of the day's forecast. Asks for nothing itself.
    static func weather(now: Date = Date()) -> Weather? {
        #if DEBUG
        if let forcedWeather { return forcedWeather }
        #endif
        guard allows(.weather), DayWeather.source != .off else { return nil }
        let hours = DayWeather.hours
        let thisHour = hours.last { $0.at <= now && now.timeIntervalSince($0.at) < 3600 }
        let sky: BiscuitSky, temp: Double, isDay: Bool
        if let read = DaySky.now, now.timeIntervalSince(read.at) < 3600 {
            (temp, isDay) = (read.tempC, read.isDay)
            sky = BiscuitSky(falling(read.condition), tempC: temp, windKmh: read.windKmh ?? 0, isDay: isDay)
        } else if let thisHour {
            (temp, isDay) = (thisHour.tempC, thisHour.isDay)
            sky = feel(thisHour)
        } else { return nil }
        let next = hours.filter { $0.at > now && $0.at.timeIntervalSince(now) <= 3 * 3600 }.map { (sky: feel($0), tempC: $0.tempC) }
        return Weather(sky: sky, isDay: isDay, sign: BiscuitSky.sign(now: sky, tempC: temp, next: next))
    }

    private static func feel(_ hour: DayWeather.Hour) -> BiscuitSky {
        BiscuitSky(falling(.from(wmo: hour.code)), tempC: hour.tempC, windKmh: hour.windKmh, isDay: hour.isDay)
    }

    private static func falling(_ condition: DaySky.Condition) -> BiscuitSky.Falling {
        switch condition {
        case .storm: .thunder
        case .snow: .snow
        case .drizzle, .rain, .downpour: .rain
        case .fog: .fog
        case .clear, .partly, .cloudy: .nothing
        }
    }

    #if DEBUG
    private static func value(after flag: String) -> String? {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    /// `--noop-biscuit-moment rain`: the bar's Biscuit does that one after launch.
    static let forced = value(after: "--noop-biscuit-moment").flatMap(BiscuitMoment.init(rawValue:))
    /// `--noop-biscuit-look umbrella`: it wears that from launch on; `glass` also dries its coat.
    static let forcedLook = value(after: "--noop-biscuit-look").flatMap(BiscuitLook.init(rawValue:))
    /// `--noop-biscuit-sky rain`: the sky it feels, whatever the weather.
    private static let forcedWeather = value(after: "--noop-biscuit-sky").flatMap(BiscuitSky.init(rawValue:))
        .map { Weather(sky: $0, isDay: true, sign: nil) }
    #else
    static var forcedLook: BiscuitLook? { nil }
    #endif
}
#endif
