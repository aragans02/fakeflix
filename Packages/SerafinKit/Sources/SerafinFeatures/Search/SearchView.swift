import JellyfinAPI
import SerafinCore
import SerafinDesign
import SwiftUI

/// The search tab: recent searches and suggested titles before anything is typed, then results across shows,
/// movies, episodes, people and collections as the user types.
struct SearchView: View {
    @State private var model = SearchModel()
    @Environment(\.media) private var media
    @Environment(MediaActions.self) private var actions
    @Environment(AppSession.self) private var session: AppSession?
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.searchRequest) private var request
    @State private var answeredRequest = 0
    @State private var isSearchPresented = false

    var body: some View {
        content
            .background(Color.background)
            .navigationTitle(String(localized: "Search", bundle: .module, comment: "Title of the search tab."))
            #if targetEnvironment(macCatalyst)
                .toolbar(removing: .title)
            #endif
            .profileToolbar()
            .searchable(
                text: $model.query, isPresented: $isSearchPresented, placement: fieldPlacement,
                prompt: String(
                    localized: "Films, shows, music and people", bundle: .module,
                    comment: "Placeholder in the search field.")
            )
            .onSubmit(of: .search) { model.remember() }
            // A task rather than onChange, so the request that first opens this tab isn't missed.
            .task(id: request) {
                guard request.number != answeredRequest else { return }
                answeredRequest = request.number
                if let term = request.term {
                    // Siri's results show without the keyboard covering them.
                    model.query = term
                    isSearchPresented = false
                } else {
                    isSearchPresented = true
                }
            }
            .task(id: searchKey) { await model.search(in: media) }
            .task(id: session?.account?.key) { await model.prepare(media) }
            .task(id: SuggestionsKey(account: session?.account?.key, revision: actions.revision)) {
                model.showRecents(of: session?.account?.key)
                await model.loadSuggestions(from: media)
            }
    }

    /// The system's own place for it on iPhone: with the tabs' search activation, the search tab becomes a field at
    /// the bottom of the screen, within reach of a thumb. On iPad it sits under the title, since there the default
    /// folds it into a toolbar button, which takes a second tap after choosing Search and which Command-F can't open.
    private var fieldPlacement: SearchFieldPlacement {
        #if os(iOS)
            sizeClass == .regular ? .navigationBarDrawer(displayMode: .always) : .automatic
        #else
            .automatic
        #endif
    }

    @ViewBuilder private var content: some View {
        if !NetworkWatcher.shared.connection.isOnline {
            ContentUnavailableView {
                Label(
                    String(localized: "You're Offline", bundle: .module, comment: "Title with no connection."),
                    systemImage: "wifi.slash")
            } description: {
                Text(
                    String(
                        localized: "Search needs a connection. Your downloads still play.", bundle: .module,
                        comment: "Search with no connection."))
            } actions: {
                NavigationLink(value: Route.downloads) {
                    Text(
                        String(
                            localized: "Go to Downloads", bundle: .module, comment: "Button to the downloads screen."))
                }
                .buttonStyle(.borderedProminent)
            }
        } else {
            searchContent
        }
    }

    @ViewBuilder private var searchContent: some View {
        switch model.phase {
        case .idle where !model.recents.isEmpty || !model.suggestions.isEmpty:
            SearchStart(model: model)
        case .idle where !model.hasLoadedSuggestions:
            // A moment's blank while the suggestions load, rather than an explanation that vanishes.
            Color.clear
        case .idle:
            EmptyState(
                String(
                    localized: "Search Your Library", bundle: .module, comment: "Title before anything is searched."),
                message: String(
                    localized:
                        "Find films, shows, people, music and audiobooks, even if you're not sure of the spelling.",
                    bundle: .module,
                    comment: "Explanation before anything is searched."
                ),
                systemImage: "magnifyingglass"
            )
        case .searching:
            LoadingState()
        case .failed(let message):
            FailureState(message: message) { Task { await model.search(in: media) } }
        case .results(let results):
            SearchResultsView(model: model, results: results)
                // Opening a result covers the results, which is when a search has found what it was for.
                .onDisappear {
                    if model.isShowingResults { model.remember() }
                }
        }
    }

    private var searchKey: SearchKey {
        SearchKey(
            term: model.term, isExact: model.searchesExactly, preparations: model.preparations,
            revision: actions.revision)
    }

    /// What starts a search: a new term, turning a correction down, more of the library being ready to search, or a
    /// change to played marks or favourites shown in the results.
    private struct SearchKey: Hashable {
        let term: String
        let isExact: Bool
        let preparations: Int
        let revision: Int
    }

    /// What reloads the recent searches and suggestions: another account, or a change to played marks.
    private struct SuggestionsKey: Hashable {
        let account: SessionKey?
        let revision: Int
    }
}

/// Before anything is typed: recent searches to run again, and a few suggested titles.
private struct SearchStart: View {
    let model: SearchModel
    #if targetEnvironment(macCatalyst)
        private let posterWidth = 160.0
    #else
        @ScaledMetric(relativeTo: .subheadline) private var posterWidth = 104.0
    #endif

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.xLarge) {
                NavigationLink {
                    RequestsView()
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "tray.and.arrow.down.fill")
                            .font(.title3)
                            .foregroundStyle(.tint)
                            .frame(width: 32)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(
                                String(
                                    localized: "Your Requests", bundle: .module, comment: "Link to the requests screen."
                                )
                            )
                            .font(.headline)
                            Text(
                                String(
                                    localized: "Films, shows and music you've asked for, and how far each has got.",
                                    bundle: .module, comment: "Under the Your Requests link.")
                            )
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                    }
                    .padding(14)
                    .background(Color.primary.opacity(0.06), in: .rect(cornerRadius: 16, style: .continuous))
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                if !model.recents.isEmpty {
                    RecentSearchesList(model: model)
                }
                SearchSection(
                    String(
                        localized: "Suggested", bundle: .module,
                        comment:
                            "Heading over titles the user hasn't watched, on the search tab before anything is typed."
                    ),
                    model.suggestions,
                    width: posterWidth
                ) { PosterLink(item: $0) }
            }
            .padding(.horizontal, Spacing.page)
            .padding(.vertical, Spacing.medium)
        }
        .scrollDismissesKeyboard(.immediately)
    }
}

/// The recent searches, newest first, each running again when tapped, with a button beside each that forgets it and
/// one that clears them all.
private struct RecentSearchesList: View {
    let model: SearchModel

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xSmall) {
            HStack(alignment: .firstTextBaseline) {
                Text(String(localized: "Recent", bundle: .module, comment: "Heading over recent searches."))
                    .typography(.title)
                    .foregroundStyle(.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button(String(localized: "Clear", bundle: .module, comment: "Button that forgets recent searches.")) {
                    model.clearRecents()
                }
                .accessibilityLabel(
                    String(
                        localized: "Clear Recent Searches", bundle: .module,
                        comment: "Spoken label of the button that forgets recent searches.")
                )
            }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(model.recents, id: \.self) { recent in
                    HStack(spacing: 0) {
                        Button {
                            model.searchAgain(recent)
                        } label: {
                            Label {
                                Text(recent)
                                    .foregroundStyle(.textPrimary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            } icon: {
                                Image(systemName: "magnifyingglass")
                                    .foregroundStyle(.textSecondary)
                            }
                            .padding(.vertical, Spacing.small)
                            .contentShape(.rect)
                        }
                        .accessibilityHint(
                            String(
                                localized: "Searches for this again", bundle: .module,
                                comment: "Hint on a recent search.")
                        )
                        Button {
                            withAnimation(.snappy) { model.removeRecent(recent) }
                        } label: {
                            Image(systemName: "xmark")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.textSecondary)
                                .frame(width: 44, height: 44)
                                .contentShape(.rect)
                        }
                        .accessibilityLabel(
                            String(
                                localized: "Remove \(recent)", bundle: .module,
                                comment: "Spoken label of the button that forgets one recent search.")
                        )
                    }
                    .buttonStyle(.plain)
                    if recent != model.recents.last {
                        Divider()
                    }
                }
            }
        }
    }
}

/// Results: ways to finish or correct what's typed, then what's in the library with the kind that matches best first,
/// then the films, shows and music that could be requested.
private struct SearchResultsView: View {
    let model: SearchModel
    let results: MediaSearchResults
    @Environment(\.media) private var media
    @AppStorage(OutsideSearch.key) private var usesOutsideSearch = true

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.xLarge) {
                SearchPredictions(model: model)
                if model.correction != nil || model.searchesExactly {
                    SearchCorrection(model: model)
                }
                if results.isEmpty, model.answeredTerm == model.term {
                    Text(
                        String(
                            localized: "Nothing in your library matches “\(model.term)”.", bundle: .module,
                            comment: "Shown when the library search finds nothing.")
                    )
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                }
                // The library's own things first, since they can play now.
                if results.leadsWithMusic { LibraryMusicResults(found: results.music) }
                if results.leadsWithBooks { LibraryBookResults(books: results.books) }
                WatchResults(results: results)
                if !results.leadsWithMusic { LibraryMusicResults(found: results.music) }
                if !results.leadsWithBooks { LibraryBookResults(books: results.books) }
                SeerrSection(term: model.meantTerm) { ids in
                    Task { await model.include(ids, from: media) }
                }
                #if os(iOS)
                    if usesOutsideSearch {
                        DiscoverMusicSection(term: model.meantTerm, inLibrary: results.music) {
                            model.noteNamesBeyond($0)
                        }
                    }
                #endif
            }
            .padding(.horizontal, Spacing.page)
            .padding(.vertical, Spacing.medium)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollDismissesKeyboard(.immediately)
    }
}

/// Ways to finish or correct what's typed, as a row of chips that each fill the field.
private struct SearchPredictions: View {
    let model: SearchModel

    var body: some View {
        let predictions = model.predictions
        if !predictions.isEmpty {
            ScrollView(.horizontal) {
                HStack(spacing: Spacing.xSmall) {
                    ForEach(predictions, id: \.self) { prediction in
                        Button {
                            model.query = prediction
                        } label: {
                            Label(prediction, systemImage: "magnifyingglass")
                                .font(.subheadline)
                                .lineLimit(1)
                                .padding(.horizontal, 14)
                                .frame(minHeight: 44)
                                .background(Color.primary.opacity(0.08), in: .capsule)
                                .contentShape(.capsule)
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint(
                            String(
                                localized: "Searches for this", bundle: .module, comment: "Hint on a predicted search.")
                        )
                    }
                }
            }
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
        }
    }
}

/// Says that the results are for what was probably meant, with a way back to exactly what was typed.
private struct SearchCorrection: View {
    let model: SearchModel

    var body: some View {
        if let correction = model.correction {
            CorrectionNote(correction: correction, typed: model.term) { model.searchExactly() }
        } else {
            Text(
                String(
                    localized: "Showing only “\(model.term)”, just as typed.", bundle: .module,
                    comment: "Shown when the user turned down a search's correction.")
            )
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
    }
}

/// "Showing results for beethoven", with a button to search for what was typed instead.
struct CorrectionNote: View {
    let correction: String
    let typed: String
    let searchExactly: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(
                String(
                    localized: "Showing results for “\(correction)”", bundle: .module,
                    comment: "Shown when a search's spelling was corrected.")
            )
            .font(.subheadline.weight(.semibold))
            Button(action: searchExactly) {
                Text(
                    String(
                        localized: "Search for “\(typed)” instead", bundle: .module,
                        comment: "Button that searches for just what was typed.")
                )
                .font(.subheadline)
                .frame(minHeight: 44)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.tint)
        }
    }
}

/// The library's artists, albums, songs and playlists.
private struct LibraryMusicResults: View {
    let found: [BaseItemDto]

    var body: some View {
        #if os(iOS)
            if !found.isEmpty { LibraryMusicSection(found: found) }
        #endif
    }
}

/// The library's audiobooks.
private struct LibraryBookResults: View {
    let books: [Audiobook]

    var body: some View {
        #if os(iOS)
            if !books.isEmpty {
                VStack(alignment: .leading, spacing: Spacing.xSmall) {
                    Text(String(localized: "Audiobooks", bundle: .module, comment: "Search results section."))
                        .typography(.title)
                        .foregroundStyle(.textPrimary)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(books.prefix(6)) { BookRow(book: $0) }
                }
            }
        #endif
    }
}

/// Shows, movies, episodes, people and collections, in that order.
private struct WatchResults: View {
    let results: MediaSearchResults
    #if targetEnvironment(macCatalyst)
        private let posterWidth = 160.0
    #else
        @ScaledMetric(relativeTo: .subheadline) private var posterWidth = 104.0
    #endif
    #if targetEnvironment(macCatalyst)
        private let thumbnailWidth = 300.0
    #else
        @ScaledMetric(relativeTo: .subheadline) private var thumbnailWidth = 220.0
    #endif
    @ScaledMetric(relativeTo: .subheadline) private var personWidth = 96.0

    var body: some View {
        SearchSection(
            String(localized: "Shows", bundle: .module, comment: "Search results section."),
            results.shows,
            width: posterWidth
        ) { PosterLink(item: $0) }
        SearchSection(
            String(localized: "Movies", bundle: .module, comment: "Heading over a list of movies."),
            results.movies,
            width: posterWidth
        ) { PosterLink(item: $0) }
        SearchSection(
            String(localized: "Episodes", bundle: .module, comment: "Heading over a list of episodes."),
            results.episodes,
            width: thumbnailWidth
        ) { LandscapeLink(item: $0) }
        SearchSection(
            String(localized: "People", bundle: .module, comment: "Search results section."),
            results.people,
            width: personWidth
        ) { PersonLink(person: $0) }
        SearchSection(
            String(localized: "Collections", bundle: .module, comment: "Collections, as a heading or a label."),
            results.collections,
            width: posterWidth
        ) { PosterLink(item: $0) }
    }
}

/// A heading over a grid of cards, or nothing when there are no cards.
private struct SearchSection<Item: Identifiable, Card: View>: View {
    let title: String
    let items: [Item]
    let width: CGFloat
    @ViewBuilder let card: (Item) -> Card

    init(_ title: String, _ items: [Item], width: CGFloat, @ViewBuilder card: @escaping (Item) -> Card) {
        self.title = title
        self.items = items
        self.width = width
        self.card = card
    }

    var body: some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: Spacing.small) {
                Text(title)
                    .typography(.title)
                    .foregroundStyle(.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: width), spacing: Spacing.small, alignment: .top)],
                    spacing: Spacing.large
                ) {
                    ForEach(items) { card($0) }
                }
            }
        }
    }
}

#if DEBUG
    #Preview("Light") {
        TabStack { SearchView() }
            .previewEnvironment()
    }

    #Preview("Dark") {
        TabStack { SearchView() }
            .previewEnvironment()
            .preferredColorScheme(.dark)
    }

    #Preview("Largest text") {
        TabStack { SearchView() }
            .previewEnvironment()
            .dynamicTypeSize(.accessibility5)
    }
#endif
