#if os(iOS)
import SwiftUI
import AVFoundation

/// Pick the voice that speaks the cues: Aura's own voices, recorded with the app, and any Premium voice
/// Apple has on this iPhone. Each has a preview. The basic Apple voices are not offered.
struct NoopVoicePicker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @AppStorage(WorkoutVoiceCues.voiceKey) private var chosen = ""
    @State private var premium: [AVSpeechSynthesisVoice] = []
    @State private var playing: String?

    @AppStorage(NoopTheme.key) private var theme = NoopHeroFamily.noop
    private var accent: Color { NoopAccent.page(.of(NoopHTMLColor.blueLight), theme).words }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NoopSpace.l) {
                if WorkoutVoiceCues.auraSpeaksLanguage {
                    section("Aura voices", footer: "Recorded for Aura and shipped with the app. They work offline.") {
                        ForEach(WorkoutVoiceCues.auraVoices) { v in
                            row(key: v.key, name: v.name, detail: v.detail) { model.voiceCues.preview(aura: v) }
                            if v != WorkoutVoiceCues.auraVoices.last { Divider().overlay(NoopHTMLColor.border) }
                        }
                    }
                }
                section("Apple Premium", footer: premium.isEmpty
                        ? "None on this iPhone yet. In iPhone Settings: Accessibility › Read & Speak › Voices › your language, download a Premium voice such as Ava, Zoe or Evan. It shows up here."
                        : "More in iPhone Settings: Accessibility › Read & Speak › Voices.") {
                    ForEach(premium, id: \.identifier) { v in
                        row(key: v.identifier, name: v.name,
                            detail: Locale.current.localizedString(forIdentifier: v.language) ?? v.language) {
                            model.voiceCues.preview(apple: v)
                        }
                        if v.identifier != premium.last?.identifier { Divider().overlay(NoopHTMLColor.border) }
                    }
                }
            }
            .padding(.horizontal, NoopSpace.l)
            .padding(.top, NoopSpace.s)
            .padding(.bottom, NoopSpace.xxl)
        }
        .noopSheetHeader { NoopSheetHeader(title: "Voice") { dismiss() } }
        .background(NoopCanvasFill())
        .noopPageAccent(.of(NoopHTMLColor.blueLight))
        .onAppear { premium = WorkoutVoiceCues.premiumVoices() }
        .sensoryFeedback(.selection, trigger: chosen)
    }

    /// The key of the voice in use, so the default shows as chosen before any tap.
    private var current: String {
        let c = WorkoutVoiceCues.chosen()
        return c.aura?.key ?? c.apple?.identifier ?? ""
    }

    @ViewBuilder private func section<Rows: View>(_ title: String, footer: String, @ViewBuilder rows: () -> Rows) -> some View {
        VStack(alignment: .leading, spacing: NoopSpace.xs) {
            NoopSectionLabel(title)
            let content = rows()
            VStack(spacing: 0) { content }
                .padding(.horizontal, NoopSpace.m)
                .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous).strokeBorder(NoopHTMLColor.border, lineWidth: 0.5))
            Text(footer.noopLocalized).font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopQuietInk())
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func row(key: String, name: String, detail: String, preview: @escaping () -> Void) -> some View {
        let on = current == key
        return HStack(spacing: NoopSpace.s) {
            Button {
                chosen = key
                playing = key
                preview()
            } label: {
                HStack(spacing: NoopSpace.s) {
                    Image(systemName: on ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 20))
                        .foregroundStyle(on ? accent : NoopHTMLColor.chevronDim)
                        .contentTransition(.symbolEffect(.replace))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name.noopLocalized).font(NoopHTMLFont.sans(NoopType.subhead, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
                        Text(detail.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                    }
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 56)
                .contentShape(Rectangle())
            }
            .buttonStyle(NoopPlainHitStyle())
            .accessibilityAddTraits(on ? .isSelected : [])
            Button { playing = key; preview() } label: {
                Image(systemName: "play.circle.fill").font(.system(size: 26))
                    .foregroundStyle(playing == key ? accent : NoopHTMLColor.inkSoft)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(NoopPlainHitStyle())
            .accessibilityLabel("Play \(name)")
        }
        .noopAnimation(NoopMotion.swap, value: on)
    }
}
#endif
