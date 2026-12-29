import Foundation
import JellyfinAPI

/// What someone likes to watch at one moment, read from what the server says they've watched and when: the genres,
/// and whether it's more a time for a movie or a show.
struct WatchTaste: Sendable {
    let moment: HabitMoment
    /// The genres that suit the moment, the strongest first, as the server names them.
    let genres: [String]
    private let genreShares: [String: Double]
    private let kindShares: [String: Double]
    /// The shows already started.
    private let startedShows: Set<String>
    /// Whether enough has been watched to go by.
    let isKnown: Bool

    private static let movie = "movie"
    private static let show = "show"

    /// - Parameters:
    ///   - watched: Movies and episodes the user has finished, with when they last did.
    ///   - shows: The shows those episodes are from, for their genres.
    ///   - favourites: The user's favourite movies and shows, which say what they like but not when.
    ///   - start: Nothing watched before this counts, if the user has had Fakeflix start again.
    init(
        watched: [BaseItemDto], shows: [BaseItemDto], favourites: [BaseItemDto] = [], start: Date? = nil,
        at date: Date = .now, timeZone: TimeZone = .current
    ) {
        let moment = HabitMoment(date, timeZone: timeZone)
        self.moment = moment
        let showGenres = Dictionary(
            shows.compactMap { show in show.id.map { ($0, Self.genres(of: show)) } }, uniquingKeysWith: { a, _ in a })
        var genres = HabitShares()
        var kinds = HabitShares()
        var near = 0.0
        var titles: Set<String> = []
        var started: Set<String> = []
        var names: [String: String] = [:]
        for item in watched + shows + favourites {
            for name in item.genres ?? [] { names[name.lowercased()] = name }
        }
        var counted: Set<String> = []
        for item in watched {
            let showID = item.type == .episode ? item.seriesID : nil
            if let showID { started.insert(showID) }
            guard let id = showID ?? item.id, let played = item.userData?.lastPlayedDate, played <= date,
                played >= start ?? .distantPast
            else { continue }
            let then = HabitMoment(played, timeZone: timeZone)
            // An evening with one show counts once, however many episodes it was.
            guard counted.insert("\(id)-\(then.stretch)").inserted else { continue }
            titles.insert(id)
            let usual = moment.freshness(of: then)
            let now = usual * moment.closeness(to: then)
            near += now
            kinds.add(showID == nil ? Self.movie : Self.show, now: now, usual: usual)
            let tags = showID.map { showGenres[$0] ?? [] } ?? Self.genres(of: item)
            for tag in tags { genres.add(tag, now: now / Double(tags.count), usual: usual / Double(tags.count)) }
        }
        for item in favourites {
            let tags = Self.genres(of: item)
            for tag in tags { genres.add(tag, now: 0, usual: 0.5 / Double(tags.count)) }
        }
        // One film says more than one song, so it takes fewer.
        let trust = near / (near + 2)
        genreShares = genres.settled(trust: trust)
        kindShares = kinds.settled(trust: trust)
        self.genres = genreShares.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.map { names[$0.key] ?? $0.key }
        startedShows = started
        isKnown = titles.count >= 3 && !genreShares.isEmpty
    }

    static func genres(of item: BaseItemDto) -> [String] {
        Array(Set((item.genres ?? []).map { $0.lowercased() }))
    }

    /// The titles that suit the moment best, leaving out shows already started. Much the same all through one evening,
    /// with others the next.
    func suggestions(from candidates: [BaseItemDto], limit: Int) -> [BaseItemDto] {
        guard isKnown else { return [] }
        var generator = SeededGenerator(seed: moment.stretch)
        var scored: [(item: BaseItemDto, score: Double)] = []
        for item in candidates.sorted(by: { ($0.id ?? "") < ($1.id ?? "") }) {
            guard let id = item.id, !startedShows.contains(id), item.userData?.isPlayed != true else { continue }
            let chance = Double.random(in: 0..<0.2, using: &generator)
            let fits = Self.genres(of: item).compactMap { genreShares[$0] }.sorted(by: >)
            guard let best = fits.first else { continue }
            // The best genre counts most; a second that fits as well makes it surer.
            let genre = 0.7 * best + 0.3 * (fits.dropFirst().first ?? 0)
            let kind = kindShares[item.type == .series ? Self.show : Self.movie] ?? 0
            let rating = Double(item.communityRating ?? 6) / 10
            scored.append((item, 0.5 * genre + 0.2 * kind + 0.3 * rating + chance))
        }
        return scored.sorted { $0.score > $1.score }.prefix(limit).map(\.item)
    }
}

/// Movies and shows picked for a user, as kept on the device.
struct SuggestedTitles: Codable, Sendable {
    /// The stretch of the day they were picked for.
    var stretch: Int
    var items: [BaseItemDto]
}

extension LibraryRepository {
    /// Movies and shows for the user to start, as last picked by ``refreshSuggestedTitles()``, without asking the
    /// server. Empty while Fakeflix isn't learning or knows too little.
    public func suggestedTitles() async -> [BaseItemDto] {
        guard HabitStore.isLearning else { return [] }
        return await homeSnapshots?.loadSuggestions()?.items ?? []
    }

    /// Picks movies and shows again when the ones kept are from another part of the day, or when `force` is true, as
    /// after something has been watched. It takes a few requests, so it's for when the connection is spare.
    ///
    /// - Returns: Whether there are new ones.
    @discardableResult
    public func refreshSuggestedTitles(force: Bool = false, at date: Date = .now) async -> Bool {
        guard HabitStore.isLearning, let homeSnapshots else { return false }
        let stretch = HabitMoment(date).stretch
        if !force, let kept = await homeSnapshots.loadSuggestions(), kept.stretch == stretch { return false }
        guard let items = try? await pickTitles(at: date), !Task.isCancelled else { return false }
        await homeSnapshots.saveSuggestions(SuggestedTitles(stretch: stretch, items: items))
        return true
    }

    /// Forgets the movies and shows picked, as when the user starts again.
    public func forgetSuggestedTitles() async {
        await homeSnapshots?.saveSuggestions(SuggestedTitles(stretch: 0, items: []))
    }

    private func pickTitles(at date: Date) async throws -> [BaseItemDto] {
        var watched = tasteParameters(types: [.movie, .episode], filters: [.isPlayed], limit: 150)
        watched.sortBy = [.datePlayed]
        watched.sortOrder = [.descending]
        let favourites = tasteParameters(types: [.movie, .series], filters: [.isFavorite], limit: 50)
        async let watchedItems = titles(watched)
        async let favouriteItems = titles(favourites)
        let seen = try await watchedItems

        // Episodes carry no genres of their own, so their shows are asked for them.
        var showIDs: [String] = []
        for id in seen.compactMap(\.seriesID) where !showIDs.contains(id) { showIDs.append(id) }
        var shows: [BaseItemDto] = []
        if !showIDs.isEmpty {
            var parameters = tasteParameters(types: [.series], filters: nil, limit: 40)
            parameters.ids = Array(showIDs.prefix(40))
            shows = try await titles(parameters)
        }
        let start = await HabitStore.shared.start(for: userID)
        let taste = WatchTaste(
            watched: seen, shows: shows, favourites: try await favouriteItems, start: start, at: date)
        guard taste.isKnown else { return [] }

        var candidates = tasteParameters(types: [.movie, .series], filters: [.isUnplayed], limit: 120)
        candidates.genres = Array(taste.genres.prefix(4))
        candidates.sortBy = [.communityRating]
        candidates.sortOrder = [.descending]
        candidates.enableImages = true
        candidates.imageTypeLimit = 1
        candidates.enableImageTypes = Self.cardImages
        return taste.suggestions(from: try await titles(candidates), limit: 16)
    }

    /// A list of titles with their genres and what the user has watched, and no pictures.
    private nonisolated func tasteParameters(
        types: [BaseItemKind], filters: [ItemFilter]?, limit: Int
    ) -> Paths.GetItemsParameters {
        var parameters = Paths.GetItemsParameters(userID: userID)
        parameters.includeItemTypes = types
        parameters.isRecursive = true
        parameters.filters = filters
        parameters.fields = [.genres, .primaryImageAspectRatio]
        parameters.enableUserData = true
        parameters.enableImages = false
        parameters.enableTotalRecordCount = false
        parameters.limit = limit
        return parameters
    }

    /// Not cached: what's picked from these is what's kept.
    private func titles(_ parameters: Paths.GetItemsParameters) async throws -> [BaseItemDto] {
        try await client.send(Paths.getItems(parameters: parameters)).value.items ?? []
    }
}
