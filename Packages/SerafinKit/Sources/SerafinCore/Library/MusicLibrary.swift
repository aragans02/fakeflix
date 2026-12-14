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
        parameters.fields = Self.audioFields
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
        parameters.fields = Self.audioFields
        parameters.enableUserData = true
        return try await client.send(Paths.getInstantMixFromMusicGenreByID(parameters: parameters)).value.items ?? []
    }

    // MARK: - Playlists

    /// The user's music playlists, by name.
    public func musicPlaylists() async throws -> [BaseItemDto] {
        var parameters = musicParameters(parent: nil, types: [.playlist])
        parameters.sortBy = [.sortName]
        parameters.sortOrder = [.ascending]
        parameters.fields = Self.audioFields + [.childCount]
        return try await musicQuery(parameters).filter { $0.mediaType == nil || $0.mediaType == .audio }
    }

    /// A playlist's songs in order. Each carries the playlist entry ID that removing it needs.
    public func playlistSongs(_ playlistID: String) async throws -> [BaseItemDto] {
        var parameters = Paths.GetPlaylistItemsParameters()
        parameters.userID = userID
        parameters.fields = Self.audioFields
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
        let parameters = Paths.AddItemToPlaylistParameters(ids: songIDs, userID: userID)
        try await changing { _ = try await client.send(Paths.addItemToPlaylist(playlistID: playlistID, parameters: parameters)) }
    }

    /// Takes entries out of a playlist, by their playlist entry IDs.
    public func removeFromPlaylist(_ playlistID: String, entryIDs: [String]) async throws {
        try await changing {
            _ = try await client.send(Paths.removeItemFromPlaylist(playlistID: playlistID, entryIDs: entryIDs))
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
        artists.fields = Self.audioFields
        artists.sortBy = [.sortName]
        artists.enableUserData = true
        let artistsRequest = Paths.getArtists(parameters: artists)
        let favouriteArtists = try await cached(artistsRequest.url, artistsRequest.query) {
            try await self.client.send(artistsRequest).value
        }
        return (try await musicQuery(songs), try await musicQuery(albums), favouriteArtists.items ?? [])
    }

    // MARK: - Search and lyrics

    /// Artists, albums, songs and playlists whose names match `term`. Audiobooks are a type of their own, so they
    /// don't turn up.
    public func searchMusic(_ term: String, scope: MusicSearchScope) async throws -> [BaseItemDto] {
        var parameters = musicParameters(parent: nil, types: scope.kinds)
        parameters.searchTerm = term
        parameters.limit = 80
        return try await musicQuery(parameters)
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
        parameters.fields = Self.audioFields
        parameters.enableUserData = true
        parameters.imageTypeLimit = 1
        return try await musicQuery(parameters)
    }

    func musicParameters(parent: String?, types: [BaseItemKind]) -> Paths.GetItemsParameters {
        var parameters = Paths.GetItemsParameters(userID: userID)
        parameters.parentID = parent
        parameters.includeItemTypes = types
        parameters.isRecursive = true
        parameters.fields = Self.audioFields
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
