import AppIntents

// Offers the intents to Siri as tools it can pick by itself, from iOS 27.3. The guard is the version of AppIntents in the
// iOS 27.3 SDK, so older Xcodes leave this out.
//
// Extensions rather than `@AppIntent(.tool)`: the macro needs the whole intent to be iOS 27.3 only, and the app runs on
// iOS 26.1. `SearchLibraryIntent` isn't here because an intent that shows search results in the app can't be a tool.
//
// Apple allows an app 40 tools, and more fail the build, so a new one has to take another's place. Where Siri uses the
// tools it no longer hears the App Shortcuts' phrases, so whatever those do has to be here. Left out: `SetCrossfadeIntent`,
// `SetEqualiserIntent`, `SetStreamingQualityIntent`, `StopDJIntent`, and `ShuffleMusicIntent`, which `PlayMixIntent` covers.
#if canImport(AppIntents, _version: 301.2.12.2)
    @available(iOS 27.3, macOS 27.3, *)
    extension ContinueWatchingIntent: ToolIntent {}

    @available(iOS 27.3, macOS 27.3, *)
    extension PlayMediaIntent: ToolIntent {}

    @available(iOS 27.3, macOS 27.3, *)
    extension OpenMediaIntent: ToolIntent {}

    #if os(iOS)
        @available(iOS 27.3, macOS 27.3, *)
        extension ContinueListeningIntent: ToolIntent {}

        @available(iOS 27.3, macOS 27.3, *)
        extension KeepMomentIntent: ToolIntent {}

        @available(iOS 27.3, macOS 27.3, *)
        extension PlayBookIntent: ToolIntent {}

        @available(iOS 27.3, macOS 27.3, *)
        extension AddBookmarkIntent: ToolIntent {}

        @available(iOS 27.3, macOS 27.3, *)
        extension GoToChapterIntent: ToolIntent {}

        @available(iOS 27.3, macOS 27.3, *)
        extension BookTimeLeftIntent: ToolIntent {}

        @available(iOS 27.3, macOS 27.3, *)
        extension MarkBookFinishedIntent: ToolIntent {}

        @available(iOS 27.3, macOS 27.3, *)
        extension PlayMusicIntent: ToolIntent {}

        @available(iOS 27.3, macOS 27.3, *)
        extension PlayMixIntent: ToolIntent {}

        @available(iOS 27.3, macOS 27.3, *)
        extension StartRadioIntent: ToolIntent {}

        @available(iOS 27.3, macOS 27.3, *)
        extension QueueMusicIntent: ToolIntent {}

        @available(iOS 27.3, macOS 27.3, *)
        extension SetShuffleIntent: ToolIntent {}

        @available(iOS 27.3, macOS 27.3, *)
        extension SetRepeatIntent: ToolIntent {}

        @available(iOS 27.3, macOS 27.3, *)
        extension FavouriteMusicIntent: ToolIntent {}

        @available(iOS 27.3, macOS 27.3, *)
        extension AddToPlaylistIntent: ToolIntent {}

        @available(iOS 27.3, macOS 27.3, *)
        extension CreatePlaylistIntent: ToolIntent {}

        @available(iOS 27.3, macOS 27.3, *)
        extension StartJamIntent: ToolIntent {}

        @available(iOS 27.3, macOS 27.3, *)
        extension EndJamIntent: ToolIntent {}

        @available(iOS 27.3, macOS 27.3, *)
        extension OpenSectionIntent: ToolIntent {}

        @available(iOS 27.3, macOS 27.3, *)
        extension OpenMusicIntent: ToolIntent {}

        @available(iOS 27.3, macOS 27.3, *)
        extension OpenBookIntent: ToolIntent {}

        @available(iOS 27.3, macOS 27.3, *)
        extension PlayPauseIntent: ToolIntent {}

        @available(iOS 27.3, macOS 27.3, *)
        extension NextIntent: ToolIntent {}

        @available(iOS 27.3, macOS 27.3, *)
        extension PreviousIntent: ToolIntent {}

        @available(iOS 27.3, macOS 27.3, *)
        extension SkipTimeIntent: ToolIntent {}

        @available(iOS 27.3, macOS 27.3, *)
        extension SetSpeedIntent: ToolIntent {}

        @available(iOS 27.3, macOS 27.3, *)
        extension SetSleepTimerIntent: ToolIntent {}

        @available(iOS 27.3, macOS 27.3, *)
        extension WhatsPlayingIntent: ToolIntent {}

        @available(iOS 27.3, macOS 27.3, *)
        extension RequestTitleIntent: ToolIntent {}

        @available(iOS 27.3, macOS 27.3, *)
        extension ChangeSettingIntent: ToolIntent {}

        @available(iOS 27.3, macOS 27.3, *)
        extension PlaySomethingIntent: ToolIntent {}

        @available(iOS 27.3, macOS 27.3, *)
        extension GetContinueWatchingIntent: ToolIntent {}

        @available(iOS 27.3, macOS 27.3, *)
        extension MarkWatchedIntent: ToolIntent {}

        @available(iOS 27.3, macOS 27.3, *)
        extension FavouriteMediaIntent: ToolIntent {}

        @available(iOS 27.3, macOS 27.3, *)
        extension DownloadMediaIntent: ToolIntent {}

        @available(iOS 27.3, macOS 27.3, *)
        extension DownloadMusicIntent: ToolIntent {}

        @available(iOS 27.3, macOS 27.3, *)
        extension DownloadBookIntent: ToolIntent {}
    #endif
#endif
