import Foundation

/// What Get younger asks you to do each week, so a plan teaches the way there instead of only setting numbers.
///
/// The habits are each factor's "How to move it" levers (`AgesPace.levers`), written as this week's actions.
/// Week 1 gives one. Every four weeks the next one is added, but only while the target is on pace: a target
/// behind pace keeps its current habits until it catches up, so nobody is handed more while struggling.
enum AgesCoach {
    static let weeksPerHabit = 4

    /// A factor's habits, in the order they are added.
    static func habits(_ key: String) -> [String] {
        switch key {
        case "steps": [
            String(localized: "Walk for 10 minutes after lunch and after dinner."),
            String(localized: "Walk short trips and take the stairs."),
            String(localized: "Add one long walk of 30 to 45 minutes at the weekend."),
        ]
        case "sleep": [
            String(localized: "Turn the lights out 15 minutes earlier than last week, and keep the same wake time."),
            String(localized: "No caffeine in the 8 hours before bed."),
            String(localized: "Keep the bedroom dark and cool, and the phone out of reach."),
        ]
        case "consistency": [
            String(localized: "Wake at the same time every day, weekends too, within 30 minutes."),
            String(localized: "Get 10 minutes of daylight within an hour of waking."),
            String(localized: "Go to bed within 30 minutes of the same time each night."),
        ]
        case "rhr": [
            String(localized: "Three easy 30-minute sessions: brisk walking, cycling or swimming at a pace where you can still talk."),
            String(localized: "No alcohol on weeknights."),
            String(localized: "Make two of the sessions 45 minutes."),
        ]
        case "hrv": [
            String(localized: "No alcohol in the evening."),
            String(localized: "Three easy 30-minute aerobic sessions."),
            String(localized: "Finish hard training and big meals at least 3 hours before bed."),
        ]
        case "vo2max": [
            String(localized: "One interval session: 4 hard minutes, then 3 easy, 4 times. Hard means you can't talk."),
            String(localized: "Make it two interval sessions, with an easy day between."),
            String(localized: "Add one long easy session of 45 minutes or more."),
        ]
        case "waist", "bodyfat": [
            String(localized: "Walk every day, and have protein at every meal."),
            String(localized: "Two 30-minute strength sessions: squats, push-ups and rows."),
            String(localized: "Make portions a little smaller, and skip sugary drinks and late snacks."),
        ]
        default: []
        }
    }

    /// How many habits this week asks for: one, plus one every four weeks while on pace. Behind pace, the
    /// newest one waits.
    static func unlocked(_ key: String, weeksIn: Double, onPace: Bool) -> Int {
        let all = habits(key).count
        guard all > 0 else { return 0 }
        let earned = 1 + Int(max(0, weeksIn)) / weeksPerHabit
        return min(all, onPace ? earned : max(1, earned - 1))
    }

    /// This week's habits.
    static func thisWeek(_ key: String, weeksIn: Double, onPace: Bool) -> [String] {
        Array(habits(key).prefix(unlocked(key, weeksIn: weeksIn, onPace: onPace)))
    }

    /// Weeks until the next habit is added; nil once every habit is in, or while behind pace.
    static func weeksToNext(_ key: String, weeksIn: Double, onPace: Bool) -> Int? {
        guard onPace, unlocked(key, weeksIn: weeksIn, onPace: onPace) < habits(key).count else { return nil }
        return weeksPerHabit - Int(max(0, weeksIn)) % weeksPerHabit
    }

    /// When the number usually starts to answer, so a slow week is not read as failure.
    static func expect(_ key: String) -> String? {
        switch key {
        case "steps": String(localized: "Steps answer within days.")
        case "sleep": String(localized: "Sleep length answers within one to two weeks.")
        case "consistency": String(localized: "Regularity shows within one to two weeks.")
        case "rhr": String(localized: "Resting heart rate falls slowly, over weeks of steady easy cardio.")
        case "hrv": String(localized: "HRV rises slowly, over months, not days.")
        case "vo2max": String(localized: "Most of the gain comes in the first 8 to 12 weeks. Some people respond slowly.")
        case "waist", "bodyfat": String(localized: "Judge it by the monthly trend. Single readings jump around.")
        default: nil
        }
    }
}
