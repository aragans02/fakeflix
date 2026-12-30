#if targetEnvironment(macCatalyst)
    import Foundation
    import JellyfinAPI
    import Observation
    import SerafinCore
    import SwiftUI
    import UIKit

    /// Plays video on the Mac with mpv, which opens nearly every file as it is, so the server rarely has to convert.
    /// Movies, episodes, recordings and live channels all play here.
    @Observable @MainActor public final class MacPlayer {
        public private(set) var state = PlaybackState.idle
        public private(set) var elapsed = Duration.zero
        public private(set) var duration = Duration.zero
        public private(set) var buffered = Duration.zero
        public private(set) var rate: Float = 1
        public private(set) var item: BaseItemDto?
        public private(set) var plan: PlaybackPlan?
        public private(set) var failure: (any Error)?
        public private(set) var nextItem: BaseItemDto?
        public private(set) var playsNextEpisodeAutomatically = true
        public private(set) var segments: [PlaybackSegment] = []
        public private(set) var trickplay: TrickplayTiles?
        public private(set) var chapters: [ChapterInfo] = []
        public private(set) var subtitleSelection = SubtitleSelection.off
        public private(set) var isWaiting = false
        public private(set) var fillsScreen = false
        /// Whether what's playing is a live channel, which has no length to seek in.
        public private(set) var isLive = false

        /// Takes over play, pause and seek while watching with a SyncPlay group, whose server decides them for
        /// everyone. Nil when watching alone.
        @ObservationIgnored public var group: (any PlaybackGroup)?

        public var isBuffering: Bool { state == .loading || isWaiting }

        private let client: JellyfinClient
        private let userID: String
        private let authorization: String?
        private let playbackPreferences: (@Sendable () async throws -> PlaybackPreferences)?
        @ObservationIgnored private var core: MPVCore?
        @ObservationIgnored private var listening: Task<Void, Never>?
        @ObservationIgnored private var reporting: Task<Void, Never>?
        @ObservationIgnored private var reporter: ProgressReporter?
        @ObservationIgnored private var generation = 0
        @ObservationIgnored private var hasStarted = false
        @ObservationIgnored private var startsPlaying = true
        @ObservationIgnored let host = MacPlayerHostView()

        /// Creates a player for the signed-in account.
        public init(
            client: JellyfinClient, userID: String, authorization: String?,
            playbackPreferences: (@Sendable () async throws -> PlaybackPreferences)?
        ) {
            self.client = client
            self.userID = userID
            self.authorization = authorization
            self.playbackPreferences = playbackPreferences
        }

        // MARK: - Loading

        /// Plays `item` from `start`.
        ///
        /// - Parameter playing: Whether it starts by itself, or waits paused on its first picture for a group.
        public func load(_ item: BaseItemDto, from start: Duration, maxBitrate: Int?, playing: Bool = true) async {
            await stop()
            generation += 1
            let load = generation
            self.item = item
            isLive = item.type == .tvChannel || item.type == .liveTvChannel
            elapsed = start
            duration = isLive ? .zero : item.runTimeTicks.map(Ticks.duration) ?? .zero
            state = .loading
            startsPlaying = playing
            do {
                guard let itemID = item.id else { throw PlaybackError.notPlayable }
                async let preferences = try? await playbackPreferences?()
                var plan = try await negotiate(itemID, start: start, maxBitrate: maxBitrate)
                guard load == generation else { return close(plan) }
                let account = await preferences
                guard load == generation else { return close(plan) }
                playsNextEpisodeAutomatically = account?.playsNextEpisodeAutomatically ?? true
                let subtitles = PlayerEngine.startingSubtitles(
                    carrying: nil, rules: account.map { SubtitleRules(preferences: $0.languages) }, in: plan)
                guard let core = MPVCore(authorization: authorization) else { throw PlaybackError.playerFailed }
                self.core = core
                host.show(core.layer)
                listen(to: core, load: load)
                core.set("panscan", fillsScreen ? "1" : "0")
                core.set("speed", String(rate))
                plan = plan.with(subtitle: subtitles.serverIndex)
                self.plan = plan
                await PlaybackAudioSession.activate()
                core.load(plan.url, start: start.seconds)
                let reporter = ProgressReporter(client: client, plan: plan)
                self.reporter = reporter
                await reporter.start(at: start, isPaused: !playing)
                startReporting()
                guard load == generation, !isLive else { return }
                async let marked = SegmentRepository(client: client)
                    .segments(of: itemID, isEpisode: item.type == .episode)
                async let details = TrickplayRepository(client: client, userID: userID).details(of: item)
                async let next = NextEpisode(client: client, userID: userID).after(item, orDownloaded: nil)
                let (found, known, following) = await (marked, details, next)
                guard load == generation else { return }
                segments = found
                chapters = known.chapters ?? []
                trickplay = PlayerEngine.serverTrickplay(in: known, mediaSourceID: plan.mediaSourceID)
                nextItem = item.type == .episode ? following : nil
            } catch {
                guard load == generation else { return }
                failure = error
                state = .failed
            }
        }

        /// Asks the server for the original file wherever it allows it, or its stream where it doesn't, as for a
        /// quality cap.
        private func negotiate(_ itemID: String, start: Duration, maxBitrate: Int?) async throws -> PlaybackPlan {
            let bitrate = maxBitrate ?? DeviceProfile.uncappedBitrate
            let profile = DeviceProfile(
                directPlayProfiles: [DirectPlayProfile(type: .video)],
                maxStaticBitrate: bitrate, maxStreamingBitrate: bitrate, name: "Fakeflix for Mac",
                subtitleProfiles: [
                    "srt", "subrip", "ass", "ssa", "vtt", "webvtt", "pgssub", "dvdsub", "dvbsub", "mov_text",
                ]
                .flatMap {
                    [
                        SubtitleProfile(format: $0, method: .embed), SubtitleProfile(format: $0, method: .external),
                    ]
                },
                transcodingProfiles: [
                    TranscodingProfile(
                        protocol: .hls, audioCodec: "aac,eac3,ac3", container: "mp4", context: .streaming,
                        maxAudioChannels: "8", minSegments: 2, type: .video, videoCodec: "hevc,h264")
                ])
            let body = PlaybackInfoDto(
                allowAudioStreamCopy: true, allowVideoStreamCopy: true, deviceProfile: profile, enableDirectPlay: true,
                enableDirectStream: true, enableTranscoding: true, isAutoOpenLiveStream: true,
                maxStreamingBitrate: bitrate, startTimeTicks: Ticks.from(start), userID: userID)
            let response: PlaybackInfoResponse
            do {
                response = try await client.send(Paths.getPostedPlaybackInfo(itemID: itemID, body)).value
            } catch {
                throw SerafinError.translating(error, statuses: [401: .notSignedIn, 404: .notFound])
            }
            if let code = response.errorCode { throw PlaybackError(code) }
            guard let source = response.mediaSources?.first else { throw PlaybackError.notPlayable }
            let url: URL?
            let method: PlaybackPlan.Method
            if source.isSupportsDirectPlay == true || source.transcodingURL == nil {
                var parameters = Paths.GetVideoStreamParameters()
                parameters.isStatic = true
                parameters.mediaSourceID = source.id
                parameters.deviceID = client.configuration.deviceID
                parameters.playSessionID = response.playSessionID
                parameters.liveStreamID = source.liveStreamID
                parameters.tag = source.eTag
                url = client.url(
                    with: Paths.getVideoStream(itemID: itemID, parameters: parameters),
                    queryAPIKey: authorization == nil)
                method = .directPlay
            } else {
                url = source.transcodingURL.flatMap { client.url(path: $0) }
                method = source.isSupportsDirectStream == true ? .directStream : .transcode
            }
            guard let url else { throw PlaybackError.notPlayable }
            return PlaybackPlan(
                itemID: itemID, mediaSource: source, url: url, method: method, playSessionID: response.playSessionID,
                startPosition: start, audioStreamIndex: source.defaultAudioStreamIndex,
                subtitleStreamIndex: source.defaultSubtitleStreamIndex)
        }

        /// Stops playback and tells the server where it stopped.
        public func stop() async {
            generation += 1
            reporting?.cancel()
            reporting = nil
            listening?.cancel()
            listening = nil
            core?.shutDown()
            core = nil
            let finished = reporter
            let stopped = plan
            let position = elapsed
            reporter = nil
            plan = nil
            item = nil
            failure = nil
            nextItem = nil
            segments = []
            chapters = []
            trickplay = nil
            hasStarted = false
            isWaiting = false
            elapsed = .zero
            duration = .zero
            buffered = .zero
            state = .idle
            await finished?.stop(at: position)
            if let stopped { close(stopped) }
        }

        /// Frees the tuner a live channel was using.
        private func close(_ plan: PlaybackPlan) {
            guard let stream = plan.mediaSource.liveStreamID else { return }
            Task { [client] in _ = try? await client.send(Paths.closeLiveStream(liveStreamID: stream)) }
        }

        // MARK: - Controls

        /// Plays or pauses, through the group when watching with one.
        public func togglePlayPause() {
            let plays = state != .playing
            if let group { return group.askToPlay(plays) }
            plays ? play() : pause()
        }

        /// Moves to `position`, through the group when watching with one.
        public func seek(to position: Duration) {
            guard !isLive else { return }
            let target = clamped(position)
            if let group { return group.askToSeek(target) }
            move(to: target)
        }

        /// Moves by `seconds`, back when negative.
        public func skip(by seconds: Double) { seek(to: elapsed + .milliseconds(Int(seconds * 1000))) }

        /// Plays this Mac's copy, whatever a group is doing.
        public func play() {
            startsPlaying = true
            if state == .ended { move(to: .zero) }
            core?.set("pause", "no")
        }

        /// Pauses this Mac's copy, whatever a group is doing.
        public func pause() {
            startsPlaying = false
            core?.set("pause", "yes")
        }

        /// Moves this Mac's copy, whatever a group is doing.
        public func move(to position: Duration) {
            elapsed = clamped(position)
            core?.seek(to: elapsed.seconds)
            report()
        }

        public func setRate(_ rate: Float) {
            self.rate = rate
            core?.set("speed", String(rate))
        }

        public func setFillsScreen(_ fills: Bool) {
            fillsScreen = fills
            core?.set("panscan", fills ? "1" : "0")
        }

        /// Tells the group this Mac has its picture ready, once it does.
        @ObservationIgnored public var didBecomeReady: (() -> Void)?

        private func clamped(_ position: Duration) -> Duration {
            let position = max(position, .zero)
            return duration > .zero ? min(position, duration) : position
        }

        // MARK: - Tracks

        public func selectAudio(_ index: Int) {
            guard let plan else { return }
            self.plan = plan.with(audio: index)
            applyTracks()
        }

        public func selectSubtitles(_ selection: SubtitleSelection) {
            guard let plan else { return }
            self.plan = plan.with(subtitle: selection.serverIndex)
            applyTracks()
        }

        /// Turns the server's stream numbers into mpv's, which count each kind from 1 in the file's order. Subtitles
        /// kept beside the file aren't in it, so they load from the server when picked.
        private func applyTracks() {
            guard let plan, let core else { return }
            if plan.method == .directPlay, let wanted = plan.audioStreamIndex,
                let place = plan.streams(.audio).filter({ $0.isExternal != true })
                    .firstIndex(where: { $0.index == wanted })
            {
                core.set("aid", String(place + 1))
            }
            let index = plan.subtitleStreamIndex ?? -1
            guard index >= 0, let stream = plan.streams(.subtitle).first(where: { $0.index == index }) else {
                core.set("sid", "no")
                subtitleSelection = .off
                return report()
            }
            if stream.isExternal == true || plan.method != .directPlay {
                if let address = subtitleURL(stream, in: plan) {
                    core.command(["sub-add", address.absoluteString, "select"])
                }
            } else if let place = plan.streams(.subtitle).filter({ $0.isExternal != true })
                .firstIndex(where: { $0.index == index })
            {
                core.set("sid", String(place + 1))
            }
            subtitleSelection = .stream(index)
            report()
        }

        private func subtitleURL(_ stream: MediaStream, in plan: PlaybackPlan) -> URL? {
            if let path = stream.deliveryURL, stream.isExternalURL != true { return client.url(path: path) }
            guard let index = stream.index else { return nil }
            let format = stream.codec == "ass" || stream.codec == "ssa" ? "ass" : "srt"
            return client.url(
                path: "/Videos/\(plan.itemID)/\(plan.mediaSourceID)/Subtitles/\(index)/0/Stream.\(format)")
        }

        // MARK: - Events and reports

        private func listen(to core: MPVCore, load: Int) {
            listening = Task { [weak self] in
                for await event in core.events {
                    guard let self, load == generation else { return }
                    handle(event)
                }
            }
        }

        private func handle(_ event: MPVEvent) {
            switch event {
            case .position(let seconds):
                if hasStarted { elapsed = .milliseconds(Int(max(seconds, 0) * 1000)) }
            case .duration(let seconds):
                if !isLive, seconds > 0 { duration = .milliseconds(Int(seconds * 1000)) }
            case .bufferedTo(let seconds):
                buffered = .milliseconds(Int(max(seconds, 0) * 1000))
            case .paused(let paused):
                guard hasStarted, state != .ended else { return }
                state = paused ? .paused : .playing
                report()
            case .waiting(let waiting):
                isWaiting = waiting
            case .restarted:
                if !hasStarted {
                    hasStarted = true
                    state = .paused
                    applyTracks()
                    if startsPlaying { play() }
                } else if state == .ended {
                    state = startsPlaying ? .playing : .paused
                }
                didBecomeReady?()
            case .ended:
                state = .ended
                report()
            case .failed:
                failure = PlaybackError.playerFailed
                state = .failed
            }
        }

        private func startReporting() {
            reporting?.cancel()
            reporting = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: ProgressReporter.interval)
                    guard !Task.isCancelled, let self else { return }
                    if state == .playing { report() }
                }
            }
        }

        private func report() {
            guard hasStarted, let reporter, let plan else { return }
            let position = elapsed
            let isPaused = state != .playing
            Task {
                await reporter.update(plan)
                await reporter.progress(at: position, isPaused: isPaused)
            }
        }
    }

    /// Decides play, pause and seek for everyone watching together.
    @MainActor public protocol PlaybackGroup: AnyObject {
        func askToPlay(_ plays: Bool)
        func askToSeek(_ position: Duration)
    }

    /// Shows a ``MacPlayer``'s picture.
    public struct MacPlayerSurface: UIViewRepresentable {
        private let player: MacPlayer

        public init(player: MacPlayer) { self.player = player }

        public func makeUIView(context: Context) -> UIView { player.host }
        public func updateUIView(_ view: UIView, context: Context) {}
    }

    /// Keeps mpv's layer as large as the view.
    final class MacPlayerHostView: UIView {
        private var picture: MPVLayer?

        func show(_ layer: MPVLayer) {
            picture?.removeFromSuperlayer()
            backgroundColor = .black
            layer.framebufferOnly = true
            layer.backgroundColor = UIColor.black.cgColor
            picture = layer
            self.layer.addSublayer(layer)
            fit()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            fit()
        }

        private func fit() {
            guard let picture else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            picture.contentsScale = traitCollection.displayScale
            // mpv needs a size to start with, even before the view has one.
            picture.frame = bounds.isEmpty ? CGRect(x: 0, y: 0, width: 1280, height: 720) : bounds
            CATransaction.commit()
        }
    }

    extension Duration {
        /// The length in seconds.
        var seconds: Double { Double(components.seconds) + Double(components.attoseconds) / 1e18 }
    }
#endif
