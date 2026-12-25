#if os(iOS)
import SwiftUI

// MARK: - Odometer

/// A count that rolls each digit on its own, the ones first and the rest after, always forward (39
/// to 40 turns the ones past 9 to 0). A new leading digit rises in. Digits that stay, stay still.
struct NoopStreakOdometer: View {
    let from: Int
    let to: Int
    let rolled: Bool
    let size: CGFloat
    /// Tight at the moment's display size; a smaller count passes its own.
    var tracking: CGFloat = -4

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let stagger = 0.08
    static let spin = 0.55

    /// From the first digit moving to the last one settled.
    static func duration(from: Int, to: Int) -> Double {
        let changed = columns(from: from, to: to).filter { $0.old != $0.new }.count
        return spin + stagger * Double(max(0, changed - 1))
    }

    fileprivate struct Column { let old: Int?; let new: Int; let place: Int }

    fileprivate static func columns(from: Int, to: Int) -> [Column] {
        let new = Array(String(to)).compactMap { $0.wholeNumberValue }
        let old = Array(String(from)).compactMap { $0.wholeNumberValue }
        return new.indices.map { i in
            let place = new.count - 1 - i
            let j = old.count - 1 - place
            return Column(old: j >= 0 ? old[j] : nil, new: new[i], place: place)
        }
    }

    var body: some View {
        let columns = Self.columns(from: from, to: to)
        let changedPlaces = columns.filter { $0.old != $0.new }.map(\.place).sorted()
        let height = size * 1.08
        HStack(spacing: -size * 0.04) {
            ForEach(columns, id: \.place) { c in
                let order = changedPlaces.firstIndex(of: c.place) ?? 0
                digit(c, height: height)
                    .noopAnimation(.spring(duration: Self.spin, bounce: 0.18).delay(Self.stagger * Double(order)), value: rolled)
            }
        }
        .font(NoopHTMLFont.outfit(size, weight: .light)).tracking(tracking).monospacedDigit()
        .frame(height: height)
        .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.16),
                                     .init(color: .black, location: 0.84), .init(color: .clear, location: 1)],
                             startPoint: .top, endPoint: .bottom))
        .accessibilityElement().accessibilityLabel("\(rolled ? to : from)")
    }

    @ViewBuilder
    private func digit(_ c: Column, height: CGFloat) -> some View {
        if let old = c.old {
            // A strip of two turns of 0–9; rolling forward lands in the second turn when it wraps.
            let target = c.new >= old ? c.new : c.new + 10
            let at = rolled || reduceMotion ? target : old
            VStack(spacing: 0) {
                ForEach(0..<20, id: \.self) { n in
                    Text("\(n % 10)").frame(height: height)
                }
            }
            .fixedSize()
            .offset(y: -CGFloat(at) * height + height * 9.5)
            .frame(height: height)
            .clipped()
        } else {
            // A new place (9 → 10): the leading digit rises in.
            Text("\(c.new)")
                .frame(height: height)
                .offset(y: rolled || reduceMotion ? 0 : height * 0.7)
                .opacity(rolled || reduceMotion ? 1 : 0)
        }
    }
}
#endif
