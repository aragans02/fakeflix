import AVFoundation
import JellyfinAPI
import SerafinCore
import SerafinPlayback
import SwiftUI

#if os(iOS)

/// The moving version of a song's cover, laid over the still one in the player. It fades in once it's ready, and shows
/// nothing when moving covers are off, with Reduce Motion or in Low Power Mode, which leaves the still cover.
struct MovingCover: View {
    let item: BaseItemDto?
    let isPlaying: Bool
    let cornerRadius: CGFloat
    @AppStorage(CoverMotion.settingKey) private var isOn = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.artwork) private var artwork
    @State private var ready: (id: String, loop: CoverLoops.Loop)?
    @State private var savesPower = ProcessInfo.processInfo.isLowPowerModeEnabled

    private var pictureID: String? { item.flatMap { Artwork.pictureID(.poster, of: $0) } }
    private var isWanted: Bool { isOn && !reduceMotion && !savesPower }

    var body: some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if isWanted, let ready, ready.id == pictureID {
                    LoopingVideo(loop: ready.loop, isPlaying: isPlaying)
                        .id(ready.id)
                        .transition(.opacity)
                }
            }
            .clipShape(.rect(cornerRadius: cornerRadius, style: .continuous))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .task(id: isWanted ? pictureID : nil) { await load() }
            .task {
                for await _ in NotificationCenter.default.notifications(named: .NSProcessInfoPowerStateDidChange)
                    .map({ _ in () })
                {
                    savesPower = ProcessInfo.processInfo.isLowPowerModeEnabled
                }
            }
    }

    /// Makes the video from the cover the still view has already loaded, so nothing more is downloaded, or finds the
    /// one made before.
    private func load() async {
        guard isWanted, let item, let artwork, let id = pictureID, ready?.id != id,
            let request = artwork.request(.poster, of: item, width: Artwork.nowPlayingPixels, scale: 1),
            let image = try? await artwork.pipeline.image(for: request),
            image.imageOrientation == .up, let picture = image.cgImage
        else { return }
        let cover = CoverTrim.trimmed(picture, id: id) ?? picture
        guard let loop = await CoverLoops.shared.loop(of: cover, id: id, shape: AudioEngine.movingCoverShape),
            !Task.isCancelled
        else { return }
        withAnimation(.easeInOut(duration: 0.6)) { ready = (id, loop) }
    }
}

/// Plays the part of a loop that holds the square cover, over and over, and stops where it is while the music is
/// paused. The video has no sound, so it leaves the music and the Lock Screen's controls alone.
private struct LoopingVideo: UIViewRepresentable {
    let loop: CoverLoops.Loop
    let isPlaying: Bool

    func makeUIView(context: Context) -> LoopView { LoopView(loop: loop) }

    func updateUIView(_ view: LoopView, context: Context) { view.setPlaying(isPlaying) }

    static func dismantleUIView(_ view: LoopView, coordinator: ()) { view.stop() }
}

private final class LoopView: UIView {
    private let shape: CoverMotion.Shape
    private let player = AVQueuePlayer()
    private let looper: AVPlayerLooper
    private let video = AVPlayerLayer()

    init(loop: CoverLoops.Loop) {
        shape = loop.shape
        player.isMuted = true
        player.preventsDisplaySleepDuringVideoPlayback = false
        player.allowsExternalPlayback = false
        player.audiovisualBackgroundPlaybackPolicy = .pauses
        looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: loop.video))
        super.init(frame: .zero)
        clipsToBounds = true
        video.player = player
        video.videoGravity = .resize
        layer.addSublayer(video)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { nil }

    func setPlaying(_ isPlaying: Bool) {
        if isPlaying { player.play() } else { player.pause() }
    }

    func stop() {
        looper.disableLooping()
        player.pause()
        player.removeAllItems()
    }

    /// The video is as wide as the view, moved up so the cover in it fills the view.
    override func layoutSubviews() {
        super.layoutSubviews()
        let scale = bounds.width / shape.size.width
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        video.frame = CGRect(
            x: 0, y: -shape.coverTop * scale, width: bounds.width, height: shape.size.height * scale)
        CATransaction.commit()
    }
}

#endif
