import AppIntents
import Foundation
import JellyfinAPI
import SerafinCore
import SerafinPlayback

/// A song, album, artist or playlist, as Siri and Shortcuts see it.
public struct MusicEntity: AppEntity {
    /// What it is.
    enum Kind: String, Sendable {
        case song, album, artist, playlist

        init?(_ type: BaseItemKind?) {
            switch type {
            case .audio: self = .song
            case .musicAlbum: self = .album
            case .musicArtist: self = .artist
            case .playlist: self = .playlist
            default: return nil
            }
        }

        /// Its name, such as "Album".
        var title: String {
            switch self {
            case .song:
                String(localized: "Song", bundle: .module, comment: "The kind of a title in Siri and Shortcuts.")
            case .album:
                String(localized: "Album", bundle: .module, comment: "The kind of a title in Siri and Shortcuts.")
            case .artist:
                String(localized: "Artist", bundle: .module, comment: "The kind of a title in Siri and Shortcuts.")
            case .playlist:
                String(localized: "Playlist", bundle: .module, comment: "The kind of a title in Siri and Shortcuts.")
            }
        }

        var systemImage: String {
            switch self {
            case .song: "music.note"
            case .album: "square.stack"
            case .artist: "music.mic"
            case .playlist: "music.note.list"
            }
        }
    }

    public static let typeDisplayRepresentation = TypeDisplayRepresentation(
        name: LocalizedStringResource(
            "Music", comment: "What Siri and Shortcuts call a song, album, artist or playlist in the library."))

    public static let defaultQuery = MusicEntityQuery()

    /// The item's ID on the server.
    public let id: String
    /// The name.
    let title: String
    /// Who it's by, for a song or album.
    let artist: String?
    let kind: Kind

    /// An entity for an item, or nil when it isn't music or has no ID or name.
    init?(_ item: BaseItemDto) {
        guard let id = item.id, ItemID.isPlain(id), let kind = Kind(item.type), let name = item.name, !name.isEmpty
        else { return nil }
        self.id = id
        self.kind = kind
        title = name
        switch kind {
        case .song:
            let artists = AudioEngine.artists(of: item)
            artist = artists.isEmpty ? nil : artists
        case .album: artist = item.albumArtist
        case .artist, .playlist: artist = nil
        }
    }

    public var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: LocalizedStringResource("\(title)", comment: "Text from the library or the app, shown as it is."),
            subtitle: LocalizedStringResource(
                "\(caption)", comment: "Text from the library or the app, shown as it is."),
            image: DisplayRepresentation.Image(systemName: kind.systemImage)
        )
    }

    /// What sets it apart in a list, such as "Album · Scott Joplin".
    var caption: String {
        guard let artist else { return kind.title }
        return String(
            localized: "\(kind.title) · \(artist)", bundle: .module,
            comment: "The kind of some music and who it's by, in Siri and Shortcuts, such as Album · Scott Joplin.")
    }

    /// The most matches a spoken or typed name offers.
    static let matchLimit = 15

    /// Entities for what a search found, best first, each once.
    static func matches(_ items: [BaseItemDto]) -> [MusicEntity] {
        var seen: Set<String> = []
        return Array(items.compactMap(MusicEntity.init).filter { seen.insert($0.id).inserted }.prefix(matchLimit))
    }

    /// "Maple Leaf Rag by Scott Joplin" as a name and who it's by, or nil without a "by".
    static func splitArtist(_ words: String) -> (name: String, artist: String)? {
        guard let by = words.range(of: " by ", options: [.caseInsensitive, .backwards]) else { return nil }
        let name = words[..<by.lowerBound].trimmingCharacters(in: .whitespaces)
        let artist = words[by.upperBound...].trimmingCharacters(in: .whitespaces)
        return name.isEmpty || artist.isEmpty ? nil : (name, artist)
    }
}

/// Finds songs, albums, artists and playlists for Siri and Shortcuts, as the Music tab's search does.
///
/// While the app lock is on it suggests nothing and refuses to search, as ``MediaEntityQuery`` does.
public struct MusicEntityQuery: EntityStringQuery {
    @Dependency private var session: AppSession
    @Dependency private var lock: AppLock

    /// Creates the query.
    public init() {}

    public func entities(for identifiers: [MusicEntity.ID]) async throws -> [MusicEntity] {
        try await MusicShelf.open(session, lock).music(ids: identifiers)
    }

    public func entities(matching string: String) async throws -> [MusicEntity] {
        try await MusicShelf.open(session, lock).music(matching: string)
    }

    @MainActor public func suggestedEntities() async throws -> [MusicEntity] {
        guard !lock.isEnabled else { return [] }
        return try await RecentSuggestions.names("music", for: session) {
            try await MusicShelf.open(session, lock).suggestions()
        }
    }
}

/// A music playlist, as Siri and Shortcuts see it, for adding songs to.
public struct PlaylistEntity: AppEntity {
    public static let typeDisplayRepresentation = TypeDisplayRepresentation(
        name: LocalizedStringResource("Playlist", comment: "The kind of a title in Siri and Shortcuts."))

    public static let defaultQuery = PlaylistEntityQuery()

    /// The playlist's ID on the server.
    public let id: String
    /// The name.
    let title: String

    /// An entity for a playlist, or nil when it has no ID or name.
    init?(_ item: BaseItemDto) {
        guard let id = item.id, ItemID.isPlain(id), let name = item.name, !name.isEmpty else { return nil }
        self.id = id
        title = name
    }

    public var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: LocalizedStringResource("\(title)", comment: "Text from the library or the app, shown as it is."),
            image: DisplayRepresentation.Image(systemName: "music.note.list")
        )
    }
}

/// Finds music playlists for Siri and Shortcuts.
public struct PlaylistEntityQuery: EntityStringQuery {
    @Dependency private var session: AppSession
    @Dependency private var lock: AppLock

    /// Creates the query.
    public init() {}

    public func entities(for identifiers: [PlaylistEntity.ID]) async throws -> [PlaylistEntity] {
        let all = try await MusicShelf.open(session, lock).playlists()
        return identifiers.compactMap { id in all.first { $0.id == id } }
    }

    public func entities(matching string: String) async throws -> [PlaylistEntity] {
        try await MusicShelf.open(session, lock).playlists().filter {
            $0.title.localizedStandardContains(string)
        }
    }

    public func suggestedEntities() async throws -> [PlaylistEntity] {
        guard await !lock.isEnabled else { return [] }
        return try await MusicShelf.open(session, lock).playlists()
    }
}

/// The names last suggested to Siri and Shortcuts, kept for an hour. The app offers them again each time it's put
/// away, and asking the server for the same lists every time would spend data on something nobody is looking at.
@MainActor enum RecentSuggestions {
    private static let lifetime = TimeInterval(60 * 60)
    private static var kept: [String: (made: Date, names: any Sendable)] = [:]

    /// The names kept under `key` for the signed-in account, or fresh ones from `load`. On mobile data, a personal
    /// hotspot or in Low Data Mode, older ones do.
    static func names<Entity: Sendable>(
        _ key: String, for session: AppSession, load: () async throws -> [Entity]
    ) async throws -> [Entity] {
        await session.load()
        let key = "\(key) \(session.account.map { String(describing: $0.key) } ?? "")"
        let savesData = NetworkWatcher.shared.isExpensive || NetworkWatcher.shared.isConstrained
        if let last = kept[key], let names = last.names as? [Entity],
            savesData || Date.now.timeIntervalSince(last.made) < lifetime
        {
            return names
        }
        let names = try await load()
        kept[key] = (.now, names)
        return names
    }
}

/// The music library as the queries read it.
@MainActor private struct MusicShelf {
    /// The most of each kind that Siri and Shortcuts suggest.
    private static let suggestionLimit = 15

    let session: AppSession
    let library: LibraryRepository

    /// - Throws: ``IntentError/locked`` while the app lock is on, and ``IntentError/signedOut`` when no one is signed
    ///   in.
    static func open(_ session: AppSession, _ lock: AppLock) async throws -> MusicShelf {
        guard !lock.isEnabled else { throw IntentError.locked }
        await session.load()
        guard let library = session.library else { throw IntentError.signedOut }
        return MusicShelf(session: session, library: library)
    }

    func music(ids: [String]) async throws -> [MusicEntity] {
        let wanted = ids.filter(ItemID.isPlain)
        let items: [BaseItemDto]
        do {
            items = try await library.musicItems(ids: wanted)
        } catch {
            items = saved
            guard !items.isEmpty else { throw IntentError(error) }
        }
        let found = items.compactMap(MusicEntity.init)
        return wanted.compactMap { id in found.first { $0.id == id } }
    }

    func music(matching words: String) async throws -> [MusicEntity] {
        do {
            let found = MusicEntity.matches(try await library.searchMusic(words, scope: .all))
            guard let split = MusicEntity.splitArtist(words) else { return found }
            // "Maple Leaf Rag by Scott Joplin": the name, by that artist, before anything the whole phrase brings up.
            let named = MusicEntity.matches(try await library.searchMusic(split.name, scope: .all))
                .filter { $0.artist?.localizedStandardContains(split.artist) == true }
            return named.isEmpty ? found : named
        } catch {
            let matching = MusicEntity.matches(
                saved.filter { $0.name?.localizedStandardContains(words) == true })
            guard !matching.isEmpty else { throw IntentError(error) }
            return matching
        }
    }

    /// The user's playlists, then the artists and albums they played last.
    func suggestions() async throws -> [MusicEntity] {
        do {
            let playlists = try await library.musicPlaylists().prefix(Self.suggestionLimit)
            let artists = try await library.recentArtists(in: nil)
            let albums = try await library.recentlyPlayedAlbums(in: nil, limit: Self.suggestionLimit)
            return (playlists + artists + albums).compactMap(MusicEntity.init)
        } catch {
            guard !saved.isEmpty else { throw IntentError(error) }
            return Array(saved.compactMap(MusicEntity.init).prefix(Self.suggestionLimit))
        }
    }

    func playlists() async throws -> [PlaylistEntity] {
        do {
            return try await library.musicPlaylists().compactMap(PlaylistEntity.init)
        } catch {
            throw IntentError(error)
        }
    }

    /// What's on the device, for when the server can't be reached: playlists, artists, albums, then songs.
    private var saved: [BaseItemDto] {
        #if os(iOS)
            guard let downloads = session.audioDownloads else { return [] }
            return downloads.offlinePlaylists + downloads.offlineArtists + downloads.offlineAlbums + downloads.songs
        #else
            return []
        #endif
    }
}
