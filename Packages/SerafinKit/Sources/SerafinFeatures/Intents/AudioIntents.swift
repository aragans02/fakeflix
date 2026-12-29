import AppIntents
import JellyfinAPI
import SerafinCore
import SerafinPlayback

#if os(iOS)

    /// Carries on with the audiobook listened to most recently, without opening the app.
    public struct ContinueListeningIntent: AudioPlaybackIntent {
        public static let title = LocalizedStringResource(
            "Continue Listening", comment: "Title of the shortcut that resumes the latest audiobook.")
        public static let description = IntentDescription(
            LocalizedStringResource(
                "Carries on with the audiobook you were last listening to in Fakeflix.",
                comment: "Description of the Continue Listening shortcut."))

        @Dependency private var session: AppSession

        /// Creates the intent.
        public init() {}

        @MainActor public func perform() async throws -> some IntentResult {
            await session.load()
            guard let library = session.library, let audio = session.audio else { throw IntentError.signedOut }
            var books: [Audiobook] = []
            do {
                for view in try await library.audioViews(.books) {
                    books += try await library.audiobooks(in: view.id)
                }
            } catch {
                throw IntentError(error)
            }
            let book = books.filter { BookProgress($0).isInProgress($0) }
                .max { (BookProgress($0).lastPlayed ?? .distantPast) < (BookProgress($1).lastPlayed ?? .distantPast) }
            guard let book else { throw IntentError.nothingToContinue }
            audio.play(book: book)
            return .result()
        }
    }

    /// Shuffles the whole music library, without opening the app.
    public struct ShuffleMusicIntent: AudioPlaybackIntent {
        public static let title = LocalizedStringResource(
            "Shuffle My Music", comment: "Title of the shortcut that shuffles the music library.")
        public static let description = IntentDescription(
            LocalizedStringResource(
                "Plays songs from your Fakeflix music library in a random order.",
                comment: "Description of the Shuffle My Music shortcut."))

        @Dependency private var session: AppSession

        /// Creates the intent.
        public init() {}

        @MainActor public func perform() async throws -> some IntentResult {
            await session.load()
            guard let library = session.library, let audio = session.audio else { throw IntentError.signedOut }
            let songs: [BaseItemDto]
            do {
                songs = try await library.mixSongs(in: nil)
            } catch {
                throw IntentError(error)
            }
            guard !songs.isEmpty else { throw IntentError.nothingToContinue }
            audio.play(songs: Array(songs.shuffled().prefix(200)))
            return .result()
        }
    }

#endif
