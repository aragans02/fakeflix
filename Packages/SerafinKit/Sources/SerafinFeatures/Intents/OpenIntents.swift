import AppIntents
import Foundation
import JellyfinAPI
import SerafinCore
import SerafinPlayback

#if os(iOS)

    /// Opens a part of the app.
    public struct OpenSectionIntent: OpenIntent {
        public static let title = LocalizedStringResource(
            "Open Part of Fakeflix", comment: "Title of a shortcut.")
        public static let description = IntentDescription(
            LocalizedStringResource(
                "Opens a tab or list in Fakeflix, such as Books, Playlists or Downloads.",
                comment: "Description of the Open Part of Fakeflix shortcut."),
            categoryName: LocalizedStringResource(
                "Open", comment: "Group of actions in the Shortcuts app."))
        public static let supportedModes: IntentModes = .foreground(.immediate)

        /// The tab or list to open.
        @Parameter(
            title: LocalizedStringResource(
                "Section", comment: "Name of a shortcut's option."),
            description: LocalizedStringResource(
                "The tab or list to open.", comment: "Explains a shortcut's option."),
            default: .home)
        public var target: AppSection

        public static var parameterSummary: some ParameterSummary {
            Summary("Open \(\.$target) in Fakeflix")
        }

        @Dependency private var requests: AppRequests

        /// Creates the intent.
        public init() {}

        @MainActor public func perform() async throws -> some IntentResult {
            requests.send(.open(target))
            return .result()
        }
    }

    /// Opens an album's, artist's or playlist's page.
    public struct OpenMusicIntent: OpenIntent {
        public static let title = LocalizedStringResource(
            "Open Music", comment: "Title of a shortcut.")
        public static let description = IntentDescription(
            LocalizedStringResource(
                "Opens an album, artist or playlist in Fakeflix, or the album a song is on.",
                comment: "Description of the Open Music shortcut."),
            categoryName: LocalizedStringResource(
                "Open", comment: "Group of actions in the Shortcuts app."))
        public static let supportedModes: IntentModes = .foreground(.immediate)

        /// The album, artist, playlist or song to open.
        @Parameter(
            title: LocalizedStringResource(
                "Music", comment: "Name of a shortcut's option."),
            description: LocalizedStringResource(
                "The album, artist, playlist or song to open.", comment: "Explains a shortcut's option."))
        public var target: MusicEntity

        public static var parameterSummary: some ParameterSummary {
            Summary("Open \(\.$target)")
        }

        @Dependency private var requests: AppRequests

        /// Creates the intent.
        public init() {}

        @MainActor public func perform() async throws -> some IntentResult {
            requests.send(.openMusic(itemID: target.id))
            return .result()
        }
    }

    /// Opens an audiobook's page.
    public struct OpenBookIntent: OpenIntent {
        public static let title = LocalizedStringResource(
            "Open Audiobook", comment: "Title of a shortcut.")
        public static let description = IntentDescription(
            LocalizedStringResource(
                "Opens an audiobook's page in Fakeflix, with its chapters and bookmarks.",
                comment: "Description of the Open Audiobook shortcut."),
            categoryName: LocalizedStringResource(
                "Open", comment: "Group of actions in the Shortcuts app."))
        public static let supportedModes: IntentModes = .foreground(.immediate)

        /// The audiobook to open.
        @Parameter(
            title: LocalizedStringResource(
                "Audiobook", comment: "Name of a shortcut's option."),
            description: LocalizedStringResource(
                "The audiobook to open.", comment: "Explains a shortcut's option."))
        public var target: AudiobookEntity

        public static var parameterSummary: some ParameterSummary {
            Summary("Open \(\.$target)")
        }

        @Dependency private var requests: AppRequests

        /// Creates the intent.
        public init() {}

        @MainActor public func perform() async throws -> some IntentResult {
            requests.send(.openBook(id: target.id))
            return .result()
        }
    }

#endif
