import SwiftUI
import StrandDesign
import WhoopProtocol

/// Aura's release sheet. The highlights are fixed product copy for the current build, each with the
/// way to it; the history beneath them is always rendered from `AppChangelog`, which remains the single
/// source of truth for version, date and release-entry text.
struct WhatsNewView: View {
    enum Presentation {
        case bump
        case bell
    }

    let presentation: Presentation
    let onClose: () -> Void
    /// Takes the wearer to a highlight's screen. Without it, the highlights have no Find it.
    var onFind: ((NoopRoute) -> Void)? = nil

    init(presentation: Presentation = .bump, onClose: @escaping () -> Void, onFind: ((NoopRoute) -> Void)? = nil) {
        self.presentation = presentation
        self.onClose = onClose
        self.onFind = onFind
    }

    /// One new thing: what it is, in a line, and where it lives.
    private struct Highlight {
        let icon: ReleaseReadingIcon
        let title: String
        let detail: String
        /// The big ones carry a star.
        var star = false
        #if os(iOS)
        var symbol = ""
        var tint: UInt32 = 0
        var find: NoopRoute? = nil
        /// Aura's own picture on the tile, in place of the symbol. The GitHub notes keep the symbol.
        var art: NoopWhatsNewArt? = nil
        #endif
    }

    private static let highlights: [Highlight] = [
        Highlight(icon: .companion, title: "Aura now has themes", detail: "Choose from 14 looks for the whole app. Pages you arranged can stay as they are.", star: true, symbol: "paintpalette.fill", tint: 0xB3A8FF, find: .settingsLook),
        Highlight(icon: .streak, title: "One page for you", detail: "Your devices, streak, medals, records and looks, all on the new You page.", star: true, symbol: "person.crop.circle.fill", tint: 0xF2B45C, find: .youPage, art: .trophies),
        Highlight(icon: .companion, title: "Sober, all grown up", detail: "Count the days, ride out an urge, and earn a chip for every milestone.", star: true, symbol: "leaf.fill", tint: 0x7FE3A0, find: .sober),
        Highlight(icon: .sync, title: "Your cycle", detail: "Your phase, the next period as a window, and what your body does in each.", symbol: "circle.dashed", tint: 0xFF8FA8, find: .settingsYou),
        Highlight(icon: .sync, title: "Today, your way", detail: "Add cards from other pages. If your Today has three circles, choose what they show.", symbol: "square.grid.2x2.fill", tint: 0x6FB8FF, find: .today),
        Highlight(icon: .sync, title: "A meal plan for today", detail: "Meals that fit your targets and what you leave out, with a shopping list.", symbol: "fork.knife", tint: 0xFFB067, find: .mealPlan),
        Highlight(icon: .fitness, title: "Steps that fit you", detail: "On WHOOP 5.0 and MG, say where you wear it. Aura checks the count against your iPhone.", symbol: "shoeprints.fill", tint: 0x8FD4F7, find: .settingsStrap),
        Highlight(icon: .fitness, title: "Tally everywhere", detail: "Log reps from a widget, Control Center or Siri, with a daily target.", symbol: "plusminus.circle.fill", tint: 0xFF8A5B, find: .fitness)
    ]

    /// The highlights' English titles and details, each a catalog key (`WhatsNewLocalizationTests`).
    static var highlightTexts: [String] { highlights.flatMap { [$0.title, $0.detail] } }

    /// What each release since x.y.0 changed, newest first, as plain lines under group headings: everything
    /// that changed, below the icon rows above; every release has both since 6 Dec 2026.
    /// Written per release.
    static let patchNotes: [(version: String, groups: [(title: String, lines: [String])])] = [
        ("12.4.0", [
            ("Themes", [
                "14 themes: Aura, Dials, Donuts, Glance, Glow, Outline, Neon, Halo, Forest, Volt, Clay, Flare, Grain and Summit. Choose one in Settings › Look and feel › Theme.",
                "Aura keeps the look you have. If the first header on your Today is Dials, Donuts or Glance, you start in that theme. If you gave pages a look of their own, Aura asks: change everything, or keep your customized pages.",
                "Cards and their order stay on every page you arranged. On other pages a theme can bring a card or an order of its own. On a page you arranged, find those cards in Edit page › Add section while that theme is on.",
                "Halo shows what stood out last night.",
                "Volt sets your recovery against your strain, for the week and the month.",
                "Clay counts down to a day you name, such as a race, and starts a breath with one tap on Stress.",
                "Summit has a twenty-week score calendar, and twelve weeks of training and sleep.",
                "Flare shows why you got this score, six readings and muscular load.",
                "Grain shows your steps, exercise and energy so far today.",
                "In Glance, tap a measure on Trends to open its week in place. Tap again for its full page.",
                "New to Aura? Choose your theme during setup.",
                "Most themes have their own background and turn the weather sky off. Turn it on again in Settings › Look and feel › Weather sky.",
                "Sleep, Recovery and Strain can have a dotted header. Add it in Edit page.",
                "Settings has its own drawn icons.",
            ]),
            ("You", [
                "Tap your battery on Today, or your name in Settings, to open You.",
                "You shows your level, your body age and a drawing of your own band.",
                "What moved: the strap page is now You › your strap. Profile is You › your name. Progress is You itself, and Records is You › Highlights.",
                "Your level grows with every day you ever wore a band.",
                "Highlights shows your bests for one month, three months or all time.",
                "Moments makes a recap of last month to share.",
                "Your streak and its pause are on You. Hide the streak in Settings › Fitness › Wear streak. Your days and chests are kept.",
            ]),
            ("Medals, chests and looks", [
                "Medals are 3D. Drag one to turn it, tap to see the back. The page stays still.",
                "Every sport has its own medal, in five tiers. Tiers are now called I to V.",
                "All rewards are in one place. Medals show what you did, chests give looks, and everything you won stays yours.",
                "Pick one weekly quest as your focus and earn stamps. Stamps bring chests.",
                "Chests have a new look. Lift the lid with your finger, and see the look where it is used.",
                "New looks to win: eight backgrounds and three strap weaves, for active days in any sport, good nights or recovered days. Find them in You › Looks.",
                "With the weather sky on, a background you won and chose is the landscape on Today. It changes with day, night and rain.",
                "Finish your first focus of a season to win that season's background.",
                "Chests no longer give orb colours. If you own one, you keep it.",
                "The Big Days trophy now says Strain, as the rest of Aura does.",
                "Turn medals and trophies off in Settings › Fitness.",
            ]),
            ("Sober", [
                "Detox is now Sober, on a page of its own. Counters you started go on. Start a counter for alcohol, nicotine, cannabis or any habit of your own. Find it on Today, or add it with Edit page.",
                "\"I have an urge\" opens a slow breath and stays with you until it passes.",
                "An urge stays on your Lock Screen for up to half an hour, with a button for when it has passed.",
                "Something for your hands: flick the dial and it spins, on its page and during an urge.",
                "Earn a chip for every milestone. Turn it, tilt it, and keep them all in your case.",
                "Share a chip as a card. It shows the count, never what you quit or why.",
                "Not ready to stop? Set a goal to cut down instead.",
                "A slip keeps your history. You choose what happens to the counter.",
                "Take a break from a counter or end it. Everything is kept, and you can bring it back.",
                "See what changed in your sleep and heart since you started.",
                "Looking back shows your urges by day and hour, and how your short nights and stress compare on those days.",
                "Enter what your habit costs, and see the money and time you get back.",
                "A counter's page also has research on some habits, and a link to find support.",
                "Sober notices come before your hard hours, when a chip is waiting and the day after a slip. You can add morning, evening and weekly notes. Choose them in Settings › Notifications › Sober notices.",
                "Aura can check on you 20 minutes after an urge.",
                "Lock it with Face ID. Today, widgets and notices then name no habit.",
                "Sober stays out of share cards unless you allow it.",
                "Widgets, a Control Center button, and \"Take a moment in Aura\" for Siri.",
                "Ask Siri \"How long have I been free in Aura\". It answers only when your phone is unlocked and Sober has no lock.",
            ]),
            ("Your cycle", [
                "Turn it on in You › your name › Cycle tracking. Log a period and Aura shows your phase and when the next one is likely, as a window of days.",
                "Log flow and symptoms each day, and bring your period history in from Apple Health.",
                "See how your sleep, heart and temperature move through your cycle.",
                "While tracking is on, Recovery no longer counts your normal cycle warmth against you.",
                "On hormonal birth control, Aura makes no forecast.",
            ]),
            ("Today and Timeline", [
                "Mornings are quieter: the New day screen no longer opens over Today. Medals and chests still come.",
                "On Today, Edit page › Add section can add up to 21 cards from Fitness, Nutrition, Sleep, Trends, Recovery and Strain, such as Routines and Meal plan.",
                "If your Today has three circles, hold one to show sleep, recovery, strain, energy, food score or stress there.",
                "Add section is new on every page: one row per topic, swiped sideways. What is already on the page has a tick.",
                "In Edit page, some cards have a Looks button. Tap it to swap the card for another look of the same thing.",
                "From 1 January, choose one thing to hold on to this year, such as full nights, training or water. Today shows how it goes, with a short look back each month.",
                "New cards: water behind pace, last coffee, before and after a workout, the evening log and winding down. Choose yours in Settings › Look and feel › Cards on Today.",
                "Cards follow when you wake and go to bed. Swipe one away three times in a row and it comes less often.",
                "The weigh-in card reads your scale.",
                "Plan something on the Timeline, then tap Done or In 10 min on the notice. Change one day of a repeating plan and leave the others.",
                "Set the day and time of anything you log, and change it later.",
                "Hold an entry › How often and when: your usual time, times a week and a chart.",
                "Everything Aura found in your numbers is kept, newest first. Open it from the overview on Today.",
                "The morning questions let you note what happened in the night, and ask once if yesterday has no notes.",
                "The Journal puts the items you use most first. What happened in the night has a group of its own.",
                "A Journal item you named after a sport, such as Yoga, is filled in when you do that workout.",
                "A finding from your Journal says when its data is weak, such as copied answers or always the same weekdays.",
            ]),
            ("Biscuit and Svea", [
                "Biscuit reacts on the tab bar: an umbrella before rain, a drink when you log one, a sweatband after a workout, a kind word on a hard day.",
                "Biscuit now stays on the tab bar. It no longer sits in Svea's chat and notes.",
                "Stroke Biscuit and it leans into your finger, and forgives you if it was cross. Both its eyes are now the same size.",
                "The Biscuit widget looks more worried as the evening goes on while your strap is off and your streak is open.",
                "Choose what it reacts to in Settings › AI › Make it yours. Biscuit is a beta: turn on the AI companion and Biscuit in Settings › AI first.",
                "Svea answers questions in Spanish, Russian and Georgian from the same data as in English. She no longer leaves an empty answer.",
                "Svea reads entries about a partner, sex or illness only if you allow it. This now holds on the Timeline and in every language of the app.",
                "Svea's notes on your pages start with a short verdict and show when they were written.",
                "Your question to Svea moves up from the box you typed it in.",
                "Svea works with the newest ChatGPT models on your OpenAI key.",
            ]),
            ("Sleep, recovery and energy", [
                "Naps on a night shift no longer start a new day. They lower the sleep you need right after the shift.",
                "Recovery tells you when your body drifts the wrong way for a week, even while the score looks fine.",
                "Setting an alarm says how much of tonight's sleep it costs.",
                "With an alarm set, every page shows the same bedtime, counted back from your alarm.",
                "Bedtime countdown: see how long until lights out, on the Lock Screen too. Turn it on in Settings › Notifications.",
                "Energy says when morning grogginess usually lifts, suggests a short nap after a short night, and can add today's peaks to your calendar.",
                "Unusual nights are marked on your charts with their likely cause.",
                "Sleep says when a night was read from heart rate alone and is an estimate.",
                "Choose how your night is drawn in Settings › Sleep › Sleep chart.",
                "Beat rhythm shows how evenly your heartbeats followed each other at night. It is not a medical test. Open it in Settings › About › Developer tools › Beat rhythm.",
            ]),
            ("Your strap", [
                "WHOOP 5.0 and MG: wrist, upper arm or somewhere else? Choose it in Settings › Devices › your strap › Steps and placement.",
                "Aura compares these straps with your iPhone and corrects a count that runs low. You can also check it yourself: walk 100 steps, three times.",
                "The same page can count past days again, where your strap's recordings are still complete.",
                "Hours your strap did not record are filled with your iPhone's steps.",
                "If a locked strap keeps its history, your steps for that day come from your iPhone when it counted more.",
                "WHOOP 4.0: live heart rate on the Lock Screen and in a recorded workout goes on while the phone is locked. It uses more of the strap's battery.",
                "Your strap no longer keeps sending live heart rate after you leave Aura when nothing needs it. That saves strap battery.",
                "If a WHOOP 5.0 or MG broadcasts your heart rate while the switch in Aura is off, its page tells you. Leave it on, or turn it off with one tap.",
                "A long sync shows how much is read, up to when, and the time left. Settings › Devices › your strap can also keep the screen on until it ends.",
                "Run a Shortcut when the strap comes off or goes back on, while Aura is open. Set it on the same page.",
                "The move reminder works again. If you had it on, you will hear from it: choose 45 or 60 minutes and your hours in Settings › Devices › your strap › Automations.",
                "From three days on, the low battery notice says how many days in a row you have worn your strap.",
                "A WHOOP 5.0 or MG keeps its exact name while it is disconnected.",
            ]),
            ("Fitbit and other wearables", [
                "With Google signed in, your Fitbit workouts come into Aura. VO2 max comes too, on days Apple Health has none. Connect in Settings › Devices.",
                "Setup finds your Fitbit over Bluetooth, for live heart rate and buzzes. Later, check the link or search again in Settings › Devices › your Fitbit › Bluetooth.",
                "Readings arrive without opening Aura.",
                "Your Fitbit can buzz for timers, rests, zones, breathing, your fasting goal and a reached run goal.",
                "Recovery from a Fitbit or another wearable shows how many of its first 14 nights it has.",
                "Svea can read today's heart rate from your Fitbit.",
                "The live HRV reading says why a Fitbit cannot start it.",
                "Aura says your device, not strap, when you wear a Fitbit.",
            ]),
            ("Fitness", [
                "Tally: widgets with +10, a Control Center button, Siri and a daily target. Weekly quests can include it when Goals is on in Settings › Fitness.",
                "A double tap on your strap can log your usual set of a Tally move. Choose it in Settings › Devices › your strap › Automations.",
                "Tally shows your push and pull sets over four weeks, next to your usual balance.",
                "Say a set out loud while you lift (\"80 for 8\"), and check it with one tap. It understands English, German, Spanish and Russian.",
                "The effort you say for a set (\"RPE 8\") shows under it. Tap it to change or remove it.",
                "Start a workout without choosing a sport. Aura asks what it was at the end.",
                "A workout recorded by several sources is now one entry, with the best figure from each. If they were two workouts, tap These are separate on its page.",
                "A finished workout says how it compares with your own history, such as your farthest run yet or the same lifts with less rest.",
                "A workout idea in the morning: your plan, the next routine in your rotation, or what fits your recovery. Turn it on in Settings › Notifications › Session offer.",
                "Guard by recovery: one tap in a live workout, and your strap buzzes when your heart rate leaves today's band.",
                "Muscle freshness names the muscles that are ready to train while others recover.",
                "Fitness tests: grip, dead hang, chair stands and balance.",
                "Program builder › Advanced: warm-ups, drop sets, supersets, a cool-down and exercises to leave out.",
                "Routines: circuits, a bench angle and a note. Exercises you skipped last time are offered again.",
                "Log a routine afterwards by typing its name, even misspelt. It keeps its name and its sets.",
                "22 new exercises for climbing.",
                "Skill ladders: an exercise page shows the easier and harder steps around a skill.",
                "Training volume by muscle, category or exercise, over any period.",
                "Each workout in the list shows its Strain on the sport icon.",
                "A full-screen timer you can read from across the room, with two race plans.",
                "A recorded workout has its own switch for the Lock Screen and Dynamic Island, apart from all-day heart rate: Settings › Fitness › Workout on the Lock Screen.",
                "Turn off the buzzes of workouts, breathing or the timer, each on its own: Settings › Fitness › Session buzzes.",
                "Hide the start and finish, or the whole map, of a single workout.",
                "Bringing in Hevy? Choose how pairs of dumbbells and warm-ups count.",
            ]),
            ("Nutrition and fasting", [
                "Meal plan picks your remaining meals for today from 46 recipes and your own. Keep a meal, swap it, or cook tomorrow's lunch too. Find it on Nutrition, or add it in Edit page. With an allergy, read every label.",
                "Import a whole recipe from text or a photo, read by the AI you connected. You check it before it is saved.",
                "Food search understands small typing mistakes.",
                "Find Food searches at once when you tap Return, and adds the amount you typed, such as \"2 bars\" or \"100g\".",
                "See how many different plants you ate this week, and how much was ultra-processed. Packaged food you logged with a barcode before this update counts too.",
                "A meal logged late ends your fast at the time you ate it.",
                "Fasting can follow Ramadan and the Orthodox and Catholic fasts.",
                "The nights card on Fasting counts both sides: nights in a fast and nights without.",
                "A hard workout adds its water to your goal.",
                "The water page says why beer counts for half and wine for nothing.",
                "Drinks from other apps show with their own time and kind. A copy of a drink you logged in Aura no longer counts twice.",
            ]),
            ("Health", [
                "Medicines: set your own times and get a reminder with a buzz on your strap. Set them in Settings › Notifications › Medicines.",
                "Medicine reminders are set a week ahead. If you do not open Aura, a last notice says when they pause.",
                "Your ages names your biggest lever this month.",
                "Your ages shows your real age, body age and blood age on one line.",
                "The VO2 max page is a ladder of seven steps for your age and sex, and says how far the next one is.",
                "VO2 max, resting heart rate, sleep and steps say why they matter, and what the next better range is for you.",
                "Smart scales: Aura asks when a weigh-in is more than 2.5 kg off, so a guest or a child stays out of your weight. A body scan can correct the scale's body fat reading.",
                "If the scale does not answer, type your weight. Aura also says when Bluetooth is not allowed.",
                "If you have used more than one strap, your highest heart rate counts them all.",
                "Smart scales: Aura now works out body values in a new way, so some may change a little with this update. Values a scale cannot really know stay empty.",
            ]),
            ("Apple Health", [
                "Send every heartbeat of the night to Apple Health: Settings › Your data › Apple Health.",
                "Food, drinks and caffeine have a switch of their own: Settings › Your data › Apple Health › Food and drinks.",
                "Days with an old weigh-in from Apple Health keep their steps, sleep and heart rate. Days that lost them get back what Aura still has.",
                "Delete a weigh-in in Apple Health and it goes from Aura too. If you delete all that Apple Health had for a recent day, Aura clears that day's Apple Health values too.",
                "If your copy of Aura was installed without Apple Health access, Settings › Your data › Apple Health now says why and what to do.",
            ]),
            ("Charts, sounds, units and widgets", [
                "Zoom into a chart and its scale stays in view. A gap says No data.",
                "Swipe up or down on a chart, the sleep bars or the water glass and the page scrolls. Slide sideways to read the chart. This works on exercise charts too.",
                "The line on a measure's chart takes the colour of the range each reading falls in.",
                "Trends › Compare signals asks questions worth asking, such as how late caffeine affects your recovery. It answers them from your own days.",
                "Show trends as a line or as bars in Settings › Trends and scores, and skin temperature in degrees or from your normal in Settings › Look and feel.",
                "Distance has its own unit, apart from weight: Settings › Look and feel › Distance.",
                "Touch sounds: soft sounds with the haptics. Off until you turn them on in Settings › Look and feel.",
                "Recovery, Sleep, Strain, Stress, Energy, Body age and HRV readiness each have a full page in Settings › About › How Aura works.",
                "Pages with no data yet say what will appear there, and when.",
                "Numbers on widgets roll when they change.",
                "VoiceOver reads the charts and plays them as sound. It also knows which cards open something.",
                "Small buttons are easier to hit.",
            ]),
            ("Notices, Siri and the name Aura", [
                "Notices you set a time for always come first, also in quiet hours: plans, supplements, medicines and Sober. Aura's own suggestions wait, so they no longer push yours out.",
                "Heart rate on the Lock Screen: when iOS stops it after about 8 hours, a silent notice says so. Tap it to start it again.",
                "When your strap wakes you, Aura now shows its silent \"Good morning\" notice.",
                "Today asks about a bedtime reminder on the first open, once your nights have loaded.",
                "The app, widgets, Siri answers, notices and shortcuts now go by the name Aura.",
                "Siri no longer answers to \"Sync and Health\" and \"Refresh Health Export\". Both are still in the Shortcuts app.",
            ]),
            ("Smoother and lighter", [
                "Motion you start with a finger runs at up to 120 frames a second on iPhones with a 120 Hz screen.",
                "Pages and sheets open without a fixed wait. A tap right after you slide along the tab bar counts.",
                "Pull a half-height sheet taller from anywhere on it.",
                "Past days open faster, and the page keeps the old day until the new one is ready. Stress opens on the day you came from.",
                "Nutrition and Fasting show your day without waiting for Apple Health.",
                "Sleep and Fitness open with their shape in place, and Today redraws less after a sync. The water page, a routine's progress and the Roadmap open without a jump too.",
                "Rain, snow and dots are drawn in the background, apart from the page.",
                "While your strap sends its history, more of the work runs in the background, apart from the page you are on.",
                "Aura reads only the days that changed in Apple Health.",
                "Past days are not scored again each night when nothing changed.",
                "A long workout adds only its new seconds, and widgets update only when their numbers do.",
                "Aura takes less space on your iPhone.",
            ]),
            ("Backups and your data", [
                "Aura reads the whole backup back before it counts it as done. Making one needs less free space.",
                "Backups and sleep reports check your free space first and say how much they need. A sleep report copies only the days you choose.",
                "The daily backup finishes when Aura is in the background.",
                "Backups also keep your routine rotation, which Lock Screen banners you turned on or off, Biscuit's eyes and your choice for reward sounds.",
                "Restoring a backup keeps lab reports you typed in by hand. It no longer mixes this phone's report pages with those from the backup.",
                "Imports show their progress, and Stop saves nothing from that file.",
                "If an export fails, Aura says what to do next, and never hands you an empty or partial file.",
                "Delete my account and data also removes lab reports, food photos, workouts from other apps and every copy of your data inside Aura. Backup files you saved stay, and Aura says where to delete them.",
            ]),
            ("Fixes: strap and alarms", [
                "Broadcast heart rate is really off when you turn it off. If the strap is away, it goes off the next time it connects.",
                "Re-scan for straps finds your strap and connects to it.",
                "After a refused pairing, Reconnect and Switch to this start a fresh try, and Aura connects by itself again.",
                "A strap with a run-out certificate that still hands over its history now reads as unlocked.",
                "Alarms: snooze, backup and skipped wakes behave.",
                "After a flight or a clock change, your wake alarm is set again for the same local time while Aura runs in the background.",
                "Supplement reminders go on for a week without opening Aura.",
            ]),
            ("Fixes: sleep and scores", [
                "Late sleepers who let Aura learn their hours are no longer treated as night workers. Until Aura knows your hours, it expects you to sleep at night.",
                "Changing a night's times: if the change cannot be saved, Aura says so and keeps the page open.",
                "A Fitbit day without a workout has a Strain.",
                "A past day on Today no longer shows a stress level as if it were now.",
                "The skin temperature chart follows °F, and the Strain trend follows the scale you chose.",
            ]),
            ("Fixes: workouts", [
                "A workout saved with far too few calories is corrected after your strap syncs, for the last 14 days. Calories you typed stay.",
                "GPS: pauses survive splits and restarts, and movement during a pause no longer adds distance.",
                "GPS: fast rides, skiing and sailing keep their route.",
                "Saving a workout without changing its times keeps its pauses, so the pace stays right.",
                "A strength workout you only logged now counts when Aura works out what each sport costs you.",
                "The Export Workout Route shortcut finds new recordings, and gives its messages in your app language.",
            ]),
            ("Fixes: food, logging and lab reports", [
                "Editing a weigh-in, a food or a drink changes the right record.",
                "My foods shows the right nutrients for the grams you type. Foods saved wrongly before are repaired.",
                "Caffeine, fasts and times you log after midnight count for the day you are still in, until you sleep.",
                "The food picture on Today's card fills with what you ate against your calorie goal. Before, it always stood at 80 %.",
                "Nutrients Aura estimated from a similar food stay marked as estimates when you log that food again, and stay out of Apple Health.",
                "Undo on the Timeline brings back exactly what you had.",
                "Deleting one of two equal entries on the Timeline keeps the end time of the other.",
                "Lab reports: a unit in a column of its own is now read. For older reports, delete the report and add it again.",
                "Lab reports from the same day keep their own notes and results. Urine results no longer land on blood markers.",
                "A lab result that was saved twice now changes and deletes as one, so an old value does not come back.",
            ]),
            ("Fixes: words and looks", [
                "Heart rate zones on Fitness and the heart figures on Today are now in your app language. German, Spanish and Russian words for resting heart rate are right.",
                "Your ages follows your phone's language, and one of something reads as one (\"1 set\").",
                "Aura says what quiet hours hold back, and that the Body age margin is not measured.",
                "iPhone Duo: tabs and header buttons line up with the clock.",
                "iOS sheets, menus and the keyboard are dark on a phone set to light.",
                "Labels under the load chart and over the Fasting bars no longer run together. The jet lag plan's line about staying in the dark now says it is for when you wake early.",
            ]),
        ]),
        ("12.3.0", [
            ("iPhone Duo", [
                "Closed, every page fits the tall screen and keeps clear of the status column. Sheets run the full width.",
                "Open, pages split across the fold: Today's cards, Settings, the journal, maps, Import and the fitness calendar each put one part on each side, clear of the crease.",
                "Trophies and chests fit both ways.",
            ]),
            ("Progress", [
                "The You page holds your trophies, records and won looks. Tap the battery or the Progress card on Today.",
                "Trophies grow through five tiers from sleep, recovery, training, routes and water. Tap one to chase it.",
                "Every morning a New day screen shows your streak and what moved. Tap to skip.",
                "Chests open with sound, haptics and confetti. Daily quests now run for everyone, and all three pay a chest.",
                "Share a trophy, a record or your streak from the Share sheet.",
            ]),
            ("Streak", [
                "The wear streak is now your one streak. Your training streak's best is kept on the You page, in All highlights.",
                "Pause a streak from its menu on the You page.",
                "Strap still off at 20:30? One notice reminds you. Switch it off in Settings › Notifications › Streak at risk.",
            ]),
            ("Today", [
                "New Energy card: your level now and about where it ends at bedtime. Today offers it, or add it in Edit Today.",
                "The Energy sheet shows the day's curve, what drained and refilled you, and your calories. Log how you feel and it shows on the curve.",
                "Today's cards learn when you take your stack, weigh in and go to bed. Do it at your usual time and dismiss a card that comes too early: in about a week it fits your day.",
                "The card that needs you now sits on top. Tap the stack to see every card.",
                "The Heart and Stress cards grow into their sheets.",
                "Updates to weather.",
                "Today shows only last night's sleep, never an older night.",
            ]),
            ("Your strap", [
                "One ring: battery round your wear streak's flame. Each day of the week fills with the hours you wore it.",
                "The battery card says how long a full charge lasts.",
                "WHOOP 5.0 and MG: certificate, battery health and charge cycles show on the strap page.",
                "A strap that stopped sending history tries again by itself.",
            ]),
            ("Sleep", [
                "Phone use at night counts as awake only where the strap agrees.",
                "Nights with heart rate but no motion are kept, and nights across midnight land on the right day.",
                "A night with heart rate but no motion now starts when you put your phone down, not hours later.",
                "Split nights, naps, alarm wakes and later wake edits are counted once and in the right place.",
                "Nightly HRV ignores gaps and sparse nights. Naps keep their own HRV.",
            ]),
            ("Fitness", [
                "Settings › Fitness › Plates and bars: pick the dumbbells and kettlebells you own. Aura steps to them.",
                "In a routine, tap a set number to make it a warm-up with its own weight.",
                "Edit Fitness › Lifting › Say the next set: Aura speaks the next set when your rest ends.",
            ]),
            ("Travel and alarm", [
                "A jet lag plan moves your alarm and bedtime, and a Live Activity shows the step to take now.",
                "Phone rings Off stays silent when your strap or Fitbit buzzes.",
                "Fitbit: the smart alarm wakes you with a Fitbit buzz, and Aura tells you once when Google signs you out.",
            ]),
            ("Languages and name", [
                "Aura speaks Georgian, German, Russian and Spanish everywhere, and long words fit.",
                "The app is called Aura under its icon and in backups.",
            ]),
            ("Other fixes", [
                "Aura opens and refreshes faster after a sync or an edit.",
                "Active calories no longer dip between strap syncs.",
                "The sky's halo round the sun and moon is rarer and as faint as a real one.",
                "Water other apps write to Apple Health shows on the Water page.",
                "Restore › Add lists what differs before it merges.",
                "Notifications open the page they name.",
                "Fixes to Body age, labs, fasting, water goal, caffeine, Maintenance and Experiments.",
            ]),
        ]),
        ("12.2.5", [
            ("Sleep", [
                "Edit sleep sets time in bed, fell asleep, woke up, and Light, Deep and REM minutes. Reset to measured brings the strap's night back.",
                "WHOOP 4.0: worn nights are no longer dropped as off the wrist.",
                "WHOOP 4.0: skin temperature reads correctly. The baseline starts fresh over the next few nights.",
            ]),
            ("Today", [
                "When Recovery is blank, Today says why.",
                "Strain, steps and calories no longer go blank after a long gap between nights.",
                "Your strap's battery shows even when Apple Health is your main source.",
            ]),
            ("Calories and Strain", [
                "A logged weight session adds its calories to the day.",
                "WHOOP 4.0: a loose strap at rest no longer inflates Strain.",
            ]),
            ("App size", [
                "Exercise videos download on first play.",
                "The log reader downloads when you turn AI on.",
                "Once started, a download finishes even if you leave Aura.",
                "Settings › Your data › Storage manages both downloads.",
            ]),
            ("Your strap", [
                "One strap shows as one row. If an old row stays, Manage straps offers \"Same strap? Merge\".",
                "A WHOOP 4.0 that won't pair says so instead of showing Connected.",
                "Apple Health no longer takes over from a linked WHOOP.",
            ]),
            ("Fitbit", [
                "Battery shows, worn days count toward the streak, and snoozing the alarm stops the buzz.",
            ]),
            ("Other fixes", [
                "Fasting: pick the day as well as the time.",
                "Imperial units: lb and ft + in throughout.",
                "Rings widget: Strain and Rest show while Recovery calibrates.",
                "Donate with crypto: USDC on Base in About.",
            ]),
        ]),
        ("12.2.4", [
            ("Faster", [
                "Switching tabs: the longest hitch is cut almost in half.",
                "Sheets open with half the hitch.",
                "Today's card overview opens and closes with a third of the stutter.",
                "Leaving Edit Today is 6x smoother.",
                "Aura opens sooner: your first screen comes up about a third faster.",
                "After a restart, your scores are ready with about a third of the work.",
            ]),
            ("Fitness", [
                "Start a routine and Aura may offer a lighter day: after time off, a hard week, a short night or a drink.",
                "Finish a set and Aura offers the weight for the next one. One tap takes it.",
                "The rest timer says Ready when your heart rate has come down.",
                "Replace an exercise: similar ones come first. Tap It hurts and Aura leaves it out for two weeks.",
                "A finished session shows a Next time card, and each set shows how it compares with last time.",
                "A workout's page shows what that sport usually costs your next-morning Charge.",
            ]),
            ("Health and sleep", [
                "HRV sheet › Daytime: a reading every two hours you're awake, also written to Apple Health.",
                "Sleep score now counts how regular your nights are. Past nights are rescored.",
                "Scrolling in bed counts as awake.",
                "Calories from a session are steadier.",
            ]),
            ("Travel", [
                "Land in a new time zone and Aura offers a plan, already filled in. Coming home starts the plan back.",
                "The plan shows light and dark hours by local sunrise, nap windows and a good time to train.",
            ]),
            ("Journal and food", [
                "The Journal answers itself from your workouts, naps and logged drinks. Your own answer always wins.",
                "Fasting has its own page: tap the Fasting card.",
                "Undo after deleting a food, drink, goal, alarm or Timeline item.",
            ]),
            ("Your strap", [
                "A wear-day streak, and when you last charged.",
                "The strap reconnects by itself after long breaks.",
            ]),
            ("Look and feel", [
                "Settings is reorganized: Profile, Devices and AI have their own pages.",
                "The Water page is redesigned. Don't track water? Settings › Look and feel › Tracking turns it off everywhere.",
                "Guides: Settings › About › Guides, and one card a day on Today.",
                "Tap the tab you're on to jump to the top.",
                "New skies on Today: rainbows, halos, fog and moonlit nights.",
                "Aura speaks Spanish.",
            ]),
            ("Fixes", [
                "Apple Health sync no longer gets stuck.",
                "A live lift no longer crashes on a repeated exercise.",
                "Edited sessions keep the calories and heart rate you typed.",
                "A hidden jet lag plan stays one tap away on Today.",
                "Aura is for iPhone only now.",
                "Plus tons of other small fixes.",
            ]),
        ]),
        ("12.2.3", [
            ("Today", [
                "The sky behind your rings follows the weather where you are: sun, rain, snow, stars and the moon. Pick your city on the card that asks, or in Settings › Look and feel.",
                "Today's cards sit in one stack. Swipe one away, with Undo; when nothing waits, you're all set.",
                "Updates arrive as cards on Today, and the overview keeps them all.",
                "The donuts take new colours: strain warms up as it climbs, with its target marked.",
                "Clear glass cards, and pages grow out of the card you tap.",
                "Your Get younger plan checks in twice a day.",
            ]),
            ("Travel", [
                "Beat jet lag: Add › More › Jet lag. Search any city to see its sky and its time, and your plan tells you what to do now: light, sleep, coffee and meals, rebuilt from your nights every morning.",
            ]),
            ("Food and body", [
                "Fasting: plans from 12:12 to 20:4, a Today card, a timer on your Lock Screen and in the Dynamic Island, and a buzz when you reach your goal.",
                "Your fasts shows your week, your best and your streak, with badges to earn.",
                "Detox: cut out sugar, caffeine, alcohol or anything you name, and Aura counts your days clean.",
                "Maintenance learns your real calorie burn from what you eat and weigh, then gives you lose, keep and gain targets. Your calorie goal uses it.",
                "Meals other apps log in Apple Health come into your food log.",
            ]),
            ("Fitness", [
                "The timer runs work and rest rounds, Tabata included, and the strap buzzes as each round starts.",
                "On a saved route, race your fastest earlier run: the card shows how far ahead or behind you are.",
                "Routes are coloured by heart-rate zone.",
                "Weights follow your unit setting everywhere.",
                "Steps leave out swims, rides and rows.",
                "Imported sessions can be removed, and they stay gone.",
            ]),
            ("Health and sleep", [
                "Settings › Your data › Doctor report makes a one-page PDF of 30 or 90 days.",
                "Fitbit's SpO2 and breathing fill the nights your strap missed.",
                "The alarm time you set is when your phone rings; the strap buzzes around it.",
                "Apple Health gets the right sport for each workout.",
            ]),
            ("Svea and Biscuit", [
                "Ghost chats vanish after 1, 6 or 24 hours, and Svea never remembers them.",
                "Svea writes notes on Nutrition, Water, Trends and every workout.",
                "Change with Svea on a routine opens a chat to say what to change.",
                "Biscuit glows as a living light, with new eye styles in Make it yours.",
            ]),
            ("Stacks", [
                "A Stacks widget: take a supplement from your Home Screen.",
                "A reminder 3 hours after you wake if your morning stack is still waiting.",
            ]),
            ("Your data", [
                "Backups now carry your routes, plans, stacks, habits, app icon and more.",
                "Restores show their progress.",
                "Storage, Backups and Your data are redesigned.",
            ]),
            ("Smoother", [
                "Today, sheets and pages redraw far less, so taps feel quicker.",
                "Lighter on battery during syncs.",
            ]),
            ("Skies", [
                "A new default icon for the season. Dusk and the others stay in Settings › Look and feel › App icon.",
            ]),
            ("Fixes", [
                "Aura opens with your data after the phone restarts.",
                "Calories follow a weight or height edit at once.",
                "Food photos work on newer AI models.",
                "Plus tons of other small fixes.",
            ]),
        ]),
        ("12.2.2", [
            ("Early 12.3.0", [
                "This update brings early pieces of 12.3.0. Fitbit support and the new Svea are still being built: try them and tell us what feels off.",
            ]),
            ("Svea", [
                "A new chat that feels like texting a friend. Swipe from the left for your chats, search, pin and archive. Svea titles each chat itself.",
                "Set a deeper model, and Fast or Think shows beside +.",
                "While it writes, the send button becomes Stop. Hold a reply to copy it, try again or share it.",
                "It answers in short bubbles, with a light tap as each one arrives. Tap the steps above a reply to see what it read.",
                "Settings › AI › How it talks: pick its personality and length, add your own instructions, and choose when it speaks first.",
                "It writes notes on Today, Sleep, Recovery, Stress, Fitness, Body age and every measure sheet. Tap a note to talk about it.",
                "Tell me at these moments sends its Today notes as notifications. It is off until you turn it on in Settings › AI.",
                "Every question carries a snapshot of your charts, so it answers faster.",
                "It remembers. Memory groups what it knows, Saved to memory has Undo, and it can refer back to earlier chats.",
                "Ask it for a routine (\"my knee hurts, make me something for today\") or a Get younger plan. It saves it only after your yes.",
                "What lines up with it: Aura finds which of your habits move your own numbers, on the phone. It shows on each measure sheet and in Trends › Compare signals.",
                "A new Body permission lets it see weight, body fat and VO2 max. It is off until you turn it on.",
            ]),
            ("Fitbit (early)", [
                "Setup asks what you wear: a strap, a Fitbit or nothing yet.",
                "Fitbit Air through Google Health brings nights with stages, heart rate, HRV, day totals and battery. Settings › Devices › Your Fitbit guides you through your own Google link.",
                "Live heart rate comes from the Fitbit over Bluetooth while Aura is open.",
                "Settings › Devices › Your Fitbit shows battery and firmware and has Buzz my Fitbit. Under Connections, Bluetooth and Google Health each have their own switch. With a strap, Bluetooth starts off to keep your phone cool.",
                "Aura's alarm buzzes the Fitbit when no strap holds the alarm.",
                "Fitbit days get Charge, scored against the Fitbit's own baseline.",
                "Settings › Devices › Sources picks which device each measure comes from. Charts mark where you switched devices.",
            ]),
            ("ECG on the WHOOP MG", [
                "Record an ECG on a 5.0 MG from Today › Heart. Aura measures every beat, compares the reading with an Apple Watch ECG and prints a PDF. We built it for the growing number of MG wearers, and it has not been tested on a strap yet. Please send us your feedback.",
            ]),
            ("Fitness", [
                "An exercise library of over 4,000 exercises with pictures and HD videos, offline. Search finds everyday names and typos.",
                "Import workouts from Strong and FitNotes.",
                "Add a backup in an exercise's menu. When the machine is taken, swap it in with one tap.",
                "Routines › + › Rotate routines. Fitness shows which routine is next.",
                "Settings › Fitness › Plates and bars loads the bar from the plates you own.",
                "Strength balance in Fitness › Strength shows the lift to bring up.",
                "Timed sets count down, and the strap buzzes when the time is up.",
                "The Lock Screen lift banner shows your sets and the rest bar, with Set done and Start set.",
                "Exercise notes, a reflection after each workout, and the next exercise comes up when the last rest ends.",
                "Tally sets go to Apple Health as strength workouts.",
                "Sexual activity is now an activity.",
            ]),
            ("Your ages and Labs", [
                "Your ages starts with a short setup (birthday, smoking, drinks) and a drag to reveal your body age.",
                "Body age now counts exercise, strength, nutrition, alcohol, smoking and your blood test. Each measure shows how sure Aura is, and body age updates weekly.",
                "A 20-year projection, and each group's change since last week.",
                "Blood age is worked out from nine blood markers.",
                "Labs reads a whole report from photos or a PDF. Out-of-range results come first, and you can edit, re-date or delete a report. The report's date reads larger.",
                "Out-of-range markers say what usually moves them.",
            ]),
            ("Bring your history in", [
                "A backup from another Noop app adds to your history and keeps what is already there. Importing it twice adds nothing.",
                "Every import gets a report and Undo. Your history shows a year of coverage by source.",
                "Open files and backups in Aura from Files or Mail.",
            ]),
            ("Today and sheets", [
                "Each measure has one sheet, the same from everywhere, with each device as a chip. Steps too: counted and estimated steps sit on one sheet.",
                "Today's one-off cards stack, and a chevron fans them out. A card you open leaves Today until tomorrow.",
                "A new Heart rate · Zones header: Today › Edit page.",
                "Log 17 common symptoms, such as headache, fatigue or sore throat.",
                "The timer banner has +1 min and Stop.",
            ]),
            ("Apple Health", [
                "Drinks go to Health as water. Scale weigh-ins carry BMI, body fat and lean mass.",
                "Indoor workouts are written as indoor.",
                "Aura writes only what changed, which is easier on battery.",
            ]),
            ("Fixes", [
                "Plus tons of other small fixes.",
            ]),
        ]),
        ("12.2.1", [
            ("Your ages and Get younger", [
                "Your ages is redesigned. As you scroll, the orb tucks into the header. A week stepper replays each week. Every factor shows where you are, your 6-month average and the years it adds or takes off.",
                "Drag the what-if slider on any factor to see your body age change.",
                "Get younger: pick Easy, Steady, Hard or your own age goal, and Aura builds the plan. Open Trends › Your ages › Get younger.",
                "Each week of the plan says what to aim for and which habit to add.",
                "Your plan sits on Today, under the orb or rings. It shows this week's aim and habit for each target, and what moved since yesterday.",
                "Pace of aging shows how many days your body ages per year, over the last 12 weeks.",
                "Body age can count your waist or your scale's body fat: Settings › Trends and scores › Body shape in body age.",
                "Resting heart rate is now judged against people of your age and sex.",
                "Body age targets show in Goals, and a Sunday notice tells you how your body age moved.",
                "Trends shows body age with one decimal and this week's change. Each marker shows the years it adds or takes off.",
            ]),
            ("Tally", [
                "Count the reps you do between everything. Type \"30 push-ups 20 squats\" in +, or tap a Tally tile to add your usual set.",
                "Nine moves, each with its own 3D picture. To choose your three, hold a Tally tile and pick Edit.",
                "Fitness › Tally shows lifetime counts, your streak or record, and a page for each move with every day, your usual hours, bests and milestones.",
                "Reps from Lift workouts count too, and Tally sets feed muscle freshness.",
            ]),
            ("Stress", [
                "One stress page for every way in, with a week you can swipe through and a reason for every gap.",
                "Trends for the whole day, awake and asleep, from 30 days to a year.",
                "One Low / Medium / High scale everywhere.",
                "An optional Stress card for Today: Edit page › Stress.",
            ]),
            ("Today", [
                "Pull down on Today to sync, with dial clicks as you pull.",
                "Stacks: your supplements stand as capsules on a shelf. Tap one to take it.",
                "A new Timer card with round presets and a dial for any length.",
                "The alarm card counts down to your alarm and says when to be asleep.",
                "A big heart rate card: Edit page › Heart rate · Big.",
                "Pull the timeline down to see your week as habit lanes.",
                "Cards like activity checks now sit under the orb or rings.",
            ]),
            ("Trends", [
                "Your week: body age, this week against last, your plan and your nights, ready to share.",
                "Compare signals puts two signals on one chart, gives a plain answer, and adds What moves your numbers.",
                "Every marker and score trend has its own colour and is drawn on your normal band.",
                "Capacity is now Cardio fitness, in Your ages.",
            ]),
            ("Look and settings", [
                "Choose your fourth tab: Nutrition, Water or Sleep. Settings › Look and feel › Fourth tab.",
                "Turn food tracking off and keep water: Settings › Look and feel › Food tracking.",
                "Settings in colour, with a tile on every row.",
                "Sheets take the colour of what they show.",
                "Live heart-rate banner in three styles, Pulse, Ring or Minimal: Settings › Devices › Strap.",
                "Charts read on a sideways drag. Up and down scrolls the page.",
                "New colour designs for Experiments, Last night, sleep edit, soreness and the nutrition goal.",
                "Score pages end with an About section.",
                "Your own journal items can use any of the 388 photoreal pictures.",
                "Back swipes feel like iOS's own.",
            ]),
            ("Strap and data", [
                "If a 5.0/MG strap holds its history back, Aura says so instead of showing \"Syncing\" forever.",
                "A removed and re-added strap keeps its nights.",
                "Buzz strap on a 5.0/MG no longer clears your wake alarm.",
                "A restored 5.0/MG shows the right battery estimate.",
                "Sync gets its own Live Activity again.",
                "Weigh-ins made in Aura reach Apple Health at their own time.",
                "A drink logged as food counts toward water.",
                "Imports read Apple Health exports in other languages, and FIT files for skiing, snowboarding and rowing.",
                "Safer backups, and power saving now also slows syncs started by the strap.",
            ]),
            ("Fixes", [
                "Holding a card to edit the page no longer opens it.",
                "Dragging over Your day scrolls the page again.",
                "The water card updates when the day turns over.",
                "An edited night is drawn from its edited bedtime.",
                "A stopped experiment shows its result right away.",
                "The cycle tile no longer stays on \"learning\".",
                "Stress and widgets follow Day ends at.",
                "Faster tab switching and faster Fitness visits.",
            ]),
        ]),
        ("12.2.0", [
            ("Food", [
                "Nutrition has its own tab: everything you eat and drink, against what you burn.",
                "Find a food by name or barcode, or scan the label. Typed meals like \"2 eggs and toast\" split into foods on your phone.",
                "Show Svea a photo or describe a meal, and it estimates every food and its ingredients. Turn on Settings › AI › AI companion with your own AI key, then use the camera in Log food.",
                "Over 400 photoreal food pictures. Pick one for your own foods too.",
                "Recipes: add ingredients from one search, set the total weight and the servings.",
                "Aura learns your usual meals by time of day. Say \"Log a meal in Aura\", then \"the usual\".",
                "A food quality score, the day's full label, and a week view.",
                "Food on Today, on Home and Lock Screen widgets, and in Share.",
                "Your calorie goal follows the day's training.",
                "Food and your nights: see how eating habits match the sleep, HRV and recovery after.",
            ]),
            ("Water", [
                "The water screen is your day: a glass, a pace dial and your usual drinks. Hold the glass and drag to pick any drink.",
                "Your goal comes from your body, and hot days raise it.",
                "Reminders when you fall a glass behind, and a water Live Activity.",
                "Log a glass in one tap from a widget, Control Center or Siri.",
                "Water streaks, perfect days and a water quest.",
            ]),
            ("Weight and plans", [
                "Set a goal weight and a pace. A forecast shows when you get there.",
                "Choose a way of eating or a fasting window, take diet breaks, and check in weekly.",
                "One weight and one body fat everywhere, each reading named by its source.",
            ]),
            ("Today and Lock Screen", [
                "Settings sits behind the gear on Today.",
                "A new header look, Rings · Glance.",
                "A timer that buzzes your strap at the end. Hold a section on Today and add Timer.",
                "Recovery, Sleep score, HRV, resting heart rate, Stress level, strain and strap battery on the Lock Screen. Hold the Lock Screen, tap Customize and add Aura's widgets.",
                "One Live Activity that shows what matters right now.",
                "Your day can end at sleep or at midnight: Settings › Look and feel › Day ends at.",
            ]),
            ("Sleep", [
                "A morning sheet asks how you slept, with last night's late meal or alcohol already filled in.",
                "Experiments: test one change on your sleep and get a verdict. Open Trends › Experiments and log each night from Today.",
                "Sleep need is learned night by night, and every night is scored on its own regularity.",
                "Naps from 10 minutes.",
            ]),
            ("Fitness", [
                "Easy walks and runs are found from your steps.",
                "Start Weightlifting without a routine.",
                "Planned routines show in your week.",
                "Import your OpenGym history and plans.",
                "Choose where your steps come from: Settings › Devices › Sources › Steps from.",
            ]),
            ("Pages and look", [
                "Score pages show Trends cards with your usual range.",
                "Sheets take their page's colour and get taller charts.",
                "Cards grow into the pages they open, and Back shrinks them home.",
                "A glass tab bar.",
                "Settings in one place, in Apple's own look.",
                "Your strap page shows firmware and time on the wrist.",
                "A Mono app icon: Settings › Look and feel › App icon.",
            ]),
            ("Languages", [
                "Aura in Georgian, German and Russian.",
            ]),
            ("Fixes", [
                "Hevy history sync no longer stops on an error.",
                "Apple Health asks only for what Aura reads and writes. To tidy up, open the Health app, tap your picture, then Apps › Aura, and turn off what you don't need.",
                "Faster pages and smoother backgrounds.",
            ]),
        ]),
    ]

    /// What testers should check in this version; the last section of the notes. Written per release.
    static let testerChecks: [String] = [
    ]

    /// Whether a release's notes show icon rows: every release from 12.2.3; before it only
    /// a new line's x.y.0, as fix releases then carried no rows of their own.
    static func showsIcons(_ version: String) -> Bool {
        let n = version.split(separator: ".").compactMap { Int($0) }
        return !isPatch(version) || n.lexicographicallyPrecedes([12, 2, 3]) == false
    }

    /// 12.1.4 is a fix release; 12.1.0 (or 12.1) is not.
    static func isPatch(_ version: String) -> Bool {
        let parts = version.split(separator: ".")
        return parts.count > 2 && parts[2] != "0"
    }

    private var currentRelease: AppChangelog.Release? { AppChangelog.releases.first }

    var body: some View {
        NoopWhatsNewPage(eyebrow: presentation == .bell ? "Version notes" : "New",
                         version: Self.shortVersion(AppChangelog.currentVersion),
                         buttonTitle: presentation == .bell ? "Done" : "Continue",
                         // Every update shows its icon rows, fix releases too.
                         features: Self.highlights.map {
                             NoopWhatsNewPage.Feature(symbol: $0.symbol, tint: $0.tint, title: $0.title, detail: $0.detail,
                                                      star: $0.star, find: onFind == nil ? nil : $0.find, art: $0.art)
                         },
                         onClose: onClose, onFind: onFind,
                         patches: Self.patchNotes,
                         checks: Self.testerChecks) { NoopAuraVersions() }
    }

    private var sheetBody: some View {
        VStack(spacing: 0) {
            // The final drawing leaves 46 pt of the screen behind the sheet visible.
            Color.clear.frame(height: 46)

            VStack(spacing: 0) {
                Capsule()
                    .fill(Color.white.opacity(0.16))
                    .frame(width: 38, height: 4)
                    .padding(.top, 11)

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        releaseHeader
                        readings
                        releaseHistory
                    }
                    .padding(.bottom, 24)
                }
                .scrollIndicators(.hidden)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    footer
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(NoopPalette.card)
            .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 30, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.5)
            }
            .shadow(color: .black.opacity(0.55), radius: 24, y: -16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(NoopPalette.canvas.ignoresSafeArea())
        // The HTML positions the sheet from the physical screen edge: its 46 pt backdrop includes
        // the status-bar region, and the panel continues beneath the home indicator. Without this,
        // SwiftUI adds both safe-area insets before applying the measured geometry.
        .ignoresSafeArea()
        .preferredColorScheme(.dark)
        .presentationDetents([.large])
        .presentationDragIndicator(.hidden)
        .presentationBackground(.clear)
    }

    private var releaseHeader: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 9) {
                Text(presentation == .bell ? "Version notes" : "New")
                    .font(NoopSpecType.captionMicro)
                    .tracking(1.045)
                    .textCase(String.noopHasCaps ? .uppercase : nil)
                    .foregroundStyle(presentation == .bell ? NoopSpecTokens.textBody : NoopSpecTokens.auraPale)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        presentation == .bell
                            ? Color.white.opacity(0.07)
                            : NoopPalette.accent.opacity(0.14),
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                    )

                if let currentRelease {
                    Text(releaseStamp(currentRelease))
                        .font(NoopSpecType.subline)
                        .foregroundStyle(NoopPalette.textQuiet)
                }
            }

            VStack(alignment: .leading, spacing: 9) {
                Text(presentation == .bell ? "What \(Self.shortVersion(AppChangelog.currentVersion)) brought." : "New in Aura.")
                    .font(.custom(NoopSpecType.Face.outfitLight, size: 27))
                    .tracking(-0.81)
                    .foregroundStyle(NoopPalette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)

                Text(
                    presentation == .bell
                        ? "What is new and where to find it, then every version before it."
                        : "The things worth a minute, each with a way straight to it. The rest is in the list below."
                )
                .font(NoopSpecType.body)
                .foregroundStyle(NoopPalette.textSecondary)
                .lineSpacing(NoopSpecType.lineSpacing(
                    size: 13.5,
                    cssLineHeight: 1.6,
                    face: NoopSpecType.Face.sansRegular
                ))
                .fixedSize(horizontal: false, vertical: true)
            }
            // Chrome draws these glyph bounds two points higher at the same measured sizes. Move
            // only the ink so the block keeps the HTML's height and the readings stay anchored.
            .offset(y: -2)
        }
        .padding(.horizontal, 22)
        .padding(.top, 18)
    }

    private var readings: some View {
        VStack(spacing: 0) {
            ForEach(Array(Self.highlights.enumerated()), id: \.offset) { index, highlight in
                releaseReading(highlight, first: index == 0)
            }
        }
        .padding(.horizontal, 22)
        .padding(.top, 20)
    }

    /// "12.0.0" -> "12.0", the way the header names a version.
    static func shortVersion(_ version: String) -> String {
        let parts = version.split(separator: ".")
        return parts.count > 2 && parts[2] == "0" ? parts.prefix(2).joined(separator: ".") : version
    }

    private func releaseReading(_ highlight: Highlight, first: Bool = false) -> some View {
        HStack(alignment: .top, spacing: 12) {
            releaseIcon(highlight.icon)
                .frame(width: 34, height: 34)
                .background(NoopPalette.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(NoopPalette.accent.opacity(0.18), lineWidth: 0.5)
                }

            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 5) {
                    Text(highlight.title)
                        .font(NoopSpecType.cardTitle)
                        .foregroundStyle(NoopPalette.textPrimary)
                    if highlight.star {
                        Image(systemName: "star.fill")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(NoopPalette.accent)
                            .accessibilityLabel("Highlight")
                    }
                }
                Text(highlight.detail)
                    .font(.custom(NoopSpecType.Face.sansRegular, size: 12.5))
                    .foregroundStyle(NoopPalette.textSecondary)
                    .lineSpacing(NoopSpecType.lineSpacing(
                        size: 12.5,
                        cssLineHeight: 1.6,
                        face: NoopSpecType.Face.sansRegular
                    ))
                    .fixedSize(horizontal: false, vertical: true)
                #if os(iOS)
                if let route = highlight.find, let onFind {
                    Button { onFind(route) } label: {
                        HStack(spacing: 4) {
                            Text("Find it")
                            Image(systemName: "arrow.right").font(.system(size: 10, weight: .semibold))
                        }
                        .font(.custom(NoopSpecType.Face.sansSemiBold, size: 12.5))
                        .foregroundStyle(NoopPalette.accent)
                        .frame(minHeight: 32)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Find \(highlight.title)")
                }
                #endif
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        // SwiftUI matches the requested baselines but omits CSS's edge leading around multiline
        // text. Preserve it here so the six-point row-height loss does not compound down the list.
        .padding(.top, 16)
        .padding(.bottom, 18)
        .overlay(alignment: .top) {
            if !first {
                Rectangle()
                    .fill(NoopSpecTokens.hairline)
                    .frame(height: 0.5)
            }
        }
    }

    private var releaseHistory: some View {
        LazyVStack(alignment: .leading, spacing: 11) {
            Text("Every version")
                .font(NoopSpecType.caption)
                .tracking(NoopSpecType.Tracking.caption)
                .textCase(String.noopHasCaps ? .uppercase : nil)
                .foregroundStyle(NoopPalette.textFaint)

            ForEach(Array(AppChangelog.releases.enumerated()), id: \.offset) { index, release in
                if beginsYear(index) {
                    Text(releaseYear(release.date) ?? release.date)
                        .font(NoopSpecType.caption)
                        .tracking(NoopSpecType.Tracking.caption)
                        .foregroundStyle(NoopPalette.textQuiet)
                        .padding(.top, index == 0 ? 0 : 8)
                }
                historyCard(release, installed: index == 0)
            }

            Text("The versions and their dates are real. The entries under each come from the release feed; none is invented for this screen.")
                .font(NoopSpecType.subline)
                .foregroundStyle(NoopPalette.textQuiet)
                .lineSpacing(NoopSpecType.lineSpacing(
                    size: 11.5,
                    cssLineHeight: 1.65,
                    face: NoopSpecType.Face.sansRegular
                ))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 22)
        .padding(.top, 24)
    }

    private func historyCard(_ release: AppChangelog.Release, installed: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 9) {
                Text(displayVersion(release.version))
                    .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(NoopSpecTokens.textBody)
                Text(release.date)
                    .font(NoopSpecType.subline)
                    .foregroundStyle(NoopPalette.textQuiet)
                if installed {
                    Text("installed")
                        .font(NoopSpecType.captionMicro)
                        .tracking(0.9)
                        .textCase(String.noopHasCaps ? .uppercase : nil)
                        .foregroundStyle(NoopSpecTokens.auraPale)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(NoopPalette.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                }
                Spacer(minLength: 0)
            }

            Text(LocalizedStringKey(release.title))
                .font(NoopSpecType.rowLabelStrong)
                .foregroundStyle(NoopPalette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)

            ForEach(Array(release.items.enumerated()), id: \.offset) { _, item in
                HStack(alignment: .top, spacing: 8) {
                    Circle()
                        .fill(NoopPalette.accent.opacity(0.72))
                        .frame(width: 4, height: 4)
                        .padding(.top, 7)
                    Text(LocalizedStringKey(item))
                        .font(NoopSpecType.subline)
                        .foregroundStyle(NoopPalette.textSecondary)
                        .lineSpacing(NoopSpecType.lineSpacing(
                            size: 11.5,
                            cssLineHeight: 1.55,
                            face: NoopSpecType.Face.sansRegular
                        ))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.028), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.white.opacity(0.055), lineWidth: 0.5)
        }
    }

    private var footer: some View {
        VStack(spacing: 6) {
            Button(action: onClose) {
                Text(presentation == .bell ? "Done" : "Start using it")
                    .font(.custom(NoopSpecType.Face.sansSemiBold, size: 15))
                    .foregroundStyle(NoopSpecTokens.onAura)
                    .frame(maxWidth: .infinity)
                    .frame(height: 58)
                    .background(NoopPalette.accent, in: RoundedRectangle(cornerRadius: 19, style: .continuous))
                    .shadow(color: NoopPalette.accent.opacity(0.28), radius: 13, y: 8)
            }
            .buttonStyle(.plain)

            Text(
                presentation == .bell
                    ? "Kept in Today's overview for as long as the version is installed."
                    : "Shown once. After this it lives in Today's overview, without the New on it."
            )
            .font(NoopSpecType.finePrint)
            .foregroundStyle(NoopPalette.textQuiet)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(minHeight: 17.6)
        }
        .padding(.horizontal, 22)
        .padding(.top, 18)
        .padding(.bottom, 26)
        .background {
            LinearGradient(
                stops: [
                    .init(color: NoopPalette.card.opacity(0), location: 0),
                    .init(color: NoopPalette.card, location: 0.38),
                    .init(color: NoopPalette.card, location: 1)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea(edges: .bottom)
        }
    }

    @ViewBuilder
    private func releaseIcon(_ icon: ReleaseReadingIcon) -> some View {
        NoopCanonicalGlyph(name: icon.canonicalName, size: 19, color: NoopPalette.accent)
    }

    /// The changelog is already an ordered array (“Newest first”). Iterating that array with its
    /// source index keeps versions and their entries stable; the only visual grouping is the year.
    private func beginsYear(_ index: Int) -> Bool {
        guard AppChangelog.releases.indices.contains(index) else { return false }
        guard index > 0 else { return true }
        return releaseYear(AppChangelog.releases[index].date)
            != releaseYear(AppChangelog.releases[index - 1].date)
    }

    private func releaseYear(_ date: String) -> String? {
        date.split(separator: " ")
            .map(String.init)
            .last(where: { token in
                token.count == 4 && token.allSatisfy(\.isNumber)
            })
    }

    /// The HTML speaks release families (`11.7`) while the feed stores patch-qualified versions
    /// (`11.7.0`). Keep two-component versions such as `1.0` intact.
    private func displayVersion(_ raw: String) -> String {
        let parts = raw.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 3, parts.last == "0" else { return raw }
        return parts.dropLast().joined(separator: ".")
    }

    private func releaseStamp(_ release: AppChangelog.Release) -> String {
        let version = displayVersion(release.version)
        // The 11.7 Aura presentation landed on 17 September (the date is also in this branch's
        // history). The imported upstream feed stores only its month, so retain that source value
        // for every other version rather than inventing a day.
        return version == "11.7" ? "11.7 · 17 September" : "\(version) · \(release.date)"
    }
}

private enum ReleaseReadingIcon {
    case companion, streak, chest, share, fitness, sync

    var canonicalName: NoopCanonicalGlyphName {
        switch self {
        case .companion: .spark
        case .streak: .check
        case .chest: .sparkSingle
        case .share: .share
        case .fitness: .run
        case .sync: .sync
        }
    }
}

#if os(iOS)
/// What's New as a page of its own: the icon on its light, then each new thing on a lit tile with its way
/// there. It rises in once, a row at a time; the old versions wait behind one button.
struct WhatsNewReleasePage: View {
    let release: AuraRelease
    let notes: AuraReleaseNotes
    let close: () -> Void

    var body: some View {
        // Every release lists everything under its group headings, as the pop-up does after the update, with its icon
        // rows above them (x.y.0 only until 12.2.2; every release since 6 Dec 2026).
        let groups = notes.groups
        NoopWhatsNewPage(eyebrow: "Version notes",
                         version: WhatsNewView.shortVersion(release.version),
                         buttonTitle: "Done",
                         features: !WhatsNewView.showsIcons(release.version) ? [] : notes.highlights.map {
                             .init(symbol: $0.symbol, tint: UInt32($0.tint, radix: 16) ?? 0x4FB3F6, title: $0.title,
                                   detail: $0.detail, star: $0.star, find: nil)
                         },
                         onClose: close, onFind: nil,
                         footer: AnyView(NoopUpdateFooter(release: release, close: close)),
                         patches: groups.isEmpty ? [] : [(release.version, groups.map { ($0.title, $0.lines) })]) { NoopAuraVersions() }
    }
}

private struct NoopWhatsNewPage<History: View>: View {
    struct Feature {
        let symbol: String
        let tint: UInt32
        let title: String
        let detail: String
        let star: Bool
        let find: NoopRoute?
        var art: NoopWhatsNewArt? = nil
    }

    let eyebrow: String
    let version: String
    let buttonTitle: String
    let features: [Feature]
    let onClose: () -> Void
    let onFind: ((NoopRoute) -> Void)?
    /// Takes the button's place: a release not yet installed offers its download here.
    var footer: AnyView? = nil
    /// The plain lists under group headings, newest version first, shown below the icon rows. An x.y.0 release
    /// has both; a fix release passes no icon rows.
    var patches: [(version: String, groups: [(title: String, lines: [String])])] = []
    /// "Testers: please check", at the end.
    var checks: [String] = []
    @ViewBuilder let history: () -> History

    @State private var shown = false
    @State private var historyOpen = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            NoopHTMLColor.canvas.ignoresSafeArea()
            RadialGradient(colors: [NoopHTMLColor.blue.opacity(shown ? 0.22 : 0), .clear],
                           center: .init(x: 0.5, y: 0.08), startRadius: 10, endRadius: 420)
                .ignoresSafeArea()
                .accessibilityHidden(true)

            ScrollViewReader { reader in
            ScrollView {
                VStack(spacing: 0) {
                    hero
                    // Lazy down to one group: 12.4.0 alone has 236 lines, and only those near the screen are laid out.
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(features.enumerated()), id: \.offset) { i, feature in
                            row(feature).modifier(Rise(shown: shown, index: i, reduceMotion: reduceMotion))
                                .padding(.top, i == 0 ? 0 : NoopSpace.l)
                        }
                        ForEach(Array(patches.enumerated()), id: \.offset) { i, patch in
                            patchTitle(patch.version, newest: i == 0)
                                .modifier(Rise(shown: shown, index: features.count + i, reduceMotion: reduceMotion))
                                .padding(.top, i == 0 && features.isEmpty ? 0 : NoopSpace.l)
                            ForEach(Array(patch.groups.enumerated()), id: \.offset) { _, group in
                                patchGroup(group.title, group.lines, newest: i == 0)
                                    .modifier(Rise(shown: shown, index: features.count + i, reduceMotion: reduceMotion))
                                    .padding(.top, NoopSpace.xs)
                            }
                        }
                        if !checks.isEmpty {
                            checksBox.padding(.top, NoopSpace.l).modifier(Rise(shown: shown, index: features.count + patches.count, reduceMotion: reduceMotion))
                                .id("checks")
                        }
                    }
                    .padding(.top, NoopSpace.xxl)
                    Button { historyOpen = true } label: {
                        Text("Every version")
                            .font(NoopHTMLFont.sans(NoopType.subhead, weight: .medium))
                            .foregroundStyle(NoopHTMLColor.copy)
                            .frame(minHeight: 44)
                            .padding(.horizontal, NoopSpace.m)
                    }
                    .buttonStyle(.plain)
                    .padding(.top, NoopSpace.l)
                }
                .padding(.horizontal, NoopSpace.l)
                .padding(.top, 44)
                .padding(.bottom, NoopSpace.l)
            }
            .scrollIndicators(.hidden)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Group {
                    if let footer { footer } else { NoopActionButton(title: buttonTitle, action: onClose) }
                }
                    .padding(.horizontal, NoopSpace.l)
                    .padding(.top, NoopSpace.s)
                    .padding(.bottom, NoopSpace.s)
                    .background(NoopHTMLColor.canvas.ignoresSafeArea(edges: .bottom))
                    .environment(\.noopAccent, .of(NoopHTMLColor.blue))
            }
        }
        .preferredColorScheme(.dark)
        .onAppear { noopWithAnimation(NoopMotion.reveal) { shown = true } }
        .sheet(isPresented: $historyOpen) {
            ScrollView { history().padding(.bottom, NoopSpace.xl) }
                .scrollIndicators(.hidden)
                .noopSheetHeader { NoopSheetHeader(title: "Every version") { historyOpen = false } }
                .background(NoopHTMLColor.canvas.ignoresSafeArea())
                .preferredColorScheme(.dark)
                .presentationDragIndicator(.visible)
        }
    }

    private var hero: some View {
        VStack(spacing: NoopSpace.s) {
            NoopAppIconArtwork(choice: .current)
                .frame(width: 84, height: 84)
                .clipShape(RoundedRectangle(cornerRadius: 19, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 19, style: .continuous).strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5))
                .shadow(color: NoopHTMLColor.blue.opacity(0.35), radius: 28, y: 10)
                .scaleEffect(shown || reduceMotion ? 1 : 0.9)
                .padding(.bottom, NoopSpace.xs)
                .accessibilityHidden(true)
            Text(eyebrow).textCase(String.noopHasCaps ? .uppercase : nil).tracking(1.4)
                .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .bold))
                .foregroundStyle(NoopHTMLColor.blueLight)
            Text("Aura \(version)")
                .font(NoopHTMLFont.outfit(NoopType.title1, weight: .regular)).tracking(-0.9)
                .foregroundStyle(NoopHTMLColor.ink)
                .accessibilityAddTraits(.isHeader)
        }
        .frame(maxWidth: .infinity)
        .opacity(shown ? 1 : 0)
    }

    /// Rows rise in one after another.
    private struct Rise: ViewModifier {
        let shown: Bool
        let index: Int
        let reduceMotion: Bool
        func body(content: Content) -> some View {
            content
                .opacity(shown ? 1 : 0)
                .offset(y: shown || reduceMotion ? 0 : 14)
                .animation(reduceMotion ? nil : NoopMotion.reveal.delay(0.12 + min(0.05 * Double(index), 0.3)), value: shown)
        }
    }

    private func patchTitle(_ version: String, newest: Bool) -> some View {
        Text(newest ? "In \(version)" : version)
            .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .bold))
            .tracking(0.8)
            .textCase(String.noopHasCaps ? .uppercase : nil)
            .foregroundStyle(newest ? NoopHTMLColor.blueLight : NoopHTMLColor.copy)
            .accessibilityAddTraits(.isHeader)
    }

    private func patchGroup(_ title: String, _ lines: [String], newest: Bool) -> some View {
        VStack(alignment: .leading, spacing: NoopSpace.xs) {
            if !title.isEmpty {
                Text(title.noopLocalized)
                    .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.ink)
                    .padding(.top, NoopSpace.s)
                    .accessibilityAddTraits(.isHeader)
            }
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                bullet(line, mark: Circle().fill(newest ? NoopHTMLColor.blue : NoopHTMLColor.copy.opacity(0.6)).frame(width: 5, height: 5),
                       font: NoopHTMLFont.sans(newest ? NoopType.subhead : NoopType.footnote),
                       color: newest ? NoopHTMLColor.ink : NoopHTMLColor.copy)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var checksBox: some View {
        VStack(alignment: .leading, spacing: NoopSpace.xs) {
            Label("Testers: please check", systemImage: "flask.fill")
                .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .bold))
                .foregroundStyle(NoopHTMLColor.test)
                .accessibilityAddTraits(.isHeader)
            ForEach(Array(checks.enumerated()), id: \.offset) { _, line in
                bullet(line, mark: RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .strokeBorder(NoopHTMLColor.test, lineWidth: 1.2).frame(width: 9, height: 9),
                       font: NoopHTMLFont.sans(NoopType.footnote), color: NoopHTMLColor.ink)
            }
        }
        .padding(NoopSpace.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(NoopHTMLColor.test.opacity(0.08), in: RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous)
            .strokeBorder(NoopHTMLColor.test.opacity(0.45), style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
        .accessibilityElement(children: .combine)
    }

    private func bullet<Mark: View>(_ text: String, mark: Mark, font: Font, color: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: NoopSpace.s) {
            mark.alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
                .accessibilityHidden(true)
            Text(text.noopLocalized)
                .font(font)
                .foregroundStyle(color)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private func row(_ f: Feature) -> some View {
        let content = HStack(alignment: .top, spacing: NoopSpace.m) {
            if let art = f.art {
                NoopIconTile(tint: Color(hex: f.tint), size: 46) { ink in NoopWhatsNewArtView(art: art, ink: ink, size: 46) }
            } else {
                NoopIconTile(symbol: f.symbol, tint: Color(hex: f.tint), size: 46)
            }
            VStack(alignment: .leading, spacing: 3) {
                // One text run, so the star stays beside the last word when the title wraps.
                Text(f.star ? "\(Text(f.title.noopLocalized)) \(Text(Image(systemName: "star.fill")).font(.system(size: 10, weight: .semibold)).foregroundStyle(NoopHTMLColor.gold))" : "\(f.title.noopLocalized)")
                    .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.ink)
                Text(f.detail.noopLocalized)
                    .font(NoopHTMLFont.sans(NoopType.footnote))
                    .foregroundStyle(NoopHTMLColor.copy)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if f.find != nil { NoopChevron().padding(.top, 14) }
        }
        .contentShape(Rectangle())
        if let route = f.find, let onFind {
            Button { onFind(route) } label: { content }
                .buttonStyle(NoopHTMLPressStyle())
                .accessibilityHint("Opens it")
        } else {
            content
        }
    }
}
#endif
