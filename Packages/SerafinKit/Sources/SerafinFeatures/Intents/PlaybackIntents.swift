import AppIntents
import Foundation
import JellyfinAPI
import SerafinCore
import SerafinPlayback

/// What's playing, in words for Siri to say.
enum NowPlayingWords {
    /// "Maple Leaf Rag by Scott Joplin, from Ragtime".
    static func song(title: String, artist: String, album: String?) -> String {
        let named =
            artist.isEmpty
            ? title
            : String(
                localized: "\(title) by \(artist)", bundle: .module,
                comment: "What's playing, in words: a song or book and who it's by.")
        guard let album, !album.isEmpty, album != title else { return named }
        return String(
            localized: "\(named), from \(album)", bundle: .module,
            comment: "What's playing, in words: a song with its artist, then its album.")
    }

    /// "The Time Machine by H. G. Wells, Chapter 3".
    static func book(title: String, author: String?, chapter: String?) -> String {
        let named = song(title: title, artist: author ?? "", album: nil)
        guard let chapter, !chapter.isEmpty, chapter != title else { return named }
        return String(
            localized: "\(named), \(chapter)", bundle: .module,
            comment: "What's playing, in words: a book with its author, then the chapter.")
    }

    /// "Caminandes, Llama Drama", or a film's title.
    static func video(title: String, series: String?) -> String {
        guard let series, !series.isEmpty, series != title else { return title }
        return String(
            localized: "\(series), \(title)", bundle: .module,
            comment: "What's playing, in words: a show, then the episode's title.")
    }
}

#if os(iOS)

    /// Plays or pauses whatever is on: a film, a song or a book.
    public struct PlayPauseIntent: AudioPlaybackIntent {
        public static let title = LocalizedStringResource(
            "Play or Pause", comment: "Title of a shortcut.")
        public static let description = IntentDescription(
            LocalizedStringResource(
                "Plays or pauses what's on in Fakeflix: a movie, a show, music or an audiobook. With nothing on, playing brings back the music from last time.",
                comment: "Description of the Play or Pause shortcut."),
            categoryName: LocalizedStringResource(
                "Playback", comment: "Group of actions in the Shortcuts app."))

        /// Whether to play, pause, or do whichever it isn't doing now.
        @Parameter(
            title: LocalizedStringResource(
                "Action", comment: "Name of a shortcut's option."),
            description: LocalizedStringResource(
                "Whether to play, pause, or do whichever it isn't doing now.", comment: "Explains a shortcut's option."),
            default: .toggle)
        public var action: PlayPauseChoice

        public static var parameterSummary: some ParameterSummary {
            Summary("\(\.$action) in Fakeflix")
        }

        @Dependency private var session: AppSession

        /// Creates the intent.
        public init() {}

        @MainActor public func perform() async throws -> some IntentResult {
            try await IntentDesk.open(session).playOrPause(action)
            return .result()
        }
    }

    /// Goes to the next song, chapter or episode.
    public struct NextIntent: AudioPlaybackIntent {
        public static let title = LocalizedStringResource(
            "Next", comment: "Title of a shortcut.")
        public static let description = IntentDescription(
            LocalizedStringResource(
                "Goes to the next song, the next chapter of a book, or the next episode of a show in Fakeflix.",
                comment: "Description of the Next shortcut."),
            categoryName: LocalizedStringResource(
                "Playback", comment: "Group of actions in the Shortcuts app."))
        public static let supportedModes: IntentModes = [.background, .foreground(.dynamic)]

        @Dependency private var session: AppSession
        @Dependency private var requests: AppRequests

        /// Creates the intent.
        public init() {}

        @MainActor public func perform() async throws -> some IntentResult {
            let desk = try await IntentDesk.open(session)
            if let video = desk.video {
                guard video.nextItem != nil else { throw IntentError.nothingFound }
                // The app's screens hold the player, so they start the episode.
                try await continueInForeground(alwaysConfirm: false)
                requests.send(.nextEpisode)
                return .result()
            }
            try await desk.next()
            return .result()
        }
    }

    /// Goes back to the start, or to the song or chapter before.
    public struct PreviousIntent: AudioPlaybackIntent {
        public static let title = LocalizedStringResource(
            "Previous", comment: "Title of a shortcut.")
        public static let description = IntentDescription(
            LocalizedStringResource(
                "Goes back to the start of the song, chapter, movie or episode in Fakeflix, or from its start to the one before.",
                comment: "Description of the Previous shortcut."),
            categoryName: LocalizedStringResource(
                "Playback", comment: "Group of actions in the Shortcuts app."))

        @Dependency private var session: AppSession

        /// Creates the intent.
        public init() {}

        @MainActor public func perform() async throws -> some IntentResult {
            try await IntentDesk.open(session).previous()
            return .result()
        }
    }

    /// Skips some seconds forward or back.
    public struct SkipTimeIntent: AudioPlaybackIntent {
        public static let title = LocalizedStringResource(
            "Skip Forward or Back", comment: "Title of a shortcut.")
        public static let description = IntentDescription(
            LocalizedStringResource(
                "Skips some seconds forward or back in what's playing in Fakeflix.",
                comment: "Description of the Skip Forward or Back shortcut."),
            categoryName: LocalizedStringResource(
                "Playback", comment: "Group of actions in the Shortcuts app."))

        /// Whether to skip forward or back.
        @Parameter(
            title: LocalizedStringResource(
                "Direction", comment: "Name of a shortcut's option."),
            description: LocalizedStringResource(
                "Whether to skip forward or back.", comment: "Explains a shortcut's option."),
            default: .forward)
        public var direction: DirectionChoice

        /// How many seconds to skip.
        @Parameter(
            title: LocalizedStringResource(
                "Seconds", comment: "Name of a shortcut's option."),
            description: LocalizedStringResource(
                "How many seconds to skip.", comment: "Explains a shortcut's option."),
            default: 30, inclusiveRange: (1, 3600))
        public var seconds: Int

        public static var parameterSummary: some ParameterSummary {
            Summary("Skip \(\.$direction) \(\.$seconds) seconds")
        }

        @Dependency private var session: AppSession

        /// Creates the intent.
        public init() {}

        @MainActor public func perform() async throws -> some IntentResult {
            try await IntentDesk.open(session).skip(seconds: direction == .forward ? seconds : -seconds)
            return .result()
        }
    }

    /// Sets how fast a book or video plays.
    public struct SetSpeedIntent: AudioPlaybackIntent {
        public static let title = LocalizedStringResource(
            "Set Playing Speed", comment: "Title of a shortcut.")
        public static let description = IntentDescription(
            LocalizedStringResource(
                "Sets how fast the audiobook, movie or episode playing in Fakeflix goes. 1 is normal speed.",
                comment: "Description of the Set Playing Speed shortcut."),
            categoryName: LocalizedStringResource(
                "Playback", comment: "Group of actions in the Shortcuts app."))

        /// How many times normal speed, from 0.5 to 3.5. Videos go from 0.75 to 2.
        @Parameter(
            title: LocalizedStringResource(
                "Speed", comment: "Name of a shortcut's option."),
            description: LocalizedStringResource(
                "How many times normal speed, from 0.5 to 3.5. Videos go from 0.75 to 2.",
                comment: "Explains a shortcut's option."),
            default: 1, inclusiveRange: (0.5, 3.5))
        public var speed: Double

        public static var parameterSummary: some ParameterSummary {
            Summary("Play at \(\.$speed) times normal speed")
        }

        @Dependency private var session: AppSession

        /// Creates the intent.
        public init() {}

        @MainActor public func perform() async throws -> some IntentResult & ProvidesDialog {
            return .result(dialog: try await say(IntentDesk.open(session).setSpeed(speed)))
        }
    }

    /// Pauses what's playing after a while.
    public struct SetSleepTimerIntent: AppIntent {
        public static let title = LocalizedStringResource(
            "Set Sleep Timer", comment: "Title of a shortcut.")
        public static let description = IntentDescription(
            LocalizedStringResource(
                "Pauses the music or audiobook in Fakeflix after some minutes or at the end of the chapter, or turns the timer off.",
                comment: "Description of the Set Sleep Timer shortcut."),
            categoryName: LocalizedStringResource(
                "Playback", comment: "Group of actions in the Shortcuts app."))

        /// When to pause: after some minutes, at the end of the book's chapter, or never.
        @Parameter(
            title: LocalizedStringResource(
                "Timer", comment: "Name of a shortcut's option."),
            description: LocalizedStringResource(
                "When to pause: after some minutes, at the end of the book's chapter, or never.",
                comment: "Explains a shortcut's option."),
            default: .thirtyMinutes)
        public var timer: SleepTimerChoice

        /// Any number of minutes, instead of the choices above.
        @Parameter(
            title: LocalizedStringResource(
                "Other Length", comment: "Name of a shortcut's option."),
            description: LocalizedStringResource(
                "Any number of minutes, instead of the choices above.", comment: "Explains a shortcut's option."),
            inclusiveRange: (1, 720))
        public var minutes: Int?

        public static var parameterSummary: some ParameterSummary {
            Summary("Pause after \(\.$timer)") {
                \.$minutes
            }
        }

        @Dependency private var session: AppSession

        /// Creates the intent.
        public init() {}

        @MainActor public func perform() async throws -> some IntentResult & ProvidesDialog {
            let desk = try await IntentDesk.open(session)
            let words =
                if let minutes = minutes ?? timer.minutes {
                    try desk.sleep(minutes: minutes)
                } else if timer == .chapterEnd {
                    try desk.sleepAtChapterEnd()
                } else {
                    try desk.sleepOff()
                }
            return .result(dialog: say(words))
        }
    }

    /// Says what's playing.
    public struct WhatsPlayingIntent: AppIntent {
        public static let title = LocalizedStringResource(
            "Get What's Playing", comment: "Title of a shortcut.")
        public static let description = IntentDescription(
            LocalizedStringResource(
                "Says what's on in Fakeflix: the song and artist, the book and chapter, or the movie or episode.",
                comment: "Description of the Get What's Playing shortcut."),
            categoryName: LocalizedStringResource(
                "Playback", comment: "Group of actions in the Shortcuts app."))

        @Dependency private var session: AppSession

        /// Creates the intent.
        public init() {}

        @MainActor public func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
            let words = try await IntentDesk.open(session).whatsPlaying()
            return .result(value: words, dialog: say(words))
        }
    }

    /// Likes the song that's on, or bookmarks the book.
    public struct KeepMomentIntent: AudioPlaybackIntent {
        public static let title = LocalizedStringResource(
            "Like or Bookmark What's Playing", comment: "Title of a shortcut.")
        public static let description = IntentDescription(
            LocalizedStringResource(
                "Adds the song playing in Fakeflix to your favourites, or bookmarks your place in the audiobook.",
                comment: "Description of the Like or Bookmark What's Playing shortcut."),
            categoryName: LocalizedStringResource(
                "Playback", comment: "Group of actions in the Shortcuts app."))

        @Dependency private var session: AppSession

        /// Creates the intent.
        public init() {}

        @MainActor public func perform() async throws -> some IntentResult & ProvidesDialog {
            return .result(dialog: try await say(IntentDesk.open(session).keepMoment()))
        }
    }

#endif
