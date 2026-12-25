#if os(iOS)
import SwiftUI

// MARK: - Sober: the words of each pack (23 Dec 2026)
//
// Plain things to do and say, for one habit each. Nothing here is a health claim: those are in `NoopSoberFacts` with their
// sources. No line calls a person anything, says what they must do, or speaks of failing.

extension SoberPack {

    /// The morning's promise, in the wearer's own voice.
    var promise: String {
        switch self {
        case .smoking: String(localized: "Today, I don't smoke.")
        case .alcohol: String(localized: "Today, I don't drink.")
        case .vaping: String(localized: "Today, I don't vape.")
        case .cannabis, .drugs: String(localized: "Today, I stay off it.")
        case .gambling: String(localized: "Today, I don't bet.")
        case .porn: String(localized: "Today, I leave it alone.")
        case .phone: String(localized: "Today, I choose when I look.")
        case .sugar: String(localized: "Today, I skip the added sugar.")
        case .caffeine: String(localized: "Today, no caffeine.")
        case .general: String(localized: "Today, I keep my word to myself.")
        }
    }

    /// Before the hard hour and during it.
    var beforeHardHour: String {
        switch self {
        case .smoking: String(localized: "Usually about now. Keep your hands busy.")
        case .alcohol: String(localized: "The next hours are your usual ones. What will you pour instead?")
        case .vaping: String(localized: "About your usual time. Leave it in the other room.")
        case .cannabis: String(localized: "Your usual hour is close. What else could tonight be?")
        case .gambling: String(localized: "Your usual hour is close. Log out before it starts.")
        case .porn: String(localized: "Your usual hour is close. Charge the phone in another room.")
        case .phone: String(localized: "This is when you usually scroll. Put it across the room.")
        case .sugar: String(localized: "Your usual hour is close. Eat something real first.")
        case .caffeine: String(localized: "Your usual cup is about now. Water and daylight first.")
        case .drugs: String(localized: "Your usual hour is close. Who could you be with?")
        case .general: String(localized: "Your usual hour is close. Your plan is ready.")
        }
    }

    /// The evening's question.
    var eveningQuestion: String {
        switch self {
        case .smoking: String(localized: "A day without smoke. How was it?")
        case .alcohol: String(localized: "An evening without a drink. How was it?")
        case .vaping: String(localized: "A day without it. How was it?")
        case .cannabis: String(localized: "How did tonight go without it?")
        case .gambling: String(localized: "No bets today. How was it?")
        case .porn, .general: String(localized: "How was today?")
        case .phone: String(localized: "More of today was yours. How was it?")
        case .sugar: String(localized: "How did today go?")
        case .caffeine: String(localized: "How was your energy today?")
        case .drugs: String(localized: "You are through today. How was it?")
        }
    }

    /// The morning after a slip.
    var dayAfter: String {
        switch self {
        case .smoking: String(localized: "One cigarette yesterday. It does not have to be two.")
        case .alcohol: String(localized: "Yesterday had a drink in it. Today is open.")
        case .vaping, .sugar: String(localized: "You had some yesterday. Today is open.")
        case .cannabis: String(localized: "You had some yesterday. Tonight is a new one.")
        case .gambling: String(localized: "Yesterday cost something. No need to win it back.")
        case .porn: String(localized: "It happened yesterday. Nothing else has to follow.")
        case .phone: String(localized: "Yesterday got away from you. Today is open.")
        case .caffeine: String(localized: "A cup yesterday. Today is open.")
        case .drugs: String(localized: "You used yesterday. Your tolerance may be lower now. Help is one tap away.")
        case .general: String(localized: "It happened yesterday. Today is open.")
        }
    }

    /// One thing to do before the start.
    var startLine: String {
        switch self {
        case .smoking: String(localized: "Throw out the last pack, and the lighter with it.")
        case .alcohol: String(localized: "Move what is left out of the house before the first evening.")
        case .vaping: String(localized: "Give the device away before you begin.")
        case .cannabis: String(localized: "Clear out what is left, papers too.")
        case .gambling: String(localized: "Let someone you trust hold the card for a while.")
        case .porn: String(localized: "Decide where the phone sleeps. Another room works well.")
        case .phone: String(localized: "Pick the hour of the day you want back first.")
        case .sugar: String(localized: "Eat before you go shopping.")
        case .caffeine: String(localized: "Step down cup by cup first, if you like. Both ways count.")
        case .drugs: String(localized: "Tell one person you trust today.")
        case .general: String(localized: "Write down when it usually happens. That is half a plan.")
        }
    }

    /// One thing to do right after a slip.
    var slipLine: String {
        switch self {
        case .smoking: String(localized: "Put the rest of the pack under the tap.")
        case .alcohol: String(localized: "Drink water and eat something before you sleep.")
        case .vaping: String(localized: "Put the device out of the room now.")
        case .cannabis: String(localized: "Put the rest away and get some air.")
        case .gambling: String(localized: "Close the app. The evening is still yours.")
        case .porn: String(localized: "Close it, stand up, wash your face. The day goes on.")
        case .phone: String(localized: "Put it down now. The next hour is yours.")
        case .sugar: String(localized: "Make the next meal a real one.")
        case .caffeine: String(localized: "Switch to water for the rest of the day.")
        case .drugs: String(localized: "Stay near someone tonight.")
        case .general: String(localized: "One thing happened. The next hour is open.")
        }
    }

    /// A note for each of the first days: seven for a full pack, three for a light one.
    var firstDays: [String] {
        switch self {
        case .smoking: [
            String(localized: "Day one. Put the lighters and ashtrays out of sight."),
            String(localized: "Have your first coffee in a different spot."),
            String(localized: "Keep gum or a pen in every pocket."),
            String(localized: "Change the route that passes the shop."),
            String(localized: "Air out one room and one jacket."),
            String(localized: "When you would step out for a smoke, step out for air."),
            String(localized: "A week. Put what it did not cost somewhere you can see it."),
        ]
        case .alcohol: [
            String(localized: "Day one. Decide now what is in your glass tonight."),
            String(localized: "Have a cold drink you like ready before the evening."),
            String(localized: "Tell one person what you are doing."),
            String(localized: "Going out? Choose your first order before you get there."),
            String(localized: "Put something good in the place of the usual drink: a bath, a film, a late walk."),
            String(localized: "Write down one thing that was easier this week."),
            String(localized: "A week of evenings. Which one was the easiest?"),
        ]
        case .vaping: [
            String(localized: "Day one. The charger goes too."),
            String(localized: "Choose what your hands do in the first half hour of the day."),
            String(localized: "Put gum where the device used to lie."),
            String(localized: "Notice where you always used it. Change one of those spots."),
            String(localized: "Tell a friend who vapes what you are doing."),
            String(localized: "Take your break outside, hands in your pockets."),
            String(localized: "A week. Which hour was the hardest? Set it in Aura."),
        ]
        case .cannabis: [
            String(localized: "Day one. Decide what fills the usual hour."),
            String(localized: "Make the bedroom cool and dark tonight."),
            String(localized: "Eat at set times, even without much appetite."),
            String(localized: "See a friend somewhere it is not around."),
            String(localized: "Move until you sweat a little."),
            String(localized: "Open the windows and wash what smells of it."),
            String(localized: "A week. Write down how you sleep now, to compare later."),
        ]
        case .gambling: [
            String(localized: "Day one. Log out everywhere."),
            String(localized: "Ask your bank if it can block gambling payments."),
            String(localized: "Turn off betting notices on your phone."),
            String(localized: "Pay one bill this week that has been waiting."),
            String(localized: "Tell one person the real number."),
            String(localized: "Plan payday before it comes: who holds the card?"),
            String(localized: "A week without a bet. Put part of that money away."),
        ]
        case .porn: [
            String(localized: "Day one. Choose where the phone sleeps tonight."),
            String(localized: "Clear the tabs and the history."),
            String(localized: "Go to bed when you are tired."),
            String(localized: "Use the computer where others can walk in."),
            String(localized: "Plan something with people this evening."),
            String(localized: "Notice what came just before the last urge."),
            String(localized: "A week. What did you do with the time?"),
        ]
        case .phone: [
            String(localized: "Day one. Take one app off the first screen."),
            String(localized: "Charge it outside the bedroom."),
            String(localized: "Turn off every notice that is not from a person."),
            String(localized: "Leave it at home for one errand."),
            String(localized: "Eat one meal without it on the table."),
            String(localized: "Choose one hour when it stays in a drawer."),
            String(localized: "A week. Which app did you not miss?"),
        ]
        case .sugar: [
            String(localized: "Day one. Put fruit where the sweets were."),
            String(localized: "Read one label today."),
            String(localized: "Drink something warm after dinner."),
        ]
        case .caffeine: [
            String(localized: "Day one. Drink water before anything warm."),
            String(localized: "Go to bed half an hour earlier."),
            String(localized: "Take a short walk at your usual coffee time."),
        ]
        case .drugs: [
            String(localized: "Day one. Stay near someone you trust."),
            String(localized: "Eat, drink water, rest. That is enough for today."),
            String(localized: "Save the number you would call at night."),
        ]
        case .general: [
            String(localized: "Day one. Write down when it usually happens."),
            String(localized: "Decide what you do in that moment instead."),
            String(localized: "Tell one person what you are doing."),
        ]
        }
    }

    /// What helps in an urge, most fitting first.
    var urgeHelp: [NoopSoberHelp] {
        switch self {
        case .smoking: [.pen, .teeth, .step, .water, .walk, .gum]
        case .alcohol: [.pour, .leave, .eat, .walk, .call, .teeth]
        case .vaping: [.room, .gum, .water, .walk, .window, .call]
        case .cannabis: [.shower, .walk, .call, .snack, .reach, .leave]
        case .gambling: [.card, .logout, .call, .walk, .block, .other]
        case .porn: [.phoneaway, .stand, .cold, .people, .walk, .call]
        case .phone: [.down, .hands, .outside, .page, .near, .water]
        case .sugar: [.fruit, .protein, .tea, .teeth, .water, .walk]
        case .caffeine: [.water, .light, .walk, .decaf, .stretch, .rest]
        case .drugs: [.leave, .call, .food, .people, .walk, .shower]
        case .general: [.leave, .water, .walk, .call, .hands, .shower]
        }
    }

    /// Four of them: the first always, the rest in turn by the day, so the list stays short and never grows stale.
    func urgeHelp(on day: Int) -> [NoopSoberHelp] {
        let rest = Array(urgeHelp.dropFirst())
        return [urgeHelp[0]] + (0..<3).map { rest[(day + $0) % rest.count] }
    }

    /// Habits that live on a phone or in the hand: the breath leads by touch, with the phone put down.
    var leadsByTouch: Bool { [.porn, .phone, .vaping].contains(self) }

    /// Drunk, smoked, eaten or swallowed. Not known for a habit in the wearer's own words.
    var isTakenIn: Bool { ![.gambling, .porn, .phone, .general].contains(self) }

    var tint: Color {
        switch self {
        case .alcohol: DetoxLog.Target.kind(.alcohol).tint
        case .smoking: DetoxLog.Target.kind(.smoking).tint
        case .sugar: DetoxLog.Target.kind(.sugar).tint
        case .caffeine: DetoxLog.Target.kind(.caffeine).tint
        case .drugs: DetoxLog.Target.kind(.drugs).tint
        case .vaping: Color(hex: 0x8FD3E8)
        case .gambling: Color(hex: 0xF0B95B)
        case .porn: Color(hex: 0xF29C8E)
        case .phone: Color(hex: 0x7FB2FF)
        case .cannabis, .general: NoopIntakeTone.detox
        }
    }
}

/// One thing to do in an urge.
enum NoopSoberHelp: String, CaseIterable, Identifiable {
    case leave, water, walk, call, pour, eat, teeth, pen, step, gum, room, window, shower, snack, reach, card, logout, block, other, phoneaway, stand, cold, people, down, hands, outside, page, near, fruit, protein, tea, light, decaf, stretch, rest, food
    var id: String { rawValue }

    var text: String {
        switch self {
        case .leave: String(localized: "Leave the place you are in.")
        case .water: String(localized: "Drink a glass of water, slowly.")
        case .walk: String(localized: "Walk for ten minutes.")
        case .call: String(localized: "Call someone and talk about anything.")
        case .pour: String(localized: "Pour something cold without alcohol.")
        case .eat: String(localized: "Eat something filling.")
        case .teeth: String(localized: "Brush your teeth.")
        case .pen: String(localized: "Hold a pen. Keep your hands busy.")
        case .step: String(localized: "Step away from people who smoke.")
        case .gum: String(localized: "Chew some gum.")
        case .room: String(localized: "Put it in another room.")
        case .window: String(localized: "Open a window and stand there a while.")
        case .shower: String(localized: "Take a shower.")
        case .snack: String(localized: "Make a snack.")
        case .reach: String(localized: "Put it out of your reach.")
        case .card: String(localized: "Hand your card to someone you trust.")
        case .logout: String(localized: "Log out and delete the app.")
        case .block: String(localized: "Ask the site to lock you out.")
        case .other: String(localized: "Do one thing that has nothing to do with money.")
        case .phoneaway: String(localized: "Leave the phone in another room.")
        case .stand: String(localized: "Stand up and go to another room.")
        case .cold: String(localized: "Splash cold water on your face.")
        case .people: String(localized: "Go where other people are.")
        case .down: String(localized: "Put it face down across the room.")
        case .hands: String(localized: "Do one thing with your hands.")
        case .outside: String(localized: "Go outside without it.")
        case .page: String(localized: "Read one page of a book.")
        case .near: String(localized: "Talk to the person nearest to you.")
        case .fruit: String(localized: "Eat a piece of fruit.")
        case .protein: String(localized: "Eat something with protein.")
        case .tea: String(localized: "Make a cup of tea.")
        case .light: String(localized: "Stand in daylight for a few minutes.")
        case .decaf: String(localized: "Have a decaf.")
        case .stretch: String(localized: "Stretch for two minutes.")
        case .rest: String(localized: "Lie down for ten minutes.")
        case .food: String(localized: "Eat something and drink water.")
        }
    }

    var symbol: String {
        switch self {
        case .leave: "door.left.hand.open"
        case .water, .cold: "drop.fill"
        case .walk: "figure.walk"
        case .call: "phone.fill"
        case .pour, .tea: "mug.fill"
        case .eat, .snack, .protein, .food: "fork.knife"
        case .teeth: "mouth.fill"
        case .pen: "pencil"
        case .step: "figure.walk.departure"
        case .gum: "circle.grid.2x2.fill"
        case .room: "arrow.right.square.fill"
        case .window: "wind"
        case .shower: "shower.fill"
        case .reach: "hand.raised.fill"
        case .card: "creditcard.fill"
        case .logout: "xmark.app.fill"
        case .block: "lock.fill"
        case .other, .hands: "hands.sparkles.fill"
        case .phoneaway, .down: "iphone.slash"
        case .stand: "figure.stand"
        case .people: "person.2.fill"
        case .outside, .light: "sun.max.fill"
        case .page: "book.fill"
        case .near: "bubble.left.fill"
        case .fruit: "carrot.fill"
        case .decaf: "cup.and.saucer.fill"
        case .stretch: "figure.flexibility"
        case .rest: "bed.double.fill"
        }
    }
}
#endif
