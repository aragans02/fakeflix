#if targetEnvironment(macCatalyst)
    import JellyfinAPI
    import SerafinCore
    import SerafinDesign
    import SerafinPlayback
    import SwiftUI
    import UIKit

    /// The full-window player on the Mac: mpv's picture under the same controls as everywhere else, with the mouse
    /// bringing the controls back and the keyboard playing, seeking and closing.
    struct MacPlayerView: View {
        let player: MacPlayer
        let item: MediaItem
        @Environment(PlaybackCoordinator.self) private var playback
        @Environment(\.artwork) private var artwork
        @Environment(\.displayScale) private var displayScale
        @State private var screen = PlayerScreenModel()
        @State private var showsTracks = false
        @State private var thumbnails: TrickplayThumbnails?

        private struct HideTrigger: Equatable {
            let interaction: Int
            let state: PlaybackState
            let showsTracks: Bool
        }

        private var countdownRuns: Bool {
            (player.state == .playing || player.state == .ended) && !screen.isScrubbing
        }

        var body: some View {
            ZStack {
                MacPlayerSurface(player: player)
                    .ignoresSafeArea()
                Color.clear
                    .contentShape(.rect)
                    .ignoresSafeArea()
                    .onContinuousHover { _ in
                        if !screen.controlsVisible || screen.interaction == 0 { screen.touched() }
                    }
                    .onTapGesture { screen.toggleControls() }
                    .accessibilityHidden(true)
                if player.state == .failed { failure } else { controls }
                keyboard
            }
            .sheet(isPresented: $showsTracks, onDismiss: { screen.touched() }) { tracks }
            .task(id: HideTrigger(interaction: screen.interaction, state: player.state, showsTracks: showsTracks)) {
                await screen.hideControlsLater(whilePlaying: player.state == .playing && !showsTracks)
            }
            .task(id: screen.countdown) { await screen.tickCountdown { playNext() } }
            .task(id: screen.noticeCount) {
                guard screen.skippedNotice != nil else { return }
                await screen.clearNoticeLater()
            }
            .task(id: player.trickplay) {
                thumbnails = TrickplayThumbnails(
                    player.trickplay, isRegular: true, scale: displayScale, artwork: artwork)
                thumbnails?.prefetch(around: player.elapsed)
            }
            .onChange(of: player.elapsed) { moved() }
            .onChange(of: player.segments) { moved() }
            .onChange(of: player.nextItem?.id) { moved() }
            .onChange(of: countdownRuns) { _, runs in screen.setCountdownRunning(runs) }
            .onChange(of: player.state) { _, state in
                moved()
                if state == .ended, player.nextItem == nil || screen.hasCancelledNextEpisode(after: player.item?.id) {
                    playback.stop()
                }
            }
        }

        /// Offers to skip the stretch playing and the next episode, as they come up.
        private func moved() {
            guard !player.isLive else { return }
            let skipped = screen.updateSegment(
                at: player.elapsed, in: player.segments, itemID: player.item?.id,
                automatic: player.group == nil ? AutomaticSkips.kinds(in: .standard) : [],
                hasNextEpisode: player.nextItem != nil)
            if let skipped { player.seek(to: skipped.skipTarget) }
            screen.updateNextEpisode(
                at: player.elapsed, duration: player.duration, segments: player.segments, itemID: player.item?.id,
                hasNextEpisode: player.nextItem != nil, hasEnded: player.state == .ended,
                countsDown: player.playsNextEpisodeAutomatically && player.group == nil,
                countdownRuns: countdownRuns)
        }

        private var segmentPrompt: SegmentPrompt? {
            if let notice = screen.skippedNotice { return .skipped(notice) }
            guard case .offer(let segment) = screen.segmentAction else { return nil }
            return .skip(SkipSegmentButton.Kind(segment.kind))
        }

        private var nextEpisode: NextEpisodePrompt? {
            guard screen.nextEpisodeOffer == item.id, let next = playback.nextItem else { return nil }
            return NextEpisodePrompt(
                card: next.card, artwork: nil, tint: ArtworkTint.neutral, countdown: screen.countdown,
                secondsLeft: screen.secondsLeft)
        }

        private var controls: some View {
            PlayerControls(
                title: item.card.title,
                subtitle: player.isLive ? item.card.overview : item.card.eyebrowText,
                status: PlayerControlsStatus(
                    isPlaying: player.state == .playing, isBuffering: player.isBuffering, elapsed: player.elapsed,
                    duration: player.duration, buffered: player.buffered, rate: player.rate),
                showsPictureInPicture: false,
                fillsScreen: player.fillsScreen,
                showsControls: screen.controlsVisible,
                segmentPrompt: segmentPrompt,
                nextEpisode: nextEpisode,
                chapters: Chapter.scrubberChapters(player.chapters),
                thumbnails: thumbnails?.scrubberThumbnails,
                actions: PlayerControlActions(
                    minimize: { playback.stop() },
                    playPause: { act { player.togglePlayPause() } },
                    skipBackward: { act { player.skip(by: -10) } },
                    skipForward: { act { player.skip(by: 10) } },
                    seek: { player.seek(to: $0) },
                    scrubbingChanged: { screen.scrubbingChanged($0) },
                    setRate: { rate in act { if player.group == nil { player.setRate(rate) } } },
                    showTracks: { showsTracks = true },
                    toggleFill: { act { player.setFillsScreen(!player.fillsScreen) } },
                    skipSegment: {
                        guard case .offer(let segment) = screen.segmentAction else { return }
                        screen.dismiss(segment)
                        player.seek(to: segment.skipTarget)
                    },
                    playNextEpisode: { playNext() },
                    cancelNextEpisode: {
                        screen.cancelNextEpisode()
                        if player.state == .ended { playback.stop() }
                    })
            ) { EmptyView() }
        }

        private func act(_ action: () -> Void) {
            screen.touched()
            action()
        }

        private func playNext() {
            screen.handOff()
            playback.playNext()
        }

        /// The player's keys, while nothing covers it.
        private var keyboard: some View {
            PlayerKeys(isListening: !showsTracks) { key in
                switch key {
                case .playPause: act { player.togglePlayPause() }
                case .back: act { player.skip(by: -10) }
                case .forward: act { player.skip(by: 10) }
                case .close: playback.stop()
                case .tracks: showsTracks = true
                case .fill: act { player.setFillsScreen(!player.fillsScreen) }
                }
            }
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
        }

        @ViewBuilder private var tracks: some View {
            if let plan = player.plan {
                let choices = TrackChoices(plan: plan, subtitles: player.subtitleSelection)
                TrackPicker(
                    delivery: PlaybackDelivery(plan.method),
                    audio: choices.audio, selectedAudio: choices.selectedAudio, subtitles: choices.subtitles,
                    selectedSubtitles: choices.selectedSubtitles,
                    selectAudio: { player.selectAudio($0) },
                    selectSubtitles: { player.selectSubtitles(TrackChoices.selection($0)) }
                )
                .preferredColorScheme(.dark)
            }
        }

        private var failure: some View {
            let message = UserMessage(player.failure ?? PlaybackError.playerFailed)
            return VStack(spacing: Spacing.medium) {
                ErrorState(message.title, message: message.message, systemImage: message.systemImage) {
                    playback.retry()
                }
                if !player.isLive, player.group == nil {
                    Button(
                        String(
                            localized: "Play with the System Player", bundle: .module,
                            comment: "Button that tries a video in macOS's own player when it couldn't be opened.")
                    ) { playback.playWithSystemPlayer() }
                    .buttonStyle(.glass)
                }
                Button(String(localized: "Close", bundle: .module, comment: "Button that closes the player.")) {
                    playback.stop()
                }
                .buttonStyle(.glass)
            }
            .padding(Spacing.large)
            .environment(\.colorScheme, .dark)
        }
    }

    /// Hears the player's keys before macOS does, which otherwise keeps the arrows for moving between buttons.
    private struct PlayerKeys: UIViewRepresentable {
        enum Key: String, CaseIterable {
            case playPause, back, forward, close, tracks, fill

            var input: String {
                switch self {
                case .playPause: " "
                case .back: UIKeyCommand.inputLeftArrow
                case .forward: UIKeyCommand.inputRightArrow
                case .close: UIKeyCommand.inputEscape
                case .tracks: "s"
                case .fill: "z"
                }
            }
        }

        let isListening: Bool
        let press: (Key) -> Void

        func makeUIView(context: Context) -> Listener { Listener() }

        func updateUIView(_ view: Listener, context: Context) {
            view.press = press
            view.isListening = isListening
            view.listen()
        }

        static func dismantleUIView(_ view: Listener, coordinator: ()) {
            view.isListening = false
            view.resignFirstResponder()
        }

        final class Listener: UIView {
            var press: ((Key) -> Void)?
            var isListening = false

            override var canBecomeFirstResponder: Bool { isListening }

            override var keyCommands: [UIKeyCommand]? {
                Key.allCases.map { key in
                    let command = UIKeyCommand(
                        action: #selector(pressed), input: key.input, modifierFlags: [], propertyList: key.rawValue)
                    command.wantsPriorityOverSystemBehavior = true
                    return command
                }
            }

            override func didMoveToWindow() {
                super.didMoveToWindow()
                listen()
            }

            /// Takes the keyboard, once whatever had it, such as a sheet, has gone.
            func listen() {
                guard isListening, window != nil, !isFirstResponder else { return }
                Task { @MainActor [weak self] in _ = self?.becomeFirstResponder() }
            }

            @objc private func pressed(_ command: UIKeyCommand) {
                guard let name = command.propertyList as? String, let key = Key(rawValue: name) else { return }
                press?(key)
            }
        }
    }

    /// Gives playback the account's Mac player and its SyncPlay group.
    struct MacPlayback: ViewModifier {
        let playback: PlaybackCoordinator
        @Environment(AppSession.self) private var session

        func body(content: Content) -> some View {
            content.onChange(of: session.macPlayer.map(ObjectIdentifier.init), initial: true) {
                playback.macPlayer = session.macPlayer
                playback.syncPlay = session.syncPlay
                session.syncPlay?.play = { [weak playback] item, position in
                    playback?.playForGroup(item, at: position)
                }
            }
        }
    }
#endif
