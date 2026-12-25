#if os(iOS)
import Foundation
import StrandAnalytics

// MARK: - Sober: the words of its notices (23 Dec 2026)
//
// `shared` is what a lock screen shows unless the wearer asks for more: no line names a habit, a count of days, being
// sober or a slip. `named` speaks for one habit and is used only with "Show details". There are enough shared lines for a
// fortnight of days, since a line rests that long (`SoberNoticePlan.freshDays`). The new words are in five languages.

enum NoopSoberNoticeText {
    typealias Pool = SoberNoticePlan.Pool

    static func shared(_ pool: Pool) -> [String] {
        switch pool {
        case .after: [
            String(localized: "A new day. Aura is here if you want it."),
            String(localized: "Today is open."),
            String(localized: "Be kind to yourself this morning."),
            String(localized: "Start small today. One thing is enough."),
            String(localized: "Good to have you here. Take today slowly."),
            String(localized: "Someone to talk to is one tap away."),
            String(localized: "Some water, some air, then the day."),
        ]
        case .hard: [
            String(localized: "A good moment to slow down. Your plan is ready."),
            String(localized: "Pause for a minute. Aura is here."),
            String(localized: "Take a slow breath before the next hours."),
            String(localized: "A good time for fresh air."),
            String(localized: "What would do you good in the next hour?"),
            String(localized: "Look at your plan for a moment."),
            String(localized: "The next hours are easier with a plan."),
            String(localized: "Time for something good for you."),
            String(localized: "Slow is fine. Take the next hour gently."),
            String(localized: "Is there someone you would like to call now?"),
            String(localized: "A short walk fits well now."),
            String(localized: "Two quiet minutes now, if you like."),
            String(localized: "Something that helps is one tap away."),
            String(localized: "The next hour is yours. How will you spend it?"),
        ]
        case .chip: [
            String(localized: "Something new is waiting. Open Aura when you have a minute."),
            String(localized: "Aura has something for you."),
            String(localized: "Something is ready for you in Aura."),
            String(localized: "A good moment to open Aura."),
            String(localized: "You have earned a minute for yourself."),
            String(localized: "Take a look. It is yours."),
        ]
        case .planned: [
            String(localized: "You made a plan for later. Have a look."),
            String(localized: "Your plan for today begins soon."),
            String(localized: "What you planned is close."),
            String(localized: "A note from you about later today."),
            String(localized: "You decided early. Here is your plan again."),
            String(localized: "Look at your plan before you go."),
            String(localized: "Still the same plan for today?"),
            String(localized: "The number you set is in Aura."),
            String(localized: "Your plan was made in time. Take it with you."),
            String(localized: "Later is almost here. Your plan is ready."),
            String(localized: "Have a quick look at today's plan."),
            String(localized: "You know how today goes. It is written down."),
            String(localized: "Keep your plan near for the next hours."),
            String(localized: "Your choice for today is in Aura."),
        ]
        case .morning: [
            String(localized: "Good morning. One tap for today."),
            String(localized: "A new morning. How do you want today to go?"),
            String(localized: "A quiet minute before the day begins."),
            String(localized: "Good morning. Your plan for today is here."),
            String(localized: "The day is open. Start it your way."),
            String(localized: "One small thing first, then the day."),
            String(localized: "What would make today a good one?"),
            String(localized: "Take a breath. Then choose today."),
            String(localized: "Good morning. Aura is ready when you are."),
            String(localized: "A few seconds now can steady the day."),
            String(localized: "How does this morning find you?"),
            String(localized: "Today is yours. Say how it starts."),
            String(localized: "Good morning. A short question is waiting."),
            String(localized: "The first minute of the day is a good one to start with."),
        ]
        case .evening: [
            String(localized: "How was today?"),
            String(localized: "The day is nearly done. How was it?"),
            String(localized: "One tap before the evening ends."),
            String(localized: "Easy, okay or hard: how was the day?"),
            String(localized: "A quiet minute for today."),
            String(localized: "Good evening. What stayed with you today?"),
            String(localized: "Put the day down for tonight."),
            String(localized: "What went well today?"),
            String(localized: "One line about today, if you like."),
            String(localized: "Before you sleep, how did the day go?"),
            String(localized: "Evening. A short look at the day."),
            String(localized: "Today is worth a minute."),
            String(localized: "How do you feel at the end of the day?"),
            String(localized: "Close the day with one tap."),
        ]
        case .weekly: [
            String(localized: "Your week is ready."),
            String(localized: "A look at your week is waiting."),
            String(localized: "How did the week go? See it in Aura."),
        ]
        case .check: [
            String(localized: "Checking in, as you asked."),
            String(localized: "How is it now?"),
            String(localized: "Twenty minutes later. How are you?"),
            String(localized: "Aura is back, as you asked."),
        ]
        case .first: [
            String(localized: "Day by day. A short note is ready."),
            String(localized: "A short note for today is in Aura."),
            String(localized: "Something small to try today."),
            String(localized: "One tip for today is ready."),
            String(localized: "Today's note is here."),
            String(localized: "Take one small step today."),
            String(localized: "A few words for today, when you like."),
        ]
        }
    }

    /// One habit's lines, the ones the page itself uses first. A pack has none of its own for a chip, a planned day, the week
    /// or a check: those stay as they are.
    static func named(_ pack: SoberPack) -> [Pool: [String]] {
        [.morning: [pack.promise] + mornings(pack), .hard: [pack.beforeHardHour] + hardHours(pack),
         .evening: [pack.eveningQuestion] + evenings(pack), .after: [pack.dayAfter], .first: pack.firstDays]
    }

    private static func mornings(_ pack: SoberPack) -> [String] {
        switch pack {
        case .smoking: [
            String(localized: "Fresh air first this morning."),
            String(localized: "Today, my hands find something else to do."),
            String(localized: "Today, no cigarette with the coffee."),
        ]
        case .alcohol: [
            String(localized: "Today, something good without alcohol in my glass."),
            String(localized: "Tomorrow, I want to wake up rested."),
            String(localized: "Today, I say no thanks to a drink."),
        ]
        case .vaping: [
            String(localized: "Today, the device stays away."),
            String(localized: "This morning starts without a vape."),
            String(localized: "Today, I breathe plain air."),
        ]
        case .cannabis: [
            String(localized: "Today, my evening gets something new."),
            String(localized: "Today, without cannabis."),
            String(localized: "This morning is mine, and so is tonight."),
        ]
        case .gambling: [
            String(localized: "Today, my money stays with me."),
            String(localized: "Today, no betting app."),
            String(localized: "Today, I leave the odds alone."),
        ]
        case .porn: [
            String(localized: "Today, the phone stays out of the bedroom."),
            String(localized: "Today, I choose what I look at."),
            String(localized: "Today, I go to bed without the phone."),
        ]
        case .phone: [
            String(localized: "Today, breakfast without the phone."),
            String(localized: "Today, the first hour is mine."),
            String(localized: "Today, I look up more often."),
        ]
        case .sugar: [
            String(localized: "Today, something filling for breakfast."),
            String(localized: "Today, fruit when I want something sweet."),
            String(localized: "Today, I read the label first."),
        ]
        case .caffeine: [
            String(localized: "Today, water first."),
            String(localized: "Today, I wake up with daylight."),
            String(localized: "Today, a short walk in place of the first cup."),
        ]
        case .drugs: [
            String(localized: "Today, I stay near people I trust."),
            String(localized: "Today, I eat, rest and take it slowly."),
            String(localized: "Today, I choose where I go."),
        ]
        case .general: [
            String(localized: "Today, I do it the way I decided."),
            String(localized: "Today, one choice at a time."),
            String(localized: "Today, I remember why I started."),
        ]
        }
    }

    private static func hardHours(_ pack: SoberPack) -> [String] {
        switch pack {
        case .smoking: [
            String(localized: "Gum, water, a short walk. Which one now?"),
            String(localized: "Step outside without a cigarette."),
            String(localized: "Put the lighter out of reach for the next hours."),
        ]
        case .alcohol: [
            String(localized: "Put something cold without alcohol in the fridge now."),
            String(localized: "Dinner first, then see what the evening brings."),
            String(localized: "Choose tonight's drink now, one without alcohol."),
        ]
        case .vaping: [
            String(localized: "Give your hands something to do for the next hour."),
            String(localized: "Gum or water now, and the device far away."),
            String(localized: "Take your break outside, without a vape."),
        ]
        case .cannabis: [
            String(localized: "Plan something for your hands and head tonight."),
            String(localized: "A shower, a walk, a call. Which one now?"),
            String(localized: "Put it out of reach before the evening."),
        ]
        case .gambling: [
            String(localized: "Give your card to someone for the evening."),
            String(localized: "Put the phone away during the match."),
            String(localized: "A walk now costs nothing."),
        ]
        case .porn: [
            String(localized: "Leave the door open for the next hours."),
            String(localized: "Go where other people are for a while."),
            String(localized: "Stand up and do something with your hands."),
        ]
        case .phone: [
            String(localized: "Put the phone in a drawer for an hour."),
            String(localized: "What would you do now without a screen?"),
            String(localized: "Read a page before you open an app."),
        ]
        case .sugar: [
            String(localized: "Have some nuts or yoghurt ready now."),
            String(localized: "A cup of tea first, then decide."),
            String(localized: "A glass of water before you open the cupboard."),
        ]
        case .caffeine: [
            String(localized: "Stretch for two minutes. That is a break too."),
            String(localized: "A decaf or a tea without caffeine now?"),
            String(localized: "Step into daylight for a few minutes."),
        ]
        case .drugs: [
            String(localized: "Go where you feel safe for the next hours."),
            String(localized: "Call the person you trust now."),
            String(localized: "Leave the place if it gets hard."),
        ]
        case .general: [
            String(localized: "Remember why you started."),
            String(localized: "Do something else for the next ten minutes."),
            String(localized: "Change the room for a while."),
        ]
        }
    }

    private static func evenings(_ pack: SoberPack) -> [String] {
        switch pack {
        case .smoking: [
            String(localized: "No cigarettes today. How did it feel?"),
            String(localized: "A smoke-free day. What helped?"),
        ]
        case .alcohol: [
            String(localized: "No alcohol today. How was the evening?"),
            String(localized: "An evening without alcohol. What helped?"),
        ]
        case .vaping: [
            String(localized: "No vape today. How did it feel?"),
            String(localized: "A day without vaping. What helped?"),
        ]
        case .cannabis: [
            String(localized: "An evening without cannabis. How was it?"),
            String(localized: "No cannabis today. What helped?"),
        ]
        case .gambling: [
            String(localized: "A day without a bet. What helped?"),
            String(localized: "Your money stayed with you today. How was it?"),
        ]
        case .porn: [
            String(localized: "A day without it. What helped?"),
            String(localized: "Which hour was the hardest today?"),
        ]
        case .phone: [
            String(localized: "What did you do with your time today?"),
            String(localized: "Which hour without the phone was the best?"),
        ]
        case .sugar: [
            String(localized: "A day without added sugar. How was it?"),
            String(localized: "What did you eat today that felt good?"),
        ]
        case .caffeine: [
            String(localized: "A day without caffeine. How was it?"),
            String(localized: "How tired are you tonight?"),
        ]
        case .drugs: [
            String(localized: "You are through today. What helped?"),
            String(localized: "A day without it. Who was with you?"),
        ]
        case .general: [
            String(localized: "What made today easier?"),
            String(localized: "What do you want to keep from today?"),
        ]
        }
    }
}
#endif
