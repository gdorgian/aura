import Foundation

/// Tool-calling for the coach. Instead of pre-baking one fixed text block into every request, the
/// model is offered TOOLS it can call to pull the user's own metrics on demand — so it reasons about
/// what it needs (workouts for a training question, stress for a stress question) and answers with
/// real numbers. Each tool maps to an existing, privacy-preserving summary on `AICoachEngine`; no raw
/// readings ever leave the device. Kept in its own file so it stays merge-clean against upstream, and
/// only used for providers that advertise `ToolCallingClient` (Anthropic today).
enum CoachTool: String, CaseIterable {
    /// A metadata-only inventory of the user's locally stored metrics and their coverage.
    case dataCatalog = "get_data_catalog"
    /// Recent-days table + 30-day averages of every core vital (charge, effort, rest, HRV, RHR, SpO₂…).
    case biometricSummary = "get_biometric_summary"
    /// The user's recent workouts, newest first — parameterised, so the model can ask for more than
    /// the summary's default handful.
    case recentWorkouts = "get_recent_workouts"
    /// Today's derived Baevsky Stress Index (autonomic-balance proxy over today's R-R).
    case stressIndex = "get_stress_index"
    /// The user's strongest n-of-1 patterns + Lab Book roll-up. Only offered when the second opt-in is on.
    case personalPatterns = "get_personal_patterns"
    /// Draw a native chart of one metric over a day range directly in the chat (a visual artifact).
    case plotMetric = "plot_metric"
    case timeline = "get_timeline"
    case trainingLog = "get_training_log"
    /// Save a durable fact about the user to the coach's persistent memory (CoachMemory).
    case rememberFact = "remember_fact"
    /// Correct a fact already in memory (replace its text) — so the coach's memory self-heals.
    case updateFact = "update_fact"
    /// Forget a fact in memory that's no longer true.
    case forgetFact = "forget_fact"
    /// Search the user's PAST conversations for relevant history (cross-conversation recall).
    case searchPastConversations = "search_past_conversations"
    /// Log a caffeine intake into the app's caffeine log (conversational logging).
    case logCaffeine = "log_caffeine"
    /// Start or end a fast (the fasting card's Start and End).
    case logFast = "log_fast"
    /// Log a daily journal behaviour (yes/no or numeric) into the app's journal.
    case logJournal = "log_journal"
    /// Log a Lab Book health marker (e.g. a blood value or supplement dose).
    case logLabMarker = "log_lab_marker"
    /// Per-night sleep detail: stages, efficiency, and the rolling sleep-debt ledger.
    case sleepDetail = "get_sleep_detail"
    /// A multi-week range report: per-metric stats + headline changes over 7–365 days.
    case rangeReport = "get_range_report"
    /// Recurring accept/decline behaviour around suggested sessions, reported as cautious hypotheses.
    case trainingPreferences = "get_training_preferences"
    /// A bounded, local aggregate of one metric over up to ten years; never returns raw readings.
    case metricHistory = "get_metric_history"
    /// The on-device Readiness verdict — the SAME algorithm Today's synthesis card reads (level, ACWR,
    /// training monotony, contributing signals), plus a health/safety note when relevant.
    case readiness = "get_readiness"
    /// The ordered "why is my Charge what it is" breakdown — signed points per contributing term.
    case chargeDrivers = "get_charge_drivers"
    /// SUGGEST a session for a day. It lands as a proposal the USER must accept — never an active plan.
    case proposePlan = "propose_plan"
    /// Prepare a goal plus reusable routines for explicit review. Never activates either directly.
    case proposeGoalSetup = "propose_goal_setup"
    /// What a session would cost, from the user's own history (+ what swapping it would change).
    case sessionOutlook = "get_session_outlook"
    /// "What if I train hard today and sleep 7h?" — project tomorrow's Charge.
    case simulateDay = "simulate_day"
    /// What the user agreed to vs what actually happened, with skip reasons.
    case planAdherence = "get_plan_adherence"
    /// READ back what the user has LOGGED — caffeine, journal behaviours, Lab Book, hydration, mood —
    /// closing the write-without-read gap (the coach can log a coffee but couldn't recall it).
    case myLogs = "get_my_logs"
    /// Read only locally flagged sensitive journal fields after a separate explicit opt-in.
    case sensitiveLogs = "get_sensitive_logs"
    /// Time-in-zone minutes (Zone 1–5) over recent workouts, so a "did I hit Zone 2?" question — and
    /// `propose_plan`'s own Zone-2 prescriptions — can actually be checked against what was done.
    case zoneMinutes = "get_zone_minutes"
    /// What a PLANNED session is worth in Effort, so the coach can quote a real figure instead of
    /// guessing one that its own arithmetic cannot produce.
    case estimateSessionEffort = "estimate_session_effort"
    /// Draft a Get younger plan from the user's own body-age record; redraft as they change it.
    case suggestAgesPlan = "suggest_get_younger_plan"
    /// Start the drafted plan, only once the user has said yes to it.
    case startAgesPlan = "start_get_younger_plan"
    /// The user's workout routines and what is planned today and this week.
    case routines = "get_routines"
    /// Draft a new routine, or adapt one (today's) around a sore body area; redraft as they change it.
    case draftRoutine = "draft_routine"
    /// Save the drafted routine, optionally into today's slot, only once the user said yes.
    case saveRoutine = "save_routine"
    /// The user's calendar events (times and titles) for a few days, with the Calendar grant on.
    case calendar = "get_calendar"
    /// Add one block (a walk, a nap, a session) to the user's calendar; it waits for their tap.
    case addCalendarBlock = "add_calendar_block"
    /// Read-only: the streak, the next trophy, medals held and personal records, from Aura's progress data.
    case progress = "get_progress"

    /// Natural-language description the model reads to decide when to call the tool.
    var description: String {
        switch self {
        case .dataCatalog:
            return "List which metrics and local import sources actually have history, with coverage dates "
                + "and counts but no readings. Pass the user's essential topic words in query so the app "
                + "filters locally; omit query only for a genuinely broad inventory. Then use "
                + "get_metric_history for the one relevant analysis."
        case .biometricSummary:
            return "Get the user's recent daily wearable metrics (last ~14 days plus 30-day averages): "
                + "charge/recovery, effort/strain, rest/sleep hours, HRV, resting HR, SpO2, respiration, "
                + "skin-temperature deviation, steps, active energy and today's Fitbit heart rate. The snapshot in your context already "
                + "holds most of this; call it only when the snapshot is missing what you need."
        case .recentWorkouts:
            return "Get the user's workout history (newest first) with total count, coverage, sports, "
                + "local sources, duration, effort, average heart rate, energy and distance. Use days=30 "
                + "for recent training or up to 3650 for a long-range workout question."
        case .stressIndex:
            return "Get today's derived stress index (Baevsky Stress Index over today's R-R intervals); "
                + "higher means more sympathetic / under load. Use for stress or autonomic-balance questions."
        case .personalPatterns:
            return "Get the user's strongest personal patterns (their own n-of-1 correlations), a "
                + "personal dose-response read for alcohol/caffeine when they log doses, and a roll-up "
                + "of their logged Lab Book health numbers. Use to explain what helps or hurts them."
        case .timeline:
            return "Read their day-by-day log: food, drink, water, supplements, activities and anything "
                + "else they logged, each with its day and time. Use it to connect what they did with how "
                + "they feel. Nothing listed means nothing logged, not that nothing happened."
        case .trainingLog:
            return "Read their strength sessions, with exercises, weight and reps, and their body "
                + "measurements with dates. Use it before planning or judging progress."
        case .plotMetric:
            return "Draw a chart of one metric over time, shown directly in the chat. Use it when a "
                + "trend is easier to see than to describe, and whenever they ask how something has changed: "
                + "'am I gaining weight compared to last year' is weight over days=730, so the chart holds "
                + "both years up to today. metric is weight, charge, effort, hrv, rhr or sleep, "
                + "or any other metric key this user actually has data for (e.g. stress, spo2, steps) — "
                + "an unavailable key returns a \"no data\" note instead of a chart."
        case .rememberFact:
            return "Save one durable fact about the user to your persistent memory (goals, injuries, "
                + "schedule, preferences, constraints). Call it PROACTIVELY whenever the user shares "
                + "something worth remembering across conversations. One concise sentence per fact. "
                + "Set importance=pinned only for facts that must frame EVERY reply (e.g. a serious "
                + "injury or hard constraint); most facts are normal. Pick the best category."
        case .updateFact:
            return "Correct a fact already in your memory when the user tells you it changed. Give the "
                + "old fact's gist (old) and the corrected sentence (new). Use this instead of remembering "
                + "a contradicting fact, so stale information doesn't pile up."
        case .forgetFact:
            return "Remove a fact from your memory that is no longer true (give its gist in fact). Use "
                + "when the user says something you remembered no longer applies."
        case .searchPastConversations:
            return "Look up the user's PAST conversations with you. Use it two ways, together or alone: "
                + "by KEYWORD (query) when the chat references something discussed before ('like we "
                + "talked about', 'my usual plan'), and by TIME (on_days_ago / since_days) when they ask "
                + "what was said on a particular day — 'what did I ask you yesterday?' takes "
                + "on_days_ago: 1 with NO query, because such a question contains no keywords to match. "
                + "Returns the user's own questions from each matching thread, dated."
        case .logCaffeine:
            return "Log a caffeine intake for the user (e.g. they say they just had a coffee). "
                + "mg is optional — a single espresso is ~63 mg, a double ~125 mg, filter coffee ~95 mg, "
                + "black tea ~47 mg, cola ~33 mg, energy drink ~80 mg. Confirm what you logged."
        case .logFast:
            return "Start or end a fast for the user, as the fasting card's Start and End do (e.g. 'I stopped eating at "
                + "8', 'I just broke my fast'). action is start or end; minutes_ago when it began or ended earlier. Food "
                + "logged after a start closes the fast on its own, so only end one they say they ended without logging food. "
                + "Confirm what you did."
        case .logJournal:
            return "Log a daily journal behaviour for the user, e.g. alcohol, late meal, sauna, "
                + "meditation (yes/no via answered_yes) or a numeric one like drinks count (via value). "
                + "Use when the user reports something they did. Confirm what you logged."
        case .logLabMarker:
            return "Log a Lab Book health marker the user reports — a lab/blood value, body metric or "
                + "supplement dose (marker name + numeric value + unit). Call it when the user shares a "
                + "number from a blood test, checkup or scale, or a supplement dose ('my fasting glucose "
                + "was 92', 'weighed in at 82kg today', 'started 2000 IU vitamin D'). Confirm what you logged."
        case .sleepDetail:
            return "Get per-night sleep detail for recent nights: bed/wake times, efficiency, deep/REM/"
                + "light minutes, disturbances, plus the rolling 14-night sleep-debt balance. Use for "
                + "any question about sleep quality, stages or sleep debt."
        case .rangeReport:
            return "Get a range report over the last N days (7–365): per-metric averages, trends and "
                + "headline changes across recovery, sleep, HRV, resting HR, strain, workouts, stress. "
                + "Use for weekly/monthly reviews and 'how am I doing' questions."
        case .trainingPreferences:
            return "Find cautious local hypotheses from the user's own decisions on training suggestions, "
                + "for example repeatedly declining running at weekends. Use it before proposing or "
                + "reviewing a session when their real preferences, schedule or resistance might matter. "
                + "It never changes a plan and requires a meaningful repeated pattern, not one decline."
        case .metricHistory:
            return "Analyse one locally stored metric over a long period (up to 10 years), for example "
                + "weight, HRV, resting_hr, sleep_total_min or steps. Use this for questions such as "
                + "'how has my weight changed over three years?' or when a deep historical trend is "
                + "needed. It returns only a compact aggregate, trend and bounded monthly/quarterly "
                + "timeline — never raw readings."
        case .readiness:
            return "Get the user's on-device Readiness verdict — the SAME call the Today screen uses "
                + "(level: primed/balanced/strained/rundown/insufficient), acute:chronic workload ratio, "
                + "training monotony, and the contributing signals with plain-English detail. ALWAYS use "
                + "this, or the snapshot's readiness line, before advising whether to push, maintain or rest — never derive that call "
                + "yourself from the raw charge number, so you never contradict what Today shows. May "
                + "include a HEALTH SIGNAL / SAFETY note; when present, do not suggest increasing "
                + "training load regardless of the readiness level."
        case .chargeDrivers:
            return "Get the ordered breakdown of WHY today's Charge is what it is — each contributing "
                + "term (HRV, resting HR, respiration, skin temperature) with its signed point "
                + "contribution, measured value, personal baseline, and a plain-English verdict. Use this "
                + "instead of guessing a reason when the user asks why their Charge/recovery is high or low."
        case .proposePlan:
            return "SUGGEST a training session for a day. This creates a PROPOSAL the user must accept, "
                + "decline or change in the app — it does NOT schedule anything, and you must never "
                + "describe it as settled. Use it when you recommend a specific session, AND when the "
                + "user tells you their own plan for a specific day (e.g. \"I'm training legs today\") — "
                + "either way it becomes a proposal they confirm, never assume it's already scheduled "
                + "just because they said it. Give a short rationale; they'll read it again next week. "
                + "Only for an actual training session — never for sleep, nutrition, hydration or other "
                + "lifestyle advice; those are simply an answer in chat, not a proposal."
        case .proposeGoalSetup:
            return "Prepare a REVIEW-ONLY draft for a new or changed goal and up to five reusable routines. "
                + "Nothing becomes active until the user opens the app review and confirms it. Use operation=update "
                + "only with exact ids from the goal context. Routines may support several active goals and the goal "
                + "in this same setup. Set use_current_baseline=true when a locally measured starting value is useful; "
                + "the app resolves and labels it rather than trusting you to invent one. Never propose nutrition, "
                + "medication, dosage or treatment routines. Do not say the goal or routines were created—say the draft "
                + "is waiting for review."
        case .sessionOutlook:
            return "Find out what a session would cost this user, from THEIR OWN history: typical Charge "
                + "cost the next morning, bounce-back days, and a projection for tomorrow. Pass "
                + "swap_from to compare two activities side by side (e.g. they want CrossFit instead of "
                + "the easy ride). Use it before recommending or when they ask to change a session — "
                + "then let them decide."
        case .simulateDay:
            return "Project tomorrow-morning Charge for a hypothetical: a given effort today plus a "
                + "given number of hours' sleep tonight. Use for 'what if' questions ('can I go hard "
                + "today and still be fresh?'). Returns nothing when there's too little history to "
                + "project honestly."
        case .planAdherence:
            return "Get what the user agreed to versus what actually happened over recent days, "
                + "including WHY a session was skipped when they told us. Use it to open a check-in or "
                + "review. Never treat a skip as laziness — the reason is right there, and days whose "
                + "data is still calibrating carry no verdict at all."
        case .myLogs:
            return "Read back what the user has LOGGED, by kind: caffeine (intakes + what's still "
                + "active), journal (recent behaviours they recorded), lab (their Lab Book health "
                + "numbers), hydration (daily fluid vs goal) or mood (daily 1–5 check-ins). Call it when "
                + "a question turns on something they logged — 'is my coffee hurting my sleep?', 'how's "
                + "my hydration this week?' — so you answer from their real logs, not a guess. You can "
                + "log these; this is how you read them back."
        case .sensitiveLogs:
            return "Read back only the user's locally flagged sensitive journal fields, for example sexual, "
                + "relationship, illness or cannabis entries. Use only for an explicit related question. "
                + "This requires separate sensitive-data access."
        case .zoneMinutes:
            return "Get time-in-zone minutes (Zone 1–5, from the user's HR during recent workouts) over "
                + "the last N days. Use it to check whether they actually hit an intensity — especially "
                + "a Zone 2 session you prescribed — rather than assuming a plan was followed as written."
        case .estimateSessionEffort:
            return "Work out what a PLANNED session is worth in Effort: give a zone (1–5) and a duration "
                + "in minutes and get the figure back, computed from the user's own zones and resting "
                + "heart rate. Call this BEFORE stating any Effort number for a session you are "
                + "suggesting. Effort follows from intensity and duration — it is not a number you can "
                + "choose, and a figure you invent will contradict what the app scores afterwards."
        case .suggestAgesPlan:
            return "Draft a Get younger plan (the plan on Your ages: a few factors moved at a realistic pace to "
                + "lower body age) from the user's own data. Use it when they ask for a plan, want to get "
                + "younger or fitter, or want to change their plan. Pace easy (2 changes, 8 weeks), steady (3, 12) "
                + "or hard (all, 16), or goal_body_age for a target age. When they ask to change it (drop sleep, "
                + "add steps, go easier), call it again with include/exclude factor keys or names. It only "
                + "drafts: show the draft briefly and ask if they want to start it. Never invent factors or years."
        case .startAgesPlan:
            return "Start the plan you last drafted with suggest_get_younger_plan, replacing any running plan. "
                + "Call it ONLY after the user clearly said yes to that draft in their latest message "
                + "(\"start it\", \"yes\", \"go\"). Never on your own initiative and never for an undrafted plan."
        case .routines:
            return "Read the user's workout routines (each exercise with sets x reps and its main muscle) and what is "
                + "planned today and this week. Call it before drafting or adapting a routine."
        case .draftRoutine:
            return "Draft a workout routine. Either list exercises (library names; sets, reps, rest), or adapt an "
                + "existing one with based_on (a routine name, or \"today\" for today's) and avoid (body areas to keep "
                + "clear, e.g. legs when a leg hurts): everything that loads those areas, even as a supporting muscle, "
                + "is left out and safe swaps are offered. When the user changes it, call again with the full exercise "
                + "list. It only drafts: show it briefly and ask if they want to save it. Never invent exercises; pain "
                + "that is sharp, swelling or lasting gets advice to see a professional, not a workout."
        case .saveRoutine:
            return "Save the routine you last drafted with draft_routine. for_today=true puts it in today's slot in place "
                + "of the routine it adapts (the original stays for next time). Call it ONLY after the user clearly said "
                + "yes to that draft in their latest message. Never on your own initiative."
        case .calendar:
            return "Read the user's calendar: each event's start, end and title, from today for `days` days (default 2, "
                + "so today and tomorrow). Use it to weigh a busy day against their recovery, or to find a free slot for "
                + "a walk, a nap or a session. Titles are private: mention one only when it matters to the answer."
        case .addCalendarBlock:
            return "Add one block to the user's calendar, e.g. a 30-minute recovery walk in a free slot you found with "
                + "get_calendar. Give the title, the start as local time yyyy-MM-dd HH:mm, and minutes. It waits for the "
                + "user's tap before anything is added. Never move or delete their events."
        case .progress:
            return "Read the user's progress in Aura: the streak (days in a row with the band worn), the next trophy and "
                + "what it takes, the tiers closest to falling, medals held, and personal records (lifts, run and ride best "
                + "efforts). Use it for questions like 'what's my next trophy', 'what's my best bench' or 'how long is my "
                + "streak'. Pass exercise to narrow the lift records to one exercise. Quote only what it returns; never "
                + "invent a trophy, a tier or a record."
        }
    }

    /// JSON Schema for the tool's input (Anthropic `input_schema`). Only `recentWorkouts` takes an argument.
    var inputSchema: [String: Any] {
        switch self {
        case .dataCatalog:
            return [
                "type": "object",
                "properties": [
                    "query": [
                        "type": "string",
                        "description": "Optional concise topic words from the user's question, e.g. weight, sleep, ferritin or HRV. Narrows catalog discovery locally."
                    ]
                ]
            ]
        case .recentWorkouts:
            return [
                "type": "object",
                "properties": [
                    "limit": [
                        "type": "integer",
                        "description": "How many recent workouts to return (1–30). Defaults to 6."
                    ],
                    "days": [
                        "type": "integer",
                        "description": "How far back to search (1–3650 days). Defaults to 30."
                    ]
                ]
            ]
        case .personalPatterns:
            return [
                "type": "object",
                "properties": [
                    "limit": [
                        "type": "integer",
                        "description": "How many personal patterns to return (1–10). Defaults to 3."
                    ]
                ]
            ]
        case .timeline, .trainingLog:
            return [
                "type": "object",
                "properties": [
                    "days": ["type": "integer", "description": "How many days back, up to today (1-365). Defaults to 14."]
                ]
            ]
        case .plotMetric:
            return [
                "type": "object",
                "properties": [
                    "metric": [
                        "type": "string",
                        "description": "Which metric to chart: charge, effort, hrv, rhr, sleep, or any "
                            + "other metric key this user has data for."
                    ],
                    "days": [
                        "type": "integer",
                        "description": "How many days back to plot, up to today (7–3650). Defaults to 30."
                    ]
                ],
                "required": ["metric"]
            ]
        case .rememberFact:
            return [
                "type": "object",
                "properties": [
                    "fact": [
                        "type": "string",
                        "description": "One concise sentence stating the fact to remember."
                    ],
                    "category": [
                        "type": "string",
                        "enum": ["goal", "injury", "preference", "physiology", "schedule", "other"],
                        "description": "What the fact is about. Defaults to other."
                    ],
                    "importance": [
                        "type": "string",
                        "enum": ["pinned", "normal"],
                        "description": "pinned = must frame every reply (injuries, hard constraints); "
                            + "normal = surfaced when relevant. Defaults to normal."
                    ],
                    "confirmed_by_user": [
                        "type": "boolean",
                        "description": "true ONLY when the user stated this themselves, or explicitly "
                            + "agreed it is correct, in this conversation. false when you inferred it "
                            + "from their data or from something they implied. An injury, goal or "
                            + "physiology fact only frames later replies once it is confirmed, so pass "
                            + "true when they confirm one you already saved. Defaults to false."
                    ],
                    "valid_until": [
                        "type": "string",
                        "description": "Optional date this fact stops being true, as yyyy-MM-dd. Use it "
                            + "for anything temporary — an injury with an expected recovery date, a "
                            + "travel period, a training block. Omit for open-ended facts."
                    ]
                ],
                "required": ["fact"]
            ]
        case .updateFact:
            return [
                "type": "object",
                "properties": [
                    "old": ["type": "string", "description": "The gist of the existing fact to correct."],
                    "new": ["type": "string", "description": "The corrected fact, one concise sentence."]
                ],
                "required": ["old", "new"]
            ]
        case .forgetFact:
            return [
                "type": "object",
                "properties": [
                    "fact": ["type": "string", "description": "The gist of the fact to forget."]
                ],
                "required": ["fact"]
            ]
        case .searchPastConversations:
            // NOTHING is required: a purely temporal question ("what did I ask you yesterday?") has no
            // keywords, and a purely topical one needs no date. Requiring `query` is what made the
            // temporal case unanswerable.
            return [
                "type": "object",
                "properties": [
                    "query": [
                        "type": "string",
                        "description": "Keywords describing what to find. Omit for a purely "
                            + "time-based lookup."
                    ],
                    "on_days_ago": [
                        "type": "integer",
                        "minimum": 0,
                        "maximum": 365,
                        "description": "Limit to ONE calendar day: 0 = today, 1 = yesterday, 2 = the "
                            + "day before. Use this for 'what did I ask you yesterday'."
                    ],
                    "since_days": [
                        "type": "integer",
                        "minimum": 1,
                        "maximum": 365,
                        "description": "Limit to the last N days (a window, not a single day). Use for "
                            + "'earlier this week'."
                    ]
                ]
            ]
        case .logFast:
            return [
                "type": "object",
                "properties": [
                    "action": ["type": "string", "enum": ["start", "end"], "description": "Start a fast or end the one running."],
                    "minutes_ago": ["type": "integer", "description": "How long ago it began or ended (0–1440). 0 or omitted = now."]
                ],
                "required": ["action"]
            ]
        case .logCaffeine:
            return [
                "type": "object",
                "properties": [
                    "mg": [
                        "type": "number",
                        "description": "Estimated caffeine in milligrams. Omit if genuinely unknown."
                    ],
                    "minutes_ago": [
                        "type": "integer",
                        "description": "How many minutes ago it was consumed. Defaults to 0 (just now)."
                    ]
                ]
            ]
        case .logJournal:
            return [
                "type": "object",
                "properties": [
                    "behavior": [
                        "type": "string",
                        "description": "Short behaviour name, e.g. \"Alcohol\", \"Sauna\", \"Meditation\", \"Late meal\"."
                    ],
                    "answered_yes": [
                        "type": "boolean",
                        "description": "For yes/no behaviours: true = the user did it today."
                    ],
                    "value": [
                        "type": "number",
                        "description": "For numeric behaviours (e.g. drinks count) instead of answered_yes."
                    ],
                    "day": [
                        "type": "string",
                        "description": "The day it applies to: yyyy-MM-dd, or \"yesterday\". Defaults to the app's today, which runs until the user sleeps."
                    ]
                ],
                "required": ["behavior"]
            ]
        case .logLabMarker:
            return [
                "type": "object",
                "properties": [
                    "marker": [
                        "type": "string",
                        "description": "Marker name, e.g. \"Vitamin D\", \"Ferritin\", \"Weight\", \"Magnesium dose\"."
                    ],
                    "value": ["type": "number", "description": "The numeric value."],
                    "unit": ["type": "string", "description": "Unit, e.g. \"ng/mL\", \"kg\", \"mg\". Empty if none."],
                    "day": [
                        "type": "string",
                        "description": "The day it applies to, yyyy-MM-dd. Defaults to today."
                    ]
                ],
                "required": ["marker", "value"]
            ]
        case .sleepDetail:
            return [
                "type": "object",
                "properties": [
                    "nights": [
                        "type": "integer",
                        "description": "How many recent nights to include (1–14). Defaults to 7."
                    ]
                ]
            ]
        case .rangeReport:
            return [
                "type": "object",
                "properties": [
                    "days": [
                        "type": "integer",
                        "description": "Window length in days (7–365). Defaults to 7 (weekly review)."
                    ]
                ]
            ]
        case .trainingPreferences:
            return [
                "type": "object",
                "properties": [
                    "days": [
                        "type": "integer",
                        "description": "How far back to inspect planning decisions (30–365 days). Defaults to 180."
                    ]
                ]
            ]
        case .metricHistory:
            return [
                "type": "object",
                "properties": [
                    "metric": [
                        "type": "string",
                        "description": "Metric key, e.g. weight, hrv, resting_hr, sleep_total_min or steps."
                    ],
                    "days": [
                        "type": "integer",
                        "description": "How far back to analyse (7–3650 days). Defaults to 365."
                    ],
                    "source": [
                        "type": "string",
                        "enum": ["auto", "my-whoop", "apple-health", "health-connect", "oura", "garmin", "fitbit"],
                        "description": "Optional named local source. Default auto selects the source with the widest usable coverage."
                    ]
                ],
                "required": ["metric"]
            ]
        case .proposePlan:
            return [
                "type": "object",
                "properties": [
                    "day": [
                        "type": "string",
                        "description": "The day it's for, yyyy-MM-dd. Defaults to today."
                    ],
                    "sport": [
                        "type": "string",
                        "description": "The activity, e.g. \"Zone 2 ride\", \"CrossFit\", \"Easy run\". "
                            + "Prefer wording that matches the user's own logged sports."
                    ],
                    "intent": [
                        "type": "string",
                        "enum": ["rest", "easy", "moderate", "hard", "mobility"],
                        "description": "How hard the session is meant to be."
                    ],
                    "zone": [
                        "type": "integer",
                        "description": "The HR zone (1–5) the session is meant to be held in, when the "
                            + "session has one. Pass this whenever you name a zone in your reply."
                    ],
                    "duration_min": [
                        "type": "integer",
                        "description": "How long the session should last, in minutes. Pass this whenever "
                            + "you name a duration in your reply."
                    ],
                    "target_effort": [
                        "type": "number",
                        "description": "Optional target Effort for the session (0–100). If you pass zone "
                            + "and duration_min, the app COMPUTES this from the user's own zones and "
                            + "overrides an unreachable value — Effort is a consequence of intensity × "
                            + "duration, not a number you may choose. Prefer to omit it and use what the "
                            + "app returns."
                    ],
                    "rationale": [
                        "type": "string",
                        "description": "One line on WHY this session, citing their numbers. They'll see "
                            + "it again when reviewing the plan."
                    ],
                    "time": [
                        "type": "string",
                        "description": "Optional time of day, HH:mm, if the user named one."
                    ],
                    "goal_id": [
                        "type": "string",
                        "description": "Legacy single active-goal UUID. Prefer goal_ids when one activity supports several goals."
                    ],
                    "goal_ids": [
                        "type": "array",
                        "items": ["type": "string"],
                        "description": "Optional active-goal UUIDs this session may support. These are suggestions; the user confirms them when accepting."
                    ]
                ],
                "required": ["sport", "intent"]
            ]
        case .proposeGoalSetup:
            let goalProperties: [String: Any] = [
                "operation": ["type": "string", "enum": ["create", "update"]],
                "goal_id": ["type": "string", "description": "Exact active goal UUID for update."],
                "kind": ["type": "string", "enum": CoachGoal.Kind.allCases.map(\.rawValue)],
                "title": ["type": "string"],
                "baseline": ["type": "number", "description": "Only when explicitly stated by the user."],
                "target": ["type": "number"],
                "target_date": ["type": "string", "description": "Optional yyyy-MM-dd."],
                "use_current_baseline": ["type": "boolean", "description": "Ask the app to resolve a local measured baseline."],
                "motivation_tags": ["type": "array", "items": ["type": "string", "enum": CoachGoal.MotivationTag.allCases.map(\.rawValue)]],
            ]
            let routineProperties: [String: Any] = [
                "operation": ["type": "string", "enum": ["create", "update"]],
                "action_id": ["type": "string", "description": "Exact routine UUID for update."],
                "title": ["type": "string"],
                "type": ["type": "string", "enum": ["steps", "workout", "manual"]],
                "minimum_steps": ["type": "integer"],
                "sports": ["type": "array", "items": ["type": "string"]],
                "minimum_minutes": ["type": "integer"],
                "schedule": ["type": "string", "enum": ["daily", "weekdays"]],
                "weekdays": ["type": "array", "items": ["type": "integer", "minimum": 1, "maximum": 7]],
                "goal_ids": ["type": "array", "items": ["type": "string"], "description": "Exact active goal UUIDs."],
                "supports_setup_goal": ["type": "boolean", "description": "Also link this routine to the goal in this draft."],
            ]
            return [
                "type": "object",
                "properties": [
                    "goal": ["type": "object", "properties": goalProperties],
                    "routines": ["type": "array", "maxItems": 5,
                                 "items": ["type": "object", "properties": routineProperties]],
                    "rationale": ["type": "string", "description": "Short reason for this setup."],
                ]
            ]
        case .sessionOutlook:
            return [
                "type": "object",
                "properties": [
                    "sport": [
                        "type": "string",
                        "description": "The activity to size up, e.g. \"CrossFit\"."
                    ],
                    "swap_from": [
                        "type": "string",
                        "description": "Optional: the activity it would REPLACE, to compare the two."
                    ],
                    "planned_effort": [
                        "type": "number",
                        "description": "Optional expected Effort (0–100) for the session."
                    ],
                    "planned_sleep_hours": [
                        "type": "number",
                        "description": "Optional sleep hours tonight; defaults to the user's typical."
                    ]
                ],
                "required": ["sport"]
            ]
        case .simulateDay:
            return [
                "type": "object",
                "properties": [
                    "effort": [
                        "type": "number",
                        "description": "Hypothetical Effort for today (0–100)."
                    ],
                    "sleep_hours": [
                        "type": "number",
                        "description": "Hypothetical sleep hours tonight."
                    ]
                ],
                "required": ["sleep_hours"]
            ]
        case .planAdherence:
            return [
                "type": "object",
                "properties": [
                    "days": [
                        "type": "integer",
                        "description": "How many days back to review (1–30). Defaults to 7."
                    ]
                ]
            ]
        case .myLogs:
            return [
                "type": "object",
                "properties": [
                    "kind": [
                        "type": "string",
                        "enum": ["caffeine", "journal", "lab", "hydration", "mood"],
                        "description": "Which log to read back."
                    ],
                    "days": [
                        "type": "integer",
                        "description": "How many days back to include (1–90). Defaults to 14."
                    ]
                ],
                "required": ["kind"]
            ]
        case .sensitiveLogs:
            return [
                "type": "object",
                "properties": [
                    "days": ["type": "integer", "description": "How many days back to include (1–90). Defaults to 14."]
                ]
            ]
        case .zoneMinutes:
            return [
                "type": "object",
                "properties": [
                    "days": [
                        "type": "integer",
                        "description": "How many days back to total (1–90). Defaults to 7."
                    ]
                ]
            ]
        case .estimateSessionEffort:
            return [
                "type": "object",
                "properties": [
                    "zone": [
                        "type": "integer",
                        "description": "The HR zone the session is held in, 1–5."
                    ],
                    "duration_min": [
                        "type": "integer",
                        "description": "How long the session lasts, in minutes."
                    ]
                ],
                "required": ["zone", "duration_min"]
            ]
        case .suggestAgesPlan:
            return [
                "type": "object",
                "properties": [
                    "pace": ["type": "string", "enum": ["easy", "steady", "hard"],
                             "description": "How hard to push. Defaults to steady."],
                    "goal_body_age": ["type": "number",
                                      "description": "A body age the user wants to reach; sets the weeks instead of the pace."],
                    "include": ["type": "array", "items": ["type": "string"],
                                "description": "Factor keys or names the user asked to add."],
                    "exclude": ["type": "array", "items": ["type": "string"],
                                "description": "Factor keys or names the user asked to leave out."]
                ]
            ]
        case .startAgesPlan:
            return ["type": "object", "properties": [String: Any]()]
        case .progress:
            return ["type": "object",
                    "properties": ["exercise": ["type": "string",
                                                "description": "Optional exercise name for its lift records, e.g. bench press."]]]
        case .routines:
            return ["type": "object", "properties": [String: Any]()]
        case .draftRoutine:
            return [
                "type": "object",
                "properties": [
                    "title": ["type": "string", "description": "Optional name for the routine."],
                    "based_on": ["type": "string", "description": "A routine name to adapt, or \"today\" for today's planned routine."],
                    "avoid": ["type": "array", "items": ["type": "string",
                              "enum": ["legs", "knees", "hips", "ankles", "lower_back", "back", "shoulders", "chest",
                                       "arms", "elbows", "wrists", "core", "neck"]],
                              "description": "Body areas to keep clear (sore or injured)."],
                    "exercises": ["type": "array", "description": "The full exercise list, when drafting or changing one.",
                                  "items": ["type": "object",
                                            "properties": ["name": ["type": "string"], "sets": ["type": "integer"],
                                                           "reps_low": ["type": "integer"], "reps_high": ["type": "integer"],
                                                           "rest_sec": ["type": "integer"]],
                                            "required": ["name"]]]
                ]
            ]
        case .saveRoutine:
            return ["type": "object",
                    "properties": ["for_today": ["type": "boolean", "description": "Put it in today's slot."]]]
        case .calendar:
            return ["type": "object",
                    "properties": ["days": ["type": "integer", "minimum": 1, "maximum": 7,
                                            "description": "How many days from today. 2 = today and tomorrow."]]]
        case .addCalendarBlock:
            return ["type": "object",
                    "properties": [
                        "title": ["type": "string", "description": "Short, e.g. Recovery walk."],
                        "start": ["type": "string", "description": "Local start, yyyy-MM-dd HH:mm."],
                        "minutes": ["type": "integer", "minimum": 5, "maximum": 240]
                    ],
                    "required": ["title", "start", "minutes"]]
        default:
            return ["type": "object", "properties": [String: Any]()]
        }
    }

    /// Anthropic tool descriptor: `{ name, description, input_schema }`.
    var anthropicSpec: [String: Any] {
        ["name": rawValue, "description": description, "input_schema": inputSchema]
    }

    /// Chat-completions (OpenRouter) function descriptor — same underlying schema as
    /// `anthropicSpec`, wrapped in the `{type: "function", function: {...}}` shape those APIs expect.
    var openAIFunctionSpec: [String: Any] {
        ["type": "function", "function": ["name": rawValue, "description": description, "parameters": inputSchema]]
    }
    /// Gemini's `functionDeclarations` entry. Same name/description/schema as the other two, but the
    /// schema is passed through `CoachTool.geminiSchema` first: Gemini validates against its own `Schema`
    /// type, a SUBSET of JSON Schema, and rejects the whole request when it meets a keyword it doesn't
    /// model — `minimum`/`maximum` appear in several of our schemas. A rejected request means no tools at
    /// all, so the reduction is what makes tool-calling work here rather than a nicety.
    var geminiFunctionSpec: [String: Any] {
        ["name": rawValue, "description": description, "parameters": Self.geminiSchema(inputSchema)]
    }

    /// Recursively keep only the JSON-Schema keywords Gemini's `Schema` models. Everything else is
    /// dropped rather than translated: a bound like `minimum` is advisory here — the tool's own dispatch
    /// clamps its inputs anyway (`intArg`, the `limit`/`days` defaults), so losing it costs nothing,
    /// whereas sending it costs the entire tool list.
    static func geminiSchema(_ schema: [String: Any]) -> [String: Any] {
        let supported: Set<String> = ["type", "description", "properties", "required", "items",
                                      "enum", "format", "nullable"]
        var out: [String: Any] = [:]
        for (key, value) in schema where supported.contains(key) {
            switch value {
            case let nested as [String: Any]:
                // `properties` is a map of name → schema; `items` is a schema. Both recurse, and for
                // `properties` each VALUE is itself a schema, so the recursion has to go one level in.
                if key == "properties" {
                    var props: [String: Any] = [:]
                    for (name, sub) in nested {
                        props[name] = (sub as? [String: Any]).map { geminiSchema($0) } ?? sub
                    }
                    out[key] = props
                } else {
                    out[key] = geminiSchema(nested)
                }
            default:
                out[key] = value
            }
        }
        return out
    }
}

// MARK: - Provider capability

/// What a tool-calling round produced: the reply text, and every tool actually called to ground it, in
/// call order (a name may repeat across rounds) — the "evidence chain" P6 surfaces per message so a user
/// can see what the answer is actually based on, not just read a claim.
struct CoachToolReply {
    let text: String
    let toolsUsed: [String]
    var ending: CoachReplyEnding = .complete
    /// One line per request (stop reason, block types, counts), for the eval. No words of the reply.
    var trace: [String] = []
}

/// A provider client that can run a tool-use loop. Providers opt in by conforming (see
/// `AnthropicClient`); the engine falls back to plain `send` for those that don't. Declared here
/// rather than in `AIProvider.swift` so tracking the upstream repo never conflicts on the protocol.
protocol ToolCallingClient {
    /// Run a multi-round tool-use conversation and return the final assistant text plus which tools
    /// grounded it. `runTool` executes a tool call by name and returns a compact text result to feed
    /// back to the model.
    func sendWithTools(
        key: String,
        model: String,
        systemPrompt: String,
        messages: [(role: ChatMessage.Role, content: String)],
        tools: [CoachTool],
        runTool: (String, [String: Any]) async -> String,
        session: URLSession
    ) async throws -> CoachToolReply
}

// MARK: - Engine: tool availability + execution

extension AICoachEngine {

    /// The "did you mean…?" tail on a failed `forget_fact` / `update_fact`. The match those tools use is
    /// deliberately strict — deleting the wrong memory is the costlier error — but a bare "no matching
    /// fact found" left the model with nowhere to go, so a phrasing that missed by one word simply
    /// failed. Naming near misses is not acting on them; the destructive path keeps its strict rule.
    static func nearMissHint(for query: String) -> String {
        let candidates = CoachMemory.shared.candidates(for: query)
        guard !candidates.isEmpty else { return "" }
        let list = candidates.map { "\"\($0.text)\"" }.joined(separator: ", ")
        return " Close, but not close enough to act on: \(list). "
            + "Ask the user which one they mean, then call the tool again with that exact wording."
    }

    /// The tools offered to the model, honouring per-purpose consent (`toolConsent`, #coach-tool-consent):
    /// a tool whose `CoachPurpose` group isn't enabled is left OUT of the offered list entirely, rather
    /// than offered and then refused — the model never spends a round discovering it can't call something.
    var coachTools: [CoachTool] {
        guard dataConsent else { return [] }
        let grants = SveaDataGrants.load()
        // Svea no longer proposes sessions (6 Nov 2026): planning lives in Fitness, and her suggestion
        // cards duplicated it. The tool stays defined so old proposals and their history still read.
        // No screen reviews goal drafts (9 Dec 2026), so `proposeGoalSetup` stays defined only so old chats
        // still name the step.
        return CoachTool.allCases.filter {
            $0 != .proposePlan && $0 != .proposeGoalSetup && SveaDataGrantPolicy.mayOffer($0, grants: grants)
        }
    }

    /// The locally enforced first decision before a tool-capable provider sees its tool list. Purpose
    /// consent answers "may this category ever be used?"; this policy answers the narrower per-turn
    /// question "does this wording justify opening it now?". It keeps broad history discovery and direct
    /// structured-log reads out of ordinary coaching turns while retaining current-data tools.
    func coachTools(for question: String, journalQuestions: [String] = []) -> [CoachTool] {
        coachTools(for: question,
                   routing: CoachQuestionRouting.lexicon(
                        for: question,
                        knownJournalQuestions: Self.knownJournalQuestions(journalQuestions)))
    }

    /// The catalog is local user settings, not provider context. It includes custom fields even before
    /// the first answer is recorded; imported fields are supplied by the caller from the local store.
    static func knownJournalQuestions(_ imported: [String]) -> [String] {
        JournalCatalogStore()
            .resolvedItems(imported: imported)
            .flatMap { [$0.canonical, $0.display] }
    }

    /// The same policy over routing flags that were resolved ELSEWHERE — by the lexicon for the
    /// languages it speaks, by the cheap model for the ones it doesn't (`questionRouting(for:)`).
    /// The policy itself is unchanged and stays synchronous and pure over its inputs.
    func coachTools(for question: String, routing: CoachQuestionRouting) -> [CoachTool] {
        let historyRequested = routing.historyDays != nil
        let catalogRequested = routing.wantsDataCatalog
        let logsRequested = routing.wantsPersonalLogs
        // The narrowing below needs a question that was understood: without this, every question in Spanish,
        // Russian or Georgian passed for a workout history one and Svea was left with two tools.
        if historyRequested, !routing.unknown {
            if routing.wantsWorkoutHistory {
                // Historical workout questions must never be diverted into Lab Book or generic pattern
                // tools. The workout reader now accepts the requested multi-year window itself.
                return coachTools.filter { $0 == .recentWorkouts || $0 == .plotMetric }
            }
            // A numeric/imported long-history question has one deterministic route: discover the local
            // metric key if necessary, then run the provenance-preserving timeline. Keeping logs and
            // personal-pattern tools out is what prevents "weight last year" from searching Lab Book.
            return coachTools.filter { $0 == .dataCatalog || $0 == .metricHistory || $0 == .plotMetric }
        }
        return coachTools.filter { tool in
            switch tool {
            case .metricHistory: return historyRequested
            case .dataCatalog: return catalogRequested
            case .myLogs: return logsRequested && !CoachSensitiveJournalPolicy.questionNamesSensitiveTopic(question)
            case .sensitiveLogs:
                return logsRequested && CoachSensitiveJournalPolicy.questionNamesSensitiveTopic(question)
            default: return true
            }
        }
    }

    /// Resolve the four routing decisions for a question — the lexicon where it applies, the cheap model
    /// where it doesn't.
    ///
    /// English and German go through `CoachLocalQueryRouter` exactly as before: no extra request, no
    /// latency, and its existing tests stay the specification. Every other language used to get a silent
    /// "no" on all four (see `CoachQuestionRouting`), so it is routed through the cheap model instead —
    /// the same one already used for summaries and card reads. Any failure, or no cheap model at all,
    /// falls back to the lexicon: the worst case is today's behaviour, never worse.
    ///
    /// Results are cached by question text, so a Retry or a Regenerate over the same question never pays
    /// twice.
    func questionRouting(for question: String, journalQuestions: [String] = []) async -> CoachQuestionRouting {
        let known = Self.knownJournalQuestions(journalQuestions)
        let lexicon = CoachQuestionRouting.lexicon(for: question, knownJournalQuestions: known)
        guard !CoachQuestionLanguage.lexiconCovers(question) else { return lexicon }
        // A language the lexicon doesn't speak gets every tool. A model call here would delay her first
        // word by a whole round trip to decide something the tools already handle.
        return .undetermined
    }

    /// The classifier's instruction. Deliberately asks for a tiny fixed JSON object rather than prose:
    /// a small, cheap model is reliable at this shape, and anything it returns that doesn't parse falls
    /// back to the lexicon rather than opening a tool on a guess.
    nonisolated static let routingClassifierSystemPrompt = """
    You classify ONE health-app question. Answer with a single JSON object and nothing else:
    {"history_days": <integer or null>, "workout_history": <bool>, "data_catalog": <bool>, \
    "personal_logs": <bool>}
    history_days: the number of days of PAST data the question explicitly asks for (a year = 365, \
    "last 3 months" = 90); null when the question is about right now, today, or general advice.
    workout_history: true only when that past-data question is about workouts, training or sessions.
    data_catalog: true when the user asks WHICH data or metrics exist for them.
    personal_logs: true when the question asks about their own diary, journal, caffeine, hydration, \
    mood or lab-marker entries.
    Default to false and null. Do not explain.
    """

    /// Parse the classifier's JSON. Tolerant of a model wrapping it in prose or a code fence, strict
    /// about the shape: no object, no routing.
    nonisolated static func parseRouting(_ reply: String) -> CoachQuestionRouting? {
        guard let start = reply.firstIndex(of: "{"), let end = reply.lastIndex(of: "}"), start < end,
              let data = String(reply[start...end]).data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else { return nil }
        func flag(_ key: String) -> Bool {
            if let b = object[key] as? Bool { return b }
            if let n = object[key] as? NSNumber { return n.boolValue }
            return false
        }
        var days: Int?
        if let n = object["history_days"] as? NSNumber, !(object["history_days"] is NSNull) {
            // Same clamp the metric-history tool applies, so a hallucinated 99999 can't widen the window.
            days = max(1, min(n.intValue, 3_650))
        }
        return CoachQuestionRouting(historyDays: days,
                                    wantsWorkoutHistory: flag("workout_history"),
                                    wantsDataCatalog: flag("data_catalog"),
                                    wantsPersonalLogs: flag("personal_logs"))
    }

    /// True when the current turn should use the tool-use path: the user has granted data access, tools
    /// exist, and the chosen provider can run them. When false, the engine keeps the plain text-context path.
    ///
    /// OpenRouter fronts 300+ models from many vendors, and not every one of them can take tool
    /// definitions at all — the gate below additionally requires the SELECTED model to be confirmed
    /// tool-capable (`openRouterToolCapableModels`, populated by `refreshModels()` from the same
    /// `/models` response that lists the model). Before a first refresh that set is empty, so a fresh
    /// OpenRouter connection safely uses the context path rather than guessing a model can take tools
    /// and sending it a request it silently mishandles.
    var toolCallingActive: Bool {
        guard dataConsent, !SveaDataGrants.load().allowed.isEmpty,
              !coachTools.isEmpty, provider.client is ToolCallingClient else { return false }
        if provider == .openRouter { return openRouterToolCapableModels.contains(model) }
        return true
    }

    /// The context actually sent on the tool path — now ONLY the LIVING data: what's already on the
    /// table (pending proposals + commitments). The stable "you have tools, fetch before advising"
    /// prose moved to the CACHED system block (`AICoachEngine.toolModeClause`), where it's paid once
    /// rather than re-sent uncached in this user message every round. Without the plan block the model
    /// would be blind to its own pending proposals exactly when `propose_plan` is callable and re-propose
    /// them; `buildFullContext()` carries `planContextBlock()` on the non-tool path, so the tool path
    /// carries it here. Empty when nothing is pending — `wirePairs` then sends the question alone rather
    /// than wrapping a "Question:" scaffold around nothing.
    ///
    /// Two things may ride alongside the plan block when their own purpose grants are on, both fixing
    /// the same reported failure ("what did I ask you yesterday?" → "I don't have that"):
    ///   • the CLOCK, because the tool path carried no date at all, so the model had nothing to resolve
    ///     a relative day against — `buildFullContext()` gets it via `buildContext()`, this path got
    ///     nothing;
    ///   • a THREAD INDEX (titles + dates), because the model otherwise has no reason to believe past
    ///     conversations exist and never calls `search_past_conversations`. Titles-only keeps it cheap;
    ///     the tool fetches the content on demand.
    /// Neither belongs in the system prompt: that block carries Anthropic's `cache_control` breakpoint,
    /// and a per-request clock would invalidate the prefix cache on every turn.
    var toolModeContext: String {
        // The seven HTML grants contain neither past-conversation memory nor a general goals/planning
        // category. Both stay local; offering an Effort grant is not permission to send saved goals.
        // All of it was agreed to when the AI companion went on.
        let includeMemory = true
        let includePlanning = true
        let head = clockLine() + "\n\n" + CoachAccuracy.snapshot(days: repo.days)
        return Self.assembledToolModeContext(
            clock: head,
            threadIndex: includeMemory
                ? [CoachRecentContext.block(conversations, activeID: activeConversationID), recentThreadsIndex()]
                    .filter { !$0.isEmpty }.joined(separator: "\n\n")
                : "",
            plan: includePlanning ? (planContextBlock() ?? "") : "",
            includeMemory: includeMemory,
            includePlanning: includePlanning
        )
    }

    /// Small pure boundary for the lean tool context. Keeping the filtering here makes it directly
    /// testable that a disabled purpose cannot leak its already-computed local text onto the wire.
    static func assembledToolModeContext(clock: String, threadIndex: String, plan: String,
                                         includeMemory: Bool, includePlanning: Bool) -> String {
        [clock, includeMemory ? threadIndex : "", includePlanning ? plan : ""]
            .filter { !$0.isEmpty }
            .joined(separator: "\n\n")
    }

    /// An OPTIONAL integer argument, nil when the model omitted it. The inline
    /// `(x as? Int) ?? Int(x as? Double ?? default)` pattern used elsewhere in this dispatcher can't
    /// express "absent" — it has to invent a default — and here absent is meaningful: no `on_days_ago`
    /// means "don't filter by day at all", not "day 0". Providers also vary on whether a JSON integer
    /// arrives as `Int`, `Double` or a numeric `String`, so all three are accepted.
    static func intArg(_ raw: Any?) -> Int? {
        if let i = raw as? Int { return i }
        if let d = raw as? Double { return Int(d) }
        if let s = raw as? String { return Int(s.trimmingCharacters(in: .whitespaces)) }
        return nil
    }

    /// Execute one tool call and return a compact text result. Routes to the same consent-gated summaries
    /// the text-context path uses, so the no-raw-egress posture holds. Unknown names, missing overall data
    /// access, and a purpose the user hasn't granted are all reported as plain text so the model can
    /// recover gracefully rather than erroring out.
    func runCoachTool(_ name: String, input: [String: Any], allowedTools: Set<CoachTool>? = nil) async -> String {
        guard dataConsent else {
            return "The user has not granted data access, so their metrics are unavailable. "
                + "Coach generally and invite them to enable data access."
        }
        guard let tool = CoachTool(rawValue: name) else {
            return "Unknown tool \"\(name)\"."
        }
        // Read the seven-category policy FRESH for every tool round. A person can revoke a grant while a
        // request is in flight; a stale provider tool call must then fail locally rather than execute
        // under the grant snapshot from the start of the request.
        let sveaGrants = SveaDataGrants.load()
        guard SveaDataGrantPolicy.mayOffer(tool, grants: sveaGrants),
              sveaRuntimeAllows(tool, input: input, grants: sveaGrants) else {
            return "The user hasn't enabled that kind of access in Privacy & data → Data access, so this "
                + "isn't available."
        }
        guard allowedTools?.contains(tool) ?? true else {
            return "The local data policy did not approve that kind of access for this question. "
                + "Only use it after the user explicitly asks for that history, inventory or log."
        }
        switch tool {
        case .dataCatalog:
            return await dataCatalogTool(query: input["query"] as? String)
        case .biometricSummary:
            var block = buildContext(includeGoals: false)
            if let confidence = await chargeConfidenceBlock() { block += "\n\n" + confidence }
            if let heart = await fitbitHeartLine() { block += "\n\n" + heart }
            return block
        case .recentWorkouts:
            let raw = (input["limit"] as? Int) ?? Int(input["limit"] as? Double ?? 6)
            let limit = max(1, min(raw, 30))
            let rawDays = (input["days"] as? Int) ?? Int(input["days"] as? Double ?? 30)
            return await recentWorkoutsBlock(limit: limit, days: max(1, min(rawDays, 3_650)))
        case .stressIndex:
            return await stressIndexLine()
                ?? "Not enough clean R-R data today to compute a stress index yet."
        case .personalPatterns:
            // The `.patterns` purpose guard above already covers this — no separate check needed here.
            let raw = (input["limit"] as? Int) ?? Int(input["limit"] as? Double ?? 3)
            let limit = max(1, min(raw, 10))
            let block = await onDeviceSignalsBlock(
                limit: limit,
                includeLabBook: sveaGrants.allows(.labs),
                includeSensitiveLogs: sveaGrants.allows(.tender)
            )
            return block.isEmpty ? "No strong personal patterns have emerged yet." : block
        case .timeline:
            return await timelineTool(days: max(1, min(Self.intArg(input["days"]) ?? 14, 365)))
        case .trainingLog:
            return await trainingLogTool(days: max(1, min(Self.intArg(input["days"]) ?? 30, 365)))
        case .plotMetric:
            let metric = (input["metric"] as? String) ?? ""
            let days = (input["days"] as? Int) ?? Int(input["days"] as? Double ?? 30)
            return await handlePlotMetric(metric: metric, days: days)
        case .rememberFact:
            let fact = (input["fact"] as? String) ?? ""
            let cleanFact = fact.trimmingCharacters(in: .whitespacesAndNewlines)
            let category = (input["category"] as? String)
                .flatMap(CoachMemory.Category.init(rawValue:)) ?? .other
            let importance = (input["importance"] as? String)
                .flatMap(CoachMemory.Importance.init(rawValue:)) ?? .normal
            let confirmedByUser = (input["confirmed_by_user"] as? Bool) ?? false
            let validUntil = CoachMemory.expiryDate(from: input["valid_until"] as? String)
            guard CoachMemory.shared.add(fact,
                                         category: category,
                                         importance: importance,
                                         source: .coachTool,
                                         referenceID: activeConversation?.isUnsaved == true ? nil : activeConversationID?.uuidString,
                                         confirmedByUser: confirmedByUser,
                                         validUntil: validUntil) else {
                if cleanFact.isEmpty { return "Nothing saved (the fact was empty)." }
                return "Nothing saved: coach memory is full of pinned or more strongly verified facts. "
                    + "Ask the user to review Coach memory and remove a fact before trying again."
            }
            // Say which of the two states it landed in. A fact the coach INFERRED about an injury, goal
            // or physiology is stored unconfirmed and is deliberately kept out of the block that frames
            // every reply, so reporting a bare "Remembered" would tell the model it had achieved
            // something it hasn't — and it would never think to ask the user to confirm.
            let stored = CoachMemory.shared.firstMatch(fact)
            if let stored { memoryWrites.append(stored.id) }
            if stored?.verification == .pendingConfirmation {
                return "Saved, but UNCONFIRMED: \(fact). Ask the user to confirm it, then call "
                    + "remember_fact again with confirmed_by_user set to true."
            }
            return "Remembered: \(fact)"
        case .updateFact:
            let old = (input["old"] as? String) ?? ""
            let new = (input["new"] as? String) ?? ""
            guard let match = CoachMemory.shared.firstMatch(old) else {
                return "No matching fact found to update; use remember_fact to add it instead."
                    + Self.nearMissHint(for: old)
            }
            memoryWrites.append(match.id)
            return CoachMemory.shared.update(match.id, text: new)
                ? "Updated to: \(new)"
                : "Nothing updated (the new text was empty)."
        case .forgetFact:
            let fact = (input["fact"] as? String) ?? ""
            guard let match = CoachMemory.shared.firstMatch(fact) else {
                return "No matching fact found to forget." + Self.nearMissHint(for: fact)
            }
            CoachMemory.shared.remove(match.id)
            return "Forgotten: \(match.text)"
        case .searchPastConversations:
            return searchPastConversations(query: (input["query"] as? String) ?? "",
                                           sinceDays: Self.intArg(input["since_days"]),
                                           onDaysAgo: Self.intArg(input["on_days_ago"]))
        case .logFast:
            let minsAgo = (input["minutes_ago"] as? Int) ?? Int(input["minutes_ago"] as? Double ?? 0)
            return await logFastTool(action: (input["action"] as? String) ?? "", minutesAgo: minsAgo)
        case .logCaffeine:
            let mg = (input["mg"] as? Double) ?? (input["mg"] as? Int).map(Double.init)
            let minsAgo = (input["minutes_ago"] as? Int) ?? Int(input["minutes_ago"] as? Double ?? 0)
            return logCaffeineTool(mg: mg, minutesAgo: minsAgo)
        case .logJournal:
            return await logJournalTool(
                behavior: (input["behavior"] as? String) ?? "",
                answeredYes: input["answered_yes"] as? Bool,
                value: (input["value"] as? Double) ?? (input["value"] as? Int).map(Double.init),
                day: input["day"] as? String
            )
        case .logLabMarker:
            let value = (input["value"] as? Double) ?? (input["value"] as? Int).map(Double.init)
            return await logLabMarkerTool(
                marker: (input["marker"] as? String) ?? "",
                value: value,
                unit: (input["unit"] as? String) ?? "",
                day: input["day"] as? String
            )
        case .sleepDetail:
            let nights = (input["nights"] as? Int) ?? Int(input["nights"] as? Double ?? 7)
            return await sleepDetailTool(nights: nights, includeVitals: sveaGrants.allows(.vitals))
        case .rangeReport:
            let days = (input["days"] as? Int) ?? Int(input["days"] as? Double ?? 7)
            return await rangeReportTool(days: days)
        case .trainingPreferences:
            let days = (input["days"] as? Int) ?? Int(input["days"] as? Double ?? 180)
            return trainingPreferencesTool(days: days)
        case .metricHistory:
            let days = (input["days"] as? Int) ?? Int(input["days"] as? Double ?? 365)
            return await metricHistoryTool(metric: (input["metric"] as? String) ?? "",
                                           days: days, source: input["source"] as? String)
        case .readiness:
            return readinessBlock()
        case .chargeDrivers:
            var block = chargeDriversBlock()
            if let confidence = await chargeConfidenceBlock() { block += "\n\n" + confidence }
            return block
        case .proposePlan:
            return await proposePlanTool(
                day: input["day"] as? String,
                sport: (input["sport"] as? String) ?? "",
                intent: (input["intent"] as? String) ?? "",
                targetEffort: (input["target_effort"] as? Double)
                    ?? (input["target_effort"] as? Int).map(Double.init),
                rationale: (input["rationale"] as? String) ?? "",
                time: input["time"] as? String,
                zone: Self.intArg(input["zone"]),
                durationMin: Self.intArg(input["duration_min"]),
                goalId: input["goal_id"] as? String,
                goalIds: input["goal_ids"] as? [String])
        case .proposeGoalSetup:
            return "Unknown tool \"\(name)\"."
        case .sessionOutlook:
            return await sessionOutlookTool(
                sport: (input["sport"] as? String) ?? "",
                swapFrom: input["swap_from"] as? String,
                plannedEffort: (input["planned_effort"] as? Double)
                    ?? (input["planned_effort"] as? Int).map(Double.init),
                plannedSleepHours: (input["planned_sleep_hours"] as? Double)
                    ?? (input["planned_sleep_hours"] as? Int).map(Double.init))
        case .simulateDay:
            let sleep = (input["sleep_hours"] as? Double)
                ?? (input["sleep_hours"] as? Int).map(Double.init)
            return await simulateDayTool(
                effort: (input["effort"] as? Double) ?? (input["effort"] as? Int).map(Double.init),
                sleepHours: sleep)
        case .planAdherence:
            let days = (input["days"] as? Int) ?? Int(input["days"] as? Double ?? 7)
            return await planAdherenceBlock(days: max(1, min(days, 30)))
        case .myLogs:
            let raw = (input["days"] as? Int) ?? Int(input["days"] as? Double ?? 14)
            return await myLogsTool(kind: (input["kind"] as? String) ?? "", days: max(1, min(raw, 90)))
        case .sensitiveLogs:
            let raw = (input["days"] as? Int) ?? Int(input["days"] as? Double ?? 14)
            return await myLogsTool(kind: "journal", days: max(1, min(raw, 90)), onlySensitive: true)
        case .zoneMinutes:
            let raw = (input["days"] as? Int) ?? Int(input["days"] as? Double ?? 7)
            return await zoneMinutesTool(days: max(1, min(raw, 90)))
        case .estimateSessionEffort:
            return await estimateSessionEffortTool(zone: Self.intArg(input["zone"]),
                                                   durationMin: Self.intArg(input["duration_min"]))
        case .suggestAgesPlan:
            let goal = (input["goal_body_age"] as? Double) ?? (input["goal_body_age"] as? Int).map(Double.init)
            return SveaAgesPlan.suggest(pace: input["pace"] as? String, goalAge: goal,
                                        include: input["include"] as? [String] ?? [],
                                        exclude: input["exclude"] as? [String] ?? [])
        case .startAgesPlan:
            return SveaAgesPlan.start()
        case .routines:
            return await SveaRoutines.overview(repo: repo)
        case .draftRoutine:
            let wanted = (input["exercises"] as? [[String: Any]] ?? []).compactMap { e -> SveaRoutines.Wanted? in
                guard let name = e["name"] as? String, !name.isEmpty else { return nil }
                return .init(name: name, sets: Self.intArg(e["sets"]), repsLow: Self.intArg(e["reps_low"]),
                             repsHigh: Self.intArg(e["reps_high"]), restSec: Self.intArg(e["rest_sec"]))
            }
            return await SveaRoutines.draftRoutine(repo: repo, title: input["title"] as? String,
                                                   basedOn: input["based_on"] as? String,
                                                   avoid: input["avoid"] as? [String] ?? [], exercises: wanted)
        case .saveRoutine:
            return await SveaRoutines.save(repo: repo, forToday: (input["for_today"] as? Bool) ?? false)
        case .calendar:
            return await SveaCalendar.events(days: Self.intArg(input["days"]) ?? 2)
        case .addCalendarBlock:
            return await SveaCalendar.add(title: (input["title"] as? String) ?? "", start: (input["start"] as? String) ?? "",
                                          minutes: Self.intArg(input["minutes"]) ?? 30)
        case .progress:
            return await SveaProgress.overview(repo: repo, exercise: input["exercise"] as? String, grants: sveaGrants)
        }
    }

    /// Runtime half of the seven-grant boundary for tools whose result depends on an argument. Unknown
    /// kinds and metrics are denied here before any local store is read.
    private func sveaRuntimeAllows(_ tool: CoachTool, input: [String: Any],
                                   grants: SveaDataGrants) -> Bool {
        if let required = SveaDataGrantPolicy.fixedRequirements(for: tool) {
            return grants.allowsAll(required)
        }
        switch tool {
        case .myLogs:
            switch ((input["kind"] as? String) ?? "").lowercased() {
            case "caffeine", "journal", "hydration": return grants.allows(.journal)
            case "mood": return grants.allows(.tender)
            case "lab": return grants.allows(.labs)
            default: return false
            }
        case .logJournal:
            let behavior = (input["behavior"] as? String) ?? ""
            return CoachSensitiveJournalPolicy.isSensitive(label: behavior)
                ? grants.allows(.tender) : grants.allows(.journal)
        case .progress:
            return SveaDataGrantPolicy.mayOffer(.progress, grants: grants)
        case .metricHistory, .plotMetric:
            if let source = input["source"] as? String,
               ["lab-book", "lab book"].contains(source.lowercased()) {
                return grants.allows(.labs)
            }
            guard let grant = SveaDataGrantPolicy.grantForMetric((input["metric"] as? String) ?? "")
            else { return false }
            return grants.allows(grant)
        default:
            return false
        }
    }
}

extension AICoachEngine {
    /// Everything logged, by day, newest first.
    func timelineTool(days: Int) async -> String {
        let to = Repository.localDayKey(Date())
        let from = Repository.localDayKey(Date().addingTimeInterval(-Double(days) * 86_400))
        // Period and cycle symptoms, Sober counters and slips are sensitive: only with the Sensitive logs grant. A locked
        // Sober is not read at all: an answer or a note on Today would name the habit.
        let sensitive = SveaDataGrants.load().allows(.tender), sober = sensitive && !SoberLock.shared.isOn
        let rows = await repo.logEntries(from: from, to: to)
            .filter { (sensitive || !CycleLog.isCycleItem($0.item)) && (sober || !DetoxLog.items.contains($0.item)) }
            // The journal's own rule: a partner, sex and illness need the same grant ("Woken by my partner").
            .filter { sensitive || !CoachSensitiveJournalPolicy.isSensitive(label: LogCatalog.item(id: $0.item)?.name ?? $0.item) }
            .sorted { $0.day > $1.day }
        guard !rows.isEmpty else { return "Nothing logged in the last \(days) days." }
        let time = DateFormatter()
        time.dateFormat = "HH:mm"
        let lines = rows.prefix(120).map { row -> String in
            let when = row.start.map { time.string(from: Date(timeIntervalSince1970: TimeInterval($0))) }
            let amount = row.amount.map { "\(String(format: "%g", $0))\(row.unit.map { " " + $0 } ?? "")" }
            // A journal "No" is kept as a row too: say so, or it reads as logged.
            let no = row.answer == false ? ": no" : ""
            return "\(row.day)\(when.map { " " + $0 } ?? ""): \(row.item)\(no)\(amount.map { ", " + $0 } ?? "")"
        }
        return "LOG, last \(days) days. Only what was logged:\n" + lines.joined(separator: "\n")
    }

    /// Strength work and body measurements.
    func trainingLogTool(days: Int) async -> String {
        guard let store = await repo.storeHandle() else { return "No training data available." }
        let now = Int(Date().timeIntervalSince1970)
        let device = repo.deviceId
        let sessions = (try? await store.liftSessions(deviceId: device, fromTs: now - days * 86_400, toTs: now)) ?? []
        var lines = ["STRENGTH, last \(days) days:"]
        if sessions.isEmpty { lines.append("No strength sessions logged.") }
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")   // Gregorian whatever calendar the phone uses
        day.dateFormat = "yyyy-MM-dd"
        for session in sessions.sorted(by: { $0.startTs > $1.startTs }).prefix(20) {
            let sets = (try? await store.liftSets(sessionId: session.id)) ?? []
            let exercises = Dictionary(grouping: sets, by: \.exercise).map { name, rows in
                "\(name): " + rows.sorted { $0.setIndex < $1.setIndex }.map { set in
                    "\(set.weightKg.map { String(format: "%g kg", $0) } ?? "bodyweight") x \(set.reps.map(String.init) ?? "?")"
                }.joined(separator: ", ")
            }
            lines.append("\(day.string(from: Date(timeIntervalSince1970: TimeInterval(session.startTs)))): "
                + (exercises.isEmpty ? "no sets recorded" : exercises.sorted().joined(separator: "; ")))
        }
        var measured = (try? await store.bodyMeasurements(deviceId: device)) ?? []
        #if os(iOS)
        measured = NoopScaleData.calibrated(measured)
        #endif
        let body = measured
            .filter { $0.ts >= now - days * 86_400 }.sorted { $0.ts > $1.ts }
        lines.append("BODY MEASUREMENTS, last \(days) days:")
        if body.isEmpty { lines.append("None logged.") }
        for row in body.prefix(40) {
            lines.append("\(day.string(from: Date(timeIntervalSince1970: TimeInterval(row.ts)))): \(row.kind.rawValue) \(String(format: "%g", row.value))")
        }
        return lines.joined(separator: "\n")
    }
}
