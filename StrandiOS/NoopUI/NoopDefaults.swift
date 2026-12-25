#if os(iOS)
import Foundation
import SwiftUI
import WhoopProtocol

/// How Noop Aura starts (26 Oct 2026): a calm companion with the essentials on show and everything else
/// one tap away. This file holds the parts that are not a
/// plain default value somewhere else: units from the iPhone's region, and the one-time choice an
/// upgrading wearer makes about the new default look of their pages.
@MainActor
enum NoopDefaults {

    // MARK: Units

    /// Imperial only where the iPhone itself is set to US measurements; everywhere else metric. The UK's
    /// own mixed system reads metric for the body, as UK health apps do.
    nonisolated static func unitSystem(for measurement: Locale.MeasurementSystem) -> UnitSystem {
        measurement == .us ? .imperial : .metric
    }

    nonisolated static var regionUnitSystem: UnitSystem { unitSystem(for: Locale.current.measurementSystem) }

    /// Registered, not written: a wearer who never chose keeps following the region, and every reader
    /// of the setting (`@AppStorage` or `UserDefaults`) sees the same answer. Temperature and distance
    /// already follow this setting when unset.
    nonisolated static func register() {
        // The weather sky is on until the wearer turns it off; a stored choice still wins.
        UserDefaults.standard.register(defaults: [UnitPrefs.systemKey: regionUnitSystem.rawValue, DaySky.enabledKey: true])
    }

    // MARK: The new default look

    /// Every editable page and its catalog, for the upgrade choice.
    static var pageCatalogs: [(page: String, catalog: [NoopPageSection])] {
        [
            ("today", NoopAct2Screens.todaySections),
            ("rest", NoopAct1Screens.restSections),
            ("trends", NoopTrendsCatalog.sections),
            ("fitness", NoopFitnessSettings.Section.allCases.map { NoopPageSection(id: $0.rawValue, title: $0.title, detail: "", topic: $0.topic, onByDefault: $0.onByDefault) }),
            ("recovery", NoopRecoveryPage.sections),
            ("strain", NoopStrainPage.sections)
        ]
    }

    static let lookChoiceKey = "noop.defaults.lookChoice.1219"

    /// Ask once: only a wearer who arranged at least one page differently from the new default, and
    /// only until they answer. A fresh install has nothing arranged and is never asked.
    static var needsLookChoice: Bool {
        guard UserDefaults.standard.string(forKey: lookChoiceKey) == nil else { return false }
        return pageCatalogs.contains { NoopPageLayout.hasArrangement(page: $0.page, catalog: $0.catalog) }
    }

    /// Read once per launch: pages consult it on every draw, and the answer can only go from pending to
    /// answered, which `lookChoiceKey` itself reports. A launch that finds no page arranged is already on
    /// the new look, and says so: otherwise a page the wearer arranges later in this build would bring
    /// the upgrade question on the next launch, as if they had come from an older one.
    static let lookChoicePendingAtLaunch: Bool = {
        let pending = needsLookChoice
        if !pending, UserDefaults.standard.string(forKey: lookChoiceKey) == nil {
            UserDefaults.standard.set("new", forKey: lookChoiceKey)
        }
        return pending
    }()

    static func useNewLook() {
        UserDefaults.standard.set("new", forKey: lookChoiceKey)
        NoopPageLayout.resetAllToDefault(pages: pageCatalogs.map(\.page))
    }

    static func keepPages() {
        UserDefaults.standard.set("kept", forKey: lookChoiceKey)
    }
}

/// The card that asks it, on Today under the header: one question, two answers, never shown again.
struct NoopNewLookCard: View {
    let onAnswer: () -> Void

    var body: some View {
        NoopNoticeCard(tint: NoopHTMLColor.blue, title: "Aura has a new default look",
                       message: "Calmer pages with the essentials first. Everything else is still one tap away in Add. Your own arrangement stays unless you switch.",
                       decline: "Keep my pages", accept: "Use the new look",
                       onDecline: {
                           NoopHaptics.play(.cancel)
                           NoopDefaults.keepPages()
                           onAnswer()
                       },
                       onAccept: {
                           NoopHaptics.play(.save)
                           noopWithAnimation(.spring(response: 0.45, dampingFraction: 0.86)) { NoopDefaults.useNewLook() }
                           onAnswer()
                       }) {
            Image(systemName: "rectangle.stack").font(.system(size: 15, weight: .semibold))
        }
    }
}

/// Told once to someone who had Aura before it had themes: a tap opens the picker, the x closes it, and after either it
/// is gone for good. Setup's own step, or a theme picked in Settings, answers it too (`NoopTheme.choose`).
struct NoopThemesCard: View {
    static var isDue: Bool { !UserDefaults.standard.bool(forKey: NoopTheme.cardSeenKey) }
    static func handled(_ seen: Bool) { UserDefaults.standard.set(seen, forKey: NoopTheme.cardSeenKey) }

    let open: () -> Void
    let close: () -> Void

    var body: some View {
        NoopNoticeCard(tint: NoopHTMLColor.blue, title: "Aura now has themes", message: "Choose yours.",
                       decline: "Close", accept: "Choose",
                       onDecline: {
                           NoopHaptics.play(.cancel)
                           close()
                       },
                       onAccept: open, onOpen: open, card: .themes, closes: true) {
            Image(systemName: "paintpalette.fill")
        }
        // The folded stack opens the picker too, not the overview.
        .environment(\.noopStackTap, nil)
    }
}

/// The first time Today stays on yesterday's date after midnight, it says why: the day ends when you
/// sleep (`NoopCycleDay`). "Got it" hides it for good; "Later" until the next launch.
struct NoopCycleDayCard: View {
    static let seenKey = "noop.cycleDay.cardSeen"
    static var laterThisLaunch = false

    static var isDue: Bool { !laterThisLaunch && !UserDefaults.standard.bool(forKey: seenKey) }

    let onAnswer: () -> Void

    var body: some View {
        NoopNoticeCard(tint: NoopHTMLColor.night, title: "Your day ends when you sleep",
                       message: "Not at midnight. Until you sleep, Today stays on the day you're in, so a late workout or coffee counts there. Night shifts too.",
                       decline: "Later", accept: "Got it",
                       onDecline: {
                           NoopHaptics.play(.cancel)
                           Self.laterThisLaunch = true
                           onAnswer()
                       },
                       onAccept: {
                           NoopHaptics.play(.save)
                           UserDefaults.standard.set(true, forKey: Self.seenKey)
                           onAnswer()
                       }, card: .dayEndsAtSleep) {
            Image(systemName: "moon.haze").font(.system(size: 15, weight: .semibold))
        }
    }
}

/// Offered once, when Aura has learned enough nights to plan a bedtime: the nudge is off until then,
/// because a nudge built on a guess is the noise Aura avoids.
struct NoopBedtimeOfferCard: View {
    let onAnswer: (Bool) -> Void

    var body: some View {
        NoopNoticeCard(tint: NoopHTMLColor.night, title: "Aura has learned your nights",
                       message: "Want a quiet nudge thirty minutes before the bedtime that gets you your own sleep need? It follows your usual wake, weekday by weekday.",
                       decline: "Not now", accept: "Nudge me",
                       onDecline: {
                           NoopHaptics.play(.cancel)
                           onAnswer(false)
                       },
                       onAccept: {
                           NoopHaptics.play(.save)
                           onAnswer(true)
                       }, card: .nightsLearned) {
            Image(systemName: "moon.stars").font(.system(size: 15, weight: .semibold))
        }
    }
}

/// For a wearer who had AI on before the log reader became a download (12.2.5): asked once on Today, since
/// they never turn AI on again and so never start it. "Not now" hides it for good; Settings › AI keeps the
/// Download button. Turning AI on starts the download itself and answers this too.
struct NoopLogReaderOfferCard: View {
    static let answeredKey = "noop.logReader.offerAnswered"

    /// AI on, the reader neither on the phone nor on its way, and the card never answered. `phase` is read
    /// last, so Today looks at the download only when the rest already says yes.
    static func isDue(companionOn: Bool, answered: Bool, phase: @autoclosure () -> AuraPackDownload.Phase) -> Bool {
        companionOn && !answered && phase() == .absent
    }

    static func answer() { UserDefaults.standard.setIfChanged(true, forKey: answeredKey) }

    let onAnswer: () -> Void

    var body: some View {
        NoopNoticeCard(tint: NoopHTMLColor.blue,
                       title: String(localized: "Download the log reader (\(AuraPack.logReader.sizeText))?"),
                       message: "Aura's own model reads what you type in Add, on this phone. It now downloads on its own, so the app stays small.",
                       decline: "Not now", accept: "Download",
                       onDecline: {
                           NoopHaptics.play(.cancel)
                           Self.answer()
                           onAnswer()
                       },
                       onAccept: {
                           NoopHaptics.play(.save)
                           Self.answer()
                           AuraDownloads.shared.logReader.start()
                           onAnswer()
                       }) {
            Image(systemName: AuraPack.logReader.symbol).font(.system(size: 15, weight: .semibold))
        }
    }
}

/// A new release, on Today, so it is seen even where notifications are off (a tester saw only the bell,
/// 3 Nov 2026). One card per build; "Later" hides that build's card for good.
struct NoopNewReleaseCard: View {
    static let laterKey = "noop.update.card.later"

    static func isDue(_ release: AuraRelease?) -> Bool {
        guard let release else { return false }
        return UserDefaults.standard.integer(forKey: laterKey) < release.build
    }

    let release: AuraRelease
    let onOpen: () -> Void
    let onLater: () -> Void

    var body: some View {
        NoopNoticeCard(tint: NoopHTMLColor.blue,
                       title: String(localized: "Aura \(release.version)\(release.prerelease ? " Beta" : "") is out"),
                       message: "See what's new and download it. Install it over this one: your data stays.",
                       decline: "Later", accept: "See what's new",
                       onDecline: {
                           NoopHaptics.play(.cancel)
                           UserDefaults.standard.set(release.build, forKey: Self.laterKey)
                           onLater()
                       },
                       onAccept: {
                           NoopHaptics.play(.tick)
                           onOpen()
                       },
                       onOpen: onOpen) {
            Image(systemName: "arrow.down.circle").font(.system(size: 15, weight: .semibold))
        }
    }
}

/// An update downloading, on Today: its progress while it comes down, then where it
/// went, or that it stopped. It takes the place of the "is out" card for that release.
struct NoopUpdateProgressCard: View {
    static let doneKey = "noop.update.card.done"

    let release: AuraRelease
    let onNotes: () -> Void
    let onHide: () -> Void
    private let center = NoopUpdateCenter.shared

    private var size: String { ByteCountFormatter.string(fromByteCount: release.ipaSize, countStyle: .file) }
    private var name: String { "Aura \(release.version)\(release.prerelease ? " Beta" : "")" }

    var body: some View {
        switch center.job(release.build) {
        case .downloading(let fraction):
            NoopNoticeCard(tint: NoopHTMLColor.blue, title: String(localized: "Downloading \(name)"),
                           message: fraction > 0 ? String(localized: "\(Int(fraction * 100))% of \(size). You can leave the app.")
                                                 : String(localized: "Starting. You can leave the app."),
                           decline: "Hide", accept: "What's new",
                           onDecline: { NoopHaptics.play(.cancel); onHide() },
                           onAccept: { NoopHaptics.play(.tick); onNotes() },
                           onOpen: onNotes, progress: fraction) {
                Image(systemName: "arrow.down").font(.system(size: 15, weight: .semibold))
            }
        case .saved(let path, let place):
            NoopNoticeCard(tint: NoopHTMLColor.green, title: String(localized: "\(name) is downloaded"),
                           message: String(localized: "It's in \(place). Sign it the way you usually do."),
                           decline: "Got it", accept: "Open Files",
                           onDecline: {
                               NoopHaptics.play(.tick)
                               UserDefaults.standard.set(release.build, forKey: Self.doneKey)
                               onHide()
                           },
                           onAccept: { NoopHaptics.play(.tick); center.showInFiles(path: path) },
                           onOpen: onNotes) {
                Image(systemName: "checkmark").font(.system(size: 15, weight: .bold))
            }
        case .failed:
            NoopNoticeCard(tint: NoopHTMLColor.amber, title: "Download stopped",
                           message: String(localized: "\(name) didn't finish downloading. Try again, or get it from the update page."),
                           decline: "Hide", accept: "Try again",
                           onDecline: { NoopHaptics.play(.cancel); onHide() },
                           onAccept: { NoopHaptics.play(.add); center.download(release) },
                           onOpen: onNotes) {
                Image(systemName: "exclamationmark").font(.system(size: 15, weight: .bold))
            }
        case .idle:
            EmptyView()
        }
    }
}

/// Backups that live only inside the app die with it (a tester lost everything on a reinstall, 2 Nov 2026).
/// Once there are a few nights worth keeping, Today asks to keep them in iCloud Drive; "Not now" waits a week.
struct NoopBackupPlaceCard: View {
    static let laterKey = "noop.backupPlace.laterAt"

    /// Due while backups are on this phone only, or there is no backup folder at all, once three nights are
    /// recorded, and not within a week of "Not now".
    static func isDue(nights: Int, now: Date = Date()) -> Bool {
        guard nights >= 3, FolderBackup.isPhoneOnly || !FolderBackup.hasFolder else { return false }
        // Where the folder picker fails, a copy saved by hand in the last week is enough.
        if FolderBackup.pickerFailed, let copy = FolderBackup.lastCopy, now.timeIntervalSince(copy) < 7 * 86_400 { return false }
        let later = UserDefaults.standard.double(forKey: laterKey)
        return later == 0 || now.timeIntervalSince1970 - later >= 7 * 86_400
    }

    let onMove: () -> Void
    let onLater: () -> Void

    var body: some View {
        NoopNoticeCard(tint: NoopHTMLColor.warm,
                       title: FolderBackup.isPhoneOnly ? "Your backups are on this phone only" : "Keep a backup",
                       message: FolderBackup.pickerFailed
                           ? "Deleting Aura deletes them too. Save a copy to iCloud Drive each week so it survives a reinstall."
                           : FolderBackup.isPhoneOnly
                           ? "Deleting Aura deletes them too. Move them to iCloud Drive so they survive a reinstall."
                           : "Choose a folder in iCloud Drive and Aura saves a backup there every day.",
                       decline: "Not now", accept: FolderBackup.pickerFailed ? "Save a copy" : FolderBackup.isPhoneOnly ? "Move now" : "Choose",
                       onDecline: {
                           NoopHaptics.play(.cancel)
                           UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Self.laterKey)
                           onLater()
                       },
                       onAccept: {
                           NoopHaptics.play(.tick)
                           onMove()
                       },
                       onOpen: onMove) {
            Image(systemName: "externaldrive.badge.icloud").font(.system(size: 15, weight: .semibold))
        }
    }
}

/// Today's way back to pairing (28 Oct 2026), for someone who skipped the strap in onboarding: the
/// bedtime offer's card, in Today's blue. It shows only while no strap is paired, and "Not now" hides
/// it until the app is next opened.
struct NoopPairStrapCard: View {
    /// "Not now" lasts the launch, not the screen: Today is rebuilt on every tab switch.
    static var deferredThisLaunch = false

    let onPair: () -> Void
    let onLater: () -> Void

    var body: some View {
        NoopNoticeCard(tint: NoopHTMLColor.blue, title: "Pair your strap",
                       message: "Recovery, sleep and strain start from the first night you wear it.",
                       decline: "Not now", accept: "Pair",
                       onDecline: {
                           NoopHaptics.play(.cancel)
                           onLater()
                       },
                       onAccept: {
                           NoopHaptics.play(.tick)
                           onPair()
                       },
                       onOpen: onPair) {
            NoopCanonicalGlyph(name: .watch, size: 16, color: NoopHTMLColor.canvas)
        }
    }
}
#endif
