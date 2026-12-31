import Foundation
import JellyfinAPI

// Seerr, through the Jellyfin Enhanced plugin. The plugin answers on the Jellyfin server itself and passes each call on
// to Seerr as the signed-in user's linked Seerr account, so the app reaches Seerr wherever it reaches Jellyfin, with
// no other address, key or sign-in, and each user can only do what Seerr lets them.

// MARK: - Models

/// A film, show or person Seerr found.
public struct SeerrResult: Decodable, Hashable, Sendable, Identifiable {
    public let id: Int
    public let mediaType: String
    public let title: String?
    public let name: String?
    public let releaseDate: String?
    public let firstAirDate: String?
    public let posterPath: String?
    public let overview: String?
    public let voteAverage: Double?
    public let mediaInfo: SeerrMediaInfo?
    /// For a person, the films and shows they're best known for.
    public let knownFor: [SeerrResult]?

    /// The film's title or the show's name.
    public var displayTitle: String { title ?? name ?? "" }
    /// The year it came out, if known.
    public var year: String? { (releaseDate ?? firstAirDate).flatMap { $0.count >= 4 ? String($0.prefix(4)) : nil } }
    /// Whether it's a film or a show, which are all Seerr can request.
    public var isRequestable: Bool { mediaType == "movie" || mediaType == "tv" }
    /// Its poster at TMDB, at a size fit for a card.
    public var posterURL: URL? { posterPath.flatMap { URL(string: "https://image.tmdb.org/t/p/w342\($0)") } }
    /// Where it stands in Seerr.
    public var status: SeerrStatus { SeerrStatus(media: mediaInfo?.status, requests: mediaInfo?.requests) }
}

/// What Seerr knows of a film or show: whether it's in the library, being fetched, or asked for.
public struct SeerrMediaInfo: Decodable, Hashable, Sendable {
    public let status: Int?
    public let jellyfinMediaId: String?
    public let downloadStatus: [SeerrDownload]?
    public let requests: [SeerrRequestSummary]?
}

/// A request inside a film's or show's details, as much as the status needs.
public struct SeerrRequestSummary: Decodable, Hashable, Sendable {
    public let status: Int?
}

/// One download Seerr sees for a film or show.
public struct SeerrDownload: Decodable, Hashable, Sendable {
    public let title: String?
    public let size: Double?
    public let sizeLeft: Double?
    public let status: String?
    public let estimatedCompletionTime: String?

    /// How much is downloaded, from 0 to 1.
    public var fraction: Double? {
        guard let size, size > 0, let sizeLeft else { return nil }
        return min(1, max(0, (size - sizeLeft) / size))
    }

    /// When it should finish.
    public var finishes: Date? {
        estimatedCompletionTime.flatMap {
            ISO8601DateFormatter.seerr.date(from: $0) ?? ISO8601DateFormatter().date(from: $0)
        }
    }
}

/// Where a film or show stands in Seerr, from its media status and requests.
public enum SeerrStatus: Hashable, Sendable {
    /// Nobody has asked for it.
    case notRequested
    /// Asked for, waiting for someone to approve it.
    case pendingApproval
    /// Approved, not yet found or downloading.
    case approved
    /// Being downloaded.
    case downloading
    /// Some of it is in the library (some seasons of a show).
    case partlyAvailable
    /// In the library.
    case available
    /// Turned down.
    case declined

    /// From Seerr's media status (1 unknown, 2 pending, 3 processing, 4 partly available, 5 available) and the
    /// statuses of its requests (1 pending approval, 2 approved, 3 declined).
    init(media: Int?, requests: [SeerrRequestSummary]?, downloading: Bool = false) {
        switch media {
        case 5: self = .available
        case 4: self = .partlyAvailable
        case 3: self = downloading ? .downloading : .approved
        case 2: self = .pendingApproval
        default:
            let statuses = (requests ?? []).compactMap(\.status)
            if statuses.contains(1) {
                self = .pendingApproval
            } else if statuses.contains(2) {
                self = .approved
            } else if statuses.contains(3) {
                self = .declined
            } else {
                self = .notRequested
            }
        }
    }
}

/// A page of Seerr's search results.
struct SeerrSearchPage: Decodable, Sendable {
    let results: [SeerrResult]?
}

/// Whether the signed-in user can use Seerr: their Jellyfin account linked to a Seerr user.
public struct SeerrUserStatus: Decodable, Hashable, Sendable {
    public let active: Bool?
    public let userFound: Bool?
    public let reason: String?

    /// Whether search and requests can go through for this user.
    public var isUsable: Bool { active != false && userFound == true }
}

/// One of the user's requests, with what it's for.
public struct SeerrRequest: Decodable, Hashable, Sendable, Identifiable {
    public let id: Int
    public let status: Int?
    public let type: String?
    public let createdAt: String?
    public let media: SeerrRequestMedia?

    /// When it was asked for.
    public var created: Date? { createdAt.flatMap { ISO8601DateFormatter.seerr.date(from: $0) } }
    /// Where it stands.
    public var progress: SeerrStatus {
        if status == 3 { return .declined }
        if status == 1 { return .pendingApproval }
        return SeerrStatus(
            media: media?.status, requests: [SeerrRequestSummary(status: status)],
            downloading: !(media?.downloadStatus ?? []).isEmpty)
    }
}

/// The film or show a request is for, as the request list gives it: IDs and status, no title.
public struct SeerrRequestMedia: Decodable, Hashable, Sendable {
    public let tmdbId: Int?
    public let mediaType: String?
    public let status: Int?
    public let jellyfinMediaId: String?
    public let downloadStatus: [SeerrDownload]?
}

struct SeerrRequestPage: Decodable, Sendable {
    let results: [SeerrRequest]?
}

/// A film's or show's details, for a request's title and poster.
public struct SeerrDetails: Decodable, Hashable, Sendable {
    public let id: Int
    public let title: String?
    public let name: String?
    public let posterPath: String?
    public let releaseDate: String?
    public let firstAirDate: String?

    public var displayTitle: String { title ?? name ?? "" }
    public var posterURL: URL? { posterPath.flatMap { URL(string: "https://image.tmdb.org/t/p/w342\($0)") } }
    public var year: String? { (releaseDate ?? firstAirDate).flatMap { $0.count >= 4 ? String($0.prefix(4)) : nil } }
}

private struct SeerrRequestBody: Encodable, Sendable {
    let mediaType: String
    let mediaId: Int
    let seasons: String?
}

extension ISO8601DateFormatter {
    /// Seerr's dates, which carry fractions of a second.
    fileprivate nonisolated(unsafe) static let seerr: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
}

// MARK: - Calls

extension LibraryRepository {
    /// Whether this server can search and request through Seerr for this user, or nil when it can't at all (the
    /// Jellyfin Enhanced plugin isn't installed, or has no Seerr set up).
    public func seerrUserStatus() async -> SeerrUserStatus? {
        try? await seerr("/user-status", as: SeerrUserStatus.self)
    }

    /// Films and shows Seerr finds for `term`, whether or not they're in the library. It knows titles in every
    /// language, and a person's name brings up what they're best known for.
    public func seerrSearch(_ term: String) async throws -> [SeerrResult] {
        let query: [(String, String?)] = [("query", term), ("page", "1")]
        let page = try await cached(URL(string: "/seerr/search"), query) {
            try await self.seerr("/search", query: query, as: SeerrSearchPage.self)
        }
        var seen: Set<String> = []
        return (page.results ?? []).flatMap { $0.isRequestable ? [$0] : $0.knownFor ?? [] }
            .filter { $0.isRequestable && seen.insert("\($0.mediaType)\($0.id)").inserted }
    }

    /// Asks Seerr for a film, or every season of a show.
    public func seerrRequest(_ result: SeerrResult) async throws {
        let body = SeerrRequestBody(
            mediaType: result.mediaType, mediaId: result.id, seasons: result.mediaType == "tv" ? "all" : nil)
        _ = try await seerr("/request", method: "POST", body: body, as: SeerrRequest.self)
        // The next search says it's been asked for.
        clearCache()
    }

    /// The user's requests, newest first.
    public func seerrRequests() async throws -> [SeerrRequest] {
        let page = try await seerr(
            "/request", query: [("take", "50"), ("skip", "0"), ("filter", "all"), ("sort", "added")],
            as: SeerrRequestPage.self)
        return page.results ?? []
    }

    /// A film's or show's title and poster.
    public func seerrDetails(tmdbID: Int, mediaType: String) async throws -> SeerrDetails {
        try await cached(URL(string: "/seerr/\(mediaType)/\(tmdbID)"), nil) {
            try await self.seerr("/\(mediaType == "tv" ? "tv" : "movie")/\(tmdbID)", as: SeerrDetails.self)
        }
    }

    /// Sends one call to the plugin's Seerr passage, as the signed-in user.
    private nonisolated func seerr<Value: Decodable & Sendable>(
        _ path: String, method: String = "GET", query: [(String, String?)]? = nil,
        body: (any Encodable & Sendable)? = nil,
        as type: Value.Type
    ) async throws -> Value {
        // Any of the SDK's requests, pointed at the plugin: the client adds the server address and the user's
        // authorisation as it does for its own.
        var request = Paths.getPublicSystemInfo.withResponse(Value.self)
        request.url = URL(string: "/JellyfinEnhanced/jellyseerr\(path)")
        request.method = .init(rawValue: method)
        request.query = query
        request.body = body
        request.headers = ["X-Jellyfin-User-Id": userID]
        return try await client.send(request).value
    }
}

/// How the server's Media Bar plugin is set up, for a Home that features what the server's own web app does.
public struct MediaBarSettings: Decodable, Sendable {
    /// Whether the plugin shows its bar.
    public var isEnabled: Bool
    /// The most titles it features.
    public var limit: Int
    /// How long each title shows.
    public var interval: Duration
    /// Whether it features titles already watched.
    public var includesWatched: Bool
    /// Whether a title's trailer plays in the bar.
    public var playsTrailers: Bool
    /// Whether a trailer plays to its end before the next title.
    public var waitsForTrailers: Bool

    /// What Fakeflix does on a server without the plugin.
    public static let standard = MediaBarSettings(
        isEnabled: true, limit: 12, interval: .seconds(8), includesWatched: false, playsTrailers: true,
        waitsForTrailers: true)

    private init(
        isEnabled: Bool, limit: Int, interval: Duration, includesWatched: Bool, playsTrailers: Bool,
        waitsForTrailers: Bool
    ) {
        self.isEnabled = isEnabled
        self.limit = limit
        self.interval = interval
        self.includesWatched = includesWatched
        self.playsTrailers = playsTrailers
        self.waitsForTrailers = waitsForTrailers
    }

    private enum CodingKeys: String, CodingKey {
        case isEnabled = "IsEnabled"
        case limit = "MaxItems"
        case interval = "ShuffleInterval"
        case includesWatched = "IncludeWatchedContent"
        case playsTrailers = "EnableVideoBackdrop"
        case waitsForTrailers = "WaitForTrailerToEnd"
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let standard = Self.standard
        isEnabled = (try? values.decode(Bool.self, forKey: .isEnabled)) ?? standard.isEnabled
        limit = min(max((try? values.decode(Int.self, forKey: .limit)) ?? standard.limit, 1), 30)
        let milliseconds = (try? values.decode(Int.self, forKey: .interval)) ?? 8000
        interval = .milliseconds(min(max(milliseconds, 4000), 60_000))
        includesWatched = (try? values.decode(Bool.self, forKey: .includesWatched)) ?? standard.includesWatched
        playsTrailers = (try? values.decode(Bool.self, forKey: .playsTrailers)) ?? standard.playsTrailers
        waitsForTrailers = (try? values.decode(Bool.self, forKey: .waitsForTrailers)) ?? standard.waitsForTrailers
    }
}

extension LibraryRepository {
    /// The Media Bar plugin's settings, or Fakeflix's own on a server without it.
    public func mediaBarSettings() async -> MediaBarSettings {
        var request = Paths.getPublicSystemInfo.withResponse(MediaBarSettings.self)
        request.url = URL(string: "/MediaBarEnhanced/Config")
        return (try? await client.send(request).value) ?? .standard
    }
}
