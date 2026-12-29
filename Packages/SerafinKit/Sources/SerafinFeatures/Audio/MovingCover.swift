import CoreGraphics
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
    @State private var ready: (id: String, layers: CoverMotion.Layers)?
    @State private var savesPower = ProcessInfo.processInfo.isLowPowerModeEnabled

    private var pictureID: String? { item.flatMap { Artwork.pictureID(.poster, of: $0) } }
    private var isWanted: Bool { isOn && !reduceMotion && !savesPower }

    var body: some View {
        ZStack {
            if isWanted, let ready, ready.id == pictureID {
                MovingLayers(layers: ready.layers, isMoving: isPlaying)
                    .id(ready.id)
                    .transition(.opacity)
            }
        }
        .clipShape(.rect(cornerRadius: cornerRadius, style: .continuous))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task(id: isWanted ? pictureID : nil) { await load() }
        .onReceive(
            NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange).receive(on: DispatchQueue.main)
        ) { _ in
            savesPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
    }

    /// Takes apart the cover the still view has already loaded, so nothing more is downloaded.
    private func load() async {
        guard isWanted, let item, let artwork, let id = pictureID, ready?.id != id,
            let request = artwork.request(.poster, of: item, width: Artwork.nowPlayingPixels, scale: 1),
            let image = try? await artwork.pipeline.image(for: request),
            image.imageOrientation == .up, let picture = image.cgImage
        else { return }
        let cover = CoverTrim.trimmed(picture, id: id) ?? picture
        guard let layers = await CoverLoops.shared.layers(of: cover, id: id), !Task.isCancelled else { return }
        withAnimation(.easeInOut(duration: 0.4)) { ready = (id, layers) }
    }
}

/// A cover's layers moving against each other. It holds still while the music is paused and carries on from there.
private struct MovingLayers: View {
    let layers: CoverMotion.Layers
    let isMoving: Bool
    /// How far into the loop it was when it last stopped, and when it last started.
    @State private var elapsed: Double = 0
    @State private var started: Date?

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !isMoving)) { timeline in
            let pose = CoverMotion.Pose(at: seconds(at: timeline.date))
            GeometryReader { geometry in
                let side = geometry.size.width
                ZStack {
                    Image(decorative: layers.background, scale: 1).resizable()
                    if let subject = layers.subject {
                        Image(decorative: subject, scale: 1).resizable()
                            .scaleEffect(
                                pose.subjectScale, anchor: UnitPoint(x: layers.anchor.x, y: layers.anchor.y))
                            .offset(x: pose.subjectOffset * side)
                    }
                }
                .frame(width: side, height: side)
                .scaleEffect(pose.scale)
                .offset(x: pose.offset * side)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .onChange(of: isMoving, initial: true) { _, moving in
            if moving {
                started = .now
            } else {
                elapsed = seconds(at: .now)
                started = nil
            }
        }
    }

    private func seconds(at date: Date) -> Double {
        elapsed + (started.map { max(date.timeIntervalSince($0), 0) } ?? 0)
    }
}

#endif
