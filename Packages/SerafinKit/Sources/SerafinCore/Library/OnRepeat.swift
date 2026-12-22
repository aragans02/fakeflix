import Foundation
import JellyfinAPI
import Synchronization

/// Listens and the On Repeat playlist.
///
/// Jellyfin's play count goes up whenever a short song stops past a few seconds, so skips count as plays. Fakeflix
/// keeps its own log instead: a song counts once it has played for 30 seconds or half its length. The log lives in
/// the user's display preferences on the server, under a client name of its own, so every device signed in to the
/// account adds to the same log and reads the same On Repeat.
extension LibraryRepository {
    /// The name of the playlist Fakeflix keeps up to date.
    public static let onRepeatName = "On Repeat"
    /// How far back On Repeat looks.
    static let listenWindowMinutes = 28 * 24 * 60
    private static let listensPreferences = "fakeflix-listens"
    private static let listensClient = "Fakeflix"
    private static let listenPrefix = "l."

    /// Each song's listens in the last 28 days, as minutes since 1970, by song ID.
    public func listens() async throws -> [String: [Int]] {
        Self.listens(in: try await listenPreferences().customPrefs ?? [:])
    }

    /// Adds a listen to a song, and drops listens older than 28 days.
    public func recordListen(_ songID: String) async throws {
        var preferences = try await listenPreferences()
        let now = Int(Date().timeIntervalSince1970 / 60)
        var log = Self.listens(in: preferences.customPrefs ?? [:])
        log[songID, default: []].append(now)
        var custom = (preferences.customPrefs ?? [:]).filter { !$0.key.hasPrefix(Self.listenPrefix) }
        for (id, minutes) in log {
            custom[Self.listenPrefix + id] = .some(minutes.map(String.init).joined(separator: " "))
        }
        preferences.customPrefs = custom
        try await saveFakeflixPreferences(Self.listensPreferences, preferences)
        ListenLogCache.shared.update(preferences, for: userID)
    }

    /// The songs On Repeat holds: the most listened to in the last 28 days, then the most recent among equals, up to
    /// `limit`. While the log is young it's topped up from the server's play counts in the same window.
    public func onRepeatSongIDs(listens: [String: [Int]], limit: Int = 25) async throws -> [String] {
        struct Entry {
            let id: String
            let count: Int
            let last: Int
        }
        let entries: [Entry] = listens.map { key, minutes in
            Entry(id: key, count: minutes.count, last: minutes.max() ?? 0)
        }
        let ranked = entries.sorted { a, b in a.count == b.count ? a.last > b.last : a.count > b.count }
        var ids: [String] = ranked.prefix(limit).map { $0.id }
        if ids.count < 20 {
            var parameters = musicParameters(parent: nil, types: [.audio])
            parameters.filters = [.isPlayed]
            parameters.sortBy = [.playCount, .datePlayed]
            parameters.sortOrder = [.descending]
            parameters.limit = 80
            let cutoff = Date().addingTimeInterval(-Double(Self.listenWindowMinutes) * 60)
            for song in try await musicQuery(parameters) where ids.count < limit {
                guard let id = song.id, !ids.contains(id), let played = song.userData?.lastPlayedDate, played > cutoff
                else { continue }
                ids.append(id)
            }
        }
        // Only songs still in the library: a deleted song can't go into a playlist.
        let present = Set(try await musicItems(ids: ids).filter { $0.type == .audio }.compactMap(\.id))
        return ids.filter { present.contains($0) }
    }

    /// Brings the On Repeat playlist up to date, making it the first time there's something to put in it.
    /// Returns the playlist, if there is one.
    @discardableResult
    public func refreshOnRepeat(listens: [String: [Int]]) async throws -> BaseItemDto? {
        // Another device may have changed the playlist, so read it fresh.
        try await Self.readingFresh { try await updateOnRepeat(listens: listens) }
    }

    private func updateOnRepeat(listens: [String: [Int]]) async throws -> BaseItemDto? {
        let ids = try await onRepeatSongIDs(listens: listens)
        let existing = try await musicPlaylists().first { $0.name == Self.onRepeatName }
        guard let playlistID = existing?.id else {
            guard !ids.isEmpty else { return nil }
            try await createPlaylist(named: Self.onRepeatName, songIDs: ids)
            return try await musicPlaylists().first { $0.name == Self.onRepeatName }
        }
        let current = try await playlistSongs(playlistID)
        guard current.compactMap(\.id) != ids else { return existing }
        let entries = current.compactMap(\.playlistItemID)
        if !entries.isEmpty { try await removeFromPlaylist(playlistID, entryIDs: entries) }
        if !ids.isEmpty { try await addToPlaylist(playlistID, songIDs: ids) }
        return try await musicPlaylists().first { $0.id == playlistID } ?? existing
    }

    /// The listen log, read from the server at most every ten minutes. Every song played adds to it, so reading it
    /// afresh each time cost a round trip per song. Another device's listens in those minutes can be missed; the log
    /// is for On Repeat, where one listen more or less doesn't matter.
    private func listenPreferences() async throws -> ListenPreferences {
        if let kept = ListenLogCache.shared.value(for: userID) { return kept }
        let preferences = try await fakeflixPreferences(Self.listensPreferences)
        ListenLogCache.shared.store(preferences, for: userID)
        return preferences
    }

    /// One of Fakeflix's own preference sets on the server, kept per user under the client name "Fakeflix". Jellyfin
    /// stores these for any client, so they're a place to keep small per-user data every device can reach.
    func fakeflixPreferences(_ id: String) async throws -> ListenPreferences {
        let request = Paths.getDisplayPreferences(
            displayPreferencesID: id, userID: userID, client: Self.listensClient
        ).withResponse(ListenPreferences.self)
        return try await client.send(request).value
    }

    /// Saves one of Fakeflix's preference sets.
    func saveFakeflixPreferences(_ id: String, _ preferences: ListenPreferences) async throws {
        var preferences = preferences
        preferences.client = Self.listensClient
        var request = Paths.updateDisplayPreferences(
            displayPreferencesID: id, userID: userID, client: Self.listensClient, DisplayPreferencesDto())
        request.body = preferences
        _ = try await client.send(request)
    }

    /// The listens a set of preferences holds, without those older than 28 days or unreadable.
    static func listens(in custom: [String: String?]) -> [String: [Int]] {
        let cutoff = Int(Date().timeIntervalSince1970 / 60) - listenWindowMinutes
        var log: [String: [Int]] = [:]
        for (key, stored) in custom where key.hasPrefix(listenPrefix) {
            guard let value = stored else { continue }
            let minutes = value.split(separator: " ").compactMap { Int($0) }.filter { $0 >= cutoff }
            if !minutes.isEmpty { log[String(key.dropFirst(listenPrefix.count))] = minutes }
        }
        return log
    }
}

/// Display preferences as the server sends them. The SDK's own type can't be used: the server puts nulls among the
/// custom preferences, which a dictionary of strings can't hold.
struct ListenPreferences: Codable, Sendable {
    var id: String?
    var sortBy: String?
    var sortOrder: String?
    var rememberIndexing: Bool?
    var rememberSorting: Bool?
    var showBackdrop: Bool?
    var showSidebar: Bool?
    var primaryImageHeight: Int?
    var primaryImageWidth: Int?
    var scrollDirection: String?
    var customPrefs: [String: String?]?
    var client: String?

    enum CodingKeys: String, CodingKey {
        case id = "Id"
        case sortBy = "SortBy"
        case sortOrder = "SortOrder"
        case rememberIndexing = "RememberIndexing"
        case rememberSorting = "RememberSorting"
        case showBackdrop = "ShowBackdrop"
        case showSidebar = "ShowSidebar"
        case primaryImageHeight = "PrimaryImageHeight"
        case primaryImageWidth = "PrimaryImageWidth"
        case scrollDirection = "ScrollDirection"
        case customPrefs = "CustomPrefs"
        case client = "Client"
    }
}

/// The listen log as last read or written, for each user, kept for ten minutes.
final class ListenLogCache: Sendable {
    static let shared = ListenLogCache()
    static let lifetime: TimeInterval = 600

    private let entries = Mutex<[String: (preferences: ListenPreferences, saved: Date)]>([:])

    func value(for userID: String) -> ListenPreferences? {
        entries.withLock { entries in
            guard let entry = entries[userID], Date().timeIntervalSince(entry.saved) < Self.lifetime else { return nil }
            return entry.preferences
        }
    }

    func store(_ preferences: ListenPreferences, for userID: String) {
        entries.withLock { $0[userID] = (preferences, Date()) }
    }

    /// Keeps a log this device has added to, for as long as it had left. Counted from now instead, an evening's
    /// listening would never read the log again, and each save would drop what other devices had added.
    func update(_ preferences: ListenPreferences, for userID: String) {
        entries.withLock { $0[userID] = (preferences, $0[userID]?.saved ?? Date()) }
    }
}
