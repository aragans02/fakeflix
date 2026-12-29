import Foundation
import JellyfinAPI
import SerafinCore
import SerafinDesign
import SerafinPlayback

#if os(iOS)

    /// What the intents do, for those of Shortcuts and for ``AskIntent`` alike. The ones that return words return what
    /// Siri says once it's done.
    extension IntentDesk {
        // MARK: What's playing

        func playOrPause(_ action: PlayPauseChoice) async throws {
            let video = video
            let isPlaying = if let video { video.state == .playing } else { try audio.isPlaying }
            let plays =
                switch action {
                case .play: true
                case .pause: false
                case .toggle: !isPlaying
                }
            guard plays != isPlaying else { return }
            if let video {
                plays ? video.play() : video.pause()
            } else if plays {
                let audio = try await loadedAudio()
                try await start { _ in audio.play() }
            } else {
                try audio.pause()
            }
        }

        /// The next song or chapter. The app's screens go to the next episode.
        func next() async throws {
            let audio = try await loadedAudio()
            try await start { _ in audio.next() }
        }

        func previous() async throws {
            if let video { return await video.seek(to: .zero) }
            let audio = try await loadedAudio()
            try await start { _ in audio.previous() }
        }

        /// Skips forward, or back for a negative number.
        func skip(seconds: Int) async throws {
            let offset = Duration.seconds(seconds)
            if let video {
                await video.seek(to: video.elapsed + offset)
            } else {
                try await loadedAudio().skip(by: offset)
            }
        }

        /// Plays the video or book at `speed`, or as near as it goes.
        func setSpeed(_ speed: Double) throws -> String {
            if let video {
                let speeds = PlaybackSpeed.choices
                let rate = min(max(Float(speed), speeds.first ?? 1), speeds.last ?? 1)
                video.setRate(rate)
                return AudioTime.speed(rate)
            }
            let limits = BookPreferences.rateLimits
            let rate = min(max(Float(speed), limits.lowerBound), limits.upperBound)
            try loadedBook().setRate(rate)
            return AudioTime.speed(rate)
        }

        /// Goes a step faster or slower, through the speeds the player offers.
        func changeSpeed(faster: Bool) throws -> String {
            let now: Float
            let speeds: [Float]
            if let video {
                (now, speeds) = (video.rate, PlaybackSpeed.choices)
            } else {
                (now, speeds) = (try loadedBook().rate, AudioEngine.rates)
            }
            let next = faster ? speeds.first { $0 > now + 0.01 } : speeds.last { $0 < now - 0.01 }
            return try setSpeed(Double(next ?? now))
        }

        func sleepOff() throws -> String {
            try audio.setSleepTimer(minutes: nil)
            return String(localized: "Sleep timer off.", bundle: .module, comment: "What Siri says when it's done.")
        }

        func sleepAtChapterEnd() throws -> String {
            try loadedBook().setSleepTimer(minutes: nil, atChapterEnd: true)
            return String(
                localized: "Fakeflix will pause at the end of the chapter.", bundle: .module,
                comment: "What Siri says when it's done.")
        }

        func sleep(minutes: Int) throws -> String {
            let audio = try audio
            guard audio.isActive else { throw IntentError.nothingPlaying }
            audio.setSleepTimer(minutes: minutes)
            return String(
                localized: "Fakeflix will pause in \(AudioTime.length(.seconds(minutes * 60))).", bundle: .module,
                comment: "What Siri says once the sleep timer is set, with a length such as 30 min.")
        }

        func whatsPlaying() throws -> String {
            if let item = video?.item {
                return NowPlayingWords.video(title: item.name ?? "", series: item.seriesName)
            }
            let audio = try audio
            guard let current = audio.current else { throw IntentError.nothingPlaying }
            guard audio.kind == .audiobook else {
                return NowPlayingWords.song(
                    title: current.name ?? "", artist: AudioEngine.artists(of: current), album: current.album)
            }
            return NowPlayingWords.book(
                title: audio.bookTitle ?? current.name ?? "", author: audio.bookAuthor,
                chapter: audio.currentChapter?.displayTitle)
        }

        /// Likes the song that's on, or bookmarks the place in the book.
        func keepMoment() async throws -> String {
            let audio = try await loadedAudio()
            guard let current = audio.current, let id = current.id else { throw IntentError.nothingPlaying }
            guard audio.kind == .audiobook else {
                try await setFavourite(true, id: id)
                return String(
                    localized: "\(current.name ?? "") is in your favourites.", bundle: .module,
                    comment: "What Siri says once a song, movie or show is a favourite.")
            }
            return try addBookmark(named: "")
        }

        func addBookmark(named name: String) throws -> String {
            let audio = try loadedBook()
            guard let bookID = audio.bookID, let place = audio.bookPlace,
                audio.journal.addBookmark(at: place, in: bookID, name: name) != nil
            else { throw IntentError.notABook }
            return String(localized: "Bookmark added.", bundle: .module, comment: "What Siri says when it's done.")
        }

        // MARK: Music

        func play(_ music: MusicEntity, shuffled: Bool = false) async throws {
            let songs = try await songs(of: music)
            try await start { $0.play(songs: songs, shuffled: shuffled, source: music.title) }
            guard music.kind == .song, let song = songs.first, !musicIsOffline else { return }
            // One song asked for by name goes on into music like it, rather than stopping after three minutes.
            let mix = (try? await library.smartMix(from: song, in: nil)) ?? []
            let audio = try audio
            if audio.current?.id == song.id, audio.queue.count == 1 {
                audio.addToQueue(mix.filter { $0.id != song.id })
            }
        }

        /// Plays songs like `music`, or like the song that's on.
        func playSimilar(to music: MusicEntity?) async throws {
            let seed: BaseItemDto
            if let music {
                guard let item = try await asking({ try await $0.musicItems(ids: [music.id]) }).first else {
                    throw IntentError.nothingFound
                }
                seed = item
            } else {
                guard let song = try await loadedMusic().current else { throw IntentError.nothingPlaying }
                seed = song
            }
            let songs = try await asking { try await $0.smartMix(from: seed, in: nil) }
            guard !songs.isEmpty else { throw IntentError.nothingFound }
            try await start { $0.play(songs: songs, source: seed.name) }
        }

        func queue(_ music: MusicEntity, _ place: QueuePlaceChoice) async throws -> String {
            let songs = try await songs(of: music)
            let audio = try audio
            if !audio.isActive { await audio.restoreMusicSession() }
            if place == .next { audio.playNext(songs) } else { audio.addToQueue(songs) }
            return String(
                localized: "Added \(music.title) to the queue.", bundle: .module,
                comment: "What Siri says once music is in the queue.")
        }

        /// Adds `music`, or the song that's on, to a playlist.
        func add(_ music: MusicEntity?, to playlist: PlaylistEntity) async throws -> String {
            let ids: [String]
            if let music {
                ids = try await songs(of: music).compactMap(\.id)
            } else {
                ids = [try await loadedMusic().current?.id].compactMap(\.self)
            }
            guard !ids.isEmpty else { throw IntentError.nothingFound }
            try await asking { try await $0.addToPlaylist(playlist.id, songIDs: ids) }
            return String(
                localized: "Added to \(playlist.title).", bundle: .module,
                comment: "What Siri says once a song is in a playlist, with the playlist's name.")
        }

        // MARK: Books

        func play(_ book: Audiobook, fromStart: Bool = false) async throws {
            let start = book.parts.first?.id.map { BookPlace(itemID: $0, ticks: 0, bookTicks: 0) }
            try await self.start { audio in
                if fromStart, let start { audio.play(book: book, from: start) } else { audio.play(book: book) }
            }
        }

        /// The minutes left in a book, or in the one being listened to, and the words for it.
        func timeLeft(in book: AudiobookEntity?) async throws -> (minutes: Int, words: String) {
            let left: Duration
            let title: String
            if book == nil, let audio = try? loadedBook() {
                left = audio.bookDuration - audio.bookPosition
                title = audio.bookTitle ?? ""
            } else {
                let found: Audiobook
                if let book { found = try await self.book(book.id) } else { found = try await latestBook() }
                left = Ticks.duration((found.durationTicks ?? 0) - BookProgress(found).listenedTicks)
                title = found.title
            }
            let words = String(
                localized: "\(AudioTime.length(max(left, .zero))) left in \(title).", bundle: .module,
                comment: "How much of a book is left: a length such as 4 hr 12 min, then the book's title.")
            return (Int(max(left, .zero).components.seconds / 60), words)
        }

        // MARK: Movies and shows

        /// Something not watched yet, picked at random.
        func randomTitle(_ kind: SurpriseChoice) async throws -> MediaItem {
            let titles = try await asking { library in
                try await LiveMediaSource(library: library, downloads: nil).suggestions()
            }
            let fitting = titles.filter { title in
                switch kind {
                case .anything: true
                case .movie: title.card.kind == .movie
                case .show: title.card.kind == .series
                }
            }
            guard let pick = fitting.randomElement() else { throw IntentError.nothingFound }
            return pick
        }

        // MARK: Downloads

        /// Downloads a movie or episode, or the next `episodes` unwatched ones of a show.
        func downloadVideo(id: String, title: String, episodes: Int = 3) async throws -> String {
            guard let downloads = session.downloads else { throw IntentError.signedOut }
            let item = try await asking { library in
                try await LiveMediaSource(library: library, downloads: nil).item(id)
            }
            await downloads.checkPermissionIfUnknown()
            downloads.failure = nil
            if item.card.kind == .series {
                await downloads.downloadNextUnwatched(episodes, of: id)
            } else if downloads.canStart(item) {
                await downloads.download(item)
            } else if downloads.state(of: id) == .notDownloaded {
                throw IntentError.failed(
                    String(
                        localized: "This can't be downloaded with your account.", bundle: .module,
                        comment: "What Siri says when the server doesn't let the account download, or there's no file.")
                )
            }
            if let failure = downloads.failure {
                // Siri says it, so the app doesn't as well.
                downloads.failure = nil
                throw IntentError.failed(failure.message)
            }
            return Self.downloading(title)
        }

        func download(_ music: MusicEntity) async throws -> String {
            guard let downloads = session.audioDownloads else { throw IntentError.signedOut }
            let songs = try await songs(of: music)
            if music.kind == .album || music.kind == .playlist,
                let whole = try await asking({ try await $0.musicItems(ids: [music.id]) }).first
            {
                downloads.remember(whole, songs: songs)
            }
            downloads.download(songs)
            return Self.downloading(music.title)
        }

        func download(_ book: Audiobook) throws -> String {
            guard let downloads = session.audioDownloads else { throw IntentError.signedOut }
            downloads.download(book.parts)
            return Self.downloading(book.title)
        }

        private static func downloading(_ title: String) -> String {
            String(
                localized: "Downloading \(title).", bundle: .module,
                comment: "What Siri says once a download has started, with the title.")
        }
    }

#endif
