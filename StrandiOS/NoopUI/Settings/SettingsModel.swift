import Foundation
import SwiftUI
import UIKit
import UserNotifications
import PhotosUI
import AVFoundation
import StrandAnalytics
import StrandDesign
import WhoopStore

// MARK: - Settings pages


/// One page of Settings (26 Oct 2026). The hub lists the pages in three blocks under the Profile card and the
/// Devices row (12 Dec 2026); each opens its own route.
enum NoopSettingsPage: String, CaseIterable, Identifiable {
    case devices, sleep, fitness, scores, strap, alerts, svea, data, look, updates, battery, lab, later, about

    var id: String { rawValue }

    enum Block: String, CaseIterable {
        case pages = "Your pages"
        case noop = "Noop"
        case more = "More"
    }

    /// Nil for a page that opens from a row of its own.
    var block: Block? {
        switch self {
        case .sleep, .fitness, .scores: .pages
        case .alerts, .svea, .data, .look, .battery: .noop
        case .about: .more
        // Devices has its own row on the hub and Strap is on Devices; Developer tools and Updates open from About,
        // the Roadmap from the top of Settings.
        case .devices, .strap, .lab, .updates, .later: nil
        }
    }

    /// Where the page's back goes when nothing is behind it (a deep link): Strap opens from Devices, Developer
    /// tools and Updates from About.
    var parentRoute: NoopRoute {
        switch self {
        case .strap: .settingsDevices
        case .lab, .updates: .settingsAbout
        default: .settings
        }
    }

    var route: NoopRoute {
        switch self {
        case .devices: .settingsDevices
        case .sleep: .settingsSleep
        case .fitness: .settingsFitness
        case .scores: .settingsScores
        case .strap: .settingsStrap
        case .alerts: .settingsAlerts
        case .svea: .settingsSvea
        case .data: .settingsData
        case .look: .settingsLook
        case .battery: .settingsBattery
        case .updates: .settingsUpdates
        case .lab: .lab
        case .later: .settingsLater
        case .about: .settingsAbout
        }
    }

    init?(route: NoopRoute) {
        guard let page = Self.allCases.first(where: { $0.route == route }) else { return nil }
        self = page
    }

    var title: String {
        switch self {
        case .devices: "Devices"
        case .sleep: "Sleep"
        case .fitness: "Fitness"
        case .scores: "Trends and scores"
        case .strap: "Strap"
        case .alerts: "Notifications"
        case .svea: "AI"
        case .data: "Your data"
        case .look: "Look and feel"
        case .battery: "Phone battery and heat"
        case .updates: "Updates"
        case .lab: "Developer tools"
        case .later: "Roadmap"
        case .about: "About"
        }
    }

    /// The page's drawn icon, for `NoopSettingsTile` and `NoopIconTile`: it is no system symbol.
    var symbol: String {
        switch self {
        case .devices: NoopSettingsGlyph.devices.rawValue
        case .sleep: NoopSettingsGlyph.sleep.rawValue
        case .fitness: NoopSettingsGlyph.fitness.rawValue
        case .scores: NoopSettingsGlyph.scores.rawValue
        case .strap: NoopSettingsGlyph.strap.rawValue
        case .alerts: NoopSettingsGlyph.alerts.rawValue
        case .svea: NoopSettingsGlyph.svea.rawValue
        case .data: NoopSettingsGlyph.data.rawValue
        case .look: NoopSettingsGlyph.look.rawValue
        case .battery: NoopSettingsGlyph.battery.rawValue
        case .updates: NoopSettingsGlyph.updates.rawValue
        case .lab: NoopSettingsGlyph.lab.rawValue
        case .later: NoopSettingsGlyph.later.rawValue
        case .about: NoopSettingsGlyph.about.rawValue
        }
    }

    var tint: Color {
        switch self {
        case .devices: Color(hex: 0x30D158)
        case .sleep: Color(hex: 0x5E5CE6)
        case .fitness: Color(hex: 0x30D158)
        case .scores: Color(hex: 0x0A84FF)
        case .strap: Color(hex: 0x0A84FF)
        case .alerts: Color(hex: 0xFF453A)
        case .svea: Color(hex: 0xBF5AF2)
        case .data: Color(hex: 0x00C7BE)
        case .look: Color(hex: 0x64D2FF)
        case .battery: Color(hex: 0x34C759)
        case .updates: Color(hex: 0x0A84FF)
        case .lab: Color(hex: 0x5E5CE6)
        case .later: Color(hex: 0x8B958F)
        case .about: Color(hex: 0x32ADE6)
        }
    }
}

/// One row of a Settings page: what search and the hub need to know about it, and how to draw it.
struct NoopSettingsItem: Identifiable {
    let id: String
    let title: String
    let detail: String
    let keywords: String
    /// False for an entry that stands for a whole screen (the Lab, Diagnostics): search opens the
    /// screen without trying to scroll to a row it does not have.
    let focusable: Bool
    /// The row starts with a tile, so the separator under it is inset to its title.
    let hasIcon: Bool
    let row: () -> AnyView

    init(id: String, title: String, detail: String, keywords: String = "", focusable: Bool = true,
         hasIcon: Bool = false, row: @escaping () -> AnyView) {
        self.id = id
        self.hasIcon = hasIcon
        self.title = title
        self.detail = detail
        self.keywords = keywords
        self.focusable = focusable
        self.row = row
    }
}

struct NoopSettingsSection: Identifiable {
    var title: String? = nil
    var note: String? = nil
    let items: [NoopSettingsItem]

    var id: String { title ?? items.first?.id ?? "" }
}

struct NoopSettingsHit: Identifiable {
    let page: NoopSettingsPage
    let section: String?
    let item: NoopSettingsItem

    var id: String { item.id }
}

/// An option the classic NOOP has that Aura does not show yet (26 Oct 2026). Each sits dimmed on the page
/// it will live on, says what it does and why it is not here, and all of them are listed on the Roadmap.
/// Nothing here reads or writes a setting.
struct NoopPendingOption: Identifiable {
    enum Status {
        /// Will be ported: the work is known.
        case later
        /// Might not fit Aura's design; undecided whether it comes back.
        case deciding

        var label: String { self == .later ? "Later" : "Deciding" }
    }

    let id: String
    let page: NoopSettingsPage
    let status: Status
    let title: String
    let symbol: String
    let does: String
    let why: String

    static let all: [NoopPendingOption] = [
        // Trends and scores
        .init(id: "pending-chart-colours", page: .scores, status: .later, title: "Chart colours", symbol: "paintpalette",
              does: "A second palette for the data, leaving the rest of the app alone.",
              why: "Designed, not built yet."),
        // Strap
        // Notifications
        // Data and connections
        // Look and feel
        // Developer tools
        .init(id: "pending-ppg-interpolation", page: .lab, status: .later, title: "Finer heart rate from the optical signal", symbol: "point.topleft.down.to.point.bottomright.curvepath",
              does: "Removes a step of up to about 8 bpm when Aura fills seconds the strap never reported. It never replaces a stored reading.",
              why: "A research variant. It comes with the readouts in Developer tools."),
        .init(id: "pending-polar-log", page: .lab, status: .later, title: "Polar debug log", symbol: "doc.text",
              does: "Writes a detailed log of a Polar sensor’s connection for a bug report.",
              why: "It comes with Aura’s support for other sensors."),
        // About
    ]
}

/// The straps the wearer has actually paired. A fresh install carries upstream's seed WHOOP (`my-whoop`)
/// before any strap has been found; until a connect lands on it, it is a placeholder, not a band.
enum NoopStraps {
    /// A Fitbit and no strap: strap-only cards, pages and notices are hidden for them.
    static func fitbitOnly(_ devices: [PairedDevice]) -> Bool {
        #if DEBUG
        // `--noop-fitbit-only`: the Fitbit-only view on a simulator that has a strap paired.
        if CommandLine.arguments.contains("--noop-fitbit-only") { return true }
        #endif
        return paired(devices).isEmpty && hasFitbit
    }

    /// The wearer has a Fitbit: chose one in onboarding, linked it through Google, or Aura has seen its model.
    static var hasFitbit: Bool {
        let d = UserDefaults.standard
        return d.string(forKey: OnboardingDevice.key) == OnboardingDevice.fitbit.rawValue
            || GoogleHealthLink.carriesFitbit || d.string(forKey: Repository.fitbitModelKey) != nil
    }

    static func paired(_ devices: [PairedDevice]) -> [PairedDevice] {
        let everConnected = UserDefaults.standard.string(forKey: BLEManager.lastConnectedPeripheralKey) != nil
        return devices.filter { device in
            guard device.status != .archived, device.sourceKind == .liveBLE else { return false }
            return device.id != "my-whoop" || device.peripheralId != nil || everConnected
        }
    }
}
