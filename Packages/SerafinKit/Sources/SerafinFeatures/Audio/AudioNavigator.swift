import JellyfinAPI
import Observation
import SerafinCore

/// Opens a music screen from outside the Music tab's own pages: from the player, or from a song's menu in any tab.
/// The app switches to the Music tab, which pushes the screen.
@Observable @MainActor final class AudioNavigator {
    static let shared = AudioNavigator()

    /// The screen waiting for the Music tab to push it.
    private(set) var pending: AudioRoute?
    /// Goes up with each screen asked for, for switching to the Music tab whether or not it has taken the screen yet.
    private(set) var requests = 0
    /// The book waiting for the Books tab to push its page.
    private(set) var pendingBook: Audiobook?

    /// Leaves a book for the Books tab to push once it shows.
    func open(_ book: Audiobook) {
        pendingBook = book
    }

    /// Hands the waiting book over, once.
    func takeBook() -> Audiobook? {
        defer { pendingBook = nil }
        return pendingBook
    }

    func open(_ route: AudioRoute) {
        pending = route
        requests += 1
    }

    /// Hands the waiting screen over, once.
    func take() -> AudioRoute? {
        defer { pending = nil }
        return pending
    }
}

extension AudioRoute {
    /// The album `song` is on, or nil when the server doesn't say.
    static func album(of song: BaseItemDto) -> AudioRoute? {
        guard let id = song.albumID else { return nil }
        var album = BaseItemDto(id: id, name: song.album, type: .musicAlbum)
        album.albumArtist = song.albumArtist
        album.albumArtists = song.albumArtists
        album.imageTags = song.albumPrimaryImageTag.map { ["Primary": $0] }
        return .album(album)
    }

    /// The first artist of `song`, its own rather than its album's, which on a compilation is "Various Artists". Nil
    /// when the server doesn't say.
    static func artist(of song: BaseItemDto) -> AudioRoute? {
        guard let artist = song.artistItems?.first ?? song.albumArtists?.first, let id = artist.id else { return nil }
        return .artist(BaseItemDto(id: id, name: artist.name ?? song.albumArtist, type: .musicArtist))
    }
}
