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
/// part of the app. The first phrase of each is its key in `AppShortcuts.xcstrings`, which has to list them all.
struct SerafinShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: ContinueWatchingIntent(),
            phrases: [
                "Continue watching in \(.applicationName)",
                "Continue watching on \(.applicationName)",
                "Keep watching in \(.applicationName)",
                "Resume watching in \(.applicationName)",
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
                "Play the book \(\.$book) in \(.applicationName)",
                "Play the audiobook \(\.$book) in \(.applicationName)",
                "Play an audiobook in \(.applicationName)",
            ],
            shortTitle: LocalizedStringResource(
                "Play Audiobook", comment: "Shortcuts' name for the shortcut that plays an audiobook."),
            systemImageName: "headphones"
        )
        AppShortcut(
            intent: PlayMixIntent(),
            phrases: [
                "Shuffle my music in \(.applicationName)",
                "Shuffle music in \(.applicationName)",
                "Play my music in \(.applicationName)",
                "Play some music in \(.applicationName)",
                "Shuffle \(\.$mix) in \(.applicationName)",
                "Start \(\.$mix) in \(.applicationName)",
                "Put on \(\.$mix) in \(.applicationName)",
            ],
            shortTitle: LocalizedStringResource(
                "Play My Music",
                comment: "Shortcuts' name for the shortcut that shuffles the music library or plays a mix."),
            systemImageName: "shuffle"
        )
        AppShortcut(
            intent: PlayMusicIntent(),
            phrases: [
                "Listen to \(\.$music) in \(.applicationName)",
                "Listen to \(\.$music) on \(.applicationName)",
                "Play music by \(\.$music) in \(.applicationName)",
                "Play the music \(\.$music) in \(.applicationName)",
                "Play the playlist \(\.$music) in \(.applicationName)",
                "Play the album \(\.$music) in \(.applicationName)",
                "Choose music in \(.applicationName)",
            ],
            shortTitle: LocalizedStringResource(
                "Play Music", comment: "Shortcuts' name for the shortcut that plays a song, album, artist or playlist."),
            systemImageName: "music.note"
        )
        AppShortcut(
            intent: SetSleepTimerIntent(),
            phrases: [
                "Set a sleep timer in \(.applicationName)",
                "Set the \(.applicationName) sleep timer",
                "Set the \(.applicationName) sleep timer to \(\.$timer)",
                "Sleep timer \(\.$timer) in \(.applicationName)",
                "Pause \(.applicationName) in \(\.$timer)",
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
            intent: SearchLibraryIntent(),
            phrases: [
                "Search \(.applicationName)",
                "Search in \(.applicationName)",
                "Find something in \(.applicationName)",
            ],
            shortTitle: LocalizedStringResource(
                "Search", comment: "Shortcuts' name for the shortcut that searches the library."),
            systemImageName: "magnifyingglass"
        )
    }

    static var shortcutTileColor: ShortcutTileColor { .purple }
}
