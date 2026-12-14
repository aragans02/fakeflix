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

    /// Its cover from the Cover Art Archive, which may have none.
    public var coverURL: URL? { URL(string: "https://coverartarchive.org/release-group/\(id)/front-250") }
}

/// Searches MusicBrainz, the open music database Lidarr itself uses, so what's found is what Lidarr can fetch. Only the
/// search term is sent, with no account or anything about the user.
public enum MusicCatalogue {
    /// The kinds of record Lidarr's metadata profile takes beyond plain studio releases.
    private static let allowedSecondaryTypes: Set<String> = ["Soundtrack", "Mixtape/Street"]
    private static let userAgent = "Fakeflix/1.0 ( https://github.com/aragans02/fakeflix )"

    /// Albums, EPs and singles matching `term`, best matches first. Soundtracks and mixtapes are kept; compilations,
    /// live records and the like are left out, as Lidarr's profile leaves them out.
    public static func search(_ term: String) async throws -> [MusicRelease] {
        var components = URLComponents(string: "https://musicbrainz.org/ws/2/release-group")
        components?.queryItems = [
            URLQueryItem(name: "query", value: term), URLQueryItem(name: "fmt", value: "json"),
            URLQueryItem(name: "limit", value: "25"),
        ]
        guard let url = components?.url else { return [] }
        var request = URLRequest(url: url)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
            let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let groups = root["release-groups"] as? [[String: Any]]
        else { return [] }
        return groups.compactMap { group in
            guard let id = group["id"] as? String, let title = group["title"] as? String,
                Set(group["secondary-types"] as? [String] ?? []).isSubset(of: allowedSecondaryTypes)
            else { return nil }
            let type = group["primary-type"] as? String
            guard ["Album", "EP", "Single"].contains(type ?? "") else { return nil }
            let credits = group["artist-credit"] as? [[String: Any]] ?? []
            let artist = credits.map { ($0["name"] as? String ?? "") + ($0["joinphrase"] as? String ?? "") }.joined()
            let date = group["first-release-date"] as? String
            return MusicRelease(
                id: id, title: title, artist: artist, type: type,
                year: date.flatMap { $0.count >= 4 ? String($0.prefix(4)) : nil })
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
