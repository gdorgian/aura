import Combine
import StrandDesign
import SwiftUI

// MARK: - Coach

struct NoopSveaCoach: View {
    var navigation: NoopNavigation
    @Environment(AICoachEngine.self) private var coach
    @AppStorage("noop.html.svea-grant-count") private var grantCount = 5
    // Onboarding step 2's answer. Svea's framing follows it: for a night worker "last night" is
    // the wrong name for the sleep she has just read.
    @AppStorage("noop.schedule.kind") private var scheduleKind = "mostly-nights"

    private var isNightWorker: Bool { NoopScheduleInference.isNightWorker(kind: scheduleKind) }
    @State private var proposal = "open"
    /// What is being typed. Kept out of this view's own state so a keystroke redraws only the typing bar,
    /// not the whole chat (58 full redraws for 80 letters typed, measured 29 Nov).
    @State private var draft = NoopSveaDraft()
    @State private var asked = ""
    @State private var answerKind = ""
    @FocusState private var askFocused: Bool
    /// Hold-to-speak (Act 7 wave 4a): idle, recording, transcribing, or "did not catch that".
    @State private var voice = CoachVoiceInput()
    @State private var micPhase: NoopSveaMicPhase = .idle
    @State private var micStartedAt: Date?
    @State private var micNote: String?
    /// What voice is for, behind iOS's Speech Recognition and Microphone questions, the one time they are asked.
    @State private var voiceAskOpen = false
    /// Opened as a sheet over a page (from a note): Close dismisses it, and the chats sidebar, which lives
    /// on Svea's own screen, is left out.
    @Environment(\.noopSveaInSheet) private var inSheet
    @Environment(\.noopWindow) private var window
    @Environment(\.dismiss) private var dismissSheet
    /// How far the page has scrolled, from the header's spacer: it docks the hero as the page moves.
    @State private var scrollOffset: CGFloat = 0
    /// The chat's end is below the composer: the arrow that scrolls back down shows.
    @State private var endBelow = false
    /// How much taller than one line the typing bar has grown; the chat moves up by as much, as in iMessage.
    @State private var barGrowth: CGFloat = 0
    /// How far the chat's end is below the typing bar's top; 0 or less when it is in view.
    @State private var endDistance: CGFloat = 0
    /// Where the chat should scroll next: the latest question to the top after a send, or the end.
    @State private var scrollRequest: NoopSveaScrollRequest?
    @State private var scrollBaseline: CGFloat?
    @State private var aboutOpen = false
    /// Fast or Think, kept until changed. Only with a deep model chosen.
    @AppStorage("noop.svea.thinkMode") private var thinkMode = false
    private var thinking: Bool { thinkMode && coach.hasDeepAnalysisModel }
    /// The chat whose earlier messages (past the live 40) are shown. Per chat, so another chat starts folded.
    @State private var earlierShownFor: UUID?
    /// While she writes, and a moment after: new bubbles of hers tap the hand as they appear.
    @State private var replyTicking = false
    /// Her latest reply's bubbles at the last count, so each new one taps once.
    @State private var replyBubbles = 0
    /// Where the typing bar's field is, for the question that grows out of it.
    @State private var launch = NoopSveaSendLaunch()

    /// When the open ghost chat goes, said in a sentence.
    private var ghostGoes: String {
        guard let at = coach.activeConversation?.vanishesAt else { return String(localized: "It goes when you close Aura.") }
        return String(localized: "It goes at \(at.formatted(date: Calendar.current.isDateInToday(at) ? .omitted : .abbreviated, time: .shortened)).")
    }

    /// Her orb is the hero over a chat that has not started and docks into a 60 pt bar once it has.
    private var conversationStarted: Bool {
        coach.sending || coach.messages.contains { $0.id != todaysBrief?.id }
    }
    /// 0 is the hero, 1 is docked. An empty chat docks as the page scrolls; a started one stays docked.
    private var dock: CGFloat {
        conversationStarted ? 1 : min(1, max(0, scrollOffset / 120))
    }
    /// Your bubble and the send button: indigo into the rim of Svea's blob. White text holds about
    /// 4.7:1 at the light end and 7:1 at the dark end.
    private static let yourColour = LinearGradient(colors: [Color(hex: 0x5F6FD0), Color(hex: 0x4A56A8)],
                                                   startPoint: .topLeading, endPoint: .bottomTrailing)
    // Docked smaller than it was (60 pt) so the bar, and the shade under it, take less of the chat.
    // Docked, the orb is clearly larger than the 36 pt buttons beside it and level with them, as the
    // contact photo in iMessage's header.
    private static let heroSize: CGFloat = 132, dockedSize: CGFloat = 56
    private static let heroTop: CGFloat = 70, dockedTop: CGFloat = 42

    private static let bottomMarker = "svea-end"

    /// The open chat's name, once it has one of its own.
    private var chatTitle: String? {
        guard !coach.messages.isEmpty, let title = coach.activeConversation?.title,
              !title.isEmpty, title != "New chat" else { return nil }
        return title
    }

    /// How many bubbles her latest reply shows now; 0 when the chat does not end in a reply of hers.
    private var lastReplyBubbleCount: Int {
        guard let last = coach.messages.last, last.role == .assistant, coach.chartsByMessage[last.id] == nil else { return 0 }
        return Self.bubbleGroups(Self.paragraphs(coach.sending ? CoachFollowUps.visible(last.text) : last.text)).count
    }
    private var shownMessages: [ChatMessage] { coach.messages.filter { $0.id != todaysBrief?.id } }
    /// Where the latest question starts; the end when there is none.
    private var turnStart: Int { shownMessages.lastIndex { $0.role == .user } ?? shownMessages.endIndex }
    /// In a sheet there is no status bar above and no home-indicator gap below to clear: the header rises
    /// by this much, and the composer sits on the sheet's own safe area.
    private var sheetLift: CGFloat { inSheet ? 36 : 0 }
    /// The chats stand before the fold on a split window (`NoopSveaChatsSidebar`), so no button opens them.
    private var chatsDocked: Bool { NoopSveaChatsSidebar.dockedWidth(window, inSheet: inSheet) != nil }
    private var bottomGap: CGFloat { inSheet ? 0 : NoopWindow.bottomInset }
    /// On the full page the docked bar sits this much lower, clear of the Dynamic Island (the 52 pt orb touched it).
    /// The sheet starts below the island already.
    private var islandDrop: CGFloat { inSheet ? 0 : 14 }
    private var chatBottomInset: CGFloat {
        // Her last line ends about 20 pt above the typing bar, with or without the keyboard, as in iMessage;
        // nothing else sits over the bar now. The chat's own spacing after its last row makes
        // up the rest. On the full page the scroll view runs under the home indicator; a sheet
        // already keeps that room, and with the keyboard up there is none.
        (askFocused ? 16 + Self.barHeight - 2 : (inSheet ? 0 : NoopWindow.bottomInset) + 4 + Self.barHeight - 2) + barGrowth
            + (coach.screenContext == nil ? 0 : 40) + (coach.messages.isEmpty ? 40 : 0)
    }
    /// iOS 26 and later draw the header's room and the typing bar as system bars (`NoopSveaChatBars`).
    private static var usesBars: Bool {
        if #available(iOS 26.0, *) { true } else { false }
    }
    /// The room the header keeps over the chat: the hero's over an empty chat, the docked bar's once it starts.
    private var headerHeight: CGFloat { (conversationStarted ? 132 + islandDrop : 258) - sheetLift }
    /// Svea's colour on this screen.
    private var sveaTint: Color { NoopHTMLColor.night }

    var body: some View { chrome(chatScreen) }

    /// The chat and what it reacts to; `chrome` adds the room, the typing bar and the sheets. Split in two
    /// so the compiler can type-check it.
    private var chatScreen: some View {
        // The screen chip makes the composer taller; the chat's last lines stay clear of it.
        // An empty chat's action cards stand taller than the chips.
        // A started chat opens at its end and keeps to it, as iMessage does: what you send and what she
        // writes arrive at the bottom.
        NoopSveaScrollScreen(bottomInset: Self.usesBars ? 12 : chatBottomInset, scroll: scrollRequest,
                             startsAtEnd: conversationStarted) {
            VStack(spacing: 0) {
                // The fixed header sits over this space; it reports the scroll that docks the hero.
                Color.clear
                    // A started chat clears the docked orb and the small name under it.
                    .frame(height: Self.usesBars ? 0 : headerHeight)
                    .background(GeometryReader { proxy in
                        Color.clear.onChange(of: proxy.frame(in: .global).minY) { old, new in
                            if scrollBaseline == nil { scrollBaseline = old }
                            scrollOffset = (scrollBaseline ?? new) - new
                        }
                    })
                liveConversation
                    .padding(.horizontal, 20)
                    .padding(.top, 12)

            }
        }
        // Another chat starts at its own end, not at the last one's scroll position.
        .id(coach.activeConversationID)
        // The header's room and the typing bar as system bars: the chat scrolls under both, softly blurred
        // out under the header and seen through the glass bar, and the bar rides the keyboard.
        .modifier(NoopSveaChatBars(top: { coachHeader.frame(height: headerHeight, alignment: .top).modifier(NoopSecondPaneColumn(on: chatsDocked)) },
                                   bottom: { composerDock.modifier(NoopSecondPaneColumn(on: chatsDocked)) }))
        .animation(NoopMotion.dock, value: conversationStarted)
        .onChange(of: coach.sending) { _, sending in
            if sending { replyTicking = true }
            if sending {
                // The question just sent lands at the bottom, her answer writes under it.
                scrollRequest = .init(id: Self.bottomMarker, topClearance: nil)
            }
        }
        // One light tap per bubble of hers, on the update that shows it. Several at once land 0.1 s apart.
        // Counted only when her text changes while she writes: in the body it re-split the whole reply on every
        // redraw, scrolling included.
        .onChange(of: coach.messages.last?.text) { _, _ in
            guard replyTicking || coach.sending else { replyBubbles = 0; return }
            let count = lastReplyBubbleCount
            defer { replyBubbles = count }
            guard count > replyBubbles else { return }
            for k in 0..<min(count - replyBubbles, 3) { NoopHaptics.play(.tick, after: 0.1 * Double(k)) }
        }
        .task(id: coach.sending) {
            guard !coach.sending, replyTicking else { return }
            // A provider that does not stream lands its whole reply as sending ends.
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            replyTicking = false
        }
        // While she writes, the chat follows her text down, unless you have scrolled up to read.
        .onChange(of: coach.messages.last?.text.count) { _, _ in
            guard coach.sending, endDistance < 300 else { return }
            scrollRequest = .init(id: Self.bottomMarker, topClearance: nil, animated: false)
        }
        // The keyboard coming up keeps the end in view when you were reading it.
        .onChange(of: askFocused) { _, focused in
            if focused, conversationStarted, endDistance < 300 {
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(0.35))
                    scrollRequest = .init(id: Self.bottomMarker, topClearance: nil)
                }
            }
        }
        // Keep the fixed composer out of the scroll view's layout calculation. Otherwise its
        // intrinsic TextField width expands the root ZStack by 28 pt and clips the first prompt.
        // At the right edge, not over the middle of her text.
        .overlay(alignment: .bottomTrailing) {
            if endBelow, !coach.messages.isEmpty, !askFocused {
                Button {
                    scrollRequest = .init(id: Self.bottomMarker, topClearance: nil)
                } label: {
                    Image(systemName: "arrow.down")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.inkSoft)
                        .frame(width: 36, height: 36)
                        .modifier(NoopHeaderGlass(shape: Circle()))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(NoopHTMLPressStyle())
                .accessibilityLabel(Text("Scroll to the end"))
                .padding(.trailing, 14)
                .padding(.bottom, chatBottomInset - 52)
                .transition(.opacity.combined(with: .scale(scale: 0.8)))
            }
        }
        .animation(NoopMotion.swap, value: endBelow)
    }

    private func chrome(_ screen: some View) -> some View {
        screen
        // Her room: the dark canvas with a faint wash of her colour at the top.
        .background { NoopSveaRoomBackground(tint: sveaTint, paintsCanvas: inSheet) }
        // A swipe in from the left edge opens the chats, as the sidebar button does. The page is a root,
        // so the edge has no back swipe to take over.
        .overlay(alignment: .leading) {
            // Beside the docked chats (a split window) there is nothing to swipe open.
            if !chatsDocked {
                Color.clear
                    .frame(width: 20)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 12).onEnded { value in
                        guard value.translation.width > 50, !coach.sending else { return }
                        askFocused = false
                        navigation.sveaChatsOpen = true
                    })
            }
        }
        // In a sheet the shell's sidebar sits behind it, so the chats slide in here.
        .overlay { if inSheet { NoopSveaChatsSidebar(navigation: navigation) } }
        .onChange(of: navigation.askFocusRequest) { _, _ in askFocused = true }
        // A question that could not be sent comes back to the box, ready to send once a model is picked.
        .onChange(of: coach.unsentQuestion, initial: true) { _, unsent in
            guard let unsent else { return }
            if draft.text.isEmpty { draft.text = unsent }
            coach.unsentQuestion = nil
        }
        .sheet(isPresented: $voiceAskOpen) {
            NoopPermissionPrimer(kind: .voice, ask: askForVoice)
        }
        .sheet(isPresented: $aboutOpen) { aboutSheet }
        .task {
            // In a sheet the note's chat is the point: no switch to today's chat. The keyboard waits for a tap
            // on the typing bar, as opening a chat in iMessage.
            if !inSheet { coach.openTodaysChatIfNewDay() }
            if navigation.askFocusRequest > 0 { askFocused = true }
            grantCount = SveaDataGrants.load().allowed.count
        }
        // "Change with Svea": the reply box starts with the words, ready for what to change.
        .onChange(of: coach.composerSeed, initial: true) { _, seed in
            guard let seed else { return }
            draft.text = seed
            askFocused = true
            coach.composerSeed = nil
        }
        // A timed ghost chat goes on time, even while this page stays open.
        .task {
            while !Task.isCancelled {
                coach.sweepVanishedGhosts()
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }

    /// Fixed over the conversation: Aura centred, name and key line under it, Memory on the right.
    private var coachHeader: some View {
        let size = Self.heroSize + (Self.dockedSize - Self.heroSize) * dock
        let top = Self.heroTop + (Self.dockedTop - Self.heroTop) * dock
        return VStack(spacing: 6) {
            NoopSveaLiveOrb(diameter: 66 + (52 - 66) * dock, busy: coach.sending)
                .frame(width: size, height: size)
            // Docked, her name sits small under the orb, as a contact's under the photo in iMessage.
            Text("Svea")
                .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold))
                .foregroundStyle(NoopHTMLColor.inkSoft)
                .lineLimit(1)
                .opacity(dock)
                .frame(maxHeight: 16 * dock)
                // Folded away in the hero, without leaving the stack's gap behind.
                .padding(.top, -4 * dock - 6 * (1 - dock))
                .allowsHitTesting(false)
                .accessibilityHidden(dock < 0.5)
            VStack(spacing: 2) {
                HStack(spacing: 4) {
                    Text("Svea")
                        .font(NoopHTMLFont.outfit(20, weight: .regular))
                        .tracking(-0.44)
                        .frame(minHeight: 22, alignment: .top)
                        .allowsHitTesting(false)
                    // What is generated and what is measured: once, on request, instead of under every chat.
                    Button { aboutOpen = true } label: {
                        Image(systemName: "info.circle")
                            .font(.system(size: 13, weight: .regular))
                            .foregroundStyle(Color(hex: 0x7F8A85))
                            .frame(width: 28, height: 28)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("About these answers")
                }
                .padding(.leading, 28)
                // A started chat shows its title in the key line's place.
                Text(chatTitle ?? String(localized: "\(coach.provider.noopDisplayName) · your key · \(grantCount == 7 ? String(localized: "reads all your data") : String(localized: "reads \(grantCount) of 7"))"))
                    .font(NoopHTMLFont.sans(11))
                    .foregroundStyle(chatTitle == nil ? Color(hex: 0x7F8A85) : NoopHTMLColor.inkSoft)
                    .lineLimit(1).minimumScaleFactor(0.85)
                    .truncationMode(.tail)
                    .contentTransition(.opacity)
                    .animation(NoopMotion.swap, value: chatTitle)
                    .allowsHitTesting(false)
            }
            // Name, About and the chat's title go as the header docks: only the orb stays on top.
            .opacity(1 - dock)
            .frame(maxHeight: 44 * (1 - dock), alignment: .top)
            .clipped()
            .allowsHitTesting(dock < 0.5)
        }
        .padding(.horizontal, 96)
        .padding(.top, top - sheetLift + islandDrop * dock)
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity)
        .background(alignment: .top) {
            // Lets the conversation pass under the docked bar without the text colliding.
            // The room's own top (her colour over the canvas), so text passing under the header fades into
            // her violet instead of a dark band laid over it.
            ZStack {
                LinearGradient(stops: [.init(color: NoopHTMLColor.canvas.opacity(0.9), location: 0),
                                       .init(color: NoopHTMLColor.canvas.opacity(0.7), location: 0.65),
                                       .init(color: NoopHTMLColor.canvas.opacity(0), location: 1)],
                               startPoint: .top, endPoint: .bottom)
                // As faint as the room's own wash, so the shade leaves no edge.
                LinearGradient(stops: [.init(color: sveaTint.opacity(0.14), location: 0),
                                       .init(color: sveaTint.opacity(0.08), location: 0.65),
                                       .init(color: sveaTint.opacity(0), location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
                .opacity(Self.usesBars ? 0 : dock)
                .ignoresSafeArea(edges: .top)
                .allowsHitTesting(false)
        }
        .overlay(alignment: .topLeading) {
            // Chats, search and Memory, in the sidebar. Not while a reply is being written: it lands in
            // whichever chat is open.
            if !chatsDocked {
                headerButton("sidebar.left", label: "Chats") { navigation.sveaChatsOpen = true }
                    .disabled(coach.sending)
                    .opacity(coach.sending ? 0.4 : 1)
                    .padding(.leading, 12)
                    .padding(.top, 48 - sheetLift + islandDrop * dock)
            }
        }
        .overlay(alignment: .topTrailing) {
            HStack(spacing: 0) {
                // A fresh topic on the same day, without opening the list.
                headerButton("square.and.pencil", label: "New chat") { coach.newConversation() }
                    .disabled(coach.sending || coach.messages.isEmpty)
                    .opacity(coach.sending || coach.messages.isEmpty ? 0.4 : 1)
                // The tab bar is hidden here, so the way back is up top.
                headerButton("xmark", label: "Close") {
                    askFocused = false
                    if inSheet { dismissSheet() } else { navigation.closeSvea() }
                }
            }
                .padding(.trailing, 12)
                .padding(.top, 48 - sheetLift + islandDrop * dock)
        }
    }

    private func headerButton(_ symbol: String, label: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(NoopHTMLColor.inkSoft)
                .frame(width: 36, height: 36)
                .modifier(NoopHeaderGlass(shape: Circle()))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityLabel(Text(label))
    }

    /// The typing bar at the foot of the chat. On the bottom edge: the chat hides the tab bar.
    /// With the keyboard up it sits 16 pt above the keys, as iMessage's does.
    private var composerDock: some View {
        composer
            .padding(.horizontal, 14)
            .padding(.bottom, askFocused ? 16 : bottomGap + 4)
            // Eases with the keyboard instead of jumping 22 pt as it starts to rise.
            .animation(.smooth(duration: 0.3), value: askFocused)
    }

    private var composer: some View {
        VStack(spacing: 8) {
            if micPhase == .idle {
                // A started chat has nothing over the typing bar, as iMessage.
                if coach.messages.isEmpty {
                    actionCards
                }
            }

            if let caption = micCaption {
                Text(caption.noopLocalized)
                    .font(NoopHTMLFont.sans(11))
                    .foregroundStyle(Color(hex: 0x8B958F))
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8)
            }

            if micPhase == .idle, let screen = coach.screenContext {
                screenChip(screen)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            switch micPhase {
            case .recording: micRecordingBar
            case .transcribing: micTranscribingBar
            case .unclear: micUnclearCard
            case .idle: askBar
            }
        }
    }

    /// The screen that rides the next question, removable before it is sent.
    private func screenChip(_ screen: CoachScreenContext) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "rectangle.on.rectangle")
            Text(screen.label).lineLimit(1)
            Button { coach.screenContext = nil } label: {
                Image(systemName: "xmark").frame(width: 28, height: 28).contentShape(Rectangle())
            }
            .accessibilityLabel("Remove \(screen.label)")
        }
        .font(NoopHTMLFont.sans(11.5, weight: .semibold))
        .foregroundStyle(NoopHTMLColor.inkSoft)
        .padding(.leading, 12)
        .padding(.trailing, 2)
        .background(Color(hex: 0x171C1A, alpha: 0.92), in: Capsule())
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().stroke(Color.white.opacity(0.10), lineWidth: 0.5))
    }

    /// Things to add to the next question. The screen is the last measure looked at; a chat that is not
    /// saved is a choice made before asking, so it lives here too.
    private var addMenu: some View {
        Menu {
            if let last = coach.lastScreen {
                Button("Screen context: \(last.label)", systemImage: "rectangle.on.rectangle") {
                    coach.screenContext = last
                }
            } else {
                Button("Screen context: open a measure first", systemImage: "rectangle.on.rectangle") {}
                    .disabled(true)
            }
            Button("New ghost chat", systemImage: "eye.slash") { coach.newUnsavedConversation() }
            // Fast or Think, here instead of in the bar, which iMessage keeps to the field.
            // Think goes to the deep model: slower and dearer; the field's prompt says when it is on.
            if coach.hasDeepAnalysisModel {
                Picker("Answer", selection: $thinkMode) {
                    Label(String(localized: "speed.fast", defaultValue: "Fast"), systemImage: "bolt").tag(false)
                    Label("Think it through", systemImage: "brain").tag(true)
                }
            }
        } label: {
            // Its own glass circle beside the field, as iMessage's +.
            Image(systemName: "plus")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(NoopHTMLColor.ink)
                .frame(width: Self.barHeight, height: Self.barHeight)
                .modifier(NoopSveaGlass(shape: Circle()))
                .contentShape(Circle())
        }
        .accessibilityLabel("Add to your question")
        .disabled(coach.sending)
    }

    /// One line of the typing bar, as iMessage's (measured 39–41 pt).
    private static let barHeight: CGFloat = 40

    /// Things Svea can do, for a chat that has nothing in it yet.
    private var actionCards: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                actionCard("Plan my day", "From recovery and sleep", "sun.max") {
                    ask(String(localized: "What should I do today, based on my recovery and last night's sleep?"))
                }
                actionCard("Review my week", "Against the week before", "calendar") {
                    ask(String(localized: "How did my week go? Compare my sleep, recovery and strain with the week before."))
                }
                actionCard("What moves recovery", "From your logs and habits", "chart.line.uptrend.xyaxis") {
                    ask(String(localized: "What in my logs and habits moves my recovery the most?"))
                }
                actionCard("Log something", "Food, water, a feeling", "plus.circle") {
                    draft.text = String(localized: "Log ")
                    askFocused = true
                }
            }
        }
        .scrollClipDisabled()
    }

    private func actionCard(_ title: LocalizedStringKey, _ detail: LocalizedStringKey, _ symbol: String,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.nightLight)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(NoopHTMLFont.sans(12.5, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.ink)
                    Text(detail)
                        .font(NoopHTMLFont.sans(11))
                        .foregroundStyle(NoopHTMLColor.copy)
                }
                .lineLimit(1)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(width: 150, alignment: .leading)
            .background(Color(hex: 0x171C1A, alpha: 0.92), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color.white.opacity(0.10), lineWidth: 0.5))
        }
        .buttonStyle(NoopHTMLPressStyle())
        .disabled(coach.sending)
    }

    /// The + on its own and a glass field that holds the text and one button, as iMessage's bar.
    /// The field grows upward with the text; the buttons keep to its bottom edge.
    private var askBar: some View {
        let field = RoundedRectangle(cornerRadius: Self.barHeight / 2, style: .continuous)
        return HStack(alignment: .bottom, spacing: 12) {
            addMenu
            HStack(alignment: .bottom, spacing: 4) {
                NoopSveaDraftField(draft: draft, focused: $askFocused,
                                   prompt: thinking ? String(localized: "Ask it to think it through…")
                                                    : String(localized: "Ask about your own data…"))
                if coach.sending {
                    // While she writes, the same place stops her; what she wrote so far stays.
                    Button {
                        NoopHaptics.play(.cancel)
                        coach.stop()
                    } label: {
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(NoopHTMLColor.blueInk)
                            .frame(width: 11, height: 11)
                            .frame(width: 32, height: 32)
                            .background(NoopHTMLColor.night, in: Circle())
                    }
                    .buttonStyle(NoopHTMLPressStyle())
                    .accessibilityLabel("Stop")
                    .padding(4)
                } else {
                    // The mic while the field is empty, send once there is text, as iMessage swaps them.
                    NoopSveaFieldAction(draft: draft, fill: Self.yourColour, voice: CoachVoiceInput.isSupported,
                                        send: sendQuestion) { micButton }
                        .padding(4)
                }
            }
            .padding(.leading, 16)
            .frame(minHeight: Self.barHeight)
            // Stretches and catches the light under the finger, as the + does.
            .modifier(NoopSveaGlass(shape: field))
            // A still edge in Svea's colour while you type.
            .overlay(field.stroke(sveaTint.opacity(askFocused ? 0.45 : 0), lineWidth: 1))
            // The running light only while she writes; while you type it is a still edge (a moving light beside the
            // keyboard distracts).
            .modifier(NoopSveaEdge(shape: field, color: sveaTint, busy: true, on: coach.sending))
            .background(GeometryReader { proxy in
                Color.clear.onChange(of: proxy.size.height, initial: true) { _, height in
                    let growth = max(0, height - Self.barHeight)
                    if abs(growth - barGrowth) > 1 { barGrowth = growth }
                }
            })
            // Kept in a plain class, so the keyboard's ride redraws nothing.
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { launch.field = $0 }
        }
    }

    // MARK: Voice — hold the mic, release to send

    private var micCaption: String? {
        switch micPhase {
        case .recording: "Release to send. The words are made here on the phone — the audio is not written to a file."
        case .transcribing: "Turning it into text on this phone. Nothing has gone out; you read the sentence before it does."
        case .unclear: "The recording is already gone. It was never a file, and none of it left the phone."
        case .idle: micNote
        }
    }

    private var micButton: some View {
        NoopSveaMicGlyph(color: Color(hex: 0xC6CEC9))
            .frame(width: 32, height: 32)
            .contentShape(NoopMinHitShape())
            .gesture(holdToSpeak)
            .accessibilityLabel("Hold to speak")
            .accessibilityAddTraits(.isButton)
    }

    /// Down starts the recording; up ends it, wherever the finger has moved to by then.
    private var holdToSpeak: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { _ in if micPhase != .recording { micDown() } }
            .onEnded { _ in micUp() }
    }

    private func micDown() {
        micNote = nil
        switch voice.authorization {
        case .notDetermined:
            // The first press only asks, with voice explained behind the question; recording starts on the
            // next hold, once allowed.
            askFocused = false
            voiceAskOpen = true
            return
        case .authorized:
            guard voice.canUseVoice else {
                micNote = voice.statusMessage ?? "On-device speech is not available for this language, so voice stays off rather than sending audio anywhere."
                return
            }
        default:
            micNote = "Voice needs Microphone and Speech Recognition, both on this phone. Allow them in Settings, or type instead."
            return
        }
        askFocused = false
        micStartedAt = Date()
        withAnimation(NoopMotion.enterShort) { micPhase = .recording }
        voice.startTranscribing { _ in }
    }

    private func askForVoice() {
        voice.requestAuthorization { state in
            voiceAskOpen = false
            if state != .authorized {
                micNote = "Voice needs Microphone and Speech Recognition, both on this phone. Allow them in Settings, or type instead."
            }
        }
    }

    private func micUp() {
        guard micPhase == .recording, let started = micStartedAt else { return }
        micStartedAt = nil
        // Under 0.7 s is a tap, not a question: nothing could have been heard.
        if Date().timeIntervalSince(started) < 0.7 {
            voice.stopTranscribing { _ in }
            withAnimation(NoopMotion.enterShort) { micPhase = .unclear }
            return
        }
        withAnimation(NoopMotion.enterShort) { micPhase = .transcribing }
        voice.stopTranscribing { text in
            let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty else {
                withAnimation(NoopMotion.enterShort) { micPhase = .unclear }
                return
            }
            micPhase = .idle
            draft.text = clean
            sendQuestion()
        }
    }

    private func micCancel() {
        micStartedAt = nil
        voice.stopTranscribing { _ in }
        withAnimation(NoopMotion.enterShort) { micPhase = .idle }
    }

    private var micRecordingBar: some View {
        HStack(spacing: 11) {
            Button("Cancel", action: micCancel)
                .font(NoopHTMLFont.sans(11.5, weight: .semibold))
                .foregroundStyle(Color(hex: 0xC6CEC9))
                .buttonStyle(NoopPlainHitStyle())
            // Waveform and clock tick together off the same clock as the HTML's 100 ms interval.
            NoopAnimatedTimeline(minimumInterval: 0.1) { timeline in
                let ms = (micStartedAt.map { timeline.date.timeIntervalSince($0) } ?? 0) * 1000
                HStack(spacing: 11) {
                    HStack(spacing: 3) {
                        ForEach(0..<20, id: \.self) { i in
                            let seed = abs(sin(Double(i) * 12.9898 + 4.1))
                            let h = 4 + abs(sin(Double(i) * 0.8 + ms / 150)) * (7 + seed * 15)
                            RoundedRectangle(cornerRadius: 2, style: .continuous)
                                .fill(Color(hex: 0xC9D0EE))
                                .frame(width: 3, height: h.rounded())
                                .opacity(0.45 + (h / 26) * 0.5)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 28)
                    Text(String(format: "%.1fs".noopLocalized, locale: AppLanguage.activeLocale, ms / 1000))
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(Color(hex: 0xDDE3F6))
                }
            }
            NoopSveaMicGlyph(color: Color(hex: 0x0C1024))
                .frame(width: 40, height: 40)
                .background(NoopHTMLColor.night, in: Circle())
                .padding(.vertical, -3)
                .gesture(holdToSpeak)
        }
        .padding(.leading, 15)
        .padding(.trailing, 9)
        .padding(.vertical, 9)
        .background(NoopHTMLColor.night.opacity(0.18), in: RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous))
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous).stroke(NoopHTMLColor.night.opacity(0.5), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.45), radius: 13, y: 8)
    }

    private var micTranscribingBar: some View {
        HStack(spacing: 12) {
            Text(voice.partialTranscript.isEmpty ? " " : voice.partialTranscript)
                .font(NoopHTMLFont.sans(13))
                .foregroundStyle(Color(hex: 0xC6CEC9))
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            ProgressView()
                .tint(Color(hex: 0xA9B4E0))
                .controlSize(.small)
        }
        .padding(.horizontal, NoopSpace.cardPadding)
        .padding(.vertical, 13)
        .background(Color(hex: 0x171C1A, alpha: 0.92), in: RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous))
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous).stroke(Color.white.opacity(0.10), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.45), radius: 13, y: 8)
    }

    private var micUnclearCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("I did not catch that.")
                .font(NoopHTMLFont.sans(13.5))
                .foregroundStyle(NoopHTMLColor.ink)
            Text("Nothing came through clearly enough to be a question. Hold the mic down while you speak — a tap is too short to hear anything.")
                .font(NoopHTMLFont.sans(11.5))
                .foregroundStyle(Color(hex: 0x8B958F))
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 7) {
                Text("Hold to speak")
                    .font(NoopHTMLFont.sans(12.5, weight: .semibold))
                    .foregroundStyle(Color(hex: 0x0C1024))
                    .frame(maxWidth: .infinity).frame(minHeight: 42)
                    .background(NoopHTMLColor.night, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .gesture(holdToSpeak)
                Button(action: micCancel) {
                    Text("Type it instead")
                        .font(NoopHTMLFont.sans(12.5, weight: .semibold))
                        .foregroundStyle(Color(hex: 0xC6CEC9))
                        .frame(maxWidth: .infinity).frame(minHeight: 42)
                        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.white.opacity(0.1), lineWidth: 0.5))
                }
                .buttonStyle(NoopPlainHitStyle())
            }
        }
        .padding(.horizontal, NoopSpace.cardPadding)
        .padding(.top, 15)
        .padding(.bottom, 16)
        .background(Color(hex: 0x171C1A, alpha: 0.94), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(Color.white.opacity(0.12), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.45), radius: 13, y: 8)
    }

    // MARK: Measured conversation (production)

    /// Today's brief, if the engine wrote one: the newest brief-origin message dated today.
    private var todaysBrief: ChatMessage? {
        coach.messages.last { $0.origin == .brief && Calendar.current.isDateInToday($0.date) }
    }

    /// The brief's paragraphs without the heading the engine files it under.
    private static func paragraphs(_ text: String) -> [String] {
        var body = text
        if body.hasPrefix(AICoachEngine.briefHeading) {
            body = String(body.dropFirst(AICoachEngine.briefHeading.count))
        }
        return body.components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    /// What scrolled off the front of a long chat: folded behind one button, read-only once shown.
    @ViewBuilder
    private var earlierMessages: some View {
        let earlier = (coach.activeConversation?.earlierMessages ?? []).filter { !$0.text.isEmpty }
        if !earlier.isEmpty {
            if earlierShownFor == coach.activeConversationID {
                ForEach(earlier) { message in
                    if message.role == .user {
                        Self.liveUserBubble(message.text)
                    } else {
                        Self.liveGeneratedCard(Self.paragraphs(message.text))
                    }
                }
            } else {
                Button("Show earlier messages") { earlierShownFor = coach.activeConversationID }
                    .font(NoopHTMLFont.sans(11.5, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.inkSoft)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .buttonStyle(NoopHTMLPressStyle())
            }
        }
    }

    @ViewBuilder
    private var liveConversation: some View {
        VStack(alignment: .leading, spacing: 10) {
            if coach.proactiveLevel == .off || todaysBrief != nil {
                liveBriefCard
            }
            earlierMessages
            ForEach(Array(shownMessages[..<turnStart])) { messageRow($0) }
            VStack(alignment: .leading, spacing: 10) {
                // The question just sent is first here: it grows out of the typing bar.
                ForEach(Array(shownMessages[turnStart...])) { messageRow($0, launch: launch) }
                NoopSveaPlanCard()
                ForEach(coach.pendingWrites) { write in
                    NoopSveaPendingWriteCard(write: write)
                }
                if coach.activeConversation?.isUnsaved == true {
                    if coach.messages.isEmpty {
                        // An empty chat says what it is before anything is typed into it.
                        VStack(spacing: 6) {
                            Image(systemName: "eye.slash")
                                .font(.system(size: 22, weight: .regular))
                                .foregroundStyle(NoopHTMLColor.inkSoft)
                            Text("Ghost chat")
                                .font(NoopHTMLFont.sans(15, weight: .semibold))
                                .foregroundStyle(NoopHTMLColor.ink)
                            Text("\(ghostGoes) Nothing is kept from it.")
                                .font(NoopHTMLFont.sans(12))
                                .foregroundStyle(NoopHTMLColor.copy)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 18)
                    } else {
                        Text("Ghost chat. \(ghostGoes)")
                            .font(NoopHTMLFont.sans(11))
                            .foregroundStyle(NoopQuietInk())
                            .frame(maxWidth: .infinity, alignment: .center)
                    }
                }
                // A provider that does not stream sends nothing until it is done: her card waits with the dots.
                if coach.sending, coach.messages.last?.role != .assistant {
                    Self.liveGeneratedCard([], writing: true)
                }
                if let error = coach.errorText {
                    Text(error.noopLocalized)
                        .font(NoopHTMLFont.sans(12.5))
                        .foregroundStyle(NoopHTMLColor.copy)
                        .noopSveaLineBox(fontSize: 12.5, ratio: 1.55)
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Color.white.opacity(0.10), lineWidth: 0.5))
                }
            }
            // Where the chat ends: off screen, it brings up the arrow that scrolls back down.
            Color.clear
                .frame(height: 1)
                .id(Self.bottomMarker)
                .background(GeometryReader { proxy in
                    // From the bottom of the chat's visible area, above the ask bar.
                    let visible = proxy.bounds(of: .scrollView)?.height ?? 0
                    Color.clear.onChange(of: proxy.frame(in: .scrollView).minY - visible, initial: true) { _, y in
                        endDistance = y + chatBottomInset
                        let below = endDistance > 40
                        if below != endBelow { endBelow = below }
                    }
                })
        }
    }

    /// One message in the chat: your question, her chart, or her reply with its steps, thumbs and follow-ups.
    @ViewBuilder
    private func messageRow(_ message: ChatMessage, launch: NoopSveaSendLaunch? = nil) -> some View {
        if message.role == .user {
            MessageRow(message: message, writing: false, toolNames: [],
                       canEdit: !coach.sending && message.id == coach.messages.last(where: { $0.role == .user })?.id,
                       canRetry: false, canThinkHarder: false, navigation: navigation, launch: launch,
                       edit: {
                           if let text = coach.reclaimLastQuestion() {
                               draft.text = text
                               askFocused = true
                           }
                       })
                .equatable()
        } else if let chart = coach.chartsByMessage[message.id] {
            NoopSveaChartCard(artifact: chart)
        } else {
            let writing = coach.sending && message.id == coach.messages.last?.id
            MessageRow(message: message, writing: writing, toolNames: writing ? coach.liveTools : message.toolsUsed,
                       canEdit: false,
                       canRetry: !coach.sending && message.id == coach.messages.last(where: { $0.role == .assistant })?.id
                           && coach.messages.contains(where: { $0.role == .user }),
                       canThinkHarder: coach.hasDeepAnalysisModel, navigation: navigation)
                .equatable()
        }
    }

    /// One message as a row of its own, from values only, so the chat skips it while it stays the same: each
    /// streamed token re-split and rebuilt every message in the chat, now only the reply being written
    /// (9 Dec 2026). `navigation`, `launch` and `edit` are left out of the comparison: they do not change
    /// what it shows.
    private struct MessageRow: View, Equatable {
        let message: ChatMessage
        /// Her reply still being written: the dots show, and it has no menu yet.
        let writing: Bool
        let toolNames: [String]
        /// Your latest question, with nothing being written: it can be taken back to change it.
        let canEdit: Bool
        /// Her last answer to a question, with nothing being written: it can be asked again.
        let canRetry: Bool
        let canThinkHarder: Bool
        var navigation: NoopNavigation
        /// Only for a row of the turn in progress: where its question was typed.
        var launch: NoopSveaSendLaunch? = nil
        var edit: () -> Void = {}
        @Environment(AICoachEngine.self) private var coach

        static func == (a: Self, b: Self) -> Bool {
            a.message == b.message && a.writing == b.writing && a.toolNames == b.toolNames
                && a.canEdit == b.canEdit && a.canRetry == b.canRetry && a.canThinkHarder == b.canThinkHarder
        }

        var body: some View {
            if message.role == .user {
                VStack(alignment: .trailing, spacing: 4) {
                    NoopSveaCoach.liveUserBubble(message.text, launch: launch)
                        .contextMenu { userMenu }
                    if let attachment = message.attachment {
                        Label(String(localized: "With what \(attachment) shows"), systemImage: "rectangle.on.rectangle")
                            .font(NoopHTMLFont.sans(11))
                            .foregroundStyle(NoopQuietInk())
                            .padding(.trailing, 4)
                    }
                }
            } else {
                VStack(alignment: .trailing, spacing: 4) {
                    NoopSveaToolSteps(toolNames: toolNames, live: writing)
                    NoopSveaCoach.liveGeneratedCard(NoopSveaCoach.paragraphs(writing ? CoachFollowUps.visible(message.text) : message.text),
                                                    writing: writing)
                        .contextMenu { if !writing { replyMenu } }
                    if !message.memoryWrites.isEmpty {
                        NoopSveaSavedToMemory(factIDs: message.memoryWrites, navigation: navigation)
                    }
                }
            }
        }

        // MARK: Long press

        /// Your own question: copy it, or take the last one back to change it (it and her answer go).
        @ViewBuilder
        private var userMenu: some View {
            Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = message.text }
            if canEdit {
                Button("Edit", systemImage: "pencil") { edit() }
            }
        }

        /// Her reply: copy or share it, or ask again for her last one.
        @ViewBuilder
        private var replyMenu: some View {
            let text = CoachReplyMarkdown.plain(message.text)
            Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = text }
            // Only an answer to a question can be asked again; a note opened as a chat has none.
            if canRetry {
                Button("Try again", systemImage: "arrow.clockwise") { coach.regenerate() }
                if canThinkHarder {
                    Button("Think harder", systemImage: "brain") { coach.regenerateDeeply() }
                }
            }
            ShareLink(item: text) { Label("Share", systemImage: "square.and.arrow.up") }
        }
    }


    /// The prototype's brief card over the real brief. The "Grounded in — measured" tiles need the
    /// figures the brief read, which the engine does not store beside it, so they are left out.
    private var liveBriefCard: some View {
        let off = coach.proactiveLevel == .off
        let fmt = AppClock.hourMinuteFormatter()
        return NoopSveaGradientCard(
            tint: NoopHTMLColor.night, startOpacity: 0.14, endOpacity: 0.03, angle: 160,
            borderOpacity: 0.30, radius: 26, horizontalPadding: 16, topPadding: 16, bottomPadding: 15
        ) {
            VStack(alignment: .leading, spacing: 11) {
                HStack(spacing: 8) {
                    NoopSveaEyebrow(off ? "Proactive briefs · paused"
                                    : String(localized: "Today's brief · \(todaysBrief.map { fmt.string(from: $0.date) } ?? "")"),
                                    size: 9.5, color: Color(hex: 0xC9D0EE))
                        .fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 0)
                    Text(off ? "PAUSED" : "WRITTEN")
                        .font(NoopHTMLFont.sans(9, weight: .semibold))
                        .noopCapsTracking(1.08)
                        .foregroundStyle(Color(hex: 0xA9B4E0))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(NoopHTMLColor.night.opacity(0.45), lineWidth: 0.5))
                }
                ForEach(off
                        ? ["Proactive briefs are paused while Speaks first is set to Never. You can still ask a question below."]
                        : Self.paragraphs(todaysBrief?.text ?? ""), id: \.self) { paragraph in
                    NoopSveaReplyText(text: paragraph, size: 17, ratio: 1.25, color: Color(hex: 0xDCE3E0))
                }
            }
        }
    }

    /// Her reply as a run of short bubbles, as a person texts. Paragraphs become bubbles and a long one splits at its
    /// sentences; a list stays with the line that
    /// leads into it, a title with its text. Only the last bubble has the small corner, as a run of messages does.
    private static func liveGeneratedCard(_ lines: [String], writing: Bool = false) -> some View {
        let groups = Self.bubbleGroups(lines)
        // 2 pt between bubbles of one run, as iMessage's.
        return VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(groups.enumerated()), id: \.offset) { index, group in
                replyBubble(group, last: index == groups.count - 1, writing: writing && index == groups.count - 1)
            }
            if groups.isEmpty, writing { replyBubble([], last: true, writing: true) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private static func bubbleGroups(_ lines: [String]) -> [[String]] {
        var groups: [[String]] = []
        for line in lines.flatMap(textChunks) {
            let isList = line.hasPrefix("- ") || line.hasPrefix("• ") || line.hasPrefix("* ")
                || line.first.map { $0.isNumber && line.dropFirst().hasPrefix(".") } == true
            // A bold heading alone (a note's title) stays in the bubble of the text under it.
            let afterHeading = groups.last.map { $0.count == 1 && $0[0].hasPrefix("**") && $0[0].hasSuffix("**") } ?? false
            if isList || afterHeading, !groups.isEmpty { groups[groups.count - 1].append(line) } else { groups.append([line]) }
        }
        return groups
    }

    /// A paragraph of more than two sentences, or a long one, as chunks of one or two sentences, each a bubble
    /// of two or three lines. Lists, headings and tables stay whole.
    private static func textChunks(_ paragraph: String) -> [String] {
        // Only a list item, heading or table row stays whole: a paragraph that leads with a figure ("72%…") or
        // bold ("**Sleep** was…") is plain text and splits.
        let isList = paragraph.hasPrefix("- ") || paragraph.hasPrefix("• ") || paragraph.hasPrefix("* ")
            || paragraph.range(of: #"^\d+[.)]\s"#, options: .regularExpression) != nil
        let isBlock = paragraph.hasPrefix("#") || paragraph.hasPrefix("|")
        guard !isList, !isBlock, paragraph.count > 120 else { return [paragraph] }
        var sentences: [String] = []
        paragraph.enumerateSubstrings(in: paragraph.startIndex..., options: .bySentences) { sentence, _, _, _ in
            if let sentence = sentence?.trimmingCharacters(in: .whitespacesAndNewlines), !sentence.isEmpty {
                sentences.append(sentence)
            }
        }
        guard sentences.count > 1 else { return [paragraph] }
        var chunks: [String] = []
        var current = ""
        var inCurrent = 0
        for sentence in sentences {
            // Bold that opened in this chunk and has not closed yet keeps the next sentence with it.
            let boldOpen = current.components(separatedBy: "**").count % 2 == 0
            if !current.isEmpty, !boldOpen, inCurrent >= 2 || current.count + sentence.count > 140 {
                chunks.append(current)
                current = ""
                inCurrent = 0
            }
            current += current.isEmpty ? sentence : " " + sentence
            inCurrent += 1
        }
        if !current.isEmpty { chunks.append(current) }
        return chunks
    }

    /// Her bubbles: iMessage's received grey, flat, with no rim or glow.
    private static let herBubble = Color(uiColor: .systemGray5)
    /// Your bubbles: one flat indigo, from the middle of `yourColour`.
    private static let yourBubble = NoopHTMLColor.nightDeep

    private static func replyBubble(_ lines: [String], last: Bool, writing: Bool) -> some View {
        // iMessage's measures: system Body text, 12 by 7 pt padding, so one line is a 36 pt
        // pill; at most 75% of the chat wide; a tail on the last bubble of a run.
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    NoopSveaReplyText(text: line, size: 17, ratio: 1.25, color: NoopHTMLColor.ink, systemBody: true)
                }
                if writing { NoopSveaTypingDots() }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(NoopSveaBubbleShape(tail: last, trailing: false).fill(Self.herBubble))
            Spacer(minLength: 0)
        }
        .containerRelativeFrame(.horizontal, alignment: .leading) { width, _ in width * bubbleShare }
    }

    /// The share of the chat's width a bubble may take.
    private static let bubbleShare: CGFloat = 0.75

    /// The note that used to sit under every chat, on request.
    private var aboutSheet: some View {
        VStack(alignment: .leading, spacing: NoopSpace.m) {
            NoopSheetHeader(title: "About these answers") { aboutOpen = false }
            Text("Everything periwinkle on this screen was generated. Everything in a bordered tile with a monospace figure was measured on your wrist. The app will never mix those two into one sentence.")
                .font(NoopHTMLFont.sans(NoopType.footnote))
                .foregroundStyle(NoopHTMLColor.copy)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, NoopSpace.l)
        .padding(.top, NoopSpace.l)
        .noopSheet()
        .presentationDetents([.height(220)])
    }

    private static func liveUserBubble(_ text: String, launch: NoopSveaSendLaunch? = nil) -> some View {
        HStack {
            Spacer(minLength: 0)
            Text(text.noopLocalized)
                // The system Body style, as iMessage's bubbles.
                .font(.body)
                // Your words in a deeper cut of Svea's colour, white on it; the flat lavender
                // read as dead.
                .foregroundStyle(.white)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(NoopSveaBubbleShape(tail: true, trailing: true).fill(Self.yourBubble))
                .modifier(NoopSveaGrowFromField(text: text, launch: launch))
                .containerRelativeFrame(.horizontal, alignment: .trailing) { width, _ in width * bubbleShare }
        }
    }

    private var brief: [String] {
        // Speaks first set to Never: no brief, she answers when asked.
        if coach.proactiveLevel == .off {
            return [
                "No brief this morning. Speaks first is set to Never, so nothing was fetched and no request left the phone — ask below and it answers."
            ]
        }
        return [
            "You slept 7h 12m against a need of 7h 05m, and your variability has come up for the fourth night running. That is the pattern that has preceded your easier sessions all year.",
            "Nothing in the last three days argues for a hard effort, and nothing argues against a moderate one. If you want a session today, this is a good day for the kind you can hold a conversation through.",
            "One thing worth naming: bedtime drifted 40 minutes later across the week. It has not cost you yet, and it is the one lever you have before it does."
        ]
    }

    private struct Source {
        let label: String
        let value: String
        let grant: SveaDataGrant
    }

    private var allSources: [Source] {
        [
            .init(label: "Sleep", value: "7h 12m", grant: .sleep),
            .init(label: "HRV", value: "68 ms", grant: .vitals),
            .init(label: "Resting HR", value: "52 bpm", grant: .vitals),
            .init(label: "Journal", value: "3 entries", grant: .journal),
            .init(label: "Body age", value: "34 yr", grant: .ages)
        ]
    }

    private var sources: [Source] {
        let grants = SveaDataGrants.load()
        return allSources.filter { grants.allows($0.grant) }
    }

    private func suggestion(_ label: String, kind: String) -> some View {
        let selected = asked == label
        return Button { beginAnswer(label, kind: kind) } label: {
            Text(label.noopLocalized)
                .font(NoopHTMLFont.sans(12, weight: .semibold))
                .foregroundStyle(selected ? Color(hex: 0xDDE3F6) : NoopHTMLColor.inkSoft)
                .lineLimit(1).minimumScaleFactor(0.85)
                .padding(.horizontal, 13)
                .frame(minHeight: 35)
                .background(
                    selected ? NoopHTMLColor.night.opacity(0.20) : Color(hex: 0x171C1A, alpha: 0.90),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                )
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(selected ? NoopHTMLColor.night.opacity(0.50) : Color.white.opacity(0.10), lineWidth: 0.5)
                )
        }
        .buttonStyle(NoopHTMLPressStyle())
    }

    private func sendQuestion() {
        let clean = draft.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        launch.arm(clean)
        draft.text = ""
        askFocused = false
        ask(clean)
    }

    /// Every question goes out here, in the chosen mode, through the engine's own task so Stop can end it.
    private func ask(_ text: String) {
        guard !coach.sending else { return }
        askFocused = false
        if thinking { coach.sendThinking(text) } else if coach.hasDeepAnalysisModel { coach.sendFast(text) } else { coach.startSend(text) }
    }

    private func beginAnswer(_ prompt: String, kind: String) {
        withAnimation(NoopMotion.enter) {
            asked = prompt
            answerKind = "streaming"
        }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(1_500))
            guard asked == prompt else { return }
            answerKind = kind
        }
    }

}

enum NoopSveaMicPhase { case idle, recording, transcribing, unclear }

/// The HTML's mic path (M12 4.2 … v3.1) on its 24 pt grid, stroked.
struct NoopSveaMicGlyph: View {
    let color: Color

    var body: some View {
        Canvas { context, size in
            let k = min(size.width, size.height) / 24
            let ox = (size.width - 24 * k) / 2, oy = (size.height - 24 * k) / 2
            func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: ox + x * k, y: oy + y * k) }
            var path = Path()
            path.addRoundedRect(in: CGRect(origin: p(9.4, 4.2), size: CGSize(width: 5.2 * k, height: 9.7 * k)),
                                cornerSize: CGSize(width: 2.6 * k, height: 2.6 * k))
            path.move(to: p(6.6, 11.3))
            path.addQuadCurve(to: p(17.4, 11.3), control: p(12, 22.1))
            path.move(to: p(12, 16.7))
            path.addLine(to: p(12, 19.8))
            context.stroke(path, with: .color(color),
                           style: StrokeStyle(lineWidth: 1.7, lineCap: .round, lineJoin: .round))
        }
        .frame(width: 17, height: 17)
    }
}


/// Three dots that breathe in turn while Svea writes; still dots with Reduce Motion.
struct NoopSveaTypingDots: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        NoopAnimatedTimeline(minimumInterval: 1 / 30) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            HStack(spacing: 5) {
                ForEach(0..<3, id: \.self) { i in
                    let wave = reduceMotion ? 0.5 : (sin(t * 4.2 - Double(i) * 0.9) + 1) / 2
                    Circle()
                        .fill(NoopHTMLColor.night)
                        .frame(width: 6, height: 6)
                        .opacity(0.35 + 0.65 * wave)
                        .offset(y: -2.5 * wave)
                }
            }
            .frame(height: 12)
        }
        .accessibilityLabel("The coach is writing")
    }
}

/// What is being typed to Svea. Observed only by the typing bar's own views.
@Observable final class NoopSveaDraft {
    var text = ""
}

/// Where a question was typed, for its bubble to grow out of. A plain class: nothing observes it.
final class NoopSveaSendLaunch {
    /// The typing bar's field on screen, now.
    var field = CGRect.zero
    private var armed: (text: String, field: CGRect)?

    /// Holds the field's place as Send is tapped, before the keyboard falls.
    func arm(_ text: String) {
        armed = field.isEmpty ? nil : (text, field)
    }

    /// The field the question left from, until its bubble has taken it.
    func place(of text: String) -> CGRect? {
        armed?.text == text ? armed?.field : nil
    }

    func clear() { armed = nil }
}

/// Your question starts where you typed it, its words on the field's own, and rides up to its place in the chat
/// (S30). With Reduce Motion, and for every other bubble, it is simply there.
private struct NoopSveaGrowFromField: ViewModifier {
    let text: String
    let launch: NoopSveaSendLaunch?
    @State private var landed = false

    func body(content: Content) -> some View {
        let from = landed || UIAccessibility.isReduceMotionEnabled ? nil : launch?.place(of: text)
        content
            .visualEffect { bubble, proxy in
                // The field pads its words by 16 and 9 pt, the bubble by 12 and 7.
                let own = from == nil ? CGRect.zero : proxy.frame(in: .global)
                return bubble
                    .scaleEffect(from == nil ? 1 : 0.92, anchor: .bottomLeading)
                    .offset(x: from.map { $0.minX + 4 - own.minX } ?? 0,
                            y: from.map { $0.maxY - 2 - own.maxY } ?? 0)
            }
            .onAppear {
                guard let launch else { return }
                noopWithAnimation(launch.place(of: text) == nil ? nil : NoopMotion.glide) { landed = true }
                launch.clear()
            }
    }
}

/// The typing bar's text field: the only view a keystroke redraws. It grows upward to five lines and then
/// scrolls, and return starts a new line; the send button sends, as in iMessage.
private struct NoopSveaDraftField: View {
    @Bindable var draft: NoopSveaDraft
    var focused: FocusState<Bool>.Binding
    let prompt: String

    var body: some View {
        // The placeholder in the system's secondary grey, as iMessage's, not the dim tertiary.
        TextField(text: $draft.text, prompt: Text(prompt).foregroundColor(Color(uiColor: .secondaryLabel)), axis: .vertical) {}
            .lineLimit(1...5)
            .focused(focused)
            // The system Body style, as iMessage's typing bar.
            .font(.body)
            .foregroundStyle(NoopHTMLColor.ink)
            .tint(NoopHTMLColor.night)
            .textInputAutocapitalization(.sentences)
            // One line fills the 40 pt field.
            .padding(.vertical, 9)
    }
}

/// The field's one button: the mic while it is empty (when voice works here), otherwise send, dim until there
/// is something to send.
private struct NoopSveaFieldAction<Mic: View>: View {
    let draft: NoopSveaDraft
    let fill: LinearGradient
    let voice: Bool
    let send: () -> Void
    @ViewBuilder let mic: Mic

    var body: some View {
        let empty = draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        Group {
            if empty, voice {
                mic.transition(.scale(scale: 0.6).combined(with: .opacity))
            } else {
                Button(action: send) {
                    NoopSveaSendArrow(color: .white)
                        .frame(width: 13, height: 13)
                        .frame(width: 32, height: 32)
                        .background(fill, in: Circle())
                }
                .buttonStyle(NoopHTMLPressStyle())
                .disabled(empty)
                .opacity(empty ? 0.35 : 1)
                .transition(.scale(scale: 0.6).combined(with: .opacity))
                .accessibilityLabel("Send")
            }
        }
        .animation(NoopMotion.fadeShort, value: empty)
    }
}

/// Liquid Glass that stretches and catches the light under the finger on iOS 26, as the app's close discs;
/// the frosted look before it.
private struct NoopSveaGlass<S: Shape>: ViewModifier {
    let shape: S

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.glassEffect(.regular.interactive(), in: shape)
        } else {
            content
                .background(Color(hex: 0x171C1A, alpha: 0.72), in: shape)
                .background(.ultraThinMaterial, in: shape)
                .overlay(shape.stroke(Color.white.opacity(0.10), lineWidth: 0.5))
        }
    }
}

/// A message bubble: 18 pt continuous corners (a one-line bubble is a pill) and, on the last of a run, a
/// small tail curling out of the bottom corner on the sender's side, as iMessage draws it.
private struct NoopSveaBubbleShape: Shape {
    let tail: Bool
    let trailing: Bool

    func path(in rect: CGRect) -> Path {
        let body = Path(roundedRect: rect, cornerRadius: min(18, rect.height / 2), style: .continuous)
        guard tail else { return body }
        // Drawn for the leading side, then mirrored for yours.
        let x = rect.minX, y = rect.maxY
        var curl = Path()
        curl.move(to: CGPoint(x: x, y: y - 12))
        curl.addQuadCurve(to: CGPoint(x: x - 5, y: y), control: CGPoint(x: x, y: y - 3))
        curl.addQuadCurve(to: CGPoint(x: x + 10, y: y - 4), control: CGPoint(x: x + 3, y: y + 0.5))
        curl.addLine(to: CGPoint(x: x + 10, y: y - 12))
        curl.closeSubpath()
        if trailing {
            curl = curl.applying(CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: rect.minX + rect.maxX, ty: 0))
        }
        return body.union(curl)
    }
}

/// The header's room and the typing bar. From iOS 26 they are `safeAreaBar`s with the soft scroll edge, set
/// by name: built with the iOS 27 SDK the automatic style resolves to a hard edge. Before, the bar floats over.
private struct NoopSveaChatBars<Top: View, Bottom: View>: ViewModifier {
    @ViewBuilder let top: Top
    @ViewBuilder let bottom: Bottom

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content
                .safeAreaBar(edge: .top, spacing: 0) { top }
                .safeAreaBar(edge: .bottom, spacing: 0) { bottom }
                .scrollEdgeEffectStyle(.soft, for: [.top, .bottom])
        } else {
            content
                .overlay(alignment: .top) { top }
                .overlay(alignment: .bottom) { bottom }
        }
    }
}
