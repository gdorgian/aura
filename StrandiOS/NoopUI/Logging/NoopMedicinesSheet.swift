#if os(iOS)
import StrandAnalytics
import StrandDesign
import SwiftUI
import UserNotifications

/// The wearer's medicines: today's times to tick off, the list with its times, and the reminders. Apart from the
/// stacks, which are supplements.
struct NoopMedicinesSheet: View {
    var navigation: NoopNavigation
    private let store = NoopMedicinesStore.shared
    @Environment(Repository.self) private var repo
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @State private var editing: NoopMedicineEditor.Target?
    @State private var denied = false

    static let tint = LogItem.Group.medicines.tint

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NoopSpace.l) {
                if store.items.isEmpty {
                    empty
                } else {
                    if denied, store.remind { permission }
                    if store.loaded { today }
                    list
                    reminders
                    Text("Aura keeps the times you set and logs what you tick. It gives no advice about medicines.")
                        .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, NoopSpace.l)
            .padding(.top, NoopSpace.s)
            .padding(.bottom, NoopSpace.xxl)
        }
        .scrollIndicators(.hidden)
        .noopSheetHeader { NoopSheetHeader(title: "Medicines") { dismiss() } }
        .background(NoopCanvasFill())
        .sheet(item: $editing) { NoopMedicineEditor(target: $0).noopSheet() }
        // Again on the way back from iOS Settings.
        .task(id: scenePhase == .active) {
            guard scenePhase == .active else { return }
            denied = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .denied
            await store.plan(repo: repo)
        }
    }

    private var empty: some View {
        VStack(spacing: NoopSpace.s) {
            Image(systemName: "cross.vial.fill")
                .font(.system(size: 30, weight: .medium))
                .foregroundStyle(Self.tint)
                .padding(.top, NoopSpace.xl)
                .accessibilityHidden(true)
            Text("Your medicines, at your times")
                .font(NoopHTMLFont.outfit(NoopType.title3))
                .foregroundStyle(NoopHTMLColor.ink)
                .multilineTextAlignment(.center)
            Text("Aura reminds you at the times you set and buzzes your wrist. Tick one off, and it lands on your Timeline.")
                .font(NoopHTMLFont.sans(NoopType.footnote))
                .foregroundStyle(NoopHTMLColor.copy)
                .multilineTextAlignment(.center)
            NoopActionButton(title: "Add a medicine") { editing = .new }
                .padding(.top, NoopSpace.s)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: Today

    private var today: some View {
        let doses = store.shown()
        return VStack(alignment: .leading, spacing: NoopSpace.xs) {
            NoopSectionLabel("Today")
            if doses.isEmpty {
                Text("Nothing planned for today")
                    .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                    .frame(minHeight: 44)
            } else {
                NoopDiscCard {
                    ForEach(Array(doses.enumerated()), id: \.element) { i, dose in
                        if i > 0 { Divider().overlay(NoopHTMLColor.border) }
                        row(dose)
                    }
                }
            }
        }
    }

    private func row(_ dose: MedicineDoses.Dose) -> some View {
        let taken = store.isTaken(dose)
        return Button {
            NoopHaptics.play(taken ? .cancel : .add)
            Task {
                if taken { await store.untake(dose, repo: repo, navigation: navigation) }
                else { await store.take([dose], repo: repo, navigation: navigation) }
            }
        } label: {
            HStack(spacing: NoopSpace.s) {
                Image(systemName: taken ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(taken ? AnyShapeStyle(Self.tint) : AnyShapeStyle(NoopQuietInk()))
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: store.item(dose)?.name ?? "")
                        .font(NoopHTMLFont.sans(NoopType.subhead, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
                    Text(verbatim: Self.clock(dose.at))
                        .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, NoopSpace.s)
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(taken ? .isSelected : [])
    }

    // MARK: The list

    private var list: some View {
        VStack(alignment: .leading, spacing: NoopSpace.xs) {
            NoopSectionLabel("Your medicines")
            NoopDiscCard {
                ForEach(Array(store.items.enumerated()), id: \.element.id) { i, item in
                    if i > 0 { Divider().overlay(NoopHTMLColor.border) }
                    Button { editing = .edit(item) } label: {
                        HStack(spacing: NoopSpace.s) {
                            Image(systemName: item.symbol).font(.system(size: 15, weight: .medium))
                                .foregroundStyle(Self.tint).frame(width: 22)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: item.name)
                                    .font(NoopHTMLFont.sans(NoopType.subhead, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
                                Text(verbatim: Self.when(item))
                                    .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                            }
                            .multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                            NoopChevron()
                        }
                        .padding(.vertical, NoopSpace.s)
                        .frame(minHeight: 48)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(NoopHTMLPressStyle())
                }
            }
            NoopActionButton(title: "Add a medicine", systemImage: "plus", variant: .secondary) { editing = .new }
                .padding(.top, NoopSpace.xs)
        }
    }

    /// "Every day, 08:00 and 20:00", or the days by name.
    static func when(_ item: NoopMedicinesStore.Item) -> String {
        let names = Calendar.current.shortWeekdaySymbols
        let days = item.weekdays.isEmpty ? String(localized: "Every day")
            : NoopMedicineEditor.week.filter(item.weekdays.contains).map { names[$0 - 1] }.formatted(.list(type: .and, width: .narrow))
        return days + " · " + item.times.sorted().map { clock(date($0)) }.formatted(.list(type: .and, width: .narrow))
    }

    static func date(_ minute: Int) -> Date {
        Calendar.current.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: Date()) ?? Date()
    }
    static func clock(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }

    // MARK: Reminders

    private var reminders: some View {
        NoopDiscCard {
            NoopToggleRow(title: "Remind me at each time", isOn: Binding(get: { store.remind }, set: { store.setRemind($0, repo: repo) }))
                .padding(.vertical, NoopSpace.s)
            if store.remind {
                Divider().overlay(NoopHTMLColor.border)
                NoopToggleRow(title: "Buzz your wrist too", subtitle: "Once at each time, while your device is connected.",
                              isOn: Binding(get: { store.buzz }, set: { store.setBuzz($0, repo: repo) }))
                    .padding(.vertical, NoopSpace.s)
                Divider().overlay(NoopHTMLColor.border)
                NoopToggleRow(title: "Show names on the Lock Screen",
                              subtitle: "Off, a reminder says only that it is time. On, anyone who sees your Lock Screen, CarPlay or a paired watch can read the names.",
                              isOn: Binding(get: { store.showsNames }, set: { store.setShowsNames($0, repo: repo) }))
                    .padding(.vertical, NoopSpace.s)
            }
        }
    }

    private var permission: some View {
        NoopDiscCard {
            VStack(alignment: .leading, spacing: NoopSpace.s) {
                Text("Turned off in iOS Settings")
                    .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                    .accessibilityAddTraits(.isHeader)
                Text("Aura may not send notifications on this iPhone, so none of these arrive.")
                    .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                    .fixedSize(horizontal: false, vertical: true)
                NoopActionButton(title: "Open iOS Settings", variant: .secondary) { NoopSoberNoticesSheet.openSettings(openURL) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, NoopSpace.cardPadding)
        }
    }
}

/// Pick or type a medicine, then its times and days.
struct NoopMedicineEditor: View {
    enum Target: Identifiable {
        case new, edit(NoopMedicinesStore.Item)
        var id: String { if case .edit(let item) = self { item.id } else { "new" } }
    }

    let target: Target
    private let store = NoopMedicinesStore.shared
    @Environment(Repository.self) private var repo
    @Environment(\.dismiss) private var dismiss
    @State private var item: NoopMedicinesStore.Item?
    @State private var query = ""
    @FocusState private var typing: Bool

    init(target: Target) {
        self.target = target
        if case .edit(let item) = target { _item = State(initialValue: item) }
    }

    private var isNew: Bool { if case .new = target { true } else { false } }

    /// The weekdays in the calendar's own order.
    static var week: [Int] { (0..<7).map { (Calendar.current.firstWeekday - 1 + $0) % 7 + 1 } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NoopSpace.l) {
                if let item { form(item) } else { picker }
            }
            .padding(.horizontal, NoopSpace.l)
            .padding(.top, NoopSpace.s)
            .padding(.bottom, NoopSpace.xxl)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .noopSheetHeader { NoopSheetHeader(title: isNew ? "Add a medicine" : "Medicine") { dismiss() } }
        .background(NoopCanvasFill())
    }

    // MARK: Which

    private var typed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var choices: [LogItem] {
        let have = Set(store.items.map(\.item)), q = typed.lowercased()
        return LogCatalog.items.filter { item in
            item.group == .medicines && !have.contains(item.id)
                && (q.isEmpty || item.name.lowercased().contains(q) || item.name.noopLocalized.lowercased().contains(q)
                    || item.aliases.contains { $0.contains(q) })
        }
    }

    @ViewBuilder private var picker: some View {
        TextField("Name of the medicine", text: $query)
            .autocorrectionDisabled()
            .submitLabel(.done)
            .focused($typing)
            .onSubmit { useTyped() }
            .font(NoopHTMLFont.sans(NoopType.footnote))
            .foregroundStyle(NoopHTMLColor.ink)
            .padding(.horizontal, NoopSpace.m)
            .frame(minHeight: 44)
            .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
        if !typed.isEmpty {
            NoopActionButton(title: String(localized: "Use “\(typed)”"), variant: .secondary) { useTyped() }
        }
        if !choices.isEmpty {
            NoopDiscCard {
                ForEach(Array(choices.enumerated()), id: \.element.id) { i, choice in
                    if i > 0 { Divider().overlay(NoopHTMLColor.border) }
                    Button { pick(choice.id) } label: {
                        HStack(spacing: NoopSpace.s) {
                            Image(systemName: choice.symbol).font(.system(size: 15, weight: .medium))
                                .foregroundStyle(NoopMedicinesSheet.tint).frame(width: 22)
                                .accessibilityHidden(true)
                            Text(choice.name.noopLocalized).font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.ink)
                            Spacer(minLength: 0)
                            NoopChevron()
                        }
                        .frame(minHeight: 48)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(NoopHTMLPressStyle())
                }
            }
        }
    }

    /// The typed name, as the catalog's own item when it is one, or the one already on the list.
    private func useTyped() {
        guard !typed.isEmpty else { return }
        let same = { (name: String) in name.compare(typed, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
        if let known = store.items.first(where: { same($0.name) }) {
            typing = false
            item = known
        } else {
            let match = LogCatalog.items.first { $0.group == .medicines && (same($0.name) || same($0.name.noopLocalized)) }
            pick(match?.id ?? "q:" + typed)
        }
    }

    private func pick(_ id: String) {
        typing = false
        item = .init(item: id, times: [8 * 60])
    }

    // MARK: When

    @ViewBuilder private func form(_ now: NoopMedicinesStore.Item) -> some View {
        Text(verbatim: now.name).font(NoopHTMLFont.outfit(NoopType.title3)).foregroundStyle(NoopHTMLColor.ink)
            .fixedSize(horizontal: false, vertical: true)
        VStack(alignment: .leading, spacing: NoopSpace.xs) {
            NoopSectionLabel("When")
            NoopDiscCard {
                ForEach(now.times.indices, id: \.self) { i in
                    if i > 0 { Divider().overlay(NoopHTMLColor.border) }
                    time(now, i)
                }
            }
            if now.times.count < 8 {
                NoopActionButton(title: "Add a time", systemImage: "plus", variant: .secondary) {
                    // Half a day after the last one, or the next free hour.
                    var next = ((now.times.last ?? 0) + 12 * 60) % (24 * 60)
                    while now.times.contains(next) { next = (next + 60) % (24 * 60) }
                    item?.times.append(next)
                    NoopHaptics.play(.add)
                }
            }
        }
        VStack(alignment: .leading, spacing: NoopSpace.xs) {
            NoopSectionLabel("Days")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: NoopSpace.xs)], alignment: .leading, spacing: NoopSpace.xs) {
                NoopChip(title: "Every day", isOn: now.weekdays.isEmpty) { item?.weekdays = [] }
                ForEach(Self.week, id: \.self) { day in
                    NoopChip(title: Calendar.current.shortWeekdaySymbols[day - 1], isOn: now.weekdays.contains(day)) { toggle(day) }
                }
            }
        }
        NoopActionButton(title: isNew ? "Add" : "Save") { save(now) }
        if !isNew {
            NoopActionButton(title: "Remove from the list", variant: .destructive) {
                store.remove(now.id, repo: repo)
                NoopHaptics.play(.remove)
                dismiss()
            }
            Text("What you logged stays on your Timeline.")
                .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
        }
    }

    private func time(_ now: NoopMedicinesStore.Item, _ i: Int) -> some View {
        let minute = now.times[i]
        return HStack(spacing: NoopSpace.s) {
            DatePicker("When", selection: Binding(
                get: { NoopMedicinesSheet.date(minute) },
                set: { d in
                    let c = Calendar.current.dateComponents([.hour, .minute], from: d)
                    guard item?.times.indices.contains(i) == true else { return }
                    item?.times[i] = (c.hour ?? 0) * 60 + (c.minute ?? 0)
                }), displayedComponents: .hourAndMinute)
                .labelsHidden()
                .tint(NoopMedicinesSheet.tint)
            Spacer(minLength: 0)
            if now.times.count > 1 {
                NoopIconButton(systemImage: "minus", size: .small, label: "Remove this time") {
                    guard item?.times.indices.contains(i) == true else { return }
                    item?.times.remove(at: i)
                    NoopHaptics.play(.remove)
                }
            }
        }
        .frame(minHeight: 52)
    }

    private func toggle(_ day: Int) {
        guard var days = item?.weekdays else { return }
        if days.remove(day) == nil { days.insert(day) }
        item?.weekdays = days.count == 7 ? [] : days
    }

    private func save(_ now: NoopMedicinesStore.Item) {
        var now = now
        now.times = Array(Set(now.times)).sorted()
        if isNew { now.since = Date() }
        store.set(now, repo: repo)
        NoopHaptics.play(.save)
        if store.remind { Task { _ = await AuraNotices.askPermission() } }
        dismiss()
    }
}

/// A medicine whose time has come, on Today until it is ticked or put away.
struct NoopMedicineTodayCard: View {
    let doses: [MedicineDoses.Dose]
    let onTake: () -> Void
    let onOpen: () -> Void

    var body: some View {
        let store = NoopMedicinesStore.shared
        let names = doses.compactMap { store.item($0)?.name }.formatted(.list(type: .and))
        let at = doses.last.map { NoopMedicinesSheet.clock($0.at) } ?? ""
        NoopNoticeCard(tint: NoopMedicinesSheet.tint, title: names,
                       message: String(localized: "Planned for \(at). One tap puts it on your Timeline."),
                       decline: "Not now", accept: "I took it",
                       onDecline: { NoopHaptics.play(.cancel) }, onAccept: onTake, onOpen: onOpen,
                       card: .supplements(Array(repeating: NoopMedicinesSheet.tint, count: min(3, doses.count)), powder: false)) {
            Image(systemName: "cross.vial.fill")
        }
    }
}
#endif
