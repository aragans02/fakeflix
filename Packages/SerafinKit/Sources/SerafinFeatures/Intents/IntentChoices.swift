import AppIntents
import Foundation
import SerafinPlayback

/// On, off, or the other way from now.
public enum SwitchChoice: String, AppEnum {
    case on, off, toggle

    public static let typeDisplayRepresentation: TypeDisplayRepresentation = "On or Off"
    public static let caseDisplayRepresentations: [SwitchChoice: DisplayRepresentation] = [
        .on: "On",
        .off: "Off",
        .toggle: "Toggle",
    ]

    /// What something that is `current` becomes.
    func value(from current: Bool) -> Bool {
        switch self {
        case .on: true
        case .off: false
        case .toggle: !current
        }
    }
}

/// What Play or Pause does.
public enum PlayPauseChoice: String, AppEnum {
    case play, pause, toggle

    public static let typeDisplayRepresentation: TypeDisplayRepresentation = "Play or Pause"
    public static let caseDisplayRepresentations: [PlayPauseChoice: DisplayRepresentation] = [
        .play: "Play",
        .pause: "Pause",
        .toggle: "Play or Pause",
    ]
}

/// Which way to move through what's playing.
public enum DirectionChoice: String, AppEnum {
    case forward, back

    public static let typeDisplayRepresentation: TypeDisplayRepresentation = "Direction"
    public static let caseDisplayRepresentations: [DirectionChoice: DisplayRepresentation] = [
        .forward: "Forward",
        .back: "Back",
    ]
}

/// The music Fakeflix puts together itself.
public enum MixChoice: String, AppEnum {
    case shuffle, dj, onRepeat, favourites, recentlyAdded, recentlyPlayed, downloaded

    public static let typeDisplayRepresentation: TypeDisplayRepresentation = "Mix"
    public static let caseDisplayRepresentations: [MixChoice: DisplayRepresentation] = [
        .shuffle: DisplayRepresentation(title: "My Music", synonyms: ["All My Music", "My Songs", "My Library"]),
        .dj: DisplayRepresentation(title: "The DJ", synonyms: ["DJ", "My DJ"]),
        .onRepeat: DisplayRepresentation(title: "On Repeat", synonyms: ["My On Repeat", "My Most Played"]),
        .favourites: DisplayRepresentation(
            title: "My Favourites", synonyms: ["My Favorites", "My Liked Songs", "My Favourite Songs"]),
        .recentlyAdded: DisplayRepresentation(title: "New Music", synonyms: ["My Newest Music", "Recently Added"]),
        .recentlyPlayed: DisplayRepresentation(
            title: "Recently Played", synonyms: ["What I Played Last", "My Recent Songs"]),
        .downloaded: DisplayRepresentation(
            title: "My Downloads", synonyms: ["My Downloaded Music", "Downloaded Songs"]),
    ]
}

/// Where songs go in the queue.
public enum QueuePlaceChoice: String, AppEnum {
    case next, last

    public static let typeDisplayRepresentation: TypeDisplayRepresentation = "Place in the Queue"
    public static let caseDisplayRepresentations: [QueuePlaceChoice: DisplayRepresentation] = [
        .next: "Next",
        .last: "Last",
    ]
}

/// What happens at the end of the queue.
public enum RepeatChoice: String, AppEnum {
    case off, all, one

    public static let typeDisplayRepresentation: TypeDisplayRepresentation = "Repeat"
    public static let caseDisplayRepresentations: [RepeatChoice: DisplayRepresentation] = [
        .off: "Off",
        .all: "All Songs",
        .one: "One Song",
    ]

    var mode: AudioRepeat {
        switch self {
        case .off: .off
        case .all: .all
        case .one: .one
        }
    }
}

/// The equaliser's presets, and off.
public enum EqualiserChoice: String, AppEnum {
    case off, flat, bassBooster, bassReducer, trebleBooster, trebleReducer, vocalBooster, spokenWord, acoustic
    case electronic, hipHop, pop, rock, loudness

    public static let typeDisplayRepresentation: TypeDisplayRepresentation = "Equaliser Preset"
    public static let caseDisplayRepresentations: [EqualiserChoice: DisplayRepresentation] = [
        .off: "Off",
        .flat: "Flat",
        .bassBooster: "Bass Booster",
        .bassReducer: "Bass Reducer",
        .trebleBooster: "Treble Booster",
        .trebleReducer: "Treble Reducer",
        .vocalBooster: "Vocal Booster",
        .spokenWord: "Spoken Word",
        .acoustic: "Acoustic",
        .electronic: "Electronic",
        .hipHop: "Hip-Hop",
        .pop: "Pop",
        .rock: "Rock",
        .loudness: "Loudness",
    ]
}

/// How long until the sleep timer pauses.
public enum SleepTimerChoice: String, AppEnum {
    case fiveMinutes, tenMinutes, fifteenMinutes, thirtyMinutes, fortyFiveMinutes, oneHour, chapterEnd, off

    public static let typeDisplayRepresentation: TypeDisplayRepresentation = "Sleep Timer"
    public static let caseDisplayRepresentations: [SleepTimerChoice: DisplayRepresentation] = [
        .fiveMinutes: DisplayRepresentation(title: "5 Minutes", synonyms: ["Five Minutes"]),
        .tenMinutes: DisplayRepresentation(title: "10 Minutes", synonyms: ["Ten Minutes"]),
        .fifteenMinutes: DisplayRepresentation(title: "15 Minutes", synonyms: ["Fifteen Minutes"]),
        .thirtyMinutes: DisplayRepresentation(title: "30 Minutes", synonyms: ["Thirty Minutes", "Half an Hour"]),
        .fortyFiveMinutes: DisplayRepresentation(title: "45 Minutes", synonyms: ["Forty-Five Minutes"]),
        .oneHour: DisplayRepresentation(title: "1 Hour", synonyms: ["One Hour", "An Hour", "60 Minutes"]),
        .chapterEnd: DisplayRepresentation(
            title: "The End of the Chapter", synonyms: ["End of Chapter", "This Chapter"]),
        .off: "Off",
    ]

    /// The minutes, or nil for the chapter's end and off.
    var minutes: Int? {
        switch self {
        case .fiveMinutes: 5
        case .tenMinutes: 10
        case .fifteenMinutes: 15
        case .thirtyMinutes: 30
        case .fortyFiveMinutes: 45
        case .oneHour: 60
        case .chapterEnd, .off: nil
        }
    }
}

/// What Play Something picks from.
public enum SurpriseChoice: String, AppEnum {
    case anything, movie, show

    public static let typeDisplayRepresentation: TypeDisplayRepresentation = "Movie or Show"
    public static let caseDisplayRepresentations: [SurpriseChoice: DisplayRepresentation] = [
        .anything: "Movie or Show",
        .movie: "Movie",
        .show: "Show",
    ]
}

/// A part of the app that Siri and Shortcuts can open.
public enum AppSection: String, AppEnum {
    case home, library, music, books, search, downloads, settings
    case favourites, unwatched, playlists, albums, artists, songs, genres, favouriteSongs

    public static let typeDisplayRepresentation: TypeDisplayRepresentation = "Part of Fakeflix"
    public static let caseDisplayRepresentations: [AppSection: DisplayRepresentation] = [
        .home: DisplayRepresentation(title: "Home", synonyms: ["The Home Tab"]),
        .library: DisplayRepresentation(title: "Library", synonyms: ["My Library"]),
        .music: DisplayRepresentation(title: "Music", synonyms: ["My Music"]),
        .books: DisplayRepresentation(title: "Books", synonyms: ["Audiobooks", "My Audiobooks", "My Books"]),
        .search: "Search",
        .downloads: DisplayRepresentation(title: "Downloads", synonyms: ["My Downloads"]),
        .settings: "Settings",
        .favourites: DisplayRepresentation(
            title: "Favourite Movies and Shows", synonyms: ["Favorite Movies and Shows", "Favourites", "Favorites"]),
        .unwatched: DisplayRepresentation(title: "Unwatched Movies and Shows", synonyms: ["Unwatched"]),
        .playlists: DisplayRepresentation(title: "Playlists", synonyms: ["My Playlists"]),
        .albums: DisplayRepresentation(title: "Albums", synonyms: ["My Albums"]),
        .artists: DisplayRepresentation(title: "Artists", synonyms: ["My Artists"]),
        .songs: DisplayRepresentation(title: "Songs", synonyms: ["My Songs"]),
        .genres: "Music Genres",
        .favouriteSongs: DisplayRepresentation(
            title: "Favourite Music", synonyms: ["Favorite Music", "Favourite Songs", "Liked Songs"]),
    ]
}

/// The network a streaming quality is for.
public enum NetworkChoice: String, AppEnum {
    case wifi, cellular

    public static let typeDisplayRepresentation: TypeDisplayRepresentation = "Network"
    public static let caseDisplayRepresentations: [NetworkChoice: DisplayRepresentation] = [
        .wifi: "Wi-Fi",
        .cellular: DisplayRepresentation(title: "Mobile Data", synonyms: ["Cellular"]),
    ]
}

/// A cap on how much data video streams use.
public enum StreamingQualityChoice: String, AppEnum {
    case maximum, mbps40, mbps20, mbps12, mbps8, mbps4, mbps2

    public static let typeDisplayRepresentation: TypeDisplayRepresentation = "Streaming Quality"
    public static let caseDisplayRepresentations: [StreamingQualityChoice: DisplayRepresentation] = [
        .maximum: DisplayRepresentation(title: "Maximum", synonyms: ["Best", "Highest", "Original"]),
        .mbps40: "40 Mbps",
        .mbps20: "20 Mbps",
        .mbps12: "12 Mbps",
        .mbps8: "8 Mbps",
        .mbps4: "4 Mbps",
        .mbps2: DisplayRepresentation(title: "2 Mbps", synonyms: ["Lowest", "Data Saver"]),
    ]

    var quality: PlaybackQuality {
        switch self {
        case .maximum: .maximum
        case .mbps40: .mbps40
        case .mbps20: .mbps20
        case .mbps12: .mbps12
        case .mbps8: .mbps8
        case .mbps4: .mbps4
        case .mbps2: .mbps2
        }
    }
}

/// A switch in Fakeflix's settings.
public enum SettingChoice: String, AppEnum {
    case smartDownloads, cellularDownloads, djVoice, equaliser, pictureInPicture, skipIntros, skipRecaps
    case skipPreviews, skipAds, wholeBookScrubber, keepScreenOn

    public static let typeDisplayRepresentation: TypeDisplayRepresentation = "Setting"
    public static let caseDisplayRepresentations: [SettingChoice: DisplayRepresentation] = [
        .smartDownloads: "Smart Downloads",
        .cellularDownloads: DisplayRepresentation(
            title: "Download over Cellular", synonyms: ["Download on Mobile Data"]),
        .djVoice: "DJ Voice",
        .equaliser: DisplayRepresentation(title: "Equaliser", synonyms: ["Equalizer", "EQ"]),
        .pictureInPicture: "Minimize to Picture in Picture",
        .skipIntros: DisplayRepresentation(title: "Skip Intros", synonyms: ["Skip Intros Automatically"]),
        .skipRecaps: "Skip Recaps",
        .skipPreviews: "Skip Previews",
        .skipAds: "Skip Ads",
        .wholeBookScrubber: "Whole-Book Scrubber",
        .keepScreenOn: DisplayRepresentation(
            title: "Keep Screen On for Books", synonyms: ["Keep Screen On"]),
    ]

    /// Where the switch is saved, or nil for the equaliser, which keeps its own.
    @MainActor var key: String? {
        switch self {
        case .smartDownloads: "smartDownloads"
        case .cellularDownloads: DownloadCenter.cellularKey
        case .djVoice: "uk.aragan.fakeflix.dj.voice"
        case .equaliser: nil
        case .pictureInPicture: PlaybackCoordinator.minimizesToPictureInPictureKey
        case .skipIntros: AutomaticSkips.key(for: .intro)
        case .skipRecaps: AutomaticSkips.key(for: .recap)
        case .skipPreviews: AutomaticSkips.key(for: .preview)
        case .skipAds: AutomaticSkips.key(for: .advert)
        case .wholeBookScrubber: BookPreferences.wholeBookScrubberKey
        case .keepScreenOn: BookPreferences.keepAwakeKey
        }
    }

    /// Whether it's on until the user says otherwise.
    var isOnByDefault: Bool {
        switch self {
        case .smartDownloads, .djVoice, .pictureInPicture: true
        case .cellularDownloads, .equaliser, .skipIntros, .skipRecaps, .skipPreviews, .skipAds, .wholeBookScrubber,
            .keepScreenOn:
            false
        }
    }
}
