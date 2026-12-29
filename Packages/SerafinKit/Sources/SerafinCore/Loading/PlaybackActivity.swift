import Synchronization

/// Whether a video is playing or starting, so loading in the background holds off and leaves the connection, the
/// disk and the processor to the stream.
public final class PlaybackActivity: Sendable {
    /// The activity the app shares.
    public static let shared = PlaybackActivity()

    private let videoPlaying = Atomic<Bool>(false)

    /// Whether a video is playing or loading now.
    public var isVideoPlaying: Bool { videoPlaying.load(ordering: .relaxed) }

    /// Notes that a video started or stopped playing.
    public func setVideoPlaying(_ playing: Bool) {
        videoPlaying.store(playing, ordering: .relaxed)
    }
}
