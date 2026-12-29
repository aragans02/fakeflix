import JellyfinAPI
import SerafinCore
import SerafinDesign
import SwiftUI

/// What the home screen shows.
struct HomeContent: Sendable {
    /// The newest items of one library, shown as a row of posters.
    struct LatestRow: Identifiable, Sendable {
        let library: MediaLibrary
        let items: [MediaItem]
        var id: String { library.id }
    }

    /// Started movies and episodes, most recent first.
    var continueWatching: [MediaItem]
    /// The next episode of each show the user is part way through.
    var nextUp: [MediaItem]
    /// The newest items in each library.
    var latest: [LatestRow]
    /// When the server sent these rows.
    var date = Date.now

    /// Whether every row is empty, which shows the empty state.
    var isEmpty: Bool {
        continueWatching.isEmpty && nextUp.isEmpty && latest.allSatisfy(\.items.isEmpty)
    }
}

/// How a library grid is sorted and filtered.
struct GridOptions: Hashable, Sendable {
    /// The order.
    var sort = LibraryQuery.Sort.name
    /// Whether the order runs A to Z, oldest first or lowest first.
    var ascending = true
    /// Whether to show only items the user hasn't watched.
    var unplayedOnly = false
    /// Whether to show only favourites.
    var favouritesOnly = false
    /// The one genre to show, or nil for all.
    var genre: String?
    /// The one year to show, or nil for all.
    var year: Int?

    /// Whether any filter is on, which changes what the empty state says.
    var isFiltered: Bool {
        unplayedOnly || favouritesOnly || genre != nil || year != nil
    }
}

/// One page of a grid.
struct MediaPage: Sendable {
    /// The page's items, in order. An item Fakeflix can't show leaves a gap, so every later position stays true.
    let items: [MediaItem?]
    /// How many items the whole grid has.
    let total: Int
}

/// A genre of the user's movies and shows.
struct Genre: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    /// How many movies and shows have the genre, when the server says.
    let count: Int?
}

/// What a grid lists.
enum GridScope: Hashable, Sendable {
    /// One library's movies or shows.
    case library(MediaLibrary)
    /// The movies and shows in one genre, from every library.
    case genre(Genre)
    /// Every collection on the server.
    case collections
    /// The movies and shows in one collection.
    case collection(id: String, title: String)
    /// Every movie and show filtered one way, such as the favourites, from a row on the Library tab.
    case shortcut(LibraryShortcut)
    /// The movies and shows a person is in or worked on, from search or a cast row.
    case person(CastMember)

    /// The grid's title.
    var title: String {
        switch self {
        case .library(let library): library.name
        case .genre(let genre): genre.name
        case .collections:
            String(localized: "Collections", bundle: .module, comment: "Collections, as a heading or a label.")
        case .collection(_, let title): title
        case .shortcut(let shortcut): shortcut.title
        case .person(let person): person.name
        }
    }

    /// Whether the grid offers the filter and sort chips. A collection's own order is the point of it, and the
    /// list of collections is browsed by name.
    var offersChips: Bool {
        switch self {
        case .library, .genre, .shortcut: true
        case .collections, .collection, .person: false
        }
    }

    /// Whether the grid offers the Unwatched chip: not where it lists only unwatched titles already.
    var offersUnwatchedChip: Bool {
        offersChips && !initialOptions.unplayedOnly
    }

    /// Whether the grid offers the Favourites chip: not where it lists only favourites already.
    var offersFavouritesChip: Bool {
        offersChips && !initialOptions.favouritesOnly
    }

    /// The order the grid starts in: a collection in release order, a shortcut its own way, everything else by
    /// name.
    var initialOptions: GridOptions {
        switch self {
        case .collection: GridOptions(sort: .premiereDate, ascending: true)
        case .shortcut(let shortcut): shortcut.options
        // Newest work first, as filmographies read.
        case .person: GridOptions(sort: .premiereDate, ascending: false)
        case .library, .genre, .collections: GridOptions()
        }
    }
}

/// A way into every movie and show at once, from a row on the Library tab. Recently added titles are a sort in
/// every grid instead.
enum LibraryShortcut: String, CaseIterable, Hashable, Sendable {
    /// Favourites, by name.
    case favourites
    /// Everything not yet watched, by name.
    case unwatched

    /// The grid's title and the Library tab row's.
    var title: String {
        switch self {
        case .favourites:
            String(
                localized: "Favorites", bundle: .module,
                comment: "Favorites: the library filter chip, and the Library tab's row and grid.")
        case .unwatched:
            String(
                localized: "Unwatched", bundle: .module,
                comment: "Unwatched: the library filter chip, and the Library tab's row and grid.")
        }
    }

    /// The grid's starting sort and filters.
    var options: GridOptions {
        switch self {
        case .favourites: GridOptions(favouritesOnly: true)
        case .unwatched: GridOptions(unplayedOnly: true)
        }
    }
}

/// A cast or crew member on a detail screen.
struct CastMember: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let role: String?
    /// The server's person, for their photo. Nil for the samples.
    let source: BaseItemPerson?

    /// The person's ID on the server, for their page, or nil when the server didn't give one. A sample's own ID
    /// stands in for it.
    var personID: String? {
        guard let source else { return id }
        return source.id.flatMap { $0.isEmpty ? nil : $0 }
    }
}

/// One of a show's seasons, as its page's season menu lists it.
struct ShowSeason: Identifiable, Hashable, Sendable {
    /// The season, for its name and artwork.
    let item: MediaItem
    /// The season's number: 1 for the first, 0 for Specials, or nil when the server doesn't say.
    let number: Int?
    /// How many episodes it has, when the server says.
    let episodeCount: Int?
    /// Whether the season has a backdrop of its own, rather than only its show's.
    let hasBackdrop: Bool
    /// Whether the season has a poster of its own.
    let hasPoster: Bool

    var id: String { item.id }

    /// The season's name, such as "Season 2" or "Specials".
    var title: String { item.card.title }

    /// Whether these are the show's Specials, which aren't one of its seasons and come last.
    var isSpecials: Bool { number == 0 }

    /// The seasons in the order the menu lists them: numbered seasons in the server's order, then Specials, which the
    /// server lists first.
    static func ordered(_ seasons: [ShowSeason]) -> [ShowSeason] {
        seasons.filter { !$0.isSpecials } + seasons.filter(\.isSpecials)
    }

    /// Which of the season's pictures the hero shows once the season is picked, or nil to keep the show's: the
    /// season's backdrop, or on a compact width, where a poster fills the hero well, its poster.
    func heroRole(isCompact: Bool) -> ImageRole? {
        if hasBackdrop { return .backdrop }
        if isCompact, hasPoster { return .poster }
        return nil
    }
}

/// Everything a detail screen shows about a movie, show or episode.
struct ItemDetails: Sendable {
    /// The item itself.
    var item: MediaItem
    /// Its cast and crew, in the server's order.
    var cast: [CastMember] = []
    /// A show's seasons, in the order its season menu lists them, Specials last.
    var seasons: [ShowSeason] = []
    /// The season a show's page opens on: the one holding the episode Play starts.
    var openingSeasonID: String?
    /// The episodes of the season a show's page opens on, in order. The page loads other seasons' as they're picked.
    var openingEpisodes: [MediaItem] = []
    /// The other episodes of an episode's season.
    var seasonEpisodes: [MediaItem] = []
    /// Titles like this one.
    var similar: [MediaItem] = []
    /// What Play starts: the item itself, or for a show, the episode to watch next.
    var playable: MediaItem?
    /// The facts listed under Information.
    var information: [InformationColumns.Column] = []
    /// The media badges under the hero's details, such as 4K and Dolby Atmos.
    var badges: [String] = []
    /// A movie's or an episode's chapters.
    var chapters: [Chapter] = []
}

/// Search matches, grouped the way the results screen shows them.
struct MediaSearchResults: Sendable {
    var movies: [MediaItem] = []
    var shows: [MediaItem] = []
    var episodes: [MediaItem] = []
    var people: [CastMember] = []
    var collections: [MediaItem] = []
    /// Artists, albums, songs and playlists together, the closest first.
    var music: [BaseItemDto] = []
    var books: [Audiobook] = []
    /// The search as it was probably meant, when nothing matches it as typed.
    var correction: String?
    /// Whether music matches better than anything to watch or read, and so comes first.
    var leadsWithMusic = false
    /// Whether a book matches better than anything to watch.
    var leadsWithBooks = false

    var isEmpty: Bool { hasNothingToWatch && music.isEmpty && books.isEmpty }

    /// Whether no film, show, episode, person or collection matches.
    var hasNothingToWatch: Bool {
        movies.isEmpty && shows.isEmpty && episodes.isEmpty && people.isEmpty && collections.isEmpty
    }

    /// The names of what was found, for predicting what's being typed.
    var names: [String] {
        let watch = (shows + movies + collections).map(\.card.title) + people.map(\.name)
        let read = books.flatMap { [$0.title, $0.author].compactMap(\.self) }
        let listen = music.flatMap { [$0.name, $0.albumArtist].compactMap(\.self) }
        return (leadsWithMusic ? listen + watch : watch + listen) + read + episodes.map(\.card.title)
    }
}

/// Where the screens get their media: the signed-in library in the app, the built-in samples in previews.
protocol MediaSource: Sendable {
    /// Continue Watching, Next Up and the newest items in each library.
    func home() async throws -> HomeContent
    /// The rows ``home()`` last returned, kept on the device for when the server can't be reached, or nil when there
    /// are none.
    func savedHome() async -> HomeContent?
    /// What to watch next, as Home lists it: started movies and episodes, most recent first, then the next episode of
    /// each show in progress.
    func nextToWatch() async throws -> [MediaItem]
    /// The episode a show's Play button starts: the one in progress or next, or the first when the show hasn't been
    /// started or has been watched through. Nil for a show with no episodes.
    func playable(ofSeries id: String) async throws -> MediaItem?
    /// One movie, show or episode.
    func item(_ id: String) async throws -> MediaItem
    /// The user's movie and TV libraries.
    func libraries() async throws -> [MediaLibrary]
    /// One page of a grid.
    func page(of scope: GridScope, options: GridOptions, start: Int, limit: Int) async throws -> MediaPage
    /// The genres and years in a grid, for its filter menus. Only a library's grid has them.
    func filters(in scope: GridScope) async throws -> LibraryFilters
    /// How many items in a grid sort before `name`, for the letter index. Names compare as the server's lowercase
    /// sort names, which drop leading articles.
    func count(in scope: GridScope, options: GridOptions, before name: String) async throws -> Int
    /// The genres of the user's movies and shows, in alphabetical order.
    func genres() async throws -> [Genre]
    /// Everything a detail screen shows about an item.
    func details(of id: String) async throws -> ItemDetails
    /// What a downloaded movie's or episode's page shows with no server, from what was saved with the download, or nil
    /// when it isn't downloaded.
    func savedDetails(of id: String) async -> ItemDetails?
    /// The episodes of one of a show's seasons, in order.
    func episodes(inSeason seasonID: String, of seriesID: String) async throws -> [MediaItem]
    /// Movies, shows, episodes, people and collections matching `term`.
    func search(_ term: String) async throws -> MediaSearchResults
    /// What matches `term` just as it's typed, for when the user turns a correction down.
    func search(exactly term: String) async throws -> MediaSearchResults
    /// What's known on the device to match `term`, at once and without asking the server, or nil when nothing is
    /// known yet.
    func searchNow(_ term: String) async -> MediaSearchResults?
    /// Gets the library ready to search on the device, and returns whether anything new became searchable.
    func prepareSearch() async -> Bool
    /// A few movies and shows the user hasn't watched, for the search tab to suggest before anything is typed.
    func suggestions() async throws -> [MediaItem]
    /// Movies and shows picked for the user from what they watch and when, kept on the device, or none while too little
    /// is known.
    func suggestedForYou() async -> [MediaItem]
    /// Picks them again if it's time to, or if `force` is true, as after something was watched. Returns whether they
    /// changed.
    func refreshSuggestedForYou(force: Bool) async -> Bool
    /// Whether the signed-in user may ask the server to refresh an item's metadata, which administrators can.
    func canRefreshMetadata() async -> Bool
    /// Asks the server to look up an item's metadata again.
    func refreshMetadata(of item: MediaItem) async throws
    /// Marks an item played or not: on the server, or for an item shown from what was saved with its download, on the
    /// device until the server answers.
    func setPlayed(_ isPlayed: Bool, for item: MediaItem) async throws
    /// Adds an item to the favourites or takes it out.
    func setFavourite(_ isFavourite: Bool, for item: MediaItem) async throws
    /// Forgets cached answers, so the next loads are fresh. Pull to refresh calls this.
    func refresh() async
}

extension MediaSource {
    func search(exactly term: String) async throws -> MediaSearchResults { try await search(term) }
    func searchNow(_ term: String) async -> MediaSearchResults? { nil }
    func prepareSearch() async -> Bool { false }
    func suggestedForYou() async -> [MediaItem] { [] }
    func refreshSuggestedForYou(force: Bool) async -> Bool { false }
}

extension EnvironmentValues {
    /// Where screens get their media: the built-in samples, until the app passes the signed-in library.
    @Entry var media: any MediaSource = SampleMediaSource()
    /// Loads artwork from the server. Nil with the samples, which draw generated art.
    @Entry var artwork: Artwork? = nil
}

extension MediaLibrary {
    /// A library from the server's list, or nil for kinds Fakeflix doesn't show.
    init?(view: BaseItemDto) {
        guard let id = view.id else { return nil }
        let kind: Kind
        switch view.collectionType {
        case .movies: kind = .movies
        case .tvshows: kind = .shows
        case nil: kind = .mixed
        default: return nil
        }
        self.init(id: id, name: view.name ?? "", kind: kind, items: [])
    }
}

extension MediaLibrary {
    /// Libraries in the order Home and the Library tab list their rows: movies first, then shows, then libraries of
    /// both, each kind in the server's order.
    static func ordered(_ libraries: [MediaLibrary]) -> [MediaLibrary] {
        libraries.enumerated()
            .sorted { ($0.element.kind.homeOrder, $0.offset) < ($1.element.kind.homeOrder, $1.offset) }
            .map(\.element)
    }
}

extension MediaLibrary.Kind {
    /// Where a library's rows go on Home and the Library tab: movies first, then shows, then libraries of both.
    var homeOrder: Int {
        switch self {
        case .movies: 0
        case .shows: 1
        case .mixed: 2
        }
    }

    /// The kinds of item a grid of this library lists.
    var itemTypes: [BaseItemKind] {
        switch self {
        case .movies: [.movie]
        case .shows: [.series]
        case .mixed: [.movie, .series]
        }
    }

    /// The symbol for the library in lists.
    var systemImage: String {
        switch self {
        case .movies: "film"
        case .shows: "tv"
        case .mixed: "film.stack"
        }
    }
}
