#if os(iOS)
import SwiftUI
import StrandAnalytics

// MARK: - Sober: what the research says (21 Dec 2026)
//
// Next to the wearer's own nights, the general findings for the habit they quit, each with its source. Only WHO, CDC,
// NHS and peer-reviewed papers; a habit with nothing to go on (gambling, sugar, other drugs) shows none. The papers added
// on 23 Dec 2026 were read as abstracts, and a small one says how small it is.
// The words say "linked with" or "can", never a promise.

struct NoopSoberFact: Identifiable {
    /// When it applies, seconds after the quit; nil when it is a general finding with no time.
    let after: Int?
    let text: String
    let source: String
    let url: URL
    var id: String { text }

    static let who = URL(string: "https://www.who.int/news-room/questions-and-answers/item/tobacco-health-benefits-of-smoking-cessation")!
    static let cdc = URL(string: "https://www.cdc.gov/tobacco/about/benefits-of-quitting.html")!
    static let nhs = URL(string: "https://www.nhs.uk/better-health/drink-less/")!
    static let pietila = URL(string: "https://mental.jmir.org/2018/1/e23")!
    static let roerecke = URL(string: "https://pubmed.ncbi.nlm.nih.gov/29253389")!

    static func pubmed(_ id: String) -> URL { URL(string: "https://pubmed.ncbi.nlm.nih.gov/\(id)/")! }
    static func pmc(_ id: String) -> URL { URL(string: "https://pmc.ncbi.nlm.nih.gov/articles/\(id)/")! }

    /// The facts for a counter's pack, or none; those with a time in the order they come.
    static func facts(_ pack: SoberPack) -> [NoopSoberFact] {
        switch pack {
        case .smoking: smoking
        case .alcohol: alcohol
        case .vaping: vaping
        case .cannabis: cannabis
        case .caffeine: caffeine
        case .porn: porn
        case .phone: phone
        case .gambling, .sugar, .drugs, .general: []
        }
    }

    private static let minute = 60, hour = 3_600, day = SoberMath.day

    static var smoking: [NoopSoberFact] {
        [
            .init(after: 20 * minute, text: String(localized: "Heart rate and blood pressure can drop."), source: "WHO", url: who),
            .init(after: 12 * hour, text: String(localized: "Carbon monoxide in the blood can drop to normal."), source: "WHO", url: who),
            .init(after: day, text: String(localized: "Nicotine in the blood can be down to zero."), source: "CDC", url: cdc),
            .init(after: day, text: String(localized: "Low mood, restless sleep and trouble focusing are often strongest in the first week and last 2 to 4 weeks."),
                  source: "Hughes 2007", url: pubmed("17365764")),
            .init(after: 14 * day, text: String(localized: "Circulation and lung function can improve, from 2 to 12 weeks."), source: "WHO", url: who),
            .init(after: 30 * day, text: String(localized: "Coughing and shortness of breath can ease, from 1 to 9 months."), source: "WHO", url: who),
            .init(after: 365 * day, text: String(localized: "The risk of coronary heart disease can be about half a smoker's."), source: "WHO", url: who),
            .init(after: 5 * 365 * day, text: String(localized: "Stroke risk can fall to a non-smoker's, from 5 to 15 years."), source: "WHO", url: who),
            .init(after: 10 * 365 * day, text: String(localized: "Lung cancer risk can fall to about half a smoker's."), source: "WHO", url: who),
            .init(after: 15 * 365 * day, text: String(localized: "The risk of coronary heart disease can be a non-smoker's."), source: "WHO", url: who),
        ]
    }

    static var alcohol: [NoopSoberFact] {
        [
            .init(after: nil, text: String(localized: "Alcohol is linked with lower overnight recovery in the first hours of sleep, more with each drink."),
                  source: "Pietilä et al. 2018", url: pietila),
            .init(after: nil, text: String(localized: "Drinking less is linked with better mornings, more energy and better sleep."), source: "NHS", url: nhs),
            .init(after: nil, text: String(localized: "In people who drank more than two drinks a day, cutting down is linked with lower blood pressure."),
                  source: "Roerecke et al. 2017", url: roerecke),
            .init(after: nil, text: String(localized: "In a study of people around 22 who drank heavily and were not students, 63 % of drinks fell on Thursday to Saturday."),
                  source: "Lau-Barraco et al. 2016", url: pmc("PMC4828908")),
        ]
    }

    static var vaping: [NoopSoberFact] {
        [.init(after: 3 * day, text: String(localized: "In 16 people who stopped for a week, craving fell from day 3. A very small study."),
               source: "Pierce-Messick et al. 2026", url: pubmed("42556649"))]
    }

    static var cannabis: [NoopSoberFact] {
        [.init(after: day, text: String(localized: "In a study of 18 people, discomfort and poor sleep began on days 1 to 3, were strongest on days 2 to 6, and mostly lasted 4 to 14 days."),
               source: "Budney et al. 2003", url: pubmed("12943018"))]
    }

    static var caffeine: [NoopSoberFact] {
        [
            .init(after: 12 * hour, text: String(localized: "Headache and tiredness can start 12 to 24 hours after the last cup. In experiments half the people had a headache."),
                  source: "Juliano et al. 2004", url: pubmed("15448977")),
            .init(after: 20 * hour, text: String(localized: "They are strongest 20 to 51 hours after it, and last 2 to 9 days."),
                  source: "Juliano et al. 2004", url: pubmed("15448977")),
        ]
    }

    static var porn: [NoopSoberFact] {
        [.init(after: nil, text: String(localized: "In a study of 176 students, about half stopped for 7 days, and no withdrawal effects showed overall. Craving may still rise in people who use it daily and struggle with it."),
               source: "Fernandez et al. 2023", url: pmc("PMC9847461"))]
    }

    static var phone: [NoopSoberFact] {
        [
            .init(after: nil, text: String(localized: "Ten studies of a break from social media, taken together, found no clear effect on wellbeing."),
                  source: "Lemahieu et al. 2025", url: pmc("PMC11880199")),
            .init(after: nil, text: String(localized: "Another look at such studies: breaks under a week felt worse, breaks of a week or more a little better."),
                  source: "Thrul et al. 2025", url: pmc("PMC12125955")),
        ]
    }
}

/// "By now": the findings reached since the quit, and the next one with when. A habit with general findings only lists
/// them under "What the research says".
struct NoopSoberFactsCard: View {
    let counter: DetoxLog.State
    let pack: SoberPack
    let now: Int

    /// When a finding applies. A whole year is a calendar year, as on the dial.
    private func due(_ f: NoopSoberFact) -> Int {
        guard let after = f.after else { return 0 }
        return after < 365 * SoberMath.day ? counter.since + after : SoberMath.date(of: after / SoberMath.day, since: counter.since)
    }

    var body: some View {
        let facts = NoopSoberFact.facts(pack)
        if !facts.isEmpty {
            let timed = facts.contains { $0.after != nil }
            let reached = facts.filter { due($0) <= now }
            let next = facts.first { due($0) > now }
            VStack(alignment: .leading, spacing: NoopSpace.s) {
                NoopSectionLabel(timed ? "By now" : "What the research says")
                ForEach(reached) { row($0, done: true) }
                if let next {
                    row(next, done: false)
                }
                Text("General findings for people who quit, not a promise for you.".noopLocalized)
                    .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopQuietInk())
                    .fixedSize(horizontal: false, vertical: true)
            }
            .noopSoberCard()
        }
    }

    private func row(_ f: NoopSoberFact, done: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: NoopSpace.s) {
            Image(systemName: done ? "checkmark.circle.fill" : "circle.dashed")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(done ? counter.target.tint : NoopHTMLColor.faint)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: f.text)
                    .font(NoopHTMLFont.sans(NoopType.footnote, weight: .medium))
                    .foregroundStyle(done ? NoopHTMLColor.ink : NoopHTMLColor.copy)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 4) {
                    if !done {
                        Text(String(localized: "In \(NoopSoberText.free(seconds: max(60, due(f) - now)))"))
                            .foregroundStyle(NoopQuietInk())
                        Text(verbatim: "·").foregroundStyle(NoopQuietInk())
                    }
                    Link(f.source, destination: f.url).foregroundStyle(counter.target.tint)
                }
                .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
            }
        }
        .accessibilityElement(children: .combine)
    }
}
#endif
