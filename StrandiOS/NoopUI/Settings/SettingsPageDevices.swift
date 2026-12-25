import Foundation
import SwiftUI
import StrandDesign
import WhoopStore

extension NoopAct5Screens {
    /// Devices: what is connected, and is it working. Each device shows its state as its value.
    /// The strap and the Fitbit came from the hub's devices card, Sources from Your data.
    func devicesSections(tint: Color) -> [NoopSettingsSection] {
        // A Fitbit with no strap gets the way to pair one; anyone else opens Strap controls,
        // which also pairs.
        let strap: NoopSettingsItem
        if NoopStraps.fitbitOnly(model.deviceRegistry?.devices ?? []) {
            strap = lineItem(tint, "devices-strap", "Pair a WHOOP strap", "add a strap next to your Fitbit", symbol: NoopSettingsGlyph.add.rawValue,
                             keywords: "whoop strap band pair add connect bluetooth") { navigation.push(.pair) }
        } else {
            strap = devicesStrapItem(tint: tint)
        }
        return [
            NoopSettingsSection(title: "On you", items: [strap, devicesFitbitItem(tint: tint)]),
            // Smart scale came from You; its switch, scale and picker are on a page of their own.
            NoopSettingsSection(title: "Scales", items: [
                lineItem(NoopHTMLColor.aqua, "you-scale", "Smart scale", "Adds Measure now to Fitness › Body.", symbol: NoopSettingsGlyph.scale.rawValue,
                         value: smartScaleOn ? NoopScaleSettings.name(of: smartScaleModel) : String(localized: "Off"),
                         keywords: "scale weight body composition xiaomi s400 renpho eufy etekcity huawei yunmai beurer omron weigh") {
                    navigation.settingsFocus = nil
                    navigation.push(.settingsScale)
                },
            ]),
            NoopSettingsSection(title: "Other wearables", items: [
                // Aura reads these from their files only; the import page keeps the full list.
                linkItem(Color(hex: 0x30D158), "devices-import", "Oura, Garmin, Mi Band and more", "bring their history in from a file",
                         symbol: NoopSettingsGlyph.bringIn.rawValue,
                         keywords: "oura ring garmin mi band xiaomi mi fitness samsung withings zepp polar import history file") {
                    navigation.enter(.importHistory, from: .settingsDevices)
                },
            ]),
            NoopSettingsSection(title: "How they work together", items: [
                linkItem(Color(hex: 0x00C7BE), "data-sources", "Sources", "which device each measure comes from", symbol: NoopSettingsGlyph.sources.rawValue,
                         keywords: "source priority order device wearable fitbit whoop steps sleep hrv apple health") {
                    navigation.enter(.sources, from: .settingsDevices)
                },
            ]),
        ]
    }

    /// The strap: its name and its battery or why there is none, into Strap controls.
    private func devicesStrapItem(tint: Color) -> NoopSettingsItem {
        let name = liveStrapDetail
        let value = devicesStrapValue(name: name)
        return NoopSettingsItem(id: "devices-strap", title: "WHOOP strap", detail: "battery, sync, buzz and the strap's own settings",
                                keywords: "whoop strap band battery sync connect pair", hasIcon: true) {
            AnyView(settingsLine(name ?? "Your strap", symbol: NoopSettingsPage.strap.symbol, tint: tint, value: value) {
                navigation.settingsFocus = nil
                navigation.push(.settingsStrap)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Strap settings. \(name ?? String(localized: "No strap paired")). \(value)"))
        }
    }

    /// The Fitbit: its name and the newer battery, its own or Google's; it opens the Fitbit's page. With no Fitbit
    /// known that page holds the Google sign-in that links one (one place for a Fitbit).
    private func devicesFitbitItem(tint: Color) -> NoopSettingsItem {
        let known = NoopStraps.hasFitbit || FitbitAirLink.available
        let title = known ? Repository.fitbitHealthName : String(localized: "Connect a Fitbit")
        let value = known ? devicesFitbitValue : nil
        return NoopSettingsItem(id: "devices-fitbit", title: "Fitbit", detail: "battery, firmware, buzz and its alarm",
                                keywords: "fitbit air google health sign in connect client hrv skin temperature buzz vibrate battery charging firmware alarm device bluetooth link find pair connected live heart rate", hasIcon: true) {
            AnyView(settingsLine(title, symbol: known ? NoopSettingsGlyph.fitbit.rawValue : NoopSettingsGlyph.add.rawValue, tint: tint, value: value) {
                navigation.settingsFocus = nil
                navigation.push(.fitbit)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(known ? "Fitbit. \(title). \(value ?? "")" : title))
        }
    }

    /// The strap's state in a word or a battery.
    func devicesStrapValue(name: String?) -> String {
        guard name != nil else { return String(localized: "Pair") }
        switch StrapStatus(live) {
        case .ready, .syncing: return battery.map { "\($0)%" } ?? String(localized: "Connected")
        case .connecting: return String(localized: "Connecting")
        case .liveHeartRateOnly: return String(localized: "Heart rate only")
        case .needsYou: return String(localized: "Needs you")
        case .offline: return String(localized: "Offline")
        }
    }

    var devicesFitbitValue: String {
        FitbitAirLink.battery.map { "\($0.level)%" } ?? googleHealthStateValue
    }

    /// The hub's Devices row value, from what Settings already reads: the strap's state, the Fitbit's, both, or none.
    var devicesSummary: String {
        let strap = liveStrapDetail
        let fitbit = NoopStraps.hasFitbit || FitbitAirLink.available
        switch (strap, fitbit) {
        case (.some, true): return String(localized: "WHOOP and Fitbit")
        case (.some(let name), false): return "\(name) · \(devicesStrapValue(name: name))"
        case (nil, true): return "Fitbit · \(devicesFitbitValue)"
        case (nil, false): return String(localized: "Add a device")
        }
    }
}
