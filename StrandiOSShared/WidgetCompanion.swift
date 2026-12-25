import Foundation

/// What the mood widget and the widgets won from chests read: Biscuit's day, the streak and which of
/// them have been won. The app also leaves drawn pictures in the shared container, since a widget can
/// neither run Biscuit nor burn a flame.
public struct WidgetCompanion: Codable, Equatable {
    /// The wear streak has been read (it is everyone's one daily streak).
    public var streaksOn: Bool
    public var streakDays: Int
    /// The road to the next chest: the rung passed last and the rung that pays it.
    public var legStart: Int?
    public var legTarget: Int?
    /// Today is not worn yet and the run ends tonight unless the band goes on.
    public var atRisk: Bool?
    /// The day `atRisk` was read on, its first moment: an old reading worries nobody the day after.
    public var atRiskOn: Date?
    /// The days today's mood rests on, kept as dates so they lapse by themselves at midnight.
    public var trainedOn: Date?
    public var restOn: Date?
    public var milestoneOn: Date?
    public var ownsFire: Bool
    public var ownsRoad: Bool
    /// Biscuit is a beta you opt in to; a widget cannot leave the gallery, so it says so instead.
    public var biscuitOn: Bool?

    public init(streaksOn: Bool, streakDays: Int, legStart: Int?, legTarget: Int?, trainedOn: Date?, restOn: Date?,
                milestoneOn: Date?, ownsFire: Bool, ownsRoad: Bool, biscuitOn: Bool? = nil, atRisk: Bool? = nil,
                atRiskOn: Date? = nil) {
        self.streaksOn = streaksOn; self.streakDays = streakDays; self.legStart = legStart; self.legTarget = legTarget
        self.trainedOn = trainedOn; self.restOn = restOn; self.milestoneOn = milestoneOn
        self.ownsFire = ownsFire; self.ownsRoad = ownsRoad; self.biscuitOn = biscuitOn; self.atRisk = atRisk
        self.atRiskOn = atRiskOn
    }

    /// The date that says "today" for a mood: the one kept already if it is of this day, so saying it again changes nothing.
    public static func today(_ kept: Date?, now: Date, calendar cal: Calendar = .current) -> Date {
        kept.flatMap { cal.isDate($0, inSameDayAs: now) ? $0 : nil } ?? now
    }

    /// Biscuit's mood at `date`, by name; each has its picture. Asleep at night, on fire at a milestone,
    /// proud after training, calm on rest, and more worried through the evening with the band still off and a
    /// streak to keep (`worry`).
    public func mood(at date: Date, calendar cal: Calendar = .current) -> String {
        let hour = cal.component(.hour, from: date)
        let worry = worry(at: date, calendar: cal)
        if hour >= 23 || hour < 6 { return worry?.picture ?? "asleep" }
        func today(_ d: Date?) -> Bool { d.map { cal.isDate($0, inSameDayAs: date) } ?? false }
        if today(milestoneOn) { return "radiant" }
        if today(trainedOn) { return "proud" }
        if today(restOn) { return "calm" }
        return worry?.picture ?? "happy"
    }

    /// How worried Biscuit is: a step at 16, 20 and 22, and one at midnight, when the day is over and it sits up a
    /// while. It worries about the streak; it never says what you did or did not do.
    public enum Worry: Int {
        case afternoon = 16, evening = 20, late = 22, midnight = 24

        public var picture: String {
            switch self {
            case .afternoon: "curious"
            case .evening: "worried"
            case .late, .midnight: "scared"
            }
        }
    }

    public func worry(at date: Date, calendar cal: Calendar = .current) -> Worry? {
        guard atRisk == true, streakDays > 0, let read = atRiskOn,
              ![milestoneOn, trainedOn, restOn].contains(where: { $0.map { cal.isDate($0, inSameDayAs: read) } ?? false })
        else { return nil }
        let hour = cal.component(.hour, from: date)
        // Past midnight the reading is yesterday's, and it holds for that one hour.
        if hour == 0 { return cal.isDate(read, inSameDayAs: date.addingTimeInterval(-2 * 3_600)) ? .midnight : nil }
        guard cal.isDate(read, inSameDayAs: date) else { return nil }
        return hour >= 22 ? .late : hour >= 20 ? .evening : hour >= 16 ? .afternoon : nil
    }

    public static let moods = ["asleep", "radiant", "proud", "calm", "curious", "worried", "scared", "happy"]

    // MARK: Store

    public static let storageKey = "noop.widget.companion.v1"
    public static let kinds = ["MoodWidget", "KeepersFireWidget", "ChestRoadWidget"]

    public static func load() -> WidgetCompanion? {
        guard let data = UserDefaults(suiteName: WidgetSnapshot.suiteName)?.data(forKey: storageKey) else { return nil }
        return try? JSONDecoder().decode(WidgetCompanion.self, from: data)
    }

    /// Returns whether anything a widget draws changed.
    @discardableResult
    public func saveIfChanged() -> Bool {
        guard self != Self.load(), let data = try? JSONEncoder().encode(self) else { return false }
        UserDefaults(suiteName: WidgetSnapshot.suiteName)?.set(data, forKey: Self.storageKey)
        return true
    }

    /// Where a picture of that name is kept.
    public static func pictureURL(_ name: String) -> URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: WidgetSnapshot.suiteName)?
            .appendingPathComponent("companion-\(name).png")
    }
}
