import Foundation

/// Noop Aura's own records that live in UserDefaults rather than the database: gear, goals and their rewards,
/// typed sport details, Biscuit and the wearer's look. They travel as ONE whitelisted string in `settings.json`
/// (`aura.state`), a base64 property list, because `settings.json` carries only flat values and a backup must
/// keep restoring on an older build, which simply drops the key it does not know.
///
/// Only the keys named here cross. Coach chats, keys and anything about a device stay out: backups get shared.
public enum BackupAuraState {
    public static let canonicalKey = "aura.state"

    public static let keys = [
        "noop.gear.list", "noop.gear.picks",
        "noop.sport.details",
        "noop.goals.v1", "noop.chests.presented", "noop.goals.celebrated", "noop.goals.moments",
        "noop.goals.seenStreak", "noop.goals.seenStreakDay", "noop.goals.freezeFelt", "noop.goals.freezeFirstRead",
        "noop.streaks.introSeen",
        // 24 Dec 2026: the day whose energy peaks are in the calendar (`NoopEnergyCalendar.dayKey`), so a restore adds
        // none twice.
        "noop.energy.calendarDay",
        "noop.biscuit.pokes", "noop.biscuit.toasted", "noop.flame.skin", "noop.orb.skin",
        "noop.log.pinned", "noop.log.hidden", "noop.log.cupMl", "noop.log.cupHints",
        "fitness.program.answers", "fitness.settings.v1", "noop.trends.pinnedMarkers", "fitness.soreness.v1",
        // 24 Dec 2026: the routines that take turns, in order (`NoopFitnessRotationStore.key`).
        "fitness.rotation",
        // 25 Dec 2026: what Today's three circles show (`NoopTodayCircles.key`).
        "noop.today.circles",
        // 9 Nov 2026: the wearer's experiments (plans, stops) and Nutrition's g / % choice.
        "noop.experiments.v1", "noop.nutrition.dots.percent",
        // 14 Nov 2026: the wearer's own water base (`HydrationGoal.ownBaseML`).
        "water.ownBaseML",
        // 24 Dec 2026: the first day a workout adds water to the goal (`HydrationWorkouts.startKey`): earlier days keep
        // the goal they had.
        "water.workoutExtraFrom",
        // 21 Nov 2026: Food tracking on or off (`NoopFood.key` in the app).
        "noop.foodTracking",
        // 30 Nov 2026: notes pinned to an exercise (`NoopExerciseNotes.key`), shown wherever it is done.
        "lift.exerciseNotes",
        // 24 Dec 2026: how Hevy workouts count pairs of dumbbells and warm-ups (`HevySync.choices`).
        "hevy.choices",
        // 2 Dec 2026: what a chest unlocked and the wearer put on (widget outfit, app icon), the chest scene
        // reached, and Biscuit's own style (`NoopBiscuitStyle`).
        "noop.widget.face", "noop.chest.scenesOpened", "noop.appIcon",
        "noop.biscuit.style.name", "noop.biscuit.style.coat", "noop.biscuit.style.eyes", "noop.biscuit.style.glow", "noop.biscuit.style.always",
        "noop.biscuit.style.autoOff", "noop.biscuit.style.temper", "noop.biscuit.style.liveliness",
        "noop.biscuit.style.haptics", "noop.biscuit.style.talk", "noop.biscuit.style.placesOff",
        // 6 Dec 2026: the wearer's nutrition plan (`NutritionGoals.key`, saved as data), the sleep need set by hand
        // (`SleepNeedPrefs.key`) and the skin temperature unit (`UnitPrefs.skinTempDisplayKey`): a restore lost all three.
        "noop.nutrition.goals", "noop.sleepNeed.userMinutes", "units.skinTempDisplay",
        // 24 Dec 2026: how trends and the night's stages are drawn (`UnitPrefs.trendChartStyleKey`, `NoopSleepChart.key`).
        "trend.chart.style", "noop.sleep.chart",
        // 24 Dec 2026: the Shortcuts run at strap off and on (`BehaviorStore`), and the screen kept on during a sync
        // (`ScreenIdle.strapSyncKeepAwakeKey`).
        "behavior.wristOffShortcut", "behavior.wristOnShortcut", "syncKeepScreenOn",
        // 24 Dec 2026: the body scan the smart scale is set against (`NoopScaleData.scanKey`).
        "noop.scale.scan",
        // 6 Dec 2026: what the wearer built and a restore lost: plans (`NoopPlanStore`), supplement stacks
        // (`NoopStacksStore`), habits on the Timeline (`NoopLogPrefs.habitsKey`) and body age targets (`AgesTargets`).
        // Saved planned routes ride in `routes.plist` (`BackupRoutes`): many routes could outgrow settings.json's cap.
        "noop.plans", "noop.stacks.v1", "noop.log.habits", "noop.ages.targets.v1",
        // 11 Dec 2026: Water tracking on or off (`NoopHydration.key` in the app).
        "noop.waterTracking",
        // 17 Dec 2026: the progression (`NoopProgressStore`): trophies earned and seen, streak rungs reached, the
        // Welcome chest given and the training streak's best, kept as a record.
        "noop.trophies.v1", "noop.progress.v1", "noop.trophyRoom.v1",
        // 17 Dec 2026: what Aura records for the trophies from 12.3.0 on (`TrophyHistoryLog`): rotations, load steps,
        // interval rounds, the 5K prediction and body age.
        "noop.trophies.history.v1",
        // 20 Dec 2026: activity detection on or off (`Repository.autoLogActivitiesKey`). On by default, so a wearer
        // who turned it off got it back on after a restore.
        "fitness.autoLogActivities",
        // 21 Dec 2026: medals and trophies shown on the workout screens or hidden (`ProgressMedals.key`). On by default.
        "fitness.showMedals",
        // 21 Dec 2026: cycle tracking on or off (`AppModel.cycleAwarenessKey`) and its setup (`CycleLog`): natural
        // or hormonal, the usual cycle and period length, and saving to Apple Health. The Health grant itself is
        // the phone's: a restore that turns saving on writes nothing until Health is asked on that phone.
        "noopCycleAwareness", "noop.cycle.mode", "noop.cycle.length", "noop.cycle.periodLength", "noop.cycle.health",
        // 21 Dec 2026: whether Sober shows in share cards and the year story (`SoberPrivacy.shareKey`). Its counters
        // are log rows and ride the database.
        "noop.sober.share",
        // 23 Dec 2026: Sober's morning and evening questions, once the wearer turned them on or off.
        "noop.sober.daily",
        // 23 Dec 2026: Sober locked with Face ID (`SoberLock.key`). A phone with no passcode has nothing to ask with and opens it.
        "noop.sober.lock",
        // 23 Dec 2026: Sober's notices (`AuraNotices.Kind`, `SoberReminders`): one switch each, the times the wearer
        // set, and whether they name the habit. What was sent and when Aura was opened stay with the phone.
        "notices.sober.hard", "notices.sober.chip", "notices.sober.after", "notices.sober.planned", "notices.sober.morning",
        "notices.sober.evening", "notices.sober.weekly", "notices.sober.morningAt", "notices.sober.eveningAt", "notices.sober.details",
        // 22 Dec 2026: food, drinks and caffeine saved to Apple Health (`HealthIntakeOutbox.onKey`). As with the
        // cycle, a restore writes nothing by itself.
        "noop.intake.health",
        // 24 Dec 2026: the night's heartbeats written to Apple Health (`HealthKitBridge.beatsOnKey`).
        "noop.healthBeats",
        // 24 Dec 2026: the wrist buzzes of a workout, a breathing session and the timer (`HapticPrefs`). On by default.
        "haptics.workout", "haptics.breathing", "haptics.intervals",
        // 22 Dec 2026: Tally: the three moves shown, the set size each move remembers, and the daily targets
        // (`NoopTallyPrefs`, `NoopTallyTargets`). The sets themselves are log rows and ride the database.
        "noop.tally.keys", "noop.tally.targets",
        "noop.tally.usual.pushups", "noop.tally.usual.pullups", "noop.tally.usual.squats", "noop.tally.usual.dips",
        "noop.tally.usual.chinups", "noop.tally.usual.lunges", "noop.tally.usual.situps", "noop.tally.usual.burpees",
        "noop.tally.usual.plank",
        // 22 Dec 2026: the Move reminder: on or off, its interval and the hours it may speak (`InactivityPrefs`).
        "inactivity.enabled", "inactivity.thresholdMinutes", "inactivity.activeStartMinutes", "inactivity.activeEndMinutes",
        // 22 Dec 2026: Today's time-of-day cards turned off (`NoopTimedCards`).
        "noop.today.cards.off",
        // 22 Dec 2026: the bedtime countdown on the Lock Screen (`AuraNotices.Kind.bedtimeActivity`). Off by default.
        "notices.bedtimeActivity",
        // 24 Dec 2026: the morning workout idea (`AuraNotices.Kind.sessionOffer`). Off by default.
        "notices.sessionOffer",
        // 22 Dec 2026: workouts the wearer took apart (`WorkoutSource.separateKey`) or removed from Aura
        // (`Repository.removedImportsKey`): without them a restore joined them again and brought them back.
        "noop.workouts.separate.v1", "noop.workouts.removedImports.v1",
        // 22 Dec 2026: which plants the wearer says a food holds (`NoopPlantCorrections`).
        "noop.food.plants.v1",
        // 22 Dec 2026: where each strap is worn and how its steps are counted by day (`StrapSteps`).
        "noop.strapSteps.v1",
        // 24 Dec 2026: the journal's items in their order, which of the wearer's own are about the night, and
        // whether they placed them by hand (`NoopJournalPrefs`).
        "noop.journal.items", "noop.journal.nightCustoms", "noop.journal.ownOrder",
        // 24 Dec 2026: what the wearer hid of one session's route (`SessionRoutePrivacy.key`).
        "routePrivacy.sessions.v1",
        // 24 Dec 2026: Route privacy for every session (`RoutePrivacyStore`). A restore put hidden places back in sight.
        "routePrivacy.hideEnds", "routePrivacy.endsM", "routePrivacy.places", "routePrivacy.hideAll",
        // 24 Dec 2026: the banners on or off, each its own switch (`UnitPrefs`): heart rate all day, a workout, the
        // strap's sync, a lift session. All on by default.
        "liveActivity.enabled", "liveActivity.workout.enabled", "liveActivity.sync.enabled", "liveActivity.lift.enabled",
        // 24 Dec 2026: the bar set for the year in January (`YearBarRecord`).
        "noop.yearbar.v1",
        // 25 Dec 2026: reward sounds, on by default (`NoopRewardSound.key`), and touch sounds, off (`NoopTouchSound.key`).
        "noop.rewardSounds", "noop.touchSounds",
        // 25 Dec 2026: the Beat rhythm page, once its first page was read and agreed to (`NoopBeatRhythmSheet.consentKey`).
        "noop.beatRhythm.agreed",
        // 25 Dec 2026: the day the wearer trains for, with its phases (`EventCountdown`).
        "noop.event.v1",
        // 24 Dec 2026: the wearer's medicines and their times (`NoopMedicinesStore`), and the names Svea needs the
        // private grant for (`SensitiveLogNames`).
        "noop.medicines.v1", "noop.medicines.names",
    ] + themeKeys + pageLayoutKeys + alarmKeys

    /// 24 Dec 2026: the theme (`NoopTheme.key`), and what Aura gets back when it is picked again: Today's header and the
    /// looks "Change everything" took from the pages. They belong together, and with the weather sky's switch under a theme with its own
    /// background (`DaySky.themedKey`), so a restore replaces all four.
    public static let themeKeys = ["noop.theme", "noop.theme.auraHeader", "noop.theme.replaced", "noop.today.sky.themed"]

    /// The alarm's times and choices, carried switched off: its on switch (`behavior.smartAlarmEnabled`) never
    /// crosses and every extra schedule lands disabled, so a restore never arms the strap unasked. A phone whose
    /// own alarm is set keeps it: these are written only while nothing here is switched on.
    public static let alarmKeys = [
        "behavior.smartAlarmMinutes", "behavior.smartAlarmWeekdays", "windDown.perDayWakeMinutes",
        "alarm.extraSchedules", "alarm.snoozeMinutes", "alarm.phoneRings", "alarm.strapOffsetMinutes",
        "behavior.wakeWindowMinutes",
    ]
    static let alarmOnKey = "behavior.smartAlarmEnabled"
    static let extrasKey = "alarm.extraSchedules"

    /// Every page's arrangement, with what it has already seen and the layout version, so a fresh install
    /// restored from a backup opens on the wearer's own pages and is not offered sections again.
    public static let pageLayoutKeys: [String] = ["today", "rest", "trends", "fitness", "you", "recovery", "strain", "nutrition"]
        .flatMap { ["noop.layout.\($0)", "noop.layout.\($0).known", "noop.layout.\($0).version"] }

    /// The set values as the string that rides `settings.json`, or nil when none of them is set.
    public static func encode(from defaults: UserDefaults) -> String? {
        var values: [String: Any] = [:]
        for key in keys {
            if let value = defaults.object(forKey: key) { values[key] = value }
        }
        guard !values.isEmpty,
              let data = try? PropertyListSerialization.data(fromPropertyList: values, format: .binary, options: 0)
        else { return nil }
        return data.base64EncodedString()
    }

    /// Writes back what the string carries. Keys outside the list are ignored, and an unreadable string changes
    /// nothing: it can never fail a restore. A key the backup does not carry is left as it is here, except the theme's:
    /// a backup from before themes were stored leaves none, and the next launch reads it from Today (`NoopTheme.start`).
    public static func apply(_ encoded: String, to defaults: UserDefaults) {
        let values = decode(encoded)
        if !values.isEmpty { themeKeys.forEach(defaults.removeObject(forKey:)) }
        let alarmSet = defaults.bool(forKey: alarmOnKey) || hasEnabledExtra(defaults.data(forKey: extrasKey))
        for key in keys {
            guard var value = values[key] else { continue }
            if alarmKeys.contains(key) {
                if alarmSet { continue }
                if key == extrasKey, let data = value as? Data { value = switchedOff(data) }
            }
            defaults.set(value, forKey: key)
        }
    }

    /// The extra schedules (JSON list of objects) with every `enabled` set to false.
    static func switchedOff(_ data: Data) -> Data {
        guard var list = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else { return data }
        for i in list.indices { list[i]["enabled"] = false }
        return (try? JSONSerialization.data(withJSONObject: list)) ?? data
    }

    private static func hasEnabledExtra(_ data: Data?) -> Bool {
        guard let data, let list = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else { return false }
        return list.contains { ($0["enabled"] as? Bool) ?? true }
    }

    /// The values the string carries, or none when it cannot be read.
    public static func decode(_ encoded: String) -> [String: Any] {
        guard let data = Data(base64Encoded: encoded),
              let values = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
        else { return [:] }
        return values
    }
}
