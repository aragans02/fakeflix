import AVKit
import JellyfinAPI
import SerafinCore
import SerafinDesign
import SerafinPlayback
import SwiftUI

// The audio screens use iOS-only navigation and controls; the package's macOS build, for tests, leaves them out.
#if os(iOS)

/// The mini player docked above the tab bar while music or a book plays.
struct AudioMiniPlayer: View {
    @Bindable var audio: AudioEngine
    @Binding var showsPlayer: Bool
    @Environment(\.artwork) private var artwork
    @State private var thumbnail: NowPlayingThumbnail?
    @State private var swipes = 0

    /// Which picture belongs to what's playing now.
    private var pictureID: String? {
        audio.current.flatMap { Artwork.pictureID(.poster, of: $0) }
    }

    /// The current song's cover, or its blurred preview until that loads. Never the last song's.
    private var cover: Image? {
        if let thumbnail, thumbnail.id == pictureID { return thumbnail.image }
        return audio.current.flatMap { BlurHash.image(.poster, of: $0) }.map { Image(decorative: $0, scale: 1) }
    }

    var body: some View {
        MiniPlayer(
            title: title,
            subtitle: subtitle,
            artwork: cover,
            artworkAspectRatio: 1,
            isPlaying: audio.isPlaying,
            playPause: { audio.togglePlayPause() },
            close: { audio.stop() },
            open: { showsPlayer = true }
        )
        // A sideways swipe changes song, as in other music apps.
        .simultaneousGesture(
            DragGesture(minimumDistance: 24)
                .onEnded { value in
                    guard audio.kind == .music, abs(value.translation.width) > 60,
                        abs(value.translation.width) > abs(value.translation.height) * 1.5
                    else { return }
                    if value.translation.width < 0 { audio.next() } else { audio.previous() }
                    swipes += 1
                }
        )
        .sensoryFeedback(.impact(weight: .light), trigger: swipes)
        .overlay(alignment: .bottom) { MiniPlayerProgress(audio: audio) }
        .task(id: pictureID) {
            guard let item = audio.current else { return }
            let loaded = await NowPlayingThumbnail.load(item, artwork: artwork)
            guard !Task.isCancelled else { return }
            thumbnail = loaded
        }
        .task(id: audio.current?.id) {
            guard audio.queue.indices.contains(audio.index + 1) else { return }
            NowPlayingThumbnail.loadAhead(audio.queue[audio.index + 1], artwork: artwork)
        }
    }

    private var title: String {
        switch audio.kind {
        case .music: audio.current?.name ?? ""
        case .audiobook: audio.bookTitle ?? audio.current?.name ?? ""
        }
    }

    private var subtitle: String? {
        if let failure = audio.failure { return failure.message }
        switch audio.kind {
        case .music: return audio.current.map(AudioEngine.artists(of:))
        case .audiobook: return audio.currentChapter?.displayTitle ?? audio.bookAuthor
        }
    }
}

/// How far through the song or chapter playback is, as a thin line along the mini player's bottom edge. On its own, so
/// only the line is drawn again as playback moves.
private struct MiniPlayerProgress: View {
    let audio: AudioEngine
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement

    private var fraction: Double {
        guard audio.duration > .zero else { return 0 }
        return min(max(audio.position / audio.duration, 0), 1)
    }

    var body: some View {
        if placement != .inline {
            Capsule()
                .fill(.primary.opacity(0.15))
                .overlay(alignment: .leading) {
                    GeometryReader { geometry in
                        Capsule()
                            .fill(.tint)
                            .frame(width: geometry.size.width * fraction)
                    }
                }
                .frame(height: 2)
                // Clear of the bar's round ends.
                .padding(.horizontal, 24)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

/// A drag that only begins sideways. A SwiftUI drag on the cover would claim every direction and keep a pull down from
/// reaching the sheet, which then couldn't be put away from there.
private struct SidewaysPan: UIGestureRecognizerRepresentable {
    let isEnabled: Bool
    /// How far across the finger has moved.
    let moved: (CGFloat) -> Void
    /// How far across the finger moved in the end, and how fast it was going. Zero for both when interrupted.
    let ended: (CGFloat, CGFloat) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        return pan
    }

    func updateUIGestureRecognizer(_ recognizer: UIPanGestureRecognizer, context: Context) {
        recognizer.isEnabled = isEnabled
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        // In the window, since the cover itself moves and turns under the finger.
        let window = recognizer.view?.window
        switch recognizer.state {
        case .began, .changed: moved(recognizer.translation(in: window).x)
        case .ended: ended(recognizer.translation(in: window).x, recognizer.velocity(in: window).x)
        case .cancelled, .failed: ended(0, 0)
        default: break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
            let velocity = pan.velocity(in: pan.view?.window)
            return abs(velocity.x) > abs(velocity.y)
        }
    }
}

/// The full-screen audio player: cover, scrubber, controls, and for a book its speed, sleep timer and chapters.
struct AudioPlayerView: View {
    @Bindable var audio: AudioEngine
    @Environment(\.dismiss) private var dismiss
    /// Where the scrubber is while it's dragged or the player catches up, in seconds into the span.
    @State private var scrubbing: Double?
    /// Moves playback once the thumb has rested.
    @State private var settle: Task<Void, Never>?
    @State private var showsList = false
    @State private var playTaps = 0
    @State private var showsLyrics = false
    @State private var showsStudio = false
    @State private var showsEqualiser = false
    @State private var showsJam = false
    @State private var coverOffset: CGFloat = 0
    @State private var coverSwipes = 0
    @State private var addingToPlaylist: [String]?
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.audioLibrary) private var library
    @Environment(MusicFavourites.self) private var favourites: MusicFavourites?

    var body: some View {
        Group {
            if verticalSizeClass == .compact {
                // Landscape on a phone: the cover on the left, everything else beside it.
                HStack(spacing: 28) {
                    centrePiece
                        .frame(maxHeight: .infinity)
                    VStack(spacing: 8) {
                        topBar
                        Spacer(minLength: 0)
                        titles
                        scrubber
                        controls
                        bottomRow
                    }
                    .frame(maxWidth: 420)
                }
                .padding(.horizontal, 28)
                .padding(.vertical, 12)
            } else {
                VStack(spacing: 20) {
                    topBar
                        .padding(.top, 8)
                    Spacer(minLength: 0)
                    // First call on the space, which the stack would otherwise share out evenly with the spacers,
                    // leaving the cover smaller than the screen has room for.
                    centrePiece
                        .layoutPriority(1)
                    Spacer(minLength: 0)
                    titles
                        .fixedSize(horizontal: false, vertical: true)
                    scrubber
                    controls
                    bottomRow
                }
                .padding(.horizontal, 28)
                .padding(.bottom, 16)
                .frame(maxWidth: 520)
                .frame(maxWidth: .infinity)
            }
        }
        // White on the darkened cover in either appearance. Set here, inside the sheets below, which keep the phone's.
        .environment(\.colorScheme, .dark)
        .background { backdrop }
        .fullScreenCover(isPresented: $showsStudio) {
            StudioModeView(audio: audio)
        }
        .sheet(isPresented: $showsJam) { JamView() }
        .sheet(isPresented: $showsEqualiser) {
            NavigationStack {
                EqualiserView()
                    .toolbar {
                        ToolbarItem(placement: .primaryAction) {
                            Button(role: .close) { showsEqualiser = false }
                        }
                    }
            }
            .presentationDetents([.medium, .large])
        }
        .sheet(item: Binding(get: { addingToPlaylist.map(SongIDs.init) }, set: { addingToPlaylist = $0?.ids })) {
            AddToPlaylistSheet(songIDs: $0.ids)
        }
        .sheet(isPresented: $showsList) {
            NavigationStack {
                Group {
                    if isBook { PlayerBookLists(audio: audio) } else { QueueList(audio: audio) }
                }
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        Button(role: .close) { showsList = false }
                    }
                }
            }
            .presentationDetents([.medium, .large])
        }
        .onChange(of: audio.isActive) { _, active in
            if !active { dismiss() }
        }
    }

    private var isBook: Bool { audio.kind == .audiobook }

    /// The cover, or the lyrics in its place.
    @ViewBuilder private var centrePiece: some View {
        if showsLyrics, !isBook {
            LyricsView(audio: audio)
                .frame(maxWidth: 520)
                .transition(.opacity)
        } else {
            AudioCover(
                item: audio.current, cornerRadius: 16, symbol: isBook ? "book.closed" : "music.note",
                pixels: Artwork.nowPlayingPixels, shape: .own)
                .overlay {
                    if !isBook { MovingCover(item: audio.current, isPlaying: audio.isPlaying, cornerRadius: 16) }
                }
                .frame(maxWidth: 340)
                .shadow(color: .black.opacity(0.35), radius: 30, y: 16)
                .scaleEffect(audio.isPlaying || isBook ? 1 : 0.86)
                .animation(.spring(.bouncy), value: audio.isPlaying)
                .offset(x: coverOffset)
                .rotationEffect(.degrees(Double(coverOffset / 40)))
                .gesture(
                    SidewaysPan(isEnabled: !isBook, moved: { coverOffset = $0 }, ended: finishCoverSwipe))
                .sensoryFeedback(.impact(weight: .light), trigger: coverSwipes)
                .transition(.opacity)
        }
    }

    /// Dragging the cover sideways follows the finger; let go far enough and the next or previous song comes in from
    /// the other side. A drag down is the sheet's own, which puts the player away.
    private func finishCoverSwipe(_ width: CGFloat, _ velocity: CGFloat) {
        // A quick flick counts too, in the direction the cover was going.
        let flung = abs(velocity) > 700 && velocity * width > 0
        guard abs(width) > 90 || flung else {
            withAnimation(.spring(.snappy)) { coverOffset = 0 }
            return
        }
        let forward = width < 0
        withAnimation(.easeIn(duration: 0.15)) { coverOffset = forward ? -420 : 420 } completion: {
            if forward { audio.next() } else { audio.previous() }
            coverSwipes += 1
            coverOffset = forward ? 420 : -420
            withAnimation(.spring(.snappy)) { coverOffset = 0 }
        }
    }

    /// The cover, blurred over black and darker towards the controls, so white text reads over any cover, a white one
    /// included.
    private var backdrop: some View {
        AudioCover(item: audio.current, cornerRadius: 0, pixels: Artwork.nowPlayingPixels, shape: .filled)
            .scaledToFill()
            .blur(radius: 60)
            .opacity(0.65)
            .animation(.easeInOut(duration: 0.4), value: audio.current?.id)
            .overlay {
                LinearGradient(
                    colors: [.black.opacity(0.3), .black.opacity(0.65)], startPoint: .top, endPoint: .bottom)
            }
            .background(.black)
            .ignoresSafeArea()
    }

    /// Along the top: put the player away, what's playing from where, and the song's menu.
    private var topBar: some View {
        HStack(spacing: 8) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.title3.weight(.semibold))
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(
                String(localized: "Close Player", bundle: .module, comment: "Button that puts the audio player away."))
            VStack(spacing: 1) {
                if let context {
                    Text(context.heading)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text(context.name)
                        .font(.footnote.weight(.semibold))
                }
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .combine)
            if !isBook, let song = audio.current {
                songMenu(song)
            } else {
                Color.clear.frame(width: 44, height: 44)
            }
        }
        // The symbols, not their tap areas, line up with the cover's edges.
        .padding(.horizontal, -12)
    }

    /// The lines in the middle of the top bar: where the songs come from, or which of a book's chapters this is.
    private var context: (heading: String, name: String)? {
        if isBook {
            guard audio.chapters.count > 1, let chapter = audio.currentChapter,
                let place = audio.chapters.firstIndex(where: { $0.id == chapter.id })
            else { return nil }
            return (
                String(localized: "Audiobook", bundle: .module, comment: "Over the chapter's number in the player."),
                String(
                    localized: "Chapter \(place + 1) of \(audio.chapters.count)", bundle: .module,
                    comment: "Which chapter of a book is playing.")
            )
        }
        guard let source = audio.source, !source.isEmpty else { return nil }
        return (
            String(
                localized: "Playing from", bundle: .module,
                comment: "In the player, over the name of the album, playlist or mix the songs come from."), source
        )
    }

    private var titles: some View {
        HStack(alignment: .top, spacing: 12) {
            titleText
            if !isBook, let song = audio.current {
                FavouriteButton(item: song)
                    .font(.title2)
            }
        }
    }

    /// Puts the player away and opens an album or artist in the Music tab.
    private func open(_ route: AudioRoute) {
        dismiss()
        AudioNavigator.shared.open(route)
    }

    private func songMenu(_ song: BaseItemDto) -> some View {
        Menu {
            if let album = AudioRoute.album(of: song) {
                Button {
                    open(album)
                } label: {
                    Label(
                        String(localized: "Go to Album", bundle: .module, comment: "Menu item that opens a song's album."),
                        systemImage: "square.stack")
                }
            }
            if let artist = AudioRoute.artist(of: song) {
                Button {
                    open(artist)
                } label: {
                    Label(
                        String(
                            localized: "Go to Artist", bundle: .module, comment: "Menu item that opens a song's artist."),
                        systemImage: "music.mic")
                }
            }
            Divider()
            Button {
                addingToPlaylist = song.id.map { [$0] }
            } label: {
                Label(
                    String(localized: "Add to Playlist…", bundle: .module, comment: "Menu item."),
                    systemImage: "text.badge.plus")
            }
            Button {
                startMix(from: song)
            } label: {
                Label(
                    String(localized: "Start Mix", bundle: .module, comment: "Menu item that plays similar songs."),
                    systemImage: "dot.radiowaves.left.and.right")
            }
            Button {
                showsJam = true
            } label: {
                Label(Jam.shared.menuTitle, systemImage: "person.2.wave.2")
            }
            Button {
                showsEqualiser = true
            } label: {
                Label(
                    String(localized: "Equaliser", bundle: .module, comment: "Menu item that opens the equaliser."),
                    systemImage: "slider.vertical.3")
            }
            Button {
                showsStudio = true
            } label: {
                Label(
                    String(localized: "Studio Mode", bundle: .module, comment: "Menu item for the full-screen view."),
                    systemImage: "sparkles.tv")
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.title3.weight(.semibold))
                .frame(width: 44, height: 44)
                .contentShape(.rect)
                .accessibilityLabel(String(localized: "More", bundle: .module, comment: "Menu button."))
        }
        .foregroundStyle(.primary)
    }

    private func startMix(from song: BaseItemDto) {
        guard let library else { return }
        Task {
            if let mix = try? await library.smartMix(from: song, in: nil), !mix.isEmpty {
                audio.play(songs: mix, source: MusicSource.mix(of: song))
            }
        }
    }

    private var titleText: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(isBook ? (audio.currentChapter?.displayTitle ?? audio.current?.name ?? "") : (audio.current?.name ?? ""))
                .font(.title2.bold())
                .lineLimit(2)
            if !isBook, let song = audio.current, let artist = AudioRoute.artist(of: song) {
                Button {
                    open(artist)
                } label: {
                    byline
                }
                .buttonStyle(.plain)
                .accessibilityHint(
                    String(localized: "Opens the artist", bundle: .module, comment: "Hint on the artist in the player."))
            } else {
                byline
            }
            if let quality = audio.quality {
                QualityBadge(quality: quality)
            }
            if let failure = audio.failure {
                Label(failure.message, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The artist and album, or the book and its author.
    private var byline: some View {
        let song = audio.current
        let parts: [String?] =
            isBook ? [audio.bookTitle, audio.bookAuthor] : [song.map(AudioEngine.artists(of:)), song?.album]
        return Text(parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
            .font(.body)
            .foregroundStyle(.secondary)
            .lineLimit(1)
    }

    /// Whether the scrubber spans the whole book, as chosen in Settings.
    private var wholeBook: Bool { isBook && BookPreferences.wholeBookScrubber }

    /// The span the scrubber covers: the chapter in a book (or the whole book, if chosen), the song otherwise.
    private var span: (start: Duration, end: Duration) {
        if wholeBook {
            return (.zero, max(audio.bookDuration, .seconds(1)))
        }
        if isBook, let chapter = audio.currentChapter, chapter.part == audio.index {
            return (chapter.start, max(audio.end(of: chapter), chapter.start + .seconds(1)))
        }
        return (.zero, max(audio.duration, .seconds(1)))
    }

    private var scrubber: some View {
        let span = span
        let length = (span.end - span.start) / .seconds(1)
        let current = wholeBook ? audio.bookPosition : audio.position
        let elapsed = scrubbing ?? ((current - span.start) / .seconds(1))
        return VStack(spacing: 4) {
            // The system slider, for its glass thumb. Inside a sheet it may never say a drag ended, so playback also
            // moves once the thumb has rested for a moment.
            Slider(
                value: Binding(
                    get: { min(max(elapsed, 0), length) },
                    set: { value in
                        scrubbing = value
                        settle?.cancel()
                        settle = Task {
                            try? await Task.sleep(for: .milliseconds(400))
                            guard !Task.isCancelled else { return }
                            seek(to: span.start + .milliseconds(Int64(value * 1000)))
                        }
                    }),
                in: 0...max(length, 1),
                onEditingChanged: { editing in
                    guard !editing, let scrubbing else { return }
                    settle?.cancel()
                    seek(to: span.start + .milliseconds(Int64(scrubbing * 1000)))
                })
            HStack {
                Text(AudioTime.clock(.milliseconds(Int64(elapsed * 1000))))
                Spacer()
                if isBook, !wholeBook {
                    Text(bookLeft)
                    Spacer()
                }
                Text("-" + AudioTime.clock(.milliseconds(Int64(max(0, length - elapsed) * 1000))))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
    }

    /// Moves playback, keeping the scrubber where it was let go until the player gets there.
    private func seek(to target: Duration) {
        scrubbing = (target - span.start) / .seconds(1)
        let wholeBook = wholeBook
        Task {
            if wholeBook {
                await audio.seek(inBook: target)
            } else {
                await audio.seek(to: target)
            }
            scrubbing = nil
        }
    }

    private var bookLeft: String {
        let left = audio.bookDuration - audio.bookPosition
        let rate = Double(audio.rate)
        let adjusted = rate > 0 ? left / rate : left
        return String(
            localized: "\(AudioTime.length(adjusted)) left", bundle: .module, comment: "Time left in a book.")
    }

    private var controls: some View {
        HStack {
            if isBook {
                control("backward.end.fill", String(localized: "Previous Chapter", bundle: .module, comment: "Button.")) { audio.previous() }
                Spacer()
                control(
                    BookPreferences.symbol(back: true, seconds: BookPreferences.skipBackSeconds),
                    String(localized: "Back \(BookPreferences.skipBackSeconds) Seconds", bundle: .module, comment: "Button.")
                ) { Task { await audio.skip(by: .zero - AudioEngine.skipBack) } }
            } else {
                toggle(
                    "shuffle", on: audio.isShuffled,
                    String(localized: "Shuffle", bundle: .module, comment: "Button that shuffles.")
                ) { audio.toggleShuffle() }
                Spacer()
                control("backward.fill", String(localized: "Previous", bundle: .module, comment: "Button.")) { audio.previous() }
            }
            Spacer()
            Button {
                playTaps += 1
                audio.togglePlayPause()
            } label: {
                Image(systemName: audio.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 30, weight: .bold))
                    .contentTransition(.symbolEffect(.replace))
                    .foregroundStyle(.black)
                    // While the stream loads, a spinner stands where the symbol was. The button still pauses.
                    .opacity(audio.isBuffering ? 0 : 1)
                    .overlay {
                        if audio.isBuffering { ProgressView().tint(.black) }
                    }
                    .frame(width: 72, height: 72)
                    .background(.white, in: .circle)
                    .contentShape(.circle)
            }
            .sensoryFeedback(.impact(weight: .light), trigger: playTaps)
            .accessibilityLabel(
                audio.isPlaying
                    ? String(localized: "Pause", bundle: .module, comment: "Button that pauses playback.")
                    : String(localized: "Play", bundle: .module, comment: "Button that starts playback."))
            Spacer()
            if isBook {
                control(
                    BookPreferences.symbol(back: false, seconds: BookPreferences.skipForwardSeconds),
                    String(
                        localized: "Forward \(BookPreferences.skipForwardSeconds) Seconds", bundle: .module, comment: "Button.")
                ) { Task { await audio.skip(by: AudioEngine.skipForward) } }
                Spacer()
                control("forward.end.fill", String(localized: "Next Chapter", bundle: .module, comment: "Button.")) { audio.next() }
            } else {
                control("forward.fill", String(localized: "Next", bundle: .module, comment: "Button.")) { audio.next() }
                    .disabled(!audio.canGoNext)
                    .opacity(audio.canGoNext ? 1 : 0.35)
                Spacer()
                toggle(
                    audio.repeatMode == .one ? "repeat.1" : "repeat", on: audio.repeatMode != .off,
                    audio.repeatMode == .one
                        ? String(localized: "Repeat One", bundle: .module, comment: "Repeat setting.")
                        : String(localized: "Repeat", bundle: .module, comment: "Button that repeats.")
                ) { audio.cycleRepeat() }
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
    }

    private func control(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.title)
                .frame(width: 52, height: 52)
                .contentShape(.rect)
        }
        .accessibilityLabel(label)
    }

    private var bottomRow: some View {
        HStack {
            if isBook {
                speedMenu
                Spacer()
                sleepMenu
                Spacer()
                BookmarkButton(audio: audio)
                Spacer()
            } else {
                toggle(
                    "quote.bubble", on: showsLyrics,
                    String(localized: "Lyrics", bundle: .module, comment: "Button that shows lyrics.")
                ) {
                    withAnimation(.snappy) { showsLyrics.toggle() }
                }
                Spacer()
                toggle("person.2.wave.2.fill", on: Jam.shared.isOn, Jam.shared.menuTitle) { showsJam = true }
                Spacer()
            }
            RoutePicker()
                .frame(width: 44, height: 44)
            Spacer()
            Button {
                showsList = true
            } label: {
                Image(systemName: "list.bullet")
                    .font(.title3)
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .accessibilityLabel(
                isBook
                    ? String(
                        localized: "Chapters, Bookmarks and History", bundle: .module,
                        comment: "Button that shows a book's lists.")
                    : String(localized: "Up Next", bundle: .module, comment: "Button that shows the queue."))
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
    }

    private func toggle(_ symbol: String, on: Bool, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.title3)
                .frame(width: 44, height: 44)
                .background(on ? AnyShapeStyle(.white.opacity(0.18)) : AnyShapeStyle(.clear), in: .circle)
                .foregroundStyle(on ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                .contentTransition(.symbolEffect(.replace))
                .contentShape(.rect)
        }
        .accessibilityLabel(label)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var speedMenu: some View {
        Menu {
            Picker(selection: Binding(get: { audio.rate }, set: { audio.setRate($0) })) {
                // The speed it plays at, even if Settings no longer offers it.
                ForEach(Set(AudioEngine.rates + [audio.rate]).sorted(), id: \.self) { rate in
                    Text(Self.rateText(rate)).tag(rate)
                }
            } label: {
                EmptyView()
            }
        } label: {
            Text(Self.rateText(audio.rate))
                .font(.headline.monospacedDigit())
                .frame(minWidth: 44, minHeight: 44)
        }
        .accessibilityLabel(String(localized: "Playback Speed", bundle: .module, comment: "Menu of speeds."))
    }

    static func rateText(_ rate: Float) -> String {
        AudioTime.speed(rate)
    }

    private var sleepMenu: some View {
        Menu {
            if audio.sleepDeadline != nil || audio.sleepsAtChapterEnd {
                Button(role: .destructive) {
                    audio.setSleepTimer(minutes: nil)
                } label: {
                    Label(
                        String(localized: "Turn Off Timer", bundle: .module, comment: "Cancels the sleep timer."),
                        systemImage: "moon.zzz")
                }
            }
            Button(String(localized: "End of Chapter", bundle: .module, comment: "Sleep timer choice.")) {
                audio.setSleepTimer(minutes: nil, atChapterEnd: true)
            }
            ForEach(BookPreferences.sleepTimers, id: \.self) { minutes in
                Button(String(localized: "\(minutes) Minutes", bundle: .module, comment: "Sleep timer choice.")) {
                    audio.setSleepTimer(minutes: minutes)
                }
            }
        } label: {
            Group {
                if let left = audio.sleepCountdown {
                    Text(timerInterval: left, countsDown: true)
                        .font(.headline.monospacedDigit())
                } else {
                    Image(systemName: audio.sleepsAtChapterEnd ? "moon.zzz.fill" : "moon.zzz")
                        .font(.title3)
                }
            }
            .frame(minWidth: 44, minHeight: 44)
            .foregroundStyle(audio.sleepDeadline != nil || audio.sleepsAtChapterEnd ? AnyShapeStyle(.tint)
                : AnyShapeStyle(.secondary))
        }
        .accessibilityLabel(String(localized: "Sleep Timer", bundle: .module, comment: "Menu of sleep timers."))
    }
}

/// The book's chapters, bookmarks and listening history, each starting playback there.
private struct PlayerBookLists: View {
    let audio: AudioEngine
    @State private var list = BookList.chapters
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Group {
            switch list {
            case .chapters: ChapterList(audio: audio)
            case .bookmarks:
                List {
                    BookmarkRows(
                        journal: audio.journal, bookID: audio.bookID ?? "", parts: audio.queue,
                        chapters: audio.chapters, play: play)
                }
            case .history:
                List { BookHistoryRows(journal: audio.journal, bookID: audio.bookID ?? "", play: play) }
            }
        }
        .navigationTitle(list.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) { BookListPicker(selection: $list) }
        }
        .task(id: audio.bookID) {
            if let bookID = audio.bookID { audio.journal.load(bookID) }
        }
    }

    private func play(from place: BookPlace) {
        audio.jump(to: place)
        dismiss()
    }
}

/// A book's chapters, the current one marked, each starting playback there.
private struct ChapterList: View {
    let audio: AudioEngine
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollViewReader { proxy in
            List(audio.chapters) { chapter in
                PlayerChapterRow(audio: audio, chapter: chapter) {
                    audio.jump(to: chapter)
                    dismiss()
                }
                .id(chapter.id)
            }
            .onAppear {
                if let current = audio.currentChapter { proxy.scrollTo(current.id, anchor: .center) }
            }
        }
    }
}

/// A row of the player's chapter list, on its own so only the rows on screen follow playback.
private struct PlayerChapterRow: View {
    let audio: AudioEngine
    let chapter: AudioChapter
    let jump: () -> Void

    var body: some View {
        Button(action: jump) {
            HStack {
                Text(chapter.displayTitle)
                    .foregroundStyle(chapter.id == audio.currentChapter?.id ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                Spacer()
                Text(AudioTime.clock(audio.end(of: chapter) - chapter.start))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// The songs queued, the one playing marked, each playing from there. Drag to reorder, swipe to remove.
private struct QueueList: View {
    let audio: AudioEngine
    @Environment(\.audioLibrary) private var library
    @Environment(\.dismiss) private var dismiss

    /// Where the songs after the current one start in the queue.
    private var nextStart: Int { min(audio.index + 1, audio.queue.count) }

    var body: some View {
        List {
            if let current = audio.current {
                Section {
                    QueueRow(song: current, isCurrent: true)
                } header: {
                    Text(String(localized: "Now Playing", bundle: .module, comment: "Queue section header."))
                }
            }
            Section {
                if nextStart >= audio.queue.count {
                    Text(
                        String(
                            localized: "Nothing after this. Swipe left on any song to add it here.", bundle: .module,
                            comment: "The queue has no songs after the one playing.")
                    )
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .listRowBackground(Color.clear)
                }
                ForEach(Array(audio.queue[nextStart...].enumerated()), id: \.offset) { offset, song in
                    QueueRow(song: song, isCurrent: false)
                        .contentShape(.rect)
                        .onTapGesture { audio.jump(to: nextStart + offset) }
                        .contextMenu {
                            Button(role: .destructive) {
                                audio.removeFromQueue(at: IndexSet(integer: nextStart + offset))
                            } label: {
                                Label(
                                    String(localized: "Remove from Queue", bundle: .module, comment: "Menu item."),
                                    systemImage: "minus.circle")
                            }
                        }
                }
                .onMove { from, to in
                    audio.moveInQueue(from: IndexSet(from.map { $0 + nextStart }), to: to + nextStart)
                }
                .deleteDisabled(true)
            } header: {
                Label(
                    audio.isShuffled
                        ? String(localized: "Shuffling", bundle: .module, comment: "Queue header while shuffled.")
                        : String(localized: "Next Up", bundle: .module, comment: "Queue section header."),
                    systemImage: audio.isShuffled ? "shuffle" : "list.bullet")
            }
        }
        .environment(\.editMode, .constant(.active))
        .scrollContentBackground(.hidden)
        .navigationTitle(String(localized: "Queue", bundle: .module, comment: "Title of the queue."))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button {
                        Task { await surpriseMe() }
                    } label: {
                        Label(
                            String(localized: "Surprise Me", bundle: .module, comment: "Button that plays random songs."),
                            systemImage: "dice")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .accessibilityLabel(String(localized: "More", bundle: .module, comment: "Menu button."))
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            HStack(spacing: 12) {
                Button {
                    audio.toggleShuffle()
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: "shuffle").font(.title3)
                        Text(String(localized: "Shuffle", bundle: .module, comment: "Button.")).font(.caption)
                    }
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .foregroundStyle(audio.isShuffled ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                }
                .buttonStyle(.glass)
                SleepTimerMenu(audio: audio) {
                    VStack(spacing: 4) {
                        Image(systemName: "timer").font(.title3)
                        if let left = audio.sleepCountdown {
                            Text(timerInterval: left, countsDown: true)
                                .font(.caption.monospacedDigit())
                        } else {
                            Text(String(localized: "Timer", bundle: .module, comment: "Sleep timer button.")).font(.caption)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .foregroundStyle(audio.sleepDeadline != nil ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                }
            }
            .padding(.horizontal)
            .padding(.bottom, 8)
        }
    }

    private func surpriseMe() async {
        guard let library, let songs = try? await library.shuffledSongs(in: nil, limit: 100), !songs.isEmpty
        else { return }
        audio.play(songs: songs, source: MusicSource.surprise)
    }
}

/// A song in the queue: cover, title and artists.
private struct QueueRow: View {
    let song: BaseItemDto
    let isCurrent: Bool

    var body: some View {
        HStack(spacing: 12) {
            AudioCover(item: song, cornerRadius: 4).frame(width: 48)
            VStack(alignment: .leading, spacing: 2) {
                Text(song.name ?? "")
                    .foregroundStyle(isCurrent ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                    .lineLimit(1)
                Text(AudioEngine.artists(of: song))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .listRowBackground(Color.clear)
    }
}

/// The sleep timer's choices, for songs as for books, with whatever label the caller gives it.
private struct SleepTimerMenu<Label: View>: View {
    let audio: AudioEngine
    @ViewBuilder let label: Label

    var body: some View {
        Menu {
            if audio.sleepDeadline != nil || audio.sleepsAtChapterEnd {
                Button(role: .destructive) {
                    audio.setSleepTimer(minutes: nil)
                } label: {
                    SwiftUI.Label(
                        String(localized: "Turn Off Timer", bundle: .module, comment: "Cancels the sleep timer."),
                        systemImage: "moon.zzz")
                }
            }
            ForEach(BookPreferences.sleepTimers, id: \.self) { minutes in
                Button(String(localized: "\(minutes) Minutes", bundle: .module, comment: "Sleep timer choice.")) {
                    audio.setSleepTimer(minutes: minutes)
                }
            }
        } label: {
            label
        }
        .buttonStyle(.glass)
        .accessibilityLabel(String(localized: "Sleep Timer", bundle: .module, comment: "Menu of sleep timers."))
    }
}

/// AirPlay and Bluetooth output picker.
private struct RoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.prioritizesVideoDevices = false
        // The player is dark whatever the phone's appearance.
        view.overrideUserInterfaceStyle = .dark
        view.tintColor = .secondaryLabel
        return view
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}
#endif
