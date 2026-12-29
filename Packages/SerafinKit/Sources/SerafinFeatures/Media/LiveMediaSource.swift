import JellyfinAPI
import SerafinCore
import SerafinDesign

/// The signed-in user's library on their server.
struct LiveMediaSource: MediaSource {
    /// The most cast and crew a detail screen lists.
    static let castLimit = 24

    let library: LibraryRepository
    /// The account's downloads, whose pages show from what was saved with them when the server can't be reached. Nil
    /// for none.
    var downloads: DownloadCenter?

    func home() async throws -> HomeContent {
        HomeContent(try await library.home())
    }

    func savedHome() async -> HomeContent? {
        await library.savedHome().map(HomeContent.init)
    }

    func nextToWatch() async throws -> [MediaItem] {
        async let resume = library.resume()
        async let nextUp = library.nextUp()
        return MediaItem.from(try await resume + nextUp)
    }

    func playable(ofSeries id: String) async throws -> MediaItem? {
        if let next = MediaItem.from(try await library.nextUp(limit: 1, series: id)).first {
            return next
        }
        // Nothing is next before a show is started or once it's watched through, so Play starts the first episode of
        // its first season, not of its Specials, which the server lists first.
        let seasons = ShowSeason.ordered(try await library.seasons(series: id).compactMap(ShowSeason.init))
        guard let first = seasons.first else { return nil }
        return MediaItem.from(try await library.episodes(series: id, season: first.id)).first
    }

    func item(_ id: String) async throws -> MediaItem {
        guard let item = MediaItem(try await library.item(id: id)) else { throw SerafinError.notFound }
        return item
    }

    func libraries() async throws -> [MediaLibrary] {
        try await library.userViews().compactMap(MediaLibrary.init(view:))
    }

    func canRefreshMetadata() async -> Bool {
        (try? await library.isAdministrator()) ?? false
    }

    func refreshMetadata(of item: MediaItem) async throws {
        try await library.refreshMetadata(of: item.id)
    }

    func page(of scope: GridScope, options: GridOptions, start: Int, limit: Int) async throws -> MediaPage {
        let page = try await library.items(Self.query(for: scope, options: options), start: start, limit: limit)
        return MediaPage(items: page.items.map(MediaItem.init), total: page.total)
    }

    func filters(in scope: GridScope) async throws -> LibraryFilters {
        guard case .library(let mediaLibrary) = scope else { return LibraryFilters(genres: [], years: []) }
        return try await library.filters(in: mediaLibrary.id, types: mediaLibrary.kind.itemTypes)
    }

    func count(in scope: GridScope, options: GridOptions, before name: String) async throws -> Int {
        try await library.count(Self.query(for: scope, options: options), before: name)
    }

    func genres() async throws -> [Genre] {
        try await library.genres().compactMap(Genre.init)
    }

    /// What the server lists for a grid.
    static func query(for scope: GridScope, options: GridOptions) -> LibraryQuery {
        var query = LibraryQuery(
            parentID: nil,
            types: [.movie, .series],
            sort: options.sort,
            ascending: options.ascending,
            unplayedOnly: options.unplayedOnly,
            favouritesOnly: options.favouritesOnly,
            genres: options.genre.map { [$0] } ?? [],
            years: options.year.map { [$0] } ?? []
        )
        switch scope {
        case .library(let mediaLibrary):
            query.parentID = mediaLibrary.id
            query.types = mediaLibrary.kind.itemTypes
        case .genre(let genre):
            query.genres = [genre.name]
        case .collections:
            query.types = [.boxSet]
        case .collection(let id, _):
            query.parentID = id
        case .shortcut:
            break
        case .person(let person):
            query.personIDs = person.personID.map { [$0] } ?? []
        }
        return query
    }

    func details(of id: String) async throws -> ItemDetails {
        let source = try await library.item(id: id)
        guard let item = MediaItem(source) else { throw SerafinError.notFound }
        var details = ItemDetails(item: item, cast: cast(of: source), playable: item)
        details.information = ItemInformation.columns(for: source, card: item.card)
        details.badges = MediaBadges.badges(for: source)
        if item.card.kind == .movie || item.card.kind == .episode {
            details.chapters = Chapter.chapters(of: source)
        }
        switch item.card.kind {
        case .series:
            async let seasons = library.seasons(series: id)
            async let similar = library.similar(to: id)
            async let next = library.nextUp(limit: 1, series: id)
            details.seasons = ShowSeason.ordered(try await seasons.compactMap(ShowSeason.init))
            // Next Up for one show includes an episode part way through, which Play resumes.
            let playable = MediaItem.from((try? await next) ?? []).first
            // The page opens on that episode's season. Nothing is next before a show is started or once it's watched
            // through, so Play starts it from the first episode of the first season.
            let opening =
                playable.flatMap { episode in details.seasons.first { $0.id == episode.source?.seasonID } }
                ?? details.seasons.first
            if let opening {
                let episodes = MediaItem.from((try? await library.episodes(series: id, season: opening.id)) ?? [])
                details.openingSeasonID = opening.id
                details.openingEpisodes = episodes
                // The season's copy of the episode lists its streams, which the badges come from.
                details.playable =
                    playable.map { next in episodes.first { $0.id == next.id } ?? next } ?? episodes.first
            } else {
                details.playable = playable
            }
            details.badges = details.playable?.source.map(MediaBadges.badges(for:)) ?? []
            // Similar titles load alongside, so the opening season's episodes don't wait for them.
            details.similar = MediaItem.from((try? await similar) ?? [])
        case .episode:
            if let seriesID = source.seriesID, let seasonID = source.seasonID {
                let episodes = (try? await library.episodes(series: seriesID, season: seasonID)) ?? []
                details.seasonEpisodes = MediaItem.from(episodes).filter { $0.id != id }
            }
        case .movie, .season:
            details.similar = MediaItem.from((try? await library.similar(to: id)) ?? [])
        case .collection:
            break
        }
        return details
    }

    func savedDetails(of id: String) async -> ItemDetails? {
        await downloads?.savedDetails(of: id)
    }

    func episodes(inSeason seasonID: String, of seriesID: String) async throws -> [MediaItem] {
        MediaItem.from(try await library.episodes(series: seriesID, season: seasonID))
    }

    func search(_ term: String) async throws -> MediaSearchResults {
        Self.results(try await library.find(term))
    }

    func search(exactly term: String) async throws -> MediaSearchResults {
        Self.results(try await library.find(term, exactly: true))
    }

    func searchNow(_ term: String) async -> MediaSearchResults? {
        await library.findNow(term).map(Self.results)
    }

    func prepareSearch() async -> Bool {
        await library.prepareSearch()
    }

    /// What the library found, as the search screen shows it.
    static func results(_ findings: LibraryFindings) -> MediaSearchResults {
        MediaSearchResults(
            movies: MediaItem.from(findings.video.movies),
            shows: MediaItem.from(findings.video.series),
            episodes: MediaItem.from(findings.video.episodes),
            people: findings.video.people.compactMap(Self.person),
            collections: MediaItem.from(findings.video.collections),
            music: findings.music,
            books: findings.books,
            correction: findings.correction,
            // Something to watch goes first when it matches as well as a song does.
            leadsWithMusic: findings.bestMusic > findings.bestVideo + 0.1 && findings.bestMusic >= findings.bestBook,
            leadsWithBooks: findings.bestBook > findings.bestVideo + 0.1
        )
    }

    func suggestions() async throws -> [MediaItem] {
        // Half what suits the user, half chance, so there's always something they wouldn't have been given.
        let limit = 12
        let picked = MediaItem.from(await library.suggestedTitles()).prefix(limit / 2)
        let others = MediaItem.from(try await library.suggestions(limit: limit))
        let ids = Set(picked.map(\.id))
        return Array((picked + others.filter { !ids.contains($0.id) }).prefix(limit))
    }

    func suggestedForYou() async -> [MediaItem] {
        MediaItem.from(await library.suggestedTitles())
    }

    func refreshSuggestedForYou(force: Bool) async -> Bool {
        await library.refreshSuggestedTitles(force: force)
    }

    /// A person the search found, as a card that opens their page.
    static func person(_ item: BaseItemDto) -> CastMember? {
        guard let id = item.id, let name = item.name, !name.isEmpty else { return nil }
        let source = BaseItemPerson(id: id, name: name, primaryImageTag: item.imageTags?["Primary"])
        return CastMember(id: id, name: name, role: nil, source: source)
    }

    /// Marks `item` played or not on the server, and keeps what the server then has with its download, if it has one.
    /// An item shown from what was saved with its download, as with no server, is marked on the device, and the mark
    /// reaches the server once it answers.
    func setPlayed(_ isPlayed: Bool, for item: MediaItem) async throws {
        if item.isSaved, let downloads {
            try await downloads.setPlayed(isPlayed, ofSaved: item)
            return
        }
        let userData: UserItemDataDto
        if isPlayed {
            userData = try await library.markPlayed(id: item.id)
        } else {
            userData = try await library.markUnplayed(id: item.id)
        }
        await downloads?.keepServerPlayback(userData, of: item.id)
    }

    func setFavourite(_ isFavourite: Bool, for item: MediaItem) async throws {
        try await library.setFavourite(id: item.id, on: isFavourite)
    }

    func refresh() async {
        await library.clearCache()
    }

    private func cast(of item: BaseItemDto) -> [CastMember] {
        (item.people ?? []).prefix(Self.castLimit).enumerated().compactMap { index, person in
            guard let name = person.name, !name.isEmpty else { return nil }
            let role = person.role.flatMap { $0.isEmpty ? nil : $0 } ?? person.type.flatMap(Self.job)
            return CastMember(id: "\(index)-\(person.id ?? name)", name: name, role: role, source: person)
        }
    }

    /// The name of a crew member's job, for crew without a role of their own.
    private static func job(_ kind: PersonKind) -> String? {
        switch kind {
        case .director:
            String(localized: "Director", bundle: .module, comment: "A crew member's job on a detail screen.")
        case .writer:
            String(localized: "Writer", bundle: .module, comment: "A crew member's job on a detail screen.")
        case .producer:
            String(localized: "Producer", bundle: .module, comment: "A crew member's job on a detail screen.")
        case .composer:
            String(localized: "Composer", bundle: .module, comment: "A crew member's job on a detail screen.")
        default:
            nil
        }
    }
}

extension ShowSeason {
    /// A season from the server, or nil when it has no ID.
    init?(_ season: BaseItemDto) {
        guard let item = MediaItem(season) else { return nil }
        self.init(
            item: item,
            number: season.indexNumber,
            episodeCount: season.childCount,
            hasBackdrop: season.backdropImageTags?.first.map { !$0.isEmpty } ?? false,
            hasPoster: season.imageTags?[ImageType.primary.rawValue].map { !$0.isEmpty } ?? false
        )
    }
}

extension HomeContent {
    /// Home's rows from what the server sent, leaving out kinds of library and item Fakeflix doesn't show. Latest in
    /// Movies comes first, then Latest in Shows.
    init(_ snapshot: HomeSnapshot) {
        let libraries = MediaLibrary.ordered(snapshot.libraries.compactMap(MediaLibrary.init(view:)))
        self.init(
            continueWatching: MediaItem.from(snapshot.resume),
            nextUp: MediaItem.from(snapshot.nextUp),
            latest: libraries.map { LatestRow(library: $0, items: MediaItem.latest(snapshot.latest[$0.id] ?? [])) },
            date: snapshot.date
        )
    }
}
