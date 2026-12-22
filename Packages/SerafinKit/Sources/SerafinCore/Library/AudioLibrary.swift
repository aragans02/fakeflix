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

    /// The folder a file is in, from its path, or nil when the server doesn't send the path.
    static func folder(of item: BaseItemDto) -> String? {
        guard let path = item.path, !path.isEmpty else { return nil }
        let separator: Character = path.contains("\\") && !path.contains("/") ? "\\" : "/"
        guard let cut = path.lastIndex(of: separator) else { return nil }
        let folder = String(path[..<cut])
        return folder.isEmpty ? nil : folder
    }

    /// Puts the audiobook files Jellyfin lists into books.
    ///
    /// Files in one folder are one book, unless every file there is tagged and the tags name several albums, as in
    /// an author's folder of single-file books; then each album is a book. Without a path, files that share an album
    /// and author tag are one book, and any other file is a book of its own.
    public static func grouping(_ items: [BaseItemDto]) -> [Audiobook] {
        var order: [String] = []
        var groups: [String: [BaseItemDto]] = [:]
        for item in items {
            guard let id = item.id else { continue }
            let album = (item.album ?? "").trimmingCharacters(in: .whitespaces)
            let author = item.albumArtist ?? item.artists?.first ?? ""
            let key: String
            if let folder = folder(of: item) {
                key = "folder|" + folder
            } else if !album.isEmpty {
                key = "album|\(author)|\(album)"
            } else if let parent = item.parentID {
                key = "parent|" + parent
            } else {
                key = "item|" + id
            }
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(item)
        }
        let books = order.flatMap { key -> [Audiobook] in
            let files = groups[key] ?? []
            let folderName = files.first.flatMap(folder(of:)).flatMap { $0.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last }.map(String.init)
            let albums = Set(files.compactMap(\.album).filter { !$0.isEmpty })
            guard key.hasPrefix("folder|"), albums.count > 1, files.allSatisfy({ !($0.album ?? "").isEmpty }) else {
                return [Audiobook(id: key, parts: files, folderName: folderName)]
            }
            var albumOrder: [String] = []
            var byAlbum: [String: [BaseItemDto]] = [:]
            for file in files {
                let album = file.album ?? ""
                if byAlbum[album] == nil { albumOrder.append(album) }
                byAlbum[album, default: []].append(file)
            }
            return albumOrder.map {
                Audiobook(id: "\(key)|\($0)", parts: byAlbum[$0] ?? [], folderName: folderName)
            }
        }
        return mergingSameAlbum(books)
    }

    /// Joins books whose files all carry the same album and author, such as one book split across disc folders.
    static func mergingSameAlbum(_ books: [Audiobook]) -> [Audiobook] {
        var merged: [Audiobook] = []
        var index: [String: Int] = [:]
        for book in books {
            let album = book.first.album ?? ""
            guard !album.isEmpty, book.parts.allSatisfy({ $0.album == album }) else {
                merged.append(book)
                continue
            }
            let key = "\(book.author ?? "")|\(album)"
            if let at = index[key] {
                let earlier = merged[at]
                merged[at] = Audiobook(
                    id: earlier.id, parts: earlier.parts + book.parts, folderName: earlier.folderName)
            } else {
                index[key] = merged.count
                merged.append(book)
            }
        }
        return merged
    }

    /// The year the book came out, as its files say.
    public var year: Int? { parts.lazy.compactMap(\.productionYear).first }
}

extension LibraryRepository {
    /// The fields audio lists ask for.
    static let audioFields: [ItemFields] = [.primaryImageAspectRatio, .overview, .dateCreated, .sortName, .path]

    /// The fields music lists ask for: only what a row or card shows. Descriptions and file paths are left for the
    /// screens that show one item, which keeps long lists small over a slow connection.
    static let musicListFields: [ItemFields] = [.primaryImageAspectRatio, .dateCreated, .sortName]

    /// The user's libraries of `kind`, in the server's order.
    public func audioViews(_ kind: AudioLibraryKind) async throws -> [BaseItemDto] {
        let request = Paths.getUserViews(parameters: Paths.GetUserViewsParameters(userID: userID))
        let result = try await cached(request.url, request.query) { try await self.client.send(request).value }
        return (result.items ?? []).filter { $0.collectionType == kind.collectionType }
    }

    // MARK: - Music

    /// A music library's albums, by name.
    public func albums(
        in viewID: String?, sortBy sort: [ItemSortBy] = [.sortName], ascending: Bool = true, limit: Int? = nil
    ) async throws -> [BaseItemDto] {
        var parameters = audioParameters(parent: viewID, types: [.musicAlbum])
        parameters.sortBy = sort
        parameters.sortOrder = [ascending ? .ascending : .descending]
        parameters.limit = limit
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

    /// A music library's album artists, by name: all of them, or the first `limit`.
    public func artists(in viewID: String?, limit: Int? = nil) async throws -> [BaseItemDto] {
        let request = Paths.getArtists(parameters: artistParameters(in: viewID, limit: limit))
        let result = try await cached(request.url, request.query) { try await self.client.send(request).value }
        return result.items ?? []
    }

    /// What ``artists(in:limit:)`` asks for.
    func artistParameters(in viewID: String?, limit: Int? = nil) -> Paths.GetArtistsParameters {
        var parameters = Paths.GetArtistsParameters()
        parameters.limit = limit
        parameters.parentID = viewID
        parameters.userID = userID
        parameters.fields = Self.musicListFields
        parameters.sortBy = [.sortName]
        parameters.sortOrder = [.ascending]
        parameters.enableUserData = true
        parameters.imageTypeLimit = 1
        parameters.enableImageTypes = [.primary]
        return parameters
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
        return Audiobook.grouping(try await items(parameters))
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
        // Books need their paths, which put their files together, and their descriptions.
        parameters.fields = types.contains(.audioBook) ? Self.audioFields : Self.musicListFields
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
