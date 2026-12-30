import Foundation
import JellyfinAPI
import Nuke
import Observation
import SerafinCore
import SerafinDesign
import SerafinPlayback

#if canImport(UIKit)
    import UIKit
#endif

/// What is playing, shared by the full-screen player and Picture in Picture.
///
/// It starts items on the account's ``PlayerEngine`` at their resume point, under the streaming cap Settings gives
/// for the network the device is on, or from their downloaded copy when they're downloaded. Putting the player away
/// hands a playing video to Picture in Picture, or stops it. When playback stops it has every screen reload, so
/// progress and played marks show. Without an engine, as in previews, it only pretends to play.
@Observable @MainActor final class PlaybackCoordinator {
    /// Where to start an item.
    enum Start: Equatable {
        /// Where the user left off, or the beginning when they haven't started.
        case resume
        /// The beginning.
        case beginning
        /// A particular position, as when trying again after a failure.
        case position(Duration)
    }

    /// The movie or episode playing, or nil when nothing is.
    private(set) var nowPlaying: MediaItem?
    /// Whether the full-screen player is showing. Once it's put away while a video plays, Picture in Picture shows the
    /// video instead.
    var isPlayerPresented = false
    /// The control the full-screen player zooms out of and back into, such as the hero's play pill, or nil for the
    /// standard slide up.
    private(set) var zoomSource: String?

    /// Where Settings keeps whether putting the player away hands a playing video to Picture in Picture.
    static let minimizesToPictureInPictureKey = "minimizesToPictureInPicture"
    /// The engine playing for the signed-in account. Nil in previews.
    private(set) var engine: PlayerEngine?
    /// How text subtitles look, as picked in Settings. A change shows straight away on what's playing.
    var subtitleStyle: SubtitleStyle {
        didSet {
            guard subtitleStyle != oldValue else { return }
            subtitleStyle.save(in: defaults)
            engine?.subtitleStyle = subtitleStyle
        }
    }

    #if targetEnvironment(macCatalyst)
        /// Plays streams with mpv. Downloads, and anything mpv can't open, play through ``engine``.
        @ObservationIgnored var macPlayer: MacPlayer?
        /// The group watching together, which starts what's played for everyone.
        @ObservationIgnored var syncPlay: SyncPlay?
        /// Whether what's playing plays with mpv.
        private(set) var usesMacPlayer = false

        /// Plays a live channel or a recording.
        func playLive(_ source: BaseItemDto, title: String, subtitle: String?) {
            guard let macPlayer, let id = source.id else { return }
            loading?.cancel()
            nowPlaying = MediaItem(
                card: MediaCard(id: id, kind: .movie, title: title, overview: subtitle), source: source)
            zoomSource = nil
            isPlayerPresented = true
            usesMacPlayer = true
            loading = Task {
                await engine?.stop()
                guard !Task.isCancelled else { return }
                await macPlayer.load(source, from: .zero, maxBitrate: maxBitrate)
            }
        }

        /// Plays what a group is watching, waiting paused at `position` until the group starts.
        func playForGroup(_ source: BaseItemDto, at position: Duration) {
            guard let macPlayer, let item = MediaItem(source) else { return }
            loading?.cancel()
            nowPlaying = item
            zoomSource = nil
            isPlayerPresented = true
            usesMacPlayer = true
            loading = Task {
                await engine?.stop()
                guard !Task.isCancelled else { return }
                await macPlayer.load(source, from: position, maxBitrate: maxBitrate, playing: false)
            }
        }

        /// Carries on in the system's player with the server converting, when mpv couldn't open something.
        func playWithSystemPlayer() {
            guard let nowPlaying, let source = nowPlaying.source, let engine, let macPlayer else { return }
            let position = macPlayer.elapsed
            let options = PlaybackOptions(maxBitrate: maxBitrate, startPosition: position)
            loading?.cancel()
            usesMacPlayer = false
            loading = Task {
                await macPlayer.stop()
                guard !Task.isCancelled else { return }
                await engine.load(source, options: options)
            }
        }
    #endif

    /// Whether a preview is pretending to play.
    private var isPretending = false
    @ObservationIgnored private var loading: Task<Void, Never>?
    /// Closes the full-screen player once the interface has turned upright.
    @ObservationIgnored private var closing: Task<Void, Never>?
    /// Whether the player is being put away into Picture in Picture, which hasn't started yet.
    @ObservationIgnored private var isDismissingToPictureInPicture = false
    /// Stops playback if Picture in Picture, asked to start, neither starts nor fails.
    @ObservationIgnored private var pictureInPictureFallback: Task<Void, Never>?
    @ObservationIgnored private var media: any MediaSource
    @ObservationIgnored private let actions: MediaActions
    @ObservationIgnored private var artwork: Artwork?
    @ObservationIgnored private var downloads: DownloadCenter?
    @ObservationIgnored private let serverID: String?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let isOnExpensiveNetwork: @MainActor () -> Bool

    /// Creates the coordinator.
    ///
    /// - Parameters:
    ///   - engine: The account's engine, or nil to pretend.
    ///   - media: The library, refreshed when playback stops.
    ///   - actions: Has the screens reload when playback stops.
    ///   - artwork: Loads the artwork the Lock Screen shows.
    ///   - downloads: The account's downloads, whose copies play instead of streams. Nil in previews.
    ///   - serverID: The account's server, whose streaming caps apply. Nil in previews.
    ///   - defaults: Where Settings keeps the streaming caps and the subtitle style.
    ///   - isOnExpensiveNetwork: Whether the device is on cellular or a personal hotspot right now. Nil asks the app's
    ///     network watcher.
    init(
        engine: PlayerEngine? = nil,
        media: any MediaSource = SampleMediaSource(),
        actions: MediaActions = MediaActions(),
        artwork: Artwork? = nil,
        downloads: DownloadCenter? = nil,
        serverID: String? = nil,
        defaults: UserDefaults = .standard,
        isOnExpensiveNetwork: (@MainActor () -> Bool)? = nil
    ) {
        self.engine = engine
        self.media = media
        self.actions = actions
        self.artwork = artwork
        self.downloads = downloads
        self.serverID = serverID
        self.defaults = defaults
        if let isOnExpensiveNetwork {
            self.isOnExpensiveNetwork = isOnExpensiveNetwork
        } else {
            // The watcher starts now rather than at the first video, since it takes a moment to learn the network.
            let network = NetworkWatcher.shared
            // Away from home the stream comes through the internet, often a tunnel, whatever the device is on, so the
            // lower cap applies there too, not only on mobile data.
            self.isOnExpensiveNetwork = { network.isExpensive || !NetworkConditions.shared.isHome }
        }
        subtitleStyle = SubtitleStyle.saved(in: defaults)
        engine?.subtitleStyle = subtitleStyle
    }

    /// Plays through `engine` from now on, with the library, artwork and downloads made with it, as when the account's
    /// server moves to another address. The account's server moves only while nothing plays, so nothing is cut off.
    func reconnect(engine: PlayerEngine?, media: any MediaSource, artwork: Artwork?, downloads: DownloadCenter?) {
        guard engine !== self.engine else { return }
        self.engine = engine
        self.media = media
        self.artwork = artwork
        self.downloads = downloads
        engine?.subtitleStyle = subtitleStyle
    }

    /// Whether playback is running rather than paused.
    var isPlaying: Bool {
        #if targetEnvironment(macCatalyst)
            if usesMacPlayer { return macPlayer?.state == .playing }
        #endif
        guard let engine else { return isPretending }
        return engine.state == .playing
    }

    /// The episode after the one playing, as the next episode's card shows it and Play Next plays it, or nil when
    /// there's none. One the engine took from the downloads, as when the server couldn't say which comes next, shows
    /// as what was saved with it, with its pictures, since the server's can't load.
    var nextItem: MediaItem? {
        #if targetEnvironment(macCatalyst)
            if usesMacPlayer { return macPlayer?.nextItem.flatMap { MediaItem($0) } }
        #endif
        return engine?.nextItem.flatMap { Self.item(for: $0, among: downloads?.offlineItems ?? []) }
    }

    /// `next` as the player shows it: as what was saved with its download, among the account's downloads as `saved`,
    /// when it's the item made from that, and otherwise as the server describes it.
    nonisolated static func item(for next: BaseItemDto, among saved: [MediaItem]) -> MediaItem? {
        if let item = saved.first(where: { $0.id == next.id }), item.source == next {
            return item
        }
        return MediaItem(next)
    }

    /// The most bits per second to stream from the account's server on the current network, or nil for no cap.
    var maxBitrate: Int? {
        PlaybackQuality.saved(onCellular: isOnExpensiveNetwork(), server: serverID, in: defaults).bitsPerSecond
    }

    /// Starts `item` and shows the full-screen player. Only movies and episodes play; a show or season plays from
    /// its page, which knows the episode to start. A downloaded movie or episode plays from its file, with no server.
    ///
    /// - Parameters:
    ///   - zoomSource: The control the player grows out of, or nil to slide up as usual.
    ///   - presentsPlayer: Whether the full-screen player shows. An episode that follows on in Picture in Picture
    ///     stays there.
    ///   - continuing: Whether this carries on from what was playing, as the next episode or a retry, so subtitles
    ///     picked in the player stay as they were rather than going back to Settings' default.
    func play(
        _ item: MediaItem, from start: Start = .resume, zoomSource: String? = nil, presentsPlayer: Bool = true,
        continuing: Bool = false
    ) {
        guard item.card.kind == .movie || item.card.kind == .episode else { return }
        nowPlaying = item
        if presentsPlayer {
            if !isPlayerPresented {
                self.zoomSource = zoomSource
            }
            // A player still closing after a stop would otherwise close on this item, and take its title with it.
            keepClosingPlayer()
            isPlayerPresented = true
        }
        guard let engine, let source = item.source else {
            isPretending = true
            return
        }
        let download = downloads?.playableDownload(of: item.id)
        let copy = download?.copy
        let startPosition = Self.startPosition(of: item, from: start, download: download?.record)
        #if targetEnvironment(macCatalyst)
            if copy == nil, let macPlayer {
                if let syncPlay, syncPlay.isInGroup {
                    isPlayerPresented = false
                    nowPlaying = nil
                    syncPlay.start(source, at: startPosition)
                    return
                }
                usesMacPlayer = true
                loading?.cancel()
                loading = Task.immediate {
                    await engine.stop()
                    guard !Task.isCancelled else { return }
                    await macPlayer.load(source, from: startPosition, maxBitrate: maxBitrate)
                }
                return
            }
            usesMacPlayer = false
        #endif
        let options = PlaybackOptions(maxBitrate: maxBitrate, startPosition: startPosition)
        #if canImport(UIKit)
            engine.pictureInPictureDidStart = { [weak self] in self?.pictureInPictureStarted() }
            engine.restoreFromPictureInPicture = { [weak self] in
                guard let self, nowPlaying != nil else { return }
                presentPlayer()
            }
            engine.pictureInPictureDidClose = { [weak self] in self?.pictureInPictureClosed() }
            // A video in Picture in Picture comes back into the player screen, which now plays this one. Not in the
            // background, where the next episode after one that ended carries on in the floating window.
            if presentsPlayer, engine.isPictureInPictureActive, UIApplication.shared.applicationState == .active {
                engine.stopPictureInPicture()
            }
        #endif
        let card = item.card
        let subtitle = card.episode == nil ? nil : card.eyebrowText
        engine.describe(title: card.title, subtitle: subtitle, artwork: nil)
        loading?.cancel()
        // Started at once, so the engine's change to the new item lands in the same update as its title here. The
        // Lock Screen's artwork loads alongside the video.
        loading = Task.immediate { [artwork] in
            async let lockScreenJPEG = Self.lockScreenArtwork(for: item, from: artwork)
            await engine.load(source, options: options, from: copy, keepsSubtitleChoice: continuing)
            guard !Task.isCancelled, let jpeg = await lockScreenJPEG else { return }
            engine.describe(title: card.title, subtitle: subtitle, artwork: jpeg)
        }
    }

    /// The video ended with the player screen away, as in Picture in Picture, where the next episode's card can't
    /// show: an episode with a next one carries on into it there, when the account plays next episodes by themselves,
    /// and anything else stops.
    func endedWithoutThePlayer() {
        guard !isPlayerPresented, nowPlaying != nil else { return }
        guard let engine, engine.playsNextEpisodeAutomatically, let next = nextItem else {
            stop()
            return
        }
        play(next, from: .beginning, presentsPlayer: false, continuing: true)
    }

    /// Plays the episode after the one that just ended, with the subtitles picked in the player for it.
    func playNext() {
        guard let next = nextItem else {
            stop()
            return
        }
        play(next, from: .beginning, continuing: true)
    }

    /// Tries the item again from where playback was.
    func retry() {
        guard let nowPlaying else { return }
        #if targetEnvironment(macCatalyst)
            if usesMacPlayer, let macPlayer {
                if macPlayer.isLive, let source = nowPlaying.source {
                    playLive(source, title: nowPlaying.card.title, subtitle: nowPlaying.card.overview)
                } else {
                    play(nowPlaying, from: .position(macPlayer.elapsed), continuing: true)
                }
                return
            }
        #endif
        play(nowPlaying, from: engine.map { .position($0.elapsed) } ?? .resume, continuing: true)
    }

    /// Pauses or resumes.
    func togglePlayPause() {
        #if targetEnvironment(macCatalyst)
            if usesMacPlayer {
                macPlayer?.togglePlayPause()
                return
            }
        #endif
        guard let engine else {
            isPretending.toggle()
            return
        }
        engine.togglePlayPause()
    }

    /// Brings back the full-screen player for what is playing, out of Picture in Picture if need be.
    func showPlayer() {
        guard nowPlaying != nil else { return }
        presentPlayer()
        #if canImport(UIKit)
            engine?.stopPictureInPicture()
        #endif
    }

    /// Shows the full-screen player again, as when Picture in Picture hands the video back, which it's already
    /// doing, so it isn't asked to stop as well.
    ///
    /// The control the player first grew out of may have gone by now, with the screen behind changed while the video
    /// was away, so the player comes back as usual rather than zooming out of it.
    private func presentPlayer() {
        zoomSource = nil
        keepClosingPlayer()
        isPlayerPresented = true
    }

    /// Keeps the full-screen player if it's closing, having changed course while the interface turned upright.
    private func keepClosingPlayer() {
        guard closing != nil else { return }
        closing?.cancel()
        closing = nil
        #if os(iOS)
            InterfaceOrientations.playerAppeared()
        #endif
    }

    /// What putting the player away does.
    enum Dismissal: Equatable {
        /// The video carries on in Picture in Picture.
        case pictureInPicture
        /// Playback stops where it is, and the screen behind shows again.
        case stop
    }

    /// What putting the player away does: a video that's playing or paused carries on in Picture in Picture, paused
    /// if it was, when Settings allows it and Picture in Picture can start. Anything else, such as a video still
    /// loading or one that has ended, stops.
    static func dismissal(minimizesToPictureInPicture: Bool, state: PlaybackState, isPictureInPicturePossible: Bool)
        -> Dismissal
    {
        let hasVideo = state == .playing || state == .paused
        return minimizesToPictureInPicture && hasVideo && isPictureInPicturePossible ? .pictureInPicture : .stop
    }

    /// Whether putting the player away hands a playing video to Picture in Picture, as set in Settings: on unless
    /// turned off.
    static func minimizesToPictureInPicture(in defaults: UserDefaults) -> Bool {
        defaults.object(forKey: minimizesToPictureInPictureKey) as? Bool ?? true
    }

    /// Puts the full-screen player away, as its minimize button and a swipe down do. A video that's playing or paused
    /// carries on in Picture in Picture when Settings allows it and Picture in Picture can start, and the player
    /// screen goes once it has; closing the floating window stops it. Otherwise playback stops where it is, the server
    /// hears where, and the screen behind shows again.
    func dismissPlayer() {
        #if canImport(UIKit)
            if let engine, engine.state != .idle,
                Self.dismissal(
                    minimizesToPictureInPicture: Self.minimizesToPictureInPicture(in: defaults),
                    state: engine.state,
                    isPictureInPicturePossible: engine.isPictureInPicturePossible
                ) == .pictureInPicture
            {
                isDismissingToPictureInPicture = true
                engine.startPictureInPicture()
                // The player doesn't stay up waiting for a Picture in Picture that neither starts nor fails.
                pictureInPictureFallback?.cancel()
                pictureInPictureFallback = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(2))
                    guard !Task.isCancelled, let self, isDismissingToPictureInPicture else { return }
                    isDismissingToPictureInPicture = false
                    stop()
                }
                return
            }
        #endif
        stop()
    }

    /// Picture in Picture has the video. Started in the app, from its button or by putting the player away, the
    /// player screen goes. Started by going home, the screen stays: putting it away in the background left it half
    /// gone, and coming back from Picture in Picture then showed a black screen.
    private func pictureInPictureStarted() {
        pictureInPictureFallback?.cancel()
        isDismissingToPictureInPicture = false
        #if canImport(UIKit)
            guard UIApplication.shared.applicationState == .active else { return }
        #endif
        closePlayer()
    }

    /// Picture in Picture ended without coming back to the app, or couldn't start. With no player screen to come
    /// back to, nothing is left to watch, so playback stops. With one, as when the app went home with the player up,
    /// the video waits there.
    private func pictureInPictureClosed() {
        pictureInPictureFallback?.cancel()
        let wasDismissing = isDismissingToPictureInPicture
        isDismissingToPictureInPicture = false
        guard nowPlaying != nil, !isPlayerPresented || wasDismissing else { return }
        stop()
    }

    /// Hides the full-screen player, then runs `closed`. On iPhone the interface first turns upright, so the player
    /// shrinks away in the same orientation as the screen behind it rather than over a sideways one.
    private func closePlayer(then closed: @escaping @MainActor () -> Void = {}) {
        #if os(iOS)
            if InterfaceOrientations.playerWillClose() {
                closing?.cancel()
                closing = Task { [weak self] in
                    try? await Task.sleep(for: Self.turnDuration)
                    guard !Task.isCancelled, let self else { return }
                    closing = nil
                    isPlayerPresented = false
                    closed()
                }
                return
            }
        #endif
        isPlayerPresented = false
        closed()
    }

    /// How long the interface takes to turn upright.
    private static let turnDuration = Duration.milliseconds(400)

    /// Stops playback, closes the player and Picture in Picture, and has the screens reload to show the new progress.
    /// Progress made playing a download is sent to the server first, when it answers.
    func stop() {
        loading?.cancel()
        loading = nil
        pictureInPictureFallback?.cancel()
        isDismissingToPictureInPicture = false
        isPretending = false
        if isPlayerPresented {
            // The title stays until the player has gone, so the screen doesn't empty while it turns upright.
            closePlayer { [weak self] in self?.nowPlaying = nil }
        } else {
            nowPlaying = nil
        }
        #if targetEnvironment(macCatalyst)
            if usesMacPlayer {
                usesMacPlayer = false
                syncPlay?.stoppedWatching()
                Task { [media, actions, macPlayer] in
                    await macPlayer?.stop()
                    await media.refresh()
                    actions.reload()
                }
                return
            }
        #endif
        guard let engine else { return }
        let playedDownload = engine.plan?.isDownloaded == true
        Task { [media, actions, downloads] in
            await engine.stop()
            if playedDownload {
                await downloads?.syncPlayback()
            }
            await media.refresh()
            actions.reload()
        }
    }

    /// Where `item` starts. Resuming its `download`, when it last stopped on this device after the server last heard
    /// of it being played, starts where it stopped here.
    static func startPosition(of item: MediaItem, from start: Start, download: DownloadRecord? = nil) -> Duration {
        switch start {
        case .beginning:
            return .zero
        case .position(let position):
            return max(position, .zero)
        case .resume:
            let userData = item.source?.userData
            if let playback = download?.playback, userData?.lastPlayedDate.map({ playback.changed > $0 }) ?? true {
                return playback.resumePosition(runtime: download?.metadata.runtime ?? item.card.runtime)
            }
            guard let ticks = userData?.playbackPositionTicks, ticks > 0 else { return .zero }
            return Ticks.duration(ticks)
        }
    }

    /// A JPEG of the item's thumbnail for the Lock Screen, or nil when it can't be had: the server's, or for an item
    /// shown from what was saved with its download, the picture saved with it.
    private static func lockScreenArtwork(for item: MediaItem, from artwork: Artwork?) async -> Data? {
        #if canImport(UIKit)
            let width: CGFloat = 600
            let request: ImageRequest? =
                if let saved = item.savedArtwork {
                    saved.url(for: .landscape).map { Artwork.request(file: $0, width: width, scale: 1) }
                } else {
                    item.source.flatMap { artwork?.request(.landscape, of: $0, width: width, scale: 1) }
                }
            guard let artwork, let request, let image = try? await artwork.pipeline.image(for: request) else {
                return nil
            }
            return image.jpegData(compressionQuality: 0.85)
        #else
            return nil
        #endif
    }
}
