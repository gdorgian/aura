#if os(iOS)
import SwiftUI
import StrandDesign
import StrandTraining
import StrandFitness
import AVFoundation
import ImageIO

/// The exercise pictures (© Gym visual, used with permission): the stills ship inside the app
/// (`Vendor/ExerciseMedia`), so no exercise page is ever empty; the videos are a download (`AuraPack.exerciseVideos`).
enum ExerciseBundledMedia {
    /// The catalogue still; an exercise without one (added from the high-quality clip set) uses a frame of its clip.
    static func still(_ exercise: TrainingExercise) -> URL? {
        url(exercise, folder: "still", ext: "webp") ?? ExerciseMediaPolicy.hqClipName(for: exercise).flatMap {
            Bundle.main.url(forResource: $0, withExtension: "jpg", subdirectory: "ExerciseMedia/hqstill")
        }
    }

    /// Every clip to offer once the videos are downloaded: each full-HD take when the exercise has them, else
    /// the small square clip. Empty before the download.
    @MainActor
    static func clips(_ exercise: TrainingExercise) -> [URL] {
        let downloads = AuraDownloads.shared
        let takes = ExerciseMediaPolicy.hqClipNames(for: exercise).compactMap { downloads.video($0, hq: true) }
        return takes.isEmpty ? ExerciseMediaPolicy.bundledId(for: exercise).flatMap { downloads.video($0, hq: false) }.map { [$0] } ?? [] : takes
    }

    private static func url(_ exercise: TrainingExercise, folder: String, ext: String) -> URL? {
        guard let id = ExerciseMediaPolicy.bundledId(for: exercise) else { return nil }
        return Bundle.main.url(forResource: id, withExtension: ext, subdirectory: "ExerciseMedia/\(folder)")
    }
}

/// Small stills for thumbnails and tiles, decoded at the drawn size and kept, so a list that scrolls back
/// does not decode the 960 px original again.
enum ExerciseStillThumbs {
    // NSCache is safe to use from any thread.
    /// A thumb is at most 192 px (about 0.15 MB); 16 MB holds a long scrolled list.
    nonisolated(unsafe) private static let memory = noopImageCache(megabytes: 16)

    static func cached(_ url: URL, maxPixel: CGFloat) -> UIImage? {
        memory.object(forKey: cacheKey(url, maxPixel))
    }

    /// The still with its long edge at `maxPixel` (never larger than the file).
    static func load(_ url: URL, maxPixel: CGFloat) -> UIImage? {
        let key = cacheKey(url, maxPixel)
        if let hit = memory.object(forKey: key) { return hit }
        guard let image = noopDownsample(CGImageSourceCreateWithURL(url as CFURL, nil), maxPixel: maxPixel) else { return nil }
        memory.setObject(image, forKey: key, cost: noopPixelBytes(image))
        return image
    }

    private static func cacheKey(_ url: URL, _ maxPixel: CGFloat) -> NSString {
        "\(url.path)-\(Int(maxPixel))" as NSString
    }
}

/// A silent clip that loops while it is on screen. The clips carry no audio track, so playing one never
/// takes the audio session from music or voice cues.
private struct NoopLoopingClip: UIViewRepresentable {
    let url: URL
    let playing: Bool

    final class PlayerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        let player = AVQueuePlayer()
        var looper: AVPlayerLooper?
        /// Multiplies the clip's white background into the card's grey, the way `colorMultiply` does for the
        /// still (SwiftUI effects do not reach a UIKit layer).
        private let tint = UIView()

        override init(frame: CGRect) {
            super.init(frame: frame)
            tint.backgroundColor = UIColor(NoopHTMLColor.paper)
            tint.layer.compositingFilter = "multiplyBlendMode"
            tint.isUserInteractionEnabled = false
            addSubview(tint)
        }

        required init?(coder: NSCoder) { nil }

        override func layoutSubviews() {
            super.layoutSubviews()
            tint.frame = bounds
        }
    }

    func makeUIView(context: Context) -> PlayerView {
        let view = PlayerView()
        let layer = view.layer as! AVPlayerLayer
        layer.player = view.player
        layer.videoGravity = .resizeAspect
        view.player.isMuted = true
        view.player.preventsDisplaySleepDuringVideoPlayback = false
        view.looper = AVPlayerLooper(player: view.player, templateItem: AVPlayerItem(url: url))
        view.backgroundColor = .clear
        return view
    }

    func updateUIView(_ view: PlayerView, context: Context) {
        if playing { view.player.play() } else { view.player.pause() }
    }

    static func dismantleUIView(_ view: PlayerView, coordinator: ()) {
        view.player.pause()
        view.looper = nil
    }
}

struct NoopExerciseMedia: View {
    let choice: NoopFitnessExerciseChoice
    var thumbnail = false
    /// A fixed square thumbnail, for pages that lay media out in a grid.
    var tile: CGFloat? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.displayScale) private var displayScale
    @State private var visible = false
    @State private var still: UIImage?
    /// The take on screen when the exercise has more than one clip.
    @State private var take = 0

    var body: some View {
        let stillURL = choice.definition.flatMap(ExerciseBundledMedia.still)
        let clips = (thumbnail || reduceMotion) ? [] : choice.definition.map { ExerciseBundledMedia.clips($0) } ?? []
        let clip = clips.first
        Group {
            if clips.count > 1 {
                // Other takes of the same movement (another angle): swipe between them.
                TabView(selection: $take) {
                    ForEach(clips.indices, id: \.self) { index in
                        NoopLoopingClip(url: clips[index], playing: visible && scenePhase == .active && take == index)
                            .aspectRatio(16 / 9, contentMode: .fit)
                            // Room under the clip for the page dots, so they never cover the movement.
                            .padding(.bottom, 26)
                            .tag(index)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .always))
                .indexViewStyle(.page(backgroundDisplayMode: .always))
            } else if let clip {
                NoopLoopingClip(url: clip, playing: visible && scenePhase == .active)
                    .aspectRatio(clip.deletingLastPathComponent().lastPathComponent == "hq" ? 16 / 9 : 1, contentMode: .fit)
            } else if let still {
                Image(uiImage: still).resizable().scaledToFit().colorMultiply(NoopHTMLColor.paper)
            } else if stillURL == nil {
                // No picture for this exercise (a custom one, or one of Aura's own): its main muscle instead.
                NoopFitnessBodyMap(color: { group in
                    FitnessMuscleGroup.forMuscleId(choice.definition?.primaryMuscleId ?? choice.primary?.rawValue ?? "") == group ? NoopHTMLColor.volt : NoopHTMLColor.muted
                }, compact: true)
                .padding(8)
            } else {
                Color.clear
            }
        }
        .frame(height: tile ?? (thumbnail ? 48 : 210))
        .frame(maxWidth: .infinity)
        .background(stillURL == nil ? NoopHTMLColor.cardRaised : NoopHTMLColor.paper)
        .clipShape(RoundedRectangle(cornerRadius: tile.map { $0 * 0.26 } ?? (thumbnail ? 10 : 20), style: .continuous))
        .frame(width: tile ?? (thumbnail ? 64 : nil))
        .accessibilityHidden(true)
        // Until the videos are on the phone, the still offers them (outside the hidden picture, for VoiceOver).
        .overlay(alignment: .bottomTrailing) {
            if clip == nil, still != nil, !thumbnail, tile == nil, !reduceMotion {
                NoopExerciseVideoOffer().padding(NoopSpace.s)
            }
        }
        .onAppear { visible = true }
        .onDisappear { visible = false }
        .task(id: "\(choice.id)-\(clip == nil)") {
            guard clip == nil, let stillURL else { return }
            guard thumbnail || tile != nil else {
                still = nil
                still = await Task.detached(priority: .utility) { UIImage(contentsOfFile: stillURL.path) }.value
                return
            }
            // The long edge of the box the still is fitted into (tile, else 64 x 48 pt), in pixels.
            let maxPixel = (tile ?? 64) * displayScale
            if let hit = ExerciseStillThumbs.cached(stillURL, maxPixel: maxPixel) { still = hit; return }
            still = nil
            still = await Task.detached(priority: .utility) { ExerciseStillThumbs.load(stillURL, maxPixel: maxPixel) }.value
        }
    }
}

/// The play button on an exercise still before the videos are downloaded: it asks first, then shows the
/// download's progress with a way to stop it. Reads the download itself, so progress redraws only this.
private struct NoopExerciseVideoOffer: View {
    private let download = AuraDownloads.shared.videos
    @State private var asking = false

    var body: some View {
        Group {
            switch download.phase {
            case .absent:
                // After a failed try the button says so; the dialog then gives the reason.
                NoopIconButton(systemImage: download.problem == nil ? "play.fill" : "arrow.clockwise",
                               label: download.problem == nil ? "Play video" : "Try the download again") { asking = true }
            case .downloading:
                HStack(spacing: NoopSpace.xs) {
                    ProgressView(value: download.fraction).frame(width: 72)
                    Text(download.fraction, format: .percent.precision(.fractionLength(0)))
                        .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(NoopHTMLColor.ink)
                    NoopIconButton(systemImage: "xmark", size: .small, label: "Stop download") { download.cancel() }
                }
                .padding(.leading, NoopSpace.s)
                .noopPopupGlass(Capsule())
            case .installing:
                ProgressView().padding(NoopSpace.s).noopPopupGlass(Circle())
            case .ready:
                EmptyView()
            }
        }
        .confirmationDialog(String(localized: "Download exercise videos (\(AuraPack.exerciseVideos.sizeText))?"),
                            isPresented: $asking, titleVisibility: .visible) {
            Button("Download") { download.start() }
        } message: {
            Text(download.problem ?? String(localized: "A video for every exercise, kept on this phone. It keeps downloading if you leave or close Aura. You can delete them in Settings › Your data › Storage."))
        }
    }
}

#endif
