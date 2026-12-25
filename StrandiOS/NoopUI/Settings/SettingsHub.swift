import Foundation
import SwiftUI
import UIKit
import UserNotifications
import PhotosUI
import AVFoundation
import StrandAnalytics
import StrandDesign
import WhoopStore

// MARK: Settings

extension NoopAct5Screens {
    /// Visual fixture: `--noop-route settings-strap --noop-settings-focus strap-broadcast` arrives as a
    /// search result would, scrolled to the row and glowing it.
    var settingsFixtureFocus: String? {
        #if DEBUG
        guard let index = CommandLine.arguments.firstIndex(of: "--noop-settings-focus"),
              CommandLine.arguments.indices.contains(index + 1) else { return nil }
        return CommandLine.arguments[index + 1]
        #else
        nil
        #endif
    }

    var settingsZoneDetail: String {
        switch NoopZoneSource.current(profile) {
        case .custom: return "five bands set by you"
        case .manualMax: return "five bands from the maximum you set"
        case .estimated: return "five bands from an estimated maximum"
        case .unconfirmed: return "five bands; confirm your profile to calculate the limits"
        }
    }

    var settingsScreen: some View {
        let query = navigation.settingsQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        // A window wide enough to split (the iPhone Duo open): you and your devices left of the fold, the pages
        // right of it, so the order still reads top to bottom, then left to right.
        let first = window.panes(margin: NoopSpace.gutter)?.first.width
        let split = first != nil
        // Search results are a page of rows: after the fold, beside the search field before it.
        return NoopScreen(topInset: 56, columns: split && query.isEmpty) {
            VStack(alignment: .leading, spacing: 12) {
                act5BackHeader("Today") { navigation.back(or: .today) }

                // Settings by page (26 Oct 2026): you and your devices, then the pages you see, then Aura
                // itself, then the rest. Every row lives on exactly one page; search reaches all of them.
                if query.isEmpty {
                    HStack(alignment: .top, spacing: NoopWindowMetrics.foldGap) {
                        VStack(alignment: .leading, spacing: 12) {
                            // Support the development first: Get a Coffee and the Roadmap it pays
                            // for, one card.
                            NoopCoffeeCard(open: { sheet = .coffee }, roadmap: { navigation.push(.settingsLater) })
                                .padding(.top, 4)
                            .transition(.opacity)

                            // Profile right under it, then Devices.
                            dividedCard { NoopSettingsProfileCard { navigation.push(.youPage) } }
                                .transition(.opacity)

                            dividedCard { settingsDevicesLine }
                                .transition(.opacity)

                            if !split { settingsHubPages }
                        }
                        .frame(width: first, alignment: .leading)
                        .frame(maxWidth: split ? nil : .infinity, alignment: .leading)
                        if split {
                            VStack(alignment: .leading, spacing: 12) { settingsHubPages }
                                .padding(.top, 4)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .transition(.opacity)
                } else {
                    settingsSearchResults
                        .transition(.opacity)
                }
            }
            // Reduce Motion keeps a short cross-fade and drops the movement.
            .animation(settingsMotionOff ? .easeInOut(duration: 0.15) : .smooth(duration: 0.24), value: query.isEmpty)
        }
        // The search's keyboard goes when the results scroll or the page is tapped, as in Apple's Settings.
        .scrollDismissesKeyboard(.immediately)
        .simultaneousGesture(TapGesture().onEnded {
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        })
        .onAppear {
            // Back on the hub, a search result has done its job.
            navigation.settingsFocus = nil
            navigation.settingsFocusGlowed = false
            #if DEBUG
            // Visual fixture: `--noop-route settings --noop-settings-query battery` opens on results.
            if let index = CommandLine.arguments.firstIndex(of: "--noop-settings-query"),
               CommandLine.arguments.indices.contains(index + 1), navigation.settingsQuery.isEmpty {
                navigation.settingsQuery = CommandLine.arguments[index + 1]
            }
            #endif
        }
    }

    /// Devices on the hub: one row whose value says what is connected, from the strap and
    /// Fitbit state Settings already reads. The rows themselves are on the Devices page.
    private var settingsDevicesLine: some View {
        let summary = devicesSummary
        return settingsLine(NoopSettingsPage.devices.title, symbol: NoopSettingsPage.devices.symbol,
                            tint: NoopSettingsPage.devices.tint, value: summary) {
            navigation.settingsFocus = nil
            navigation.push(.settingsDevices)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Devices. \(summary)")
    }

    var settingsMotionOff: Bool { systemReduceMotion || quietMotionOn }

    /// A page's name on the hub and its heading in the search results are one element, by position.
    func settingsSearchMatch(_ page: NoopSettingsPage) -> NoopSettingsSearchMatch {
        NoopSettingsSearchMatch(id: "settings-page-\(page.rawValue)", namespace: settingsSearchSpace, enabled: !settingsMotionOff)
    }

    func settingsTile(_ page: NoopSettingsPage, size: CGFloat = 29) -> some View {
        NoopSettingsTile(symbol: page.symbol, tint: page.tint, size: size)
    }

    func settingsHubRow(_ page: NoopSettingsPage) -> some View {
        Button {
            navigation.settingsFocus = nil
            navigation.push(page.route)
        } label: {
            HStack(spacing: 13) {
                settingsTile(page)
                NoopSettingsTitleValue(title: page.title)
                    .modifier(settingsSearchMatch(page))
                NoopChevron()
            }
            .padding(.vertical, NoopSettingsRow.verticalPadding)
            .frame(minHeight: NoopSettingsRow.minHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(NoopSettingsRowPressStyle())
    }

    /// One line: a tile, a title, and where it goes. The detail stays with the item, for search.
    func settingsLine(_ title: String, symbol: String, tint: Color, value: String? = nil, asset: String? = nil,
                      chevron: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 13) {
                NoopSettingsTile(symbol: symbol, tint: tint, asset: asset)
                NoopSettingsTitleValue(title: title, value: value)
                // An action does its thing here; only a row that opens a page has a chevron.
                if chevron { NoopChevron() }
            }
            .padding(.vertical, NoopSettingsRow.verticalPadding)
            .frame(minHeight: NoopSettingsRow.minHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(NoopSettingsRowPressStyle())
    }

    func lineItem(_ tint: Color, _ id: String, _ title: String, _ detail: String, symbol: String, value: String? = nil, asset: String? = nil,
                  keywords: String = "", action: @escaping () -> Void) -> NoopSettingsItem {
        NoopSettingsItem(id: id, title: title, detail: detail, keywords: keywords, hasIcon: true) {
            // The id names the row for UI tests, whose words change with the language (the Guides row has no route).
            AnyView(settingsLine(title, symbol: symbol, tint: tint, value: value, asset: asset, action: action)
                .accessibilityIdentifier(id))
        }
    }

    /// A row that does something where you are (copy, share, export) rather than opening a page. While `busy`
    /// is set, the row shows it as its value and takes no tap.
    func actionItem(_ tint: Color, _ id: String, _ title: String, _ detail: String, symbol: String,
                    keywords: String = "", busy: String? = nil, action: @escaping () -> Void) -> NoopSettingsItem {
        NoopSettingsItem(id: id, title: title, detail: detail, keywords: keywords, hasIcon: true) {
            AnyView(settingsLine(title, symbol: symbol, tint: tint, value: busy, chevron: false, action: action)
                .disabled(busy != nil))
        }
    }

    static let settingsAlertTitles = [
        "Battery alerts", "Recharge tonight", "Off-wrist reminder", "Sync reminder", "Your night is in",
        "Bedtime nudge", "Bedtime countdown", "Strain target reached", "A new best", "Session offer", "Weekly read", "Body age on Sunday", "Streak at risk", "Monday goals", "Backup reminder",
        "Morning stack after waking", "Morning stack missed, 3 h after waking", "Water reminders", "Water Live Activity"
    ]

    /// A segmented choice's current value, measured or prototype, without its Binding.
    func settingsChoice(_ title: String) -> String? {
        (liveChoice(title)?.wrappedValue) ?? preferences[title]
    }

    /// The settings pages by block, then the version.
    @ViewBuilder private var settingsHubPages: some View {
        ForEach(NoopSettingsPage.Block.allCases, id: \.self) { block in
            VStack(alignment: .leading, spacing: 8) {
                dividedCard {
                    let pages = NoopSettingsPage.allCases.filter { $0.block == block }
                    ForEach(Array(pages.enumerated()), id: \.element) { index, page in
                        if index > 0 { Divider().overlay(NoopHTMLColor.border).padding(.leading, NoopSettingsRow.separatorInset) }
                        settingsHubRow(page)
                    }
                }
            }
            .transition(.opacity)
        }

        settingsVersionFooter
            .padding(.top, 6)
            .transition(.opacity)
    }

    /// The hub's pages beside a page under Settings on a split window (the iPhone Duo open): the page shown (or
    /// the one it opens from) is lit, and a tap shows another in its place instead of stacking it. Nothing where
    /// the window does not split.
    @ViewBuilder
    func settingsSidebar(current: NoopSettingsPage? = nil) -> some View {
        if window.panes(margin: NoopSpace.gutter) != nil {
            settingsSidebarList(lit: current.map { NoopSettingsPage(route: $0.parentRoute) ?? $0 }, current: current)
        }
    }

    private func settingsSidebarList(lit: NoopSettingsPage?, current: NoopSettingsPage?) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(NoopSettingsPage.Block.allCases, id: \.self) { block in
                dividedCard {
                    let pages = NoopSettingsPage.allCases.filter { $0.block == block }
                    ForEach(Array(pages.enumerated()), id: \.element) { index, page in
                        if index > 0 { Divider().overlay(NoopHTMLColor.border).padding(.leading, NoopSettingsRow.separatorInset) }
                        Button {
                            guard page != current else { return }
                            navigation.settingsFocus = nil
                            navigation.showSettingsPage(page.route)
                        } label: {
                            HStack(spacing: 13) {
                                settingsTile(page)
                                NoopSettingsTitleValue(title: page.title)
                                NoopChevron()
                            }
                            .padding(.vertical, NoopSettingsRow.verticalPadding)
                            .frame(minHeight: NoopSettingsRow.minHeight)
                            .contentShape(Rectangle())
                            .background {
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(page.tint.opacity(page == lit ? 0.14 : 0))
                                    .padding(.horizontal, -9)
                                    .padding(.vertical, 3)
                            }
                        }
                        .buttonStyle(NoopSettingsRowPressStyle())
                        .accessibilityAddTraits(page == lit ? .isSelected : [])
                    }
                }
            }
        }
        .padding(.top, 14)
    }

    var settingsVersionFooter: some View {
        Text("Aura \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "") (\(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "")) · everything on this phone")
            .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopQuietInk()).lineSpacing(4).padding(.horizontal, 2)
    }

    // MARK: Settings pages

    func settingsPageScreen(_ page: NoopSettingsPage) -> some View {
        let focus = navigation.settingsFocus ?? settingsFixtureFocus
        // Built once per redraw: the page, its switch tick and its reset footer all read these rows.
        // A section left with no rows (the strap's alerts for a Fitbit with no strap) is not drawn.
        let sections = settingsSections(page).filter { !$0.items.isEmpty }
        let items = page == .later ? [] : sections.flatMap(\.items)
        // A split window (the iPhone Duo open): Settings' pages stay listed before the fold, this one lit, and its
        // rows stand after it, as Apple's Settings does on a wide screen.
        return NoopScreen(topInset: 56, initialScrollID: focus,
                          columns: true) {
            NoopSpreadStack(spacing: 12) {
                act5BackHeader(page.parentRoute.screenTitle) { navigation.back(or: page.parentRoute) }
                settingsSidebar(current: page)
            } content: {
                if page == .about {
                    // About opens on who and what this is, then Get a Coffee on its own, as a card.
                    NoopAboutHeader()
                        .padding(.vertical, 6)
                        .opacity(settingsEntered ? 1 : 0)
                    NoopCoffeeCard { sheet = .coffee }
                }

                ForEach(sections) { section in
                    VStack(alignment: .leading, spacing: 8) {
                        if let title = section.title {
                            NoopSectionLabel(title).padding(.horizontal, 2).padding(.top, 8)
                        }
                        if let note = section.note {
                            Text(note.noopLocalized)
                                .font(NoopHTMLFont.sans(NoopType.caption))
                                .foregroundStyle(NoopSettingsColor.note)
                                .lineSpacing(4)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.horizontal, 2)
                                .padding(.bottom, 2)
                        }
                        dividedCard {
                            ForEach(Array(section.items.enumerated()), id: \.element.id) { index, item in
                                if index > 0 {
                                    // Under a row with a tile the line starts at its title, as on the hub.
                                    Divider().overlay(NoopHTMLColor.border)
                                        .padding(.leading, section.items[index - 1].hasIcon ? NoopSettingsRow.separatorInset : 0)
                                }
                                item.row()
                                    .environment(\.noopCompactRows, true)
                                    .id(item.id)
                                    // No dot in the margin for a changed setting (tester, 4 Nov 2026: it said nothing about
                                    // what it meant); the reset footer below names what is changed, as Apple's pages would.
                                    .background {
                                        // A search result's row glows once on arrival, then settles.
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .fill(page.tint.opacity(settingsGlowID == item.id ? 0.14 : 0))
                                            .padding(.horizontal, -9)
                                            .padding(.vertical, 3)
                                    }
                            }
                        }
                    }
                    .padding(.top, section.title == nil ? 3 : 0)
                }

                if page == .about {
                    Text("Built at night, on one phone, with one strap and a lot of coffee. Thanks for wearing it with me. — \(NoopAuraLinks.maker)")
                        .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopQuietInk())
                        .lineSpacing(4).padding(.horizontal, 2).padding(.top, 6)
                }

                settingsResetFooter(page, changed: items.map(\.title).filter(settingsChanged))
            }
        }
        // A selection tick for every switch or choice that actually changes on this page.
        // A tick for every switch that flips on this page. Choices tick in NoopTabs, a reset plays its own haptic.
        .sensoryFeedback(trigger: settingsSignature(items)) { _, _ in settingsResetting ? nil : .selection }
        .task {
            if page == .alerts { await readNotificationAuth() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            guard page == .alerts else { return }
            Task { await readNotificationAuth() }
        }
        .onAppear {
            if systemReduceMotion || quietMotionOn {
                settingsEntered = true
            } else {
                noopWithAnimation(.spring(response: 0.46, dampingFraction: 0.78).delay(0.05)) { settingsEntered = true }
            }
        }
        // A search result's row glows once on arrival, then settles. Leaving the page or a new
        // result cancels the old glow instead of letting its timer clear the new one.
        .task(id: focus) {
            guard let focus, !navigation.settingsFocusGlowed else { return }
            navigation.settingsFocusGlowed = true
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { settingsGlowID = nil; return }
            noopWithAnimation(NoopMotion.fadeOut) { settingsGlowID = focus }
            try? await Task.sleep(for: .milliseconds(1400))
            guard !Task.isCancelled else { settingsGlowID = nil; return }
            noopWithAnimation(.easeInOut(duration: 0.9)) { settingsGlowID = nil }
        }
    }

    /// A row for the AI opt-ins, which live in their own storage rather than the preference table.
    @ViewBuilder
    func aiSwitchRow(_ title: String, detail: String, isOn: Bool, tint: Color, symbol: String? = nil, flip: @escaping () -> Void) -> some View {
        if settingsSurface {
            settingsSwitchLine(title, detail: detail, symbol: symbol, tint: tint) {
                NoopA5TintToggle(isOn: isOn, tint: NoopSettingsColor.on, label: title, action: flip)
            }
        } else {
        HStack(spacing: 13) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title.noopLocalized).font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.ink)
                Text(detail.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopSettingsColor.note)
            }
            Spacer(minLength: 8)
            NoopA5TintToggle(isOn: isOn, tint: tint, label: title, action: flip)
        }
        .padding(.vertical, 13)
        }
    }

    /// The agreement is what grants her the data: all of it, with sensitive topics as chosen there.
    func agreeToCompanion(includeSensitive: Bool) {
        var grants = SveaDataGrants.all
        if !includeSensitive { grants.allowed.remove(.tender) }
        // The calendar has its own switch, which asks iOS: agreeing never turns it on.
        grants.allowed.remove(.calendar)
        grants.save()
        UserDefaults.standard.set(grants.allowed.count, forKey: "noop.html.svea-grant-count")
        coach.dataConsent = true
        setCompanion(true)
        if sheet == .aiAgreement { sheet = nil }
        if !coach.isConfigured { navigation.push(.setup) }
    }

    /// Off also stops anything she had scheduled, and takes Biscuit with her.
    func setCompanion(_ on: Bool) {
        companionOn = on
        ModelWatchBackgroundTask.updateSchedule()
        // Turning AI on fetches Aura's own log reader (a download, not in the app); its row in this section
        // shows the progress. Turning it off keeps the file: Storage deletes it.
        if on {
            AuraDownloads.shared.logReader.start()
            NoopLogReaderOfferCard.answer()
        }
        if !on {
            UserDefaults.standard.set(false, forKey: SveaProactiveBackgroundTask.enabledKey)
            coach.proactiveLevel = .off
            SveaProactiveBackgroundTask.updateSchedule(enabled: false)
        }
        NoopCompanionPublish.publish(trainedToday: false)
    }

    func toggleItem(_ tint: Color, _ id: String, _ title: String, _ detail: String, badge: String? = nil,
                    keywords: String = "", symbol: String? = nil) -> NoopSettingsItem {
        NoopSettingsItem(id: id, title: title, detail: detail, keywords: keywords, hasIcon: symbol != nil) {
            AnyView(toggleRow(title, detail: detail, badge: badge, symbol: symbol, tint: tint))
        }
    }

    /// A switch that came out of the Lab keeps the Lab's row: its badge, its gate and its strap write.
    func labItem(_ tint: Color, _ id: String, _ title: String, _ detail: String, badge: String? = nil, gate: String? = nil,
                 keywords: String = "", symbol: String? = nil) -> NoopSettingsItem {
        NoopSettingsItem(id: id, title: title, detail: detail, keywords: keywords, hasIcon: symbol != nil) {
            AnyView(labToggle(title, detail: detail, badge: badge, gate: gate, tint: tint, symbol: symbol))
        }
    }

    func linkItem(_ tint: Color, _ id: String, _ title: String, _ detail: String, symbol: String, value: String? = nil,
                  keywords: String = "", action: @escaping () -> Void) -> NoopSettingsItem {
        NoopSettingsItem(id: id, title: title, detail: detail, keywords: keywords, hasIcon: true) {
            AnyView(copyRow(title, detail: detail, symbol: symbol, tint: tint, value: value, action: action))
        }
    }

    /// The language row's line. iOS picks an app's language only at launch, so a change waits for a reopen.
    private var languageDetail: String {
        AppLanguage.resolve(appLanguageRaw) == AppLanguage.atLaunch
            ? "the words in Aura; units and clock stay as set" : "close and reopen Aura to switch"
    }

    func segmentItem(_ tint: Color, _ id: String, _ title: String, _ detail: String, choices: [String],
                     disabled: Set<String> = [], keywords: String = "", symbol: String? = nil) -> NoopSettingsItem {
        NoopSettingsItem(id: id, title: title, detail: detail, keywords: keywords, hasIcon: symbol != nil) {
            AnyView(segmentRow(title, detail: detail, choices: choices, disabledChoices: disabled,
                               symbol: symbol, tint: symbol == nil ? nil : tint))
        }
    }

    /// Fourth tab, chosen from pictures of the tabs, each in the colour the tab lights in.
    var fourthTabItem: NoopSettingsItem {
        NoopSettingsItem(id: "look-fourth-tab", title: "Fourth tab", detail: "the last tab in the bar",
                         keywords: "tab bar nutrition food water hydration sleep sober replace swap") {
            AnyView(NoopFourthTabPicker(choices: NoopFourthTab.choices(foodOn: foodTrackingOn, waterOn: waterTrackingOn),
                                        selected: NoopFourthTab.resolved(fourthTabRaw, foodOn: foodTrackingOn, waterOn: waterTrackingOn)) { tab in
                fourthTabRaw = tab.rawValue
            })
        }
    }

    /// How long a ghost chat stays: until Aura closes, or a set time kept on the phone and then deleted.
    func ghostChatsItem(tint: Color) -> NoopSettingsItem {
        let current = CoachGhostLifetime(rawValue: ghostLifetimeRaw) ?? .untilClose
        return NoopSettingsItem(id: "svea-ghost", title: "Ghost chats go", detail: "Svea keeps nothing from a ghost chat",
                                keywords: "ghost private incognito unsaved chat disappear delete", hasIcon: true) {
            AnyView(Menu {
                Picker("Ghost chats go".noopLocalized, selection: $ghostLifetimeRaw) {
                    ForEach(CoachGhostLifetime.allCases, id: \.self) { Text($0.title).tag($0.rawValue) }
                }
            } label: {
                HStack(spacing: 13) {
                    NoopSettingsTile(symbol: NoopSettingsGlyph.hidden.rawValue, tint: tint)
                    NoopSettingsTitleValue(title: "Ghost chats go", value: current.title)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 12, weight: .semibold)).foregroundStyle(NoopSettingsColor.secondary)
                }
                .padding(.vertical, NoopSettingsRow.verticalPadding)
                .frame(minHeight: NoopSettingsRow.minHeight)
                .contentShape(Rectangle())
            }
            .buttonStyle(NoopSettingsRowPressStyle()))
        }
    }

    /// Language as one row that opens the list: five scripts no longer squeeze into one control.
    var languageItem: NoopSettingsItem {
        let choices = AppLanguage.shipped.map { $0 == .system ? "iPhone" : $0.autonym }
        let binding = liveChoice("Language")
        return NoopSettingsItem(id: "look-language", title: "Language", detail: languageDetail,
                                keywords: "language translate english georgian ქართული español spanish", hasIcon: true) {
            AnyView(VStack(alignment: .leading, spacing: 0) {
                Menu {
                    Picker("Language".noopLocalized, selection: binding ?? .constant("iPhone")) {
                        ForEach(choices, id: \.self) { Text($0.noopLocalized).tag($0) }
                    }
                } label: {
                    HStack(spacing: 13) {
                        NoopSettingsTile(symbol: NoopSettingsGlyph.globe.rawValue, tint: Color(hex: 0x6FCFB4))
                        NoopSettingsTitleValue(title: "Language", value: binding?.wrappedValue ?? "iPhone")
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 12, weight: .semibold)).foregroundStyle(NoopSettingsColor.secondary)
                    }
                    .padding(.vertical, NoopSettingsRow.verticalPadding)
                    .frame(minHeight: NoopSettingsRow.minHeight)
                    .contentShape(Rectangle())
                }
                .buttonStyle(NoopSettingsRowPressStyle())
                // iOS picks an app's language at launch: say so only while a change is waiting for it.
                if AppLanguage.resolve(appLanguageRaw) != AppLanguage.atLaunch { settingsGateNote(languageDetail) }
            })
        }
    }

    /// Every page's rows, in order. The page draws them, the hub reads their state and search
    /// indexes them, so the three can never disagree about what exists or where it lives.
    func settingsSections(_ page: NoopSettingsPage) -> [NoopSettingsSection] {
        // What Aura does not have yet lives on the Roadmap only, so a page shows what works.
        return settingsBaseSections(page)
    }

    /// How a fresh install starts, for every switch a page can reset. Rows not listed here (links,
    /// the app icon, Svea's manner, anything that writes to the strap beyond Broadcast) are never
    /// marked changed and never reset.
    static let settingsToggleDefaults: [String: Bool] = [
        "Keep the screen on in a workout": false, "Find workouts you didn't start": true, "Weather on sessions": false, "Medals and trophies": true, "Wear streak": true, "Auto-pause runs": false, "Auto-pause rides": false, "Voice cues": false, "Heart rate in voice cues": true, "Lift on the Lock Screen": true, "Workout on the Lock Screen": true, "Fitness Focus during sessions": true,
        "Live heart rate in the Dynamic Island": true, "Sync on the Lock Screen": true, "Keep the screen on while syncing": false,
        "Hourly sync at any charge": false, "Recharge tonight": true, "Strain target reached": false,
        "Power saving": false, "Pause the HRV stream when low": true,
        "Continuous HRV capture": false, "Overnight only": true, "Broadcast heart rate": false,
        "Quiet hours": false, "Battery alerts": true, "Off-wrist reminder": true, "Sync reminder": true, "Exponential strain": false, "Strength in Strain": false, "Body shape in body age": false,
        "Your night is in": true, "Bedtime nudge": false, "Bedtime countdown": false, "A new best": false, "Session offer": false, "Weekly read": false, "Body age on Sunday": true, "Streak at risk": true, "Monday goals": true, "Hide the tab bar while scrolling": false, "Food tracking": true,
        "Backup reminder": true, "Tell me when one ends": true, "Morning stack after waking": false, "Morning stack missed, 3 h after waking": true, "Water reminders": true, "Water Live Activity": true, "Water tracking": true,
        "Reduce motion in Aura": false, "Reward sounds": true, "Touch sounds": false
    ]

    /// True when a row's stored value is not what a fresh install has. Production only: the seeded
    /// prototype has no stored settings to compare.
    func settingsChanged(_ title: String) -> Bool {
        if let start = Self.settingsToggleDefaults[title] { return labControlIsOn(title) != start }
        switch title {
        case "Units": return settingsChoice("Units") != (NoopDefaults.regionUnitSystem == .imperial ? "Imperial" : "Metric")
        case "Distance":
            return settingsChoice("Distance") != (settingsChoice("Units") == "Imperial" ? "Miles" : "Kilometres")
        case "Temperature":
            return settingsChoice("Temperature") != (settingsChoice("Units") == "Imperial" ? "°F" : "°C")
        case "Strain": return settingsChoice("Strain") == "0–21"
        case "Skin temperature": return settingsChoice(title) == "From normal"
        case "Sleep chart": return sleepChart != .stepped
        case "Trend charts": return settingsChoice(title) == "As bars"
        case "Clock": return ClockFormatPreference.from(stored: clockRaw) != .system
        case "Day ends at": return DayCycleMode.persisted(dayCycleModeRaw) != .sleepOnset
        case "Fourth tab":
            return NoopFourthTab.resolved(fourthTabRaw, foodOn: foodTrackingOn, waterOn: waterTrackingOn)
                != NoopFourthTab.resolved("", foodOn: foodTrackingOn, waterOn: waterTrackingOn)
        case "Power saving at": return powerSavingPct != 20
        case "Speak every": return voiceCuesIntervalRaw != VoiceCues.Interval.km.rawValue
        default: return false
        }
    }

    /// Put one row back the way a fresh install has it, through the same path a tap takes, so every
    /// side effect (a notice re-planned, the HRV stream re-armed, the strap told) runs as it would.
    func settingsReset(_ title: String) {
        if let start = Self.settingsToggleDefaults[title] {
            guard labControlIsOn(title) != start else { return }
            if title == "Broadcast heart rate" { toggleLabControl(title) } else { flip(title) }
            return
        }
        switch title {
        // Removed, not written: an untouched setting follows the iPhone's region again.
        case "Units": UserDefaults.standard.removeObject(forKey: UnitPrefs.systemKey)
        case "Distance": setDistance("")
        case "Temperature": temperatureRaw = ""
        case "Strain": effortScaleRaw = ""
        case "Skin temperature": setSkinTempChange(false)
        case "Sleep chart": setSleepChart(.stepped)
        case "Trend charts": trendStyleRaw = ""
        case "Clock": clockRaw = ClockFormatPreference.system.rawValue
        case "Day ends at": setDayCycle(.sleepOnset)
        case "Fourth tab": fourthTabRaw = NoopFourthTab.nutrition.rawValue
        case "Power saving at": powerSavingPct = 20; model.applyPowerSaving()
        case "Speak every": voiceCuesIntervalRaw = VoiceCues.Interval.km.rawValue
        default: break
        }
    }

    /// Sleep to sleep (the default) or midnight to midnight, for the whole app. Days already scored are scored
    /// again under the new rule, as the classic screen did; food, water and logs already filed keep their day.
    func setDayCycle(_ mode: DayCycleMode) {
        guard DayCycleMode.persisted(dayCycleModeRaw) != mode else { return }
        dayCycleModeRaw = mode.rawValue
        Task { await model.intelligence.analyzeRecent(); await model.repo.refresh() }
    }

    /// Kilometres or miles on every page, banner and widget; empty follows Units.
    func setDistance(_ raw: String) {
        distanceSystemRaw = raw
        Task {
            await model.repo.refresh()
            await WidgetPanelsPublisher.publish(from: model, force: true)
        }
    }

    /// The temperature, or the change from the wearer's normal, on every page and widget that shows it.
    func setSkinTempChange(_ on: Bool) {
        skinTempDisplayRaw = on ? SkinTempDisplay.Kind.deviation.rawValue : ""
        Task {
            await model.repo.refresh()
            await WidgetPanelsPublisher.publish(from: model, force: true)
        }
    }

    /// The Sleep widget draws the same chart, so it is published again.
    func setSleepChart(_ chart: NoopSleepChart) {
        guard sleepChart != chart else { return }
        sleepChart = chart
        Task { await WidgetPanelsPublisher.publish(from: model, force: true) }
    }

    func settingsSignature(_ items: [NoopSettingsItem]) -> String {
        items.map { labControlIsOn($0.title) ? "1" : "0" }.joined()
    }

    @ViewBuilder
    func settingsResetFooter(_ page: NoopSettingsPage, changed: [String]) -> some View {
        if !changed.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Button { confirmingSettingsReset = true } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.counterclockwise").font(.system(size: 13, weight: .semibold))
                        Text("Reset \(page.title) to how Aura starts")
                            .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                    }
                    .foregroundStyle(page.tint)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 48)
                    .background(page.tint.opacity(0.08), in: RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous).stroke(page.tint.opacity(0.24), lineWidth: 0.5))
                }
                .buttonStyle(NoopHTMLPressStyle())
                Text("Changed from how Aura starts: \(changed.formatted(.list(type: .and))). Resetting puts them back; your data stays as it is.")
                    .font(NoopHTMLFont.sans(NoopType.caption))
                    .foregroundStyle(NoopSettingsColor.note)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 2)
            }
            .padding(.top, 14)
            .transition(.opacity)
            .confirmationDialog(String(localized: "Reset \(page.title)?"), isPresented: $confirmingSettingsReset, titleVisibility: .visible) {
                Button(changed.count == 1 ? String(localized: "Reset 1 setting") : String(localized: "Reset \(changed.count) settings"), role: .destructive) {
                    settingsResetting = true
                    noopWithAnimation(NoopMotion.reveal) { changed.forEach(settingsReset) }
                    NoopHaptics.play(.save)
                    // Long enough for the page to redraw with the reset values, short of any next tap.
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(300))
                        settingsResetting = false
                    }
                }
                Button("Keep them", role: .cancel) {}
            } message: {
                Text(changed.joined(separator: ", "))
            }
        }
    }

    func settingsBaseSections(_ page: NoopSettingsPage) -> [NoopSettingsSection] {
        // Every control on a page wears the page's colour, the same one as its tile on the hub.
        let tint = page.tint
        switch page {
        case .devices: return devicesSections(tint: tint)
        case .sleep: return sleepSections(tint: tint)
        case .fitness: return fitnessSections(tint: tint)
        case .scores: return scoresSections(tint: tint)
        case .strap: return strapSections(tint: tint)
        case .alerts: return alertsSections(tint: tint)
        case .svea: return sveaSections(tint: tint)
        case .data: return dataSections(tint: tint)
        case .look: return lookSections(tint: tint)
        case .lab: return labSections(tint: tint)
        case .updates: return updatesSections(tint: tint)
        case .battery: return batterySections(tint: tint)
        case .later: return []
        case .about: return aboutSections(tint: tint)
        }
    }

    /// A page's own notices live on Notifications; the page shows how many are on and opens them there,
    /// scrolled to the first and glowing it, so a switch is never in two places.
    /// Every page's way into its notices wears the Notifications tile: the same red bell wherever it sits.
    func alertsLinkItem(_ id: String, _ title: String, titles: [String], focus: String) -> NoopSettingsItem {
        let on = titles.filter(isEnabled).count
        let detail = titles.count == 1 ? (on == 1 ? String(localized: "on · in Notifications") : String(localized: "off · in Notifications")) : String(localized: "\(on) of \(titles.count) on · in Notifications")
        return NoopSettingsItem(id: id, title: title, detail: detail, keywords: "notifications alerts", focusable: true, hasIcon: true) {
            AnyView(copyRow(title, detail: detail, symbol: NoopSettingsPage.alerts.symbol, tint: NoopSettingsPage.alerts.tint) {
                navigation.settingsFocus = focus
                navigation.settingsFocusGlowed = false
                navigation.push(.settingsAlerts)
            })
        }
    }

    /// iOS's own permission, stated plainly at the top of Notifications: every switch below is moot
    /// without it, and a denied one can only be fixed in iOS Settings.
    func notificationPermissionRow(tint: Color) -> some View {
        let status = notificationAuth
        let allowed = status == .authorized || status == .provisional || status == .ephemeral
        let denied = status == .denied
        let title = status == nil ? "Checking with iOS…" : allowed ? "Allowed on this iPhone" : denied ? "Turned off in iOS Settings" : "Not allowed yet"
        let detail = allowed ? "Banners and sounds come through for every switch that is on."
            : denied ? "Nothing below can reach you until notifications are back on for Aura."
            : "Aura asks once, at the end of setup, and never on its own later. Allow it here whenever you want the notices below."
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 13) {
                ZStack {
                    Circle().fill((allowed ? Self.green : denied ? NoopHTMLColor.red : NoopHTMLColor.faint).opacity(0.16))
                    Group {
                        if allowed {
                            Image(systemName: "checkmark").font(.system(size: 13, weight: .bold))
                        } else {
                            (denied ? NoopSettingsGlyph.silence : .alerts).drawn(size: 19)
                        }
                    }
                    .foregroundStyle(allowed ? Self.green : denied ? NoopHTMLColor.red : NoopHTMLColor.copy)
                }
                .frame(width: 30, height: 30)
                .noopAnimation(NoopMotion.reveal, value: allowed)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title.noopLocalized).font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                    Text(detail.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopSettingsColor.note).lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            if status == .notDetermined || denied {
                Button {
                    if denied {
                        if let url = URL(string: UIApplication.openNotificationSettingsURLString) { UIApplication.shared.open(url) }
                    } else {
                        Task {
                            _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
                            await readNotificationAuth()
                            await AuraNotices.refresh(repo: model.repo)
                        }
                    }
                } label: {
                    Text(denied ? "Open iOS Settings" : "Allow notifications")
                        .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.ink)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 44)
                        .background(tint.opacity(0.2), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(tint.opacity(0.4), lineWidth: 0.5))
                }
                .buttonStyle(NoopHTMLPressStyle())
                .transition(.opacity)
            }
        }
        .padding(.vertical, 14)
        .accessibilityElement(children: .contain)
    }

    func readNotificationAuth() async {
        let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        noopWithAnimation(NoopMotion.reveal) { notificationAuth = status }
    }

    var recalibrateBaselinesRow: some View {
        // Drawn like every other Settings row.
        VStack(alignment: .leading, spacing: 0) {
            settingsLine(baselinesRestarting ? "Baselines restarting from tonight" : "Recalibrate your baselines",
                         symbol: NoopSettingsGlyph.gauge.rawValue,
                         tint: baselinesRestarting ? Self.green : Color(hex: 0xF2B45C), chevron: false) {
                // Production runs the real re-anchor the classic screen uses: no day is deleted,
                // only the day the four baselines re-learn from moves, then a rescore.
                if !baselinesRestarting {
                    Baselines.recalibrateRecoveryBaselines()
                    Task { await model.intelligence.analyzeRecent(); await model.repo.refresh() }
                    baselinesRestarting = true
                }
            }
            // A tap restarts at once, so what it does stays in view under it.
            settingsGateNote(baselinesRestarting
                ? "HRV, resting pulse, respiration and skin temperature all rebuild over about four nights. Your history stays where it is."
                : "Restart the four-night build-up if a bad week — being ill, a flight — set it wrong.")
        }
    }

    /// Apple Health's state in one or two words, for the Your data row's value.
    /// The Google Health row's state in a word.
    var googleHealthStateValue: String {
        switch GoogleHealthLink.shared.state {
        case .connected: "On"
        case .needsSignIn: "Sign in"
        case .signedOut: GoogleHealthLink.isConfigured ? "Off" : "Set up"
        }
    }

    var healthStateValue: String {
        switch health.auth {
        case .authorized: "On"
        case .denied: "Not allowed"
        case .entitlementMissing, .unavailable: "Unavailable"
        case .unknown: "Off"
        }
    }

    /// The Apple Health row's state in words, so a tap never ends in silence.
    func healthStateLine(report: HealthWritebackReport?, wroteKinds: Int, relative: RelativeDateTimeFormatter) -> String {
        switch health.auth {
        case .authorized:
            return report.map { String(localized: "wrote \(wroteKinds) kinds \u{00B7} \(relative.localizedString(for: $0.completedAt, relativeTo: Date()))") } ?? String(localized: "connected")
        case .entitlementMissing: return "This copy of Aura was signed without Apple Health access, so Aura can't appear in the Health app. To connect it, save a backup, then install Aura again with a signer that keeps HealthKit."
        case .denied: return "not allowed in Settings › Health"
        case .unavailable: return "not available on this device"
        case .unknown: return "not connected"
        }
    }

    /// Asks iOS for Apple Health and always says how it went, with the strap sync's own haptics.
    func connectHealth() {
        guard !connectingHealth else { return }
        connectingHealth = true
        healthNoteWarns = false
        NoopHaptics.play(.tick)
        Task {
            await health.requestAuthorization()
            connectingHealth = false
            switch health.auth {
            case .authorized:
                NoopHaptics.play(.syncDone)
                healthNote = "Connected. Aura writes to Apple Health from now on."
                _ = await health.sync()
            case .entitlementMissing:
                NoopHaptics.play(.cancel)
                healthNote = "iOS won't let this copy of Aura in. Shortcuts still gets your data there: use the button above."
            case .denied:
                NoopHaptics.play(.cancel)
                healthNote = "iOS didn't allow it. Turn Aura on in Settings › Health › Data Access & Devices." + (health.lastAuthProblem.map { "\n\($0)" } ?? "")
            case .unavailable:
                NoopHaptics.play(.cancel)
                healthNote = "Apple Health isn't available on this device."
            case .unknown:
                NoopHaptics.play(.cancel)
                healthNote = "Nothing came back from iOS. Try again in a moment." + (health.lastAuthProblem.map { "\n\($0)" } ?? "")
            }
        }
    }

    // MARK: Settings search

    var settingsIndex: [NoopSettingsHit] {
        // On the way only repeats what each page already lists.
        NoopSettingsPage.allCases.filter { $0 != .later }.flatMap { page in
            settingsSections(page).flatMap { section in
                section.items.map { NoopSettingsHit(page: page, section: section.title, item: $0) }
            }
        }
    }

    var settingsSearchResults: some View {
        let hits = settingsIndex.filter {
            settingsSearchMatches([$0.item.title, $0.item.detail, $0.item.keywords, $0.page.title, $0.section ?? ""].joined(separator: " "))
        }
        let pages = NoopSettingsPage.allCases.filter { page in hits.contains { $0.page == page } }
        return VStack(alignment: .leading, spacing: 12) {
            ForEach(pages) { page in
                VStack(alignment: .leading, spacing: 8) {
                    NoopSectionLabel(page.title)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .modifier(settingsSearchMatch(page))
                        .padding(.horizontal, 2).padding(.top, 4)
                    dividedCard {
                        let rows = hits.filter { $0.page == page }
                        ForEach(Array(rows.enumerated()), id: \.element.id) { index, hit in
                            if index > 0 { Divider().overlay(NoopHTMLColor.border) }
                            settingsResultRow(hit)
                        }
                    }
                }
            }
            settingsDestinationResults(hasSettingHits: !hits.isEmpty)
        }
    }

    func settingsResultRow(_ hit: NoopSettingsHit) -> some View {
        Button {
            navigation.settingsFocus = hit.item.focusable ? hit.item.id : nil
            navigation.settingsFocusGlowed = false
            navigation.push(hit.page.route)
        } label: {
            HStack(spacing: 13) {
                settingsTile(hit.page, size: 26)
                VStack(alignment: .leading, spacing: 2) {
                    Text(hit.item.title.noopLocalized)
                        .font(NoopHTMLFont.sans(NoopType.footnote))
                        .foregroundStyle(NoopHTMLColor.ink)
                    Text(([hit.page.title] + [hit.section].compactMap { $0 }).joined(separator: " › "))
                        .font(NoopHTMLFont.sans(NoopType.caption))
                        .foregroundStyle(NoopSettingsColor.note)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                NoopChevron()
            }
            .padding(.vertical, 11)
            .frame(minHeight: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(NoopSettingsRowPressStyle())
    }

    // Search aliases preserve discoverability for screens that are not settings at all.
    var movedSettingsDestinations: [(title: String, home: String, aliases: String, route: NoopRoute, parent: NoopRoute)] {
        [
            (String(localized: "Biomarkers"), String(localized: "Trends"), "bloodwork blood tests lab results markers", .labs, .trends),
            (String(localized: "Import a file"), String(localized: "Your data · Bring your history in"), "nutrition calories macros csv history import", .importHistory, .settingsData),
            // Settings › You left on 12 Dec 2026: Profile is Your details on You, Body lives on Fitness.
            (String(localized: "Your details"), String(localized: "You"), "profile photo name birth date sex age you height weight max maximum heart rate hr bpm cycle period menstrual menstruation", .settingsYou, .settings),
            (String(localized: "You"), String(localized: "Today"), "streak pause freeze trophies medals progress level quests weekly challenge focus stamps chests rewards devices records highlights personal best bests moments recap looks", .youPage, .today),
            (String(localized: "Body"), String(localized: "Fitness"), "height weight waist measurements body", .fitnessBody, .fitness),
            (String(localized: "Weekly digest"), String(localized: "Trends"), "week summary", .digest, .trends),
            (String(localized: "Trends report"), String(localized: "Trends"), "pdf export window report", .report, .trends)
        ]
    }

    func settingsSearchMatches(_ text: String) -> Bool {
        let words = navigation.settingsQuery.lowercased().split(whereSeparator: { $0.isWhitespace })
        return words.allSatisfy { text.localizedCaseInsensitiveContains(String($0)) }
    }

    func settingsDestinationResults(hasSettingHits: Bool) -> some View {
        let results = movedSettingsDestinations.filter {
            settingsSearchMatches($0.title + " " + $0.home + " " + $0.aliases)
        }
        return VStack(alignment: .leading, spacing: 8) {
            if !results.isEmpty {
                NoopSectionLabel("Elsewhere in Aura").padding(.horizontal, 2).padding(.top, 4)
                dividedCard {
                    VStack(spacing: 0) {
                        ForEach(results.indices, id: \.self) { index in
                            let result = results[index]
                            if index > 0 { Divider().overlay(NoopHTMLColor.border) }
                            copyRow(result.title, detail: result.home, tint: Self.blush) {
                                navigation.enter(result.route, from: result.parent)
                            }
                        }
                    }
                }
            } else if !hasSettingHits {
                Text("Nothing matches “\(navigation.settingsQuery.trimmingCharacters(in: .whitespaces))”. Try battery, sleep, units or backup.")
                    .font(NoopHTMLFont.sans(NoopType.caption))
                    .foregroundStyle(NoopHTMLColor.copy)
                    .padding(.vertical, 12)
                    .padding(.horizontal, 2)
            }
        }
    }

    var currentChangelogDisplayVersion: String {
        let raw = AppChangelog.currentVersion
        let parts = raw.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 3, parts.last == "0" else { return raw }
        return parts.dropLast().joined(separator: ".")
    }

    func soonRow(_ title: String, detail: String, glyph: NoopCanonicalGlyphName) -> some View {
        HStack(spacing: 13) {
            NoopCanonicalGlyph(name: glyph, size: 19, color: Color(hex: 0x4E5854))
                .frame(width: 21)
            VStack(alignment: .leading, spacing: 2) {
                Text(title.noopLocalized)
                    .font(NoopHTMLFont.sans(NoopType.footnote))
                    .foregroundStyle(Color(hex: 0x8B958F))
                Text(detail.noopLocalized)
                    .font(NoopHTMLFont.sans(NoopType.caption))
                    .foregroundStyle(Color(hex: 0x7F8A85))
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Text("Later")
                .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold))
                .noopCapsTracking(0.95)
                .textCase(String.noopHasCaps ? .uppercase : nil)
                .foregroundStyle(Color(hex: 0x7F8A85))
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.white.opacity(0.09), lineWidth: 0.5))
        }
        .padding(.vertical, 14)
    }

    var doubleTapValue: String {
        switch behavior.doubleTapAction {
        case .sleepMark: "Sleep mark"
        case .hapticClock: "Buzz the time"
        case .buzzBack: "Buzz back"
        case .logItem: LogCatalog.items.first { $0.id == behavior.doubleTapLogItem }?.name ?? "Log"
        case .sessionLap: "Lap"
        case .sessionToggle: "Session"
        case .stopBuzz: "Stop a buzz"
        case .runShortcut: "Shortcut"
        default: behavior.doubleTapAction.label
        }
    }

    var doubleTapScreen: some View {
        NoopScreen(topInset: 56, columns: true) {
            NoopSpreadStack(spacing: 20) {
                act5BackHeader("Automations") { navigation.back(or: .automations) }
                // A split window (the iPhone Duo open): Settings' pages before the fold, the actions after it.
                settingsSidebar()
            } content: {
                doubleTapGroup("Mark", [
                    (.sleepMark, "Sleep mark", NoopSettingsGlyph.sleep.rawValue, Color(hex: 0x5E5CE6), "A bedtime or wake tap in your sleep record"),
                    (.markMoment, "Mark a moment", NoopSettingsGlyph.place.rawValue, Color(hex: 0xFF375F), "Pin this instant on your timeline"),
                    (.logItem, "Log something", NoopSettingsGlyph.add.rawValue, Color(hex: 0x30D158), "One item, logged with no phone")
                ])
                doubleTapGroup("Feel it", [
                    (.hapticClock, "Buzz the time", NoopSettingsGlyph.clock.rawValue, Color(hex: 0xFF9F0A), "The strap taps out the hour and minutes"),
                    (.buzzBack, "Buzz back", NoopSettingsGlyph.buzz.rawValue, Color(hex: 0x64D2FF), "One buzz says the strap is connected"),
                    (.stopBuzz, "Stop a buzz", NoopSettingsGlyph.silence.rawValue, Color(hex: 0xFF453A), "Silences whatever is buzzing now")
                ])
                doubleTapGroup("Train", [
                    (.sessionLap, "Lap or next set", NoopSettingsGlyph.flag.rawValue, Color(hex: 0x30D158), "Marks a lap while a session runs"),
                    (.sessionToggle, "Start or stop a session", NoopSettingsGlyph.shoe.rawValue, Color(hex: 0xFF9F0A), "Tap twice more to stop, so a knock cannot end it")
                ])
                doubleTapGroup("More", [
                    (.runShortcut, "Run a Shortcut", NoopSettingsGlyph.wand.rawValue, Color(hex: 0xBF5AF2), "Opens your phone to run it"),
                    (.none, "Nothing", NoopSettingsGlyph.nothing.rawValue, Color(hex: 0x98989F), "The strap ignores it")
                ])
                VStack(alignment: .leading, spacing: 8) {
                    NoopSectionLabel("While the alarm is buzzing").padding(.horizontal, 2)
                    dividedCard {
                        HStack(spacing: 13) {
                            NoopSettingsTile(symbol: NoopSettingsGlyph.alarm.rawValue, tint: Color(hex: 0xFF9F0A))
                            Text("Snooze 10 minutes").font(.body).foregroundStyle(.white)
                            Spacer(minLength: 8)
                            NoopA5TintToggle(isOn: behavior.doubleTapSnooze, tint: NoopSettingsColor.on, label: "Snooze 10 minutes") {
                                behavior.doubleTapSnooze.toggle()
                            }
                        }
                        .frame(minHeight: 50)
                    }
                }
                Text("During a Lift Log session a double tap always moves to the next set.")
                    .font(.footnote)
                    .foregroundStyle(NoopSettingsColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 2)
            }
        }
        .sensoryFeedback(.selection, trigger: behavior.doubleTapAction)
    }

    func doubleTapGroup(_ title: String, _ options: [(MacActionKind, String, String, Color, String)]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            NoopSectionLabel(title).padding(.horizontal, 2)
            dividedCard {
                ForEach(Array(options.enumerated()), id: \.element.0) { index, option in
                    if index > 0 { Divider().overlay(NoopHTMLColor.border).padding(.leading, NoopSettingsRow.separatorInset) }
                    Button { behavior.doubleTapAction = option.0 } label: {
                        HStack(spacing: 13) {
                            NoopSettingsTile(symbol: option.2, tint: option.3)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(option.1.noopLocalized).font(.body).foregroundStyle(.white)
                                Text(option.4.noopLocalized).font(.footnote).foregroundStyle(NoopSettingsColor.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 8)
                            if behavior.doubleTapAction == option.0 {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(Color(hex: 0x0A84FF))
                            }
                        }
                        .padding(.vertical, 9)
                        .frame(minHeight: 50)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(NoopHTMLPressStyle())
                    .accessibilityAddTraits(behavior.doubleTapAction == option.0 ? .isSelected : [])
                    if behavior.doubleTapAction == option.0 { doubleTapDetail(option.0) }
                }
            }
        }
    }

    /// The one extra thing a choice needs, directly under it.
    @ViewBuilder func doubleTapDetail(_ action: MacActionKind) -> some View {
        switch action {
        case .logItem:
            Button { sheet = .logItem } label: {
                HStack {
                    Text("What to log").font(.system(size: 15)).foregroundStyle(NoopSettingsColor.secondary)
                    Spacer()
                    Text(LogCatalog.items.first { $0.id == behavior.doubleTapLogItem }?.name ?? "Choose")
                        .font(.system(size: 15)).foregroundStyle(Color(hex: 0x0A84FF))
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(NoopSettingsColor.secondary)
                }
                .padding(.leading, 42)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(NoopHTMLPressStyle())
        case .runShortcut:
            TextField("Shortcut name", text: Bindable(behavior).doubleTapShortcut)
                .font(.system(size: 15))
                .foregroundStyle(.white)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .padding(.leading, 42)
                .frame(minHeight: 44)
        default:
            EmptyView()
        }
    }

    var appIconScreen: some View {
        NoopScreen(topInset: 56, columns: true) {
            // A split window (the iPhone Duo open): the chosen icon on a Home Screen before the fold, kept in view,
            // the choices after it. Elsewhere the chosen icon sits over the choices.
            NoopSplitSwitch {
                NoopSpreadStack(spacing: 20) {
                    appIconBack
                    NoopAppIconHomeScreen(choice: selectedAppIcon)
                    appIconDetail
                } content: {
                    appIconChoices
                    appIconNote
                }
            } single: {
                VStack(alignment: .leading, spacing: 20) {
                    appIconBack
                    VStack(spacing: 12) {
                        NoopAppIconArtwork(choice: selectedAppIcon)
                            .frame(width: 124, height: 124)
                            .clipShape(RoundedRectangle(cornerRadius: 27.7, style: .continuous))
                            .shadow(color: .black.opacity(0.45), radius: 18, y: 8)
                            .id(selectedAppIcon)
                            .transition(.opacity)
                        appIconDetail
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 8)
                    appIconChoices
                    appIconNote
                }
            }
        }
        .onAppear { selectedAppIcon = NoopAppIconChoice.current }
    }

    private var appIconBack: some View {
        act5BackHeader("Look and feel") { navigation.back(or: .settingsLook) }
    }

    private var appIconDetail: some View {
        Text(selectedAppIcon.detail.noopLocalized)
            .font(NoopHTMLFont.sans(NoopType.footnote))
            .foregroundStyle(NoopHTMLColor.copy)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
    }

    private var appIconChoices: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 12) {
            ForEach(NoopAppIconChoice.available(owned: NoopGoalsStore.shared.owned)) { choice in
                let selected = choice == selectedAppIcon
                Button {
                    selectAppIcon(choice)
                } label: {
                    VStack(spacing: 9) {
                        NoopAppIconArtwork(choice: choice)
                            .frame(width: 72, height: 72)
                            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .overlay {
                                if selected {
                                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                                        .strokeBorder(NoopHTMLColor.blue, lineWidth: 2)
                                        .padding(-4)
                                }
                            }
                        Text(choice.rawValue.noopLocalized)
                            .font(NoopHTMLFont.sans(NoopType.caption, weight: selected ? .semibold : .regular))
                            .foregroundStyle(selected ? NoopHTMLColor.ink : NoopHTMLColor.copy)
                            .lineLimit(1).minimumScaleFactor(0.85)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(NoopHTMLPressStyle())
                .accessibilityLabel("Use the \(choice.rawValue) app icon")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }

    private var appIconNote: some View {
        Text("iOS shows its own alert when the icon changes, and the new one can take a moment to appear.")
            .font(NoopHTMLFont.sans(NoopType.caption))
            .foregroundStyle(NoopQuietInk())
            .lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .center)
            .multilineTextAlignment(.center)
    }

    func selectAppIcon(_ choice: NoopAppIconChoice) {
        guard choice != selectedAppIcon else { return }
        guard UIApplication.shared.supportsAlternateIcons else {
            actionNotice = String(localized: "This iPhone does not allow alternate app icons. The current icon remains selected.")
            return
        }

        UIApplication.shared.setAlternateIconName(choice.alternateIconName) { error in
            DispatchQueue.main.async {
                if error != nil {
                    actionNotice = String(localized: "The icon did not change. Try again.")
                } else {
                    selectedAppIcon = choice
                    AppIconRecord.chose(choice.alternateIconName)
                    preferences["App icon"] = choice.rawValue
                }
            }
        }
    }

    func actionRow(_ title: String, detail: String, symbol: String, tint: Color, titleColor: Color? = nil, tile: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 13) {
                if tile {
                    NoopIconTile(symbol: symbol, tint: tint)
                } else {
                    Image(systemName: symbol).font(.system(size: 17, weight: .medium)).foregroundStyle(tint).frame(width: 21)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title.noopLocalized).font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(titleColor ?? (tint == NoopHTMLColor.blue ? NoopHTMLColor.blueLight : tint))
                    Text(detail.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(Color(hex: 0x7F8A85)).lineSpacing(2)
                }
                Spacer()
            }
            .padding(.vertical, 14)
        }
        .buttonStyle(NoopHTMLPressStyle())
    }

}

/// The chosen app icon on a Home Screen, for the side before the fold on a split window (the iPhone Duo open):
/// a phone's screen as tall as most of the window, the icon in the first place, the other apps as plain tiles.
struct NoopAppIconHomeScreen: View {
    let choice: NoopAppIconChoice

    var body: some View {
        GeometryReader { proxy in
            let height = proxy.size.height
            let width = min(proxy.size.width, height * 0.5)
            screen(width: width, height: height)
                .frame(maxWidth: .infinity)
        }
        .containerRelativeFrame(.vertical) { length, _ in length * 0.66 }
        .accessibilityHidden(true)
    }

    private func screen(width: CGFloat, height: CGFloat) -> some View {
        let margin = width * 0.08
        let icon = width * 0.17
        let gap = (width - 2 * margin - 4 * icon) / 3
        let corner = icon * 0.225
        return VStack(spacing: icon * 0.42) {
            ForEach(0..<4, id: \.self) { row in
                HStack(spacing: gap) {
                    ForEach(0..<4, id: \.self) { column in
                        VStack(spacing: icon * 0.12) {
                            if row == 0, column == 0 {
                                NoopAppIconArtwork(choice: choice)
                                    .frame(width: icon, height: icon)
                                    .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
                                    .id(choice)
                                    .transition(.opacity)
                                Text(verbatim: "Aura")
                                    .font(NoopHTMLFont.sans(NoopType.eyebrow))
                                    .foregroundStyle(NoopHTMLColor.ink)
                                    .lineLimit(1)
                                    .frame(height: icon * 0.2)
                            } else {
                                RoundedRectangle(cornerRadius: corner, style: .continuous)
                                    .fill(Color.white.opacity(0.09))
                                    .frame(width: icon, height: icon)
                                Capsule().fill(Color.white.opacity(0.08))
                                    .frame(width: icon * 0.6, height: icon * 0.07)
                                    .frame(height: icon * 0.2)
                            }
                        }
                    }
                }
            }
            Spacer(minLength: 0)
            HStack(spacing: gap) {
                ForEach(0..<4, id: \.self) { _ in
                    RoundedRectangle(cornerRadius: corner, style: .continuous)
                        .fill(Color.white.opacity(0.09))
                        .frame(width: icon, height: icon)
                }
            }
            .padding(icon * 0.2)
            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: corner * 1.6, style: .continuous))
        }
        .padding(.top, height * 0.1)
        .padding(.bottom, icon * 0.25)
        .frame(width: width, height: height)
        .background(
            LinearGradient(colors: [NoopHTMLColor.blue.opacity(0.32), NoopHTMLColor.canvas], startPoint: .top, endPoint: .bottom),
            in: RoundedRectangle(cornerRadius: width * 0.12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: width * 0.12, style: .continuous).strokeBorder(NoopHTMLColor.border, lineWidth: 0.5))
    }
}
