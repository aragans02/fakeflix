import AVFoundation
import Synchronization
import os

/// The app's audio session while something plays: movie playback that keeps going with the screen locked or in
/// Picture in Picture, and lets other apps' audio resume afterwards.
///
/// Starting and ending the session can block while iOS reroutes audio, for example to AirPlay or Bluetooth, so both
/// run on a queue of their own instead of the main thread. The asynchronous activation API needs iOS 27.
enum PlaybackAudioSession {
    private static let logger = Logger(serafinCategory: "audio-session")
    private static let queue = DispatchQueue(label: "uk.aragan.fakeflix.audio-session", qos: .userInitiated)

    /// Claims audio for movie playback, returning once the session is active or has failed to start.
    static func activate() async {
        #if canImport(UIKit)
            await onSessionQueue {
                let clock = ContinuousClock()
                let started = clock.now
                do {
                    let session = AVAudioSession.sharedInstance()
                    try session.setCategory(.playback, mode: .moviePlayback)
                    let categorized = clock.now
                    try session.setActive(true)
                    // Only the kinds of output, such as Speaker or AirPlay, never their names.
                    let outputs = session.currentRoute.outputs.map(\.portType.rawValue).joined(separator: ", ")
                    logger.debug(
                        "Audio session started in \((clock.now - started).loggedSeconds, privacy: .public), the category taking \((categorized - started).loggedSeconds, privacy: .public), playing to \(outputs, privacy: .public)"
                    )
                } catch {
                    logger.error("Could not start the audio session: \(error.localizedDescription, privacy: .public)")
                }
            }
        #endif
    }

    /// Whether the session stays on when playback stops, as it does during a Jam: guests can only start music on a
    /// locked iPhone while the app still has the audio.
    private static let held = Mutex(false)

    static func hold(_ hold: Bool) {
        held.withLock { $0 = hold }
    }

    /// Whether the app's own music or a book is playing. A video that has closed gives the audio back only once the
    /// server has heard about it, and by then music may have started, which would play on without a sound.
    private static let isMusicPlaying = Mutex(false)

    static func musicIsPlaying(_ playing: Bool) {
        isMusicPlaying.withLock { $0 = playing }
    }

    /// Whether the audio may go back to other apps now.
    static var canEnd: Bool { !held.withLock { $0 } && !isMusicPlaying.withLock { $0 } }

    /// Gives audio back to other apps, returning once the session has ended or has failed to. During a Jam it stays,
    /// and while music plays.
    static func deactivate() async {
        #if canImport(UIKit)
            await onSessionQueue {
                guard canEnd else { return }
                do {
                    try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
                } catch {
                    logger.error("Could not end the audio session: \(error.localizedDescription, privacy: .public)")
                }
            }
        #endif
    }

    /// Claims audio for a Jam while nothing plays, and returns whether it worked.
    ///
    /// - Parameter mixing: Whether to play along with other apps' audio, the only way allowed while one of them has
    ///   taken it over, rather than have it alone.
    static func takeForJam(mixing: Bool) async -> Bool {
        #if canImport(UIKit)
            return await onSessionQueue {
                do {
                    let session = AVAudioSession.sharedInstance()
                    if mixing {
                        try session.setCategory(.playback, mode: .default, options: .mixWithOthers)
                    } else if session.category != .playback || session.categoryOptions.contains(.mixWithOthers) {
                        try session.setCategory(.playback, mode: .default, policy: .longFormAudio)
                    }
                    try session.setActive(true)
                    return true
                } catch {
                    logger.error("Could not hold the audio session: \(error.localizedDescription, privacy: .public)")
                    return false
                }
            }
        #else
            return false
        #endif
    }

    /// Runs `work` on the session's own serial queue and waits for its result, so the caller's thread never blocks.
    /// The queue keeps starts and ends in the order they were asked for.
    static func onSessionQueue<Result: Sendable>(_ work: @escaping @Sendable () -> Result) async -> Result {
        await withCheckedContinuation { continuation in
            queue.async {
                continuation.resume(returning: work())
            }
        }
    }
}
