import SwiftUI

/// Get younger's plan on Today: this week's habit and aim for each target. Shown only while a plan runs, and
/// only when the wearer adds it: the plan's daily check-ins live in the stack (`NoopPlanCheck`). VoiceOver gets its own Remove action.
struct NoopAgesPlanTodayCard: View {
    @Environment(\.noopSkyBehind) private var skyBehind
    static let sectionID = "ages-plan"
    /// Set once the fixed card has left Today for the stack's check-ins.
    static let leftKey = "noop.ages.plan.leftToday"

    let open: () -> Void
    let remove: () -> Void
    private var targets: AgesTargets { AgesTargets.shared }

    /// Shown only while a plan has a target left to reach.
    static var hasPlan: Bool { !AgesTargets.shared.all.isEmpty }

    /// Today's signature pieces, the breathing orb and every rings design: the card always goes right
    /// under whichever one the page wears, and everything else stays below it.
    static let heroes = ["breathe", "heart-zones", "rings", "rings-gyro", "rings-donuts", "rings-dials", "rings-segmented", "rings-glance", "rings-glow", "rings-outline", "rings-neon"] + NoopThemeRecipe.all.map(\.headerID)

    /// The plan now speaks through two check-ins a day in the stack, so the fixed card leaves Today once.
    /// It stays in the catalog: a wearer who wants it back adds it like any section.
    @MainActor static func leaveTodayOnce(_ layout: NoopPageLayout) {
        guard !UserDefaults.standard.bool(forKey: leftKey) else { return }
        UserDefaults.standard.set(true, forKey: leftKey)
        if layout.order.contains(sectionID) { layout.save(layout.order.filter { $0 != sectionID }) }
    }

    /// "Your plan · Week 2 · 62% there", for the line under Today's cards once every card is answered.
    @MainActor static var summary: String {
        let targets = AgesTargets.shared
        let readings = targets.snapshot.filter { r in targets.all.contains { $0.key == r.key } }
        let overall = readings.isEmpty ? 0 : readings.map(\.progress).reduce(0, +) / Double(readings.count)
        return String(localized: "Your plan \u{00B7} Week \(NoopPlanCheckIn.week()) \u{00B7} \(Int((overall * 100).rounded()))% there")
    }

    var body: some View {
        let readings = targets.all.compactMap { t in targets.snapshot.first { $0.key == t.key }.map { (t, $0) } }
        let weeksIn = targets.all.map { max(0, Date().timeIntervalSince($0.setOn) / (7 * 86_400)) }.max() ?? 0
        let overall = readings.isEmpty ? 0 : readings.map(\.1.progress).reduce(0, +) / Double(readings.count)
        Button(action: open) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline) {
                    Text("YOUR PLAN").noopCardFont(.sans(NoopType.eyebrow, weight: .semibold)).noopCapsTracking(1.2)
                        .foregroundStyle(NoopHTMLColor.green)
                    Spacer()
                    Text("Week \(Int(weeksIn) + 1) \u{00B7} \(Int((overall * 100).rounded()))% there")
                        .noopCardFont(.sans(NoopType.caption, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(NoopHTMLColor.inkSoft)
                    NoopFixedChevron(direction: .right, color: NoopHTMLColor.chevronDim)
                }
                ForEach(readings, id: \.0.key) { t, r in row(t, r) }
            }
            .padding(NoopSpace.cardPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .noopCardGround(RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous)
                .fill(LinearGradient(colors: [NoopHTMLColor.green.opacity(0.12), NoopHTMLColor.card(sky: skyBehind)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing)))
            .noopCardRim(RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous)
                .strokeBorder(NoopHTMLColor.green.opacity(0.22), lineWidth: 0.5))
            .contentShape(RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous))
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityHint(Text("Opens your ages"))
        .accessibilityAction(named: Text("Remove from Today"), remove)
    }

    private func name(_ r: AgesTargets.Reading) -> some View {
        Text(r.name.noopLocalized).noopCardFont(.sans(NoopType.footnote, weight: .semibold))
            .foregroundStyle(NoopHTMLColor.ink).lineLimit(1).minimumScaleFactor(0.85)
    }

    @ViewBuilder private func aim(_ r: AgesTargets.Reading, hue: Color) -> some View {
        if r.reached {
            Text("Reached").noopCardFont(.sans(NoopType.caption, weight: .semibold)).foregroundStyle(NoopHTMLColor.green)
                .lineLimit(1).minimumScaleFactor(0.85)
        } else if let aim = r.aimText {
            Text("Aim for \(aim)").noopCardFont(.sans(NoopType.caption, weight: .semibold))
                .foregroundStyle(hue).monospacedDigit().lineLimit(1).minimumScaleFactor(0.85)
        }
    }

    /// One target: its name and this week's aim, then the newest habit to do.
    private func row(_ t: AgesTarget, _ r: AgesTargets.Reading) -> some View {
        let hue = AgesLook.hue(t.key)
        let weeksIn = max(0, Date().timeIntervalSince(t.setOn) / (7 * 86_400))
        let habit = AgesCoach.thisWeek(t.key, weeksIn: weeksIn, onPace: r.onPace ?? true).last
        return HStack(alignment: .top, spacing: 12) {
            Image(systemName: r.reached ? "checkmark" : AgesLook.symbol(t.key))
                .font(.system(size: 12, weight: .semibold)).foregroundStyle(hue)
                .frame(width: 30, height: 30).background(Circle().fill(hue.opacity(0.16)))
            VStack(alignment: .leading, spacing: 3) {
                // Name and aim on one line while they fit; a longer language puts the aim under the name
                // instead of shrinking both.
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline) {
                        name(r).fixedSize()
                        Spacer(minLength: 8)
                        aim(r, hue: hue).fixedSize()
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        name(r)
                        aim(r, hue: hue)
                    }
                }
                if !r.reached, let habit {
                    Text(habit).noopCardFont(.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                        .lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}
