import AppIntents
import Foundation
import JellyfinAPI
import SerafinCore
import SerafinPlayback

#if os(iOS)

    /// Plays an audiobook where the listener left off.
    public struct PlayBookIntent: AudioPlaybackIntent {
        public static let title = LocalizedStringResource(
            "Play Audiobook", comment: "Title of a shortcut.")
        public static let description = IntentDescription(
            LocalizedStringResource(
                "Plays an audiobook in Fakeflix from where you left off, or from the beginning, without opening the app.",
                comment: "Description of the Play Audiobook shortcut."),
            categoryName: LocalizedStringResource(
                "Audiobooks", comment: "Group of actions in the Shortcuts app."))

        /// The audiobook to play.
        @Parameter(
            title: LocalizedStringResource(
                "Audiobook", comment: "Name of a shortcut's option."),
            description: LocalizedStringResource(
                "The audiobook to play.", comment: "Explains a shortcut's option."),
            requestValueDialog: IntentDialog(
                LocalizedStringResource("Which book?", comment: "Siri's question when a book shortcut has no book.")))
        public var book: AudiobookEntity

        /// Whether to start the book over instead of carrying on.
        @Parameter(
            title: LocalizedStringResource(
                "From the Beginning", comment: "Name of a shortcut's option."),
            description: LocalizedStringResource(
                "Whether to start the book over instead of carrying on.", comment: "Explains a shortcut's option."),
            default: false)
        public var fromStart: Bool

        public static var parameterSummary: some ParameterSummary {
            Summary("Play the audiobook \(\.$book)") {
                \.$fromStart
            }
        }

        @Dependency private var session: AppSession

        /// Creates the intent.
        public init() {}

        @MainActor public func perform() async throws -> some IntentResult {
            let desk = try await IntentDesk.open(session)
            try await desk.play(desk.book(book.id), fromStart: fromStart)
            return .result()
        }
    }

    /// Bookmarks the place in the book.
    public struct AddBookmarkIntent: AppIntent {
        public static let title = LocalizedStringResource(
            "Add Bookmark", comment: "Title of a shortcut.")
        public static let description = IntentDescription(
            LocalizedStringResource(
                "Bookmarks your place in the audiobook playing in Fakeflix, with a name if you give one.",
                comment: "Description of the Add Bookmark shortcut."),
            categoryName: LocalizedStringResource(
                "Audiobooks", comment: "Group of actions in the Shortcuts app."))

        /// What to call the bookmark. It can be left empty.
        @Parameter(
            title: LocalizedStringResource(
                "Name", comment: "Name of a shortcut's option."),
            description: LocalizedStringResource(
                "What to call the bookmark. It can be left empty.", comment: "Explains a shortcut's option."))
        public var name: String?

        public static var parameterSummary: some ParameterSummary {
            Summary("Bookmark this place") {
                \.$name
            }
        }

        @Dependency private var session: AppSession

        /// Creates the intent.
        public init() {}

        @MainActor public func perform() async throws -> some IntentResult & ProvidesDialog {
            return .result(dialog: try await say(IntentDesk.open(session).addBookmark(named: name ?? "")))
        }
    }

    /// Goes to a chapter by its number.
    public struct GoToChapterIntent: AudioPlaybackIntent {
        public static let title = LocalizedStringResource(
            "Go to Chapter", comment: "Title of a shortcut.")
        public static let description = IntentDescription(
            LocalizedStringResource(
                "Goes to a chapter of the audiobook playing in Fakeflix, by its number.",
                comment: "Description of the Go to Chapter shortcut."),
            categoryName: LocalizedStringResource(
                "Audiobooks", comment: "Group of actions in the Shortcuts app."))

        /// The chapter's place in the book's list, counting from 1.
        @Parameter(
            title: LocalizedStringResource(
                "Chapter", comment: "Name of a shortcut's option."),
            description: LocalizedStringResource(
                "The chapter's place in the book's list, counting from 1.", comment: "Explains a shortcut's option."),
            inclusiveRange: (1, 2000))
        public var number: Int

        public static var parameterSummary: some ParameterSummary {
            Summary("Go to chapter \(\.$number)")
        }

        @Dependency private var session: AppSession

        /// Creates the intent.
        public init() {}

        @MainActor public func perform() async throws -> some IntentResult {
            let desk = try await IntentDesk.open(session)
            let audio = try desk.loadedBook()
            guard audio.chapters.indices.contains(number - 1) else { throw IntentError.nothingFound }
            let chapter = audio.chapters[number - 1]
            try await desk.start { $0.jump(to: chapter) }
            return .result()
        }
    }

    /// Says how much of a book is left.
    public struct BookTimeLeftIntent: AppIntent {
        public static let title = LocalizedStringResource(
            "Get Time Left in Audiobook", comment: "Title of a shortcut.")
        public static let description = IntentDescription(
            LocalizedStringResource(
                "Says how much is left of an audiobook in Fakeflix, in minutes. Left empty, it goes by the one you're listening to.",
                comment: "Description of the Get Time Left in Audiobook shortcut."),
            categoryName: LocalizedStringResource(
                "Audiobooks", comment: "Group of actions in the Shortcuts app."))

        /// The book. Empty means the one you're listening to.
        @Parameter(
            title: LocalizedStringResource(
                "Audiobook", comment: "Name of a shortcut's option."),
            description: LocalizedStringResource(
                "The book. Empty means the one you're listening to.", comment: "Explains a shortcut's option."))
        public var book: AudiobookEntity?

        public static var parameterSummary: some ParameterSummary {
            Summary("Get the time left in \(\.$book)")
        }

        @Dependency private var session: AppSession

        /// Creates the intent.
        public init() {}

        @MainActor public func perform() async throws -> some IntentResult & ReturnsValue<Int> & ProvidesDialog {
            let left = try await IntentDesk.open(session).timeLeft(in: book)
            return .result(value: left.minutes, dialog: say(left.words))
        }
    }

    /// Marks a book finished or not started.
    public struct MarkBookFinishedIntent: AppIntent {
        public static let title = LocalizedStringResource(
            "Mark Audiobook as Finished", comment: "Title of a shortcut.")
        public static let description = IntentDescription(
            LocalizedStringResource(
                "Marks an audiobook in Fakeflix as finished, or as not started. Your place in it is forgotten either way.",
                comment: "Description of the Mark Audiobook as Finished shortcut."),
            categoryName: LocalizedStringResource(
                "Audiobooks", comment: "Group of actions in the Shortcuts app."))
        /// It changes things, or shows them, that a locked iPhone shouldn't.
        public static let authenticationPolicy = IntentAuthenticationPolicy.requiresAuthentication

        /// The audiobook to mark.
        @Parameter(
            title: LocalizedStringResource(
                "Audiobook", comment: "Name of a shortcut's option."),
            description: LocalizedStringResource(
                "The audiobook to mark.", comment: "Explains a shortcut's option."),
            requestValueDialog: IntentDialog(
                LocalizedStringResource("Which book?", comment: "Siri's question when a book shortcut has no book.")))
        public var book: AudiobookEntity

        /// On to mark it finished, off to mark it not started.
        @Parameter(
            title: LocalizedStringResource(
                "Finished", comment: "Name of a shortcut's option."),
            description: LocalizedStringResource(
                "On to mark it finished, off to mark it not started.", comment: "Explains a shortcut's option."),
            default: true)
        public var isFinished: Bool

        public static var parameterSummary: some ParameterSummary {
            Summary("Set finished to \(\.$isFinished) for \(\.$book)")
        }

        @Dependency private var session: AppSession

        /// Creates the intent.
        public init() {}

        @MainActor public func perform() async throws -> some IntentResult {
            let desk = try await IntentDesk.open(session)
            let book = try await desk.book(book.id)
            try await requestConfirmation(
                dialog: say(
                    String(
                        localized: "Your place in \(book.title) will be forgotten. Go ahead?", bundle: .module,
                        comment: "Siri's question before a book is marked as finished or not started.")))
            let finished = isFinished
            try await desk.asking { library in
                for id in book.parts.compactMap(\.id) {
                    _ = try await (finished ? library.markPlayed(id: id) : library.markUnplayed(id: id))
                }
                await library.refreshAudio()
            }
            BookPositions.remove(book.id)
            return .result()
        }
    }

#endif
