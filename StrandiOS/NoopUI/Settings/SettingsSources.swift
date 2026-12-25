import SwiftUI
import StrandDesign
import UniformTypeIdentifiers

// MARK: Sources

extension NoopAct5Screens {
    /// Devices › Sources (on Devices since 12 Dec 2026): which device each measure comes
    /// from. Your devices in order, then each measure with the device that supplied it and its own order.
    var sourcesScreen: some View {
        NoopScreen(topInset: 56, columns: true) {
            NoopSpreadStack(spacing: 18) {
                act5BackHeader("Devices") { navigation.back(or: .settingsDevices) }
                // A split window (the iPhone Duo open): Settings' pages before the fold, this page after it.
                settingsSidebar()
            } content: {
                NoopSourcesPanel(repo: model.repo)
            }
        }
    }
}

/// The Sources page. Each device keeps one colour everywhere on it, so a measure shows at a glance which device
/// feeds it. A change is saved at once and the days are read again.
struct NoopSourcesPanel: View {
    let repo: Repository
    @AppStorage(StepsSource.key) private var stepsRaw = StepsSource.automatic.rawValue
    @AppStorage(SourceOrder.dayFiguresKey) private var dayRaw = SourceOrder.DayFigures.wornLongest.rawValue
    /// The devices shown: the strap when there is one, and every wearable that holds days. Apple Health is added
    /// last.
    @State private var present: [String] = [SourceOrder.strap]
    @State private var global = SourceOrder.global
    @State private var overrides: [SourceOrder.Measure: [String]] = NoopSourcesPanel.storedOverrides()
    @State private var latest: [SourceOrder.Measure: String] = [:]
    @State private var open: Tile?
    @State private var strapName = String(localized: "Strap")
    /// False until the devices and the newest readings are read, so the page never claims "no readings" early.
    @State private var loaded = false
    /// The device being dragged, read by the row it is dropped on.
    @State private var dragging: String?

    /// The tiles of "Each measure": the three ordered measures and your day (steps, calories and Effort).
    enum Tile: Hashable { case measure(SourceOrder.Measure), steps }

    /// The tiles in their two rows. A tile's settings open under its own row.
    private static let tileRows: [[Tile]] = [[.measure(.nights), .measure(.spo2)], [.measure(.breathing), .steps]]

    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.sectionGap) {
            VStack(alignment: .leading, spacing: NoopSpace.xs) {
                NoopSectionLabel("Your devices")
                caption("Aura takes each measure from the highest device here that recorded it. Hold a device and drag it to move it.")
                ladder(global) { setGlobal($0) }
                    .redacted(reason: loaded ? [] : .placeholder)
                    .allowsHitTesting(loaded)
                if loaded, present.count < 2 {
                    caption("Add a Fitbit or another wearable and you can choose between devices.", quiet: true)
                }
            }
            VStack(alignment: .leading, spacing: NoopSpace.xs) {
                NoopSectionLabel("Each measure")
                caption("Each tile names the device of its newest reading. Tap one to choose where it comes from.")
                VStack(spacing: NoopSpace.cardGap) {
                    ForEach(Self.tileRows.indices, id: \.self) { r in
                        let row = Self.tileRows[r]
                        HStack(spacing: NoopSpace.cardGap) {
                            ForEach(row, id: \.self) { tile($0) }
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        if let open, row.contains(open) {
                            editor(open)
                                .id(NoopPageLayout.anchor(Self.editorAnchor(row: r)))
                                .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .top)))
                        }
                    }
                }
            }
            caption("Weight always takes your newest weigh-in, and a workout recorded by two devices is kept once.", quiet: true)
        }
        .noopAnimation(NoopMotion.reveal, value: open)
        .noopAnimation(NoopMotion.reveal, value: global)
        .noopAnimation(NoopMotion.reveal, value: overrides)
        .noopAnimation(NoopMotion.reveal, value: present)
        .sensoryFeedback(.selection, trigger: global)
        .sensoryFeedback(.selection, trigger: overrides)
        .sensoryFeedback(.selection, trigger: stepsRaw)
        .sensoryFeedback(.selection, trigger: dayRaw)
        .onChange(of: open) { _, tile in
            // The opened settings can land under the tab bar: the page brings them into view.
            guard let tile, let r = Self.tileRows.firstIndex(where: { $0.contains(tile) }) else { return }
            NotificationCenter.default.post(name: NoopPageLayout.showSection, object: Self.editorAnchor(row: r))
        }
        .task { await load() }
    }

    private static func editorAnchor(row: Int) -> String { "sources-editor-\(row)" }

    /// A line of explanation under a section label, or a quieter note.
    private func caption(_ text: LocalizedStringKey, quiet: Bool = false) -> some View {
        Text(text)
            .font(NoopHTMLFont.sans(NoopType.caption))
            .foregroundStyle(quiet ? NoopHTMLColor.faint : NoopHTMLColor.copy)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Devices

    /// The shown devices of `order` as a ranked list. Drop a device on another to take its place; Apple Health is
    /// pinned last.
    private func ladder(_ order: [String], save: @escaping ([String]) -> Void) -> some View {
        let rows = shown(order)
        return VStack(spacing: NoopSpace.xs) {
            ForEach(Array(rows.enumerated()), id: \.element) { index, device in
                let pinned = device == Repository.appleHealthSource
                let tone = SourceTone.device(device)
                let place = role(device, index: index, rows: rows)
                HStack(spacing: NoopSpace.s) {
                    Text("\(index + 1)")
                        .font(NoopHTMLFont.sans(NoopType.caption, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(tone)
                        .frame(width: 30, height: 30)
                        .background(tone.opacity(0.16), in: Circle())
                    VStack(alignment: .leading, spacing: 1) {
                        Text(name(device)).font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                            .foregroundStyle(NoopHTMLColor.ink)
                        Text(place).font(NoopHTMLFont.sans(NoopType.caption))
                            .foregroundStyle(NoopQuietInk())
                    }
                    Spacer(minLength: 0)
                    Image(systemName: pinned ? "pin.fill" : "line.3.horizontal")
                        .font(.system(size: pinned ? 12 : 15, weight: .semibold))
                        .foregroundStyle(pinned ? NoopHTMLColor.faint : NoopHTMLColor.muted)
                }
                .padding(.horizontal, NoopSpace.s)
                .frame(minHeight: 56)
                .background(tone.opacity(pinned ? 0.04 : 0.08),
                            in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous)
                    .stroke(tone.opacity(pinned ? 0.10 : 0.22), lineWidth: 0.75))
                .contentShape(RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
                .modifier(SourceDrag(device: device, pinned: pinned, rows: rows, full: order, dragging: $dragging, save: save))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(name(device)), \(place)")
                .accessibilityAction(named: Text("Move up")) {
                    guard !pinned, index > 0 else { return }
                    save(Self.moving(device, onto: rows[index - 1], in: order))
                }
                .accessibilityAction(named: Text("Move down")) {
                    guard !pinned, index + 1 < rows.count, rows[index + 1] != Repository.appleHealthSource else { return }
                    save(Self.moving(device, onto: rows[index + 1], in: order))
                }
            }
        }
    }

    // MARK: Measures

    private func tile(_ tile: Tile) -> some View {
        let selected = open == tile
        let tone = Self.tone(tile)
        return Button {
            open = selected ? nil : tile
        } label: {
            NoopHTMLCard(radius: NoopRadius.card, padding: NoopSpace.cardPadding, tint: selected ? tone : nil) {
                VStack(alignment: .leading, spacing: NoopSpace.xs) {
                    HStack(alignment: .center, spacing: NoopSpace.xs) {
                        Image(systemName: Self.symbol(tile)).font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(tone)
                            .frame(width: 30, height: 30)
                            .background(tone.opacity(0.16), in: Circle())
                        Spacer(minLength: 0)
                        if case .measure(let m) = tile, overrides[m] != nil {
                            Text("Own order").font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                                .foregroundStyle(tone)
                                .padding(.horizontal, 7).padding(.vertical, 3)
                                .background(tone.opacity(0.14), in: Capsule())
                        }
                        Image(systemName: "chevron.down").font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(selected ? tone : NoopHTMLColor.muted)
                            .rotationEffect(.degrees(selected ? 180 : 0))
                    }
                    Text(Self.title(tile)).font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.ink)
                        .padding(.top, NoopSpace.xxs)
                    source(tile)
                }
                .frame(maxHeight: .infinity, alignment: .topLeading)
            }
            .contentShape(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityHint("Shows where this comes from")
    }

    /// Where a tile's newest reading came from, or for steps the choice.
    @ViewBuilder private func source(_ tile: Tile) -> some View {
        switch tile {
        case .measure(let m):
            let from = latest[m]
            HStack(spacing: 6) {
                Circle().fill(from.map(SourceTone.device) ?? NoopHTMLColor.muted).frame(width: 7, height: 7)
                Text(from.map(name) ?? String(localized: "No readings yet"))
                    .font(NoopHTMLFont.sans(NoopType.caption, weight: .medium))
                    .foregroundStyle(from == nil ? NoopHTMLColor.faint : NoopHTMLColor.inkSoft)
                    .lineLimit(1).minimumScaleFactor(0.85)
            }
            .redacted(reason: loaded ? [] : .placeholder)
        case .steps:
            Text(Self.dayTitle(SourceOrder.DayFigures(rawValue: dayRaw) ?? .wornLongest))
                .font(NoopHTMLFont.sans(NoopType.caption, weight: .medium))
                .foregroundStyle(NoopHTMLColor.inkSoft)
                .lineLimit(1)
        }
    }

    /// A tile's settings, opened in place under its row.
    @ViewBuilder private func editor(_ tile: Tile) -> some View {
        NoopHTMLCard(radius: NoopRadius.card, padding: NoopSpace.cardPadding, tint: Self.tone(tile)) {
            VStack(alignment: .leading, spacing: NoopSpace.s) {
                switch tile {
                case .measure(let measure):
                    let own = overrides[measure]
                    HStack(alignment: .firstTextBaseline) {
                        Text(Self.title(tile)).font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                            .foregroundStyle(NoopHTMLColor.ink)
                        Spacer()
                        Text(own == nil ? "Your order" : "Its own order")
                            .font(NoopHTMLFont.sans(NoopType.caption))
                            .foregroundStyle(own == nil ? NoopHTMLColor.faint : Self.tone(tile))
                    }
                    caption(Self.detail(measure))
                    ladder(own ?? global) { setOverride($0, for: measure) }
                    if own != nil {
                        NoopActionButton(title: "Follow your order", variant: .secondary, size: .medium) {
                            setOverride(nil, for: measure)
                        }
                    } else {
                        caption("Drag a device here to give \(Self.title(tile).lowercased()) its own order.", quiet: true)
                    }
                case .steps:
                    let day = SourceOrder.DayFigures(rawValue: dayRaw) ?? .wornLongest
                    Text("Your day").font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.ink)
                    caption("Where steps, calories and Effort come from.")
                    HStack(spacing: NoopSpace.xs) {
                        ForEach(SourceOrder.DayFigures.allCases, id: \.self) { d in
                            NoopChip(title: Self.dayTitle(d), isOn: day == d) {
                                dayRaw = d.rawValue
                                Task { await repo.refresh() }
                            }
                        }
                    }
                    Text(Self.dayDetail(day))
                        .font(NoopHTMLFont.sans(NoopType.caption))
                        .foregroundStyle(NoopHTMLColor.copy)
                        .fixedSize(horizontal: false, vertical: true)
                        .contentTransition(.opacity)
                    let steps = StepsSource(rawValue: stepsRaw) ?? .automatic
                    Text("Steps").font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.ink)
                        .padding(.top, NoopSpace.xs)
                    HStack(spacing: NoopSpace.xs) {
                        ForEach(StepsSource.allCases, id: \.self) { s in
                            NoopChip(title: s.title, isOn: steps == s) {
                                stepsRaw = s.rawValue
                                Task { await repo.refresh() }
                            }
                        }
                    }
                    Text(steps.detail(other: otherWearable).noopLocalized)
                        .font(NoopHTMLFont.sans(NoopType.caption))
                        .foregroundStyle(NoopHTMLColor.copy)
                        .fixedSize(horizontal: false, vertical: true)
                        .contentTransition(.opacity)
                }
            }
        }
    }

    // MARK: Order

    private func shown(_ order: [String]) -> [String] {
        SourceOrder.normalized(order).filter { present.contains($0) || $0 == Repository.appleHealthSource }
    }

    /// `order` with `device` dropped on `target`: it takes the target's place, moving up before it or down after it.
    static func moving(_ device: String, onto target: String, in order: [String]) -> [String] {
        var out = SourceOrder.normalized(order)
        guard device != target, let from = out.firstIndex(of: device), let to = out.firstIndex(of: target) else { return out }
        out.remove(at: from)
        let at = out.firstIndex(of: target) ?? out.count
        out.insert(device, at: from < to ? at + 1 : at)
        return SourceOrder.normalized(out)
    }

    private func setGlobal(_ order: [String]) {
        SourceOrder.setGlobal(order)
        global = SourceOrder.global
        Task { await refresh() }
    }

    private func setOverride(_ order: [String]?, for measure: SourceOrder.Measure) {
        SourceOrder.setOverride(order, for: measure)
        overrides = Self.storedOverrides()
        Task { await refresh() }
    }

    private func refresh() async {
        await repo.refresh()
        latest = await repo.latestMeasureSources()
    }

    private static func storedOverrides() -> [SourceOrder.Measure: [String]] {
        Dictionary(uniqueKeysWithValues: SourceOrder.Measure.allCases.compactMap { m in SourceOrder.override(for: m).map { (m, $0) } })
    }

    private func load() async {
        strapName = await repo.activeDeviceBrand() ?? String(localized: "Strap")
        present = await repo.devicesWithData()
        latest = await repo.latestMeasureSources()
        loaded = true
    }

    // MARK: Words

    private func name(_ device: String) -> String {
        switch device {
        case SourceOrder.strap: return strapName
        case Repository.appleHealthSource: return "Apple Health"
        case SourceOrder.fitbit: return Repository.fitbitHealthName
        case "oura-import": return String(localized: "Oura export")
        case "oura-api": return String(localized: "Oura account")
        case "garmin-import": return String(localized: "Garmin export")
        case "health-connect": return "Health Connect"
        case "samsung-import": return String(localized: "Samsung export")
        case "withings-import": return String(localized: "Withings export")
        case "zepp-import": return String(localized: "Zepp export")
        case Repository.xiaomiBandSource: return "Mi Band"
        default: return device
        }
    }

    /// The other wearable whose count fills a day the strap missed, by name, or nil without one (Steps' texts).
    private var otherWearable: String? {
        let others = present.filter { $0 != SourceOrder.strap }
        guard present.contains(SourceOrder.strap), let first = others.first else { return nil }
        return others.count == 1 ? name(first) : String(localized: "your other devices")
    }

    /// What a device's place means, in a few words.
    private func role(_ device: String, index: Int, rows: [String]) -> String {
        if device == Repository.appleHealthSource { return String(localized: "Always last, open to any app") }
        if index == 0 { return String(localized: "First choice") }
        if index == 1 { return String(localized: "When \(name(rows[0])) misses a reading") }
        return String(localized: "When the ones above miss")
    }

    private static func title(_ tile: Tile) -> String {
        switch tile {
        case .measure(.nights): return String(localized: "Nights")
        case .measure(.spo2): return String(localized: "Blood oxygen")
        case .measure(.breathing): return String(localized: "Breathing")
        case .steps: return String(localized: "Your day")
        }
    }

    private static func dayTitle(_ d: SourceOrder.DayFigures) -> String {
        switch d {
        case .wornLongest: return String(localized: "Worn longest")
        case .order: return String(localized: "Your order")
        }
    }

    private static func dayDetail(_ d: SourceOrder.DayFigures) -> String {
        switch d {
        case .wornLongest:
            return String(localized: "From the device you wore longest that day. If you wore two about as long, your order decides.")
        case .order:
            return String(localized: "From the highest device in your order that recorded the day.")
        }
    }

    private static func symbol(_ tile: Tile) -> String {
        switch tile {
        case .measure(.nights): return "moon.zzz.fill"
        case .measure(.spo2): return "drop.fill"
        case .measure(.breathing): return "lungs.fill"
        case .steps: return "figure.walk"
        }
    }

    private static func tone(_ tile: Tile) -> Color {
        switch tile {
        case .measure(.nights): return NoopHTMLColor.night
        case .measure(.spo2): return NoopHTMLColor.red
        case .measure(.breathing): return NoopHTMLColor.aqua
        case .steps: return NoopHTMLColor.warm
        }
    }

    private static func detail(_ measure: SourceOrder.Measure) -> LocalizedStringKey {
        switch measure {
        case .nights: return "Sleep, HRV, resting heart rate, skin temperature, and the Charge and Rest scored from them. A night always comes whole from one device."
        case .spo2: return "Overnight SpO₂. A device that doesn't measure it passes to the next."
        case .breathing: return "Breaths per minute overnight."
        }
    }
}

/// One colour per device, the same everywhere on the Sources page.
enum SourceTone {
    static func device(_ device: String) -> Color {
        switch device {
        case SourceOrder.strap: return NoopHTMLColor.green
        case SourceOrder.fitbit: return NoopHTMLColor.blue
        case Repository.appleHealthSource: return NoopHTMLColor.blush
        case "oura-import", "oura-api": return NoopHTMLColor.gold
        case "garmin-import": return NoopHTMLColor.aqua
        case Repository.xiaomiBandSource: return NoopHTMLColor.amber
        default: return NoopHTMLColor.faint
        }
    }
}

/// Hold a device row and drop it on another to take its place. A move, not a copy: no "+" badge, and the row
/// under the finger lights up.
private struct SourceDrag: ViewModifier {
    let device: String
    let pinned: Bool
    let rows: [String]
    let full: [String]
    @Binding var dragging: String?
    let save: ([String]) -> Void
    @State private var targeted = false

    func body(content: Content) -> some View {
        let lit = content.overlay(RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous)
            .stroke(NoopHTMLColor.ink.opacity(targeted ? 0.55 : 0), lineWidth: 1.5))
        let drop = SourceDrop(device: device, pinned: pinned, rows: rows, full: full,
                              dragging: $dragging, targeted: $targeted, save: save)
        if pinned {
            lit.onDrop(of: [UTType.text], delegate: drop)
        } else {
            lit.onDrag {
                dragging = device
                return NSItemProvider(object: device as NSString)
            }
            .onDrop(of: [UTType.text], delegate: drop)
        }
    }
}

private struct SourceDrop: DropDelegate {
    let device: String
    let pinned: Bool
    let rows: [String]
    let full: [String]
    @Binding var dragging: String?
    @Binding var targeted: Bool
    let save: ([String]) -> Void

    func validateDrop(info: DropInfo) -> Bool {
        guard let dragging else { return false }
        return rows.contains(dragging) && dragging != device
    }

    func dropEntered(info: DropInfo) { targeted = true }
    func dropExited(info: DropInfo) { targeted = false }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }

    func performDrop(info: DropInfo) -> Bool {
        targeted = false
        guard let dragged = dragging, rows.contains(dragged), dragged != device else { return false }
        dragging = nil
        if pinned {
            // Dropped on Apple Health: the last place before it.
            var out = SourceOrder.normalized(full).filter { $0 != dragged && $0 != Repository.appleHealthSource }
            out.append(dragged)
            save(out)
        } else {
            save(NoopSourcesPanel.moving(dragged, onto: device, in: full))
        }
        return true
    }
}
