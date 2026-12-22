import JellyfinAPI
import Nuke
import NukeUI
import SerafinCore
import SerafinDesign
import SerafinPlayback
import SwiftUI

extension EnvironmentValues {
    /// The signed-in library, for the Music and Books tabs. Nil in previews.
    @Entry var audioLibrary: LibraryRepository? = nil
}

extension EnvironmentValues {
    /// The music library the Music tab is browsing, or nil for all of them.
    @Entry var musicViewID: String? = nil
}

extension EnvironmentValues {
    /// Whether the navigation stack around a view keeps ``Route``s, as the Home, Library and Search tabs do, so a
    /// music or book screen goes onto it as ``Route/audio(_:)``.
    @Entry var audioRoutesAsRoutes = false
}

/// A link to a music or book screen that works in any tab: the Music and Books tabs push the screen itself, the
/// others push it wrapped in their own kind of route.
struct AudioLink<Label: View>: View {
    let route: AudioRoute
    let label: Label
    @Environment(\.audioRoutesAsRoutes) private var asRoute

    init(_ route: AudioRoute, @ViewBuilder label: () -> Label) {
        self.route = route
        self.label = label()
    }

    var body: some View {
        #if os(iOS)
            if AudioCardMenu.hasMenu(route) {
                link.contextMenu { AudioCardMenu(route: route) }
            } else {
                link
            }
        #else
            link
        #endif
    }

    @ViewBuilder private var link: some View {
        if asRoute {
            NavigationLink(value: Route.audio(route)) { label }
        } else {
            NavigationLink(value: route) { label }
        }
    }
}

/// A screen in the Music or Books tab.
enum AudioRoute: Hashable {
    case album(BaseItemDto)
    case artist(BaseItemDto)
    case book(Audiobook)
    case musicSection(MusicSection)
    case genre(BaseItemDto)
    case playlist(BaseItemDto)
    case mix(MusicMix)
    case musicSearch
    case imports
    case bookSeries(BookSeries)
    case importDetail(PlaylistImport)
    /// An artist not in the library, from the music Lidarr knows of.
    case remoteArtist(MusicArtist)
}

/// The lists the Music tab's home links to.
/// A playlist of audiobooks, such as a series, as the books it holds in its order.
struct BookSeries: Hashable, Identifiable {
    let id: String
    let name: String
    let books: [Audiobook]

    /// The series in `playlists` that hold at least one of `books`, each with its books in playlist order.
    static func make(from playlists: [(playlist: BaseItemDto, partIDs: [String])], books: [Audiobook]) -> [BookSeries] {
        var bookOfPart: [String: Audiobook] = [:]
        for book in books {
            for part in book.parts { if let id = part.id { bookOfPart[id] = book } }
        }
        return playlists.compactMap { entry in
            var seen = Set<String>()
            let ordered = entry.partIDs.compactMap { bookOfPart[$0] }.filter { seen.insert($0.id).inserted }
            guard let id = entry.playlist.id, !ordered.isEmpty else { return nil }
            return BookSeries(id: id, name: entry.playlist.name ?? "", books: ordered)
        }
    }
}

enum MusicSection: Hashable {
    case albums, artists, songs, genres, playlists, favourites, downloaded
    /// The albums, newest first, from the home's New in Your Library.
    case newAlbums

    /// The sections with a chip on the Music home, the ones opened most first.
    static let chips: [MusicSection] = [.playlists, .favourites, .albums, .artists, .songs, .genres, .downloaded]

    var title: String {
        switch self {
        case .albums: String(localized: "Albums", bundle: .module, comment: "Music section.")
        case .artists: String(localized: "Artists", bundle: .module, comment: "Music section.")
        case .songs: String(localized: "Songs", bundle: .module, comment: "Music section.")
        case .genres: String(localized: "Genres", bundle: .module, comment: "Music section.")
        case .playlists: String(localized: "Playlists", bundle: .module, comment: "Music section.")
        case .favourites: String(localized: "Favourites", bundle: .module, comment: "Music section.")
        case .downloaded: String(localized: "Downloaded", bundle: .module, comment: "Music section.")
        case .newAlbums: String(localized: "New in Your Library", bundle: .module, comment: "Home row.")
        }
    }

    var symbol: String {
        switch self {
        case .albums: "square.stack"
        case .artists: "music.mic"
        case .songs: "music.note"
        case .genres: "guitars"
        case .playlists: "music.note.list"
        case .favourites: "heart"
        case .downloaded: "arrow.down.circle"
        case .newAlbums: "sparkles"
        }
    }
}

extension MusicSearchScope {
    var title: String {
        switch self {
        case .all: String(localized: "All", bundle: .module, comment: "Search scope.")
        case .artists: String(localized: "Artists", bundle: .module, comment: "Music section.")
        case .albums: String(localized: "Albums", bundle: .module, comment: "Music section.")
        case .songs: String(localized: "Songs", bundle: .module, comment: "Music section.")
        case .playlists: String(localized: "Playlists", bundle: .module, comment: "Music section.")
        }
    }
}

/// How a cover that isn't square, such as a book's, sits in its square place. Covers near enough to square fill it.
///
/// Only a book's cover has a shape of its own. Music's is always a square, as it is on the Lock Screen and in the car, so
/// a picture of another shape, such as a video's thumbnail, is cropped to its middle.
enum CoverShape {
    /// Whole, over a blurred preview of itself that fills the square, so rows and grids stay even.
    case square
    /// Whole and in its own shape, with nothing around it, for the big cover in the player.
    case own
    /// Cropped to fill the square: music, a backdrop, or a person's photo.
    case filled

    /// The shape for `item`, whose view asked for this one.
    func fitting(_ item: BaseItemDto?) -> CoverShape {
        switch item?.type {
        case .audioBook, .book: self
        default: .filled
        }
    }

    /// Whether a picture this wide for its height is shown whole rather than cropped to the square. A few per cent off
    /// square is a scan's rough edge, which is better trimmed than framed.
    func showsWhole(aspectRatio: CGFloat) -> Bool {
        self != .filled && !(0.92...1.09).contains(aspectRatio)
    }
}

/// An album's cover, a book's, or a song's album's, in a square, loaded through the shared pipeline. Never stretched,
/// and never another item's: a new item starts from its own preview rather than the last one's picture.
struct AudioCover: View {
    let item: BaseItemDto?
    var cornerRadius: CGFloat = 10
    var symbol = "music.note"
    /// A fixed width in pixels to load the cover at, instead of the view's own, so views of the same item share one
    /// download, as the player's do.
    var pixels: CGFloat? = nil
    var shape = CoverShape.square
    @Environment(\.artwork) private var artwork
    @Environment(\.displayScale) private var scale
    @State private var width: CGFloat = 0

    /// Books keep their covers' shape, and music fills the square.
    private var fitting: CoverShape { isBook ? shape : shape.fitting(item) }
    /// A library can file a book as plain audio, so the view's symbol counts as well as the item's type.
    private var isBook: Bool { symbol == "book.closed" }

    var body: some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let artwork, let item, width > 0,
                    let request = artwork.request(
                        .poster, of: item, width: pixels ?? width, scale: pixels == nil ? scale : 1)
                {
                    LazyImage(request: request) { state in
                        if let trimmed = state.imageContainer?.image.withoutBars(of: item, isBook: isBook) {
                            trimmed.resizable().scaledToFill()
                        } else if let image = state.image {
                            picture(image, size: state.imageContainer?.image.size ?? .zero, of: item)
                        } else if let blurred = BlurHash.image(.poster, of: item) {
                            // The server's blurred preview stands in until the cover arrives.
                            Image(decorative: blurred, scale: 1).resizable().scaledToFill()
                        } else {
                            placeholder
                        }
                    }
                    .pipeline(artwork.pipeline)
                    // Another picture is another view, so the last one can't show for even a moment.
                    .id(Artwork.pictureID(.poster, of: item))
                } else {
                    placeholder
                }
            }
            .clipShape(.rect(cornerRadius: cornerRadius, style: .continuous))
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .accessibilityHidden(true)
    }

    /// The loaded cover in its proportions.
    @ViewBuilder private func picture(_ image: Image, size: CGSize, of item: BaseItemDto) -> some View {
        if size.height > 0, fitting.showsWhole(aspectRatio: size.width / size.height) {
            let whole = image.resizable().scaledToFit()
            if fitting == .own {
                whole.clipShape(.rect(cornerRadius: cornerRadius, style: .continuous))
            } else {
                whole.background {
                    // The tiny preview rather than a live blur, which would slow a long list.
                    Group {
                        if let blurred = BlurHash.image(.poster, of: item) {
                            Image(decorative: blurred, scale: 1).resizable()
                        } else {
                            Rectangle().fill(.surface)
                        }
                    }
                    .frame(width: width, height: width)
                }
            }
        } else {
            image.resizable().scaledToFill()
        }
    }

    private var placeholder: some View {
        Rectangle()
            .fill(.surface)
            .overlay {
                Image(systemName: symbol)
                    .font(.largeTitle)
                    .foregroundStyle(.secondary)
            }
    }
}

extension PlatformImage {
    /// The square cover in this picture of `item` when the file has plain bars around it, or nil when it has none.
    /// A tall book's cover is left as it is: a plain band at its top and bottom is its design.
    fileprivate func withoutBars(of item: BaseItemDto, isBook: Bool = false) -> Image? {
        #if canImport(UIKit)
            guard item.type != .musicArtist, imageOrientation == .up, let cgImage else { return nil }
            if isBook || item.type == .audioBook || item.type == .book, size.height > size.width { return nil }
            return CoverTrim.trimmed(cgImage, id: Artwork.pictureID(.poster, of: item))
                .map { Image(decorative: $0, scale: 1) }
        #else
            return nil
        #endif
    }
}

/// The cover of what's playing, as a SwiftUI image, for the mini player, with which picture it is.
struct NowPlayingThumbnail {
    let id: String
    let image: Image

    /// Loads a small cover for `item`, or gives nil when it has none or can't load.
    @MainActor static func load(_ item: BaseItemDto, artwork: Artwork?) async -> NowPlayingThumbnail? {
        guard let artwork, let id = Artwork.pictureID(.poster, of: item),
            let request = artwork.request(.poster, of: item, width: Artwork.nowPlayingPixels, scale: 1),
            let image = try? await artwork.pipeline.image(for: request)
        else { return nil }
        #if canImport(UIKit)
            return NowPlayingThumbnail(id: id, image: image.withoutBars(of: item) ?? Image(uiImage: image))
        #else
            return NowPlayingThumbnail(id: id, image: Image(nsImage: image))
        #endif
    }

    /// Loads the next song's cover while the connection is spare, so it's there when the song changes.
    @MainActor static func loadAhead(_ item: BaseItemDto, artwork: Artwork?) {
        guard let artwork, let id = Artwork.pictureID(.poster, of: item),
            let request = artwork.request(
                .poster, of: item, width: Artwork.nowPlayingPixels, scale: 1, allowsConstrainedNetwork: false)
        else { return }
        LoadScheduler.shared.schedule(.next, key: "next-cover-\(id)") { await artwork.prefetch([request]) }
    }
}

/// Formats lengths and positions for the audio screens.
enum AudioTime {
    /// A clock position: 3:07, or 1:03:07 past an hour.
    static func clock(_ duration: Duration) -> String {
        let seconds = max(0, Int(duration.components.seconds))
        let (h, m, s) = (seconds / 3600, seconds % 3600 / 60, seconds % 60)
        return h > 0
            ? String(format: "%d:%02d:%02d", h, m, s)
            : String(format: "%d:%02d", m, s)
    }

    /// A length in words: 4 hr 12 min, or 12 min.
    static func length(_ duration: Duration) -> String {
        duration.formatted(.units(allowed: [.hours, .minutes], width: .abbreviated, maximumUnitCount: 2))
    }

    /// A length from Jellyfin's ticks.
    static func length(ticks: Int?) -> String? {
        guard let ticks, ticks > 0 else { return nil }
        return length(Ticks.duration(ticks))
    }
}

/// The message for an audio failure.
extension AudioFailure {
    var message: String {
        switch self {
        case .unplayable:
            String(localized: "This can't be played.", bundle: .module, comment: "Audio player failure.")
        case .streamFailed:
            String(
                localized: "The server couldn't stream this. Try again in a moment.", bundle: .module,
                comment: "Audio player failure.")
        }
    }
}

/// A chapter's title, or its number when the file names none.
extension AudioChapter {
    var displayTitle: String {
        title ?? String(localized: "Chapter \(id + 1)", bundle: .module, comment: "A chapter without a name.")
    }
}

/// What a screen shows while it loads or when it couldn't.
enum Loadable<Value> {
    case loading
    case loaded(Value)
    case failed(String)

    var isFailed: Bool {
        if case .failed = self { return true }
        return false
    }

    var isLoaded: Bool {
        if case .loaded = self { return true }
        return false
    }

    /// What went wrong, if the load failed.
    var failureMessage: String? {
        if case .failed(let message) = self { return message }
        return nil
    }
}

/// The view for an empty or failed load.
struct AudioUnavailable: View {
    let title: String
    let symbol: String
    let message: String?
    var retry: (() -> Void)?

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: symbol)
        } description: {
            if let message { Text(message) }
        } actions: {
            if let retry {
                Button(String(localized: "Try Again", bundle: .module, comment: "Button that loads again."), action: retry)
                    .buttonStyle(.glass)
            }
        }
    }
}
