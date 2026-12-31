import Foundation
import JellyfinAPI

/// An album, EP or single that Lidarr knows of, from MusicBrainz, which may not be in the library yet.
public struct MusicRelease: Hashable, Sendable, Identifiable, Codable {
    /// The MusicBrainz release-group ID, which Lidarr looks releases up by.
    public let id: String
    public let title: String
    public let artist: String
    /// "Album", "EP" or "Single".
    public let type: String?
    public let year: String?
    /// Its cover, where the search gave one.
    public var cover: URL? = nil

    /// Its cover: the one the search gave, or the Cover Art Archive's, which may have none.
    public var coverURL: URL? { cover ?? URL(string: "https://coverartarchive.org/release-group/\(id)/front-250") }
}

/// An artist Lidarr knows of, from MusicBrainz, who may not be in the library yet.
public struct MusicArtist: Hashable, Sendable, Identifiable, Codable {
    /// The MusicBrainz artist ID.
    public let id: String
    public let name: String
    /// What sets them apart from others of the same name, such as "Indian composer and playback singer".
    public let disambiguation: String?
    public let imageURL: URL?
}

/// A song found in Apple's music catalogue, which may not be in the library yet.
public struct MusicTrack: Hashable, Sendable, Identifiable, Codable {
    /// Apple's ID for the song.
    public let id: String
    public let title: String
    public let artist: String
    public let album: String?
    public let year: String?
    public let durationMs: Int?
    public let coverURL: URL?
    /// Its page on Apple Music, kept with the request.
    public let link: String
}

/// Searches the music Lidarr knows of, from MusicBrainz, so what's found is what Lidarr can fetch. Only the search term
/// is sent, with no account or anything about the user.
public enum MusicCatalogue {
    /// The kinds of record Lidarr's metadata profile takes beyond plain studio releases.
    private static let allowedSecondaryTypes: Set<String> = ["Soundtrack", "Mixtape/Street"]
    private static let userAgent = "Fakeflix/1.0 ( https://github.com/aragans02/fakeflix )"

    /// Albums, EPs and singles matching `term`, best matches first. Soundtracks and mixtapes are kept; compilations,
    /// live records and the like are left out, as Lidarr's profile leaves them out.
    public static func search(_ term: String) async throws -> [MusicRelease] {
        let key = term.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !key.isEmpty else { return [] }
        if let saved = await gate.saved(key) { return saved }
        // Lidarr's own metadata service: MusicBrainz's releases, as Lidarr sees them, so whatever it finds Lidarr can
        // add. MusicBrainz itself turns the phone's requests away.
        var components = URLComponents(string: "https://api.lidarr.audio/api/v0.4/search")
        components?.queryItems = [
            URLQueryItem(name: "type", value: "album"), URLQueryItem(name: "query", value: term),
        ]
        guard let url = components?.url else { return [] }
        try await gate.wait()
        let (data, response) = try await OutsideSearch.data(from: url, using: session)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
            let groups = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]]
        else { return [] }
        let releases: [MusicRelease] = groups.compactMap { group in
            guard let id = group["id"] as? String, let title = group["title"] as? String,
                Set(group["secondarytypes"] as? [String] ?? []).isSubset(of: allowedSecondaryTypes)
            else { return nil }
            let type = group["type"] as? String
            guard ["Album", "EP", "Single"].contains(type ?? "") else { return nil }
            let artists = (group["artists"] as? [[String: Any]] ?? []).compactMap { $0["artistname"] as? String }
            let date = group["releasedate"] as? String
            let year = date.flatMap { $0.count >= 4 ? String($0.prefix(4)) : nil }.flatMap { $0 == "0001" ? nil : $0 }
            // The Cover Art Archive's own copy, at the small size it keeps of every cover.
            let cover = ((group["images"] as? [[String: Any]] ?? [])
                .first { ($0["CoverType"] as? String) == "Cover" }?["remoteUrl"] as? String)?
                .replacingOccurrences(of: "-1200.jpg", with: "-250.jpg")
            return MusicRelease(
                id: id, title: title, artist: artists.prefix(2).joined(separator: ", "), type: type, year: year,
                cover: cover.flatMap(URL.init(string:)))
        }
        await gate.save(releases, for: key)
        return releases
    }

    /// Songs matching `term` from Apple's and Deezer's public catalogues together, which between them hold most of
    /// what's been released in any language. MusicBrainz, which has songs too, turns the phone away. Deezer allows for
    /// typos. Only the search term is sent.
    public static func searchSongs(_ term: String) async throws -> [MusicTrack] {
        let key = "song:" + term.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard key.count > 5 else { return [] }
        if let saved = await songAnswers.saved(key) { return saved }
        async let apple = try? appleSongs(term)
        async let deezer = try? deezerSongs(term)
        let answers = [await apple, await deezer]
        try Task.checkCancellation()
        var seen = Set<String>()
        let tracks = answers.flatMap { $0 ?? [] }.filter { track in
            seen.insert(PlaylistMatcher.normalised(track.title) + "|" + SearchText.folded(track.artist)).inserted
        }
        // Only a whole answer is kept, so one that failed is asked for again.
        if answers.allSatisfy({ $0 != nil }) { await songAnswers.save(tracks, for: key) }
        return tracks
    }

    /// Songs from Deezer's public catalogue, which needs no account.
    private static func deezerSongs(_ term: String) async throws -> [MusicTrack] {
        var components = URLComponents(string: "https://api.deezer.com/search")
        components?.queryItems = [URLQueryItem(name: "q", value: term), URLQueryItem(name: "limit", value: "25")]
        guard let url = components?.url else { return [] }
        let (data, response) = try await OutsideSearch.data(from: url, using: session)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return deezerTracks(from: data)
    }

    /// The songs in Deezer's answer.
    static func deezerTracks(from data: Data) -> [MusicTrack] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let results = root["data"] as? [[String: Any]]
        else { return [] }
        return results.compactMap { result in
            guard let id = result["id"] as? Int, let title = result["title"] as? String,
                let artist = (result["artist"] as? [String: Any])?["name"] as? String
            else { return nil }
            let album = result["album"] as? [String: Any]
            return MusicTrack(
                id: "deezer-\(id)", title: title, artist: artist, album: album?["title"] as? String, year: nil,
                durationMs: (result["duration"] as? Int).map { $0 * 1000 },
                coverURL: (album?["cover_medium"] as? String).flatMap(URL.init(string:)),
                link: "https://www.deezer.com/track/\(id)")
        }
    }

    /// Songs from Apple's public catalogue.
    private static func appleSongs(_ term: String) async throws -> [MusicTrack] {
        var components = URLComponents(string: "https://itunes.apple.com/search")
        components?.queryItems = [
            URLQueryItem(name: "term", value: term), URLQueryItem(name: "entity", value: "song"),
            URLQueryItem(name: "limit", value: "25"),
            URLQueryItem(name: "country", value: Locale.current.region?.identifier ?? "GB"),
        ]
        guard let url = components?.url else { return [] }
        let (data, response) = try await OutsideSearch.data(from: url, using: session)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
            let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let results = root["results"] as? [[String: Any]]
        else { throw URLError(.badServerResponse) }
        var seen = Set<String>()
        return results.compactMap { result in
            guard let id = result["trackId"] as? Int, let title = result["trackName"] as? String,
                let artist = result["artistName"] as? String
            else { return nil }
            // The same song on a single and an album shows once.
            guard seen.insert((title + "|" + artist).lowercased()).inserted else { return nil }
            let date = result["releaseDate"] as? String
            let art = (result["artworkUrl100"] as? String)?.replacingOccurrences(of: "100x100", with: "300x300")
            return MusicTrack(
                id: String(id), title: title, artist: artist, album: result["collectionName"] as? String,
                year: date.flatMap { $0.count >= 4 ? String($0.prefix(4)) : nil },
                durationMs: result["trackTimeMillis"] as? Int, coverURL: art.flatMap(URL.init(string:)),
                link: result["trackViewUrl"] as? String ?? "https://music.apple.com/song/\(id)")
        }
    }

    /// Everything the catalogues have for a search.
    public struct Findings: Sendable {
        public var songs: [MusicTrack] = []
        public var releases: [MusicRelease] = []
        public var artists: [MusicArtist] = []
        /// The search with its misspelt words put right, when the catalogues say it needs that.
        public var correction: String?

        /// Creates findings with nothing in them.
        public init() {}
    }

    /// Songs and releases for `term`, and artists if wanted. Lidarr's service needs names spelt right, so when the
    /// songs show that `term` isn't, it's asked again with the words put right.
    public static func searchEverything(_ term: String, artists wantsArtists: Bool) async -> Findings {
        // Checked here too, so answers kept from before it was turned off don't show.
        guard OutsideSearch.isOn else { return Findings() }
        async let foundSongs = try? searchSongs(term)
        async let foundReleases = try? search(term)
        async let foundArtists = wantsArtists ? artistsOrNone(term) : []
        var findings = Findings()
        findings.songs = await foundSongs ?? []
        findings.correction = SearchSuggestions.correction(
            of: term, among: findings.songs.map { SearchSuggestions.Candidate(title: $0.title, maker: $0.artist) })
        findings.releases = await foundReleases ?? []
        findings.artists = await foundArtists
        guard let correction = findings.correction, !Task.isCancelled else { return findings }
        async let moreReleases = try? search(correction)
        async let moreArtists = wantsArtists ? artistsOrNone(correction) : []
        let releases = await moreReleases ?? []
        findings.releases = releases + findings.releases.filter { old in !releases.contains { $0.id == old.id } }
        let artists = await moreArtists
        findings.artists = artists + findings.artists.filter { old in !artists.contains { $0.id == old.id } }
        return findings
    }

    private static func artistsOrNone(_ term: String) async -> [MusicArtist] {
        (try? await searchArtists(term)) ?? []
    }

    private static let songAnswers = Answers<MusicTrack>()
    private static let artistAnswers = Answers<MusicArtist>()
    private static let releaseAnswers = Answers<MusicRelease>()

    /// Artists matching `term`, from the music Lidarr knows of. Only the search term is sent.
    public static func searchArtists(_ term: String) async throws -> [MusicArtist] {
        let key = "artist:" + term.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard key.count > 7 else { return [] }
        if let saved = await artistAnswers.saved(key) { return saved }
        var components = URLComponents(string: "https://api.lidarr.audio/api/v0.4/search")
        components?.queryItems = [URLQueryItem(name: "type", value: "artist"), URLQueryItem(name: "query", value: term)]
        guard let url = components?.url else { return [] }
        let (data, response) = try await OutsideSearch.data(from: url, using: session)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
            let found = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]]
        else { return [] }
        let artists = found.compactMap(artist(from:))
        await artistAnswers.save(artists, for: key)
        return artists
    }

    /// An artist's albums, EPs and singles that Lidarr can fetch, newest first.
    public static func releases(of artist: MusicArtist) async throws -> [MusicRelease] {
        let key = "releases:" + artist.id
        if let saved = await releaseAnswers.saved(key) { return saved }
        guard let url = URL(string: "https://api.lidarr.audio/api/v0.4/artist/\(artist.id)") else { return [] }
        let (data, response) = try await OutsideSearch.data(from: url, using: session)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
            let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let albums = root["Albums"] as? [[String: Any]]
        else { return [] }
        let releases: [MusicRelease] = albums.compactMap { album in
            guard let id = album["Id"] as? String, let title = album["Title"] as? String,
                let type = album["Type"] as? String, ["Album", "EP", "Single"].contains(type),
                Set(album["SecondaryTypes"] as? [String] ?? []).isSubset(of: allowedSecondaryTypes)
            else { return nil }
            let date = album["ReleaseDate"] as? String
            let year = date.flatMap { $0.count >= 4 ? String($0.prefix(4)) : nil }.flatMap { $0 == "0001" ? nil : $0 }
            return MusicRelease(id: id, title: title, artist: artist.name, type: type, year: year)
        }
        .sorted { ($0.year ?? "") > ($1.year ?? "") }
        await releaseAnswers.save(releases, for: key)
        return releases
    }

    private static func artist(from found: [String: Any]) -> MusicArtist? {
        guard let id = found["id"] as? String, let name = found["artistname"] as? String else { return nil }
        let images = found["images"] as? [[String: Any]] ?? []
        let image = (images.first { ($0["CoverType"] as? String) == "Poster" } ?? images.first)?["Url"] as? String
        let disambiguation = (found["disambiguation"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        return MusicArtist(id: id, name: name, disambiguation: disambiguation, imageURL: image.flatMap(URL.init(string:)))
    }

    /// Recent answers, so going back to a search doesn't ask again.
    private actor Answers<Value: Sendable> {
        private var answers: [String: [Value]] = [:]
        func saved(_ key: String) -> [Value]? { answers[key] }
        func save(_ values: [Value], for key: String) {
            if answers.count > 50 { answers.removeAll() }
            answers[key] = values
        }
    }

    private static let gate = Gate()

    /// A session of its own that always names the app: MusicBrainz turns away requests that don't say who's asking.
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpAdditionalHeaders = ["User-Agent": userAgent, "Accept": "application/json"]
        configuration.timeoutIntervalForRequest = 20
        return URLSession(configuration: configuration)
    }()

    /// Keeps requests at least a second apart, and remembers recent answers.
    private actor Gate {
        private var next = ContinuousClock.now
        private var answers: [String: [MusicRelease]] = [:]

        func wait() async throws {
            let now = ContinuousClock.now
            let start = max(now, next)
            next = start + .milliseconds(1100)
            if start > now { try await Task.sleep(until: start, clock: .continuous) }
        }

        func saved(_ key: String) -> [MusicRelease]? { answers[key] }

        func save(_ releases: [MusicRelease], for key: String) {
            if answers.count > 50 { answers.removeAll() }
            answers[key] = releases
        }
    }
}

extension LibraryRepository {
    /// Asks for a release found on MusicBrainz. It goes in with the user's imports, which the server's request
    /// helper picks up and asks Lidarr for, and shows in Your Requests until its songs arrive.
    public func requestRelease(_ release: MusicRelease) async throws {
        let track = ImportedTrack(
            title: release.title, artists: [release.artist], album: release.title, kind: "album", mbid: release.id)
        let request = PlaylistImport(
            source: .search, url: "https://musicbrainz.org/release-group/\(release.id)",
            name: "\(release.title) · \(release.artist)", tracks: PlaylistMatcher.match([track], in: try await allMusicSongs()))
        try await saveImport(request)
    }

    /// Asks for one song. The server's request helper asks Lidarr for its single first, and for the whole release it's
    /// on when there's no single, as for an imported playlist's songs.
    public func requestSong(_ song: MusicTrack) async throws {
        let track = ImportedTrack(title: song.title, artists: [song.artist], album: song.album, durationMs: song.durationMs)
        let request = PlaylistImport(
            source: .search, url: song.link, name: "\(song.title) · \(song.artist)",
            tracks: PlaylistMatcher.match([track], in: try await allMusicSongs()))
        try await saveImport(request)
    }

    /// The songs asked for from search, by their Apple Music link.
    public func requestedSongLinks() async -> Set<String> {
        let saved = (try? await imports()) ?? []
        return Set(saved.filter { $0.source == .search && !$0.tracks.contains(where: \.isRelease) }.map(\.url))
    }

    /// The releases asked for from search, by MusicBrainz ID, to show which are on their way.
    public func requestedReleaseIDs() async -> Set<String> {
        let saved = (try? await imports()) ?? []
        return Set(saved.filter { $0.source == .search }.flatMap { $0.tracks.compactMap(\.mbid) })
    }
}
