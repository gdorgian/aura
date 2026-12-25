#if os(iOS)
import SwiftUI
import StrandAnalytics

/// Race predictions on Fitness › Best efforts (running): the likely 5K, 10K, half and marathon today, from
/// the best efforts of the last 90 days (``RacePredictions``), and how each moved against a month ago.
/// Estimates stay visibly apart from the records they come from.
@MainActor
enum NoopRacePredictionsData {
    struct Row: Identifiable {
        let prediction: RacePredictions.Prediction
        /// Seconds against a month ago: negative is faster.
        let trend: Double?
        var id: String { prediction.race.name }
    }

    static func rows(_ store: NoopBestEffortsStore) -> [Row] {
        let efforts = BestEfforts.Family.run.distances.flatMap { d in
            store.top(.run, d).map { RacePredictions.Effort(meters: d.meters, seconds: $0.seconds, ts: $0.sessionStart) }
        }
        let now = Int(Date().timeIntervalSince1970)
        let trend = RacePredictions.trend(efforts, asOf: now)
        return RacePredictions.predict(efforts, asOf: now).map { Row(prediction: $0, trend: trend[$0.race]) }
    }

    static func trendText(_ s: Double?) -> (text: String, color: Color)? {
        guard let s else { return nil }
        if abs(s) < 3 { return ("Holding", NoopHTMLColor.faint) }
        let amount = abs(s) < 60 ? "\(Int(abs(s).rounded())) s" : NoopEffortText.clock(abs(s))
        return s < 0 ? (String(localized: "\(amount) faster"), NoopHTMLColor.green) : (String(localized: "\(amount) slower"), NoopHTMLColor.warm)
    }

    static func needs(_ p: RacePredictions.Prediction) -> String {
        String(localized: "Run \(NoopEffortText.distance(p.neededMeters)) or more")
    }
}

// MARK: - Card

/// One card under the records: a row per race with the predicted time, its pace and how it moved, marked
/// as an estimate and kept apart from the times actually run.
struct NoopRacePredictionsCard: View {
    let rows: [NoopRacePredictionsData.Row]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "flag.checkered").font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.copy)
                Text("Race predictions").noopCardFont(.sans(NoopType.subhead, weight: .medium))
                    .foregroundStyle(NoopHTMLColor.copy)
                Spacer()
                Text("estimate").noopCardFont(.sans(NoopType.eyebrow, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                    .foregroundStyle(.noopCardFaint)
                    .padding(.horizontal, 7).frame(minHeight: 18)
                    .background(Color.white.opacity(0.06), in: Capsule())
            }
            VStack(spacing: 0) {
                ForEach(rows) { row in
                    rowView(row)
                    if row.id != rows.last?.id { Divider().overlay(NoopHTMLColor.border) }
                }
            }
            Text(rows.contains { $0.trend != nil }
                 ? "From your best efforts of the last 90 days, against a month ago."
                 : "From your best efforts of the last 90 days.")
                .noopCardFont(.sans(NoopType.eyebrow)).foregroundStyle(.noopCardFaint)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(18)
        .noopCardGround(NoopHTMLColor.card, in: RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous), inset: 18)
        .noopCardRim(RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous).strokeBorder(NoopHTMLColor.border, lineWidth: 0.5))
    }

    private func rowView(_ row: NoopRacePredictionsData.Row) -> some View {
        let p = row.prediction
        return HStack(spacing: 12) {
            Text(p.race.name.noopLocalized)
                .noopCardFont(.sans(NoopType.footnote, weight: .semibold))
                .foregroundStyle(NoopHTMLColor.ink)
                .frame(minWidth: 78, alignment: .leading)
            if p.seconds != nil, let t = NoopRacePredictionsData.trendText(row.trend) {
                Text(t.text.noopLocalized).noopCardFont(.sans(NoopType.caption, weight: .semibold))
                    .foregroundStyle(t.color)
                    .lineLimit(1).minimumScaleFactor(0.85)
                    .padding(.horizontal, 8).frame(minHeight: 22)
                    .background(t.color.opacity(0.13), in: Capsule())
            }
            Spacer(minLength: 8)
            if let s = p.seconds {
                VStack(alignment: .trailing, spacing: 1) {
                    Text(NoopEffortText.clock(s)).noopCardFont(.outfit(NoopType.title3))
                        .foregroundStyle(NoopOutlineInk(NoopHTMLColor.ink)).monospacedDigit()
                    Text(NoopEffortText.pace(s, meters: p.race.meters, family: .run))
                        .noopCardFont(.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy).monospacedDigit()
                }
            } else {
                Text(NoopRacePredictionsData.needs(p))
                    .noopCardFont(.sans(NoopType.caption)).foregroundStyle(.noopCardFaint)
                    .multilineTextAlignment(.trailing)
            }
        }
        .frame(minHeight: 58)
        .accessibilityElement(children: .combine)
    }
}
#endif
