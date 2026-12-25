#if os(iOS)
import SwiftUI

/// The live heart-rate banner's look, chosen from three small previews. The banner
/// takes it at its next reading.
struct NoopLiveStylePicker: View {
    @State private var style = LiveActivityStyle.current
    private let zone = Color(hex: 0x2ECC80)

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Titled like the Settings rows around it, as the Fourth tab pictures are.
            HStack(spacing: 2) {
                NoopRowTitle(text: "Banner style")
                NoopRowInfo(title: "Banner style", text: "Pulse, Ring or Minimal")
            }
            HStack(spacing: 10) {
                ForEach(LiveActivityStyle.allCases) { option in
                    let on = option == style
                    Button {
                        noopWithAnimation(NoopMotion.swap) { style = option }
                        LiveActivityStyle.set(option)
                    } label: {
                        VStack(spacing: 8) {
                            preview(option)
                                .frame(height: 54)
                                .frame(maxWidth: .infinity)
                                .background(Color(hex: 0x0A0D0D), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(on ? zone : Color.white.opacity(0.08), lineWidth: on ? 1.5 : 0.5))
                            // One word: shrunk rather than broken ("Минимальны/й", Duo review 17 Dec 2026).
                            Text(option.title)
                                .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                                .foregroundStyle(on ? NoopHTMLColor.ink : NoopHTMLColor.copy)
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(NoopHTMLPressStyle())
                    .sensoryFeedback(.selection, trigger: on)
                    .accessibilityLabel(option.title)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
        .padding(.vertical, 6)
    }

    @ViewBuilder
    private func preview(_ option: LiveActivityStyle) -> some View {
        switch option {
        case .pulse:
            HStack(spacing: 6) {
                Image(systemName: "heart.fill").font(.system(size: 11, weight: .semibold)).foregroundStyle(Color(hex: 0xFF4556))
                    .frame(width: 22, height: 22).background(zone.opacity(0.25), in: Circle())
                VStack(alignment: .leading, spacing: 4) {
                    Text("74").font(NoopHTMLFont.outfit(NoopType.subhead, weight: .light)).foregroundStyle(.white)
                    HStack(spacing: 2) {
                        ForEach(0..<6, id: \.self) { i in
                            Capsule().fill(i == 2 ? zone : Color.white.opacity(0.15)).frame(height: 3)
                        }
                    }
                }
            }
            .padding(.horizontal, 8)
        case .ring:
            HStack(spacing: 6) {
                ZStack {
                    Circle().stroke(Color.white.opacity(0.12), lineWidth: 3)
                    Circle().trim(from: 0.34, to: 0.48).stroke(zone, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Text("74").font(NoopHTMLFont.outfit(NoopType.caption, weight: .light)).foregroundStyle(.white)
                }
                .frame(width: 30, height: 30)
                Path { p in
                    let ys: [CGFloat] = [10, 6, 8, 3, 7, 4]
                    for (i, y) in ys.enumerated() {
                        let pt = CGPoint(x: CGFloat(i) * 5, y: y)
                        if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
                    }
                }
                .stroke(zone, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                .frame(width: 26, height: 12)
            }
        case .minimal:
            HStack(spacing: 4) {
                Text("74").font(NoopHTMLFont.outfit(NoopType.title3, weight: .light)).foregroundStyle(.white)
                Text("bpm").font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold)).foregroundStyle(Color.white.opacity(0.7))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(LinearGradient(colors: [zone.opacity(0.45), zone.opacity(0.1)], startPoint: .leading, endPoint: .trailing))
        }
    }
}
#endif
