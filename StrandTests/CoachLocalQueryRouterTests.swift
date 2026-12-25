import XCTest
@testable import NOOP_Staging

@MainActor
final class CoachLocalQueryRouterTests: XCTestCase {

    /// These read context/tool availability assembled from the SEVEN-CATEGORY grants rather than the
    /// older `dataConsent` flag alone; with nothing granted there is nothing to assert against. Grant
    /// everything for the duration and put the wearer's real grants back after.
    private var savedGrants: SveaDataGrants?
    private var savedDataConsent: Any?

    override func setUp() {
        super.setUp()
        savedGrants = SveaDataGrants.load()
        SveaDataGrants.all.save()
        // The engine offers no tools at all unless data access is on. These tests only passed when an
        // earlier test had left it on in the host's defaults; set it here, and put it back after.
        savedDataConsent = UserDefaults.standard.object(forKey: "ai.dataConsent")
        UserDefaults.standard.set(true, forKey: "ai.dataConsent")
    }

    override func tearDown() {
        savedGrants?.save()
        savedGrants = nil
        UserDefaults.standard.set(savedDataConsent, forKey: "ai.dataConsent")
        super.tearDown()
    }

    func testRecognisesLongHistoryEvenWhenTheMetricNeedsLocalCatalogMatching() {
        XCTAssertEqual(CoachLocalQueryRouter.explicitHistoryDays(for: "How has my vitamin D changed over 2 years?"), 730)
    }

    func testCatalogAndPersonalLogsRequireExplicitQuestionWording() {
        XCTAssertFalse(CoachLocalQueryRouter.requestsDataCatalog(for: "Should I run today?"))
        XCTAssertTrue(CoachLocalQueryRouter.requestsDataCatalog(for: "Welche Daten habe ich lokal?"))
        XCTAssertTrue(CoachLocalQueryRouter.requestsDataCatalog(for: "How has my vitamin D changed over 2 years?"))

        XCTAssertFalse(CoachLocalQueryRouter.requestsPersonalLogs(for: "Should I run today?"))
        XCTAssertTrue(CoachLocalQueryRouter.requestsPersonalLogs(for: "Was habe ich in meinem Tagebuch notiert?"))
    }

    func testAUserDefinedJournalFieldIsRecognisedOnlyForAnExplicitRecallQuestion() {
        let fields = ["Did you take fish oil?", "CBD oil (mg)"]
        XCTAssertTrue(CoachLocalQueryRouter.requestsPersonalLogs(for: "Did I take fish oil last week?",
                                                                   knownQuestions: fields))
        XCTAssertFalse(CoachLocalQueryRouter.requestsPersonalLogs(for: "Is fish oil useful for recovery?",
                                                                    knownQuestions: fields))
        XCTAssertFalse(CoachLocalQueryRouter.requestsPersonalLogs(for: "Did I run last week?",
                                                                    knownQuestions: fields),
                       "question grammar must never match the 'Did you …' prefix of a journal field")
    }

    func testSensitiveJournalPolicyRecognisesOnlyTheNarrowLocalTerms() {
        XCTAssertTrue(CoachSensitiveJournalPolicy.isSensitive(label: "CBD oil (mg)"))
        XCTAssertTrue(CoachSensitiveJournalPolicy.isSensitive(label: "Did you feel sick or ill?"))
        XCTAssertTrue(CoachSensitiveJournalPolicy.isSensitive(label: "Masturbation"))
        XCTAssertTrue(CoachSensitiveJournalPolicy.isSensitive(label: "Hast du dich in deiner Beziehung belastet gefühlt?"))
        XCTAssertTrue(CoachSensitiveJournalPolicy.isSensitive(label: "Intime Gesundheit"))
        XCTAssertTrue(CoachSensitiveJournalPolicy.isSensitive(label: "¿Discutiste con tu pareja?"))
        XCTAssertTrue(CoachSensitiveJournalPolicy.isSensitive(label: "Relación"))
        XCTAssertTrue(CoachSensitiveJournalPolicy.isSensitive(label: "Estuve enfermo"))
        XCTAssertTrue(CoachSensitiveJournalPolicy.isSensitive(label: "Был секс"))
        XCTAssertTrue(CoachSensitiveJournalPolicy.isSensitive(label: "Партнёр рядом"))
        XCTAssertTrue(CoachSensitiveJournalPolicy.isSensitive(label: "Я больной"))
        XCTAssertTrue(CoachSensitiveJournalPolicy.isSensitive(label: "სექსი"))
        XCTAssertTrue(CoachSensitiveJournalPolicy.isSensitive(label: "ავადმყოფობა"))
        XCTAssertFalse(CoachSensitiveJournalPolicy.isSensitive(label: "Fish oil (mg)"))
        XCTAssertFalse(CoachSensitiveJournalPolicy.isSensitive(label: "Magnesio"))
        XCTAssertFalse(CoachSensitiveJournalPolicy.isSensitive(label: "Поздний ужин"))
        XCTAssertFalse(CoachSensitiveJournalPolicy.isSensitive(label: "მაგნიუმი"))
        XCTAssertFalse(CoachSensitiveJournalPolicy.isSensitive(label: "Did you take magnesium?"))
    }

    func testLocalPolicyDoesNotOfferDeepHistoryOrLogsForAnOrdinaryQuestion() {
        let engine = AICoachEngine(repo: Repository(deviceId: "test-local-policy-\(UUID().uuidString)"))
        engine.toolConsent = ToolConsent(enabled: Set(CoachPurpose.allCases))

        let ordinary = engine.coachTools(for: "Should I run today?")
        XCTAssertFalse(ordinary.contains(.dataCatalog))
        XCTAssertFalse(ordinary.contains(.metricHistory))
        XCTAssertFalse(ordinary.contains(.myLogs))

        let trend = engine.coachTools(for: "How has my weight changed over 3 years?")
        // A trend can also be shown, not only told.
        XCTAssertTrue(trend.contains(.plotMetric))
        XCTAssertTrue(trend.contains(.metricHistory))
        XCTAssertFalse(trend.contains(.myLogs))
        XCTAssertFalse(trend.contains(.personalPatterns),
                       "a metric-history question must not be diverted into Lab Book patterns")

        let journal = engine.coachTools(for: "Was habe ich in meinem Tagebuch notiert?")
        XCTAssertTrue(journal.contains(.myLogs))
        XCTAssertFalse(journal.contains(.dataCatalog))
        XCTAssertFalse(journal.contains(.metricHistory))
    }

    /// A question in a language the word lists don't cover keeps every tool. It used to read as a workout
    /// history question, which left Spanish, Russian and Georgian speakers with two tools.
    func testAnUncoveredLanguageKeepsEveryTool() async {
        let engine = AICoachEngine(repo: Repository(deviceId: "test-uncovered-\(UUID().uuidString)"))
        engine.toolConsent = ToolConsent(enabled: Set(CoachPurpose.allCases))
        for question in ["¿Cómo he dormido esta noche y qué debería hacer hoy?",
                         "Как я спал сегодня ночью и что мне делать сегодня?"] {
            let tools = engine.coachTools(for: question, routing: await engine.questionRouting(for: question))
            XCTAssertEqual(Set(tools), Set(engine.coachTools).subtracting([.sensitiveLogs]), question)
        }
    }

    func testLongWorkoutQuestionUsesWorkoutStoreInsteadOfLabsOrMetricCatalog() {
        let engine = AICoachEngine(repo: Repository(deviceId: "test-workout-history-\(UUID().uuidString)"))
        engine.toolConsent = ToolConsent(enabled: Set(CoachPurpose.allCases))

        XCTAssertTrue(CoachLocalQueryRouter.requestsWorkoutHistory(
            for: "Welche Trainings habe ich über die letzten drei Jahre gemacht?"
        ))
        let tools = engine.coachTools(for: "Welche Trainings habe ich über die letzten drei Jahre gemacht?")
        XCTAssertEqual(Set(tools), [.recentWorkouts, .plotMetric])
        XCTAssertFalse(tools.contains(.myLogs))
        XCTAssertFalse(tools.contains(.personalPatterns))
    }

    func testSensitiveJournalQuestionGetsOnlyTheDedicatedReader() {
        let engine = AICoachEngine(repo: Repository(deviceId: "test-sensitive-journal-policy-\(UUID().uuidString)"))
        engine.toolConsent = ToolConsent(enabled: Set(CoachPurpose.allCases))

        let sensitive = engine.coachTools(
            for: "Habe ich diese Woche CBD verwendet?",
            journalQuestions: ["CBD oil (mg)", "Did you take fish oil?"]
        )
        XCTAssertTrue(sensitive.contains(.sensitiveLogs))
        XCTAssertFalse(sensitive.contains(.myLogs))

        let ordinary = engine.coachTools(
            for: "Did I take fish oil this week?",
            journalQuestions: ["CBD oil (mg)", "Did you take fish oil?"]
        )
        XCTAssertTrue(ordinary.contains(.myLogs))
        XCTAssertFalse(ordinary.contains(.sensitiveLogs))
    }
}
