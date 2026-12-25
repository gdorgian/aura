#if os(iOS)
import Foundation
import ActivityKit

/// Live Activity attributes for a running Lift Log session — the minimised session bar, on the Lock
/// Screen and in the Dynamic Island.
///
/// Deliberately a SEPARATE activity type from `NOOPActivityAttributes` (live HR). They answer
/// different questions and have different lifetimes: the HR activity lives as long as the strap is
/// streaming, this one as long as a gym session is open. While a session is running this one is the
/// useful surface — it carries the heart rate too — so the app suppresses the HR activity rather
/// than stacking two banners on the Lock Screen.
///
/// TIME IS CARRIED AS DATES, NOT AS A FORMATTED STRING. The widget renders them with
/// `Text(timerInterval:)`, which ticks on its own without the app pushing anything. Pushing a new
/// content state every second to animate a clock would burn the Live Activity update budget and
/// still look worse.
public struct LiftActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        /// Amber rest vs green working — the same colour language as the sheet and the bar.
        public var isResting: Bool
        /// A paused session remains visible but neither clock advances.
        public var isPaused: Bool
        /// The rest target has elapsed and the next set is ready to start.
        public var isReady: Bool
        /// The program the session runs, for the "Noop · Upper A" kicker. Carried per update rather than in
        /// the fixed attributes, because upstream's controller starts the activity with no attributes.
        public var programName: String
        /// The exercise being worked, or rested from.
        public var exercise: String
        /// "Set 2" / "Resting after set 2" — resolved app-side so the wording matches the bar.
        public var status: String
        /// "8 x 30 kg", already unit-converted, because the unit preference lives in the app.
        /// Nil when neither reps nor weight is known.
        public var detail: String?
        /// "3 of 19 sets done", localized APP-SIDE. The widget extension ships no string catalog, so
        /// every word it renders has to arrive already translated — the same reason `status` and
        /// `detail` are strings rather than numbers.
        public var progress: String
        public var setsDone: Int
        public var setsPlanned: Int
        public var bpm: Int?
        /// "Next: Set 3 · Bench press", localized APP-SIDE (`LiftSessionController.nextLine`). The widget
        /// extension ships no string catalog, so every word it renders has to arrive already translated
        /// — the same reason `status` and `detail` are strings rather than numbers.
        public var next: String
        /// When the current stage began — the widget counts UP from here while working.
        public var stageStartedAt: Date
        /// When the running rest is due to end; the widget counts DOWN to it. Nil while working.
        public var restEndsAt: Date?
        /// The frozen set/rest clock while paused. Nil while the widget can render a live timer.
        public var heldClockSeconds: Int?
        // The set track (29 Nov 2026). Optional, so a banner started by an older build still decodes.
        /// The exercise the track shows: the one being worked, or, at rest, the one the next set belongs to.
        public var trackExercise: String?
        /// That exercise's set in progress (or next), 1-based, and how many sets it has and has done.
        public var trackSet: Int?
        public var trackSetCount: Int?
        public var trackSetsDone: Int?
        /// The planned numbers of that set ("10 kg × 8"), already unit-converted and localized.
        public var trackDetail: String?
        /// A timed set (a plank): when its time is up, so the clock counts down to it.
        public var holdEndsAt: Date?
        /// When the session would have started with its pauses taken out, so the total clock ticks on its own.
        public var sessionStartedAt: Date?
        /// The total clock frozen while paused.
        public var heldSessionSeconds: Int?
        /// Every set is done: the main button becomes the finish.
        public var allDone: Bool?

        /// Both call shapes compile: the Aura fields (pause, ready, progress) and upstream's (bpm, next)
        /// each default when the other side's caller does not pass them.
        public init(isResting: Bool, isPaused: Bool = false, isReady: Bool = false,
                    programName: String = "", exercise: String, status: String, detail: String?,
                    progress: String = "",
                    setsDone: Int = 0, setsPlanned: Int = 0, bpm: Int? = nil, next: String = "",
                    stageStartedAt: Date, restEndsAt: Date?, heldClockSeconds: Int? = nil,
                    trackExercise: String? = nil, trackSet: Int? = nil, trackSetCount: Int? = nil,
                    trackSetsDone: Int? = nil, trackDetail: String? = nil, holdEndsAt: Date? = nil,
                    sessionStartedAt: Date? = nil, heldSessionSeconds: Int? = nil, allDone: Bool? = nil) {
            self.isResting = isResting
            self.isPaused = isPaused
            self.isReady = isReady
            self.programName = programName
            self.exercise = exercise
            self.status = status
            self.detail = detail
            self.progress = progress
            self.setsDone = setsDone
            self.setsPlanned = setsPlanned
            self.bpm = bpm
            self.next = next
            self.stageStartedAt = stageStartedAt
            self.restEndsAt = restEndsAt
            self.heldClockSeconds = heldClockSeconds
            self.trackExercise = trackExercise
            self.trackSet = trackSet
            self.trackSetCount = trackSetCount
            self.trackSetsDone = trackSetsDone
            self.trackDetail = trackDetail
            self.holdEndsAt = holdEndsAt
            self.sessionStartedAt = sessionStartedAt
            self.heldSessionSeconds = heldSessionSeconds
            self.allDone = allDone
        }
    }

    /// Nothing is fixed for the life of a session: everything the banner shows can change mid-session and
    /// travels in `ContentState`.
    public init() {}
}
#endif
