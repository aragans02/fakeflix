import AppIntents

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
            let desk = try await IntentDesk.open(session)
            let book = try await desk.latestBook()
            try await desk.start { $0.play(book: book) }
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
            try await MixPlayer(desk: IntentDesk.open(session)).play(.shuffle)
            return .result()
        }
    }

#endif
