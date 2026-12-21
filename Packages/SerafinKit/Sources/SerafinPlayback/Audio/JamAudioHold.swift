import AVFoundation

/// Keeps the app running while a Jam is on, so guests can press play again after the music has stopped.
///
/// iOS suspends an app in the background once it has no audio playing, and a suspended app can't hear from guests.
/// While nothing else plays, this plays silence, over the same kind of audio session as the music, so the Lock Screen
/// keeps its controls and a guest's tap can start music without the host opening the app.
///
/// When something else takes the audio over, such as a video in another app, the silence carries on mixed in with it.
/// During a phone call iOS allows no audio at all, so the app may be suspended until it's next opened.
@MainActor public final class JamAudioHold {
    /// Called when another app or a call takes the audio over, before anything else is done about it.
    public var onInterruption: (@MainActor () -> Void)?
    /// Called when whatever took the audio over has ended and iOS suggests carrying on.
    public var onResumeSuggested: (@MainActor () -> Void)?

    private var player: AVAudioPlayer?
    private var isOn = false
    private var isMixing = false
    private var isSilenceWanted = false
    private var watches: [any NSObjectProtocol] = []

    public init() {}

    /// Starts holding the audio. Call it with the app open: iOS doesn't let an app in the background take the audio.
    public func start() {
        guard !isOn else { return }
        isOn = true
        isMixing = false
        PlaybackAudioSession.hold(true)
        player = try? AVAudioPlayer(data: Self.silence)
        player?.numberOfLoops = -1
        watch()
    }

    /// Lets the audio go. When nothing is playing, other apps get it back.
    ///
    /// - Parameter isPlaying: Whether the app's own music carries on.
    public func stop(isPlaying: Bool) {
        guard isOn else { return }
        isOn = false
        isSilenceWanted = false
        player?.stop()
        player = nil
        for watch in watches { NotificationCenter.default.removeObserver(watch) }
        watches = []
        PlaybackAudioSession.hold(false)
        if !isPlaying { Task { await PlaybackAudioSession.deactivate() } }
    }

    /// Plays silence while the app's own music doesn't, and stops it while it does, so what's playing goes out alone.
    public func musicIsPlaying(_ playing: Bool) {
        guard isOn else { return }
        isSilenceWanted = !playing
        if playing {
            isMixing = false
            if player?.isPlaying == true { player?.pause() }
        } else {
            keepGoing()
        }
    }

    /// Starts the silence again if it's wanted and something has stopped it.
    public func keepGoing() {
        guard isOn, isSilenceWanted, let player, !player.isPlaying else { return }
        let mixing = isMixing
        Task { [weak self] in
            let active = await PlaybackAudioSession.takeForJam(mixing: mixing)
            guard let self, self.isOn, self.isSilenceWanted, let player = self.player, !player.isPlaying else { return }
            if active {
                player.play()
            } else {
                // Another app may have the audio, which only leaves playing along with it. The next try does that.
                self.isMixing = true
            }
        }
    }

    private func watch() {
        #if canImport(UIKit)
            let centre = NotificationCenter.default
            watches.append(
                centre.addObserver(
                    forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
                ) { [weak self] note in
                    let kind = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt)
                        .flatMap { AVAudioSession.InterruptionType(rawValue: $0) }
                    let options = AVAudioSession.InterruptionOptions(
                        rawValue: note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
                    let resumes = options.contains(.shouldResume)
                    MainActor.assumeIsolated { self?.interrupted(kind, resumes: resumes) }
                })
            watches.append(
                centre.addObserver(
                    forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main
                ) { [weak self] _ in
                    MainActor.assumeIsolated {
                        guard let self, self.isOn else { return }
                        self.player = try? AVAudioPlayer(data: Self.silence)
                        self.player?.numberOfLoops = -1
                        self.keepGoing()
                    }
                })
        #endif
    }

    #if canImport(UIKit)
        private func interrupted(_ kind: AVAudioSession.InterruptionType?, resumes: Bool) {
            guard isOn else { return }
            switch kind {
            case .began:
                isMixing = true
                onInterruption?()
                isSilenceWanted = true
                keepGoing()
            case .ended:
                isMixing = false
                if resumes { onResumeSuggested?() }
                keepGoing()
            default:
                break
            }
        }
    #endif

    /// Two seconds of silence as a WAV file: 8 kHz, 16-bit, one channel.
    static let silence: Data = {
        let rate: UInt32 = 8000
        let bytes = rate * 2 * 2
        var data = Data()
        func add(_ text: String) { data.append(contentsOf: Array(text.utf8)) }
        func add32(_ value: UInt32) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        func add16(_ value: UInt16) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        add("RIFF")
        add32(36 + bytes)
        add("WAVEfmt ")
        add32(16)
        add16(1)
        add16(1)
        add32(rate)
        add32(rate * 2)
        add16(2)
        add16(16)
        add("data")
        add32(bytes)
        data.append(Data(count: Int(bytes)))
        return data
    }()
}
