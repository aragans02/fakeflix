import Foundation
import JellyfinAPI

/// A line of a song's lyrics, and when it's sung, if the lyrics are timed.
public struct SongLyric: Hashable, Sendable {
    /// When the line starts, or nil for lyrics without timings.
    public let start: Duration?
    public let text: String
}

/// What a music search looks through.
public enum MusicSearchScope: Hashable, Sendable, CaseIterable {
    case all, artists, albums, songs, playlists

    var kinds: [BaseItemKind] {
        switch self {
        case .all: [.musicArtist, .musicAlbum, .audio, .playlist]
        case .artists: [.musicArtist]
        case .albums: [.musicAlbum]
        case .songs: [.audio]
        case .playlists: [.playlist]
        }
    }
}

/// Music beyond the plain lists: what's new and recent, instant mixes, genres, playlists, favourites, search and
/// lyrics.
extension LibraryRepository {
    // MARK: - Home

    /// Albums added most recently.
    public func recentlyAddedAlbums(in viewID: String?, limit: Int = 20) async throws -> [BaseItemDto] {
        try await albums(in: viewID, sortBy: [.dateCreated], ascending: false, limit: limit)
    }

    /// Albums of the songs played most recently, newest first, each once.
    public func recentlyPlayedAlbums(in viewID: String?, limit: Int = 20) async throws -> [BaseItemDto] {
        let songs = try await recentlyPlayedSongs(in: viewID, limit: 60)
        var ids: [String] = []
        for id in songs.compactMap(\.albumID) where !ids.contains(id) { ids.append(id) }
        let albums = try await musicItems(ids: Array(ids.prefix(limit)))
        return ids.compactMap { id in albums.first { $0.id == id } }
    }

    /// The artists of the songs played most recently, each once, for mixes.
    public func recentArtists(in viewID: String?, limit: Int = 8) async throws -> [BaseItemDto] {
        let songs = try await recentlyPlayedSongs(in: viewID, limit: 60)
        var ids: [String] = []
        for song in songs {
            if let id = song.albumArtists?.first?.id ?? song.artistItems?.first?.id, !ids.contains(id) { ids.append(id) }
        }
        if ids.isEmpty { return Array(try await artists(in: viewID).prefix(limit)) }
        let artists = try await musicItems(ids: Array(ids.prefix(limit)))
        return ids.compactMap { id in artists.first { $0.id == id } }
    }

    /// Songs like `itemID`'s, which may be a song, album, artist or playlist: Jellyfin's instant mix.
    public func instantMix(from itemID: String, limit: Int = 100) async throws -> [BaseItemDto] {
        var parameters = Paths.GetInstantMixFromItemParameters()
        parameters.userID = userID
        parameters.limit = limit
        parameters.fields = Self.musicListFields
        parameters.enableUserData = true
        let request = Paths.getInstantMixFromItem(itemID: itemID, parameters: parameters)
        // A mix is different every time, so it isn't cached.
        return try await client.send(request).value.items ?? []
    }

    // MARK: - Genres

    /// A music library's genres, by name.
    public func musicGenres(in viewID: String?) async throws -> [BaseItemDto] {
        var parameters = Paths.GetGenresParameters()
        parameters.parentID = viewID
        parameters.userID = userID
        parameters.sortBy = [.sortName]
        parameters.sortOrder = [.ascending]
        parameters.enableImages = true
        let request = Paths.getGenres(parameters: parameters)
        let result = try await cached(request.url, request.query) { try await self.client.send(request).value }
        return result.items ?? []
    }

    /// A genre's albums, newest first.
    public func albums(inGenre genreID: String, viewID: String?) async throws -> [BaseItemDto] {
        var parameters = musicParameters(parent: viewID, types: [.musicAlbum])
        parameters.genreIDs = [genreID]
        parameters.sortBy = [.productionYear, .sortName]
        parameters.sortOrder = [.descending, .ascending]
        return try await musicQuery(parameters)
    }

    /// Songs from a genre, mixed.
    public func genreMix(_ genreID: String, limit: Int = 100) async throws -> [BaseItemDto] {
        var parameters = Paths.GetInstantMixFromMusicGenreByIDParameters(id: genreID)
        parameters.userID = userID
        parameters.limit = limit
        parameters.fields = Self.musicListFields
        parameters.enableUserData = true
        return try await client.send(Paths.getInstantMixFromMusicGenreByID(parameters: parameters)).value.items ?? []
    }

    // MARK: - Playlists

    /// The user's music playlists, by name. Jellyfin keeps every playlist in one place, audiobook series ones
    /// included, so each is judged by what's in it: a playlist whose first entry is a song from a music library is
    /// music, and an empty one is too, since only Fakeflix's Music tab makes those.
    public func musicPlaylists() async throws -> [BaseItemDto] {
        var parameters = musicParameters(parent: nil, types: [.playlist])
        parameters.sortBy = [.sortName]
        parameters.sortOrder = [.ascending]
        parameters.fields = Self.musicListFields + [.childCount]
        let all = try await musicQuery(parameters).filter { $0.mediaType == nil || $0.mediaType == .audio }
        let musicFolders = Set(try await audioViews(.music).compactMap(\.id))
        // Every playlist is checked at once: one after another, each costs a round trip to the server.
        // Answers go by the playlist's ID, not its place in the list: see ``bookPlaylists()``.
        let music = try await withThrowingTaskGroup(of: String?.self) { group in
            for id in all.compactMap(\.id) {
                group.addTask { try await self.isMusic(id, folders: musicFolders) ? id : nil }
            }
            var found = Set<String>()
            for try await id in group { if let id { found.insert(id) } }
            return found
        }
        return all.filter { $0.id.map(music.contains) ?? false }
    }

    /// A playlist's first entry, which says what kind of playlist it is, or nil for an empty one.
    ///
    /// - Throws: ``SerafinError/notFound`` for one deleted since the list was read, or that the user may not open.
    private func firstEntry(of playlistID: String) async throws -> BaseItemDto? {
        var parameters = Paths.GetPlaylistItemsParameters()
        parameters.userID = userID
        parameters.limit = 1
        parameters.fields = [.path]
        let request = Paths.getPlaylistItems(playlistID: playlistID, parameters: parameters)
        return try await cached(request.url, request.query, statuses: [403: .notFound, 404: .notFound]) {
            try await self.client.send(request).value
        }.items?.first
    }

    /// Whether a playlist holds music: empty, or starting with a song (not an audiobook) inside a music library.
    private func isMusic(_ id: String, folders: Set<String>) async throws -> Bool {
        let first: BaseItemDto?
        do {
            first = try await firstEntry(of: id)
        } catch SerafinError.notFound {
            // One playlist that has gone doesn't take the rest of the list with it.
            return false
        }
        guard let first else { return true }
        guard first.type == .audio, let songID = first.id else { return false }
        // Inside one of the music libraries' folders, as Jellyfin answers when asked within each library.
        for library in folders {
            var inLibrary = musicParameters(parent: library, types: [.audio])
            inLibrary.ids = [songID]
            if !(try await musicQuery(inLibrary)).isEmpty { return true }
        }
        return false
    }

    /// Playlists of audiobooks, such as a series in reading order, by name.
    public func bookPlaylists() async throws -> [BookPlaylist] {
        var parameters = musicParameters(parent: nil, types: [.playlist])
        parameters.sortBy = [.sortName]
        parameters.sortOrder = [.ascending]
        parameters.fields = Self.musicListFields + [.childCount]
        let playlists = try await musicQuery(parameters)
        // Every playlist is looked at at once, rather than one round trip after another. Only its first entry is read
        // before it's known to hold books, since music playlists can be hundreds of songs long.
        //
        // Answers go by the playlist's ID, not its place in the list. Optimised builds with Xcode 27 gave every task
        // the place of the first playlist when it came from `enumerated()` over these large items, which left one
        // series, with the first one's name on another's books.
        let found = try await withThrowingTaskGroup(of: BookPlaylist?.self) { group in
            for playlist in playlists {
                guard let id = playlist.id else { continue }
                let name = playlist.name ?? ""
                group.addTask { try await self.bookPlaylist(id: id, name: name) }
            }
            var read: [String: BookPlaylist] = [:]
            for try await playlist in group { if let playlist { read[playlist.id] = playlist } }
            return read
        }
        return playlists.compactMap(\.id).compactMap { found[$0] }
    }

    /// The playlist `id` with the book files it holds, or nil when it doesn't start with a book or has gone.
    private func bookPlaylist(id: String, name: String) async throws -> BookPlaylist? {
        do {
            guard try await firstEntry(of: id)?.type == .audioBook else { return nil }
            return BookPlaylist(id: id, name: name, partIDs: try await playlistSongs(id).compactMap(\.id))
        } catch SerafinError.notFound {
            return nil
        }
    }

    /// A playlist's songs in order. Each carries the playlist entry ID that removing it needs.
    public func playlistSongs(_ playlistID: String) async throws -> [BaseItemDto] {
        var parameters = Paths.GetPlaylistItemsParameters()
        parameters.userID = userID
        parameters.fields = Self.musicListFields
        parameters.enableUserData = true
        parameters.imageTypeLimit = 1
        let request = Paths.getPlaylistItems(playlistID: playlistID, parameters: parameters)
        let result = try await cached(request.url, request.query) { try await self.client.send(request).value }
        return result.items ?? []
    }

    /// Makes a music playlist holding `songIDs`, and returns its ID.
    @discardableResult
    public func createPlaylist(named name: String, songIDs: [String]) async throws -> String? {
        let body = CreatePlaylistDto(ids: songIDs, isPublic: false, mediaType: .audio, name: name, userID: userID)
        return try await changing { try await client.send(Paths.createPlaylist(body)).value.id }
    }

    /// Adds songs to the end of a playlist.
    public func addToPlaylist(_ playlistID: String, songIDs: [String]) async throws {
        for batch in Self.batches(of: songIDs) {
            let parameters = Paths.AddItemToPlaylistParameters(ids: batch, userID: userID)
            try await changing {
                _ = try await client.send(Paths.addItemToPlaylist(playlistID: playlistID, parameters: parameters))
            }
        }
    }

    /// `ids` in lots of 100. The server takes them in the request's address, which has a length limit that a few
    /// hundred go past.
    static func batches(of ids: [String]) -> [[String]] {
        stride(from: 0, to: ids.count, by: 100).map { Array(ids[$0..<min($0 + 100, ids.count)]) }
    }

    /// Takes entries out of a playlist, by their playlist entry IDs.
    public func removeFromPlaylist(_ playlistID: String, entryIDs: [String]) async throws {
        for batch in Self.batches(of: entryIDs) {
            try await changing {
                _ = try await client.send(Paths.removeItemFromPlaylist(playlistID: playlistID, entryIDs: batch))
            }
        }
    }

    /// Moves one entry of a playlist to `index`, counted from zero, by its playlist entry ID.
    public func movePlaylistEntry(_ playlistID: String, entryID: String, to index: Int) async throws {
        try await changing {
            _ = try await client.send(Paths.moveItem(playlistID: playlistID, itemID: entryID, newIndex: index))
        }
    }

    /// Gives a playlist a new name.
    public func renamePlaylist(_ playlistID: String, to name: String) async throws {
        try await changing {
            _ = try await client.send(Paths.updatePlaylist(playlistID: playlistID, UpdatePlaylistDto(name: name)))
        }
    }

    /// Deletes a playlist. Its songs stay in the library.
    public func deletePlaylist(_ playlistID: String) async throws {
        try await changing { _ = try await client.send(Paths.deleteItem(itemID: playlistID)) }
    }

    // MARK: - Favourites

    /// Marks or unmarks an item as a favourite, and returns whether the server now has it as one.
    @discardableResult
    public func setFavourite(_ itemID: String, _ favourite: Bool) async throws -> Bool {
        let request =
            favourite
            ? Paths.markFavoriteItem(itemID: itemID, userID: userID)
            : Paths.unmarkFavoriteItem(itemID: itemID, userID: userID)
        return try await changing { try await client.send(request).value }.isFavorite ?? favourite
    }

    /// The user's favourite songs, albums and artists in a music library.
    public func musicFavourites(in viewID: String?) async throws -> (
        songs: [BaseItemDto], albums: [BaseItemDto], artists: [BaseItemDto]
    ) {
        var songs = musicParameters(parent: viewID, types: [.audio])
        songs.isFavorite = true
        songs.sortBy = [.sortName]
        var albums = musicParameters(parent: viewID, types: [.musicAlbum])
        albums.isFavorite = true
        albums.sortBy = [.sortName]
        var artists = Paths.GetArtistsParameters()
        artists.parentID = viewID
        artists.userID = userID
        artists.isFavorite = true
        artists.fields = Self.musicListFields
        artists.sortBy = [.sortName]
        artists.enableUserData = true
        let artistsRequest = Paths.getArtists(parameters: artists)
        let favouriteArtists = try await cached(artistsRequest.url, artistsRequest.query) {
            try await self.client.send(artistsRequest).value
        }
        return (try await musicQuery(songs), try await musicQuery(albums), favouriteArtists.items ?? [])
    }

    // MARK: - Search and lyrics

    /// Artists, albums, songs and playlists whose names hold `term` as the server matches them, from the music
    /// libraries only. ``searchMusic(_:scope:)`` allows for typos too.
    func serverMusic(_ term: String, scope: MusicSearchScope) async throws -> [BaseItemDto] {
        var found: [BaseItemDto] = []
        let kinds = scope.kinds.filter { $0 != .playlist }
        if !kinds.isEmpty {
            for view in try await audioViews(.music) {
                var parameters = musicParameters(parent: view.id, types: kinds)
                parameters.searchTerm = term
                parameters.limit = 80
                found += try await musicQuery(parameters)
            }
        }
        if scope.kinds.contains(.playlist) {
            found += try await musicPlaylists().filter { ($0.name ?? "").localizedCaseInsensitiveContains(term) }
        }
        return found
    }

    /// A song's lyrics, timed when the server has them so. Empty when it has none.
    public func lyrics(of songID: String) async throws -> [SongLyric] {
        let request = Paths.getLyrics(itemID: songID)
        let result: LyricDto
        do {
            result = try await cached(request.url, request.query, statuses: [404: .notFound]) {
                try await self.client.send(request).value
            }
        } catch SerafinError.notFound {
            return []
        }
        return (result.lyrics ?? []).compactMap { line in
            guard let text = line.text else { return nil }
            return SongLyric(start: line.start.map { .nanoseconds(Int64($0) * 100) }, text: text)
        }
    }

    // MARK: - Helpers

    /// Items by ID, in no particular order.
    public func musicItems(ids: [String]) async throws -> [BaseItemDto] {
        guard !ids.isEmpty else { return [] }
        var parameters = Paths.GetItemsParameters(userID: userID)
        parameters.ids = ids
        parameters.fields = Self.musicListFields
        parameters.enableUserData = true
        parameters.imageTypeLimit = 1
        return try await musicQuery(parameters)
    }

    func musicParameters(parent: String?, types: [BaseItemKind]) -> Paths.GetItemsParameters {
        var parameters = Paths.GetItemsParameters(userID: userID)
        parameters.parentID = parent
        parameters.includeItemTypes = types
        parameters.isRecursive = true
        parameters.fields = Self.musicListFields
        parameters.enableUserData = true
        parameters.imageTypeLimit = 1
        parameters.enableImageTypes = [.primary, .backdrop]
        return parameters
    }

    func musicQuery(_ parameters: Paths.GetItemsParameters) async throws -> [BaseItemDto] {
        let request = Paths.getItems(parameters: parameters)
        let result = try await cached(request.url, request.query) { try await self.client.send(request).value }
        return result.items ?? []
    }
}

/// A playlist of audiobooks, with the IDs of the book files it holds, in order, for matching to the books the Books
/// tab has put together.
public struct BookPlaylist: Hashable, Identifiable, Sendable {
    /// The playlist's ID on the server.
    public let id: String
    /// The playlist's name.
    public let name: String
    /// The IDs of the book files it holds, in order.
    public let partIDs: [String]

    /// Creates a playlist from the files it holds.
    public init(id: String, name: String, partIDs: [String]) {
        self.id = id
        self.name = name
        self.partIDs = partIDs
    }
}

/// A playlist of audiobooks, such as a series, as the books it holds in its order.
public struct BookSeries: Hashable, Identifiable, Sendable {
    /// The ID of the playlist the series comes from.
    public let id: String
    /// The series' name.
    public let name: String
    /// The books, in the playlist's order.
    public let books: [Audiobook]

    /// Creates a series from its books, in order.
    public init(id: String, name: String, books: [Audiobook]) {
        self.id = id
        self.name = name
        self.books = books
    }

    /// The series in `playlists` that hold at least one of `books`, each with its books in playlist order.
    public static func make(from playlists: [BookPlaylist], books: [Audiobook]) -> [BookSeries] {
        var bookOfPart: [String: Audiobook] = [:]
        for book in books {
            for part in book.parts { if let id = part.id { bookOfPart[id] = book } }
        }
        return playlists.compactMap { playlist in
            var seen = Set<String>()
            let ordered = playlist.partIDs.compactMap { bookOfPart[$0] }.filter { seen.insert($0.id).inserted }
            return ordered.isEmpty ? nil : BookSeries(id: playlist.id, name: playlist.name, books: ordered)
        }
    }
}
