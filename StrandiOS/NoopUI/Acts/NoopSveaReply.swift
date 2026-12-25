import Charts
import StrandDesign
import SwiftUI

/// One of Svea's replies, formatted: what `CoachReplyMarkdown` found, in the chat card's own type.
struct NoopSveaReplyText: View {
    let text: String
    let size: CGFloat
    let ratio: CGFloat
    let color: Color
    /// The system Body style (SF Pro, 17 on 22 pt, follows Text Size), as iMessage's bubbles.
    let systemBody: Bool

    init(text: String, size: CGFloat, ratio: CGFloat, color: Color) {
        self.init(text: text, size: size, ratio: ratio, color: color, systemBody: false)
    }

    init(text: String, size: CGFloat, ratio: CGFloat, color: Color, systemBody: Bool) {
        self.text = text
        self.size = size
        self.ratio = ratio
        self.color = color
        self.systemBody = systemBody
    }

    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.xs) {
            ForEach(Array(CoachReplyMarkdown.blocks(text).enumerated()), id: \.offset) { _, block in
                view(for: block)
            }
        }
    }

    @ViewBuilder
    private func view(for block: CoachReplyMarkdown.Block) -> some View {
        switch block {
        case .paragraph(let paragraph):
            line(paragraph)
        case .heading(let heading):
            lineBox(Text(styled(heading, base: .semibold)))
                .padding(.top, NoopSpace.xxs)
                .accessibilityAddTraits(.isHeader)
        case .bullet(let item):
            listRow("•", item)
        case .numbered(let number, let item):
            listRow("\(number).", item)
        case .table(let rows):
            Grid(alignment: .leading, horizontalSpacing: NoopSpace.s, verticalSpacing: NoopSpace.xs) {
                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                    GridRow {
                        ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                            Text(styled(cell, base: index == 0 ? .semibold : .regular))
                        }
                    }
                }
            }
        }
    }

    private func line(_ text: String) -> some View {
        lineBox(Text(styled(text, base: .regular)))
    }

    /// The system style keeps its own leading; Instrument Sans gets the card's line box.
    @ViewBuilder
    private func lineBox(_ text: Text) -> some View {
        if systemBody {
            text.fixedSize(horizontal: false, vertical: true)
        } else {
            text.noopSveaLineBox(fontSize: size, ratio: ratio)
        }
    }

    private func font(_ weight: Font.Weight) -> Font {
        systemBody ? .body.weight(weight) : NoopHTMLFont.sans(size, weight: weight)
    }

    private func listRow(_ marker: String, _ item: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: NoopSpace.xs) {
            Text(marker.noopLocalized).font(font(.regular)).foregroundStyle(NoopQuietInk())
            line(item)
        }
    }

    /// Bold is what the eye comes for in a reply, the key figures, so it also takes the brighter ink.
    private func styled(_ text: String, base: Font.Weight) -> AttributedString {
        var out = CoachReplyMarkdown.inline(text)
        out.font = font(base)
        out.foregroundColor = base == .regular ? color : NoopHTMLColor.ink
        for run in out.runs {
            guard let intent = run.inlinePresentationIntent else {
                if run.link != nil { out[run.range].foregroundColor = NoopHTMLColor.night }
                continue
            }
            if intent.contains(.stronglyEmphasized) {
                out[run.range].font = font(.semibold)
                out[run.range].foregroundColor = NoopHTMLColor.ink
            }
            if intent.contains(.emphasized) {
                out[run.range].font = font(base).italic()
            }
            if intent.contains(.code) {
                out[run.range].font = systemBody ? .system(.body, design: .monospaced) : .system(size: size - 1, design: .monospaced)
            }
        }
        return out
    }
}

/// Every chat with Svea, newest first. Picking one continues it; a new day's chat is opened for you
/// (`AICoachEngine.openTodaysChatIfNewDay`).
/// Svea's chats, slid in from the left over the shell: search, new chat, Memory,
/// then the chats. A tap on the dimmed page or a swipe to the left closes it.
struct NoopSveaChatsSidebar: View {
    var navigation: NoopNavigation
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.noopWindow) private var window
    @Environment(\.noopSveaInSheet) private var inSheet
    @State private var drag: CGFloat = 0

    private var width: CGFloat { min(340, window.width * 0.84) }

    /// On a split window (the iPhone Duo open) the chats stand before the fold beside the open chat, as a mail
    /// list beside its message: always there, never dimming the chat. The width they get; nil elsewhere.
    static func dockedWidth(_ window: NoopWindowMetrics, inSheet: Bool) -> CGFloat? {
        inSheet ? nil : window.sheetWidth(.leading).map { $0 - window.leading }
    }

    var body: some View {
        if navigation.route == .coach, let docked = Self.dockedWidth(window, inSheet: inSheet) {
            NoopSveaChatsPanel(navigation: navigation, close: {
                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            })
            .frame(width: docked)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        } else {
            slideIn
        }
    }

    @ViewBuilder private var slideIn: some View {
        let open = navigation.sveaChatsOpen
        let shift = open ? min(0, drag) : -width - 24
        ZStack(alignment: .leading) {
            Color.black.opacity(open ? 0.5 * (1 + shift / width) : 0)
                .ignoresSafeArea()
                .allowsHitTesting(open)
                .onTapGesture { close() }
                // The dimmed side swipes it shut too.
                .gesture(closeDrag)
            if open {
                NoopSveaChatsPanel(navigation: navigation, close: close)
                    .frame(width: width)
                    .frame(maxHeight: .infinity)
                    .background(Color(hex: 0x0C100E).ignoresSafeArea())
                    .overlay(alignment: .trailing) { Rectangle().fill(Color.white.opacity(0.08)).frame(width: 0.5).ignoresSafeArea() }
                    .offset(x: shift)
                    .transition(reduceMotion ? .opacity : .move(edge: .leading))
                    // Swiped shut from its right edge only: a swipe on a chat row is the row's own (Delete,
                    // Archive, Pin). Over the whole panel it moved the panel instead.
                    .overlay(alignment: .trailing) {
                        Color.clear
                            .frame(width: 24)
                            .contentShape(Rectangle())
                            .gesture(closeDrag)
                            .offset(x: 12)
                    }
            }
        }
        .animation(reduceMotion ? NoopMotion.fadeShort : .spring(duration: 0.35, bounce: 0), value: open)
        .onChange(of: navigation.route) { _, _ in if open { navigation.sveaChatsOpen = false } }
    }

    private var closeDrag: some Gesture {
        DragGesture(minimumDistance: 16)
            .onChanged { value in
                guard abs(value.translation.width) > abs(value.translation.height) else { return }
                drag = value.translation.width
            }
            .onEnded { value in
                if value.translation.width < -width / 3 || value.predictedEndTranslation.width < -width / 2 { close() }
                withAnimation(NoopMotion.reveal) { drag = 0 }
            }
    }

    /// "10 min ago" today, the date before that.
    static func when(_ date: Date, now: Date = Date()) -> String {
        Calendar.current.isDate(date, inSameDayAs: now)
            ? date.formatted(.relative(presentation: .named, unitsStyle: .abbreviated))
            : date.formatted(.dateTime.month(.abbreviated).day())
    }

    private func close() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        navigation.sveaChatsOpen = false
        drag = 0
    }
}

private struct NoopSveaChatsPanel: View {
    @Environment(\.noopSveaInSheet) private var inSheet
    @Environment(\.dismiss) private var dismiss
    var navigation: NoopNavigation
    let close: () -> Void
    @Environment(AICoachEngine.self) private var coach
    @State private var search = ""
    @State private var renaming: CoachConversation?
    @State private var renameText = ""
    @State private var deleting: CoachConversation?
    /// Chats that moved out of the main file, read only when asked for: on a search, or "Older chats".
    @State private var older: [CoachConversation]?

    /// A blank chat is only somewhere to type; it has nothing to go back to.
    private var matching: [CoachConversation] {
        coach.conversations.filter { !$0.messages.isEmpty && $0.matches(search: search) }
    }

    /// Older chats not already in memory this run (a chat moves out while the app still holds it).
    private var olderMatching: [CoachConversation] {
        let live = Set(coach.conversations.map(\.id))
        return (older ?? []).filter { !live.contains($0.id) && !$0.messages.isEmpty && $0.matches(search: search) }
    }

    private var sections: [(title: String, chats: [CoachConversation])] {
        let live = matching.filter { !$0.archived && !$0.pinned }
        let calendar = Calendar.current
        let today = live.filter { calendar.isDateInToday($0.updatedAt) }
        let yesterday = live.filter { calendar.isDateInYesterday($0.updatedAt) }
        let earlier = live.filter { !calendar.isDateInToday($0.updatedAt) && !calendar.isDateInYesterday($0.updatedAt) }
        return [("Pinned", matching.filter { $0.pinned && !$0.archived }), ("Today", today), ("Yesterday", yesterday),
                ("Earlier", earlier), ("Archived", matching.filter(\.archived)), ("Older chats", olderMatching)]
            .filter { !$0.1.isEmpty }
            .map { (title: $0.0, chats: $0.1) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            HStack(spacing: NoopSpace.xs) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(NoopQuietInk())
                TextField("", text: $search, prompt: Text("Search chats").foregroundColor(NoopHTMLColor.faint))
                    .font(NoopHTMLFont.sans(NoopType.footnote))
                    .foregroundStyle(NoopHTMLColor.ink)
                    .submitLabel(.search)
            }
            .padding(.horizontal, NoopSpace.s)
            .frame(height: 44)
            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
            VStack(spacing: 0) {
                place("New chat", "square.and.pencil", disabled: coach.sending) { coach.newConversation() }
                place("New ghost chat", "eye.slash", disabled: coach.sending) { coach.newUnsavedConversation() }
                place("Memory", "brain.head.profile") {
                    if inSheet { dismiss(); navigation.pushAfterSveaSheet(.memory) } else { navigation.push(.memory) }
                }
            }
            .padding(.bottom, NoopSpace.xs)
            if sections.isEmpty && !canShowOlder {
                Text(search.isEmpty ? "Your chats will collect here, one for each day you talk to Svea."
                                    : "No chat mentions \"\(search)\".")
                    .font(NoopHTMLFont.sans(NoopType.footnote))
                    .foregroundStyle(NoopHTMLColor.copy)
                    .padding(.top, NoopSpace.xs)
                Spacer(minLength: 0)
            } else {
                list
            }
        }
        .padding(.horizontal, NoopSpace.m)
        // The shell draws under the status bar, so the panel reads the inset from the window.
        .padding(.top, NoopWindow.statusInset + NoopSpace.xs)
        .onChange(of: search) { _, query in
            if !query.isEmpty, older == nil, CoachConversationStore.hasOlder { older = CoachConversationStore.loadOlder() }
        }
        .alert("Rename chat", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Title", text: $renameText)
            Button("Cancel", role: .cancel) {}
            Button("Save") { if let renaming { coach.renameConversation(renaming.id, to: renameText) } }
        }
        .confirmationDialog("Delete this chat?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                if let deleting {
                    coach.deleteConversation(deleting.id)
                    older?.removeAll { $0.id == deleting.id }
                }
            }
        } message: {
            Text("It cannot be brought back.")
        }
    }

    private var list: some View {
        List {
            ForEach(sections, id: \.title) { section in
                Section {
                    ForEach(section.chats) { row($0, isOlder: section.title == "Older chats") }
                } header: {
                    Text(section.title.noopLocalized)
                        .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                        .foregroundStyle(NoopQuietInk())
                        .textCase(nil)
                        .listRowInsets(EdgeInsets(top: NoopSpace.xs, leading: 0, bottom: NoopSpace.xxs, trailing: 0))
                }
            }
            if canShowOlder { olderButton }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.immediately)
    }

    /// A fixed row at the top of the panel: it does its job and closes the panel.
    private func place(_ title: LocalizedStringKey, _ symbol: String, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button {
            action()
            close()
        } label: {
            HStack(spacing: NoopSpace.s) {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .regular))
                    .frame(width: 22)
                Text(title)
                    .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                Spacer(minLength: 0)
            }
            .foregroundStyle(NoopHTMLColor.ink)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(NoopHTMLPressStyle())
        .disabled(disabled)
        .opacity(disabled ? 0.4 : 1)
    }

    /// Shown at the end of the list until the older chats are read.
    private var canShowOlder: Bool { older == nil && search.isEmpty && CoachConversationStore.hasOlder }

    private var olderButton: some View {
        Button("Older chats") { older = CoachConversationStore.loadOlder() }
            .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
            .foregroundStyle(NoopHTMLColor.inkSoft)
            .frame(maxWidth: .infinity, minHeight: 44)
            .buttonStyle(.plain)
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }

    private func row(_ chat: CoachConversation, isOlder: Bool) -> some View {
        Button {
            if isOlder { coach.openOlder(chat) } else { coach.switchTo(chat.id) }
            close()
        } label: {
            HStack(spacing: NoopSpace.s) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(chat.title.isEmpty ? "New chat" : chat.title)
                        .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.ink)
                    Text(preview(chat))
                        .font(NoopHTMLFont.sans(NoopType.caption))
                        .foregroundStyle(NoopHTMLColor.copy)
                }
                .lineLimit(1)
                .minimumScaleFactor(1)
                Spacer(minLength: 0)
                Text(NoopSveaChatsSidebar.when(chat.updatedAt))
                    .font(NoopHTMLFont.sans(NoopType.caption))
                    .foregroundStyle(NoopQuietInk())
                if chat.id == coach.activeConversationID {
                    Image(systemName: "checkmark")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.inkSoft)
                        .accessibilityLabel("Open now")
                }
            }
            .padding(.vertical, NoopSpace.xxs)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: NoopSpace.xs, leading: 0, bottom: NoopSpace.xs, trailing: 0))
        .listRowSeparatorTint(Color.white.opacity(0.08))
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button("Delete", systemImage: "trash", role: .destructive) { deleting = chat }
            if !isOlder {
                Button(chat.archived ? String(localized: "Unarchive") : String(localized: "Archive"),
                       systemImage: chat.archived ? "tray.and.arrow.up" : "archivebox") {
                    coach.setArchived(chat.id, !chat.archived)
                }
                .tint(NoopHTMLColor.night)
            }
        }
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            if !isOlder {
                Button(chat.pinned ? String(localized: "Unpin") : String(localized: "Pin"),
                       systemImage: chat.pinned ? "pin.slash" : "pin") {
                    coach.setPinned(chat.id, !chat.pinned)
                }
                .tint(NoopHTMLColor.nightLight)
            }
        }
        .contextMenu {
            if isOlder {
                ShareLink(item: chat.markdownExport(coachName: CoachIdentityStore.shared.identity.name)) {
                    Label("Share as text", systemImage: "square.and.arrow.up")
                }
                Button("Delete", systemImage: "trash", role: .destructive) { deleting = chat }
            } else {
                rowMenu(chat)
            }
        }
    }

    @ViewBuilder
    private func rowMenu(_ chat: CoachConversation) -> some View {
        Button("Rename", systemImage: "pencil") {
            renameText = chat.title
            renaming = chat
        }
        Button(chat.pinned ? String(localized: "Unpin") : String(localized: "Pin to top"), systemImage: chat.pinned ? "pin.slash" : "pin") {
            coach.setPinned(chat.id, !chat.pinned)
        }
        ShareLink(item: chat.markdownExport(coachName: CoachIdentityStore.shared.identity.name)) {
            Label("Share as text", systemImage: "square.and.arrow.up")
        }
        Button(chat.archived ? String(localized: "Unarchive") : String(localized: "Archive"), systemImage: chat.archived ? "tray.and.arrow.up" : "archivebox") {
            coach.setArchived(chat.id, !chat.archived)
        }
        Button("Delete", systemImage: "trash", role: .destructive) { deleting = chat }
    }

    /// The last line of the chat, after where it started when another screen opened it.
    private func preview(_ chat: CoachConversation) -> String {
        let last = chat.messages.last { !$0.text.isEmpty }.map { CoachReplyMarkdown.plain($0.text) } ?? ""
        if chat.isUnsaved == true {
            let goes = chat.vanishesAt.map { String(localized: "Ghost, goes at \($0.formatted(date: .omitted, time: .shortened))") }
                ?? String(localized: "Ghost")
            return goes + " · " + last
        }
        guard let origin = chat.origin else { return last }
        return String(localized: "From \(origin)") + " · " + last
    }
}


// MARK: - A chart in the chat

/// A chart she chose to show, drawn from the real readings: press and drag to read one, pinch to go
/// along a long range. With few readings it shows exactly those points and says how many.
struct NoopSveaChartCard: View {
    let artifact: CoachChartArtifact

    @AppStorage(NoopTrendStyle.key) private var trendStyle = ""

    private var dates: [Date] { artifact.points.map(\.date) }
    private var sparse: Bool { artifact.points.count < 12 }

    private var span: String {
        guard let first = dates.first, let last = dates.last else { return "" }
        let style = Date.FormatStyle(date: .abbreviated, time: .omitted)
        return String(localized: "\(artifact.points.count) readings, \(first.formatted(style)) to \(last.formatted(style))")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(artifact.title.noopLocalized)
                .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                .foregroundStyle(NoopHTMLColor.ink)
            let scale = NoopChartAxis.yValues(artifact.valueRange, count: 3)
            let bars = trendStyle == NoopTrendStyle.bars
            let base = NoopTrendStyle.base(artifact.valueRange), width = NoopTrendStyle.barWidth(dates, plot: 270)
            NoopChartZoomReader { zoom in Chart(artifact.points) { point in
                if bars {
                    BarMark(x: .value("Date", point.date), yStart: .value("Floor", base), yEnd: .value(artifact.title, point.value),
                            width: .fixed(width))
                        .foregroundStyle(NoopHTMLColor.night)
                        .cornerRadius(min(3, width / 2))
                } else {
                    LineMark(x: .value("Date", point.date), y: .value(artifact.title, point.value))
                        .interpolationMethod(.monotone)
                        .foregroundStyle(NoopHTMLColor.night)
                }
                if sparse, !bars {
                    PointMark(x: .value("Date", point.date), y: .value(artifact.title, point.value))
                        .foregroundStyle(NoopHTMLColor.night)
                }
            }
            .chartYScale(domain: artifact.valueRange)
            .chartYAxis {
                AxisMarks(position: .trailing, values: scale) { value in
                    AxisGridLine().foregroundStyle(Color.white.opacity(0.08))
                    AxisValueLabel {
                        if let number = value.as(Double.self) { Text(artifact.valueFormat(number)) }
                    }
                    .foregroundStyle(zoom > 1.001 ? Color.clear : Color(hex: 0x7F8A85))
                }
            }
            .chartOverlay { NoopPinnedYAxisLabels(proxy: $0, values: scale, label: artifact.valueFormat) }
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                    AxisValueLabel().foregroundStyle(Color(hex: 0x7F8A85))
                }
            }
            .noopChart(x: Date.self, snap: dates, zoom: false) { date in
                guard let point = artifact.points.first(where: { $0.date == date }) else { return nil }
                return NoopChartReadout(value: artifact.valueFormat(point.value),
                                        detail: date.formatted(date: .abbreviated, time: .omitted),
                                        y: point.value, tint: NoopHTMLColor.night)
            }
            }
            .noopChartZoom()
            .frame(height: 170)
            Text(span.noopLocalized)
                .font(NoopHTMLFont.sans(NoopType.caption))
                .foregroundStyle(Color(hex: 0x7F8A85))
        }
        .padding(15)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(NoopHTMLColor.night.opacity(0.24), lineWidth: 0.5))
        .noopChartVoice(artifact.title.noopLocalized) {
            NoopChartVoice(title: artifact.title.noopLocalized, dated: artifact.points.map { ($0.date, $0.value) },
                           value: artifact.valueFormat)
        }
    }
}

// MARK: - Her writes wait for you

/// What she wants to add to your record. Nothing is saved until you tap Save.
struct NoopSveaPendingWriteCard: View {
    let write: CoachPendingWrite
    @Environment(AICoachEngine.self) private var coach

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Add this to your record?")
                    .font(NoopHTMLFont.sans(NoopType.caption))
                    .foregroundStyle(Color(hex: 0x7F8A85))
                Text(write.summary.noopLocalized)
                    .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.ink)
            }
            HStack(spacing: NoopSpace.s) {
                NoopActionButton(title: "Not now", variant: .secondary, size: .medium) { coach.declineWrite(write) }
                NoopActionButton(title: "Save", size: .medium) {
                    NoopHaptics.play(.settle)
                    Task { await coach.confirmWrite(write) }
                }
            }
        }
        .padding(15)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .environment(\.noopAccent, .of(NoopHTMLColor.night))
        .transition(.opacity.combined(with: .scale(scale: 0.97)))
    }
}

// MARK: - Steps

/// What Svea looked at for a reply, above it: the step she is on while she writes,
/// then the first step once she is done. Tapping it lists every step and what each one read.
struct NoopSveaToolSteps: View {
    let toolNames: [String]
    var live = false
    @State private var open = false

    private var tools: [CoachTool] { ChatMessage.uniqueTools(from: toolNames) }

    private var line: String? {
        guard let first = live ? tools.last : tools.first else { return nil }
        if live || tools.count == 1 { return first.step + (live ? "…" : "") }
        return String(localized: "\(first.step) and \(tools.count - 1) more")
    }

    var body: some View {
        if let line {
            Button { open = true } label: {
                HStack(spacing: 6) {
                    Image(systemName: "brain")
                        .font(.system(size: 11))
                    Text(line)
                        .font(NoopHTMLFont.sans(NoopType.eyebrow))
                        .contentTransition(.opacity)
                    if !live {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                    }
                }
                .foregroundStyle(NoopQuietInk())
                .frame(minHeight: 32)
                .contentShape(Rectangle())
            }
            .buttonStyle(NoopHTMLPressStyle())
            .disabled(live)
            .animation(NoopMotion.swap, value: line)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityHint(Text("Shows what Svea looked at"))
            .sheet(isPresented: $open) { sheet }
        }
    }

    private var sheet: some View {
        VStack(alignment: .leading, spacing: NoopSpace.m) {
            NoopSheetHeader(title: "What Svea looked at") { open = false }
            ScrollView {
                VStack(alignment: .leading, spacing: NoopSpace.m) {
                    ForEach(tools, id: \.self) { tool in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(tool.step)
                                .font(NoopHTMLFont.sans(NoopType.subhead, weight: .medium))
                                .foregroundStyle(NoopHTMLColor.ink)
                            Text(tool.stepDetail)
                                .font(NoopHTMLFont.sans(NoopType.footnote))
                                .foregroundStyle(NoopHTMLColor.copy)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, NoopSpace.l)
        .padding(.top, NoopSpace.l)
        .noopSheet()
        .presentationDetents([.medium])
    }
}

// MARK: - A plan she proposed

/// The sessions she has proposed, in one place, day by day. Nothing is scheduled until accepted.
struct NoopSveaPlanCard: View {
    private let plans = CoachPlanStore.shared

    /// Days already gone are left out: a plan read the next morning offers only what can still be done,
    /// and accepting it never schedules yesterday.
    private var pending: [PlanProposal] {
        let today = Repository.localDayKey(Date())
        return plans.pending.filter { $0.day >= today }.sorted { $0.day < $1.day }
    }

    /// The session in words, without repeating itself ("Rest (rest)").
    private func sessionLine(_ item: PlanProposal) -> String {
        var parts = [item.sport]
        if let minutes = item.durationMin { parts.append(String(localized: "\(minutes) min")) }
        if let zone = item.zone { parts.append(String(localized: "Zone \(zone)")) }
        return parts.joined(separator: ", ")
    }

    private func dayLabel(_ key: String) -> String {
        guard let date = Repository.dayKeyDate(key) else { return key }
        return date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }

    var body: some View {
        if !pending.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text(pending.count == 1 ? String(localized: "Proposed session") : String(localized: "Proposed plan, \(pending.count) sessions"))
                    .font(NoopHTMLFont.sans(NoopType.caption))
                    .foregroundStyle(Color(hex: 0x7F8A85))
                VStack(alignment: .leading, spacing: 9) {
                    ForEach(pending.prefix(28)) { item in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text(dayLabel(item.day))
                                .font(NoopHTMLFont.sans(NoopType.caption))
                                .foregroundStyle(Color(hex: 0x7F8A85))
                                .frame(width: 92, alignment: .leading)
                            Text(sessionLine(item))
                                .font(NoopHTMLFont.sans(NoopType.footnote))
                                .foregroundStyle(NoopHTMLColor.ink)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                HStack(spacing: NoopSpace.s) {
                    NoopActionButton(title: "Not this", variant: .secondary, size: .medium) {
                        for item in pending { plans.decline(item.id) }
                    }
                    NoopActionButton(title: pending.count == 1 ? "Accept" : "Accept plan", size: .medium) {
                        NoopHaptics.play(.settle)
                        for item in pending { plans.accept(item.id) }
                    }
                }
            }
            .padding(15)
            .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .environment(\.noopAccent, .of(NoopHTMLColor.night))
            .transition(.opacity.combined(with: .scale(scale: 0.97)))
        }
    }
}
