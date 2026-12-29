import AppIntents
import Foundation
import JellyfinAPI
import SerafinCore
import SerafinPlayback

/// A film or show that Seerr knows, whether or not it's in the library, as Siri and Shortcuts see it.
public struct RequestableEntity: AppEntity {
    public static let typeDisplayRepresentation = TypeDisplayRepresentation(
        name: LocalizedStringResource(
            "Movie or Show to Request", comment: "What Siri and Shortcuts call a title that can be requested."))

    public static let defaultQuery = RequestableEntityQuery()

    /// "movie-45745" or "tv-1399": the kind and the TMDB ID.
    public let id: String
    let tmdbID: Int
    /// "movie" or "tv", as Seerr says it.
    let mediaType: String
    let name: String
    let year: String?
    /// Where it stands, as when it was searched for.
    let status: SeerrStatus

    /// An entity for a search result.
    init(_ result: SeerrResult) {
        self.init(
            tmdbID: result.id, mediaType: result.mediaType, name: result.displayTitle, year: result.year,
            status: result.status)
    }

    init(tmdbID: Int, mediaType: String, name: String, year: String?, status: SeerrStatus = .notRequested) {
        id = "\(mediaType)-\(tmdbID)"
        self.tmdbID = tmdbID
        self.mediaType = mediaType
        self.name = name
        self.year = year
        self.status = status
    }

    /// The kind and TMDB ID in an entity's ID, or nil for anything else.
    static func parts(of id: String) -> (mediaType: String, tmdbID: Int)? {
        let parts = id.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 2, ["movie", "tv"].contains(String(parts[0])), let number = Int(parts[1]), number > 0
        else { return nil }
        return (String(parts[0]), number)
    }

    /// "Sintel (2010)".
    var nameAndYear: String {
        year.map { "\(name) (\($0))" } ?? name
    }

    public var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: LocalizedStringResource(
                "\(nameAndYear)", comment: "Text from the library or the app, shown as it is."),
            image: DisplayRepresentation.Image(systemName: mediaType == "tv" ? "tv" : "film")
        )
    }
}

/// Finds films and shows to request, through Seerr. While the app lock is on it refuses to search.
public struct RequestableEntityQuery: EntityStringQuery {
    /// The most matches a spoken or typed title offers.
    private static let matchLimit = 10

    @Dependency private var session: AppSession
    @Dependency private var lock: AppLock

    /// Creates the query.
    public init() {}

    @MainActor public func entities(for identifiers: [RequestableEntity.ID]) async throws -> [RequestableEntity] {
        let library = try await library()
        var found: [RequestableEntity] = []
        for id in identifiers {
            guard let (mediaType, tmdbID) = RequestableEntity.parts(of: id),
                let details = try? await library.seerrDetails(tmdbID: tmdbID, mediaType: mediaType)
            else { continue }
            found.append(
                RequestableEntity(
                    tmdbID: tmdbID, mediaType: mediaType, name: details.displayTitle, year: details.year))
        }
        return found
    }

    @MainActor public func entities(matching string: String) async throws -> [RequestableEntity] {
        let library = try await library()
        do {
            return try await library.seerrSearch(string).prefix(Self.matchLimit).map(RequestableEntity.init)
        } catch {
            throw IntentError(error)
        }
    }

    public func suggestedEntities() async throws -> [RequestableEntity] { [] }

    @MainActor private func library() async throws -> LibraryRepository {
        guard !lock.isEnabled else { throw IntentError.locked }
        await session.load()
        guard let library = session.library else { throw IntentError.signedOut }
        guard await library.seerrUserStatus()?.isUsable == true else {
            throw IntentError.failed(
                String(
                    localized: "Your server isn't set up for requests, or your account can't make them.",
                    bundle: .module, comment: "What Siri says when Seerr isn't there or doesn't know the user."))
        }
        return library
    }
}

#if os(iOS)

    /// Asks Seerr for a film or show the library doesn't have.
    public struct RequestTitleIntent: AppIntent {
        public static let title = LocalizedStringResource(
            "Request Movie or Show", comment: "Title of a shortcut.")
        public static let description = IntentDescription(
            LocalizedStringResource(
                "Asks for a movie or show that isn't in your library yet, through Seerr, if your server has it set up. It asks you first.",
                comment: "Description of the Request Movie or Show shortcut."),
            categoryName: LocalizedStringResource(
                "Requests", comment: "Group of actions in the Shortcuts app."))
        /// It changes things, or shows them, that a locked iPhone shouldn't.
        public static let authenticationPolicy = IntentAuthenticationPolicy.requiresAuthentication

        /// The movie or show to ask for.
        @Parameter(
            title: LocalizedStringResource(
                "Title", comment: "Name of a shortcut's option."),
            description: LocalizedStringResource(
                "The movie or show to ask for.", comment: "Explains a shortcut's option."),
            requestValueDialog: IntentDialog(
                LocalizedStringResource(
                    "What do you want to request?", comment: "Siri's question when Request has no title.")))
        public var title: RequestableEntity

        public static var parameterSummary: some ParameterSummary {
            Summary("Request \(\.$title)")
        }

        @Dependency private var session: AppSession

        /// Creates the intent.
        public init() {}

        @MainActor public func perform() async throws -> some IntentResult & ProvidesDialog {
            let desk = try await IntentDesk.open(session)
            switch title.status {
            case .available:
                throw IntentError.failed(
                    String(
                        localized: "\(title.name) is already in your library.", bundle: .module,
                        comment: "What Siri says when a requested movie or show is there already."))
            case .pendingApproval, .approved, .downloading:
                throw IntentError.failed(
                    String(
                        localized: "\(title.name) has already been requested.", bundle: .module,
                        comment: "What Siri says when a movie or show was requested before."))
            case .notRequested, .partlyAvailable, .declined:
                break
            }
            try await requestConfirmation(
                dialog: say(
                    String(
                        localized: "Request \(title.nameAndYear)?", bundle: .module,
                        comment: "Siri's question before asking for a movie or show, with its title and year.")))
            let (tmdbID, mediaType) = (title.tmdbID, title.mediaType)
            try await desk.asking { try await $0.seerrRequest(tmdbID: tmdbID, mediaType: mediaType) }
            return .result(
                dialog: say(
                    String(
                        localized: "Requested \(title.name).", bundle: .module,
                        comment: "What Siri says once a movie or show is requested.")))
        }
    }

#endif
