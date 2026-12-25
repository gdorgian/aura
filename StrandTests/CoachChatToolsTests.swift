import XCTest
@testable import NOOP_Staging
import StrandTraining

/// The chat's own tools: searching the history, pinning a thread, exporting one, and taking a question
/// back to edit it. Pure model/engine behaviour — the SwiftUI wiring isn't testable here, the rules are.
@MainActor
final class CoachChatToolsTests: XCTestCase {

    private func convo(_ title: String,
                       asked: [String] = [],
                       replied: [String] = [],
                       summary: String? = nil,
                       pinned: Bool = false,
                       archived: Bool = false) -> CoachConversation {
        var messages: [ChatMessage] = []
        for (i, q) in asked.enumerated() {
            messages.append(ChatMessage(role: .user, text: q))
            if i < replied.count { messages.append(ChatMessage(role: .assistant, text: replied[i])) }
        }
        return CoachConversation(title: title, messages: messages, summary: summary,
                                 archived: archived, pinned: pinned)
    }

    // MARK: - History search

    /// Substring, not whole-word: someone typing into a search field expects "schl" to find "Schlaf"
    /// while they are still typing. The model-facing `search_past_conversations` matches whole tokens
    /// instead, because it searches by topic — the two are deliberately different.
    func testSearchMatchesPartialWords() {
        let c = convo("Schlafqualität", asked: ["Wie verbessere ich meinen Schlaf?"])
        XCTAssertTrue(c.matches(search: "schl"))
        XCTAssertTrue(c.matches(search: "SCHLAF"), "case-insensitive")
    }

    func testSearchIgnoresDiacritics() {
        let c = convo("Trainingsgröße", asked: ["Frage"])
        XCTAssertTrue(c.matches(search: "grosse"), "\"grosse\" must find \"größe\"")
    }

    func testSearchLooksAtTitleSummaryAndMessages() {
        XCTAssertTrue(convo("A", asked: ["nothing"], summary: "about cycling").matches(search: "cycling"))
        XCTAssertTrue(convo("cycling", asked: ["nothing"]).matches(search: "cycling"))
        XCTAssertTrue(convo("A", asked: ["about cycling"]).matches(search: "cycling"))
    }

    func testEmptySearchMatchesEverything() {
        XCTAssertTrue(convo("A", asked: ["x"]).matches(search: ""))
        XCTAssertTrue(convo("A", asked: ["x"]).matches(search: "   "),
                      "whitespace is not a query — it must not empty the list")
    }

    func testNonMatchingSearchIsFalse() {
        XCTAssertFalse(convo("Schlaf", asked: ["Frage"]).matches(search: "Radfahren"))
    }

    // MARK: - Pinning survives the conversation cap

    /// The cap drops the OLDEST threads, which is exactly the one someone pins: the plan they keep
    /// returning to, months old. Pinning something and having the app silently bin it later would defeat
    /// the point of the feature.
    func testPinnedThreadsSurviveTheCap() {
        let cap = CoachConversationStore.maxConversations
        var all = (0..<cap).map { convo("recent \($0)") }
        all.append(convo("pinned but ancient", pinned: true))   // oldest, at the end

        let kept = CoachConversationStore.applyCap(all).kept

        XCTAssertEqual(kept.count, cap)
        XCTAssertTrue(kept.contains { $0.title == "pinned but ancient" })
        XCTAssertFalse(kept.contains { $0.title == "recent \(cap - 1)" },
                       "the cap now falls on the oldest UNPINNED thread instead")
    }

    func testCapIsANoOpBelowTheLimit() {
        let few = (0..<5).map { convo("c\($0)") }
        XCTAssertEqual(CoachConversationStore.applyCap(few).kept.count, 5)
        XCTAssertTrue(CoachConversationStore.applyCap(few).overflow.isEmpty)
    }

    /// Past the cap a chat moves to the older file; it is never dropped.
    func testEveryChatPastTheCapIsKept() {
        let all = (0..<(CoachConversationStore.maxConversations + 5)).map { convo("c\($0)") }
        let split = CoachConversationStore.applyCap(all)
        XCTAssertEqual(split.kept.count, CoachConversationStore.maxConversations)
        XCTAssertEqual(split.overflow.map(\.title), Array(all.suffix(5)).map(\.title))
        XCTAssertEqual(Set((split.kept + split.overflow).map(\.id)), Set(all.map(\.id)))
    }

    /// The stored backstop moves the front of a too-long chat to `earlierMessages` instead of dropping it.
    func testTrimmingKeepsTheFrontOfTheChat() {
        let messages = (0..<(CoachConversationStore.maxMessagesPerConversation + 10)).map {
            ChatMessage(role: .user, text: "m\($0)")
        }
        let trimmed = CoachConversationStore.trimmed(CoachConversation(messages: messages))
        XCTAssertEqual(trimmed.messages.count, CoachConversationStore.maxMessagesPerConversation)
        XCTAssertEqual(trimmed.earlierMessages.map(\.text), (0..<10).map { "m\($0)" })
    }

    func testEarlierMessagesAreSearchedAndShared() {
        var chat = CoachConversation(title: "Run", messages: [ChatMessage(role: .user, text: "today")])
        chat.earlierMessages = [ChatMessage(role: .user, text: "my knee hurts")]
        XCTAssertTrue(chat.matches(search: "knee"))
        XCTAssertTrue(chat.markdownExport(coachName: "Svea").contains("my knee hurts"))
    }

    func testEarlierMessagesSurviveARoundTripAndOldJSON() throws {
        var chat = CoachConversation(title: "Run")
        chat.earlierMessages = [ChatMessage(role: .user, text: "first")]
        let back = try JSONDecoder().decode(CoachConversation.self, from: JSONEncoder().encode(chat))
        XCTAssertEqual(back.earlierMessages.map(\.text), ["first"])
        let legacy = """
        {"id":"\(UUID().uuidString)","title":"Old","createdAt":700000000,
         "updatedAt":700000000,"messages":[],"charts":{}}
        """.data(using: .utf8)!
        XCTAssertEqual(try JSONDecoder().decode(CoachConversation.self, from: legacy).earlierMessages, [])
    }

    func testCapPreservesOrder() {
        let all = (0..<(CoachConversationStore.maxConversations + 5)).map { convo("c\($0)") }
        let kept = CoachConversationStore.applyCap(all).kept
        XCTAssertEqual(kept.map(\.title), Array(all.prefix(kept.count)).map(\.title),
                       "most-recent-first ordering must survive the cap")
    }

    func testPinnedIsBackCompatibleWithOlderJSON() throws {
        let legacy = """
        {"id":"\(UUID().uuidString)","title":"Old","createdAt":700000000,
         "updatedAt":700000000,"messages":[],"charts":{}}
        """.data(using: .utf8)!
        XCTAssertFalse(try JSONDecoder().decode(CoachConversation.self, from: legacy).pinned)
    }

    // MARK: - Markdown export

    func testExportNamesBothSpeakers() {
        let c = convo("Recovery", asked: ["Warum ist meine Charge niedrig?"],
                      replied: ["Deine HRV liegt unter Baseline."])
        let md = c.markdownExport(coachName: "Svea")

        XCTAssertTrue(md.contains("# Recovery"))
        XCTAssertTrue(md.contains("**You**: Warum ist meine Charge niedrig?"))
        XCTAssertTrue(md.contains("**Svea**: Deine HRV liegt unter Baseline."))
    }

    func testExportUsesTheConfiguredCoachName() {
        let md = convo("X", asked: ["q"], replied: ["a"]).markdownExport(coachName: "Marv")
        XCTAssertTrue(md.contains("**Marv**"), "the export should read like the coach the user set up")
    }

    func testUntitledConversationStillGetsAHeading() {
        XCTAssertTrue(convo("", asked: ["q"]).markdownExport(coachName: "Svea")
            .contains("# Coach conversation"))
    }

    /// An empty assistant turn is a chart HOST, not a blank reply. Exporting it as an empty line would
    /// read as the coach saying nothing.
    func testChartHostIsNamedRatherThanExportedBlank() {
        let hostID = UUID()
        var c = CoachConversation(title: "Trend",
                                  messages: [ChatMessage(role: .user, text: "Zeig mir HRV"),
                                             ChatMessage(id: hostID, role: .assistant, text: "")])
        c.charts[hostID.uuidString] = CoachChartSnapshot(
            CoachChartArtifact(title: "HRV", points: [], valueRange: 0...100, kind: .hrv))
        let md = c.markdownExport(coachName: "Svea")

        XCTAssertTrue(md.contains("*[chart]*"))
    }

    // MARK: - Reclaiming a question to edit it

    private func makeEngine() -> AICoachEngine {
        let engine = AICoachEngine(repo: Repository(deviceId: "test-chattools-\(UUID().uuidString)"))
        engine.newConversation()
        return engine
    }

    func testReclaimReturnsTheQuestionAndDropsTheExchange() {
        let engine = makeEngine()
        engine.messages = [ChatMessage(role: .user, text: "Wie war meine Wochee?"),
                           ChatMessage(role: .assistant, text: "Solide.")]

        XCTAssertEqual(engine.reclaimLastQuestion(), "Wie war meine Wochee?")
        XCTAssertTrue(engine.messages.isEmpty,
                      "the mistyped question must leave the transcript — otherwise it keeps feeding the "
                      + "history window on every later turn")
    }

    func testReclaimKeepsEarlierExchanges() {
        let engine = makeEngine()
        engine.messages = [ChatMessage(role: .user, text: "erste Frage"),
                           ChatMessage(role: .assistant, text: "erste Antwort"),
                           ChatMessage(role: .user, text: "zweite Frage"),
                           ChatMessage(role: .assistant, text: "zweite Antwort")]

        XCTAssertEqual(engine.reclaimLastQuestion(), "zweite Frage")
        XCTAssertEqual(engine.messages.count, 2)
        XCTAssertEqual(engine.messages.first?.text, "erste Frage")
    }

    func testReclaimIsNilWithNoQuestion() {
        let engine = makeEngine()
        engine.messages = [ChatMessage(role: .assistant, text: "Today's brief")]
        XCTAssertNil(engine.reclaimLastQuestion(), "a brief-only thread has no question of the user's")
    }

    // MARK: - Connection test

    func testConnectionTestStartsUntested() {
        XCTAssertEqual(makeEngine().connectionTest, .untested)
    }

    func testConnectionTestReportsAMissingKey() async {
        let engine = makeEngine()
        engine.provider = .openAI      // a provider that genuinely requires a key
        engine.model = "gpt-4o"

        await engine.testConnection()

        guard case .failed(let message) = engine.connectionTest else {
            return XCTFail("expected a failure, got \(engine.connectionTest)")
        }
        XCTAssertEqual(message, AICoachError.noKey.errorDescription,
                       "the same wording the chat uses — not a second vocabulary for one problem")
    }

    func testChangingTheModelInvalidatesAnEarlierVerdict() async {
        let engine = makeEngine()
        engine.provider = .openAI
        engine.model = "gpt-4o"
        await engine.testConnection()          // no key ⇒ a real .failed verdict, no test-only hook
        XCTAssertNotEqual(engine.connectionTest, .untested, "premise: a verdict exists")

        engine.model = "gpt-4.1"

        XCTAssertEqual(engine.connectionTest, .untested,
                       "a tick earned by another model says nothing about this one — the endpoint can "
                       + "accept the key and still refuse the model")
    }

    // MARK: - Screen context, origin and times

    func testScreenBlockRidesTheQuestionAfterTheData() {
        let screen = CoachScreenContext(label: "Resting heart rate", text: "Latest: 52 bpm")
        let context = AICoachEngine.questionContext(base: "DATA", screen: screen.block, memory: "MEMORY", recentDays: "")
        XCTAssertEqual(context, "DATA\n\n" + screen.block + "\n\nMEMORY")
        XCTAssertTrue(screen.block.contains("WHAT THE USER IS LOOKING AT (Resting heart rate)"))
    }

    func testAttachmentAndOriginSurviveARoundTripAndOldJSON() throws {
        let message = ChatMessage(role: .user, text: "why?", attachment: "HRV")
        XCTAssertEqual(try JSONDecoder().decode(ChatMessage.self, from: JSONEncoder().encode(message)).attachment, "HRV")
        XCTAssertEqual(message.replacingText("x").attachment, "HRV")
        var chat = CoachConversation(title: "t")
        chat.origin = "Vitamin D"
        XCTAssertEqual(try JSONDecoder().decode(CoachConversation.self, from: JSONEncoder().encode(chat)).origin, "Vitamin D")
        let legacy = """
        {"id":"\(UUID().uuidString)","title":"Old","createdAt":700000000,
         "updatedAt":700000000,"messages":[{"id":"\(UUID().uuidString)","role":"user","text":"hi"}],"charts":{}}
        """.data(using: .utf8)!
        let old = try JSONDecoder().decode(CoachConversation.self, from: legacy)
        XCTAssertNil(old.origin)
        XCTAssertNil(old.messages.first?.attachment)
    }

    func testMeasureContextStatesWhatTheScreenShows() throws {
        let metric = NoopMetric(id: "rhr", title: "Resting heart rate", short: "RHR", unit: "bpm",
                                higherIsBetter: false, about: "", value: { _ in nil })
        let now = Date()
        let points = (0..<40).map { NoopMetricPoint(date: now.addingTimeInterval(-Double($0) * 86_400), value: 50 + Double($0 % 3)) }
        let text = try XCTUnwrap(CoachScreenContext.measure(metric, points: points, now: now)).text
        XCTAssertTrue(text.hasPrefix("Latest: 50 bpm"))
        XCTAssertTrue(text.contains("Usual range, last 30 days"))
        XCTAssertTrue(text.contains("90-day average"))
        XCTAssertTrue(text.contains("Lower is better."))
        XCTAssertNil(CoachScreenContext.measure(metric, points: []))
    }

    @MainActor
    func testChatListTimeIsRelativeTodayAndADateBefore() {
        let now = Date()
        XCTAssertNotEqual(NoopSveaChatsSidebar.when(now.addingTimeInterval(-600), now: now),
                          now.addingTimeInterval(-600).formatted(.dateTime.month(.abbreviated).day()))
        let old = now.addingTimeInterval(-40 * 86_400)
        XCTAssertEqual(NoopSveaChatsSidebar.when(old, now: now), old.formatted(.dateTime.month(.abbreviated).day()))
    }

    @MainActor
    func testAChatFromAnotherScreenKeepsWhereItStarted() {
        let engine = AICoachEngine(repo: Repository(deviceId: "test-origin-\(UUID().uuidString)"))
        engine.appendMessage(ChatMessage(role: .user, text: "earlier"))
        engine.newConversation(origin: "HRV")
        XCTAssertEqual(engine.activeConversation?.origin, "HRV")
        XCTAssertTrue(engine.messages.isEmpty)
    }

    func testAQuestionThatCannotGoIsKeptForTheComposer() async {
        let engine = AICoachEngine(repo: Repository(deviceId: "test-unsent-\(UUID().uuidString)"))
        guard engine.resolvedKey == nil || engine.model.isEmpty else { return }   // only meaningful with no model
        let switchKey = "noop.ai.companion", before = UserDefaults.standard.object(forKey: switchKey)
        UserDefaults.standard.set(true, forKey: switchKey)
        defer { UserDefaults.standard.set(before, forKey: switchKey) }
        engine.newConversation()
        await engine.send("why is my HRV low?")
        XCTAssertEqual(engine.unsentQuestion, "why is my HRV low?")
        XCTAssertTrue(engine.messages.isEmpty)
    }

    // MARK: - Page notes

    func testPageNoteIsParsedFromTheStrictFormat() throws {
        let raw = """
        TITLE: "Steady day."
        NOTE: Recovery is 72%. Keep it steady.
        ASK: Should I train hard today?
        ASK: Why is HRV high?
        ASK: How was my week?
        ASK: A fourth one that is dropped
        """
        let note = try XCTUnwrap(AICoachEngine.parsePageNote(raw))
        XCTAssertEqual(note.title, "Steady day")
        XCTAssertEqual(note.text, "Recovery is 72%. Keep it steady.")
        XCTAssertEqual(note.followUps.count, 3)
        XCTAssertNil(AICoachEngine.parsePageNote("NOTE: no title"))
        XCTAssertTrue(AICoachEngine.pageNoteSystem(emoji: false).contains("never invent a number"))
        XCTAssertTrue(AICoachEngine.pageNoteSystem(emoji: false).contains("No emoji."))
        XCTAssertFalse(AICoachEngine.pageNoteSystem(emoji: true).contains("No emoji."))
        XCTAssertTrue(AICoachEngine.pageNoteSystem(emoji: true).contains("TITLE: <one emoji"))
        XCTAssertTrue(AICoachEngine.pageNoteSystem(emoji: false).contains("TITLE: <a verdict"))
    }

    func testPageNotesAreKeptOnThePhone() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "test-notes-\(UUID().uuidString)"))
        let store = SveaPageNotes(defaults: defaults)
        store.save(SveaPageNote(page: "sleep", title: "t", text: "x", followUps: ["a"], writtenAt: Date(), figures: "f"),
                   defaults: defaults)
        XCTAssertEqual(SveaPageNotes(defaults: defaults).notes["sleep"]?.title, "t")
        store.clear(defaults: defaults)
        XCTAssertTrue(SveaPageNotes(defaults: defaults).notes.isEmpty)
    }

    func testANoteOpensAsItsOwnChatWithItsQuestions() {
        let engine = AICoachEngine(repo: Repository(deviceId: "test-note-\(UUID().uuidString)"))
        let note = SveaPageNote(page: "recovery", title: "Steady day", text: "Keep it steady.",
                                followUps: ["Should I train?"], writtenAt: Date(), figures: "f")
        engine.openPageNote(note, label: "Recovery")
        XCTAssertEqual(engine.activeConversation?.origin, "Recovery")
        XCTAssertEqual(engine.messages.first?.role, .assistant)
        XCTAssertTrue(engine.messages.first?.text.contains("Keep it steady.") == true)
        XCTAssertEqual(engine.suggestions, ["Should I train?"])
        engine.newConversation()
        XCTAssertTrue(engine.followUps.isEmpty)
    }

    /// An empty text block in a replayed round makes Anthropic reject the whole request (400); the eval
    /// on 24 Nov 2026 lost every question that needed a tool to it.
    func testEmptyTextBlocksAreNotSentBack() {
        let blocks: [Int: [String: Any]] = [
            0: ["type": "text", "text": ""],
            1: ["type": "tool_use", "id": "t1", "name": "get_sleep", "input": [:], "__json": ""],
            2: ["type": "text", "text": "  \n"],
            3: ["type": "text", "text": "Here it is."],
        ]
        let out = AnthropicClient.replayableContent(blocks)
        XCTAssertEqual(out.map { $0["type"] as? String }, ["tool_use", "text"])
        XCTAssertNil(out[0]["__json"])
        XCTAssertEqual(out[1]["text"] as? String, "Here it is.")
    }

    /// What each kind of ending says on screen. A turn never leaves an empty bubble.
    func testAFinishedReplyAlwaysSaysSomething() {
        func text(_ reply: String, _ ending: CoachReplyEnding, chart: Bool = false) -> String? {
            AICoachEngine.finishedText(CoachToolReply(text: reply, toolsUsed: [], ending: ending), hasChart: chart)
        }
        XCTAssertEqual(text(" 61 ms.\n", .complete), "61 ms.")
        for ending in [CoachReplyEnding.complete, .truncated, .refused, .empty] {
            for blank in ["", " \n", "FOLLOW-UPS: Why? | How?"] {
                XCTAssertFalse(text(blank, ending)?.isEmpty ?? true, "\(ending)")
            }
        }
        XCTAssertNil(text("", .empty, chart: true), "a chart stands on its own")
        XCTAssertFalse(text("I can", .refused)?.contains("I can") ?? true, "a declined reply keeps no half sentence")
        XCTAssertTrue(text("Your week", .truncated)?.hasPrefix("Your week\n\n") ?? false)
    }

    // MARK: Follow-up questions

    func testFollowUpLineIsCutAndSplit() {
        let reply = "You slept **7h 12m**.\n\nFOLLOW-UPS: Why was my deep sleep low? | How do I sleep longer? | Is my HRV normal?"
        let parts = CoachFollowUps.split(reply)
        XCTAssertEqual(parts.body, "You slept **7h 12m**.")
        XCTAssertEqual(parts.questions, ["Why was my deep sleep low?", "How do I sleep longer?", "Is my HRV normal?"])
    }

    /// 28 Nov 2026: the model wrote "FOLLOWS-UPS:" and the line showed on screen.
    func testMisspelledFollowUpMarkerIsCutToo() {
        let parts = CoachFollowUps.split("Here is the plan.\n\nFOLLOWS-UPS: Start this plan | Make it easier | When?")
        XCTAssertEqual(parts.body, "Here is the plan.")
        XCTAssertEqual(parts.questions, ["Start this plan", "Make it easier", "When?"])
        XCTAssertEqual(CoachFollowUps.split("Done.\nFollow ups: A? | B?").body, "Done.")
    }

    func testReplyWithoutFollowUpsStaysWhole() {
        let parts = CoachFollowUps.split("Recovery is 64%.")
        XCTAssertEqual(parts.body, "Recovery is 64%.")
        XCTAssertTrue(parts.questions.isEmpty)
    }

    func testHalfWrittenMarkerIsHiddenWhileStreaming() {
        XCTAssertEqual(CoachFollowUps.visible("Recovery is 64%.\n\nFOLL"), "Recovery is 64%.")
        XCTAssertEqual(CoachFollowUps.visible("Recovery is 64%.\nFOLLOW-UPS: Why"), "Recovery is 64%.")
        // A last line that only starts like the marker by chance stays.
        XCTAssertEqual(CoachFollowUps.visible("Sleep:\nFollow your bedtime."), "Sleep:\nFollow your bedtime.")
    }

    /// Eval, 25 Nov 2026: after a tool call the model wrote only the follow-up line. That reply counts as
    /// empty, and the closing call's answer comes after it with its own line.
    func testFollowUpLineAloneIsAnEmptyAnswer() {
        XCTAssertEqual(CoachFollowUps.split("FOLLOW-UPS: Should I train? | Why low? | What helps?").body, "")
        let joined = "FOLLOW-UPS: Should I train? | Why low? | What helps?\n\nHRV averaged **48 ms**.\n" +
            "FOLLOW-UPS: Is 48 ms normal? | Why did it drop? | Train today?"
        let parts = CoachFollowUps.split(joined)
        XCTAssertEqual(parts.body, "HRV averaged **48 ms**.")
        XCTAssertEqual(parts.questions, ["Is 48 ms normal?", "Why did it drop?", "Train today?"])
        XCTAssertEqual(CoachFollowUps.visible(joined), "HRV averaged **48 ms**.")
    }

    // MARK: Snapshot

    /// A chart she was not given never rides a question: the grants decide when it is asked, not when the
    /// lines were built.
    func testSnapshotKeepsOnlyChartsOfSharedGrants() async {
        let defaults = UserDefaults.standard
        let saved = defaults.object(forKey: SveaDataGrants.storageKey)
        let savedConsent = defaults.object(forKey: "ai.dataConsent")
        // `dataConsent` saves itself; left on, it leaks into later tests that expect it off.
        defer {
            defaults.set(saved, forKey: SveaDataGrants.storageKey)
            defaults.set(savedConsent, forKey: "ai.dataConsent")
        }
        SveaDataGrants(allowed: [.sleep]).save()

        let engine = makeEngine()
        engine.dataConsent = true
        engine.chartsDigest = [.sleep: ["Asleep: Latest: 7h 10m"], .vitals: ["HRV: Latest: 48 ms"]]
        let snapshot = await engine.questionSnapshot()
        XCTAssertTrue(snapshot.contains("Asleep: Latest: 7h 10m"))
        XCTAssertFalse(snapshot.contains("HRV: Latest: 48 ms"))
    }

    func testSnapshotIsEmptyWithoutConsent() async {
        let savedConsent = UserDefaults.standard.object(forKey: "ai.dataConsent")
        defer { UserDefaults.standard.set(savedConsent, forKey: "ai.dataConsent") }
        let engine = makeEngine()
        engine.dataConsent = false
        engine.chartsDigest = [.sleep: ["Asleep: Latest: 7h 10m"]]
        let snapshot = await engine.questionSnapshot()
        XCTAssertEqual(snapshot, "")
    }

    /// Catalogue charts follow the same grant as the tools; one no grant covers stays out.
    func testChartsDigestGrantFollowsTheTools() {
        func grant(_ key: String) -> SveaDataGrant? {
            MetricCatalog.all.first { $0.key == key }.flatMap(NoopSveaChartsDigest.grant(for:))
        }
        XCTAssertEqual(grant("hrv"), .vitals)
        // VO2 max and body composition moved to the Body grant (7ff5cd72a).
        XCTAssertEqual(grant("vo2max"), .body)
        XCTAssertEqual(grant("body_age"), .ages)
        XCTAssertEqual(Set(MetricCatalog.all.filter { $0.category == "Body composition" }.compactMap(NoopSveaChartsDigest.grant(for:))), [.body])
    }

    func testFollowUpsAreSavedWithTheChat() throws {
        var chat = CoachConversation(title: "Sleep")
        chat.followUps = ["Why was my deep sleep low?", "How do I sleep longer?"]
        let back = try JSONDecoder().decode(CoachConversation.self, from: JSONEncoder().encode(chat))
        XCTAssertEqual(back.followUps, chat.followUps)
        // A chat saved before follow-ups were kept still loads, with none.
        var old = try JSONSerialization.jsonObject(with: JSONEncoder().encode(chat)) as! [String: Any]
        old.removeValue(forKey: "followUps")
        let legacy = try JSONDecoder().decode(CoachConversation.self, from: JSONSerialization.data(withJSONObject: old))
        XCTAssertEqual(legacy.followUps, [])
    }

    // MARK: Svea's note on a measure sheet

    /// Each sheet's note needs the grant that covers its measure; blood markers never get one here.
    @MainActor
    func testSheetNoteGrantFollowsTheMeasure() {
        XCTAssertEqual(NoopSveaSheetNote.grant(for: .deep), .sleep)
        XCTAssertEqual(NoopSveaSheetNote.grant(for: .hrv), .vitals)
        XCTAssertEqual(NoopSveaSheetNote.key(.hrv), "sheet." + NoopMetric.hrv.id)
        // An estimated measure reads its base measure's grant: VO2 max (estimated) is Body.
        if let descriptor = MetricCatalog.all.first(where: { $0.key == "vo2max_est" }) {
            XCTAssertEqual(NoopSveaSheetNote.grant(for: NoopMetric(marker: descriptor)), .body)
        } else {
            XCTFail("vo2max_est is missing from the catalogue")
        }
    }

    /// Without the measure's grant the note has no figures, so no call is made and the pill stays.
    @MainActor
    func testSheetNoteFiguresNeedTheGrant() {
        let day: TimeInterval = 86_400
        let now = Date()
        let points = (0..<40).map { NoopMetricPoint(date: now.addingTimeInterval(-Double($0) * day), value: 50 + Double($0 % 5)) }
        XCTAssertEqual(NoopSveaSheetNote.figures(.hrv, points: points, grants: SveaDataGrants(allowed: [.sleep])), "")
        let shared = NoopSveaSheetNote.figures(.hrv, points: points, grants: SveaDataGrants(allowed: [.vitals]))
        XCTAssertTrue(shared.hasPrefix(NoopMetric.hrv.title), shared)
    }

    // MARK: Svea and the Get younger plan

    /// The plan tools ride on the Body age grant, and starting needs a draft shown first.
    @MainActor
    func testPlanToolsNeedTheAgesGrantAndADraft() {
        XCTAssertTrue(SveaDataGrantPolicy.mayOffer(.suggestAgesPlan, grants: SveaDataGrants(allowed: [.ages])))
        XCTAssertFalse(SveaDataGrantPolicy.mayOffer(.suggestAgesPlan, grants: SveaDataGrants(allowed: [.sleep, .vitals])))
        XCTAssertFalse(SveaDataGrantPolicy.mayOffer(.startAgesPlan, grants: SveaDataGrants(allowed: [.effort])))
        guard SveaAgesPlan.draft.isEmpty else { return }   // only meaningful with nothing drafted
        let before = AgesTargets.shared.all
        XCTAssertTrue(SveaAgesPlan.start().contains("no drafted plan"))
        XCTAssertEqual(AgesTargets.shared.all, before, "nothing starts without a draft")
    }

    // MARK: Svea and workout routines

    /// "My leg hurts": everything loading the legs, as a main or a supporting muscle, is kept out.
    @MainActor
    func testSoreLegsKeepEveryLegMuscleOut() {
        let legs = SveaRoutines.muscles(avoiding: ["legs"])
        XCTAssertTrue(legs.isSuperset(of: [.quads, .hamstrings, .glutes, .calves]))
        let squat = NoopFitnessExerciseChoice(name: "Squat", primary: .quads, secondaries: [.glutes], equipment: nil, isYours: true)
        let press = NoopFitnessExerciseChoice(name: "Press", primary: .chest, secondaries: [.triceps], equipment: nil, isYours: true)
        let deadlift = NoopFitnessExerciseChoice(name: "Row", primary: .upperBack, secondaries: [.hamstrings], equipment: nil, isYours: true)
        XCTAssertTrue(SveaRoutines.hits(squat, legs))
        XCTAssertFalse(SveaRoutines.hits(press, legs))
        XCTAssertTrue(SveaRoutines.hits(deadlift, legs), "a supporting leg muscle counts too")
        XCTAssertTrue(SveaRoutines.muscles(avoiding: ["Lower back"]).contains(.lowerBack), "names are forgiving")
    }

    /// Only library exercises can go in a routine, and saving needs a draft shown first.
    @MainActor
    func testRoutinesUseTheLibraryAndNeedADraft() async {
        XCTAssertNil(SveaRoutines.find("Invented Moonwalk Press"))
        if let any = TrainingExerciseLibrary.all.first {
            XCTAssertEqual(SveaRoutines.find(any.title.uppercased())?.name, any.title)
        }
        XCTAssertTrue(SveaDataGrantPolicy.mayOffer(.draftRoutine, grants: SveaDataGrants(allowed: [.effort])))
        XCTAssertFalse(SveaDataGrantPolicy.mayOffer(.saveRoutine, grants: SveaDataGrants(allowed: [.sleep])))
        guard SveaRoutines.draft == nil else { return }
        let saved = await SveaRoutines.save(repo: Repository(deviceId: "test-routines-\(UUID().uuidString)"), forToday: true)
        XCTAssertTrue(saved.contains("no drafted routine"))
    }
}

