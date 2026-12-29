import AppIntents
import SerafinFeatures

/// Includes the intents SerafinFeatures defines in the app's App Intents metadata.
struct SerafinAppIntents: AppIntentsPackage {
    static var includedPackages: [any AppIntentsPackage.Type] { [SerafinIntents.self] }
}

/// What Siri understands for Fakeflix without any setup, and the shortcuts Fakeflix offers in the Shortcuts app and
/// Spotlight.
///
/// Ten is the most iOS allows an app, so these are the ones worth saying out loud, and the rest are actions to build
/// shortcuts from. A phrase can only take a value its intent suggests or lists, such as a book in the library or a
/// part of the app. Each phrase belongs to one of them only, down to its wording: Siri goes by likeness, and two that
/// are nearly the same send the user to the wrong one.
///
/// Keep them in this order and change one in its place. After an update the device can go by the old phrases for a
/// while, and those point at a shortcut by its position. The first phrase of each is its key in `AppShortcuts.xcstrings`, which has to list them all.
struct SerafinShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: ContinueWatchingIntent(),
            phrases: [
                "Continue watching in \(.applicationName)",
                "Continue watching on \(.applicationName)",
                "Keep watching in \(.applicationName)",
                "Resume watching in \(.applicationName)",
                "Carry on watching in \(.applicationName)",
                "Carry on with my show in \(.applicationName)",
                "Continue my show in \(.applicationName)",
                "Continue my film in \(.applicationName)",
                "Continue my movie in \(.applicationName)",
            ],
            shortTitle: LocalizedStringResource(
                "Continue Watching",
                comment: "Shortcuts' name for the shortcut that plays the latest started movie or episode."),
            systemImageName: "play.circle"
        )
        AppShortcut(
            intent: PlayMediaIntent(),
            phrases: [
                "Play \(\.$item) in \(.applicationName)",
                "Play \(\.$item) on \(.applicationName)",
                "Watch \(\.$item) in \(.applicationName)",
                "Watch \(\.$item) on \(.applicationName)",
                "Play something in \(.applicationName)",
                "Watch something in \(.applicationName)",
            ],
            shortTitle: LocalizedStringResource(
                "Play", comment: "Shortcuts' name for the shortcut that plays a movie, show or episode."),
            systemImageName: "play"
        )
        AppShortcut(
            intent: ContinueListeningIntent(),
            phrases: [
                "Continue listening in \(.applicationName)",
                "Continue my audiobook in \(.applicationName)",
                "Resume my book in \(.applicationName)",
                "Carry on listening in \(.applicationName)",
                "Continue my book in \(.applicationName)",
                "Carry on with my book in \(.applicationName)",
                "Carry on with my audiobook in \(.applicationName)",
                "Play my book in \(.applicationName)",
                "Play my audiobook in \(.applicationName)",
                "Read my book in \(.applicationName)",
                "Continue reading in \(.applicationName)",
            ],
            shortTitle: LocalizedStringResource(
                "Continue Listening", comment: "Shortcuts' name for the shortcut that resumes the latest audiobook."),
            systemImageName: "book.circle"
        )
        AppShortcut(
            intent: PlayBookIntent(),
            phrases: [
                "Read \(\.$book) in \(.applicationName)",
                "Read me \(\.$book) in \(.applicationName)",
                "Read \(\.$book) on \(.applicationName)",
                "Play the book \(\.$book) in \(.applicationName)",
                "Play the audiobook \(\.$book) in \(.applicationName)",
            ],
            shortTitle: LocalizedStringResource(
                "Play Audiobook", comment: "Shortcuts' name for the shortcut that plays an audiobook."),
            systemImageName: "headphones"
        )
        AppShortcut(
            intent: ShuffleMusicIntent(),
            phrases: [
                "Shuffle my music in \(.applicationName)",
                "Shuffle my music on \(.applicationName)",
                "Shuffle music in \(.applicationName)",
                "Shuffle my songs in \(.applicationName)",
                "Shuffle all my songs in \(.applicationName)",
                "Shuffle all my music in \(.applicationName)",
                "Play my music in \(.applicationName)",
                "Play my music on \(.applicationName)",
                "Play some music in \(.applicationName)",
                "Play some music on \(.applicationName)",
                "Play music in \(.applicationName)",
                "Play music on \(.applicationName)",
                "Play my songs in \(.applicationName)",
                "Put some music on in \(.applicationName)",
                "Put on some music in \(.applicationName)",
                "Use \(.applicationName) to shuffle my music",
                "Use \(.applicationName) to play music",
            ],
            shortTitle: LocalizedStringResource(
                "Shuffle My Music", comment: "Shortcuts' name for the shortcut that shuffles the music library."),
            systemImageName: "shuffle"
        )
        AppShortcut(
            intent: PlayMusicIntent(),
            phrases: [
                "Listen to \(\.$music) in \(.applicationName)",
                "Listen to \(\.$music) on \(.applicationName)",
                "Play music by \(\.$music) in \(.applicationName)",
                "Play songs by \(\.$music) in \(.applicationName)",
                "Play the music \(\.$music) in \(.applicationName)",
                "Play the song \(\.$music) in \(.applicationName)",
                "Play the artist \(\.$music) in \(.applicationName)",
                "Play the playlist \(\.$music) in \(.applicationName)",
                "Play the album \(\.$music) in \(.applicationName)",
            ],
            shortTitle: LocalizedStringResource(
                "Play Music", comment: "Shortcuts' name for the shortcut that plays a song, album, artist or playlist."),
            systemImageName: "music.note"
        )
        AppShortcut(
            intent: SetSleepTimerIntent(),
            phrases: [
                "Set a sleep timer in \(.applicationName)",
                "Set a sleep timer on \(.applicationName)",
                "Start a sleep timer in \(.applicationName)",
                "Set the \(.applicationName) sleep timer",
                "Set the \(.applicationName) sleep timer to \(\.$timer)",
                "Sleep timer \(\.$timer) in \(.applicationName)",
                "Pause \(.applicationName) in \(\.$timer)",
                "Stop \(.applicationName) in \(\.$timer)",
                "Turn off \(.applicationName) in \(\.$timer)",
            ],
            shortTitle: LocalizedStringResource(
                "Sleep Timer", comment: "Shortcuts' name for the shortcut that sets the sleep timer."),
            systemImageName: "moon.zzz"
        )
        AppShortcut(
            intent: KeepMomentIntent(),
            phrases: [
                "Like this song in \(.applicationName)",
                "Like this in \(.applicationName)",
                "Favourite this song in \(.applicationName)",
                "Favorite this song in \(.applicationName)",
                "Bookmark this in \(.applicationName)",
                "Add a bookmark in \(.applicationName)",
            ],
            shortTitle: LocalizedStringResource(
                "Like or Bookmark",
                comment: "Shortcuts' name for the shortcut that likes the song or bookmarks the book that's on."),
            systemImageName: "heart"
        )
        AppShortcut(
            intent: OpenSectionIntent(),
            phrases: [
                "Open \(\.$target) in \(.applicationName)",
                "Show \(\.$target) in \(.applicationName)",
                "Go to \(\.$target) in \(.applicationName)",
                "Open my \(.applicationName)",
            ],
            shortTitle: LocalizedStringResource(
                "Open", comment: "Shortcuts' name for the shortcut that opens a part of the app."),
            systemImageName: "square.grid.2x2"
        )
        AppShortcut(
            intent: AskIntent(),
            phrases: [
                "Ask \(.applicationName)",
                "Ask \(.applicationName) something",
                "Ask \(.applicationName) to do something",
                "Talk to \(.applicationName)",
                "Tell \(.applicationName) something",
                "Hey \(.applicationName)",
                "Search \(.applicationName)",
                "Search in \(.applicationName)",
                "Find something in \(.applicationName)",
            ],
            shortTitle: LocalizedStringResource(
                "Ask Fakeflix",
                comment: "Shortcuts' name for the shortcut that does what's asked in the user's own words."),
            systemImageName: "waveform"
        )
    }

    static var shortcutTileColor: ShortcutTileColor { .purple }
}
