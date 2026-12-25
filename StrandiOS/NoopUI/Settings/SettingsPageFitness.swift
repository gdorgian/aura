import Foundation
import SwiftUI
import UIKit
import UserNotifications
import PhotosUI
import AVFoundation
import StrandAnalytics
import StrandDesign
import WhoopStore

extension NoopAct5Screens {
    func fitnessSections(tint: Color) -> [NoopSettingsSection] {
        // Fitness: each group in its own colour, every row with its own tile. Goals wear
        // Progress amber and recording the Fitness lime, as they do on Notifications.
        let progress = Color(hex: 0xF2B45C), heart = NoopTodayTile.heart.tint.0, record = NoopHTMLColor.volt
        let voice = Color(hex: 0x4FB8E8), after = Color(hex: 0x8E9BFF), routes = Color(hex: 0xEF7A5A)
        let buzz = Color(hex: 0x64D2FF)
        var goalItems = [toggleItem(progress, "fitness-goals", "Goals", "Week, month and year goals with a pace line. Weekly quests are on the You page for everyone. Still being finished.", badge: "beta",
                                    keywords: "goals targets pace opt in enable", symbol: NoopSettingsGlyph.target.rawValue)]
        if goalsStore.goalsOn {
            goalItems.append(toggleItem(progress, "fitness-streaks", "Streaks", "A water streak with its own chests, and a surprise chest after a hard week you still trained through. Your daily streak is the band worn, for everyone, on the You page.", badge: "beta",
                                        keywords: "water streak surprise chest opt in enable", symbol: NoopSettingsGlyph.flame.rawValue))
        }
        goalItems.append(toggleItem(progress, "fitness-wear-streak", "Wear streak", "The days in a row you wore your band, with its chests, evening reminder and widget flame. Off hides them; your days and chests are kept.",
                                    keywords: "daily streak band worn flame freeze hide", symbol: NoopSettingsGlyph.flame.rawValue))
        goalItems.append(toggleItem(progress, "fitness-medals", "Medals and trophies", "Medals, trophies and their celebrations on your workouts, Today, Sleep and the score pages. Off hides them; what you earned is kept.",
                                    keywords: "medals trophies badges progression celebrations hide", symbol: NoopSettingsGlyph.medal.rawValue))
        // Routes and apps come first.
        return [NoopSettingsSection(title: "Routes and apps", note: "Who sees your routes, and the apps your sessions go to and come from: Hevy, Strava and Intervals.icu.", items: [
                linkItem(routes, "fitness-route-privacy", "Route privacy", "what others see of where you run and ride", symbol: NoopSettingsGlyph.hidden.rawValue,
                         keywords: "privacy zone hide start finish home map gps location strava share") { sheet = .routePrivacy },
                linkItem(routes, "fitness-hevy", "Hevy", HevySync.shared.hasKey ? "connected · workouts, routines and body in step" : "bring your Hevy workouts, routines and body in",
                         symbol: NoopSettingsGlyph.workoutLog.rawValue, value: HevySync.shared.hasKey ? "On" : nil, keywords: "lifting workouts routines api key sync") { sheet = .hevy },
                linkItem(routes, "fitness-strava", "Strava", StravaSync.shared.isConnected ? "connected · sessions out, activities and maps in" : "sessions to Strava, Strava activities and maps here",
                         symbol: NoopSettingsGlyph.route.rawValue, value: StravaSync.shared.isConnected ? "On" : nil, keywords: "strava upload sync activities runs rides api") { sheet = .strava },
                linkItem(routes, "fitness-intervals", "Intervals.icu", IntervalsSync.shared.isConnected ? "connected · sessions out as FIT files" : "sessions to Intervals.icu with heart rate, power and cadence",
                         symbol: NoopSettingsGlyph.bars.rawValue, value: IntervalsSync.shared.isConnected ? "On" : nil, keywords: "intervals icu upload fit training api key") { sheet = .intervals }
        ]),
                NoopSettingsSection(title: "Goals and streaks", items: goalItems),
                NoopSettingsSection(title: "Heart rate", items: [
            NoopSettingsItem(id: "fitness-max-hr", title: "Maximum heart rate",
                             detail: "The top of your zones.", keywords: "max hr bpm zones override", hasIcon: true) {
                // No observed maximum is stored, so the row speaks only of an override the wearer set.
                AnyView(stepperRow("Maximum heart rate",
                                   detail: profile.maxHeartRateNote,
                                   value: profile.maxHeartRateText(confirmed: profileConfirmed, empty: "\u{2014}"),
                                   symbol: NoopSettingsGlyph.maxHeart.rawValue, tint: heart,
                                   minus: { profile.stepMaxHeartRate(up: false) },
                                   plus: { profile.stepMaxHeartRate(up: true) }))
            },
            linkItem(heart, "fitness-zones", "Your zones", settingsZoneDetail, symbol: NoopSettingsGlyph.zones.rawValue,
                     keywords: "heart rate training bands maximum") { navigation.enter(.zones, from: .settingsFitness) }
        ]), NoopSettingsSection(title: "Recording", items: [
            toggleItem(record, "fitness-screen-on", "Keep the screen on in a workout", "Holds the screen awake while a manual recording runs.",
                       keywords: "awake display lock", symbol: NoopSettingsGlyph.sun.rawValue),
            linkItem(record, "fitness-plates", "Plates and bars", "the plates, bars and weights you own", symbol: NoopSettingsGlyph.kettlebell.rawValue,
                     keywords: "plates bar barbell ez trap gym equipment kg lb weights dumbbells kettlebells") { sheet = .gymKit },
            toggleItem(record, "fitness-workout-activity", "Workout on the Lock Screen", "The clock, your heart rate and the pause button on the Lock Screen and in the Dynamic Island while you record a workout. Works with the all-day heart rate off.",
                       keywords: "live activity dynamic island banner record run ride", symbol: NoopSettingsGlyph.lockScreen.rawValue),
            toggleItem(record, "fitness-lift-activity", "Lift on the Lock Screen", "Your current set and the rest timer on the Lock Screen and in the Dynamic Island while you lift.",
                       keywords: "live activity dynamic island rest timer lifting", symbol: NoopSettingsGlyph.lift.rawValue),
            toggleItem(record, "fitness-focus", "Fitness Focus during sessions", "Starts an Apple workout with each session, so a Fitness Focus set to follow workouts turns on. iOS 26 or later.",
                       keywords: "focus do not disturb workout session apple fitness", symbol: NoopSettingsGlyph.focus.rawValue),
            toggleItem(record, "fitness-autopause-run", "Auto-pause runs", "Stops the clock and the route when you stop running, at a light or a gate, and starts them again when you move. Uses GPS and your step count, so it works with the phone in a pocket.",
                       keywords: "auto pause stop red light running", symbol: NoopSettingsGlyph.shoe.rawValue),
            toggleItem(record, "fitness-autopause-ride", "Auto-pause rides", "Stops the clock and the route when the bike stops, and starts them again when you ride on.",
                       keywords: "auto pause stop cycling bike", symbol: NoopSettingsGlyph.ride.rawValue),
            toggleItem(record, "fitness-weather", "Weather on sessions", "Temperature, wind and sky on runs and rides with a route. Asks Open-Meteo once per session, sending only the area where it started (about 1 km) and the date. Never while Route privacy hides all maps.",
                       keywords: "weather temperature wind rain open-meteo", symbol: NoopSettingsGlyph.weather.rawValue)
        ]), NoopSettingsSection(title: "Session buzzes", note: "What you feel on your wrist, from a strap or a Fitbit.", items: [
            toggleItem(buzz, "fitness-buzz-workout", "Workout buzzes", "Start, end, goal, target zone, route, a pace to beat and the rest between sets.",
                       keywords: "vibrate vibration haptic strap fitbit wrist zone ghost rest timer silent", symbol: NoopSettingsGlyph.buzz.rawValue),
            toggleItem(buzz, "fitness-buzz-breathing", "Breathing buzzes", "The pulse that leads each breath.",
                       keywords: "vibrate vibration haptic strap fitbit wrist breathe calm resonance silent", symbol: NoopSettingsGlyph.wind.rawValue),
            toggleItem(buzz, "fitness-buzz-timer", "Timer buzzes", "The end of a timer, and each change in its rounds.",
                       keywords: "vibrate vibration haptic strap fitbit wrist interval tabata rounds silent", symbol: NoopSettingsGlyph.timer.rawValue)
        ]), NoopSettingsSection(title: "Voice cues", items: [
            toggleItem(voice, "fitness-voice", "Voice cues", "On runs and rides with GPS, says each split: distance, time, the split's pace and your heart rate, and when the session pauses or resumes. Music gets quieter while it speaks.",
                       keywords: "voice audio spoken announce split pace coach", symbol: NoopSettingsGlyph.sound.rawValue),
            segmentItem(voice, "fitness-voice-interval", "Speak every", "how often voice cues speak", choices: Self.voiceIntervalChoices.map(\.1),
                        keywords: "voice cue interval kilometre mile", symbol: NoopSettingsGlyph.ruler.rawValue),
            linkItem(voice, "fitness-voice-picker", "Voice", WorkoutVoiceCues.chosenName, symbol: NoopSettingsGlyph.voice.rawValue,
                     keywords: "voice cue speaker premium siri natural") { sheet = .voicePicker },
            toggleItem(voice, "fitness-voice-hr", "Heart rate in voice cues", "Adds your heart rate to each split.",
                       keywords: "voice cue heart rate bpm", symbol: NoopSettingsGlyph.heart.rawValue)
        ]), NoopSettingsSection(title: "Activity detection", items: [
            toggleItem(after, "fitness-detect", "Find workouts you didn't start", "When your heart rate shows a workout you didn't record, Aura adds it as a detected activity you can rename, correct or delete.",
                       keywords: "auto detect workouts sessions detection detected activities automatic log", symbol: NoopSettingsGlyph.find.rawValue)
        ] + (autoLogOn ? [
            toggleItem(after, "fitness-detect-notice", "Tell me when one ends", "One silent notice when a detected activity has finished, so you can say what it was. Unanswered, it waits in Fitness and on Today.",
                       keywords: "workout detected activity confirm notification notice", symbol: NoopSettingsGlyph.alerts.rawValue)
        ] : []))]
    }
}
