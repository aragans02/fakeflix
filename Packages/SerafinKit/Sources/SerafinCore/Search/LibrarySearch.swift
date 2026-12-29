import Foundation
import JellyfinAPI

// Search over the whole library on the device: films, shows, collections, music and audiobooks, whatever the typos or
// the script, with results on every letter typed. The server is asked too, for people, for episodes, and for what's
// been added since the lists were read.

/// Something a search found in the library.
enum LibraryFind: Sendable {
    case item(BaseItemDto)
    case book(Audiobook)

    /// Its ID, for telling whether two finds are the same thing.
    var id: String {
        switch self {
        case .item(let item): item.id ?? ""
        case .book(let book): book.id
        }
    }

    var item: BaseItemDto? { if case .item(let item) = self { item } else { nil } }
    var book: Audiobook? { if case .book(let book) = self { book } else { nil } }
}

/// What a search of the library found, grouped the way the search screen lists it.
public struct LibraryFindings: Sendable {
    /// Films, shows, episodes, people and collections, the closest first.
    public var video = SearchResults.none
    /// Artists, albums, songs and playlists together, the closest first.
    public var music: [BaseItemDto] = []
    /// Audiobooks, the closest first.
    public var books: [Audiobook] = []
    /// The search as it was probably meant, when nothing matches it as typed.
    public var correction: String?
    /// How well the best film, show, episode or collection matches.
    public var bestVideo = 0.0
    /// How well the best piece of music matches.
    public var bestMusic = 0.0
    /// How well the best book matches.
    public var bestBook = 0.0

    /// Creates findings with nothing in them.
    public init() {}

    /// Whether nothing was found.
    public var isEmpty: Bool { video.isEmpty && music.isEmpty && books.isEmpty }
}

/// One part of the library as search looks through it: what's there, and the index of its names.
struct SearchShelf: Sendable {
    /// The parts of the library, each read and indexed on its own.
    enum Kind: Hashable, Sendable, CaseIterable {
        case video, music, books
    }

    /// How long a shelf stands before it's read again, behind a search.
    static let lifetime = Duration.seconds(180)

    let finds: [LibraryFind]
    let index: SearchIndex
    let built = ContinuousClock.now

    init(_ finds: [LibraryFind]) {
        self.finds = finds
        index = SearchIndex(finds.map(SearchIndex.Entry.init))
    }

    var isDue: Bool { ContinuousClock.now - built > Self.lifetime }

    /// What matches `term`, best first, with how well.
    func search(_ term: String) -> SearchMatches {
        let answer = index.search(term)
        return SearchMatches(
            matches: answer.hits.map { SearchMatches.Match(find: finds[$0.entry], score: $0.score) },
            correction: answer.correction)
    }
}

/// What matched on one shelf.
struct SearchMatches: Sendable {
    struct Match: Sendable {
        let find: LibraryFind
        let score: Double
    }

    var matches: [Match] = []
    var correction: String?

    /// These matches with what the server found: its copy of a thing found by both, since it's newer, and the things
    /// only it found, each where it belongs.
    func merging(_ found: [BaseItemDto], for term: String) -> SearchMatches {
        var fromServer: [String: BaseItemDto] = [:]
        for item in found { if let id = item.id { fromServer[id] = item } }
        var merged = matches.map { match in
            fromServer.removeValue(forKey: match.find.id).map { Match(find: .item($0), score: match.score) } ?? match
        }
        let extras = found.filter { item in item.id.map { fromServer[$0] != nil } ?? false }.map(LibraryFind.item)
        guard !extras.isEmpty else { return SearchMatches(matches: merged, correction: correction) }
        var scores = Array(repeating: 0.3, count: extras.count)
        for hit in SearchIndex(extras.map(SearchIndex.Entry.init)).search(term).hits { scores[hit.entry] = hit.score }
        merged += zip(extras, scores).map { Match(find: $0, score: $1) }
        // Sorted with their places, so equal matches keep their order.
        merged = merged.enumerated()
            .sorted { ($1.element.score, $0.offset) < ($0.element.score, $1.offset) }
            .map(\.element)
        // The server matched the words as typed, so they aren't wrong.
        return SearchMatches(matches: merged, correction: nil)
    }

    func items(_ kinds: BaseItemKind..., limit: Int) -> [BaseItemDto] {
        Array(matches.lazy.compactMap(\.find.item).filter { $0.type.map(kinds.contains) ?? false }.prefix(limit))
    }
}

extension SearchIndex.Entry {
    /// What finds something in the library: its names, who made it, its genres, its year and what kind of thing it is.
    init(_ find: LibraryFind) {
        switch find {
        case .item(let item): self.init(item)
        case .book(let book):
            self.init(
                title: book.title, makers: [book.author].compactMap(\.self),
                details: ["book", "books", "audiobook", "audiobooks"] + (book.year.map { [String($0)] } ?? []),
                hasInitials: true, boost: 0.1)
        }
    }

    private init(_ item: BaseItemDto) {
        self.init(title: item.name ?? "")
        if let original = item.originalTitle, !original.isEmpty, original != item.name { otherTitles = [original] }
        var kindBoost = 0.0
        switch item.type {
        case .movie:
            details = ["movie", "movies", "film", "films"]
            hasInitials = true
            kindBoost = 0.12
        case .series:
            details = ["show", "shows", "series", "tv"]
            hasInitials = true
            kindBoost = 0.14
        case .boxSet:
            details = ["collection"]
            kindBoost = 0.06
        case .episode:
            details = ["episode", "episodes"]
            makers = [item.seriesName].compactMap(\.self)
        case .musicArtist:
            details = ["artist", "band", "singer", "music"]
            kindBoost = 0.16
        case .musicAlbum:
            details = ["album", "albums", "music", "soundtrack"]
            makers = [item.albumArtist].compactMap(\.self)
            kindBoost = 0.08
        case .audio:
            details = ["song", "songs", "music", "track"]
            var names: [String] = []
            for name in [item.albumArtist].compactMap(\.self) + (item.artists ?? []) where !names.contains(name) {
                names.append(name)
            }
            makers = names
            album = item.album
            kindBoost = 0.04
        case .playlist:
            details = ["playlist", "playlists"]
            kindBoost = 0.1
        default: break
        }
        if let year = item.productionYear { details.append(String(year)) }
        // An artist's genres are their songs' too, and there's no searching a genre for an episode.
        genres = item.type == .episode ? [] : item.genres ?? []
        // What's liked and played often is likelier to be what's wanted.
        let plays = Double(item.userData?.playCount ?? 0)
        boost = kindBoost + (item.userData?.isFavorite == true ? 0.05 : 0) + min(0.08, 0.02 * log2(plays + 1))
    }
}

extension LibraryRepository {
    // MARK: - Searching

    /// Gets the library ready to search on the device. Quick when its lists are already kept on the device. On mobile
    /// data and in Low Data Mode only lists already here are used, unless background loading is allowed.
    ///
    /// - Returns: Whether anything new became searchable.
    @discardableResult
    public func prepareSearch(musicOnly: Bool = false) async -> Bool {
        let kinds: [SearchShelf.Kind] = musicOnly ? [.music] : SearchShelf.Kind.allCases
        let missing = kinds.filter { searchShelves[$0]?.isDue ?? true }
        guard !missing.isEmpty else { return false }
        await withTaskGroup(of: Void.self) { group in
            for kind in missing { group.addTask { await self.buildShelf(kind) } }
        }
        return true
    }

    /// What the names already on the device say matches `term`, without asking the server: nil when they haven't been
    /// made ready yet.
    public func findNow(_ term: String) async -> LibraryFindings? {
        guard !searchShelves.isEmpty else { return nil }
        async let video = matches(term, on: .video)
        async let music = matches(term, on: .music)
        async let books = matches(term, on: .books)
        return Self.findings(video: await video, music: await music, books: await books, people: [])
    }

    /// Everything in the library that matches `term`, allowing for typos: what's on the device and what the server
    /// finds, together.
    ///
    /// - Parameter exactly: Whether to look only for what was typed, as when the user turns a correction down.
    public func find(_ term: String, exactly: Bool = false) async throws -> LibraryFindings {
        let term = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return LibraryFindings() }
        if exactly {
            async let video = search(term: term)
            async let music = try? serverMusic(term, scope: .all)
            return Self.findings(
                video: SearchMatches().merging(try await video.videoItems, for: term),
                music: SearchMatches().merging(await music ?? [], for: term), books: SearchMatches(),
                people: try await video.people)
        }
        async let server = search(term: term)
        async let localVideo = matches(term, on: .video)
        async let localMusic = matches(term, on: .music)
        async let localBooks = matches(term, on: .books)
        // The server is asked about music only where the device can't answer, which saves a request a library.
        async let serverSongs = serverMusicIfNeeded(term)

        let local = Self.findings(video: await localVideo, music: await localMusic, books: await localBooks, people: [])
        let answer: SearchResults
        do {
            answer = try await server
        } catch {
            // With no server, what's on the device still counts.
            if local.isEmpty || error is CancellationError { throw error }
            return local
        }
        var findings = Self.findings(
            video: await localVideo.merging(answer.videoItems, for: term),
            music: await localMusic.merging(await serverSongs, for: term), books: await localBooks,
            people: answer.people)
        if !answer.people.isEmpty { findings.correction = nil }

        if findings.isEmpty, let correction = await WebSpelling.correction(of: term) {
            // Nothing here is like it, so an encyclopedia says how it's spelt.
            findings = try await find(correction, exactly: false)
            findings.correction = findings.correction ?? correction
        } else if answer.isEmpty, let correction = findings.correction {
            // The server only knows people and most episodes by their right names.
            if let corrected = try? await search(term: correction) {
                let meant = findings.correction
                findings = Self.findings(
                    video: await localVideo.merging(corrected.videoItems, for: correction), music: await localMusic,
                    books: await localBooks, people: corrected.people)
                findings.correction = meant
            }
        }
        try Task.checkCancellation()
        return findings
    }

    /// Artists, albums, songs and playlists that match `term`, best first, allowing for typos, from the music
    /// libraries only, so authors and audiobooks don't turn up.
    public func searchMusic(_ term: String, scope: MusicSearchScope) async throws -> [BaseItemDto] {
        let local = await matches(term, on: .music)
        let kinds = Set(scope.kinds)
        let found: [BaseItemDto]
        do {
            found = try await serverMusic(term, scope: scope)
        } catch {
            if local.matches.isEmpty || error is CancellationError { throw error }
            found = []
        }
        return local.merging(found, for: term).matches.compactMap(\.find.item)
            .filter { $0.type.map(kinds.contains) ?? false }
    }

    /// Music on the device that matches `term`, without asking the server, with the search as it was probably meant;
    /// nil when the music hasn't been made ready yet.
    public func findMusicNow(_ term: String) async -> (items: [BaseItemDto], correction: String?)? {
        guard searchShelves[.music] != nil else { return nil }
        let found = await matches(term, on: .music)
        return (found.matches.compactMap(\.find.item), found.correction)
    }

    /// What the server finds in the music libraries while they can't be searched on the device.
    private func serverMusicIfNeeded(_ term: String) async -> [BaseItemDto] {
        guard searchShelves[.music] == nil else { return [] }
        return (try? await serverMusic(term, scope: .all)) ?? []
    }

    private static func findings(
        video: SearchMatches, music: SearchMatches, books: SearchMatches, people: [BaseItemDto]
    ) -> LibraryFindings {
        var findings = LibraryFindings()
        findings.video = SearchResults(
            movies: video.items(.movie, limit: 24), series: video.items(.series, limit: 24),
            episodes: video.items(.episode, limit: 24), people: people, collections: video.items(.boxSet, limit: 24))
        findings.music = music.matches.prefix(80).compactMap(\.find.item)
        findings.books = books.matches.prefix(24).compactMap(\.find.book)
        findings.bestVideo = video.matches.first?.score ?? 0
        findings.bestMusic = music.matches.first?.score ?? 0
        findings.bestBook = books.matches.first?.score ?? 0
        // The spelling that finds the best match, unless something matches just as well as typed.
        let best = [video, music, books].max { ($0.matches.first?.score ?? 0) < ($1.matches.first?.score ?? 0) }
        findings.correction = best?.correction
        return findings
    }

    /// What matches on one shelf, worked out away from this actor, so other reads don't wait for it.
    private func matches(_ term: String, on kind: SearchShelf.Kind) async -> SearchMatches {
        guard let shelf = searchShelves[kind] else { return SearchMatches() }
        if shelf.isDue { Task { await self.buildShelf(kind) } }
        return await Task.detached(priority: .userInitiated) { shelf.search(term) }.value
    }

    // MARK: - Reading the library

    /// Reads a part of the library and indexes it, once however many ask at the same time.
    private func buildShelf(_ kind: SearchShelf.Kind) async {
        if let building = searchBuilds[kind] { return await building.value }
        let task = Task {
            let finds: [LibraryFind]
            switch kind {
            case .video: finds = await videoFinds()
            case .music: finds = await musicFinds()
            case .books: finds = await bookFinds()
            }
            // Nothing read, as with no connection, leaves what was there.
            guard !finds.isEmpty else { return }
            searchShelves[kind] = await Task.detached(priority: .userInitiated) { SearchShelf(finds) }.value
        }
        searchBuilds[kind] = task
        await task.value
        searchBuilds[kind] = nil
    }

    /// Whether whole lists may be asked for, rather than only read from what's kept on the device.
    private nonisolated var mayLoadWholeLists: Bool {
        let conditions = NetworkConditions.shared
        switch conditions.kind {
        case .offline: return false
        case .home, .otherWiFi: return !conditions.isConstrained
        case .mobile: return conditions.allowsBackgroundLoading
        }
    }

    /// A whole list: from the server where that's allowed, or as last kept on the device. Nil when there's neither.
    private func wholeList(_ parameters: Paths.GetItemsParameters, only allowed: Bool = true) async -> [BaseItemDto]? {
        let request = Paths.getItems(parameters: parameters)
        guard mayLoadWholeLists, allowed else {
            return (savedAnswer(request.url, request.query) as BaseItemDtoQueryResult?)?.items
        }
        return try? await cached(request.url, request.query) { try await self.client.send(request).value }.items
    }

    private func videoFinds() async -> [LibraryFind] {
        async let titles = everyTitle()
        async let episodes = everyEpisode()
        return (await titles + episodes).map(LibraryFind.item)
    }

    /// Every film, show and collection.
    private func everyTitle() async -> [BaseItemDto] {
        var parameters = searchedVideo([.movie, .series, .boxSet])
        parameters.fields = [.primaryImageAspectRatio, .sortName, .originalTitle, .genres]
        parameters.enableImageTypes = Self.cardImages
        return await wholeList(parameters) ?? []
    }

    /// Every episode. That's a long list, so it's read only at home. Elsewhere the server finds episodes by name.
    private func everyEpisode() async -> [BaseItemDto] {
        var parameters = searchedVideo([.episode])
        parameters.fields = [.primaryImageAspectRatio]
        parameters.enableImageTypes = [.primary, .thumb]
        parameters.isMissing = false
        return await wholeList(parameters, only: NetworkConditions.shared.isHome) ?? []
    }

    /// What every whole list of films or shows asks for.
    private func searchedVideo(_ types: [BaseItemKind]) -> Paths.GetItemsParameters {
        var parameters = Paths.GetItemsParameters(userID: userID)
        parameters.includeItemTypes = types
        parameters.isRecursive = true
        parameters.sortBy = [.sortName]
        parameters.enableUserData = true
        parameters.imageTypeLimit = 1
        parameters.enableTotalRecordCount = false
        return parameters
    }

    private func musicFinds() async -> [LibraryFind] {
        guard let views = try? await audioViews(.music) else { return [] }
        var found: [BaseItemDto] = []
        for view in views {
            guard mayLoadWholeLists else {
                // The lists the Music tab keeps.
                found += await savedMusic(in: view.id)
                continue
            }
            async let artists = try? artists(in: view.id)
            async let albums = try? albums(in: view.id)
            async let songs = everySong(in: view.id)
            found += (await artists ?? []) + (await albums ?? []) + (await songs)
        }
        if mayLoadWholeLists { found += (try? await musicPlaylists()) ?? [] }
        return found.map(LibraryFind.item)
    }

    /// Every song in a library: the ones the Music tab's mixes are made from, and any past those.
    private func everySong(in viewID: String?) async -> [BaseItemDto] {
        guard var songs = try? await mixSongs(in: viewID) else { return [] }
        while songs.count >= Self.mixSongLimit, songs.count.isMultiple(of: Self.mixSongLimit) {
            var next = mixSongParameters(in: viewID)
            next.startIndex = songs.count
            guard let more = try? await musicQuery(next), !more.isEmpty else { break }
            songs += more
        }
        return songs
    }

    private func savedMusic(in viewID: String?) async -> [BaseItemDto] {
        let artists = Paths.getArtists(parameters: artistParameters(in: viewID))
        var albums = musicParameters(parent: viewID, types: [.musicAlbum])
        albums.sortBy = [.sortName]
        albums.sortOrder = [.ascending]
        return ((savedAnswer(artists.url, artists.query) as BaseItemDtoQueryResult?)?.items ?? [])
            + (await wholeList(albums) ?? []) + (await wholeList(mixSongParameters(in: viewID)) ?? [])
    }

    private func bookFinds() async -> [LibraryFind] {
        guard let views = try? await audioViews(.books) else { return [] }
        var books: [Audiobook] = []
        for view in views {
            // The Books tab reads the same list, so this seldom asks for anything.
            guard mayLoadWholeLists else { continue }
            books += (try? await audiobooks(in: view.id)) ?? []
        }
        return books.map(LibraryFind.book)
    }
}

extension SearchResults {
    /// Everything but the people.
    fileprivate var videoItems: [BaseItemDto] { series + movies + collections + episodes }
}
