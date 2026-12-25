import Biscuit
import Combine
import StrandDesign
import SwiftUI

// MARK: - Memory

/// What Svea remembers, in the groups that say what each fact does: how you said you are right now, what
/// she isn't sure of (unused until you confirm it), what rides every answer, and the rest. A fact opens in
/// place to show where it came from and what you can do with it.
struct NoopSveaMemory: View {
    var navigation: NoopNavigation
    private let memoryStore = CoachMemory.shared
    @Environment(AICoachEngine.self) private var coach
    @State private var open: UUID?
    @State private var showDeleteAll = false
    @State private var editing: CoachMemory.MemoryFact?
    @State private var editText = ""
    @State private var adding = false
    @State private var addText = ""

    private var grouped: [(shelf: CoachMemory.Shelf, facts: [CoachMemory.MemoryFact])] {
        let now = Date()
        return CoachMemory.Shelf.allCases.compactMap { shelf in
            let facts = memoryStore.facts.filter { CoachMemory.shelf(of: $0, now: now) == shelf }
            return facts.isEmpty ? nil : (shelf, facts)
        }
    }

    var body: some View {
        ZStack {
            // A split window (the iPhone Duo open): what it remembers and how many before the fold, kept in view,
            // the facts after it. In the chat's column alone the other side sat empty (Duo review, 17 Dec 2026).
            NoopSveaScrollScreen(bottomInset: 130, spreads: true) {
                VStack(spacing: 0) {
                    NoopSveaRouteHeader(label: "Svea") {
                        if navigation.canGoBack { navigation.back() } else { navigation.reset(to: .coach) }
                    }
                    NoopSpreadStack(spacing: NoopSpace.sectionGap) {
                        intro
                    } content: {
                        ForEach(grouped, id: \.shelf) { group in section(group.shelf, group.facts) }
                        NoopActionButton(title: "Add something to remember", systemImage: "plus", variant: .secondary) {
                            addText = ""
                            adding = true
                        }
                        if !memoryStore.facts.isEmpty { forgetEverything }
                        withdrawRow
                    }
                    .padding(.horizontal, NoopSpace.gutter)
                    .padding(.top, NoopSpace.xxs)
                }
            }

            if showDeleteAll {
                NoopBottomSheet(title: "Forget everything?", dismiss: { showDeleteAll = false }) {
                    VStack(alignment: .leading, spacing: NoopSpace.m) {
                        Text("This removes everything the coach remembers from this phone. It cannot remove earlier requests kept by your provider.")
                            .font(NoopHTMLFont.sans(NoopType.footnote))
                            .foregroundStyle(NoopHTMLColor.copy)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("Forget everything") { memoryStore.clearAll(); showDeleteAll = false }
                            .buttonStyle(NoopHTMLButtonStyle(kind: .destructive, fullWidth: true))
                        Button("Cancel") { showDeleteAll = false }
                            .buttonStyle(NoopHTMLButtonStyle(kind: .quiet, fullWidth: true))
                    }
                }
            }
        }
        .environment(\.noopAccent, NoopAccent(fill: NoopHTMLColor.night))
        #if DEBUG
        // `--svea-memory-demo` fills an empty memory with one fact per group, for checking the page.
        .task {
            guard CommandLine.arguments.contains("--svea-memory-demo"), memoryStore.facts.isEmpty else { return }
            let day: TimeInterval = 86_400
            memoryStore.add("Travelling in Lisbon, hotel gym only", category: .schedule, confirmedByUser: true,
                            validUntil: Date().addingTimeInterval(-day))
            memoryStore.add("Prefers training before work, around 7 am", category: .schedule, confirmedByUser: true)
            memoryStore.add("Goal: 180 lb by March, keeping strength", category: .goal, importance: .pinned, confirmedByUser: true)
            memoryStore.add("Left knee hurts on long downhill runs", category: .injury, source: .coachTool)
            memoryStore.add("Feels sick but still wants to train", category: .physiology, confirmedByUser: true,
                            validUntil: Date().addingTimeInterval(2 * day))
        }
        #endif
        .alert("Edit", isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } })) {
            TextField("What it remembers", text: $editText)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                if let editing { memoryStore.update(editing.id, text: editText, confirmedByUser: true) }
            }
        }
        .alert("Add something to remember", isPresented: $adding) {
            TextField("For example: I train before work", text: $addText)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                let text = addText.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { return }
                memoryStore.add(text, category: CoachMemory.inferredCategory(for: text), source: .user, confirmedByUser: true)
            }
        } message: {
            Text("The coach uses it when a question touches it. Pin it to have it in every answer.")
        }
    }

    // MARK: Sections

    private var intro: some View {
        VStack(alignment: .leading, spacing: NoopSpace.xs) {
            NoopSveaRouteTitle("What it remembers")
            Text(memoryStore.facts.isEmpty
                 ? String(localized: "Nothing yet. When you tell the coach how you are or what you want, it lands here. Every chat reads it.")
                 : String(localized: "\(memoryStore.facts.count) things, kept on this phone. Every chat reads them."))
                .font(NoopHTMLFont.sans(NoopType.footnote))
                .foregroundStyle(NoopHTMLColor.copy)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func section(_ shelf: CoachMemory.Shelf, _ facts: [CoachMemory.MemoryFact]) -> some View {
        VStack(alignment: .leading, spacing: NoopSpace.headerToCard) {
            HStack(spacing: NoopSpace.xs) {
                Circle().fill(shelf.tint).frame(width: 7, height: 7)
                NoopSectionLabel(shelf.title)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Text(shelf.note.noopLocalized)
                .font(NoopHTMLFont.sans(NoopType.caption))
                .foregroundStyle(NoopQuietInk())
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, NoopSpace.xxs)
            VStack(spacing: 0) {
                ForEach(Array(facts.enumerated()), id: \.element.id) { index, fact in
                    if index > 0 { Divider().overlay(NoopHTMLColor.border).padding(.leading, 58) }
                    row(fact, shelf)
                }
            }
            .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous)
                    .strokeBorder(shelf == .toCheck ? NoopHTMLColor.nightLight.opacity(0.35) : NoopHTMLColor.border,
                                  style: StrokeStyle(lineWidth: shelf == .toCheck ? 1 : 0.5, dash: shelf == .toCheck ? [4, 4] : []))
            }
        }
    }

    private func row(_ fact: CoachMemory.MemoryFact, _ shelf: CoachMemory.Shelf) -> some View {
        let isOpen = open == fact.id
        return VStack(alignment: .leading, spacing: NoopSpace.s) {
            Button {
                noopWithAnimation(NoopMotion.reveal) { open = isOpen ? nil : fact.id }
            } label: {
                HStack(alignment: .top, spacing: NoopSpace.s) {
                    NoopIconDisc(symbol: fact.category.symbol, color: shelf.tint, size: 30)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(fact.text)
                            .font(NoopHTMLFont.sans(NoopType.footnote))
                            .foregroundStyle(shelf == .ended ? NoopHTMLColor.faint : NoopHTMLColor.ink)
                            .fixedSize(horizontal: false, vertical: true)
                        meta(fact, shelf)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.chevronDim)
                        .rotationEffect(.degrees(isOpen ? 180 : 0))
                        .padding(.top, 4)
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(NoopPlainHitStyle())
            .accessibilityHint(isOpen ? "Hides the actions" : "Shows where it came from and what you can do")

            if fact.verification != .confirmed, shelf != .ended {
                HStack(spacing: NoopSpace.xs) {
                    NoopChip(title: "That's right", systemImage: "checkmark", isOn: true) {
                        noopWithAnimation(NoopMotion.reveal) { memoryStore.confirm(fact.id) }
                    }
                    NoopChip(title: "Not true", isOn: false) {
                        noopWithAnimation(NoopMotion.reveal) { memoryStore.remove(fact.id) }
                    }
                }
                .padding(.leading, 42)
            }

            if isOpen {
                VStack(alignment: .leading, spacing: NoopSpace.s) {
                    source(fact)
                    actions(fact, shelf)
                }
                .padding(.leading, 42)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(NoopSpace.cardPadding)
        .sensoryFeedback(.selection, trigger: isOpen)
    }

    @ViewBuilder
    private func meta(_ fact: CoachMemory.MemoryFact, _ shelf: CoachMemory.Shelf) -> some View {
        HStack(spacing: NoopSpace.xxs) {
            Text(Self.told(fact))
            if let end = fact.validUntil {
                Text("·")
                Text(shelf == .ended ? String(localized: "ended \(Self.day(end))") : String(localized: "until \(Self.day(end))"))
                    .foregroundStyle(shelf == .ended ? NoopHTMLColor.faint : NoopHTMLColor.warm)
            }
        }
        .font(NoopHTMLFont.sans(NoopType.caption))
        .foregroundStyle(NoopQuietInk())
        .lineLimit(1)
        .minimumScaleFactor(0.85)
    }

    @ViewBuilder
    private func source(_ fact: CoachMemory.MemoryFact) -> some View {
        if let id = CoachMemory.sourceChatID(of: fact),
           let chat = coach.conversations.first(where: { $0.id == id }) {
            Button {
                coach.switchTo(id)
                navigation.reset(to: .coach)
            } label: {
                Label(String(localized: "From your chat “\(chat.title.isEmpty ? String(localized: "New chat") : chat.title)”"),
                      systemImage: "bubble.left.and.text.bubble.right")
                    .font(NoopHTMLFont.sans(NoopType.caption))
                    .foregroundStyle(NoopHTMLColor.nightLight)
                    .lineLimit(2)
            }
            .buttonStyle(NoopPlainHitStyle())
            .accessibilityHint("Opens that chat")
        } else {
            Text(Self.origin(fact).noopLocalized)
                .font(NoopHTMLFont.sans(NoopType.caption))
                .foregroundStyle(NoopQuietInk())
        }
    }

    private func actions(_ fact: CoachMemory.MemoryFact, _ shelf: CoachMemory.Shelf) -> some View {
        HStack(spacing: NoopSpace.xs) {
            NoopChip(title: "Edit", isOn: false) {
                editText = fact.text
                editing = fact
            }
            if shelf == .ended {
                NoopChip(title: "Bring back", isOn: false) {
                    noopWithAnimation(NoopMotion.reveal) { memoryStore.setValidUntil(fact.id, nil) }
                }
            } else {
                NoopChip(title: fact.importance == .pinned ? "Unpin" : "Pin", isOn: false) {
                    noopWithAnimation(NoopMotion.reveal) {
                        if fact.importance == .pinned {
                            memoryStore.setImportance(fact.id, .normal)
                        } else {
                            // Pinning is the person saying it matters: only confirmed facts ride every answer.
                            memoryStore.setImportance(fact.id, .pinned)
                            memoryStore.confirm(fact.id)
                        }
                    }
                }
                NoopChip(title: "End", isOn: false) {
                    noopWithAnimation(NoopMotion.reveal) { memoryStore.setValidUntil(fact.id, Date().addingTimeInterval(-1)) }
                }
            }
            NoopChip(title: "Forget", isOn: false) {
                noopWithAnimation(NoopMotion.reveal) {
                    open = nil
                    memoryStore.remove(fact.id)
                }
            }
        }
    }

    private var forgetEverything: some View {
        VStack(alignment: .leading, spacing: NoopSpace.xs) {
            Button("Forget everything") { showDeleteAll = true }
                .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                .foregroundStyle(NoopPageInk(NoopHTMLColor.red))
                .buttonStyle(NoopPlainHitStyle())
            Text("Removes what it remembers from this phone. What was already sent stays under your provider's rules.")
                .font(NoopHTMLFont.sans(NoopType.caption))
                .foregroundStyle(NoopQuietInk())
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var withdrawRow: some View {
        Button { navigation.push(.consent) } label: {
            HStack(spacing: 13) {
                NoopSveaGlyph(name: .lock, size: 17, color: NoopHTMLColor.nightLight)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Withdraw a permission")
                        .font(NoopHTMLFont.sans(NoopType.footnote))
                        .foregroundStyle(NoopHTMLColor.ink)
                    Text("takes effect on the next question, not eventually")
                        .font(NoopHTMLFont.sans(NoopType.caption))
                        .foregroundStyle(NoopQuietInk())
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                NoopSveaChevron(size: 8, color: NoopHTMLColor.chevronDim)
            }
            .padding(.horizontal, NoopSpace.cardPadding)
            .padding(.vertical, NoopSpace.m)
            .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous).stroke(NoopHTMLColor.border, lineWidth: 0.5))
        }
        .buttonStyle(NoopHTMLPressStyle())
    }

    // MARK: Words

    /// "You told it yesterday", "It noticed this 12 Oct": who said it, and when.
    static func told(_ fact: CoachMemory.MemoryFact, now: Date = Date(), calendar: Calendar = .current) -> String {
        let when: String
        if calendar.isDate(fact.createdAt, inSameDayAs: now) {
            when = String(localized: "today")
        } else if let y = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(fact.createdAt, inSameDayAs: y) {
            when = String(localized: "yesterday")
        } else {
            when = day(fact.createdAt, now: now, calendar: calendar)
        }
        return fact.source == .user || fact.verification == .confirmed
            ? String(localized: "You told it \(when)")
            : String(localized: "It noticed this \(when)")
    }

    /// A weekday within the coming or past week, otherwise a date.
    static func day(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let gap = abs(calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 99)
        return gap < 7 ? date.formatted(.dateTime.weekday(.abbreviated)) : date.formatted(.dateTime.day().month(.abbreviated))
    }

    static func origin(_ fact: CoachMemory.MemoryFact) -> String {
        switch fact.source {
        case .user: "You added this"
        case .coachTool: "Saved in a chat"
        case .conversationSummary: "From a chat summary"
        case .legacy: "From your earlier record"
        }
    }
}

private extension CoachMemory.Shelf {
    var tint: Color {
        switch self {
        case .rightNow: NoopHTMLColor.warm
        case .toCheck: NoopHTMLColor.nightLight
        case .always: NoopHTMLColor.night
        case .other: NoopHTMLColor.muted
        case .ended: NoopHTMLColor.chevronDim
        }
    }
    var title: String {
        switch self {
        case .rightNow: "Right now"
        case .toCheck: "Not sure yet"
        case .always: "Always"
        case .other: "Everything else"
        case .ended: "Ended"
        }
    }
    var note: String {
        switch self {
        case .rightNow: "How you said you are. Each one ends by itself."
        case .toCheck: "The coach noticed these. Nothing here is used until you say it's right."
        case .always: "In every answer."
        case .other: "Used when a question touches it."
        case .ended: "No longer used. Bring one back if it still holds."
        }
    }
}
