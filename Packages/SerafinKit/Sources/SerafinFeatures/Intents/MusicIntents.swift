import AppIntents
import Foundation
import JellyfinAPI
import SerafinCore
import SerafinPlayback

#if os(iOS)

    /// Plays the mixes Fakeflix puts together.
    @MainActor struct MixPlayer {
        /// The most songs a mix starts with.
        private static let limit = 200

        let desk: IntentDesk

        func play(_ mix: MixChoice) async throws {
            if mix == .dj {
                try await startDJ()
                return
            }
            let songs = try await songs(for: mix)
            guard !songs.isEmpty else { throw musicIsOffline ? IntentError.offline : IntentError.nothingFound }
            try await desk.start { $0.play(songs: Array(songs.prefix(Self.limit))) }
        }

        private func startDJ() async throws {
            await MusicDJ.shared.start(
                audio: try desk.audio, library: try desk.library, downloads: desk.session.audioDownloads,
                viewID: nil, name: desk.session.account?.user.name ?? "")
            guard MusicDJ.shared.isOn else { throw IntentError.nothingFound }
            try await desk.start { _ in }
        }

        private func songs(for mix: MixChoice) async throws -> [BaseItemDto] {
            let saved = desk.session.audioDownloads?.songs.shuffled() ?? []
            guard !musicIsOffline, mix != .downloaded else { return saved }
            do {
                return try await desk.asking { library in
                    switch mix {
                    case .shuffle, .dj, .downloaded: try await library.mixSongs(in: nil).shuffled()
                    case .onRepeat: try await Self.onRepeat(in: library)
                    case .favourites: try await library.musicFavourites(in: nil).songs.shuffled()
                    case .recentlyAdded: try await Self.newest(in: library)
                    case .recentlyPlayed: try await library.recentlyPlayedSongs(in: nil, limit: 50)
                    }
                }
            } catch {
                // Any music at all is nearer what was asked for than none.
                guard mix == .shuffle, !saved.isEmpty else { throw error }
                return saved
            }
        }

        /// The On Repeat playlist's songs. It's made from what's been listened to when it isn't there yet.
        private static func onRepeat(in library: LibraryRepository) async throws -> [BaseItemDto] {
            var playlist = try await library.musicPlaylists().first { $0.name == LibraryRepository.onRepeatName }
            if playlist == nil {
                playlist = try await library.refreshOnRepeat(listens: library.listens())
            }
            guard let id = playlist?.id else { return [] }
            return try await library.playlistSongs(id)
        }

        /// The songs of the newest albums, album by album.
        private static func newest(in library: LibraryRepository) async throws -> [BaseItemDto] {
            var songs: [BaseItemDto] = []
            for id in try await library.recentlyAddedAlbums(in: nil, limit: 5).compactMap(\.id) {
                songs += try await library.tracks(ofAlbum: id)
            }
            return songs
        }
    }

    /// Plays a song, album, artist or playlist.
    public struct PlayMusicIntent: AudioPlaybackIntent {
        public static let title = LocalizedStringResource(
            "Play Music", comment: "Title of a shortcut.")
        public static let description = IntentDescription(
            LocalizedStringResource(
                "Plays a song, album, artist or playlist from your Fakeflix music library, without opening the app.",
                comment: "Description of the Play Music shortcut."),
            categoryName: LocalizedStringResource(
                "Music", comment: "Group of actions in the Shortcuts app."))

        /// The song, album, artist or playlist to play.
        @Parameter(
            title: LocalizedStringResource(
                "Music", comment: "Name of a shortcut's option."),
            description: LocalizedStringResource(
                "The song, album, artist or playlist to play.", comment: "Explains a shortcut's option."),
            requestValueDialog: IntentDialog(
                LocalizedStringResource(
                    "What do you want to listen to?", comment: "Siri's question when Play Music has no name.")))
        public var music: MusicEntity

        /// Whether to play the songs in a random order.
        @Parameter(
            title: LocalizedStringResource(
                "Shuffle", comment: "Name of a shortcut's option."),
            description: LocalizedStringResource(
                "Whether to play the songs in a random order.", comment: "Explains a shortcut's option."),
            default: false)
        public var shuffled: Bool

        public static var parameterSummary: some ParameterSummary {
            Summary("Play \(\.$music)") {
                \.$shuffled
            }
        }

        @Dependency private var session: AppSession

        /// Creates the intent.
        public init() {}

        @MainActor public func perform() async throws -> some IntentResult {
            let desk = try await IntentDesk.open(session)
            let songs = try await desk.songs(of: music)
            try await desk.start { $0.play(songs: songs, shuffled: shuffled, source: music.title) }
            guard music.kind == .song, let song = songs.first, !musicIsOffline else { return .result() }
            // One song asked for by name goes on into music like it, rather than stopping after three minutes.
            let mix = (try? await desk.library.smartMix(from: song, in: nil)) ?? []
            let audio = try desk.audio
            if audio.current?.id == song.id, audio.queue.count == 1 {
                audio.addToQueue(mix.filter { $0.id != song.id })
            }
            return .result()
        }
    }

    /// Plays one of the mixes Fakeflix puts together.
    public struct PlayMixIntent: AudioPlaybackIntent {
        public static let title = LocalizedStringResource(
            "Play a Mix", comment: "Title of a shortcut.")
        public static let description = IntentDescription(
            LocalizedStringResource(
                "Shuffles your whole music library, starts the DJ, or plays On Repeat, your favourites, new music, what you played last or your downloads.",
                comment: "Description of the Play a Mix shortcut."),
            categoryName: LocalizedStringResource(
                "Music", comment: "Group of actions in the Shortcuts app."))

        /// What to play: all of your music, the DJ, On Repeat, favourites, new music, recently played or downloads.
        @Parameter(
            title: LocalizedStringResource(
                "Mix", comment: "Name of a shortcut's option."),
            description: LocalizedStringResource(
                "What to play: all of your music, the DJ, On Repeat, favourites, new music, recently played or downloads.",
                comment: "Explains a shortcut's option."),
            default: .shuffle)
        public var mix: MixChoice

        public static var parameterSummary: some ParameterSummary {
            Summary("Play \(\.$mix)")
        }

        @Dependency private var session: AppSession

        /// Creates the intent.
        public init() {}

        @MainActor public func perform() async throws -> some IntentResult {
            try await MixPlayer(desk: IntentDesk.open(session)).play(mix)
            return .result()
        }
    }

    /// Plays songs like one, or like an album, artist or playlist.
    public struct StartRadioIntent: AudioPlaybackIntent {
        public static let title = LocalizedStringResource(
            "Play Music Like This", comment: "Title of a shortcut.")
        public static let description = IntentDescription(
            LocalizedStringResource(
                "Plays a mix of songs like a song, album, artist or playlist. Left empty, it goes by the song that's playing.",
                comment: "Description of the Play Music Like This shortcut."),
            categoryName: LocalizedStringResource(
                "Music", comment: "Group of actions in the Shortcuts app."))

        /// What the songs should be like. Empty means the song that's playing.
        @Parameter(
            title: LocalizedStringResource(
                "Music", comment: "Name of a shortcut's option."),
            description: LocalizedStringResource(
                "What the songs should be like. Empty means the song that's playing.",
                comment: "Explains a shortcut's option."))
        public var music: MusicEntity?

        public static var parameterSummary: some ParameterSummary {
            Summary("Play music like \(\.$music)")
        }

        @Dependency private var session: AppSession

        /// Creates the intent.
        public init() {}

        @MainActor public func perform() async throws -> some IntentResult {
            let desk = try await IntentDesk.open(session)
            let seed: BaseItemDto
            if let music {
                guard let item = try await desk.asking({ try await $0.musicItems(ids: [music.id]) }).first else {
                    throw IntentError.nothingFound
                }
                seed = item
            } else {
                guard let song = try await desk.loadedMusic().current else { throw IntentError.nothingPlaying }
                seed = song
            }
            let songs = try await desk.asking { try await $0.smartMix(from: seed, in: nil) }
            guard !songs.isEmpty else { throw IntentError.nothingFound }
            try await desk.start { $0.play(songs: songs, source: seed.name) }
            return .result()
        }
    }

    /// Adds music to the queue.
    public struct QueueMusicIntent: AudioPlaybackIntent {
        public static let title = LocalizedStringResource(
            "Add to Queue", comment: "Title of a shortcut.")
        public static let description = IntentDescription(
            LocalizedStringResource(
                "Adds a song, album, artist or playlist to what's playing in Fakeflix, next or at the end.",
                comment: "Description of the Add to Queue shortcut."),
            categoryName: LocalizedStringResource(
                "Music", comment: "Group of actions in the Shortcuts app."))

        /// The song, album, artist or playlist to add.
        @Parameter(
            title: LocalizedStringResource(
                "Music", comment: "Name of a shortcut's option."),
            description: LocalizedStringResource(
                "The song, album, artist or playlist to add.", comment: "Explains a shortcut's option."))
        public var music: MusicEntity

        /// Whether it plays next or after everything else.
        @Parameter(
            title: LocalizedStringResource(
                "Place", comment: "Name of a shortcut's option."),
            description: LocalizedStringResource(
                "Whether it plays next or after everything else.", comment: "Explains a shortcut's option."),
            default: .next)
        public var place: QueuePlaceChoice

        public static var parameterSummary: some ParameterSummary {
            Summary("Add \(\.$music) to the queue, playing \(\.$place)")
        }

        @Dependency private var session: AppSession

        /// Creates the intent.
        public init() {}

        @MainActor public func perform() async throws -> some IntentResult & ProvidesDialog {
            let desk = try await IntentDesk.open(session)
            let songs = try await desk.songs(of: music)
            let audio = try desk.audio
            if !audio.isActive { await audio.restoreMusicSession() }
            if place == .next { audio.playNext(songs) } else { audio.addToQueue(songs) }
            return .result(
                dialog: say(
                    String(
                        localized: "Added \(music.title) to the queue.", bundle: .module,
                        comment: "What Siri says once music is in the queue.")))
        }
    }

    /// Turns shuffle on or off.
    public struct SetShuffleIntent: AudioPlaybackIntent {
        public static let title = LocalizedStringResource(
            "Set Shuffle", comment: "Title of a shortcut.")
        public static let description = IntentDescription(
            LocalizedStringResource(
                "Turns shuffle on or off for the music playing in Fakeflix.",
                comment: "Description of the Set Shuffle shortcut."),
            categoryName: LocalizedStringResource(
                "Music", comment: "Group of actions in the Shortcuts app."))

        /// Whether shuffle is on, off, or the other way from now.
        @Parameter(
            title: LocalizedStringResource(
                "Shuffle", comment: "Name of a shortcut's option."),
            description: LocalizedStringResource(
                "Whether shuffle is on, off, or the other way from now.", comment: "Explains a shortcut's option."),
            default: .on)
        public var state: SwitchChoice

        public static var parameterSummary: some ParameterSummary {
            Summary("Turn shuffle \(\.$state)")
        }

        @Dependency private var session: AppSession

        /// Creates the intent.
        public init() {}

        @MainActor public func perform() async throws -> some IntentResult {
            let desk = try await IntentDesk.open(session)
            let audio = try await desk.loadedMusic()
            audio.setShuffled(state.value(from: audio.isShuffled))
            return .result()
        }
    }

    /// Sets what repeats.
    public struct SetRepeatIntent: AudioPlaybackIntent {
        public static let title = LocalizedStringResource(
            "Set Repeat", comment: "Title of a shortcut.")
        public static let description = IntentDescription(
            LocalizedStringResource(
                "Repeats the song or the whole queue playing in Fakeflix, or turns repeat off.",
                comment: "Description of the Set Repeat shortcut."),
            categoryName: LocalizedStringResource(
                "Music", comment: "Group of actions in the Shortcuts app."))

        /// What to repeat: nothing, all the songs, or the one that's playing.
        @Parameter(
            title: LocalizedStringResource(
                "Repeat", comment: "Name of a shortcut's option."),
            description: LocalizedStringResource(
                "What to repeat: nothing, all the songs, or the one that's playing.",
                comment: "Explains a shortcut's option."),
            default: .all)
        public var mode: RepeatChoice

        public static var parameterSummary: some ParameterSummary {
            Summary("Set repeat to \(\.$mode)")
        }

        @Dependency private var session: AppSession

        /// Creates the intent.
        public init() {}

        @MainActor public func perform() async throws -> some IntentResult {
            let desk = try await IntentDesk.open(session)
            try await desk.loadedMusic().setRepeat(mode.mode)
            return .result()
        }
    }

    /// Makes music a favourite, or stops it being one.
    public struct FavouriteMusicIntent: AppIntent {
        public static let title = LocalizedStringResource(
            "Favourite Music", comment: "Title of a shortcut.")
        public static let description = IntentDescription(
            LocalizedStringResource(
                "Adds a song, album, artist or playlist to your favourites in Fakeflix, or takes it out.",
                comment: "Description of the Favourite Music shortcut."),
            categoryName: LocalizedStringResource(
                "Music", comment: "Group of actions in the Shortcuts app."))

        /// The song, album, artist or playlist.
        @Parameter(
            title: LocalizedStringResource(
                "Music", comment: "Name of a shortcut's option."),
            description: LocalizedStringResource(
                "The song, album, artist or playlist.", comment: "Explains a shortcut's option."))
        public var music: MusicEntity

        /// On to add it to your favourites, off to take it out.
        @Parameter(
            title: LocalizedStringResource(
                "Favourite", comment: "Name of a shortcut's option."),
            description: LocalizedStringResource(
                "On to add it to your favourites, off to take it out.", comment: "Explains a shortcut's option."),
            default: true)
        public var isFavourite: Bool

        public static var parameterSummary: some ParameterSummary {
            Summary("Set favourite to \(\.$isFavourite) for \(\.$music)")
        }

        @Dependency private var session: AppSession

        /// Creates the intent.
        public init() {}

        @MainActor public func perform() async throws -> some IntentResult {
            let desk = try await IntentDesk.open(session)
            try await desk.setFavourite(isFavourite, id: music.id)
            return .result()
        }
    }

    /// Adds music to a playlist.
    public struct AddToPlaylistIntent: AppIntent {
        public static let title = LocalizedStringResource(
            "Add to Playlist", comment: "Title of a shortcut.")
        public static let description = IntentDescription(
            LocalizedStringResource(
                "Adds a song, album or artist to one of your Fakeflix playlists. Left empty, it adds the song that's playing.",
                comment: "Description of the Add to Playlist shortcut."),
            categoryName: LocalizedStringResource(
                "Music", comment: "Group of actions in the Shortcuts app."))

        /// The playlist to add to.
        @Parameter(
            title: LocalizedStringResource(
                "Playlist", comment: "Name of a shortcut's option."),
            description: LocalizedStringResource(
                "The playlist to add to.", comment: "Explains a shortcut's option."))
        public var playlist: PlaylistEntity

        /// What to add. Empty means the song that's playing.
        @Parameter(
            title: LocalizedStringResource(
                "Music", comment: "Name of a shortcut's option."),
            description: LocalizedStringResource(
                "What to add. Empty means the song that's playing.", comment: "Explains a shortcut's option."))
        public var music: MusicEntity?

        public static var parameterSummary: some ParameterSummary {
            Summary("Add \(\.$music) to \(\.$playlist)")
        }

        @Dependency private var session: AppSession

        /// Creates the intent.
        public init() {}

        @MainActor public func perform() async throws -> some IntentResult & ProvidesDialog {
            let desk = try await IntentDesk.open(session)
            let ids: [String]
            if let music {
                ids = try await desk.songs(of: music).compactMap(\.id)
            } else {
                ids = [try await desk.loadedMusic().current?.id].compactMap(\.self)
            }
            guard !ids.isEmpty else { throw IntentError.nothingFound }
            try await desk.asking { try await $0.addToPlaylist(playlist.id, songIDs: ids) }
            return .result(
                dialog: say(
                    String(
                        localized: "Added to \(playlist.title).", bundle: .module,
                        comment: "What Siri says once a song is in a playlist, with the playlist's name.")))
        }
    }

    /// Makes a playlist.
    public struct CreatePlaylistIntent: AppIntent {
        public static let title = LocalizedStringResource(
            "Create Playlist", comment: "Title of a shortcut.")
        public static let description = IntentDescription(
            LocalizedStringResource(
                "Makes a new playlist in Fakeflix, empty or starting with the song that's playing.",
                comment: "Description of the Create Playlist shortcut."),
            categoryName: LocalizedStringResource(
                "Music", comment: "Group of actions in the Shortcuts app."))

        /// What to call the playlist.
        @Parameter(
            title: LocalizedStringResource(
                "Name", comment: "Name of a shortcut's option."),
            description: LocalizedStringResource(
                "What to call the playlist.", comment: "Explains a shortcut's option."))
        public var name: String

        /// Whether the song that's playing goes in it.
        @Parameter(
            title: LocalizedStringResource(
                "Add What's Playing", comment: "Name of a shortcut's option."),
            description: LocalizedStringResource(
                "Whether the song that's playing goes in it.", comment: "Explains a shortcut's option."),
            default: false)
        public var addsCurrentSong: Bool

        public static var parameterSummary: some ParameterSummary {
            Summary("Create the playlist \(\.$name)") {
                \.$addsCurrentSong
            }
        }

        @Dependency private var session: AppSession

        /// Creates the intent.
        public init() {}

        @MainActor public func perform() async throws -> some IntentResult & ProvidesDialog {
            let desk = try await IntentDesk.open(session)
            let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { throw $name.needsValueError() }
            let songs = addsCurrentSong ? [try await desk.loadedMusic().current?.id].compactMap(\.self) : []
            _ = try await desk.asking { try await $0.createPlaylist(named: name, songIDs: songs) }
            return .result(
                dialog: say(
                    String(
                        localized: "Made the playlist \(name).", bundle: .module,
                        comment: "What Siri says once a playlist is made, with its name.")))
        }
    }

    /// Stops the DJ.
    public struct StopDJIntent: AppIntent {
        public static let title = LocalizedStringResource(
            "Stop the DJ", comment: "Title of a shortcut.")
        public static let description = IntentDescription(
            LocalizedStringResource(
                "Stops the DJ in Fakeflix from adding songs and talking. The music carries on.",
                comment: "Description of the Stop the DJ shortcut."),
            categoryName: LocalizedStringResource(
                "Music", comment: "Group of actions in the Shortcuts app."))

        @Dependency private var session: AppSession

        /// Creates the intent.
        public init() {}

        @MainActor public func perform() async throws -> some IntentResult {
            await session.load()
            MusicDJ.shared.stop()
            return .result()
        }
    }

    /// Sets the equaliser.
    public struct SetEqualiserIntent: AppIntent {
        public static let title = LocalizedStringResource(
            "Set Equaliser", comment: "Title of a shortcut.")
        public static let description = IntentDescription(
            LocalizedStringResource(
                "Turns Fakeflix's equaliser off, or on with a preset such as Bass Booster.",
                comment: "Description of the Set Equaliser shortcut."),
            categoryName: LocalizedStringResource(
                "Music", comment: "Group of actions in the Shortcuts app."))

        /// How music should sound, or off.
        @Parameter(
            title: LocalizedStringResource(
                "Preset", comment: "Name of a shortcut's option."),
            description: LocalizedStringResource(
                "How music should sound, or off.", comment: "Explains a shortcut's option."),
            default: .flat)
        public var preset: EqualiserChoice

        public static var parameterSummary: some ParameterSummary {
            Summary("Set the equaliser to \(\.$preset)")
        }

        /// Creates the intent.
        public init() {}

        @MainActor public func perform() async throws -> some IntentResult {
            if let preset = Equaliser.Preset(rawValue: preset.rawValue) {
                Equaliser.shared.choose(preset)
                Equaliser.shared.isOn = true
            } else {
                Equaliser.shared.isOn = false
            }
            return .result()
        }
    }

    /// Sets the crossfade.
    public struct SetCrossfadeIntent: AppIntent {
        public static let title = LocalizedStringResource(
            "Set Crossfade", comment: "Title of a shortcut.")
        public static let description = IntentDescription(
            LocalizedStringResource(
                "Sets for how many seconds songs overlap in Fakeflix. 0 turns crossfade off.",
                comment: "Description of the Set Crossfade shortcut."),
            categoryName: LocalizedStringResource(
                "Music", comment: "Group of actions in the Shortcuts app."))

        /// How long songs overlap, from 0 to 12 seconds.
        @Parameter(
            title: LocalizedStringResource(
                "Seconds", comment: "Name of a shortcut's option."),
            description: LocalizedStringResource(
                "How long songs overlap, from 0 to 12 seconds.", comment: "Explains a shortcut's option."),
            default: 6, inclusiveRange: (0, 12))
        public var seconds: Int

        public static var parameterSummary: some ParameterSummary {
            Summary("Set crossfade to \(\.$seconds) seconds")
        }

        /// Creates the intent.
        public init() {}

        @MainActor public func perform() async throws -> some IntentResult {
            UserDefaults.standard.set(seconds, forKey: AudioEngine.crossfadeKey)
            return .result()
        }
    }

    /// Starts a Jam and gives the link for guests.
    public struct StartJamIntent: AudioPlaybackIntent {
        public static let title = LocalizedStringResource(
            "Start a Jam", comment: "Title of a shortcut.")
        public static let description = IntentDescription(
            LocalizedStringResource(
                "Starts a Jam in Fakeflix and gives its link, so guests can control the music from their own browser. Someone has to send them the link.",
                comment: "Description of the Start a Jam shortcut."),
            categoryName: LocalizedStringResource(
                "Music", comment: "Group of actions in the Shortcuts app."))
        /// It changes things, or shows them, that a locked iPhone shouldn't.
        public static let authenticationPolicy = IntentAuthenticationPolicy.requiresAuthentication

        @Dependency private var session: AppSession
        @Dependency private var lock: AppLock

        /// Creates the intent.
        public init() {}

        @MainActor public func perform() async throws -> some IntentResult & ReturnsValue<URL> {
            guard !lock.isEnabled else { throw IntentError.locked }
            let desk = try await IntentDesk.open(session)
            let jam = Jam.shared
            if !jam.isOn { jam.start(session: desk.session, favourites: nil) }
            let clock = ContinuousClock()
            let deadline = clock.now + .seconds(15)
            while clock.now < deadline {
                if case .failed(let problem) = jam.state { throw IntentError.failed(problem.message) }
                if jam.isOn, let link = jam.link { return .result(value: link) }
                try await Task.sleep(for: .milliseconds(200))
            }
            throw IntentError.failed(JamProblem.unreachable.message)
        }
    }

    /// Ends the Jam.
    public struct EndJamIntent: AppIntent {
        public static let title = LocalizedStringResource(
            "End the Jam", comment: "Title of a shortcut.")
        public static let description = IntentDescription(
            LocalizedStringResource(
                "Ends the Jam in Fakeflix for everyone. The music carries on.",
                comment: "Description of the End the Jam shortcut."),
            categoryName: LocalizedStringResource(
                "Music", comment: "Group of actions in the Shortcuts app."))

        /// Creates the intent.
        public init() {}

        @MainActor public func perform() async throws -> some IntentResult {
            Jam.shared.end()
            return .result()
        }
    }

#endif
