import Foundation
import JellyfinAPI
import SerafinCore
import SerafinDesign
import SerafinPlayback
import Testing

@testable import SerafinFeatures

@MainActor
@Suite struct PlayerScreenModelTests {
    private let screen = PlayerScreenModel()

    @Test func aTapHidesAndShowsTheControls() {
        #expect(screen.controlsVisible)
        screen.toggleControls()
        #expect(!screen.controlsVisible)
        screen.touched()
        #expect(screen.controlsVisible)
        #expect(screen.interaction == 2)
    }

    @Test func theControlsHideWhilePlaying() async {
        await screen.hideControlsLater(whilePlaying: true, after: .milliseconds(1))
        #expect(!screen.controlsVisible)
    }

    @Test func theControlsStayWhilePausedOrScrubbing() async {
        await screen.hideControlsLater(whilePlaying: false, after: .milliseconds(1))
        #expect(screen.controlsVisible)
        screen.scrubbingChanged(true)
        await screen.hideControlsLater(whilePlaying: true, after: .milliseconds(1))
        #expect(screen.controlsVisible)
    }

    @Test func anotherTouchCancelsTheWait() async {
        let wait = Task { await screen.hideControlsLater(whilePlaying: true, after: .seconds(5)) }
        wait.cancel()
        await wait.value
        #expect(screen.controlsVisible)
    }

    @Test func aDoubleTapShowsItsSideForAMoment() async {
        screen.skipped(.forward)
        #expect(screen.skip == .forward)
        #expect(screen.skipCount == 1)
        await screen.clearSkipLater(after: .milliseconds(1))
        #expect(screen.skip == nil)
    }
}

@Suite struct TrackChoicesTests {
    private let english = Locale(identifier: "en_US")

    @Test func tracksAreNamedByLanguageWithTheirFormatBeneath() throws {
        let stream = MediaStream(
            channelLayout: "5.1", codec: "eac3", index: 1, language: "eng", title: "Commentary", type: .audio)
        let choice = try #require(TrackChoices.choice(for: stream, locale: english))
        #expect(choice.id == 1)
        #expect(choice.title == "English")
        #expect(choice.detail == "Commentary · Dolby Digital Plus · 5.1")
    }

    @Test func whatATracksNameAlreadySaysIsntRepeated() throws {
        let stream = MediaStream(
            channelLayout: "5.1", codec: "aac", index: 1, language: "eng", title: "Surround 5.1", type: .audio)
        #expect(try #require(TrackChoices.choice(for: stream, locale: english)).detail == "Surround 5.1 · AAC")
    }

    @Test func forcedAndHearingImpairedSubtitlesSaySo() throws {
        let stream = MediaStream(
            codec: "subrip", index: 4, isForced: true, isHearingImpaired: true, language: "spa", type: .subtitle)
        let choice = try #require(TrackChoices.choice(for: stream, locale: english))
        #expect(choice.title == "Spanish")
        #expect(choice.detail == "Forced · SDH · SRT")
    }

    @Test func aTrackWithoutALanguageOrNameIsNumbered() throws {
        let stream = MediaStream(index: 3, type: .audio)
        #expect(try #require(TrackChoices.choice(for: stream, locale: english)).title == "Track 3")
        #expect(TrackChoices.choice(for: MediaStream(type: .audio), locale: english) == nil)
    }

    @Test func thePickerChecksTheSubtitlesShowing() {
        let streams = [MediaStream(index: 2, type: .subtitle)]
        let off = TrackChoices(
            audioStreams: [MediaStream(index: 1, type: .audio)], subtitleStreams: streams, selectedAudio: 1,
            subtitles: .off, locale: english)
        #expect(off.selectedAudio == 1)
        #expect(off.selectedSubtitles == .off)
        #expect(off.subtitles.map(\.id) == [2])
        #expect(off.generatedSubtitles == nil)
        // A track on its way shows as pending while the one before stays checked.
        let switching = TrackChoices(
            audioStreams: [], subtitleStreams: streams, selectedAudio: nil, subtitles: .off, pending: .stream(2),
            locale: english)
        #expect(switching.selectedSubtitles == .off)
        #expect(switching.pendingSubtitles == .track(2))
        #expect(TrackChoices.selection(.track(2)) == .stream(2))
        #expect(TrackChoices.selection(.generated) == .generated)
    }

    @Test func identicalTextTracksFromTheServersStreamShowOnce() {
        let streams = [
            MediaStream(codec: "subrip", deliveryMethod: .hls, index: 19, language: "deu", type: .subtitle),
            MediaStream(codec: "subrip", deliveryMethod: .hls, index: 20, language: "deu", type: .subtitle),
            MediaStream(codec: "subrip", deliveryMethod: .hls, index: 21, language: "eng", type: .subtitle),
            MediaStream(codec: "pgssub", deliveryMethod: .encode, index: 22, language: "deu", type: .subtitle),
        ]
        let merged = TrackChoices(
            audioStreams: [], subtitleStreams: streams, selectedAudio: nil, subtitles: .stream(20),
            mergesTextTracks: true, locale: english)
        // AVPlayer can't tell the two German text tracks apart, so they're one row, checked for either.
        #expect(merged.subtitles.map(\.id) == [19, 21, 22])
        #expect(merged.selectedSubtitles == .track(19))
        // Playing the original file, each track is its own.
        let file = TrackChoices(
            audioStreams: [], subtitleStreams: streams, selectedAudio: nil, subtitles: .stream(20), locale: english)
        #expect(file.subtitles.map(\.id) == [19, 20, 21, 22])
        #expect(file.selectedSubtitles == .track(20))
    }

    @Test func generatedSubtitlesOfferOneRowNamingTheirLanguage() throws {
        let choices = TrackChoices(
            audioStreams: [], subtitleStreams: [], selectedAudio: nil, subtitles: .generated,
            generated: GeneratedSubtitles(languageTag: "en-US"), locale: english)
        let row = try #require(choices.generatedSubtitles)
        #expect(row.title == "Generated")
        #expect(row.detail == "English · Created from the audio")
        #expect(choices.selectedSubtitles == .generated)
        let unknown = TrackChoices.choice(for: GeneratedSubtitles(languageTag: nil), locale: english)
        #expect(unknown.detail == "Created from the audio")
        let translated = TrackChoices.choice(
            for: GeneratedSubtitles(languageTag: "es-MX", isTranslation: true), locale: english)
        #expect(translated.detail == "Spanish · Translated from the audio")
    }

    @Test func channelLayoutsReadTheWayPeopleSayThem() {
        #expect(TrackChoices.channelsName("stereo") == "Stereo")
        #expect(TrackChoices.channelsName("5.1(side)") == "5.1")
        #expect(TrackChoices.formatName("truehd") == "Dolby TrueHD")
        #expect(TrackChoices.formatName("mystery") == "MYSTERY")
    }
}

/// A network whose cost a test can change.
@MainActor private final class Network {
    var isExpensive = false
}

@MainActor
@Suite struct PlaybackCoordinatorTests {
    private let defaults: UserDefaults

    init() throws {
        let suite = "uk.aragan.fakeflix.tests.\(UUID().uuidString)"
        defaults = try #require(UserDefaults(suiteName: suite))
    }

    private func episode(positionTicks: Int?, lastPlayed: Date? = nil) throws -> MediaItem {
        let userData = UserItemDataDto(key: "key", lastPlayedDate: lastPlayed, playbackPositionTicks: positionTicks)
        let item = BaseItemDto(
            id: "aaaa1111", name: "A Scandal in Bohemia", seriesID: "bbbb2222", seriesName: "Sherlock Holmes",
            type: .episode, userData: userData)
        return try #require(MediaItem(item))
    }

    @Test func resumingStartsWhereTheServerSaysPlaybackStopped() throws {
        let item = try episode(positionTicks: 9_000_000_000)
        #expect(PlaybackCoordinator.startPosition(of: item, from: .resume) == .seconds(900))
        #expect(PlaybackCoordinator.startPosition(of: item, from: .beginning) == .zero)
        #expect(PlaybackCoordinator.startPosition(of: item, from: .position(.seconds(42))) == .seconds(42))
        #expect(PlaybackCoordinator.startPosition(of: try episode(positionTicks: nil), from: .resume) == .zero)
    }

    /// A download of the episode, fifty minutes long, that last stopped playing at `position` on `changed`.
    private func download(stoppedAt position: Duration, on changed: Date) -> DownloadRecord {
        DownloadRecord(
            key: SessionKey(serverID: "server", userID: "user"), itemID: "aaaa1111", mediaSourceID: "aaaa1111",
            fileExtension: "mp4", state: .finished,
            metadata: DownloadMetadata(title: "A Scandal in Bohemia", kind: .episode, runtime: .seconds(3000)),
            playback: DownloadPlayback(position: position, changed: changed))
    }

    @Test func aDownloadResumesWhereItLastStoppedOnTheDevice() throws {
        let serverDate = Date(timeIntervalSince1970: 1_790_000_000)
        let item = try episode(positionTicks: 9_000_000_000, lastPlayed: serverDate)
        // Played on a plane the day after the server last heard of it, it resumes where it stopped there.
        let later = download(stoppedAt: .seconds(1500), on: serverDate.addingTimeInterval(86_400))
        #expect(PlaybackCoordinator.startPosition(of: item, from: .resume, download: later) == .seconds(1500))
        // Played on another device since, the server's place wins.
        let earlier = download(stoppedAt: .seconds(1500), on: serverDate.addingTimeInterval(-86_400))
        #expect(PlaybackCoordinator.startPosition(of: item, from: .resume, download: earlier) == .seconds(900))
        // Never played anywhere else, the device's place stands.
        let unplayed = try episode(positionTicks: nil)
        #expect(PlaybackCoordinator.startPosition(of: unplayed, from: .resume, download: earlier) == .seconds(1500))
        // Watched to the end, it starts over.
        let watched = download(stoppedAt: .seconds(2990), on: serverDate.addingTimeInterval(86_400))
        #expect(PlaybackCoordinator.startPosition(of: item, from: .resume, download: watched) == .zero)
        // Starting over, or at a chosen position, takes neither.
        #expect(PlaybackCoordinator.startPosition(of: item, from: .beginning, download: later) == .zero)
        let chosen = PlaybackCoordinator.startPosition(of: item, from: .position(.seconds(42)), download: later)
        #expect(chosen == .seconds(42))
    }

    @Test func theStreamingCapFollowsTheNetwork() {
        let network = Network()
        let playback = PlaybackCoordinator(defaults: defaults, isOnExpensiveNetwork: { network.isExpensive })
        #expect(playback.maxBitrate == nil)
        network.isExpensive = true
        #expect(playback.maxBitrate == 8_000_000)
        defaults.set(PlaybackQuality.mbps2.rawValue, forKey: PlaybackQuality.cellularKey)
        #expect(playback.maxBitrate == 2_000_000)
    }

    @Test func withoutAnEnginePlaybackOnlyPretends() throws {
        let playback = PlaybackCoordinator(defaults: defaults, isOnExpensiveNetwork: { false })
        let item = try episode(positionTicks: nil)
        playback.play(item)
        #expect(playback.nowPlaying?.id == item.id)
        #expect(playback.isPlayerPresented)
        #expect(playback.isPlaying)
        playback.togglePlayPause()
        #expect(!playback.isPlaying)
        playback.isPlayerPresented = false
        playback.showPlayer()
        #expect(playback.isPlayerPresented)
        playback.stop()
        #expect(playback.nowPlaying == nil)
        #expect(!playback.isPlayerPresented)
    }

    @Test func thePlayerGrowsOutOfTheControlThatOpenedIt() throws {
        let playback = PlaybackCoordinator(defaults: defaults, isOnExpensiveNetwork: { false })
        let item = try episode(positionTicks: nil)
        playback.play(item, zoomSource: "hero-play-1")
        #expect(playback.zoomSource == "hero-play-1")
        // Playing on, as Up Next does, keeps the control the player came from.
        playback.play(item, zoomSource: "something-else")
        #expect(playback.zoomSource == "hero-play-1")
        // Coming back from Picture in Picture, the control may have gone, so the player comes back as usual.
        playback.isPlayerPresented = false
        playback.showPlayer()
        #expect(playback.isPlayerPresented)
        #expect(playback.zoomSource == nil)
    }

    @Test func puttingThePlayerAwayHandsAPlayingOrPausedVideoToPictureInPictureOnlyWhenItCan() {
        for state in [PlaybackState.playing, .paused] {
            #expect(
                PlaybackCoordinator.dismissal(
                    minimizesToPictureInPicture: true, state: state, isPictureInPicturePossible: true)
                    == .pictureInPicture)
        }
        // Turned off in Settings, or with Picture in Picture unable to start, playback stops instead.
        #expect(
            PlaybackCoordinator.dismissal(
                minimizesToPictureInPicture: false, state: .paused, isPictureInPicturePossible: true) == .stop)
        #expect(
            PlaybackCoordinator.dismissal(
                minimizesToPictureInPicture: true, state: .playing, isPictureInPicturePossible: false) == .stop)
        // So does a video still loading, one that has ended, or one that failed.
        for state in [PlaybackState.loading, .ready, .ended, .failed, .idle] {
            #expect(
                PlaybackCoordinator.dismissal(
                    minimizesToPictureInPicture: true, state: state, isPictureInPicturePossible: true) == .stop)
        }
    }

    @Test func pictureInPictureIsOnUntilTurnedOffInSettings() {
        #expect(PlaybackCoordinator.minimizesToPictureInPicture(in: defaults))
        defaults.set(false, forKey: PlaybackCoordinator.minimizesToPictureInPictureKey)
        #expect(!PlaybackCoordinator.minimizesToPictureInPicture(in: defaults))
    }

    @Test func aFilmEndingInPictureInPictureStops() throws {
        let playback = PlaybackCoordinator(defaults: defaults, isOnExpensiveNetwork: { false })
        playback.play(try episode(positionTicks: nil))
        // On the player screen, the screen itself handles the end.
        playback.endedWithoutThePlayer()
        #expect(playback.nowPlaying != nil)
        // Away from it, with nothing to follow, playback stops.
        playback.isPlayerPresented = false
        playback.endedWithoutThePlayer()
        #expect(playback.nowPlaying == nil)
    }

    @Test func puttingThePlayerAwayWithoutPictureInPictureStopsAndGoesBack() throws {
        let playback = PlaybackCoordinator(defaults: defaults, isOnExpensiveNetwork: { false })
        playback.play(try episode(positionTicks: nil))
        playback.dismissPlayer()
        #expect(playback.nowPlaying == nil)
        #expect(!playback.isPlayerPresented)
    }

    @Test func showsAndSeasonsDontPlayThemselves() throws {
        let playback = PlaybackCoordinator(defaults: defaults, isOnExpensiveNetwork: { false })
        let show = try #require(MediaItem(BaseItemDto(id: "cccc3333", name: "Sherlock Holmes", type: .series)))
        playback.play(show)
        #expect(playback.nowPlaying == nil)
        #expect(!playback.isPlayerPresented)
    }
}

@Suite struct PlaybackQualityTests {
    @Test func aCapNobodyPickedIsTheDefault() throws {
        let defaults = try #require(UserDefaults(suiteName: "uk.aragan.fakeflix.tests.\(UUID().uuidString)"))
        #expect(PlaybackQuality.saved(onCellular: false, server: nil, in: defaults) == .maximum)
        #expect(PlaybackQuality.saved(onCellular: true, server: nil, in: defaults) == .mbps8)
        defaults.set(PlaybackQuality.mbps20.rawValue, forKey: PlaybackQuality.wifiKey)
        #expect(PlaybackQuality.saved(onCellular: false, server: nil, in: defaults) == .mbps20)
        defaults.set(123, forKey: PlaybackQuality.wifiKey)
        #expect(PlaybackQuality.saved(onCellular: false, server: nil, in: defaults) == .maximum)
    }
}

@Suite struct PlaybackDeliveryTests {
    @Test func eachMethodHasItsDelivery() {
        #expect(PlaybackDelivery(.directPlay) == .directPlay)
        #expect(PlaybackDelivery(.directStream) == .repackaged)
        #expect(PlaybackDelivery(.transcode) == .transcoding)
    }
}

@Suite struct SkipPillMappingTests {
    @Test func everyMarkedStretchGetsItsOwnPill() {
        #expect(SkipSegmentButton.Kind(PlaybackSegment.Kind.intro) == .intro)
        #expect(SkipSegmentButton.Kind(PlaybackSegment.Kind.recap) == .recap)
        #expect(SkipSegmentButton.Kind(PlaybackSegment.Kind.credits) == .credits)
        #expect(SkipSegmentButton.Kind(PlaybackSegment.Kind.preview) == .preview)
        #expect(SkipSegmentButton.Kind(PlaybackSegment.Kind.advert) == .advert)
        #expect(SkipSegmentButton.Kind(PlaybackSegment.Kind.unknown) == .unknown)
    }
}
