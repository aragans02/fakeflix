import Foundation
import Observation
import SerafinCore

/// The search tab's query and its results, and what it offers before anything is typed: recent searches and a few
/// suggested titles.
@Observable @MainActor final class SearchModel {
    enum Phase {
        case idle
        case searching
        case results(MediaSearchResults)
        case failed(UserMessage)
    }

    /// How long typing must pause before the server is asked, so each keystroke doesn't send a request. What's known
    /// on the device shows without waiting.
    static let pause = Duration.milliseconds(250)

    /// What the user has typed.
    var query = ""
    private(set) var phase = Phase.idle
    /// The account's recent searches, newest first.
    private(set) var recents: [String] = []
    /// Movies and shows the user hasn't watched, suggested before anything is typed.
    private(set) var suggestions: [MediaItem] = []
    /// Whether the suggestions have been asked for, so the empty field doesn't flash its explanation first.
    private(set) var hasLoadedSuggestions = false
    /// Goes up when more of the library can be searched on the device, which is worth searching again for.
    private(set) var preparations = 0
    /// The term the results on show are for.
    private(set) var answeredTerm: String?
    /// The term the user wants just as typed.
    private(set) var exactTerm: String?
    /// The names of what was found beyond the library.
    private var namesBeyond: [String] = []
    /// What the library has under other names than the one typed.
    @ObservationIgnored private var otherNames: (term: String, items: [MediaItem])?
    @ObservationIgnored private var recentSearches = RecentSearches(account: nil)

    /// The query without surrounding spaces.
    var term: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Whether the results on screen are worth remembering: the current term found something.
    var isShowingResults: Bool {
        if case .results(let results) = phase { !results.isEmpty } else { false }
    }

    /// The words looked for beyond the library: what was typed, or what was probably meant by it.
    var meantTerm: String {
        if case .results(let results) = phase, answeredTerm == term, let correction = results.correction,
            !searchesExactly
        {
            return correction
        }
        return term
    }

    /// The correction on show, or nil when what was typed stands.
    var correction: String? {
        meantTerm == term ? nil : meantTerm
    }

    /// Whether the user has asked for just what they typed rather than its correction.
    var searchesExactly: Bool { !term.isEmpty && exactTerm == term }

    /// Looks for just what was typed.
    func searchExactly() {
        exactTerm = term
    }

    /// Ways to finish or correct what's typed, the likeliest first: earlier searches, then the names found.
    var predictions: [String] {
        guard case .results(let results) = phase, !term.isEmpty else { return [] }
        return SearchSuggestions.completions(of: term, from: recents + results.names + namesBeyond, limit: 4)
    }

    /// Notes the names found beyond the library, which may be what's being typed.
    func noteNamesBeyond(_ names: [String]) {
        namesBeyond = names
    }

    /// Adds titles the library turned out to have under another name, as Seerr finds a film by its title in another
    /// language.
    func include(_ ids: [String], from media: any MediaSource) async {
        let term = term
        var found: [MediaItem] = []
        for id in ids.prefix(6) {
            if let item = try? await media.item(id) { found.append(item) }
        }
        guard !found.isEmpty, term == self.term else { return }
        otherNames = (term, found)
        if case .results(let results) = phase, answeredTerm == term { show(results, for: term) }
    }

    /// Shows `results` for `term`, with what the library has of it under other names.
    private func show(_ results: MediaSearchResults, for term: String) {
        var results = results
        if let otherNames, otherNames.term == term {
            let shown = Set((results.movies + results.shows).map(\.id))
            let new = otherNames.items.filter { !shown.contains($0.id) }
            results.movies += new.filter { $0.card.kind == .movie }
            results.shows += new.filter { $0.card.kind == .series }
        }
        phase = .results(results)
        answeredTerm = term
    }

    /// Shows what the device knows at once, then what the server adds once typing pauses. Typing again cancels the
    /// wait.
    func search(in media: any MediaSource) async {
        let term = term
        guard !term.isEmpty else {
            phase = .idle
            namesBeyond = []
            return
        }
        do {
            if !searchesExactly, let known = await media.searchNow(term), !known.isEmpty {
                try Task.checkCancellation()
                show(known, for: term)
            }
            try await Task.sleep(for: Self.pause)
            if case .results = phase {} else { phase = .searching }
            let results = searchesExactly ? try await media.search(exactly: term) : try await media.search(term)
            try Task.checkCancellation()
            show(results, for: term)
        } catch is CancellationError {
        } catch {
            // A failure behind results the device knows leaves those on screen.
            if case .results(let shown) = phase, answeredTerm == term, !shown.isEmpty { return }
            phase = .failed(UserMessage(error))
        }
    }

    /// Gets the library ready to search on the device, so results show on every letter.
    func prepare(_ media: any MediaSource) async {
        if await media.prepareSearch() { preparations += 1 }
    }

    // MARK: - Before anything is typed

    /// Shows `account`'s recent searches, kept in `defaults`.
    func showRecents(of account: SessionKey?, in defaults: UserDefaults = .standard) {
        recentSearches = RecentSearches(account: account, defaults: defaults)
        recents = recentSearches.terms
    }

    /// Remembers the current term as the newest recent search.
    func remember() {
        guard !term.isEmpty else { return }
        recents = recentSearches.record(term)
    }

    /// Searches for a recent term again, and moves it to the top.
    func searchAgain(_ recent: String) {
        query = recent
        remember()
    }

    /// Forgets one recent search.
    func removeRecent(_ recent: String) {
        recents = recentSearches.remove(recent)
    }

    /// Forgets every recent search.
    func clearRecents() {
        recentSearches.clear()
        recents = []
    }

    /// Asks for a few titles to suggest. Suggestions that fail to load are simply left out.
    func loadSuggestions(from media: any MediaSource) async {
        let loaded = try? await media.suggestions()
        guard !Task.isCancelled else { return }
        suggestions = loaded ?? []
        hasLoadedSuggestions = true
    }
}
