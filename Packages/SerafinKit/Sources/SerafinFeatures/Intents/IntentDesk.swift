import AppIntents
import Foundation
import JellyfinAPI
import SerafinCore
import SerafinPlayback

/// Words for Siri to say, already in the user's language.
func say(_ words: String) -> IntentDialog {
    IntentDialog(LocalizedStringResource("\(words)", comment: "Text from the library or the app, shown as it is."))
}

#if os(iOS)

    /// What the music, book and playback intents share: the signed-in account's library and players, asked in a way
    /// that copes with the device having left home, or having no connection at all.
    @MainActor struct IntentDesk {
        /// How long an intent waits for sound before it leaves the player to it. Siri gives up a little later.
        static let startDeadline = Duration.seconds(8)

        let session: AppSession

        /// The desk of whoever is signed in, once the saved account has loaded. Siri may have started the app just
        /// now, in the background.
        ///
        /// - Throws: ``IntentError/signedOut`` when no one is signed in.
        static func open(_ session: AppSession) async throws -> IntentDesk {
            await session.load()
            guard session.library != nil, session.audio != nil else { throw IntentError.signedOut }
            return IntentDesk(session: session)
        }

        /// The library. It changes when the account's server moves to another address, so it isn't held on to.
        var library: LibraryRepository {
            get throws {
                guard let library = session.library else { throw IntentError.signedOut }
                return library
            }
        }

        var audio: AudioEngine {
            get throws {
                guard let audio = session.audio else { throw IntentError.signedOut }
                return audio
            }
        }

        /// The library as the video screens read it.
        var media: any MediaSource {
            get throws { LiveMediaSource(library: try library, downloads: session.downloads) }
        }

        /// The video player, when a film or episode is open in it.
        var video: PlayerEngine? { session.isPlayerIdle ? nil : session.player }

        /// Asks the library something. When the server can't be reached at the address the app last used, as after
        /// leaving home with the app closed, it looks for one that answers and asks once more.
        func asking<Value: Sendable>(
            _ question: @MainActor (LibraryRepository) async throws -> Value
        ) async throws -> Value {
            let before = try library
            do {
                return try await question(before)
            } catch {
                guard error as? SerafinError == .serverUnreachable else { throw IntentError(error) }
                let network = NetworkWatcher.shared.connection
                await session.checkAddress(
                    prefersLocal: network.prefersLocalAddresses,
                    network: network.fingerprint.isEmpty ? nil : network.fingerprint)
                let now = try library
                guard now !== before else { throw IntentError(error) }
                do {
                    return try await question(now)
                } catch {
                    throw IntentError(error)
                }
            }
        }

        // MARK: Music

        /// The songs `music` stands for, in order: itself, an album's or a playlist's, or an artist's shuffled. With
        /// no connection, or a server that doesn't answer, those on the device.
        func songs(of music: MusicEntity) async throws -> [BaseItemDto] {
            let found: [BaseItemDto]
            do {
                guard !musicIsOffline else { throw IntentError.nothingFound }
                found = try await asking { library in
                    switch music.kind {
                    case .song: try await library.musicItems(ids: [music.id])
                    case .album: try await library.tracks(ofAlbum: music.id)
                    case .artist: try await library.shuffledSongs(in: nil, artistID: music.id)
                    case .playlist: try await library.playlistSongs(music.id).filter { $0.type == .audio }
                    }
                }
            } catch {
                let saved = savedSongs(of: music)
                guard !saved.isEmpty else {
                    if musicIsOffline { throw IntentError.offline }
                    throw error
                }
                return saved
            }
            guard !found.isEmpty else { throw IntentError.nothingFound }
            return found
        }

        private func savedSongs(of music: MusicEntity) -> [BaseItemDto] {
            guard let downloads = session.audioDownloads else { return [] }
            return switch music.kind {
            case .song: downloads.songs.filter { $0.id == music.id }
            case .album: downloads.offlineSongs(ofAlbum: music.id)
            case .artist: downloads.offlineSongs(ofArtist: music.id).shuffled()
            case .playlist: downloads.savedSongs(of: music.id) ?? []
            }
        }

        // MARK: Books

        /// Every audiobook, or with no connection those on the device.
        func books() async throws -> [Audiobook] {
            let saved = session.audioDownloads?.books ?? []
            guard !musicIsOffline else { return saved }
            do {
                return try await asking { library in
                    var books: [Audiobook] = []
                    for view in try await library.audioViews(.books) {
                        books += try await library.audiobooks(in: view.id)
                    }
                    return books
                }
            } catch {
                guard !saved.isEmpty else { throw error }
                return saved
            }
        }

        /// The book with this ID.
        func book(_ id: String) async throws -> Audiobook {
            guard let book = try await books().first(where: { $0.id == id }) else { throw IntentError.nothingFound }
            return book
        }

        /// The book listened to most recently and not finished.
        func latestBook() async throws -> Audiobook {
            let started = try await books().map { (book: $0, progress: BookProgress($0)) }
                .filter { $0.progress.isInProgress($0.book) }
            let latest = started.max {
                ($0.progress.lastPlayed ?? .distantPast) < ($1.progress.lastPlayed ?? .distantPast)
            }
            guard let latest else { throw IntentError.noBookStarted }
            return latest.book
        }

        // MARK: Playing

        /// Starts something in the audio player and waits until it's heard, so iOS doesn't suspend an app that Siri
        /// started in the background before the sound comes. A video that's playing makes way.
        ///
        /// - Throws: What the player says when it can't be played.
        func start(_ begin: (AudioEngine) -> Void) async throws {
            let audio = try audio
            if video?.state == .playing { video?.pause() }
            begin(audio)
            let clock = ContinuousClock()
            let deadline = clock.now + Self.startDeadline
            while clock.now < deadline {
                if let failure = audio.failure { throw IntentError.failed(failure.message) }
                if audio.isPlaying, !audio.isBuffering { return }
                try await Task.sleep(for: .milliseconds(100))
            }
        }

        /// The audio player with something in it: what's on, or the music left from last time.
        ///
        /// - Throws: ``IntentError/nothingPlaying`` when there's neither.
        func loadedAudio() async throws -> AudioEngine {
            let audio = try audio
            if !audio.isActive { await audio.restoreMusicSession() }
            guard audio.isActive else { throw IntentError.nothingPlaying }
            return audio
        }

        /// The audio player with music in it.
        func loadedMusic() async throws -> AudioEngine {
            let audio = try await loadedAudio()
            guard audio.kind == .music else { throw IntentError.notMusic }
            return audio
        }

        /// The audio player with a book in it.
        func loadedBook() throws -> AudioEngine {
            let audio = try audio
            guard audio.isActive, audio.kind == .audiobook else { throw IntentError.notABook }
            return audio
        }

        /// Makes a song, album, artist or playlist a favourite, or stops it being one.
        func setFavourite(_ favourite: Bool, id: String) async throws {
            let audio = try audio
            // The song on goes through the player, whose heart shows the change at once.
            if let song = audio.current, song.id == id, let isFavourite = audio.isFavourite,
                let toggle = audio.toggleFavourite
            {
                if isFavourite(song) != favourite { toggle(song) }
                return
            }
            _ = try await asking { try await $0.setFavourite(id, favourite) }
        }
    }

#endif
