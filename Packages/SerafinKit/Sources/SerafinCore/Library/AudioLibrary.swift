import Foundation
import JellyfinAPI

/// The kinds of audio library Fakeflix shows, each on a tab of its own.
public enum AudioLibraryKind: Sendable, Hashable {
    /// Music: albums, artists and songs.
    case music
    /// Audiobooks.
    case books

    var collectionType: CollectionType {
        switch self {
        case .music: .music
        case .books: .books
        }
    }
}

/// An audiobook: one file, such as an M4B, or several parts in one folder, such as a book ripped to one MP3 per
/// chapter. Jellyfin lists each file as an item of its own, so the parts are put together here.
public struct Audiobook: Identifiable, Hashable, Sendable {
    /// The folder and album the parts share, or the single file's ID.
    public let id: String
    /// The parts in listening order. Never empty.
    public let parts: [BaseItemDto]

    /// The name of the folder the parts are in, which titles a book whose files carry no album tag.
    public let folderName: String?

    /// Creates a book from its parts, putting them in listening order: disc, then track, then name.
    public init(id: String, parts: [BaseItemDto], folderName: String? = nil) {
        self.id = id
        self.parts = parts.sorted(by: Self.listeningOrder)
        self.folderName = folderName
    }

    /// The part whose cover and details stand for the book.
    public var first: BaseItemDto { parts[0] }

    /// The book's title: the album tag the parts share, else the folder's name for a book in parts, else the file's
    /// own name.
    public var title: String {
        if let album = first.album, !album.isEmpty, parts.allSatisfy({ $0.album == album }) { return album }
        if parts.count > 1, let folderName, !folderName.isEmpty { return folderName }
        return first.name ?? folderName ?? ""
    }

    /// Who wrote it, as the files' album artist or artist tags say.
    public var author: String? {
        if let artist = first.albumArtist, !artist.isEmpty { return artist }
        return first.artists?.first { !$0.isEmpty }
    }

    /// How long the whole book runs, in ticks, or nil when the server doesn't know.
    public var durationTicks: Int? {
        let ticks = parts.compactMap(\.runTimeTicks)
        return ticks.count == parts.count ? ticks.reduce(0, +) : nil
    }

    /// Where the listener is: the first part not finished and how far into it, or nil when every part is finished.
    public var resumePoint: (part: Int, ticks: Int)? {
        guard let index = parts.firstIndex(where: { $0.userData?.isPlayed != true }) else { return nil }
        return (index, parts[index].userData?.playbackPositionTicks ?? 0)
    }

    /// How far through the book the listener is, in ticks from its start.
    public var listenedTicks: Int {
        guard let resume = resumePoint else { return durationTicks ?? 0 }
        return parts[..<resume.part].compactMap(\.runTimeTicks).reduce(0, +) + resume.ticks
    }

    /// How much of the book has been heard, from 0 to 1, or nil when its length isn't known.
    public var progress: Double? {
        guard let total = durationTicks, total > 0 else { return nil }
        return min(1, Double(listenedTicks) / Double(total))
    }

    /// Whether every part has been heard to the end.
    public var isFinished: Bool { resumePoint == nil }

    /// Whether the listener has started and not finished it.
    public var isInProgress: Bool { !isFinished && listenedTicks > 0 }

    /// When any part was last played.
    public var lastPlayed: Date? {
        parts.compactMap { $0.userData?.lastPlayedDate }.max()
    }

    /// When the book arrived on the server.
    public var added: Date? { parts.compactMap(\.dateCreated).min() }

    static func listeningOrder(_ a: BaseItemDto, _ b: BaseItemDto) -> Bool {
        let discs = (a.parentIndexNumber ?? 0, b.parentIndexNumber ?? 0)
        if discs.0 != discs.1 { return discs.0 < discs.1 }
        let tracks = (a.indexNumber ?? Int.max, b.indexNumber ?? Int.max)
        if tracks.0 != tracks.1 { return tracks.0 < tracks.1 }
        return (a.sortName ?? a.name ?? "").localizedStandardCompare(b.sortName ?? b.name ?? "") == .orderedAscending
    }

    /// Puts the audiobook files Jellyfin lists into books. The files in one folder are one book, unless they carry
    /// different album tags, as in an author's folder holding several single-file books; then each album is a book.
    ///
    /// - Parameter folderNames: The names of the folders the files are in, by ID, for titling books whose files
    ///   aren't tagged.
    public static func grouping(_ items: [BaseItemDto], folderNames: [String: String] = [:]) -> [Audiobook] {
        var order: [String] = []
        var folders: [String: [BaseItemDto]] = [:]
        for item in items {
            guard let id = item.id else { continue }
            let key = item.parentID ?? id
            if folders[key] == nil { order.append(key) }
            folders[key, default: []].append(item)
        }
        return order.flatMap { key -> [Audiobook] in
            let files = folders[key] ?? []
            let name = folderNames[key]
            let albums = Set(files.compactMap { $0.album }.filter { !$0.isEmpty })
            // Several albums in one folder, each tagged on every file: a book per album.
            guard albums.count > 1, files.allSatisfy({ !($0.album ?? "").isEmpty }) else {
                return [Audiobook(id: key, parts: files, folderName: name)]
            }
            var albumOrder: [String] = []
            var byAlbum: [String: [BaseItemDto]] = [:]
            for file in files {
                let album = file.album ?? ""
                if byAlbum[album] == nil { albumOrder.append(album) }
                byAlbum[album, default: []].append(file)
            }
            return albumOrder.map { Audiobook(id: "\(key)|\($0)", parts: byAlbum[$0] ?? [], folderName: name) }
        }
    }
}

extension LibraryRepository {
    /// The fields audio lists ask for.
    static let audioFields: [ItemFields] = [.primaryImageAspectRatio, .overview, .dateCreated, .sortName]

    /// The user's libraries of `kind`, in the server's order.
    public func audioViews(_ kind: AudioLibraryKind) async throws -> [BaseItemDto] {
        let request = Paths.getUserViews(parameters: Paths.GetUserViewsParameters(userID: userID))
        let result = try await cached(request.url, request.query) { try await self.client.send(request).value }
        return (result.items ?? []).filter { $0.collectionType == kind.collectionType }
    }

    // MARK: - Music

    /// A music library's albums, by name.
    public func albums(in viewID: String?, sortBy sort: [ItemSortBy] = [.sortName], ascending: Bool = true)
        async throws -> [BaseItemDto]
    {
        var parameters = audioParameters(parent: viewID, types: [.musicAlbum])
        parameters.sortBy = sort
        parameters.sortOrder = [ascending ? .ascending : .descending]
        return try await items(parameters)
    }

    /// An artist's albums, newest first.
    public func albums(byArtist artistID: String) async throws -> [BaseItemDto] {
        var parameters = audioParameters(parent: nil, types: [.musicAlbum])
        parameters.albumArtistIDs = [artistID]
        parameters.sortBy = [.productionYear, .sortName]
        parameters.sortOrder = [.descending, .ascending]
        return try await items(parameters)
    }

    /// A music library's album artists, by name.
    public func artists(in viewID: String?) async throws -> [BaseItemDto] {
        var parameters = Paths.GetArtistsParameters()
        parameters.parentID = viewID
        parameters.userID = userID
        parameters.fields = Self.audioFields
        parameters.sortBy = [.sortName]
        parameters.sortOrder = [.ascending]
        parameters.enableUserData = true
        parameters.imageTypeLimit = 1
        parameters.enableImageTypes = [.primary]
        let request = Paths.getArtists(parameters: parameters)
        let result = try await cached(request.url, request.query) { try await self.client.send(request).value }
        return result.items ?? []
    }

    /// An album's songs in play order: disc, then track.
    public func tracks(ofAlbum albumID: String) async throws -> [BaseItemDto] {
        var parameters = audioParameters(parent: albumID, types: [.audio])
        parameters.sortBy = [.parentIndexNumber, .indexNumber, .sortName]
        parameters.sortOrder = [.ascending]
        return try await items(parameters)
    }

    /// Every song in a music library, by name.
    public func songs(in viewID: String?, limit: Int = 500) async throws -> [BaseItemDto] {
        var parameters = audioParameters(parent: viewID, types: [.audio])
        parameters.sortBy = [.sortName]
        parameters.sortOrder = [.ascending]
        parameters.limit = limit
        return try await items(parameters)
    }

    /// Songs played most recently, for the Music tab's first row.
    public func recentlyPlayedSongs(in viewID: String?, limit: Int = 20) async throws -> [BaseItemDto] {
        var parameters = audioParameters(parent: viewID, types: [.audio])
        parameters.sortBy = [.datePlayed]
        parameters.sortOrder = [.descending]
        parameters.filters = [.isPlayed]
        parameters.limit = limit
        return try await items(parameters)
    }

    /// A shuffled pick of songs from a library or an artist, for Shuffle.
    public func shuffledSongs(in viewID: String?, artistID: String? = nil, limit: Int = 200) async throws
        -> [BaseItemDto]
    {
        var parameters = audioParameters(parent: viewID, types: [.audio])
        if let artistID { parameters.artistIDs = [artistID] }
        parameters.sortBy = [.random]
        parameters.limit = limit
        // A random order is different every time, so it isn't cached.
        return try await client.send(Paths.getItems(parameters: parameters)).value.items ?? []
    }

    // MARK: - Books

    /// A books library's audiobooks, put together from their files.
    public func audiobooks(in viewID: String?) async throws -> [Audiobook] {
        var parameters = audioParameters(parent: viewID, types: [.audioBook])
        parameters.sortBy = [.sortName]
        parameters.sortOrder = [.ascending]
        let files = try await items(parameters)
        return Audiobook.grouping(files, folderNames: try await folderNames(of: files))
    }

    /// The names of the folders `files` are in, by folder ID, asked for a hundred at a time.
    private func folderNames(of files: [BaseItemDto]) async throws -> [String: String] {
        var ids: [String] = []
        for id in files.compactMap(\.parentID) where !ids.contains(id) { ids.append(id) }
        var names: [String: String] = [:]
        for start in stride(from: 0, to: ids.count, by: 100) {
            var parameters = Paths.GetItemsParameters(userID: userID)
            parameters.ids = Array(ids[start..<min(start + 100, ids.count)])
            parameters.enableImages = false
            for folder in try await items(parameters) {
                if let id = folder.id, let name = folder.name { names[id] = name }
            }
        }
        return names
    }

    /// One part of a book with its chapters, for playing it.
    public func audioItem(id: String) async throws -> BaseItemDto {
        try await item(id: id)
    }

    /// Forgets what the server said, so the next read of anything asks again, such as after listening.
    public func refreshAudio() {
        clearCache()
    }

    // MARK: - Helpers

    private func audioParameters(parent: String?, types: [BaseItemKind]) -> Paths.GetItemsParameters {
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

    private func items(_ parameters: Paths.GetItemsParameters) async throws -> [BaseItemDto] {
        let request = Paths.getItems(parameters: parameters)
        let result = try await cached(request.url, request.query) { try await self.client.send(request).value }
        return result.items ?? []
    }
}
