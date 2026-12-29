import Foundation
import JellyfinAPI
import SerafinCore
import SerafinPlayback

#if os(iOS)

    /// Does what the user asked for in their own words.
    @MainActor struct SpokenDesk {
        /// What came of it.
        enum Outcome {
            /// It's done, and Siri says so.
            case done(String)
            /// The app's screens do it, once Fakeflix is open.
            case inApp(AppRequests.Request, String)
        }

        let desk: IntentDesk
        /// Whether the app lock is on, when nothing is looked up by name.
        let isLocked: Bool
        /// Asks which was meant when a film, a book or music have the same name.
        let choose: @MainActor ([SpokenSort]) async throws -> SpokenSort

        func obey(_ command: SpokenCommand) async throws -> Outcome {
            switch command {
            case .play(let title): return try await play(title)
            case .mix(let mix):
                try await MixPlayer(desk: desk).play(mix)
                return Self.done
            case .similar(let name):
                var seed: MusicEntity?
                if let name { seed = try await music(SpokenCommand.title(name, kind: .music(nil))) }
                try await desk.playSimilar(to: seed)
                return Self.done
            case .surprise(let kind):
                let pick = try await desk.randomTitle(kind)
                return .inApp(.play(itemID: pick.id), Self.playing(pick.card.title))
            case .continueWatching:
                let item = try await IntentLibrary.current(in: desk.session).continueWatching()
                return .inApp(.play(itemID: item.id), Self.playing(item.card.title))
            case .continueListening:
                let book = try await desk.latestBook()
                try await desk.play(book)
                return .done(Self.playing(book.title))
            case .resume: try await desk.playOrPause(.play)
            case .pause: try await desk.playOrPause(.pause)
            case .next:
                if let video = desk.video {
                    guard video.nextItem != nil else { throw IntentError.nothingFound }
                    return .inApp(.nextEpisode, Self.okay)
                }
                try await desk.next()
            case .previous: try await desk.previous()
            case .skip(let seconds): try await desk.skip(seconds: seconds)
            case .speed(let speed): return .done(try desk.setSpeed(speed))
            case .faster: return .done(try desk.changeSpeed(faster: true))
            case .slower: return .done(try desk.changeSpeed(faster: false))
            case .sleep(let minutes): return .done(try desk.sleep(minutes: minutes))
            case .sleepAtChapterEnd: return .done(try desk.sleepAtChapterEnd())
            case .sleepOff: return .done(try desk.sleepOff())
            case .whatsPlaying: return .done(try desk.whatsPlaying())
            case .timeLeft: return .done(try await desk.timeLeft(in: nil).words)
            case .keep: return .done(try await desk.keepMoment())
            case .shuffle(let on): try await desk.loadedMusic().setShuffled(on)
            case .repeats(let choice): try await desk.loadedMusic().setRepeat(choice.mode)
            case .addToPlaylist(let name): return .done(try await desk.add(nil, to: playlist(name)))
            case .queue(let title, let place): return .done(try await desk.queue(music(title), place))
            case .download(let title): return .done(try await download(title))
            case .open(let section): return .inApp(.open(section), Self.okay)
            case .search(let term): return .inApp(.search(term), Self.searching(term))
            }
            return Self.done
        }

        // MARK: Names

        private func play(_ title: SpokenCommand.Title) async throws -> Outcome {
            let findings = try await find(title)
            if findings.first?.closeness != .exact, title.kind != .video, title.kind != .book,
                let genre = await genre(title.name)
            {
                let songs = try await desk.asking { try await $0.genreMix(genre.id) }
                if !songs.isEmpty {
                    try await desk.start { $0.play(songs: songs, source: genre.name) }
                    return .done(Self.playing(genre.name))
                }
            }
            guard let finding = try await pick(findings) else {
                return .inApp(.search(title.name), Self.searching(title.name))
            }
            switch finding.subject {
            case .video(let item):
                // A film that only sounds like it would fill the screen with the wrong thing.
                guard finding.closeness != .alike else {
                    return .inApp(.search(title.name), Self.searching(title.name))
                }
                return .inApp(
                    title.fromStart ? .playFromStart(itemID: item.id) : .play(itemID: item.id),
                    Self.playing(item.card.title))
            case .book(let id, let name):
                try await desk.play(desk.book(id), fromStart: title.fromStart)
                return .done(Self.playing(name))
            case .music(let music):
                try await desk.play(music, shuffled: title.isShuffled)
                return .done(Self.playing(music.title))
            }
        }

        private func download(_ title: SpokenCommand.Title) async throws -> String {
            guard let finding = try await pick(find(title)), finding.closeness != .alike else {
                throw IntentError.nothingFound
            }
            return switch finding.subject {
            case .video(let item): try await desk.downloadVideo(id: item.id, title: item.card.title)
            case .book(let id, _): try await desk.download(desk.book(id))
            case .music(let music): try await desk.download(music)
            }
        }

        private func music(_ title: SpokenCommand.Title) async throws -> MusicEntity {
            var title = title
            if case .music = title.kind {} else { title.kind = .music(nil) }
            guard case .music(let music)? = try await find(title).first?.subject else { throw IntentError.nothingFound }
            return music
        }

        private func playlist(_ name: String) async throws -> PlaylistEntity {
            guard !isLocked else { throw IntentError.locked }
            let playlists = try await MusicShelf(session: desk.session, library: desk.library).playlists()
            let nearest = playlists.min {
                SpokenFinding.closeness(of: $0.title, by: nil, to: name)
                    < SpokenFinding.closeness(of: $1.title, by: nil, to: name)
            }
            guard let nearest, SpokenFinding.closeness(of: nearest.title, by: nil, to: name) != .alike else {
                throw IntentError.nothingFound
            }
            return nearest
        }

        /// The finding that was meant, asking when a film, a book or music match as well as each other.
        private func pick(_ findings: [SpokenFinding]) async throws -> SpokenFinding? {
            guard findings.count > 1, let first = findings.first, first.closeness <= .near else {
                return findings.first
            }
            let sort = try await choose(findings.map(\.sort))
            return findings.first { $0.sort == sort }
        }

        /// What in the library a name most likely means, one of each sort. The name alone is looked for first, and the
        /// words around it only when nothing is called just that.
        private func find(_ title: SpokenCommand.Title) async throws -> [SpokenFinding] {
            guard !isLocked else { throw IntentError.locked }
            var found = try await search(title.name, meaning: title.name).filter { $0.fits(title.kind) }
            func isSettled() -> Bool { found.contains { $0.closeness == .exact } }
            if !isSettled(), let split = MusicEntity.splitArtist(title.name) {
                found += try await search(split.name, meaning: title.name)
                    .filter { $0.fits(title.kind) && $0.closeness <= .near }
            }
            if !isSettled(), !title.said.isEmpty, title.said != title.name {
                found += try await search(title.said, meaning: title.said).filter { $0.closeness == .exact }
            }
            return SpokenFinding.best(found)
        }

        /// What a search for `term` brings up, measured against the words that were meant.
        private func search(_ term: String, meaning words: String) async throws -> [SpokenFinding] {
            let results: MediaSearchResults
            do {
                results = try await desk.asking { library in
                    try await LiveMediaSource(library: library, downloads: nil).search(term)
                }
            } catch {
                results = try await saved(term, or: error)
            }
            let video = (results.movies + results.shows + results.episodes).map { item in
                SpokenFinding(
                    subject: .video(item),
                    closeness: SpokenFinding.closeness(of: item.card.title, by: nil, to: words))
            }
            let music = results.music.compactMap(MusicEntity.init).map { music in
                SpokenFinding(
                    subject: .music(music),
                    closeness: SpokenFinding.closeness(of: music.title, by: music.artist, to: words))
            }
            let books = results.books.map { book in
                SpokenFinding(
                    subject: .book(id: book.id, title: book.title),
                    closeness: SpokenFinding.closeness(of: book.title, by: book.author, to: words))
            }
            if results.leadsWithMusic { return music + books + video }
            return results.leadsWithBooks ? books + video + music : video + music + books
        }

        /// The songs and books on the device that match, for when the server can't be reached.
        private func saved(_ term: String, or error: any Error) async throws -> MediaSearchResults {
            guard let downloads = desk.session.audioDownloads else { throw error }
            let shelf =
                downloads.offlinePlaylists + downloads.offlineArtists + downloads.offlineAlbums + downloads.songs
            var results = MediaSearchResults()
            results.music = shelf.filter { $0.name?.localizedStandardContains(term) == true }
            results.books = AudiobookEntity.matches(downloads.books, for: term)
            guard !results.isEmpty else { throw musicIsOffline ? IntentError.offline : error }
            return results
        }

        /// The music genre called this, for "put on some jazz".
        private func genre(_ name: String) async -> (id: String, name: String)? {
            guard !musicIsOffline, let views = try? await desk.library.audioViews(.music) else { return nil }
            for view in views {
                let genres = (try? await desk.library.musicGenres(in: view.id)) ?? []
                for genre in genres {
                    if let id = genre.id, ItemID.isPlain(id), let title = genre.name,
                        SpokenFinding.closeness(of: title, by: nil, to: name) == .exact
                    {
                        return (id, title)
                    }
                }
            }
            return nil
        }

        // MARK: Replies

        private static var okay: String {
            String(
                localized: "OK.", bundle: .module, comment: "What Siri says when it's done and there's no more to say.")
        }

        private static var done: Outcome { .done(okay) }

        private static func playing(_ title: String) -> String {
            String(
                localized: "Playing \(title).", bundle: .module,
                comment: "What Siri says once something is playing, with its title.")
        }

        private static func searching(_ term: String) -> String {
            String(
                localized: "Searching for \(term).", bundle: .module,
                comment: "What Siri says as Fakeflix opens on its search results, with the words searched for.")
        }
    }

#endif
