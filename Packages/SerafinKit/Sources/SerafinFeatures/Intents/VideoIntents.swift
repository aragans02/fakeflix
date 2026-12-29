import AppIntents
import Foundation
import JellyfinAPI
import SerafinCore
import SerafinPlayback

#if os(iOS)

    /// Plays something not watched yet, picked at random.
    public struct PlaySomethingIntent: AppIntent {
        public static let title = LocalizedStringResource(
            "Play Something", comment: "Title of a shortcut.")
        public static let description = IntentDescription(
            LocalizedStringResource(
                "Plays a movie or show you haven't watched yet, picked at random from your Fakeflix library.",
                comment: "Description of the Play Something shortcut."),
            categoryName: LocalizedStringResource(
                "Movies and Shows", comment: "Group of actions in the Shortcuts app."))
        public static let supportedModes: IntentModes = .foreground(.dynamic)

        /// Whether to pick a movie, a show or either.
        @Parameter(
            title: LocalizedStringResource(
                "Kind", comment: "Name of a shortcut's option."),
            description: LocalizedStringResource(
                "Whether to pick a movie, a show or either.", comment: "Explains a shortcut's option."),
            default: .anything)
        public var kind: SurpriseChoice

        public static var parameterSummary: some ParameterSummary {
            Summary("Play something: \(\.$kind)")
        }

        @Dependency private var session: AppSession
        @Dependency private var requests: AppRequests

        /// Creates the intent.
        public init() {}

        @MainActor public func perform() async throws -> some IntentResult {
            let desk = try await IntentDesk.open(session)
            let pick = try await desk.randomTitle(kind)
            try await continueInForeground(alwaysConfirm: false)
            requests.send(.play(itemID: pick.id))
            return .result()
        }
    }

    /// Lists what to watch next.
    public struct GetContinueWatchingIntent: AppIntent {
        public static let title = LocalizedStringResource(
            "Get Continue Watching", comment: "Title of a shortcut.")
        public static let description = IntentDescription(
            LocalizedStringResource(
                "Gives the movies and episodes you've started in Fakeflix, then the next episodes of your shows.",
                comment: "Description of the Get Continue Watching shortcut."),
            categoryName: LocalizedStringResource(
                "Movies and Shows", comment: "Group of actions in the Shortcuts app."))
        /// It changes things, or shows them, that a locked iPhone shouldn't.
        public static let authenticationPolicy = IntentAuthenticationPolicy.requiresAuthentication

        @Dependency private var session: AppSession
        @Dependency private var lock: AppLock

        /// Creates the intent.
        public init() {}

        @MainActor public func perform() async throws -> some IntentResult & ReturnsValue<[MediaEntity]> {
            guard !lock.isEnabled else { throw IntentError.locked }
            return .result(value: try await IntentLibrary.current(in: session).suggestions())
        }
    }

    /// Marks a title watched or unwatched.
    public struct MarkWatchedIntent: AppIntent {
        public static let title = LocalizedStringResource(
            "Mark as Watched", comment: "Title of a shortcut.")
        public static let description = IntentDescription(
            LocalizedStringResource(
                "Marks a movie, episode or whole show in Fakeflix as watched or unwatched.",
                comment: "Description of the Mark as Watched shortcut."),
            categoryName: LocalizedStringResource(
                "Movies and Shows", comment: "Group of actions in the Shortcuts app."))
        /// It changes things, or shows them, that a locked iPhone shouldn't.
        public static let authenticationPolicy = IntentAuthenticationPolicy.requiresAuthentication

        /// The movie, show or episode to mark.
        @Parameter(
            title: LocalizedStringResource(
                "Title", comment: "Name of a shortcut's option."),
            description: LocalizedStringResource(
                "The movie, show or episode to mark.", comment: "Explains a shortcut's option."),
            requestValueDialog: IntentDialog(
                LocalizedStringResource(
                    "Which movie or show?", comment: "Siri's question when a shortcut has no title.")))
        public var item: MediaEntity

        /// On to mark it watched, off to mark it unwatched.
        @Parameter(
            title: LocalizedStringResource(
                "Watched", comment: "Name of a shortcut's option."),
            description: LocalizedStringResource(
                "On to mark it watched, off to mark it unwatched.", comment: "Explains a shortcut's option."),
            default: true)
        public var isWatched: Bool

        public static var parameterSummary: some ParameterSummary {
            Summary("Set watched to \(\.$isWatched) for \(\.$item)")
        }

        @Dependency private var session: AppSession

        /// Creates the intent.
        public init() {}

        @MainActor public func perform() async throws -> some IntentResult {
            let desk = try await IntentDesk.open(session)
            if item.kind == .series {
                try await requestConfirmation(
                    dialog: say(
                        String(
                            localized: "This changes every episode of \(item.title). Go ahead?", bundle: .module,
                            comment: "Siri's question before a whole show is marked as watched or unwatched.")))
            }
            let (id, watched) = (item.id, isWatched)
            let downloads = desk.session.downloads
            try await desk.asking { library in
                let media = LiveMediaSource(library: library, downloads: downloads)
                try await media.setPlayed(watched, for: media.item(id))
            }
            return .result()
        }
    }

    /// Makes a title a favourite, or stops it being one.
    public struct FavouriteMediaIntent: AppIntent {
        public static let title = LocalizedStringResource(
            "Favourite Movie or Show", comment: "Title of a shortcut.")
        public static let description = IntentDescription(
            LocalizedStringResource(
                "Adds a movie, show or episode to your favourites in Fakeflix, or takes it out.",
                comment: "Description of the Favourite Movie or Show shortcut."),
            categoryName: LocalizedStringResource(
                "Movies and Shows", comment: "Group of actions in the Shortcuts app."))

        /// The movie, show or episode.
        @Parameter(
            title: LocalizedStringResource(
                "Title", comment: "Name of a shortcut's option."),
            description: LocalizedStringResource(
                "The movie, show or episode.", comment: "Explains a shortcut's option."),
            requestValueDialog: IntentDialog(
                LocalizedStringResource(
                    "Which movie or show?", comment: "Siri's question when a shortcut has no title.")))
        public var item: MediaEntity

        /// On to add it to your favourites, off to take it out.
        @Parameter(
            title: LocalizedStringResource(
                "Favourite", comment: "Name of a shortcut's option."),
            description: LocalizedStringResource(
                "On to add it to your favourites, off to take it out.", comment: "Explains a shortcut's option."),
            default: true)
        public var isFavourite: Bool

        public static var parameterSummary: some ParameterSummary {
            Summary("Set favourite to \(\.$isFavourite) for \(\.$item)")
        }

        @Dependency private var session: AppSession

        /// Creates the intent.
        public init() {}

        @MainActor public func perform() async throws -> some IntentResult {
            let desk = try await IntentDesk.open(session)
            let (id, favourite) = (item.id, isFavourite)
            let downloads = desk.session.downloads
            try await desk.asking { library in
                let media = LiveMediaSource(library: library, downloads: downloads)
                try await media.setFavourite(favourite, for: media.item(id))
            }
            return .result()
        }
    }

    /// Downloads a film, an episode, or a show's next episodes.
    public struct DownloadMediaIntent: AppIntent {
        public static let title = LocalizedStringResource(
            "Download Movie or Show", comment: "Title of a shortcut.")
        public static let description = IntentDescription(
            LocalizedStringResource(
                "Downloads a movie or episode to watch offline in Fakeflix, or the next unwatched episodes of a show. It uses Wi-Fi only, unless Settings allows mobile data.",
                comment: "Description of the Download Movie or Show shortcut."),
            categoryName: LocalizedStringResource(
                "Downloads", comment: "Group of actions in the Shortcuts app."))

        /// The movie, show or episode to download.
        @Parameter(
            title: LocalizedStringResource(
                "Title", comment: "Name of a shortcut's option."),
            description: LocalizedStringResource(
                "The movie, show or episode to download.", comment: "Explains a shortcut's option."),
            requestValueDialog: IntentDialog(
                LocalizedStringResource(
                    "Which movie or show?", comment: "Siri's question when a shortcut has no title.")))
        public var item: MediaEntity

        /// For a show, how many of its next unwatched episodes to download.
        @Parameter(
            title: LocalizedStringResource(
                "Episodes", comment: "Name of a shortcut's option."),
            description: LocalizedStringResource(
                "For a show, how many of its next unwatched episodes to download.",
                comment: "Explains a shortcut's option."),
            default: 3, inclusiveRange: (1, 20))
        public var episodes: Int

        public static var parameterSummary: some ParameterSummary {
            Summary("Download \(\.$item)") {
                \.$episodes
            }
        }

        @Dependency private var session: AppSession

        /// Creates the intent.
        public init() {}

        @MainActor public func perform() async throws -> some IntentResult & ProvidesDialog {
            let desk = try await IntentDesk.open(session)
            let words = try await desk.downloadVideo(id: item.id, title: item.title, episodes: episodes)
            return .result(dialog: say(words))
        }
    }

    /// Downloads a song, album or playlist.
    public struct DownloadMusicIntent: AppIntent {
        public static let title = LocalizedStringResource(
            "Download Music", comment: "Title of a shortcut.")
        public static let description = IntentDescription(
            LocalizedStringResource(
                "Downloads a song, album or playlist to play offline in Fakeflix. It uses Wi-Fi only, unless Settings allows mobile data.",
                comment: "Description of the Download Music shortcut."),
            categoryName: LocalizedStringResource(
                "Downloads", comment: "Group of actions in the Shortcuts app."))

        /// The song, album, artist or playlist to download.
        @Parameter(
            title: LocalizedStringResource(
                "Music", comment: "Name of a shortcut's option."),
            description: LocalizedStringResource(
                "The song, album, artist or playlist to download.", comment: "Explains a shortcut's option."))
        public var music: MusicEntity

        public static var parameterSummary: some ParameterSummary {
            Summary("Download \(\.$music)")
        }

        @Dependency private var session: AppSession

        /// Creates the intent.
        public init() {}

        @MainActor public func perform() async throws -> some IntentResult & ProvidesDialog {
            return .result(dialog: try await say(IntentDesk.open(session).download(music)))
        }
    }

    /// Downloads an audiobook.
    public struct DownloadBookIntent: AppIntent {
        public static let title = LocalizedStringResource(
            "Download Audiobook", comment: "Title of a shortcut.")
        public static let description = IntentDescription(
            LocalizedStringResource(
                "Downloads an audiobook to listen to offline in Fakeflix. It uses Wi-Fi only, unless Settings allows mobile data.",
                comment: "Description of the Download Audiobook shortcut."),
            categoryName: LocalizedStringResource(
                "Downloads", comment: "Group of actions in the Shortcuts app."))

        /// The audiobook to download.
        @Parameter(
            title: LocalizedStringResource(
                "Audiobook", comment: "Name of a shortcut's option."),
            description: LocalizedStringResource(
                "The audiobook to download.", comment: "Explains a shortcut's option."),
            requestValueDialog: IntentDialog(
                LocalizedStringResource("Which book?", comment: "Siri's question when a book shortcut has no book.")))
        public var book: AudiobookEntity

        public static var parameterSummary: some ParameterSummary {
            Summary("Download the audiobook \(\.$book)")
        }

        @Dependency private var session: AppSession

        /// Creates the intent.
        public init() {}

        @MainActor public func perform() async throws -> some IntentResult & ProvidesDialog {
            let desk = try await IntentDesk.open(session)
            let found = try await desk.book(book.id)
            return .result(dialog: say(try desk.download(found)))
        }
    }

#endif
