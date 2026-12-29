import Foundation
import JellyfinAPI
import Synchronization

/// One signed-in user's library on one server: everything Home, Library, Search and the detail screens show.
///
/// Each call is one request, except ``home()``. Reads are answered from a short-lived cache when the same request was
/// made recently, so going back to a screen is instant, and the same read made while it's on its way waits for its
/// answer rather than asking again. Marking an item played or favourite empties the cache, since it changes what Home
/// shows, and a read already on its way then doesn't keep its answer, which may be from before the change.
///
/// Lists ask only for the fields cards need. ``item(id:)`` returns everything a detail screen shows.
///
/// The last Home the server sent is also kept on the device, so Home can show it when the server can't be reached.
public actor LibraryRepository {
    /// How long a read is answered from the cache before the server is asked again.
    public static let defaultCacheLifetime: Duration = .seconds(60)

    /// The fields lists ask for beyond Jellyfin's defaults.
    static let cardFields: [ItemFields] = [.primaryImageAspectRatio, .overview]
    /// The image types lists ask for, one of each.
    static let cardImages: [ImageType] = [.primary, .backdrop, .thumb, .logo]
    /// The kinds of library Fakeflix shows. A library without a kind holds a mix of movies and shows.
    static let supportedCollections: Set<CollectionType?> = [.movies, .tvshows, nil]

    /// The user the library belongs to.
    public nonisolated let userID: String

    let client: JellyfinClient
    private let errors: ServerErrors
    private var cache: ResponseCache
    /// Goes up whenever the cache is emptied, so a read that started before then doesn't keep its answer.
    private var cacheGeneration = 0
    /// The reads on their way, by cache key.
    private var reads: [String: SharedRead] = [:]
    /// Where this account's last Home is kept, or nil to keep none.
    private let homeSnapshots: HomeSnapshotStore.Slot?
    /// Where answers are kept between launches, or nil to keep none.
    private let disk: DiskResponseCache?
    /// The keys being fetched again behind an answer already shown.
    private var refreshing: Set<String> = []
    /// The library's names, ready to search on the device. See ``prepareSearch(musicOnly:)``.
    var searchShelves: [SearchShelf.Kind: SearchShelf] = [:]
    /// The shelves being read.
    var searchBuilds: [SearchShelf.Kind: Task<Void, Never>] = [:]

    init(
        client: JellyfinClient,
        userID: String,
        errors: ServerErrors,
        cacheLifetime: Duration = LibraryRepository.defaultCacheLifetime,
        homeSnapshots: HomeSnapshotStore.Slot? = nil,
        responsesDirectory: URL? = nil
    ) {
        self.client = client
        self.userID = userID
        self.errors = errors
        self.cache = ResponseCache(lifetime: cacheLifetime)
        self.homeSnapshots = homeSnapshots
        self.disk = responsesDirectory.map { DiskResponseCache(directory: $0) }
    }

    // MARK: - Home

    /// Everything Home shows, asked of the server now, and kept on the device for ``savedHome()``.
    ///
    /// One library's newest items failing to load leaves that library's row empty. The whole call fails only when the
    /// libraries, Continue Watching or Next Up do, and then the Home kept before stays.
    public func home() async throws -> HomeSnapshot {
        async let resume = resume()
        async let nextUp = nextUp()
        let libraries = try await userViews()
        let latest = await withTaskGroup(of: (String, [BaseItemDto]).self) { group in
            for id in libraries.compactMap(\.id) {
                group.addTask { (id, (try? await self.latest(in: id)) ?? []) }
            }
            var rows: [String: [BaseItemDto]] = [:]
            for await (id, items) in group {
                rows[id] = items
            }
            return rows
        }
        let snapshot = HomeSnapshot(
            date: .now, libraries: libraries, resume: try await resume, nextUp: try await nextUp, latest: latest)
        // A cancelled load may have lost rows on the way, so it doesn't replace the Home kept before.
        try Task.checkCancellation()
        await homeSnapshots?.save(snapshot)
        return snapshot
    }

    /// The last Home the server sent this account, kept on the device, or nil when there's none.
    public func savedHome() async -> HomeSnapshot? {
        await homeSnapshots?.load()
    }

    /// The user's movie and TV libraries, in the server's order. Music, books, photos and other kinds of library are
    /// left out.
    public func userViews() async throws -> [BaseItemDto] {
        let request = Paths.getUserViews(parameters: Paths.GetUserViewsParameters(userID: userID))
        let result = try await cached(request.url, request.query) { try await self.client.send(request).value }
        return (result.items ?? []).filter { Self.supportedCollections.contains($0.collectionType) }
    }

    /// Movies and episodes the user has started and not finished, most recent first.
    public func resume(limit: Int = 20) async throws -> [BaseItemDto] {
        var parameters = Paths.GetResumeItemsParameters(userID: userID, limit: limit)
        parameters.fields = Self.cardFields
        parameters.mediaTypes = [.video]
        parameters.enableUserData = true
        parameters.imageTypeLimit = 1
        parameters.enableImageTypes = Self.cardImages
        let request = Paths.getResumeItems(parameters: parameters)
        return try await cached(request.url, request.query) { try await self.client.send(request).value }.items ?? []
    }

    /// The next episode to watch in each show the user is part way through. Episodes already started are in
    /// ``resume(limit:)`` instead.
    ///
    /// - Parameters:
    ///   - limit: The most episodes to return.
    ///   - seriesID: One show to ask about, for its Play button. The answer then includes an episode the user has
    ///     started, since Play resumes it.
    public func nextUp(limit: Int = 20, series seriesID: String? = nil) async throws -> [BaseItemDto] {
        var parameters = Paths.GetNextUpParameters(userID: userID, limit: limit)
        parameters.seriesID = seriesID
        parameters.fields = Self.cardFields
        parameters.imageTypeLimit = 1
        parameters.enableImageTypes = Self.cardImages
        parameters.enableUserData = true
        parameters.enableResumable = seriesID != nil
        let request = Paths.getNextUp(parameters: parameters)
        return try await cached(request.url, request.query) { try await self.client.send(request).value }.items ?? []
    }

    /// The newest additions to a library, with new episodes grouped under their show, and when each was added.
    ///
    /// - Parameters:
    ///   - viewID: The library, from ``userViews()``.
    ///   - limit: The most items to return.
    public func latest(in viewID: String, limit: Int = 16) async throws -> [BaseItemDto] {
        var parameters = Paths.GetLatestMediaParameters(userID: userID, parentID: viewID)
        // When each was added, and for a show or season when an episode last was, so Home's hero can pick the
        // newest across libraries.
        parameters.fields = Self.cardFields + [.dateCreated, .dateLastMediaAdded]
        parameters.imageTypeLimit = 1
        parameters.enableImageTypes = Self.cardImages
        parameters.enableUserData = true
        parameters.limit = limit
        parameters.isGroupItems = true
        let request = Paths.getLatestMedia(parameters: parameters)
        return try await cached(request.url, request.query) { try await self.client.send(request).value }
    }

    // MARK: - Browsing

    /// One page of a library grid.
    ///
    /// - Parameters:
    ///   - query: What to list, in what order, with which filters.
    ///   - start: The position of the first item to return.
    ///   - limit: The most items to return.
    public func items(_ query: LibraryQuery, start: Int = 0, limit: Int = 60) async throws -> ItemPage {
        var parameters = Self.parameters(for: query, userID: userID)
        parameters.startIndex = start
        parameters.limit = limit
        parameters.fields = Self.cardFields
        parameters.enableUserData = true
        parameters.imageTypeLimit = 1
        parameters.enableImageTypes = Self.cardImages
        let request = Paths.getItems(parameters: parameters)
        let result = try await cached(request.url, request.query) { try await self.client.send(request).value }
        let items = result.items ?? []
        return ItemPage(items: items, start: result.startIndex ?? start, total: result.totalRecordCount ?? items.count)
    }

    /// How many items of a grid sort before `name`, which is where a grid sorted by name reaches it. The server
    /// compares sort names, which are lowercase and drop leading articles, so "The General" counts under G.
    ///
    /// - Parameters:
    ///   - query: The grid, with its filters.
    ///   - name: The name to count up to, such as "m".
    public func count(_ query: LibraryQuery, before name: String) async throws -> Int {
        var parameters = Self.parameters(for: query, userID: userID)
        parameters.nameLessThan = name
        parameters.limit = 0
        let request = Paths.getItems(parameters: parameters)
        let result = try await cached(request.url, request.query) { try await self.client.send(request).value }
        return result.totalRecordCount ?? 0
    }

    /// The genres of the user's movies and shows, in alphabetical order, with how many of each there are.
    ///
    /// - Parameter types: The kinds of item whose genres to list.
    public func genres(of types: [BaseItemKind] = [.movie, .series]) async throws -> [BaseItemDto] {
        var parameters = Paths.GetGenresParameters()
        parameters.userID = userID
        parameters.includeItemTypes = types
        parameters.fields = [.itemCounts]
        parameters.sortBy = [.sortName]
        parameters.sortOrder = [.ascending]
        parameters.enableTotalRecordCount = false
        let request = Paths.getGenres(parameters: parameters)
        return try await cached(request.url, request.query) { try await self.client.send(request).value }.items ?? []
    }

    /// The genres and years of a library's items, for the grid's filter menus.
    ///
    /// - Parameters:
    ///   - viewID: The library, from ``userViews()``.
    ///   - types: The kinds of item the grid lists.
    public func filters(in viewID: String, types: [BaseItemKind]) async throws -> LibraryFilters {
        var parameters = Paths.GetQueryFiltersLegacyParameters(userID: userID, parentID: viewID)
        parameters.includeItemTypes = types
        let request = Paths.getQueryFiltersLegacy(parameters: parameters)
        let result = try await cached(request.url, request.query) { try await self.client.send(request).value }
        let genres = Set(result.genres ?? []).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        return LibraryFilters(genres: genres, years: Set(result.years ?? []).sorted(by: >))
    }

    /// Everything about one item, for its detail screen.
    ///
    /// - Throws: ``SerafinError/notFound`` when the item is no longer on the server, or when `id` isn't an ID
    ///   Jellyfin would issue, as from a doctored shortcut.
    public func item(id: String) async throws -> BaseItemDto {
        guard ItemID.isPlain(id) else { throw SerafinError.notFound }
        let request = Paths.getItem(itemID: id, userID: userID)
        return try await cached(request.url, request.query, statuses: [404: .notFound]) {
            try await self.client.send(request).value
        }
    }

    /// Loads the details of several items in one request, and keeps each as ``item(id:)`` would, so their screens open
    /// at once. One round trip for the lot, rather than one each, which matters most over the remote connection.
    /// Items whose details are already fresh are left out.
    public func prefetchItems(ids: [String]) async {
        let wanted = ids.filter { id in
            guard ItemID.isPlain(id) else { return false }
            let request = Paths.getItem(itemID: id, userID: userID)
            return (cache.value(for: ResponseCache.key(request.url, request.query)) as BaseItemDto?) == nil
        }
        guard !wanted.isEmpty else { return }
        var parameters = Paths.GetItemsParameters(userID: userID)
        parameters.ids = wanted
        parameters.fields = ItemFields.allCases
        parameters.enableUserData = true
        let generation = cacheGeneration
        guard let items = try? await client.send(Paths.getItems(parameters: parameters)).value.items,
            generation == cacheGeneration
        else { return }
        for item in items {
            guard let id = item.id else { continue }
            let request = Paths.getItem(itemID: id, userID: userID)
            let key = ResponseCache.key(request.url, request.query)
            cache.store(item, for: key)
            disk?.store(item, for: key)
        }
    }

    /// A show's seasons, in the server's order, which puts Specials first, with how many episodes each has.
    public func seasons(series seriesID: String) async throws -> [BaseItemDto] {
        var parameters = Paths.GetSeasonsParameters(userID: userID)
        parameters.fields = Self.cardFields + [.childCount]
        parameters.imageTypeLimit = 1
        parameters.enableImageTypes = Self.cardImages
        parameters.enableUserData = true
        let request = Paths.getSeasons(seriesID: seriesID, parameters: parameters)
        return try await cached(request.url, request.query, statuses: [404: .notFound]) {
            try await self.client.send(request).value
        }.items ?? []
    }

    /// The episodes of one season of a show, in order, with their streams for the media badges.
    public func episodes(series seriesID: String, season seasonID: String) async throws -> [BaseItemDto] {
        var parameters = Paths.GetEpisodesParameters(userID: userID)
        parameters.seasonID = seasonID
        parameters.fields = Self.cardFields + [.mediaStreams]
        parameters.imageTypeLimit = 1
        parameters.enableImageTypes = Self.cardImages
        parameters.enableUserData = true
        let request = Paths.getEpisodes(seriesID: seriesID, parameters: parameters)
        return try await cached(request.url, request.query, statuses: [404: .notFound]) {
            try await self.client.send(request).value
        }.items ?? []
    }

    /// A show's episodes that have a file on the server, in the server's order, with what their cards and downloads
    /// need: one season's, or every season's from one episode on. Episodes the server knows only from their metadata,
    /// as one missing or yet to air, are left out.
    ///
    /// - Parameters:
    ///   - seriesID: The show.
    ///   - seasonID: The season, or nil for every season, in the server's order, which puts Specials first.
    ///   - startID: The episode to start at, or nil for the first.
    ///   - limit: The most episodes to return, or nil for all of them.
    public func availableEpisodes(
        series seriesID: String,
        season seasonID: String? = nil,
        from startID: String? = nil,
        limit: Int? = nil
    ) async throws -> [BaseItemDto] {
        var parameters = Paths.GetEpisodesParameters(userID: userID)
        parameters.seasonID = seasonID
        parameters.startItemID = startID
        parameters.isMissing = false
        parameters.limit = limit
        parameters.fields = Self.cardFields
        parameters.imageTypeLimit = 1
        parameters.enableImageTypes = Self.cardImages
        parameters.enableUserData = true
        let request = Paths.getEpisodes(seriesID: seriesID, parameters: parameters)
        return try await cached(request.url, request.query, statuses: [404: .notFound]) {
            try await self.client.send(request).value
        }.items ?? []
    }

    /// Titles like the item, for the row at the bottom of its detail screen.
    public func similar(to itemID: String, limit: Int = 12) async throws -> [BaseItemDto] {
        var parameters = Paths.GetSimilarItemsParameters(userID: userID, limit: limit)
        parameters.fields = Self.cardFields
        let request = Paths.getSimilarItems(itemID: itemID, parameters: parameters)
        return try await cached(request.url, request.query) { try await self.client.send(request).value }.items ?? []
    }

    /// Movies, shows, episodes, people and collections whose names match `term`, grouped by kind, closest names
    /// first. An empty term finds nothing without asking the server.
    ///
    /// - Parameters:
    ///   - term: What the user typed.
    ///   - limit: The most results of each kind.
    public func search(term: String, limit: Int = 24) async throws -> SearchResults {
        let term = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return .none }
        async let movies = search(term, kind: .movie, limit: limit)
        async let series = search(term, kind: .series, limit: limit)
        async let episodes = search(term, kind: .episode, limit: limit)
        async let people = searchPeople(term, limit: limit)
        async let collections = search(term, kind: .boxSet, limit: limit)
        return try await SearchResults(
            movies: movies, series: series, episodes: episodes, people: people, collections: collections)
    }

    /// Movies and shows the user hasn't watched, picked at random by the server, for the search tab to suggest
    /// before anything is typed. When fewer than `limit` are unwatched, watched ones fill the rest, so a library
    /// the user has mostly seen still fills the screen. The pick stays the same until the cache is cleared, as by
    /// pull to refresh.
    public func suggestions(limit: Int = 12) async throws -> [BaseItemDto] {
        let unwatched = try await randomTitles(limit: limit, unwatchedOnly: true)
        guard unwatched.count < limit else { return unwatched }
        let picked = Set(unwatched.compactMap(\.id))
        let others = try await randomTitles(limit: limit, unwatchedOnly: false).filter {
            $0.id.map { !picked.contains($0) } ?? false
        }
        return unwatched + others.prefix(limit - unwatched.count)
    }

    /// Up to `limit` movies and shows in random order, only unwatched ones if `unwatchedOnly`.
    private func randomTitles(limit: Int, unwatchedOnly: Bool) async throws -> [BaseItemDto] {
        var parameters = Paths.GetItemsParameters(userID: userID)
        parameters.includeItemTypes = [.movie, .series]
        parameters.isRecursive = true
        if unwatchedOnly {
            parameters.filters = [.isUnplayed]
        }
        parameters.sortBy = [.random]
        parameters.limit = limit
        parameters.fields = Self.cardFields
        parameters.enableUserData = true
        parameters.imageTypeLimit = 1
        parameters.enableImageTypes = Self.cardImages
        let request = Paths.getItems(parameters: parameters)
        return try await cached(request.url, request.query) { try await self.client.send(request).value }.items ?? []
    }

    // MARK: - Played and favourites

    /// Marks an item played, and returns the user's data for it as the server now has it.
    @discardableResult
    public func markPlayed(id: String) async throws -> UserItemDataDto {
        let request = Paths.markPlayedItem(itemID: id, userID: userID)
        return try await changing { try await client.send(request).value }
    }

    /// Marks an item not played, and returns the user's data for it as the server now has it.
    @discardableResult
    public func markUnplayed(id: String) async throws -> UserItemDataDto {
        let request = Paths.markUnplayedItem(itemID: id, userID: userID)
        return try await changing { try await client.send(request).value }
    }

    /// Adds an item to the user's favourites or takes it out, and returns the user's data for it as the server now
    /// has it.
    @discardableResult
    public func setFavourite(id: String, on isFavourite: Bool) async throws -> UserItemDataDto {
        let request =
            isFavourite
            ? Paths.markFavoriteItem(itemID: id, userID: userID)
            : Paths.unmarkFavoriteItem(itemID: id, userID: userID)
        return try await changing { try await client.send(request).value }
    }

    /// Marks every cached answer as no longer fresh, so the next reads show it and ask the server behind it.
    public func clearCache() {
        emptyCache()
    }

    // MARK: - The signed-in user

    /// The tag of the signed-in user's profile picture, or nil when they haven't set one.
    public func profileImageTag() async throws -> String? {
        try await currentUser().imageTag
    }

    /// Whether the signed-in user administers the server, which lets them refresh an item's metadata.
    public func isAdministrator() async throws -> Bool {
        try await currentUser().isAdministrator
    }

    /// Whether the server's policy for the signed-in user allows downloading. A server that doesn't say allows it,
    /// as Jellyfin does by default; its download endpoint has the last word either way.
    public func canDownload() async throws -> Bool {
        try await currentUser().canDownload
    }

    /// What the server's policy lets the signed-in user have converted, for downloads the server converts. A switch
    /// the server doesn't send is on, as Jellyfin has it by default.
    public func conversionPermissions() async throws -> ConversionPermissions {
        try await currentUser().conversion
    }

    /// The things Fakeflix reads about the signed-in user.
    private struct CurrentUser: Sendable {
        let imageTag: String?
        let isAdministrator: Bool
        let canDownload: Bool
        let conversion: ConversionPermissions
    }

    /// Reads the user's picture tag, role, and download and conversion permissions from the server's answer directly,
    /// so a server that leaves out a field the SDK's user model requires, such as one of the policy's switches, doesn't
    /// hide any.
    private func currentUser() async throws -> CurrentUser {
        let request = Paths.getCurrentUser
        return try await cached(request.url, request.query) {
            let data = try await self.client.data(for: request).value
            guard case .object(let user)? = try? JSONDecoder().decode(AnyJSON.self, from: data) else {
                throw SerafinError.unexpectedResponse(status: nil)
            }
            var imageTag: String?
            if case .string(let tag)? = user["PrimaryImageTag"] { imageTag = tag }
            var isAdministrator = false
            var canDownload = true
            var conversion = ConversionPermissions.all
            if case .object(let policy)? = user["Policy"] {
                if case .bool(let admin)? = policy["IsAdministrator"] { isAdministrator = admin }
                if case .bool(let allowed)? = policy["EnableContentDownloading"] { canDownload = allowed }
                if case .bool(let allowed)? = policy["EnablePlaybackRemuxing"] { conversion.remuxing = allowed }
                if case .bool(let allowed)? = policy["EnableVideoPlaybackTranscoding"] {
                    conversion.videoTranscoding = allowed
                }
                if case .bool(let allowed)? = policy["EnableAudioPlaybackTranscoding"] {
                    conversion.audioTranscoding = allowed
                }
            }
            return CurrentUser(
                imageTag: imageTag, isAdministrator: isAdministrator, canDownload: canDownload, conversion: conversion)
        }
    }

    // MARK: - Detail extras

    /// Asks the server to look up an item's metadata again, as the Jellyfin dashboard's Refresh Metadata does,
    /// without replacing what an administrator has edited. Administrators only.
    public func refreshMetadata(of id: String) async throws {
        guard ItemID.isPlain(id) else { throw SerafinError.notFound }
        let parameters = Paths.RefreshItemParameters(metadataRefreshMode: .default, imageRefreshMode: .default)
        try await sending(statuses: [:]) {
            _ = try await client.send(Paths.refreshItem(itemID: id, parameters: parameters))
        }
        emptyCache()
    }

    // MARK: - Language preferences

    /// The user's audio and subtitle language preferences, as saved on the server. Always asks the server, since
    /// another Jellyfin app may have changed them.
    public func languagePreferences() async throws -> LanguagePreferences {
        LanguagePreferences(configuration: try await userConfiguration())
    }

    /// What the user's account says about playback: the audio and subtitle languages, and whether the next episode
    /// plays by itself. Always asks the server, since another Jellyfin app may have changed them.
    public func playbackPreferences() async throws -> PlaybackPreferences {
        PlaybackPreferences(configuration: try await userConfiguration())
    }

    /// Saves the user's audio and subtitle language preferences on the server.
    ///
    /// The server replaces a user's settings as a whole, so the rest of them go back exactly as the server sent them,
    /// including any this version of Fakeflix doesn't know about.
    public func setLanguagePreferences(_ preferences: LanguagePreferences) async throws {
        let configuration = preferences.applied(to: try await userConfiguration())
        let body = try JSONEncoder().encode(AnyJSON.object(configuration))
        // The SDK's typed settings would drop the ones it doesn't know, so the request carries the server's own.
        let request = Paths.updateUserConfiguration(userID: userID, UserConfiguration())
        try await sending(statuses: [:]) {
            _ = try await client.send(request) { $0.httpBody = body }
        }
    }

    /// The languages the server knows, for choosing preferences.
    public func languages() async throws -> [Language] {
        let request = Paths.getCultures
        let cultures = try await cached(request.url, request.query) { try await self.client.send(request).value }
        var seen: Set<String> = []
        return cultures.compactMap(Language.init).filter { seen.insert($0.code).inserted }
    }

    /// The signed-in user's settings exactly as the server sends them.
    private func userConfiguration() async throws -> [String: AnyJSON] {
        let data = try await sending(statuses: [:]) { try await client.data(for: Paths.getCurrentUser).value }
        guard
            case .object(let user)? = try? JSONDecoder().decode(AnyJSON.self, from: data),
            case .object(let configuration)? = user["Configuration"]
        else { throw SerafinError.unexpectedResponse(status: nil) }
        return configuration
    }

    // MARK: - Helpers

    /// The parts of an items request that say which items a grid lists and in what order.
    private static func parameters(for query: LibraryQuery, userID: String) -> Paths.GetItemsParameters {
        var parameters = Paths.GetItemsParameters(userID: userID)
        parameters.parentID = query.parentID
        parameters.includeItemTypes = query.types.isEmpty ? nil : query.types
        parameters.isRecursive = true
        parameters.sortBy = query.sort.fields
        parameters.sortOrder = [query.ascending ? .ascending : .descending]
        var filters: [ItemFilter] = []
        if query.unplayedOnly { filters.append(.isUnplayed) }
        if query.favouritesOnly { filters.append(.isFavorite) }
        parameters.filters = filters.isEmpty ? nil : filters
        parameters.genres = query.genres.isEmpty ? nil : query.genres
        parameters.years = query.years.isEmpty ? nil : query.years
        parameters.personIDs = query.personIDs.isEmpty ? nil : query.personIDs
        parameters.enableTotalRecordCount = true
        return parameters
    }

    private func search(_ term: String, kind: BaseItemKind, limit: Int) async throws -> [BaseItemDto] {
        var parameters = Paths.GetItemsParameters(userID: userID)
        parameters.searchTerm = term
        parameters.includeItemTypes = [kind]
        parameters.isRecursive = true
        parameters.limit = limit
        parameters.fields = Self.cardFields + [.sortName]
        parameters.enableUserData = true
        parameters.imageTypeLimit = 1
        parameters.enableImageTypes = Self.cardImages
        let request = Paths.getItems(parameters: parameters)
        let result = try await cached(request.url, request.query) { try await self.client.send(request).value }
        return SearchRanking.ranked(result.items ?? [], for: term)
    }

    private func searchPeople(_ term: String, limit: Int) async throws -> [BaseItemDto] {
        var parameters = Paths.GetPersonsParameters(searchTerm: term, userID: userID)
        parameters.limit = limit
        parameters.imageTypeLimit = 1
        parameters.enableImageTypes = [.primary]
        let request = Paths.getPersons(parameters: parameters)
        let result = try await cached(request.url, request.query) { try await self.client.send(request).value }
        return SearchRanking.ranked(result.items ?? [], for: term)
    }

    /// Answers a read from the cache, or sends it and caches the answer.
    ///
    /// The same read made while one is on its way waits for that one's answer. A caller that's cancelled stops waiting
    /// at once, and the request carries on for the others, until every caller has been cancelled. A failed read isn't
    /// kept, and neither is the answer to one that started before the cache was last emptied, which may be from before
    /// a change.
    ///
    /// - Parameters:
    ///   - url: The request's path, part of its cache key.
    ///   - query: The request's query, the rest of its cache key.
    ///   - statuses: What particular HTTP statuses mean for this request, beyond a 401 meaning the user's sign-in
    ///     is no longer accepted.
    ///   - load: Sends the request.
    func cached<Value: Sendable>(
        _ url: URL?,
        _ query: [(String, String?)]?,
        statuses: [Int: SerafinError] = [:],
        _ load: @escaping @Sendable () async throws -> Value
    ) async throws -> Value {
        try await cachedInMemory(url, query, statuses: statuses, load, saved: nil)
    }

    /// ``cached(_:_:statuses:_:)`` for an answer that can be saved, which is kept on the device too, so a screen
    /// shows it straight away after the app is opened again while the server is asked behind it.
    func cached<Value: Codable & Sendable>(
        _ url: URL?,
        _ query: [(String, String?)]?,
        statuses: [Int: SerafinError] = [:],
        _ load: @escaping @Sendable () async throws -> Value
    ) async throws -> Value {
        let key = ResponseCache.key(url, query)
        if let disk, (cache.staleValue(for: key) as Value?) == nil, let saved: Value = disk.value(for: key) {
            cache.storeStale(saved, for: key)
        }
        let disk = self.disk
        return try await cachedInMemory(url, query, statuses: statuses, load) { value in disk?.store(value, for: key) }
    }

    /// The last answer to a read, however old, from memory or the device, without asking the server.
    func savedAnswer<Value: Codable & Sendable>(_ url: URL?, _ query: [(String, String?)]?) -> Value? {
        let key = ResponseCache.key(url, query)
        return cache.staleValue(for: key) ?? disk?.value(for: key)
    }

    private func cachedInMemory<Value: Sendable>(
        _ url: URL?,
        _ query: [(String, String?)]?,
        statuses: [Int: SerafinError],
        _ load: @escaping @Sendable () async throws -> Value,
        saved: (@Sendable (Value) -> Void)?
    ) async throws -> Value {
        let key = ResponseCache.key(url, query)
        if let value: Value = cache.value(for: key) {
            return value
        }
        // An older answer is shown now, and the server asked behind it for next time, unless the caller needs what the
        // server says now, as after a change or a pull to refresh.
        if !Self.freshReads, ContinuousClock.now >= freshUntil, let stale: Value = cache.staleValue(for: key) {
            refresh(key, load, saved: saved)
            return stale
        }
        let read: SharedRead
        let caller: Int
        if let shared = reads[key], shared.generation == cacheGeneration, let joined = shared.join() {
            read = shared
            caller = joined
        } else {
            read = SharedRead(generation: cacheGeneration) {
                do {
                    return try await load()
                } catch {
                    throw self.translated(error, statuses: statuses)
                }
            }
            caller = SharedRead.starter
            reads[key] = read
        }
        defer {
            if reads[key] === read, read.isOver {
                reads[key] = nil
            }
        }
        let answer = try await read.answer(for: caller)
        // A caller cancelled just as the answer came gets nothing, as if its own request had been cancelled.
        try Task.checkCancellation()
        guard let value = answer as? Value else { throw SerafinError.unexpectedResponse(status: nil) }
        if read.generation == cacheGeneration {
            cache.store(value, for: key)
            saved?(value)
        }
        return value
    }

    /// Asks the server again for an answer already shown, keeping the new one for the next read. A failure keeps
    /// the old answer.
    private func refresh<Value: Sendable>(
        _ key: String, _ load: @escaping @Sendable () async throws -> Value, saved: (@Sendable (Value) -> Void)?
    ) {
        guard !refreshing.contains(key) else { return }
        refreshing.insert(key)
        let generation = cacheGeneration
        // The older answer is already on screen, so asking again waits until nothing the user is waiting for is on
        // its way, rather than crowding the connection while a screen opens. The same answer isn't asked for again
        // within half a minute.
        Task {
            let ran = await LoadScheduler.shared.run(.next, key: "refresh:\(key)", cooldown: .seconds(30)) {
                let value = try? await load()
                await self.finishRefresh(key, value, generation: generation, saved: saved)
            }
            if !ran { self.refreshing.remove(key) }
        }
    }

    private func finishRefresh<Value: Sendable>(
        _ key: String, _ value: Value?, generation: Int, saved: (@Sendable (Value) -> Void)?
    ) {
        refreshing.remove(key)
        guard let value, generation == cacheGeneration else { return }
        cache.store(value, for: key)
        saved?(value)
        announceRefresh()
    }

    /// Posted a moment after answers shown from the cache have been replaced by fresh ones from the server, so screens
    /// showing them can read them again. The object is the user's ID.
    public static let didRefresh = Notification.Name("uk.aragan.fakeflix.libraryDidRefresh")

    /// Whether reads in the current task skip answers that are no longer fresh and wait for the server.
    @TaskLocal public static var freshReads = false

    /// Runs `work` with reads that wait for the server rather than showing older answers, as for pull to refresh.
    public static func readingFresh<T>(
        isolation: isolated (any Actor)? = #isolation, _ work: () async throws -> T
    ) async rethrows -> T {
        try await $freshReads.withValue(true, operation: work, isolation: isolation)
    }

    private var announceTask: Task<Void, Never>?

    /// Announces refreshed answers once, after a burst of them has settled.
    private func announceRefresh() {
        announceTask?.cancel()
        let userID = userID
        announceTask = Task {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            await MainActor.run { NotificationCenter.default.post(name: Self.didRefresh, object: userID) }
        }
    }

    /// Sends a change and empties the cache, since a change shows up in many lists.
    func changing<Value: Sendable>(_ send: () async throws -> Value) async throws -> Value {
        let value = try await sending(statuses: [404: .notFound], send)
        emptyCache()
        return value
    }

    /// Marks every cached answer as no longer fresh, and has the reads on their way leave theirs out. Screens still
    /// open straight away with what they showed, and the server's answers replace it behind them. Reads that need the
    /// server's answer, as after a change, use ``readingFresh(_:)``.
    private func emptyCache() {
        cache.expireAll()
        cacheGeneration += 1
        freshUntil = .now.advanced(by: Self.freshWindow)
    }

    /// How long after a change or a refresh reads wait for the server rather than showing what was there before:
    /// long enough for the screens that asked to load again.
    static let freshWindow = Duration.seconds(15)
    /// Until when reads wait for the server.
    private var freshUntil = ContinuousClock.now

    /// Forgets every answer, in memory and on the device, as Clear Cache in Settings does.
    public func removeEverything() {
        cache.removeAll()
        disk?.removeAll()
        searchShelves.removeAll()
        cacheGeneration += 1
    }

    private func sending<Value>(statuses: [Int: SerafinError], _ send: () async throws -> Value) async throws -> Value {
        do {
            return try await send()
        } catch {
            throw translated(error, statuses: statuses)
        }
    }

    /// The ``SerafinError`` for `error` from a request, where `statuses` says what particular HTTP statuses mean, and a
    /// 401 otherwise means the user's sign-in is no longer accepted.
    private nonisolated func translated(_ error: any Error, statuses: [Int: SerafinError]) -> any Error {
        let statuses = statuses.merging([401: .notSignedIn]) { mine, _ in mine }
        return errors.translate(error, from: client.configuration.url, statuses: statuses)
    }
}

/// A read on its way to the server, which the same read made meanwhile waits for too.
///
/// Each caller waits until the answer comes or it's cancelled. The request carries on while any caller still waits,
/// and is cancelled once every one of them has been.
private final class SharedRead: Sendable {
    /// The number of the caller that started the read. ``join()`` numbers the rest.
    static let starter = 0

    private typealias Answer = Result<any Sendable, any Error>
    private typealias Waiter = CheckedContinuation<any Sendable, any Error>

    private struct State {
        /// How many callers want the answer, or nil once every one has been cancelled, and the request with them.
        var callers: Int? = 1
        /// The number the last caller to join got.
        var lastCaller = SharedRead.starter
        /// The callers waiting for the answer, by number.
        var waiting: [Int: Waiter] = [:]
        /// Callers cancelled before they began to wait.
        var cancelled: Set<Int> = []
        /// The answer, once it's come.
        var answer: Answer?
        /// Sends the read.
        var task: Task<Void, Never>?
    }

    /// The cache's generation when the read started.
    let generation: Int
    private let state = Mutex(State())

    /// Starts the read with `load`, for the caller numbered ``starter``.
    init(generation: Int, load: @escaping @Sendable () async throws -> any Sendable) {
        self.generation = generation
        let task = Task { [self] in
            let answer: Answer
            do {
                answer = .success(try await load())
            } catch {
                answer = .failure(error)
            }
            finish(with: answer)
        }
        state.withLock { $0.task = task }
    }

    /// Whether the read is over: answered, or given up by every caller.
    var isOver: Bool {
        state.withLock { $0.answer != nil || $0.callers == nil }
    }

    /// Adds a caller and returns its number, or nil when every caller before has been cancelled.
    func join() -> Int? {
        state.withLock { state -> Int? in
            guard let callers = state.callers else { return nil }
            state.callers = callers + 1
            state.lastCaller += 1
            return state.lastCaller
        }
    }

    /// The answer, for the caller numbered `caller`, once it comes. Throws a cancellation error as soon as the caller
    /// is cancelled.
    func answer(for caller: Int) async throws -> any Sendable {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: Waiter) in
                let ready = state.withLock { state -> Answer? in
                    if state.cancelled.remove(caller) != nil {
                        return .failure(CancellationError())
                    }
                    if let answer = state.answer {
                        return answer
                    }
                    state.waiting[caller] = continuation
                    return nil
                }
                if let ready {
                    continuation.resume(with: ready)
                }
            }
        } onCancel: {
            self.leave(caller)
        }
    }

    /// Lets go of the cancelled caller numbered `caller`, and cancels the request when no caller is left.
    private func leave(_ caller: Int) {
        let (continuation, abandoned) = state.withLock { state -> (Waiter?, Task<Void, Never>?) in
            guard state.answer == nil else { return (nil, nil) }
            let continuation = state.waiting.removeValue(forKey: caller)
            if continuation == nil {
                state.cancelled.insert(caller)
            }
            let callers = (state.callers ?? 1) - 1
            state.callers = callers > 0 ? callers : nil
            return (continuation, callers > 0 ? nil : state.task)
        }
        continuation?.resume(throwing: CancellationError())
        abandoned?.cancel()
    }

    /// Hands the answer to every caller waiting for it.
    private func finish(with answer: Answer) {
        let waiters = state.withLock { state -> [Waiter] in
            state.answer = answer
            let pending = Array(state.waiting.values)
            state.waiting = [:]
            return pending
        }
        for waiter in waiters {
            waiter.resume(with: answer)
        }
    }
}
