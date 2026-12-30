import SwiftUI

/// What the player's controls do. Each action defaults to doing nothing.
public struct PlayerControlActions {
    /// Puts the player away. A video that's playing carries on in Picture in Picture.
    public var minimize: () -> Void
    /// Toggles between playing and paused.
    public var playPause: () -> Void
    /// Skips back 10 seconds.
    public var skipBackward: () -> Void
    /// Skips forward 10 seconds.
    public var skipForward: () -> Void
    /// Moves playback to a position, when a drag on the scrubber ends.
    public var seek: (Duration) -> Void
    /// Called with true when a drag on the scrubber begins and false when it ends, so the screen keeps the controls
    /// showing meanwhile.
    public var scrubbingChanged: (Bool) -> Void
    /// Plays at another speed, such as 1.5.
    public var setRate: @MainActor (Float) -> Void
    /// Opens the audio and subtitle picker.
    public var showTracks: () -> Void
    /// Starts or stops Picture in Picture.
    public var togglePictureInPicture: () -> Void
    /// Switches the picture between fitting the screen and filling it.
    public var toggleFill: () -> Void
    /// Skips the stretch the skip pill offers, such as the intro.
    public var skipSegment: () -> Void
    /// Plays the next episode the card offers, now.
    public var playNextEpisode: () -> Void
    /// Puts the next episode's card away.
    public var cancelNextEpisode: () -> Void

    /// Creates the set of actions.
    public init(
        minimize: @escaping () -> Void = {},
        playPause: @escaping () -> Void = {},
        skipBackward: @escaping () -> Void = {},
        skipForward: @escaping () -> Void = {},
        seek: @escaping (Duration) -> Void = { _ in },
        scrubbingChanged: @escaping (Bool) -> Void = { _ in },
        setRate: @escaping @MainActor (Float) -> Void = { _ in },
        showTracks: @escaping () -> Void = {},
        togglePictureInPicture: @escaping () -> Void = {},
        toggleFill: @escaping () -> Void = {},
        skipSegment: @escaping () -> Void = {},
        playNextEpisode: @escaping () -> Void = {},
        cancelNextEpisode: @escaping () -> Void = {}
    ) {
        self.minimize = minimize
        self.playPause = playPause
        self.skipBackward = skipBackward
        self.skipForward = skipForward
        self.seek = seek
        self.scrubbingChanged = scrubbingChanged
        self.setRate = setRate
        self.showTracks = showTracks
        self.togglePictureInPicture = togglePictureInPicture
        self.toggleFill = toggleFill
        self.skipSegment = skipSegment
        self.playNextEpisode = playNextEpisode
        self.cancelNextEpisode = cancelNextEpisode
    }
}

/// What the controls offer above the scrubber at the trailing edge while a stretch the server marked plays, whether
/// or not the other controls show.
public enum SegmentPrompt: Hashable, Sendable {
    /// The pill that skips the stretch, such as Skip Intro.
    case skip(SkipSegmentButton.Kind)
    /// The brief notice that Fakeflix skipped one by itself, such as "Skipped intro".
    case skipped(SkipSegmentButton.Kind)
}

/// Where playback is and how it is going, as the player's controls show it.
public struct PlayerControlsStatus: Equatable, Sendable {
    /// Whether playback is running, which decides between the play and pause symbols.
    public var isPlaying: Bool
    /// Whether the player is loading or waiting for data, which shows a spinner in the play button.
    public var isBuffering: Bool
    /// The playback position.
    public var elapsed: Duration
    /// The total running time.
    public var duration: Duration
    /// How far ahead of the start the player has loaded.
    public var buffered: Duration
    /// The playback speed, such as 1.5.
    public var rate: Float

    /// Creates a status.
    public init(
        isPlaying: Bool,
        isBuffering: Bool = false,
        elapsed: Duration,
        duration: Duration,
        buffered: Duration = .zero,
        rate: Float = 1
    ) {
        self.isPlaying = isPlaying
        self.isBuffering = isBuffering
        self.elapsed = elapsed
        self.duration = duration
        self.buffered = buffered
        self.rate = rate
    }
}

/// The playback speeds the player offers.
public enum PlaybackSpeed {
    /// The speeds, slowest first.
    public static let choices: [Float] = [0.75, 1, 1.25, 1.5, 2]

    /// A speed as the player shows it, such as "1.25×".
    public static func label(_ rate: Float, locale: Locale = .current) -> String {
        let number = Double(rate).formatted(.number.precision(.fractionLength(0...2)).locale(locale))
        return String(
            localized: "\(number)×",
            bundle: .module,
            locale: locale,
            comment: "A playback speed, such as 1.25×."
        )
    }
}

/// The player's glass controls, laid over the video: minimize, title, fill, Picture in Picture and AirPlay along the
/// top;
/// skip back, play or pause and skip forward in the middle; the scrubber, the speed and the audio and subtitle
/// button along the bottom.
///
/// All controls share one glass container and always render in dark appearance. The glass gives them their contrast;
/// only the title has none of its own, so a soft shade along the top keeps it readable over a bright scene. A tap on
/// the video between the controls still reaches the screen underneath. On an iPhone held upright the title sits under
/// the top buttons, with the whole width to itself. The AirPlay control is a slot, because the real route picker is a UIKit view that SerafinPlayback
/// provides.
///
/// Hidden controls fade out but stay in place, so a menu open on one of them stays usable. The skip pill, its notice
/// and the next episode's card sit 16 points above the scrubber at the trailing edge, in a glass container of their
/// own, so they stay while the controls are hidden: glass inside the controls' container keeps showing when only
/// its content fades. They materialize as they're offered and dissolve as they go. Where the card would cover skip
/// back, play and skip forward, as on iPhone, those make room by moving to the middle of the space beside it.
///
/// With a hardware keyboard, Space plays and pauses, the left and right arrows skip 10 seconds, and F leaves the
/// full-screen player, as in other video players.
///
/// Dragging the scrubber floats a ``ScrubberPreview`` over the knob: a thumbnail of the frame under the finger when
/// the video has thumbnails, the time, and the name of the chapter the knob is inside. Meanwhile everything but the
/// bottom bar fades, as in the system player, so the preview floats over the video rather than over other glass.
/// The track marks where each chapter starts with a narrow gap.
///
/// Play and pause give a light tap, and dragging the scrubber ticks at each tenth of the way through and where the
/// drag began.
public struct PlayerControls<RoutePicker: View>: View {
    private let title: String
    private let subtitle: String?
    private let status: PlayerControlsStatus
    private let showsPictureInPicture: Bool
    private let fillsScreen: Bool?
    private let showsControls: Bool
    private let segmentPrompt: SegmentPrompt?
    private let nextEpisode: NextEpisodePrompt?
    private let chapters: [ScrubberChapter]
    private let thumbnails: ScrubberThumbnails?
    private let actions: PlayerControlActions
    private let routePicker: RoutePicker
    @State private var playPauseTaps = 0
    /// Where the transport and the next episode's card are, so the transport can make room for the card.
    @State private var layout = TransportLayout()
    /// How far through the track the finger is while it drags the scrubber, or nil when none does. Only the scrubber
    /// and the preview read it, so a drag redraws them alone.
    @State private var scrubbedFraction: Double?
    /// Whether a finger is dragging the scrubber, which changes only as a drag starts and ends.
    @State private var isScrubbing = false
    /// Where the scrubber and its track are, for placing the preview over the knob.
    @State private var scrubberGeometry = ScrubberGeometry()
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    /// Whether the screen is too narrow for the title to share a line with the buttons: an iPhone held upright.
    private var isNarrow: Bool {
        horizontalSizeClass == .compact && verticalSizeClass == .regular
    }

    /// Creates the player controls.
    ///
    /// - Parameters:
    ///   - title: The title of what is playing.
    ///   - subtitle: A second line, such as the series and episode code.
    ///   - status: Where playback is and how it is going.
    ///   - showsPictureInPicture: Whether to offer Picture in Picture, which some devices can't do.
    ///   - fillsScreen: Whether the picture fills the screen, which the fill button shows and switches, or nil for no
    ///     fill button.
    ///   - showsControls: Whether the controls show. Hidden, they fade out, and only the skip pill, its notice or the
    ///     next episode's card stays.
    ///   - segmentPrompt: The skip pill or notice to show above the scrubber, or nil for none.
    ///   - nextEpisode: The next episode to offer on its card above the scrubber, in place of any skip pill, or nil for
    ///     none.
    ///   - chapters: The video's chapters, in order, marked on the track and named in the scrubber's preview.
    ///   - thumbnails: The thumbnails the scrubber's preview shows of the frame under the finger, or nil when the video
    ///     has none, when the preview shows the time alone.
    ///   - actions: What each control does.
    ///   - routePicker: The AirPlay route picker, shown in a glass circle at the top trailing corner.
    public init(
        title: String,
        subtitle: String? = nil,
        status: PlayerControlsStatus,
        showsPictureInPicture: Bool = true,
        fillsScreen: Bool? = nil,
        showsControls: Bool = true,
        segmentPrompt: SegmentPrompt? = nil,
        nextEpisode: NextEpisodePrompt? = nil,
        chapters: [ScrubberChapter] = [],
        thumbnails: ScrubberThumbnails? = nil,
        actions: PlayerControlActions,
        @ViewBuilder routePicker: () -> RoutePicker
    ) {
        self.title = title
        self.subtitle = subtitle
        self.status = status
        self.showsPictureInPicture = showsPictureInPicture
        self.fillsScreen = fillsScreen
        self.showsControls = showsControls
        self.segmentPrompt = segmentPrompt
        self.nextEpisode = nextEpisode
        self.chapters = chapters
        self.thumbnails = thumbnails
        self.actions = actions
        self.routePicker = routePicker()
    }

    /// How the controls fade as a drag on the scrubber starts and ends.
    private var scrubbingFade: Animation {
        Motion.animation(.easeInOut(duration: 0.2), reduceMotion: reduceMotion)
    }

    public var body: some View {
        ZStack {
            shade
                .shown(showsControls && !isScrubbing)
                .animation(scrubbingFade, value: isScrubbing)
            controls
                .shown(showsControls)
            GlassEffectContainer {
                overlay
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            .padding(.trailing, Spacing.medium)
            .padding(.bottom, PlayerLayout.bottomBarClearance)
            .animation(Motion.animation(reduceMotion: reduceMotion), value: segmentPrompt)
            .animation(Motion.animation(reduceMotion: reduceMotion), value: nextEpisode?.card.id)
            // Out of the preview's way while the scrubber is dragged, and back once it's let go.
            .shown(!isScrubbing)
            .animation(scrubbingFade, value: isScrubbing)
            ScrubberPreviewLayer(
                fraction: $scrubbedFraction,
                duration: status.duration,
                chapters: chapters,
                thumbnails: thumbnails,
                geometry: scrubberGeometry
            )
        }
        .coordinateSpace(.named(TransportLayout.space))
        .environment(\.colorScheme, .dark)
        // Symbols and text are white over the video, whatever the app's accent.
        .overVideoTint()
        // Like the system player, the overlay stops growing at the largest standard size; the buttons offer the
        // Large Content Viewer instead.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    /// The soft shade behind the title, which has no glass under it. It never takes a touch.
    private var shade: some View {
        LinearGradient(colors: [.black.opacity(0.5), .clear], startPoint: .top, endPoint: .bottom)
            .frame(height: 170)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    /// The bars and the transport between them. The bottom bar has a glass container of its own, so the rest can
    /// fade while the scrubber is dragged: glass fades only when its whole container does.
    private var controls: some View {
        VStack(spacing: 0) {
            GlassEffectContainer(spacing: Spacing.medium) {
                VStack(spacing: 0) {
                    topBar
                    Spacer(minLength: Spacing.large)
                    transportRow
                    Spacer(minLength: Spacing.large)
                }
            }
            .shown(!isScrubbing)
            .animation(scrubbingFade, value: isScrubbing)
            GlassEffectContainer(spacing: Spacing.medium) {
                bottomBar
            }
        }
        .padding(Spacing.medium)
    }

    /// The next episode's card, or else the skip pill or its notice, materializing in their glass.
    @ViewBuilder private var overlay: some View {
        if let nextEpisode {
            FittingWidth(maximum: layout.cardWidth) {
                NextEpisodeCard(nextEpisode, playNow: actions.playNextEpisode, cancel: actions.cancelNextEpisode)
            }
            .onGeometryChange(for: CGRect.self) {
                $0.frame(in: .named(TransportLayout.space))
            } action: {
                layout.card = $0
            }
            .glassEffectTransition(.materialize)
            // Springs in from its corner; under Reduce Motion it only materializes.
            .transition(reduceMotion ? .identity : .scale(scale: 0.9, anchor: .bottomTrailing))
            .id(nextEpisode.card.id)
        } else {
            prompt
        }
    }

    /// The skip pill, or the notice that a stretch was skipped, materializing in its glass.
    @ViewBuilder private var prompt: some View {
        switch segmentPrompt {
        case .skip(let kind):
            SkipSegmentButton(kind, skip: actions.skipSegment)
                .glassEffectTransition(.materialize)
                .id(segmentPrompt)
        case .skipped(let kind):
            SkippedNotice(kind)
                .glassEffectTransition(.materialize)
                .id(segmentPrompt)
        case nil:
            EmptyView()
        }
    }

    private var topBar: some View {
        VStack(spacing: Spacing.small) {
            HStack(spacing: Spacing.small) {
                GlassIconButton(
                    systemImage: "chevron.down",
                    label: String(
                        localized: "Minimize Player",
                        bundle: .module,
                        comment:
                            "Button that puts the player away; a video that's playing carries on in Picture in Picture."
                    ),
                    action: actions.minimize
                )
                .keyboardShortcut("f", modifiers: [])
                if isNarrow {
                    Spacer(minLength: 0)
                } else {
                    titles
                }
                topTrailingButtons
            }
            if isNarrow {
                titles
            }
        }
    }

    private var titles: some View {
        VStack(spacing: 2) {
            Text(title)
                .typography(.headline)
                .multilineTextAlignment(.center)
                .lineLimit(2)
            if let subtitle {
                Text(subtitle)
                    .typography(.caption)
                    .foregroundStyle(contrast == .increased ? .primary : .secondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(isNarrow ? 2 : 1)
            }
        }
        // Lifted off bright video, as the hero's title is.
        .shadow(color: .black.opacity(0.35), radius: 8, y: 2)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    /// Fill, Picture in Picture and AirPlay, at the top trailing corner.
    @ViewBuilder private var topTrailingButtons: some View {
        if let fillsScreen {
            GlassIconButton(
                systemImage: fillsScreen
                    ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                label: fillsScreen
                    ? String(
                        localized: "Fit to Screen", bundle: .module,
                        comment: "Button that shrinks the video to fit inside the screen, with black bars.")
                    : String(
                        localized: "Fill Screen", bundle: .module,
                        comment: "Button that enlarges the video to fill the screen, cropping its edges."),
                action: actions.toggleFill
            )
            .contentTransition(.symbolEffect(.replace))
        }
        if showsPictureInPicture {
            GlassIconButton(
                systemImage: "pip.enter",
                label: String(
                    localized: "Picture in Picture",
                    bundle: .module,
                    comment: "Button that moves the video into a floating window."
                ),
                action: actions.togglePictureInPicture
            )
        }
        if RoutePicker.self != EmptyView.self {
            // A hidden button gives the route picker, which is UIKit's, exactly the size of its neighbours.
            GlassIconButton(systemImage: "airplayvideo", label: "") {}
                .hidden()
                .overlay {
                    routePicker
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .glassEffect(.regular.interactive(), in: .circle)
                }
        }
    }

    /// Skip back, play or pause and skip forward in the middle of the screen, or in the middle of the space beside the
    /// next episode's card where the card would cover them.
    private var transportRow: some View {
        HStack(spacing: 0) {
            transport
                .onGeometryChange(for: CGSize.self) {
                    $0.size
                } action: {
                    layout.transport = $0
                }
                .frame(maxWidth: .infinity)
            Color.clear
                .frame(width: transportReserve)
        }
        .onGeometryChange(for: CGRect.self) {
            $0.frame(in: .named(TransportLayout.space))
        } action: {
            layout.row = $0
        }
        .animation(Motion.animation(reduceMotion: reduceMotion), value: transportReserve)
    }

    /// The room the transport leaves at the end of its row for the next episode's card.
    private var transportReserve: CGFloat {
        nextEpisode == nil ? 0 : layout.reserve(for: layout.card)
    }

    private var transport: some View {
        HStack(spacing: Spacing.xLarge) {
            GlassIconButton(
                systemImage: "gobackward.10",
                size: 60,
                label: String(
                    localized: "Skip back 10 seconds",
                    bundle: .module,
                    comment: "Button that jumps back 10 seconds."
                ),
                action: actions.skipBackward
            )
            .keyboardShortcut(.leftArrow, modifiers: [])
            GlassIconButton(
                systemImage: status.isPlaying ? "pause.fill" : "play.fill",
                size: 80,
                label: status.isPlaying
                    ? String(localized: "Pause", bundle: .module, comment: "Button that pauses playback.")
                    : String(localized: "Play", bundle: .module, comment: "Button that starts playback."),
                isBusy: status.isBuffering
            ) {
                playPauseTaps += 1
                actions.playPause()
            }
            .keyboardShortcut(.space, modifiers: [])
            .contentTransition(.symbolEffect(.replace))
            .sensoryFeedback(.impact(weight: .light), trigger: playPauseTaps)
            GlassIconButton(
                systemImage: "goforward.10",
                size: 60,
                label: String(
                    localized: "Skip forward 10 seconds",
                    bundle: .module,
                    comment: "Button that jumps forward 10 seconds."
                ),
                action: actions.skipForward
            )
            .keyboardShortcut(.rightArrow, modifiers: [])
        }
    }

    private var bottomBar: some View {
        HStack(spacing: Spacing.small) {
            Scrubber(
                elapsed: status.elapsed,
                duration: status.duration,
                buffered: status.buffered,
                chapters: chapters,
                thumbnails: thumbnails,
                seek: actions.seek,
                scrubbingChanged: { scrubbing in
                    isScrubbing = scrubbing
                    actions.scrubbingChanged(scrubbing)
                },
                scrubbedFraction: $scrubbedFraction,
                geometry: $scrubberGeometry
            )
            SpeedMenu(rate: status.rate, setRate: actions.setRate)
            GlassIconButton(
                systemImage: "captions.bubble",
                label: String(
                    localized: "Audio and Subtitles",
                    bundle: .module,
                    comment: "Button that opens the audio and subtitle picker."
                ),
                action: actions.showTracks
            )
        }
    }
}

extension PlayerControls where RoutePicker == EmptyView {
    /// Creates the player controls without an AirPlay control.
    public init(
        title: String,
        subtitle: String? = nil,
        status: PlayerControlsStatus,
        showsPictureInPicture: Bool = true,
        fillsScreen: Bool? = nil,
        showsControls: Bool = true,
        segmentPrompt: SegmentPrompt? = nil,
        nextEpisode: NextEpisodePrompt? = nil,
        chapters: [ScrubberChapter] = [],
        thumbnails: ScrubberThumbnails? = nil,
        actions: PlayerControlActions
    ) {
        self.init(
            title: title,
            subtitle: subtitle,
            status: status,
            showsPictureInPicture: showsPictureInPicture,
            fillsScreen: fillsScreen,
            showsControls: showsControls,
            segmentPrompt: segmentPrompt,
            nextEpisode: nextEpisode,
            chapters: chapters,
            thumbnails: thumbnails,
            actions: actions
        ) { EmptyView() }
    }
}

/// The preview over the knob while the scrubber is dragged, in a glass container of its own. It materializes and
/// springs up from the knob as the drag starts, under Reduce Motion only materializing, follows the knob without
/// animating, and dissolves as the finger lets go.
private struct ScrubberPreviewLayer: View {
    @Binding var fraction: Double?
    let duration: Duration
    let chapters: [ScrubberChapter]
    let thumbnails: ScrubberThumbnails?
    let geometry: ScrubberGeometry
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        GlassEffectContainer {
            ScrubberPreviewPlacement(knob: knob, top: geometry.bar.minY, isRegular: sizeClass == .regular) {
                preview
            }
        }
        .allowsHitTesting(false)
        .animation(Motion.animation(reduceMotion: reduceMotion), value: fraction == nil)
    }

    /// The preview at the time under the finger, while a finger drags the scrubber.
    @ViewBuilder private var preview: some View {
        if let fraction {
            let position = ScrubberMath.position(at: fraction, in: duration)
            ScrubberPreview(
                position: position,
                chapter: ScrubberMath.chapter(at: position, in: chapters)?.name,
                showsThumbnail: thumbnails != nil,
                thumbnail: thumbnails?.image(position),
                aspectRatio: thumbnails?.aspectRatio ?? 16 / 9
            )
            .glassEffectTransition(.materialize)
            .transition(reduceMotion ? .identity : .scale(scale: 0.85, anchor: .bottom))
        }
    }

    /// Where the knob is across the controls: the end of the track's fill under the finger.
    private var knob: CGFloat {
        geometry.track.minX + geometry.track.width * (fraction ?? 0)
    }
}

/// Where the scrubber and its track sit among the player's controls, in ``TransportLayout/space``, so the preview can
/// float over the knob.
struct ScrubberGeometry: Equatable {
    /// The scrubber's glass capsule.
    var bar = CGRect.zero
    /// The track inside it.
    var track = CGRect.zero
}

/// Where the transport and the next episode's card sit among the player's controls, so the transport can make room
/// for the card where the card would cover it, as on an iPhone on its side.
struct TransportLayout: Equatable {
    /// The coordinate space the frames are in: the whole of the controls.
    static let space = "player-controls"
    /// The space kept between the card and the transport.
    static let gap = Spacing.small
    /// The narrowest the card gets to leave the transport room.
    static let minimumCardWidth: CGFloat = 240

    /// The row the transport sits in the middle of, the controls' full width.
    var row = CGRect.zero
    /// The transport's own size.
    var transport = CGSize.zero
    /// The card's frame, once it has shown.
    var card: CGRect?

    /// The widest the card can be and still leave the transport room beside it, up to
    /// ``NextEpisodeCard/maximumWidth``.
    var cardWidth: CGFloat {
        guard row.width > 0, transport.width > 0 else { return NextEpisodeCard.maximumWidth }
        let room = row.width - transport.width - 2 * Self.gap
        return min(NextEpisodeCard.maximumWidth, max(room, Self.minimumCardWidth))
    }

    /// The room to leave at the trailing end of the row so the transport, centred in what's left, clears `card`: none
    /// when the transport in the middle of the row already does.
    func reserve(for card: CGRect?) -> CGFloat {
        guard let card, row.width > 0, transport != .zero else { return 0 }
        let middle = CGRect(
            x: row.midX - transport.width / 2,
            y: row.midY - transport.height / 2,
            width: transport.width,
            height: transport.height
        )
        guard middle.insetBy(dx: -Self.gap, dy: -Self.gap).intersects(card) else { return 0 }
        return max(row.maxX - card.minX + Self.gap, 0)
    }
}

extension View {
    /// Fades the view out and takes it out of reach of touch and VoiceOver while `isShown` is false, keeping it in
    /// place, so a menu open on it stays usable. Glass fades with it only when its whole container does.
    fileprivate func shown(_ isShown: Bool) -> some View {
        opacity(isShown ? 1 : 0)
            .allowsHitTesting(isShown)
            .accessibilityHidden(!isShown)
    }
}

/// A round glass button holding one symbol, or a spinner while busy.
private struct GlassIconButton: View {
    let systemImage: String
    var size: CGFloat = 44
    let label: String
    var isBusy = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Group {
                if isBusy {
                    ProgressView()
                        .controlSize(size >= 60 ? .large : .regular)
                } else {
                    Image(systemName: systemImage)
                        .font(.system(size: size * 0.4, weight: .semibold))
                }
            }
            .frame(width: size, height: size)
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .accessibilityLabel(label)
        .accessibilityShowsLargeContentViewer {
            Label(label, systemImage: systemImage)
        }
    }
}

/// The playback speed in a glass capsule, opening a menu of the speeds.
private struct SpeedMenu: View {
    let rate: Float
    let setRate: @MainActor (Float) -> Void

    private var title: String {
        String(localized: "Playback Speed", bundle: .module, comment: "Menu that changes how fast the video plays.")
    }

    var body: some View {
        Menu {
            // A closure rather than the action itself: Xcode 26's compiler crashes converting the function value.
            Picker(selection: Binding(get: { rate }, set: { setRate($0) })) {
                ForEach(PlaybackSpeed.choices, id: \.self) { choice in
                    Text(PlaybackSpeed.label(choice)).tag(choice)
                }
            } label: {
                Text(title)
            }
            .pickerStyle(.inline)
        } label: {
            Text(PlaybackSpeed.label(rate))
                .font(.subheadline.monospacedDigit().weight(.semibold))
                .frame(minWidth: 44, minHeight: 44)
        }
        .menuStyle(.button)
        .buttonStyle(.glass)
        .buttonBorderShape(.capsule)
        .accessibilityLabel(title)
        .accessibilityValue(PlaybackSpeed.label(rate))
        .accessibilityShowsLargeContentViewer {
            Label(PlaybackSpeed.label(rate), systemImage: "gauge.with.dots.needle.67percent")
        }
    }
}

/// The playback position: elapsed time, a track and time remaining, on one glass capsule. Dragging along the track
/// shows the time under the finger and seeks there on release; the controls float the preview over the knob
/// meanwhile, and the thumbnails around the finger load as it moves. Chapter starts are gaps in the track.
private struct Scrubber: View {
    let elapsed: Duration
    let duration: Duration
    let buffered: Duration
    let chapters: [ScrubberChapter]
    let thumbnails: ScrubberThumbnails?
    let seek: (Duration) -> Void
    let scrubbingChanged: (Bool) -> Void
    /// How far through the track the finger is while it drags, or nil when none does.
    @Binding var scrubbedFraction: Double?
    /// Where the scrubber and its track are, which it keeps up to date.
    @Binding var geometry: ScrubberGeometry
    /// Where a drag let go, held until the playback position gets there, so the track never jumps back to where
    /// playback was while the seek is under way.
    @State private var releasedFraction: Double?
    @State private var scrubStart: Double = 0
    @State private var detentsPassed = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var trackWidth: CGFloat { geometry.track.width }

    private var isScrubbing: Bool { scrubbedFraction != nil }

    /// The position shown: under the finger while dragging, where it let go until playback gets there, otherwise
    /// where playback is.
    private var shownPosition: Duration {
        (scrubbedFraction ?? releasedFraction).map { ScrubberMath.position(at: $0, in: duration) } ?? elapsed
    }

    /// How far through the track is filled.
    private var shownFraction: Double {
        scrubbedFraction ?? releasedFraction ?? ScrubberMath.fraction(of: elapsed, in: duration)
    }

    var body: some View {
        HStack(spacing: Spacing.small) {
            Text(ScrubberMath.timecode(shownPosition))
                .fixedSize()
            track
            Text(verbatim: "-" + ScrubberMath.timecode(max(duration - shownPosition, .zero)))
                .fixedSize()
        }
        .font(.caption.monospacedDigit().weight(.medium))
        .padding(.horizontal, Spacing.medium)
        .frame(minHeight: 44)
        .glassEffect(.regular, in: .capsule)
        .onGeometryChange(for: CGRect.self) {
            $0.frame(in: .named(TransportLayout.space))
        } action: {
            geometry.bar = $0
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            String(localized: "Playback position", bundle: .module, comment: "Spoken name of the player scrubber.")
        )
        .accessibilityValue(spokenPosition)
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: seek(elapsed + .seconds(10))
            case .decrement: seek(max(elapsed - .seconds(10), .zero))
            @unknown default: break
            }
        }
    }

    /// The position VoiceOver speaks, with the chapter when playback is inside one.
    private var spokenPosition: String {
        let position = String(
            localized: "\(ScrubberMath.timecode(elapsed)) of \(ScrubberMath.timecode(duration))",
            bundle: .module,
            comment: "Spoken playback position, such as 12:34 of 1:39:00."
        )
        guard let chapter = ScrubberMath.chapter(at: elapsed, in: chapters) else { return position }
        return String(
            localized: "\(position), in \(chapter.name)",
            bundle: .module,
            comment: "Spoken playback position and the chapter it's in, such as 12:34 of 1:39:00, in Opening Titles."
        )
    }

    private var track: some View {
        let fraction = shownFraction
        let loaded = ScrubberMath.fraction(of: buffered, in: duration)
        let ticks = ScrubberMath.tickFractions(for: chapters, in: duration, trackWidth: trackWidth)
        return Capsule()
            .fill(.white.opacity(0.25))
            .overlay(alignment: .leading) {
                GeometryReader { proxy in
                    let width = proxy.size.width
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(.white.opacity(0.3))
                            .frame(width: width * loaded)
                        Capsule()
                            .fill(.white)
                            .frame(width: min(width, max(proxy.size.height, width * fraction)))
                    }
                }
            }
            .overlay {
                if !ticks.isEmpty {
                    ChapterTicks(fractions: ticks)
                }
            }
            // The ticks cut through the track and its fill alone.
            .compositingGroup()
            // Only the track's thickness springs as a drag starts and ends; the fill follows the finger and playback
            // without animating, so it never overshoots.
            .animation(Motion.animation(reduceMotion: reduceMotion)) { track in
                track.frame(height: isScrubbing ? 10 : 5)
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(.rect)
            .onGeometryChange(for: CGRect.self) {
                $0.frame(in: .named(TransportLayout.space))
            } action: {
                geometry.track = $0
            }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard trackWidth > 0 else { return }
                        let previous = shownFraction
                        if scrubbedFraction == nil {
                            scrubStart = previous
                            scrubbingChanged(true)
                        }
                        let fraction = min(max(value.location.x / trackWidth, 0), 1)
                        if ScrubberMath.passesDetent(from: previous, to: fraction, start: scrubStart) {
                            detentsPassed += 1
                        }
                        scrubbedFraction = fraction
                        thumbnails?.prepare(ScrubberMath.position(at: fraction, in: duration))
                    }
                    .onEnded { _ in
                        if let scrubbedFraction {
                            releasedFraction = scrubbedFraction
                            seek(ScrubberMath.position(at: scrubbedFraction, in: duration))
                        }
                        scrubbedFraction = nil
                        scrubbingChanged(false)
                    }
            )
            .onChange(of: elapsed) {
                if let releasedFraction,
                    ScrubberMath.hasArrived(at: releasedFraction, from: elapsed, in: duration)
                {
                    self.releasedFraction = nil
                }
            }
            .task(id: releasedFraction) {
                // Should the seek never get there, as when it fails, the track goes back to playback after a moment.
                guard releasedFraction != nil else { return }
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                releasedFraction = nil
            }
            .sensoryFeedback(.selection, trigger: detentsPassed)
    }
}

/// The arithmetic behind the scrubber.
enum ScrubberMath {
    /// How far `position` is through `duration`, from 0 to 1.
    static func fraction(of position: Duration, in duration: Duration) -> Double {
        guard duration > .zero else { return 0 }
        return min(max(position / duration, 0), 1)
    }

    /// Whether playback at `position` has reached `fraction` of the way through `duration`, as after a seek there: within
    /// half a second, or within 0.1% of a long video.
    static func hasArrived(at fraction: Double, from position: Duration, in duration: Duration) -> Bool {
        let target = self.position(at: fraction, in: duration)
        let slack = max(Duration.milliseconds(500), duration / 1000)
        let distance = position > target ? position - target : target - position
        return distance <= slack
    }

    /// The position `fraction` of the way through `duration`, to the millisecond.
    static func position(at fraction: Double, in duration: Duration) -> Duration {
        let clamped = min(max(fraction, 0), 1)
        let milliseconds =
            Double(duration.components.seconds) * 1000
            + Double(duration.components.attoseconds) / 1e15
        return .milliseconds(Int64((milliseconds * clamped).rounded()))
    }

    /// Whether a drag from `old` to `new`, both fractions of the way through, passes a detent: a tenth of the way, the
    /// very start or end, or `start`, where the drag began, so a person can feel their way back to it.
    static func passesDetent(from old: Double, to new: Double, start: Double) -> Bool {
        guard old != new else { return false }
        // The very start is a section of its own, so arriving at it ticks like arriving at the end does.
        func section(_ fraction: Double) -> Int { fraction <= 0 ? -1 : Int((fraction * 10).rounded(.down)) }
        let crossesStart = (old - start) * (new - start) < 0 || (new == start && old != start)
        return section(old) != section(new) || crossesStart
    }

    /// A time as the scrubber shows it, such as "12:34" or "1:39:00".
    static func timecode(_ duration: Duration) -> String {
        duration.formatted(.time(pattern: duration >= .seconds(3600) ? .hourMinuteSecond : .minuteSecond))
    }
}

#if DEBUG
    private struct PlayerControlsSample: View {
        @State private var isPlaying = true
        @State private var elapsed = Duration.seconds(372)
        @State private var rate: Float = 1
        @State private var fillsScreen = false
        var isBuffering = false
        var showsControls = true
        var segmentPrompt: SegmentPrompt?
        var offersNextEpisode = false
        /// Whether the video has chapters and thumbnails, which show as ticks on the track and in the scrubber's
        /// preview while it's dragged.
        var hasChapters = false
        private let card = MockMedia.movies[1]
        private let next = MockMedia.episodes[1]

        private var chapters: [ScrubberChapter] {
            guard hasChapters else { return [] }
            return [
                ScrubberChapter(name: "Opening Titles", start: .zero),
                ScrubberChapter(name: "The Village", start: .seconds(95)),
                ScrubberChapter(name: "The Mountain", start: .seconds(310)),
                ScrubberChapter(name: "The Cave", start: .seconds(540)),
                ScrubberChapter(name: "Closing Credits", start: .seconds(780)),
            ]
        }

        private var thumbnails: ScrubberThumbnails? {
            guard hasChapters else { return nil }
            let image = MockMedia.backdropImage(for: card)
            return ScrubberThumbnails(aspectRatio: 16 / 9) { _ in image }
        }

        /// The next episode, seven seconds from playing by itself.
        private var nextEpisode: NextEpisodePrompt? {
            guard offersNextEpisode else { return nil }
            let countdown = NextEpisodeCountdown(length: .seconds(10), left: .seconds(7), runningFrom: nil)
            return NextEpisodePrompt(
                card: next,
                artwork: MockMedia.backdropImage(for: next),
                tint: MockMedia.tint(for: next),
                countdown: countdown,
                secondsLeft: 7
            )
        }

        var body: some View {
            PlayerControls(
                title: card.title,
                subtitle: card.year.map(String.init),
                status: PlayerControlsStatus(
                    isPlaying: isPlaying,
                    isBuffering: isBuffering,
                    elapsed: elapsed,
                    duration: .seconds(888),
                    buffered: .seconds(520),
                    rate: rate
                ),
                fillsScreen: fillsScreen,
                showsControls: showsControls,
                segmentPrompt: segmentPrompt,
                nextEpisode: nextEpisode,
                chapters: chapters,
                thumbnails: thumbnails,
                actions: PlayerControlActions(
                    playPause: { isPlaying.toggle() },
                    seek: { elapsed = $0 },
                    setRate: { rate = $0 },
                    toggleFill: { fillsScreen.toggle() }
                )
            ) {
                Image(systemName: "airplay.video")
                    .font(.system(size: 17, weight: .semibold))
            }
            .background {
                (MockMedia.backdropImage(for: card) ?? Image(systemName: "film"))
                    .resizable()
                    .scaledToFill()
                    .ignoresSafeArea()
            }
        }
    }

    #Preview("Light") {
        PlayerControlsSample()
    }

    #Preview("Dark", traits: .landscapeLeft) {
        PlayerControlsSample()
            .preferredColorScheme(.dark)
    }

    #Preview("Buffering", traits: .landscapeLeft) {
        PlayerControlsSample(isBuffering: true)
    }

    #Preview("Largest text") {
        PlayerControlsSample()
            .dynamicTypeSize(.accessibility5)
    }

    #Preview("Chapters, light", traits: .landscapeLeft) {
        PlayerControlsSample(hasChapters: true)
    }

    #Preview("Chapters, dark", traits: .landscapeLeft) {
        PlayerControlsSample(hasChapters: true)
            .preferredColorScheme(.dark)
    }

    #Preview("Chapters, largest text") {
        PlayerControlsSample(hasChapters: true)
            .dynamicTypeSize(.accessibility5)
    }

    #Preview("Skip Intro", traits: .landscapeLeft) {
        PlayerControlsSample(segmentPrompt: .skip(.intro))
    }

    #Preview("Skip Intro, controls hidden", traits: .landscapeLeft) {
        PlayerControlsSample(showsControls: false, segmentPrompt: .skip(.intro))
    }

    #Preview("Skipped notice, controls hidden", traits: .landscapeLeft) {
        PlayerControlsSample(showsControls: false, segmentPrompt: .skipped(.recap))
    }

    #Preview("Next episode, iPhone, light", traits: .landscapeLeft) {
        PlayerControlsSample(offersNextEpisode: true)
    }

    #Preview("Next episode, iPhone, dark, controls hidden", traits: .landscapeLeft) {
        PlayerControlsSample(showsControls: false, offersNextEpisode: true)
            .preferredColorScheme(.dark)
    }

    #Preview("Next episode, iPad, light", traits: .fixedLayout(width: 1194, height: 834)) {
        PlayerControlsSample(offersNextEpisode: true)
    }

    #Preview("Next episode, iPad, dark, controls hidden", traits: .fixedLayout(width: 1194, height: 834)) {
        PlayerControlsSample(showsControls: false, offersNextEpisode: true)
            .preferredColorScheme(.dark)
    }

    #Preview("Next episode, largest text", traits: .landscapeLeft) {
        PlayerControlsSample(offersNextEpisode: true)
            .dynamicTypeSize(.accessibility5)
    }
#endif
