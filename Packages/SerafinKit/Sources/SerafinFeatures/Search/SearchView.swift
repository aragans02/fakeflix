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
            .profileToolbar()
            .searchable(
                text: $model.query, isPresented: $isSearchPresented, placement: fieldPlacement,
                prompt: String(
                    localized: "Films, shows, music and people", bundle: .module, comment: "Placeholder in the search field.")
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
            .task(id: SearchKey(term: model.term, revision: actions.revision)) { await model.search(in: media) }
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
                        String(localized: "Go to Downloads", bundle: .module, comment: "Button to the downloads screen."))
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
                    localized: "Find movies, shows, episodes, people and collections by name.",
                    bundle: .module,
                    comment: "Explanation before anything is searched."
                ),
                systemImage: "magnifyingglass"
            )
        case .searching:
            LoadingState()
        case .failed(let message):
            FailureState(message: message) { Task { await model.search(in: media) } }
        case .results(let results) where results.isEmpty:
            // No films or shows here: music that matches, and what Seerr could fetch.
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.xLarge) {
                    Text(
                        String(
                            localized: "No films or shows in your library match “\(model.term)”.", bundle: .module,
                            comment: "Shown when the library search finds no films or shows."))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    MusicAndDiscover(term: model.term)
                }
                .padding(Spacing.medium)
            }
            .scrollDismissesKeyboard(.immediately)
        case .results(let results):
            SearchResultsView(results: results, term: model.term)
                // Opening a result covers the results, which is when a search has found what it was for.
                .onDisappear {
                    if model.isShowingResults { model.remember() }
                }
        }
    }

    /// What starts a search: a new term, or a change to played marks or favourites shown in the results.
    private struct SearchKey: Hashable {
        let term: String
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
    @ScaledMetric(relativeTo: .subheadline) private var posterWidth = 104.0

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
                            Text(String(localized: "Your Requests", bundle: .module, comment: "Link to the requests screen."))
                                .font(.headline)
                            Text(
                                String(
                                    localized: "Films, shows and music you've asked for, and how far each has got.",
                                    bundle: .module, comment: "Under the Your Requests link."))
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
            .padding(Spacing.medium)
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

/// Music in the library first, since it can play now, then the films, shows and music that could be requested.
private struct MusicAndDiscover: View {
    let term: String

    var body: some View {
        #if os(iOS)
            SearchMusicSection(term: term) { SeerrSection(term: term) }
        #else
            SeerrSection(term: term)
        #endif
    }
}

/// Results grouped into shows, movies, episodes, people and collections, in that order.
private struct SearchResultsView: View {
    let results: MediaSearchResults
    let term: String
    @ScaledMetric(relativeTo: .subheadline) private var posterWidth = 104.0
    @ScaledMetric(relativeTo: .subheadline) private var thumbnailWidth = 220.0
    @ScaledMetric(relativeTo: .subheadline) private var personWidth = 96.0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.xLarge) {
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
                    String(
                        localized: "Collections", bundle: .module, comment: "Collections, as a heading or a label."),
                    results.collections,
                    width: posterWidth
                ) { PosterLink(item: $0) }
                MusicAndDiscover(term: term)
            }
            .padding(Spacing.medium)
        }
        .scrollDismissesKeyboard(.immediately)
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
