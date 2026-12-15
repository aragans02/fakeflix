import Foundation
import JellyfinAPI

/// An album, EP or single found on MusicBrainz, which may not be in the library yet.
public struct MusicRelease: Hashable, Sendable, Identifiable {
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
        let (data, response) = try await session.data(from: url)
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

    /// The releases asked for from search, by MusicBrainz ID, to show which are on their way.
    public func requestedReleaseIDs() async -> Set<String> {
        let saved = (try? await imports()) ?? []
        return Set(saved.filter { $0.source == .search }.flatMap { $0.tracks.compactMap(\.mbid) })
    }
}
