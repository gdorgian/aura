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
    func lookSections(tint: Color) -> [NoopSettingsSection] {
        // Look and feel: groups by what you came to do, every row with its own
        // colour, the fourth tab chosen from pictures of the tabs.
        return [
            NoopSettingsSection(items: [
                NoopSettingsItem(id: "look-theme", title: "Theme", detail: "how Aura is drawn, on every page that has the theme",
                                 keywords: "theme look style header rings dials donuts glance glow dark colour color") {
                    AnyView(NoopThemePicker())
                },
                linkItem(Color(hex: 0xE2B25A), "look-won", "Looks", "backgrounds, flames, icons and widgets you won", symbol: NoopSettingsGlyph.medal.rawValue,
                         keywords: "background flame icon widget orb coat outfit collection trophy room chest won unlock") { navigation.push(.youLooks) },
            ]),
            NoopSettingsSection(title: "Tabs", items: [
                fourthTabItem,
                toggleItem(Color(hex: 0x8E9BFF), "look-tabbar", "Hide the tab bar while scrolling", "It slides away as you scroll down a page and comes back the moment you scroll up.",
                           keywords: "tab bar navigation hide scroll full screen", symbol: NoopSettingsGlyph.tabBar.rawValue),
            ]),
            // What Aura tracks: food, and water with its page, which came from Settings › Today.
            NoopSettingsSection(title: "Tracking", items: [
                toggleItem(NoopHTMLColor.aqua, "look-food", "Food tracking", "Calories, meals and food rings. Off, they leave Aura and Nutrition leaves the tab bar. Water stays, and nothing you logged is deleted.",
                           keywords: "food nutrition calories meals macros diet off hide remove", symbol: NoopSettingsGlyph.food.rawValue),
                toggleItem(NoopIntakeTone.water, "today-water", "Water tracking", "Your water goal, glass and reminders. Off, water leaves Aura: its page, cards, rings, widget, reminders and buttons. Nothing you logged is deleted.",
                           keywords: "water hydration drink fluid off hide remove", symbol: NoopSettingsGlyph.water.rawValue),
            ] + (waterTrackingOn ? [
                linkItem(NoopIntakeTone.water, "today-hydration", "Hydration", "a water log with a goal that follows your sex and the day’s strain",
                         symbol: NoopSettingsGlyph.water.rawValue, keywords: "water drink cups tracker") { navigation.push(.hydration) }
            ] : [NoopSettingsItem]())),
            NoopSettingsSection(title: "Cards on Today", note: "Up to three at a time, each when it is of use. They follow your sleep and move to your habits.", items: [
                NoopSettingsItem(id: "look-today-cards", title: "Cards on Today", detail: "which cards come during the day, and when",
                                 keywords: "stack cards supplements weigh-in water caffeine workout evening log alarm wind-down reminders time", hasIcon: true) {
                    AnyView(NoopTimedCardsRows(cards: NoopTimedCards.Card.allCases.filter { $0 != .water || waterTrackingOn }))
                },
            ]),
            NoopSettingsSection(title: "Units and time", items: [
                segmentItem(Color(hex: 0xF2B45C), "look-units", "Units", "stored in SI either way", choices: ["Metric", "Imperial"],
                            keywords: "metric imperial kilograms pounds", symbol: NoopSettingsGlyph.ruler.rawValue),
                segmentItem(NoopHTMLColor.blueLight, "look-distance", "Distance", "routes, pace and splits, apart from the rest", choices: ["Kilometres", "Miles"],
                            keywords: "distance km miles pace speed kilometres run ride", symbol: NoopSettingsGlyph.route.rawValue),
                segmentItem(Color(hex: 0xEF7A5A), "look-temperature", "Temperature", "independent of the rest", choices: ["°C", "°F"],
                            keywords: "celsius fahrenheit", symbol: NoopSettingsGlyph.temperature.rawValue),
                segmentItem(NoopHTMLColor.amber, "look-skin-temp", "Skin temperature", "in degrees, or as the change from your own normal once Aura knows it", choices: ["Degrees", "From normal"],
                            keywords: "skin temperature deviation baseline normal difference", symbol: NoopSettingsGlyph.skinTemperature.rawValue),
                segmentItem(Color(hex: 0x4FB8E8), "look-clock", "Clock", "times inside Aura", choices: ["iPhone", "12-hour", "24-hour"],
                            keywords: "time 12 24 hour am pm military", symbol: NoopSettingsGlyph.clock.rawValue),
                segmentItem(NoopHTMLColor.night, "look-day", "Day ends at", "food, water and scores follow it", choices: ["Sleep", "Midnight"],
                            keywords: "day midnight sleep night shift reset calendar", symbol: NoopSettingsGlyph.dayEnds.rawValue),
            ]),
            // The weather sky: it is a look as much as a Today card. Its one place since 12 Dec 2026.
            NoopSettingsSection(title: "Weather sky", items: [
                toggleItem(Color(hex: 0x7FB6E0), "look-sky", "Weather sky", skyTheme.wearsSky ? "The weather outside behind the top of Today, as it is now and at this time of day."
                               : "Your theme has a background of its own. Turn this on to see the weather there instead.",
                           keywords: "weather sky background rain sun clouds header", symbol: NoopSettingsGlyph.weather.rawValue),
                NoopSettingsItem(id: "look-sky-land", title: "Landscape", detail: "an optional scene under the weather sky",
                                 keywords: "weather sky landscape mountains sea city forest hills scene", hasIcon: true) {
                    AnyView(NoopSkyLandRow())
                },
                NoopSettingsItem(id: "look-sky-place", title: "Place", detail: "where the weather sky reads the weather",
                                 keywords: "weather sky city place location town", hasIcon: true) {
                    AnyView(NoopWeatherPlaceRow())
                },
            ]),
            NoopSettingsSection(title: "Language and looks", items: [
                languageItem,
                NoopSettingsItem(id: "settings-app-icon", title: "App icon", detail: selectedAppIcon.detail,
                                 keywords: "icon home screen navy aura", hasIcon: true) {
                    AnyView(settingsLine("App icon", symbol: NoopSettingsGlyph.appIcon.rawValue, tint: Color(hex: 0xBF5AF2), value: selectedAppIcon.rawValue) { navigation.push(.appIcon) })
                },
                linkItem(Color(hex: 0x0A84FF), "look-widgets", "Widgets", String(localized: "\(widgetFamilyCountWord.noopLocalized) families, and what each one answers"), symbol: NoopSettingsGlyph.widgets.rawValue,
                         keywords: "home screen lock screen") { navigation.push(.widgets) },
                toggleItem(Color(hex: 0x98A2A8), "look-motion", "Reduce motion in Aura", "Poses every looping graphic still without needing the system switch.",
                           keywords: "animation accessibility still", symbol: NoopSettingsGlyph.motion.rawValue),
                toggleItem(Color(hex: 0x98A2A8), "look-touch-sounds", "Touch sounds", "Soft sounds that go with the haptics. The silent switch mutes them, music keeps playing, and workouts stay quiet. Off by default.",
                           keywords: "sound haptic tap click audio feedback", symbol: NoopSettingsGlyph.sound.rawValue),
            // Language shows once a second language ships (Georgian with 12.2.0).
            ].filter { $0.id != "look-language" || AppLanguage.shipped.count > 2 }),
        ]
    }
}
