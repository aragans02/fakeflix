import Foundation
import JellyfinAPI

// MARK: - Model

/// Where an imported playlist came from.
public enum ImportSource: String, Codable, Hashable, Sendable {
    case spotify
    case appleMusic
    /// Asked for from search: an album, EP or single found on MusicBrainz.
    case search

    /// The service's name, as written on screen.
    public var name: String {
        switch self {
        case .spotify: "Spotify"
        case .appleMusic: "Apple Music"
        case .search: "Search"
        }
    }
}

/// A song in a playlist read from Spotify or Apple Music, and the library song it matched, if any.
public struct ImportedTrack: Codable, Hashable, Sendable {
    public var title: String
    public var artists: [String]
    public var album: String?
    public var durationMs: Int?
    /// The Jellyfin song it matched, once there is one: for a whole release, one of its songs.
    public var songID: String?
    /// "album" when this asks for a whole release rather than one song.
    public var kind: String?
    /// The release's MusicBrainz release-group ID, when known, which Lidarr looks up exactly.
    public var mbid: String?

    public init(
        title: String, artists: [String], album: String? = nil, durationMs: Int? = nil, songID: String? = nil,
        kind: String? = nil, mbid: String? = nil
    ) {
        self.title = title
        self.artists = artists
        self.album = album
        self.durationMs = durationMs
        self.songID = songID
        self.kind = kind
        self.mbid = mbid
    }

    /// Whether this asks for a whole release.
    public var isRelease: Bool { kind == "album" }

    /// "Title · Artist, Artist".
    public var artistLine: String { artists.joined(separator: ", ") }
}

/// A playlist read from a link, before or after it becomes a Jellyfin playlist.
public struct PlaylistImport: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var source: ImportSource
    public var url: String
    public var name: String
    /// The Jellyfin playlist it became, once made.
    public var playlistID: String?
    public var tracks: [ImportedTrack]
    public var created: Date

    public init(
        id: String = UUID().uuidString, source: ImportSource, url: String, name: String, playlistID: String? = nil,
        tracks: [ImportedTrack], created: Date = .now
    ) {
        self.id = id
        self.source = source
        self.url = url
        self.name = name
        self.playlistID = playlistID
        self.tracks = tracks
        self.created = created
    }

    /// How many of its songs are in the library.
    public var matchedCount: Int { tracks.filter { $0.songID != nil }.count }
    /// The library songs it holds, in the playlist's order, each once.
    public var matchedSongIDs: [String] {
        var seen = Set<String>()
        return tracks.compactMap(\.songID).filter { seen.insert($0).inserted }
    }
}

/// What the server-side helper has done about a missing song.
public enum RequestStatus: Hashable, Sendable {
    /// The helper hasn't seen it yet, or isn't running.
    case waiting
    /// Its album has been asked for in Lidarr.
    case requested(album: String)
    /// No release of it could be found.
    case notFound
    /// The user's Seerr account can't make requests.
    case denied

    init(_ stored: String?) {
        guard let stored else {
            self = .waiting
            return
        }
        if stored.hasPrefix("requested:") {
            self = .requested(album: String(stored.dropFirst("requested:".count)))
        } else if stored == "notfound" {
            self = .notFound
        } else if stored == "denied" {
            self = .denied
        } else {
            self = .waiting
        }
    }
}

/// Whether this server can fetch missing songs, as its request helper last said.
///
/// Requests go through a small helper the server's owner runs beside Lidarr. It reads imports from Jellyfin and
/// stamps each user's preferences every half hour, so the app knows it's there without reaching Lidarr itself.
public enum RequestService: Hashable, Sendable {
    /// The helper is running and this user may request.
    case available
    /// The helper is running, but this user's Seerr account can't request.
    case denied
    /// No helper has been heard from: missing songs are only listed.
    case unavailable
}

/// Problems reading a playlist link.
public enum PlaylistImportError: Error, Hashable, Sendable {
    /// Not a Spotify or Apple Music playlist or album link.
    case unsupportedLink
    /// The page didn't have a track list Fakeflix could read: private, deleted, or the page changed.
    case unreadable
}

// MARK: - Reading links

/// Reads the public pages Spotify and Apple Music show for a playlist or album link. Neither needs an account:
/// Spotify's embed page and Apple Music's web page both carry the track list in the page's data.
public enum PlaylistLinkReader {
    private static let userAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"

    /// The first Spotify or Apple Music link in some text, such as a shared message.
    public static func link(in text: String) -> URL? {
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        let range = NSRange(text.startIndex..., in: text)
        for match in detector?.matches(in: text, range: range) ?? [] {
            if let url = match.url, isSupported(url) { return url }
        }
        if text.hasPrefix("spotify:"), let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)) {
            return url
        }
        return nil
    }

    /// Whether a link is one Fakeflix can read.
    public static func isSupported(_ url: URL) -> Bool {
        guard let host = url.host()?.lowercased() else { return url.scheme == "spotify" }
        return host.hasSuffix("spotify.com") || host == "spotify.link" || host.hasSuffix("music.apple.com")
    }

    /// Reads a playlist or album's name and songs.
    public static func read(_ url: URL) async throws -> PlaylistImport {
        var url = url
        // Short links (spotify.link) redirect to the full one.
        if url.host()?.lowercased() == "spotify.link" {
            url = try await resolved(url)
        }
        if url.scheme == "spotify" || url.host()?.lowercased().hasSuffix("spotify.com") == true {
            return try await readSpotify(url)
        }
        if url.host()?.lowercased().hasSuffix("music.apple.com") == true {
            return try await readAppleMusic(url)
        }
        throw PlaylistImportError.unsupportedLink
    }

    // MARK: Spotify

    private static func readSpotify(_ url: URL) async throws -> PlaylistImport {
        // open.spotify.com/(intl-xx/)playlist/ID or spotify:playlist:ID
        let parts: [String] =
            url.scheme == "spotify"
            ? url.absoluteString.split(separator: ":").map(String.init)
            : url.pathComponents.filter { $0 != "/" && !$0.hasPrefix("intl-") }
        guard let kindIndex = parts.firstIndex(where: { $0 == "playlist" || $0 == "album" }),
            parts.indices.contains(kindIndex + 1)
        else { throw PlaylistImportError.unsupportedLink }
        let kind = parts[kindIndex]
        let id = parts[kindIndex + 1]
        guard let embed = URL(string: "https://open.spotify.com/embed/\(kind)/\(id)") else {
            throw PlaylistImportError.unsupportedLink
        }
        let html = try await page(embed)
        guard let json = script(in: html, id: "__NEXT_DATA__"),
            let root = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
            let entity = dig(root, "props", "pageProps", "state", "data", "entity") as? [String: Any],
            let list = entity["trackList"] as? [[String: Any]]
        else { throw PlaylistImportError.unreadable }
        let albumName = kind == "album" ? entity["name"] as? String : nil
        let tracks: [ImportedTrack] = list.compactMap { item in
            guard let title = item["title"] as? String else { return nil }
            let artists = ((item["subtitle"] as? String) ?? "")
                .replacingOccurrences(of: "\u{00a0}", with: " ")
                .split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            return ImportedTrack(title: title, artists: artists, album: albumName, durationMs: item["duration"] as? Int)
        }
        guard !tracks.isEmpty else { throw PlaylistImportError.unreadable }
        return PlaylistImport(
            source: .spotify, url: "https://open.spotify.com/\(kind)/\(id)",
            name: (entity["name"] as? String) ?? (entity["title"] as? String) ?? "Spotify", tracks: tracks)
    }

    // MARK: Apple Music

    private static func readAppleMusic(_ url: URL) async throws -> PlaylistImport {
        let html = try await page(url)
        guard let json = script(in: html, id: "serialized-server-data"),
            let root = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
            let pages = root["data"] as? [[String: Any]],
            let sections = dig(pages.first ?? [:], "data", "sections") as? [[String: Any]]
        else { throw PlaylistImportError.unreadable }
        var name: String?
        var tracks: [ImportedTrack] = []
        for section in sections {
            let items = section["items"] as? [[String: Any]] ?? []
            switch section["itemKind"] as? String {
            case "containerDetailHeaderLockup":
                name = name ?? items.first?["title"] as? String
            case "trackLockup":
                for item in items {
                    guard let title = item["title"] as? String else { continue }
                    let artist = (item["artistName"] as? String) ?? ""
                    let album = ((item["tertiaryLinks"] as? [[String: Any]])?.first?["title"] as? String)
                        .map { $0.replacingOccurrences(of: " - Single", with: "").replacingOccurrences(of: " - EP", with: "") }
                    tracks.append(
                        ImportedTrack(
                            title: title, artists: splitAppleArtists(artist), album: album,
                            durationMs: item["duration"] as? Int))
                }
            default:
                continue
            }
        }
        guard !tracks.isEmpty else { throw PlaylistImportError.unreadable }
        return PlaylistImport(
            source: .appleMusic, url: url.absoluteString, name: name ?? "Apple Music", tracks: tracks)
    }

    /// "Justice, Tame Impala & SZA" as its three artists.
    private static func splitAppleArtists(_ line: String) -> [String] {
        line.replacingOccurrences(of: " & ", with: ", ")
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    // MARK: Helpers

    private static func page(_ url: URL) async throws -> String {
        var request = URLRequest(url: url)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("en-GB,en;q=0.9", forHTTPHeaderField: "Accept-Language")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200, let html = String(data: data, encoding: .utf8) else {
            throw PlaylistImportError.unreadable
        }
        return html
    }

    private static func resolved(_ url: URL) async throws -> URL {
        var request = URLRequest(url: url)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let (_, response) = try await URLSession.shared.data(for: request)
        return response.url ?? url
    }

    /// The text of the `<script>` with the given ID.
    private static func script(in html: String, id: String) -> String? {
        guard let marker = html.range(of: "id=\"\(id)\""),
            let open = html.range(of: ">", range: marker.upperBound..<html.endIndex),
            let close = html.range(of: "</script>", range: open.upperBound..<html.endIndex)
        else { return nil }
        return String(html[open.upperBound..<close.lowerBound])
    }

    private static func dig(_ object: Any, _ keys: String...) -> Any? {
        var current: Any? = object
        for key in keys { current = (current as? [String: Any])?[key] }
        return current
    }
}

// MARK: - Matching

/// Finds imported songs in the library by title and artist, ignoring case, accents, punctuation, "feat." credits
/// and bracketed or dashed extras such as "(Remastered 2011)" or "- Radio Edit".
public enum PlaylistMatcher {
    /// A title or name reduced to plain lower-case words.
    public static func normalised(_ text: String, droppingExtras: Bool = true) -> String {
        var value = text.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil)
        value = value.replacingOccurrences(of: "’", with: "'")
        if droppingExtras {
            value = value.replacingOccurrences(of: #"\s*[\(\[][^\)\]]*[\)\]]"#, with: "", options: .regularExpression)
            if let dash = value.range(of: " - ") { value = String(value[..<dash.lowerBound]) }
            value = value.replacingOccurrences(
                of: #"\s+(feat\.?|ft\.?|featuring)\s+.*$"#, with: "", options: .regularExpression)
        }
        value = value.replacingOccurrences(of: "&", with: " and ")
        value = value.replacingOccurrences(of: "'", with: "")
        value = value.replacingOccurrences(of: #"[^\p{L}\p{N}]+"#, with: " ", options: .regularExpression)
        return value.split(separator: " ").joined(separator: " ")
    }

    /// The tracks with `songID` set wherever the library has the song.
    public static func match(_ tracks: [ImportedTrack], in library: [BaseItemDto]) -> [ImportedTrack] {
        var byTitle: [String: [BaseItemDto]] = [:]
        for song in library {
            guard let name = song.name else { continue }
            byTitle[normalised(name), default: []].append(song)
        }
        var byAlbum: [String: [BaseItemDto]] = [:]
        for song in library {
            guard let album = song.album else { continue }
            byAlbum[normalised(album), default: []].append(song)
        }
        return tracks.map { track in
            var track = track
            guard track.songID == nil else { return track }
            if track.isRelease {
                // A release is here once any of its songs is, by the same artist.
                track.songID = best(for: ImportedTrack(title: track.title, artists: track.artists), among: byAlbum[normalised(track.title)] ?? [])?.id
            } else {
                track.songID = best(for: track, among: byTitle[normalised(track.title)] ?? [])?.id
            }
            return track
        }
    }

    private static func best(for track: ImportedTrack, among candidates: [BaseItemDto]) -> BaseItemDto? {
        let wanted = track.artists.map { normalised($0, droppingExtras: false) }.filter { !$0.isEmpty }
        let fits = candidates.filter { song in
            let names = ((song.artists ?? []) + [song.albumArtist].compactMap { $0 } + (song.artistItems ?? []).compactMap(\.name))
                .map { normalised($0, droppingExtras: false) }
            return wanted.isEmpty || wanted.contains { want in names.contains { artistsMatch(want, $0) } }
        }
        // The closest in length, when there are several (a live take and the studio one, say).
        return fits.min { distance(track, $0) < distance(track, $1) }
    }

    private static func artistsMatch(_ a: String, _ b: String) -> Bool {
        guard !a.isEmpty, !b.isEmpty else { return false }
        if a == b { return true }
        let (short, long) = a.count < b.count ? (a, b) : (b, a)
        return short.count >= 3 && (" " + long + " ").contains(" " + short + " ")
    }

    private static func distance(_ track: ImportedTrack, _ song: BaseItemDto) -> Int {
        guard let wanted = track.durationMs, let ticks = song.runTimeTicks else { return 0 }
        return abs(Int(ticks / 10_000) - wanted)
    }
}

// MARK: - Library

extension LibraryRepository {
    private static let importsPreferences = "fakeflix-imports"
    private static let requestsPreferences = "fakeflix-requests"
    private static let importPrefix = "i."

    /// Every song in every music library, without audiobooks, for matching.
    public func allMusicSongs() async throws -> [BaseItemDto] {
        var songs: [BaseItemDto] = []
        for view in try await audioViews(.music) {
            songs += try await mixSongs(in: view.id)
        }
        return songs
    }

    /// Reads a link and matches its songs against the library, without saving anything.
    public func previewImport(_ url: URL) async throws -> PlaylistImport {
        var found = try await PlaylistLinkReader.read(url)
        found.tracks = PlaylistMatcher.match(found.tracks, in: try await allMusicSongs())
        return found
    }

    /// Makes the Jellyfin playlist for an import, from the songs already in the library, and saves the import so the
    /// rest are requested and added as they arrive.
    @discardableResult
    public func createImport(_ found: PlaylistImport, named name: String) async throws -> PlaylistImport {
        var saved = found
        saved.name = name
        saved.playlistID = try await createPlaylist(named: name, songIDs: found.matchedSongIDs)
        try await saveImport(saved)
        return saved
    }

    /// The user's imports, newest first.
    public func imports() async throws -> [PlaylistImport] {
        let custom = try await fakeflixPreferences(Self.importsPreferences).customPrefs ?? [:]
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return custom.compactMap { key, value -> PlaylistImport? in
            guard key.hasPrefix(Self.importPrefix), let value else { return nil }
            return try? decoder.decode(PlaylistImport.self, from: Data(value.utf8))
        }
        .sorted { $0.created > $1.created }
    }

    /// What the server-side helper has done about each missing song of an import, by the song's place in the list.
    public func requestStatuses(of importID: String) async throws -> [Int: RequestStatus] {
        let custom = try await fakeflixPreferences(Self.requestsPreferences).customPrefs ?? [:]
        let prefix = "r.\(importID)."
        var statuses: [Int: RequestStatus] = [:]
        for (key, value) in custom where key.hasPrefix(prefix) {
            if let index = Int(key.dropFirst(prefix.count)) { statuses[index] = RequestStatus(value) }
        }
        return statuses
    }

    /// Whether missing songs can be requested on this server, from the helper's last stamp.
    public func requestService() async -> RequestService {
        guard let stamp = try? await fakeflixPreferences(Self.requestsPreferences).customPrefs?["helper"] ?? nil
        else { return .unavailable }
        let parts = stamp.split(separator: " ")
        guard parts.count == 2, let seconds = Double(parts[1]),
            Date().timeIntervalSince1970 - seconds < 2 * 3600
        else { return .unavailable }
        return parts[0] == "denied" ? .denied : .available
    }

    /// Saves an import, replacing the one with the same ID.
    public func saveImport(_ saved: PlaylistImport) async throws {
        var preferences = try await fakeflixPreferences(Self.importsPreferences)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let json = String(decoding: try encoder.encode(saved), as: UTF8.self)
        var custom = preferences.customPrefs ?? [:]
        custom[Self.importPrefix + saved.id] = .some(json)
        preferences.customPrefs = custom
        try await saveFakeflixPreferences(Self.importsPreferences, preferences)
    }

    /// Forgets an import. Its playlist stays.
    public func deleteImport(_ importID: String) async throws {
        var preferences = try await fakeflixPreferences(Self.importsPreferences)
        preferences.customPrefs?.removeValue(forKey: Self.importPrefix + importID)
        try await saveFakeflixPreferences(Self.importsPreferences, preferences)
    }

    /// Reads an import's link again, for when the playlist there has changed, and brings the Jellyfin playlist into
    /// line with it.
    @discardableResult
    public func rereadImport(_ saved: PlaylistImport) async throws -> PlaylistImport {
        guard let url = URL(string: saved.url) else { throw PlaylistImportError.unsupportedLink }
        var updated = saved
        updated.tracks = try await PlaylistLinkReader.read(url).tracks
        return try await syncImport(updated, library: try await allMusicSongs(), force: true)
    }

    /// Matches the missing songs of every import again and adds any that have arrived to their playlists.
    public func syncImports() async throws {
        let saved = try await imports().filter { $0.matchedCount < $0.tracks.count }
        guard !saved.isEmpty else { return }
        let library = try await allMusicSongs()
        for one in saved { try await syncImport(one, library: library, force: false) }
    }

    /// Matches an import's songs again and, if that changes what the playlist should hold, rewrites the playlist in
    /// the import's order and saves the import.
    @discardableResult
    private func syncImport(_ saved: PlaylistImport, library: [BaseItemDto], force: Bool) async throws
        -> PlaylistImport
    {
        var updated = saved
        updated.tracks = PlaylistMatcher.match(saved.tracks, in: library)
        guard force || updated.matchedCount != saved.matchedCount else { return saved }
        // A request from search has no playlist: it's done once its songs are here.
        guard let playlistID = updated.playlistID else {
            try await saveImport(updated)
            return updated
        }
        let current = try await Self.readingFresh { try await playlistSongs(playlistID) }
        if current.compactMap(\.id) != updated.matchedSongIDs {
            let entries = current.compactMap(\.playlistItemID)
            if !entries.isEmpty { try await removeFromPlaylist(playlistID, entryIDs: entries) }
            if !updated.matchedSongIDs.isEmpty { try await addToPlaylist(playlistID, songIDs: updated.matchedSongIDs) }
        }
        try await saveImport(updated)
        return updated
    }
}
