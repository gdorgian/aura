#if os(iOS)
import SwiftUI
import UserNotifications
import WhoopStore

/// Svea's note on Today: one card under the rings, written
/// again at the day's moments (morning, after a workout, evening, before bed). Tapping it opens a chat that
/// starts with the note. It replaces the check-in she used to post into the chat when it opened.
enum SveaTodayMoment: String {
    case morning, midday, workout, target, summary, windDown

    init?(key: String) {
        guard let raw = key.split(separator: ".").first, let moment = SveaTodayMoment(rawValue: String(raw)) else { return nil }
        self = moment
    }
}

/// Today's notes only, newest last. A note from an earlier day is dropped on load.
@MainActor
@Observable
final class SveaTodayNotes {
    static let shared = SveaTodayNotes()
    private static let key = "svea.todayNotes"

    private(set) var notes: [SveaPageNote]

    init(defaults: UserDefaults = .standard) {
        let all = defaults.data(forKey: Self.key)
            .flatMap { try? JSONDecoder().decode([SveaPageNote].self, from: $0) } ?? []
        notes = all.filter { Calendar.current.isDateInToday($0.writtenAt) }
    }

    func has(_ key: String) -> Bool { notes.contains { $0.page == key } }

    /// "Tell me at these moments" in Svea's settings: off until switched on.
    static let notifyKey = "noop.svea.momentNotifications"

    /// A new moment's note as a notification, when the wearer asked for them. One per moment a day.
    static func notify(_ note: SveaPageNote, defaults: UserDefaults = .standard) {
        guard defaults.bool(forKey: notifyKey) else { return }
        // The plain "Strain target reached" alert already buzzes for this moment: one notification, not two.
        if note.page == SveaTodayMoment.target.rawValue, defaults.bool(forKey: "behavior.strainTargetNudge") { return }
        let content = UNMutableNotificationContent()
        content.title = note.title
        content.body = note.text.replacingOccurrences(of: "**", with: "")
        content.sound = .default
        content.opens("svea-note", item: note.page)
        let day = Repository.localDayKey(note.writtenAt)
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "svea-moment-\(day)-\(note.page)",
                                                                     content: content, trigger: nil))
    }

    func save(_ note: SveaPageNote, defaults: UserDefaults = .standard) {
        notes = notes.filter { $0.page != note.page && Calendar.current.isDateInToday($0.writtenAt) } + [note]
        if let data = try? JSONEncoder().encode(notes) { defaults.set(data, forKey: Self.key) }
    }

    func clear(defaults: UserDefaults = .standard) {
        notes = []
        defaults.removeObject(forKey: Self.key)
    }
}

extension AICoachEngine {
    /// Write the moment that is due now, if any and not written yet. Quiet and best-effort, like the page notes.
    func writeTodayNoteIfDue(repo: Repository, day: NoopDayRecord, now: Date = Date()) async {
        guard proactiveLevel != .off, CoachBriefScheduler.coachMasterEnabled, dataConsent, isConfigured else { return }
        let grants = SveaDataGrants.load()
        guard !grants.allowed.isEmpty, let due = await todayMomentDue(repo: repo, day: day, grants: grants, now: now),
              !SveaTodayNotes.shared.has(due.key) else { return }
        var figures = await todayFigures(repo: repo, grants: grants)
        guard !figures.isEmpty else { return }
        if due.key == "morning", let night = day.rest.latest {
            let answers = await lastNightAnswers(repo: repo, night: night, rings: day.rings, grants: grants)
            if !answers.isEmpty { figures += "\n\n" + answers }
        }
        let system = Self.todayNoteSystem(emoji: allowEmoji, persona: persona) + "\n\n" + languageClause
        var user = "It is \(now.formatted(date: .omitted, time: .shortened)). \(due.ask)\n\nToday so far:\n\(figures)"
        // The on-device model keeps its own instructions and reads the end of what it is given: the format
        // and the limits go last in the message, or it never writes a note.
        if provider == .appleOnDevice { user += "\n\n" + system }
        guard let raw = await sendCheap(system: system, user: user),
              let parsed = Self.parseTodayNote(raw, page: due.key) else { return }
        let note = SveaPageNote(page: due.key, title: parsed.title, text: parsed.text,
                                followUps: parsed.followUps, writtenAt: now, figures: figures, detail: parsed.detail)
        SveaTodayNotes.shared.save(note)
        SveaTodayNotes.notify(note)
    }

    /// The moment due now: a workout that ended in the last three hours first, then before bed, the
    /// evening, midday, and the morning once last night is in.
    private func todayMomentDue(repo: Repository, day: NoopDayRecord, grants: SveaDataGrants,
                                now: Date) async -> (key: String, ask: String)? {
        let calendar = Calendar.current
        let minute = calendar.component(.hour, from: now) * 60 + calendar.component(.minute, from: now)
        if grants.allows(.effort),
           let workout = await repo.workoutRows(days: 1).first(where: { row in
               let end = Date(timeIntervalSince1970: TimeInterval(row.endTs))
               return calendar.isDateInToday(end) && now.timeIntervalSince(end) < 3 * 3600 && end <= now
           }) {
            let minutes = Int(((workout.durationS ?? Double(workout.endTs - workout.startTs)) / 60).rounded())
            let effort = workout.strain.map { String(format: ", effort %.1f", $0) } ?? ""
            let hr = workout.avgHr.map { ", average heart rate \($0) bpm" } ?? ""
            return ("workout.\(workout.startTs)",
                    "They just finished a workout: \(workout.sport), \(minutes) min\(effort)\(hr). Say how it went "
                    + "against their usual and what helps next (food, rest, the rest of the day).")
        }
        // Today's effort target just reached: once a day, the first time it is.
        if grants.allows(.effort), let strain = day.rings.strain, let target = day.rings.strainTarget,
           strain / 100 >= target.lowerBound, !SveaTodayNotes.shared.has(SveaTodayMoment.target.rawValue) {
            return (SveaTodayMoment.target.rawValue,
                    "They just reached today's effort target: effort \(Int(strain.rounded()))% against a target of "
                    + "\(Int((target.lowerBound * 100).rounded()))–\(Int((target.upperBound * 100).rounded()))%. "
                    + "Say what reaching it means for the rest of today and tonight, and whether to ease off or keep going.")
        }
        let bed = NoopTodayTileSheet.bedtimePlan(day: day)?.bed ?? 23 * 60
        let untilBed = ((bed - minute) % 1440 + 1440) % 1440
        if untilBed <= 90 || untilBed > 1440 - 120 {
            let time = calendar.date(bySettingHour: bed / 60, minute: bed % 60, second: 0, of: now)?
                .formatted(date: .omitted, time: .shortened) ?? ""
            return ("windDown", "Bedtime is about \(time). Say how today sets up tonight and one thing to do before bed.")
        }
        if minute >= 18 * 60 {
            return ("summary", "It is evening. Sum up the day so far against their usual and give one thing for the evening.")
        }
        if minute >= 12 * 60 {
            return ("midday", "It is the middle of the day. Say how the day is going so far against their usual and give one thing for the afternoon.")
        }
        // The morning waits for the Last night answers, closed or skipped, or two hours after waking.
        if minute >= 4 * 60, minute < 12 * 60, let night = day.rest.latest, calendar.isDateInToday(night.endDate),
           UserDefaults.standard.string(forKey: NoopLastNightSheet.skippedKey) == night.dayKey
            || now.timeIntervalSince(night.endDate) >= 2 * 3600 {
            return ("morning", "It is morning. Say how last night and recovery set up today and give one thing to do today. "
                    + "If they answered about last night, use the answers as the checks below allow.")
        }
        return nil
    }

    /// The Last night answers, each checked against what was measured (`SveaAnswerCheck`). Empty when nothing
    /// was answered or the journal is not shared with her.
    private func lastNightAnswers(repo: Repository, night: NoopRestRecord.Night, rings: NoopRingValues,
                                  grants: SveaDataGrants) async -> String {
        guard grants.allows(.journal) else { return "" }
        let calendar = Calendar.current
        let nightDay = Repository.localDayKey(calendar.date(byAdding: .day, value: -1, to: night.endDate) ?? night.endDate)
        let rows = await repo.logEntries(from: nightDay, to: night.dayKey)
        var m = SveaAnswerCheck.Measured()
        if grants.allows(.sleep) {
            m.sleepScore = night.score
            m.interruptionsMin = night.bed?.interruptionsMin
            if let bed = night.bed?.inBed {
                let food = rows.filter { ($0.item == "meal" || $0.item == "food") && $0.answer != false }
                    .compactMap(\.start).map { Date(timeIntervalSince1970: TimeInterval($0)) }
                    .filter { $0 <= bed && bed.timeIntervalSince($0) < 12 * 3600 }
                m.lastFoodBeforeBedMin = food.max().map { bed.timeIntervalSince($0) / 60 }
            }
        }
        if grants.allows(.vitals) {
            m.recovery = rings.recovery
            let signal = AppModel.shared?.illnessSignal
            m.illness = signal?.level
            m.illnessMessage = signal?.message
            m.illnessSignals = signal?.firedSignals ?? []
        }
        let evening = rows.filter { $0.day == nightDay }
        m.loggedElsewhere = Set(evening.filter { $0.answer != false && $0.source != LogBook.Source.journal.rawValue }.map(\.item))

        var lines: [SveaAnswerCheck.Line] = []
        if let feel = MorningCheckIns.answer(for: night.dayKey)?.feel { lines.append(SveaAnswerCheck.feel(feel, m)) }
        for id in Set(evening.map(\.item)).sorted() {
            guard let item = LogCatalog.item(id: id), item.when == .night, item.kind != .scale,
                  grants.allows(.tender) || !CoachSensitiveJournalPolicy.isSensitive(label: item.name) else { continue }
            let mine = evening.filter { $0.item == id && $0.source == LogBook.Source.journal.rawValue }
            switch NoopJournalPrefs.answer(item, in: mine) {
            case .yes, .count: lines.append(SveaAnswerCheck.answer(item: id, name: item.name, yes: true, m))
            case .no: lines.append(SveaAnswerCheck.answer(item: id, name: item.name, yes: false, m))
            case .none, .score: break
            }
        }
        return SveaAnswerCheck.block(lines)
    }

    /// What she reads for the note: last night, recovery, today's workouts and logs, each only with its grant.
    private func todayFigures(repo: Repository, grants: SveaDataGrants) async -> String {
        var blocks: [String] = []
        blocks.append(await NoopSveaPage.sleep.figures(repo, coach: self))
        blocks.append(await NoopSveaPage.recovery.figures(repo, coach: self))
        if grants.allows(.vitals) { blocks.append(readinessBlock()) }
        if grants.allows(.effort) {
            let workouts = await recentWorkoutsBlock(limit: 3, days: 1)
            if !workouts.hasPrefix("Workout history: none") { blocks.append(workouts) }
        }
        if grants.allows(.journal) {
            let logs = await timelineTool(days: 1)
            if !logs.hasPrefix("Nothing logged") { blocks.append(logs) }
        }
        let plan = grants.allows(.ages) ? SveaAgesPlan.block() : ""
        if !plan.isEmpty { blocks.append(plan) }
        return blocks.filter { !$0.isEmpty }.joined(separator: "\n\n")
    }
}

/// Writes Today's notes as the day moves: after each sync, and every quarter hour for the clock's moments.
/// Draws nothing; the note itself is the top card of Today's stack.
struct NoopSveaTodayNoteWriter: View {
    let day: NoopDayRecord
    @Environment(AICoachEngine.self) private var coach
    @Environment(Repository.self) private var repo
    /// Part of the header's preview in the Add sheet: the page's own writer does the work.
    @Environment(\.noopSurfaceInList) private var preview

    var body: some View {
        Color.clear.frame(height: 0)
            .task(id: repo.refreshSeq) {
                guard !preview else { return }
                try? await Task.sleep(for: .seconds(6))
                while !Task.isCancelled {
                    await coach.writeTodayNoteIfDue(repo: repo, day: day)
                    try? await Task.sleep(for: .seconds(15 * 60))
                }
            }
            // Last night answered or skipped: the morning note is due now, not at the next quarter hour.
            .onReceive(NotificationCenter.default.publisher(for: .noopLastNightClosed)) { _ in
                guard !preview else { return }
                Task { await coach.writeTodayNoteIfDue(repo: repo, day: day) }
            }
    }
}

extension Notification.Name {
    static let noopLastNightClosed = Notification.Name("noop.lastNight.closed")
}

/// The latest note, on top of Today's stack: the plan and the day's other cards wait
/// under it. The day's earlier notes open from its footer.
struct NoopSveaTodayCard: View {
    let note: SveaPageNote
    private let store = SveaTodayNotes.shared
    @State private var listOpen = false

    /// Shown only to someone who let her speak first, with the companion on.
    @MainActor static func latest(coach: AICoachEngine) -> SveaPageNote? {
        guard UserDefaults.standard.bool(forKey: NoopAISwitches.companionKey), coach.proactiveLevel != .off else { return nil }
        return SveaTodayNotes.shared.notes.last
    }

    var body: some View {
        NoopSveaTodayNoteView(note: note, earlier: store.notes.count - 1, showEarlier: { listOpen = true }) { open(note) }
            .sheet(isPresented: $listOpen) {
                NoopSveaTodayNotesList(notes: store.notes.reversed()) { picked in
                    listOpen = false
                    NoopSheetExit.then { open(picked) }
                }
                .presentationDetents([.large])
                .presentationBackground { NoopSheetGround { NoopHTMLColor.canvas } }
                .presentationCornerRadius(32)
                .noopSheetPane()
            }
    }

    private func open(_ note: SveaPageNote) {
        NotificationCenter.default.post(name: .noopOpenSveaNote, object: note,
                                        userInfo: ["origin": String(localized: "Today")])
    }
}

/// One note as a card, a short text from a friend: a bold title led by the note's emoji over a
/// soft glow of Svea's colour, up to three lines never cut with "…" (the one number bold), when it was
/// written and an arrow. Old long notes fade out on their last line. In the stack the card is exactly the stack's height.
struct NoopSveaTodayNoteView: View {
    let note: SveaPageNote
    var earlier = 0
    var showEarlier: () -> Void = {}
    let open: () -> Void
    @Environment(\.noopInStack) private var inStack
    @Environment(\.noopRecipe) private var recipe
    @Environment(\.noopKitMood) private var mood
    @Environment(\.noopStackTime) private var stackTime
    /// Folded in Today's stack, a tap opens the overview instead of the chat.
    @Environment(\.noopStackTap) private var stackTap
    @Environment(\.noopStackOpened) private var stackOpened
    /// The note's font size at the reader's text size. A line is the font's own 1.22 plus the fixed leading
    /// `noopSveaLineBox` adds.
    @ScaledMetric(relativeTo: .subheadline) private var fontSize: CGFloat = NoopType.footnote
    /// The note's whole height and the height it is shown in: the last line fades only when they differ.
    @State private var fullHeight: CGFloat = 0
    @State private var shownHeight: CGFloat = 0
    private static let ratio: CGFloat = 1.45
    private static let tint = Color(hex: 0x5F6FD0)

    var body: some View {
        let title = SveaTodayNoteText.split(note.title)
        let line = fontSize * 1.22 + NoopType.footnote * (Self.ratio - 1.22)
        // Three lines in the stack's 176 pt card; the chat it opens has the rest.
        let lines: CGFloat = 3
        let overflows = fullHeight > shownHeight + 1
        Button(action: stackTap ?? { stackOpened?(); open() }) {
            VStack(alignment: .leading, spacing: 10) {
                // A short verdict led by one emoji, bold, as a coach's note reads.
                Text(verbatim: "\(title.emoji ?? SveaTodayNoteText.defaultEmoji(page: note.page)) \(title.words)")
                    .font(recipe?.figures == .serif ? NoopKitSerif.title(21) : NoopHTMLFont.sans(NoopType.subhead, weight: .bold))
                    .foregroundStyle(inStack ? mood ?? NoopHTMLColor.ink : NoopHTMLColor.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                NoopSveaReplyText(text: note.text, size: NoopType.footnote, ratio: Self.ratio, color: NoopHTMLColor.copy)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { fullHeight = $0 }
                    .frame(maxHeight: line * lines + 1, alignment: .top)
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { shownHeight = $0 }
                    .clipped()
                    // The last line fades out towards its end, as every stack card's message.
                    .mask {
                        VStack(spacing: 0) {
                            Rectangle()
                            HStack(spacing: 0) {
                                Rectangle()
                                LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                                    .frame(width: overflows ? 120 : 0)
                            }
                            .frame(height: line)
                        }
                    }
                Spacer(minLength: 0)
                HStack {
                    // When the card first came to the stack, as every card's foot.
                    Text(verbatim: stackTime ?? NoopStackTime.text(note.writtenAt))
                        .font(NoopHTMLFont.sans(NoopType.caption)).monospacedDigit()
                        .foregroundStyle(.noopCardFaint)
                        .lineLimit(1)
                    if earlier > 0 {
                        Button(action: showEarlier) {
                            // A 44 pt hit area that takes only the line's height in the card.
                            Text("· \(earlier) earlier today")
                                .font(NoopHTMLFont.sans(NoopType.caption))
                                .foregroundStyle(NoopHTMLColor.inkSoft)
                                .padding(.vertical, NoopSpace.m)
                                .contentShape(Rectangle())
                                .padding(.vertical, -NoopSpace.m)
                        }
                        .buttonStyle(NoopHTMLPressStyle())
                    }
                    Spacer()
                    Image(systemName: "arrow.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.inkSoft)
                        .frame(width: 30, height: 30)
                        .background(Color.white.opacity(0.1), in: Circle())
                        .accessibilityHidden(true)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: inStack ? NoopStackLook.height : nil,
                   maxHeight: inStack ? NoopStackLook.height : nil, alignment: .topLeading)
            .background { if recipe?.page.scene != .mountains { NoopCardArtBand(art: .svea(Self.tint), tint: Self.tint) } }
            .background { if let recipe, let coach = recipe.tones.coach { NoopKitSurface(recipe: recipe, tint: coach) } }
            .background {
                // In Today's stack, the stack's glass; on the notes page, the dark card.
                if !inStack {
                    let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
                    shape.fill(NoopThemeFill())
                        .overlay(shape.fill(LinearGradient(colors: [Self.tint.opacity(0.13), .clear],
                                                           startPoint: .topLeading, endPoint: .bottomTrailing)))
                        .overlay(shape.strokeBorder(NoopHTMLColor.border, lineWidth: 0.5))
                }
            }
            .modifier(NoopStackSurface(tint: Self.tint, on: inStack, note: true))
            .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        }
        .buttonStyle(NoopHTMLPressStyle())
    }
}

/// Today's notes, newest first, each opening its own chat.
struct NoopSveaTodayNotesList: View {
    let notes: [SveaPageNote]
    let open: (SveaPageNote) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(Date().formatted(.dateTime.month(.wide).day()))
                        .font(NoopHTMLFont.sans(NoopType.title3, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.ink)
                    Text("The coach's notes today")
                        .font(NoopHTMLFont.sans(NoopType.caption))
                        .foregroundStyle(NoopQuietInk())
                }
                .padding(.bottom, 6)
                ForEach(notes, id: \.page) { note in
                    NoopSveaTodayNoteView(note: note) { open(note) }
                }
            }
            .padding(20)
        }
    }
}
#endif
