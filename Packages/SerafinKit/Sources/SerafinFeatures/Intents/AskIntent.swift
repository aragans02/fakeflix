import AppIntents
import Foundation

#if os(iOS)

    /// What sort of thing Siri offers when a name could mean more than one.
    public enum SpokenSortChoice: String, AppEnum {
        case video, book, music

        public static let typeDisplayRepresentation: TypeDisplayRepresentation = "Kind"
        public static let caseDisplayRepresentations: [SpokenSortChoice: DisplayRepresentation] = [
            .video: DisplayRepresentation(
                title: "The Movie or Show", synonyms: ["Movie", "Film", "Show", "The Movie", "The Film", "The Show"]),
            .book: DisplayRepresentation(
                title: "The Audiobook", synonyms: ["Audiobook", "Book", "The Book"]),
            .music: DisplayRepresentation(
                title: "The Music", synonyms: ["Music", "Song", "Album", "The Song", "The Album", "Soundtrack"]),
        ]

        init(_ sort: SpokenSort) {
            switch sort {
            case .video: self = .video
            case .book: self = .book
            case .music: self = .music
            }
        }

        var sort: SpokenSort {
            switch self {
            case .video: .video
            case .book: .book
            case .music: .music
            }
        }
    }

    /// Does what the user asks for in their own words: "put on some Scott Joplin", "stop in twenty minutes", "what's
    /// this?".
    ///
    /// Siri only gives an app words of the user's own choosing as the answer to a question, so "Ask Fakeflix" is the
    /// phrase and what they want is the answer. ``SpokenCommand`` reads it on the device.
    public struct AskIntent: AudioPlaybackIntent {
        public static let title = LocalizedStringResource(
            "Ask Fakeflix", comment: "Title of the shortcut that does what's asked in the user's own words.")
        public static let description = IntentDescription(
            LocalizedStringResource(
                "Does what you ask for in your own words, such as “put on some jazz”, “carry on with my book”, “stop in twenty minutes” or “what's playing”.",
                comment: "Description of the Ask Fakeflix shortcut."))
        public static let supportedModes: IntentModes = [.background, .foreground(.dynamic)]

        /// What was asked for.
        @Parameter(
            title: LocalizedStringResource("Request", comment: "Name of a shortcut's option."),
            description: LocalizedStringResource(
                "What you'd like, in your own words.", comment: "Explains a shortcut's option."),
            requestValueDialog: IntentDialog(
                LocalizedStringResource("What would you like?", comment: "Siri's question after Ask Fakeflix.")))
        public var request: String

        /// Which was meant, when a movie, a book or music have the same name. Siri asks when it needs to know.
        @Parameter(
            title: LocalizedStringResource("Kind", comment: "Name of a shortcut's option."),
            description: LocalizedStringResource(
                "Which to choose when a movie, a book or music have the same name. Left empty, Siri asks.",
                comment: "Explains a shortcut's option."))
        public var kind: SpokenSortChoice?

        public static var parameterSummary: some ParameterSummary {
            Summary("Ask Fakeflix to \(\.$request)") {
                \.$kind
            }
        }

        @Dependency private var session: AppSession
        @Dependency private var lock: AppLock
        @Dependency private var requests: AppRequests

        /// Creates the intent.
        public init() {}

        @MainActor public func perform() async throws -> some IntentResult & ProvidesDialog {
            guard let command = SpokenCommand(request) else {
                throw $request.needsValueError()
            }
            let desk = SpokenDesk(desk: try await IntentDesk.open(session), isLocked: lock.isEnabled) { sorts in
                if let kind, sorts.contains(kind.sort) { return kind.sort }
                return try await $kind.requestDisambiguation(
                    among: sorts.map(SpokenSortChoice.init),
                    dialog: IntentDialog(
                        LocalizedStringResource(
                            "Which one do you mean?",
                            comment: "Siri's question when a movie, a book or music have the same name."))
                ).sort
            }
            switch try await desk.obey(command) {
            case .done(let words):
                return .result(dialog: say(words))
            case .inApp(let request, let words):
                try await continueInForeground(alwaysConfirm: false)
                requests.send(request)
                return .result(dialog: say(words))
            }
        }
    }

#endif
