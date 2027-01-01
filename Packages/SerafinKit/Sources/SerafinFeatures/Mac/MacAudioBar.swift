#if targetEnvironment(macCatalyst)
    import JellyfinAPI
    import SerafinCore
    import SerafinDesign
    import SerafinPlayback
    import SwiftUI

    /// The bar along the bottom of the Mac's window while music or a book plays: what it is, its controls, and lyrics,
    /// the queue and the volume.
    struct MacAudioBar: View {
        let audio: AudioEngine
        @Binding var showsPlayer: Bool
        private let panel = MacAudioPanel.shared

        private var isBook: Bool { audio.kind == .audiobook }

        /// The least room each side keeps: the lyrics, queue and volume buttons fill it on the right, and the title
        /// and artist get what the cover and heart leave of it on the left. The scrubber shrinks first.
        private let sideWidth: CGFloat = 290

        var body: some View {
            HStack(spacing: Spacing.medium) {
                what.frame(minWidth: sideWidth, maxWidth: .infinity, alignment: .leading)
                VStack(spacing: 6) {
                    controls
                    MacScrubber(audio: audio)
                }
                .frame(minWidth: 240, maxWidth: 620)
                .layoutPriority(1)
                extras.frame(minWidth: sideWidth, maxWidth: .infinity, alignment: .trailing)
            }
            .padding(.horizontal, Spacing.medium)
            .frame(height: 80)
            .background { Color.macWindow.ignoresSafeArea() }
            .overlay(alignment: .top) { Divider() }
        }

        private var what: some View {
            HStack(spacing: Spacing.small) {
                Button {
                    showsPlayer = true
                } label: {
                    AudioCover(item: audio.current, cornerRadius: 6, symbol: isBook ? "book.closed" : "music.note")
                        .frame(width: 56, height: 56)
                }
                .buttonStyle(.plain)
                .pointerLift()
                .help(String(localized: "Show Player", bundle: .module, comment: "Button that opens the full player."))
                .accessibilityLabel(
                    String(localized: "Show Player", bundle: .module, comment: "Button that opens the full player."))
                VStack(alignment: .leading, spacing: 3) {
                    link(title, to: audio.current.flatMap { isBook ? nil : AudioRoute.album(of: $0) })
                        .font(.system(size: 14, weight: .semibold))
                    link(subtitle, to: audio.current.flatMap { isBook ? nil : AudioRoute.artist(of: $0) })
                        .font(.system(size: 12))
                        .foregroundStyle(audio.failure == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.red))
                }
                if !isBook, let song = audio.current { FavouriteButton(item: song) }
            }
        }

        @ViewBuilder private func link(_ text: String, to route: AudioRoute?) -> some View {
            if let route {
                Button {
                    AudioNavigator.shared.open(route)
                } label: {
                    Text(text).lineLimit(1)
                }
                .buttonStyle(.plain)
            } else {
                Text(text).lineLimit(1)
            }
        }

        private var title: String {
            isBook ? audio.bookTitle ?? audio.current?.name ?? "" : audio.current?.name ?? ""
        }

        private var subtitle: String {
            if let failure = audio.failure { return failure.message }
            if isBook { return audio.currentChapter?.displayTitle ?? audio.bookAuthor ?? "" }
            return audio.current.map(AudioEngine.artists(of:)) ?? ""
        }

        private var controls: some View {
            HStack(spacing: Spacing.medium) {
                if isBook {
                    button("gobackward.15", String(localized: "Back 15 Seconds", bundle: .module, comment: "Button.")) {
                        Task { await audio.skip(by: .seconds(-15)) }
                    }
                } else {
                    button(
                        "shuffle", String(localized: "Shuffle", bundle: .module, comment: "Button."),
                        isOn: audio.isShuffled
                    ) { audio.toggleShuffle() }
                }
                button("backward.end.fill", String(localized: "Previous", bundle: .module, comment: "Button.")) {
                    audio.previous()
                }
                Button {
                    audio.togglePlayPause()
                } label: {
                    Image(systemName: audio.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 16, weight: .bold))
                        .contentTransition(.symbolEffect(.replace))
                        .foregroundStyle(Color.background)
                        .frame(width: 36, height: 36)
                        .background(.primary, in: .circle)
                        .contentShape(.circle)
                }
                .buttonStyle(.card)
                .pointerLift()
                .accessibilityLabel(
                    audio.isPlaying
                        ? String(localized: "Pause", bundle: .module, comment: "Button.")
                        : String(localized: "Play", bundle: .module, comment: "Button that starts playback."))
                button("forward.end.fill", String(localized: "Next", bundle: .module, comment: "Button.")) {
                    audio.next()
                }
                .disabled(!isBook && !audio.canGoNext)
                if isBook {
                    button("goforward.30", String(localized: "Forward 30 Seconds", bundle: .module, comment: "Button."))
                    {
                        Task { await audio.skip(by: .seconds(30)) }
                    }
                } else {
                    button(
                        audio.repeatMode == .one ? "repeat.1" : "repeat",
                        String(localized: "Repeat", bundle: .module, comment: "Button."), isOn: audio.repeatMode != .off
                    ) { audio.cycleRepeat() }
                }
            }
        }

        private var extras: some View {
            HStack(spacing: Spacing.xSmall) {
                if !isBook {
                    panelButton(
                        "quote.bubble", String(localized: "Lyrics", bundle: .module, comment: "Lyrics view."), .lyrics)
                    panelButton(
                        "list.bullet", String(localized: "Queue", bundle: .module, comment: "Title of the queue."),
                        .queue)
                    panelButton(
                        "sidebar.right",
                        String(localized: "Now Playing", bundle: .module, comment: "Queue section header."),
                        .song)
                }
                MacVolume(audio: audio)
                button("xmark", String(localized: "Stop", bundle: .module, comment: "Button that ends playback.")) {
                    audio.stop()
                }
            }
        }

        /// The panel is part of the Music page, so its buttons go there first.
        private func panelButton(_ symbol: String, _ label: String, _ page: MacAudioPanel.Page) -> some View {
            let bar = MacMenuBar.shared
            let isOnMusic = bar.page == .tab(.music)
            return button(symbol, label, isOn: isOnMusic && panel.showing == page) {
                if isOnMusic {
                    panel.toggle(page)
                } else {
                    bar.open?(.tab(.music))
                    panel.open(page)
                }
            }
        }

        private func button(
            _ symbol: String, _ label: String, isOn: Bool = false, action: @escaping () -> Void
        ) -> some View {
            Button(action: action) {
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                    .frame(width: 32, height: 32)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .pointerLift()
            .help(label)
            .accessibilityLabel(label)
            .accessibilityAddTraits(isOn ? .isSelected : [])
        }
    }

    /// Where the song or chapter is, dragged or clicked to move. On its own, so only it is drawn again as time passes.
    private struct MacScrubber: View {
        let audio: AudioEngine
        /// Where the pointer has dragged to, from 0 to 1.
        @State private var dragged: Double?

        private var position: Duration { audio.kind == .audiobook ? audio.bookPosition : audio.position }
        private var length: Duration { audio.kind == .audiobook ? audio.bookDuration : audio.duration }

        private var share: Double {
            if let dragged { return dragged }
            guard length > .zero else { return 0 }
            return min(max(position / length, 0), 1)
        }

        var body: some View {
            HStack(spacing: Spacing.xSmall) {
                Text(AudioTime.clock(dragged.map { length * $0 } ?? position)).frame(width: 52, alignment: .trailing)
                MacLine(share: share) { moved, isDone in
                    guard length > .zero else { return }
                    dragged = moved
                    guard isDone else { return }
                    let target = length * moved
                    Task {
                        if audio.kind == .audiobook {
                            await audio.seek(inBook: target)
                        } else {
                            await audio.seek(to: target)
                        }
                        dragged = nil
                    }
                }
                .accessibilityLabel(String(localized: "Position", bundle: .module, comment: "The audio scrubber."))
                .accessibilityValue(AudioTime.clock(position))
                Text(AudioTime.clock(length)).frame(width: 52, alignment: .leading)
            }
            .font(.system(size: 11, weight: .medium))
            .monospacedDigit()
            .foregroundStyle(.secondary)
        }
    }

    /// How loud the app plays, under the Mac's own volume.
    private struct MacVolume: View {
        let audio: AudioEngine
        @State private var before: Float = 1

        var body: some View {
            HStack(spacing: Spacing.xxSmall) {
                Button {
                    if audio.volume > 0 {
                        before = audio.volume
                        audio.setVolume(0)
                    } else {
                        audio.setVolume(before)
                    }
                } label: {
                    Image(systemName: symbol)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 26, height: 32)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Mute", bundle: .module, comment: "Button."))
                MacLine(share: Double(audio.volume)) { share, _ in audio.setVolume(Float(share)) }
                    .frame(width: 96)
                    .accessibilityLabel(String(localized: "Volume", bundle: .module, comment: "The volume slider."))
                    .accessibilityValue(Text(Double(audio.volume), format: .percent.precision(.fractionLength(0))))
            }
        }

        private var symbol: String {
            switch audio.volume {
            case 0: "speaker.slash.fill"
            case ..<0.5: "speaker.wave.1.fill"
            default: "speaker.wave.2.fill"
            }
        }
    }

    /// A thin line filled part of the way, with a knob under the pointer, dragged or clicked anywhere along it.
    private struct MacLine: View {
        let share: Double
        /// Called with where along the line the pointer is, and whether it has let go.
        let move: (Double, Bool) -> Void
        @State private var isPointerInside = false

        var body: some View {
            GeometryReader { geometry in
                let width = geometry.size.width
                ZStack(alignment: .leading) {
                    Capsule().fill(.primary.opacity(0.2)).frame(height: 4)
                    Capsule()
                        .fill(isPointerInside ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                        .frame(width: width * share, height: 4)
                    Circle()
                        .fill(.primary)
                        .frame(width: 12, height: 12)
                        .offset(x: width * share - 6)
                        .opacity(isPointerInside ? 1 : 0)
                }
                .frame(maxHeight: .infinity)
                .contentShape(.rect)
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { move(place($0.location.x, in: width), false) }
                        .onEnded { move(place($0.location.x, in: width), true) })
            }
            .frame(height: 16)
            .onHover { isPointerInside = $0 }
            .accessibilityElement()
            .accessibilityAdjustableAction { direction in
                move(min(max(share + (direction == .increment ? 0.05 : -0.05), 0), 1), true)
            }
        }

        private func place(_ x: CGFloat, in width: CGFloat) -> Double {
            width > 0 ? min(max(x / width, 0), 1) : 0
        }
    }
#endif
