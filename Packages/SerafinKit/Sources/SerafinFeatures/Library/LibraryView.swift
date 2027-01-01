import SerafinCore
import SerafinDesign
import SwiftUI

/// What a shortcut's grid says when it holds nothing.
struct ShortcutEmptyState: View {
    let shortcut: LibraryShortcut

    var body: some View {
        switch shortcut {
        case .favourites:
            EmptyState(
                String(localized: "No Favourites", bundle: .module, comment: "Title when there are no favourites."),
                message: String(
                    localized: "Movies and shows you mark as favourites appear here.", bundle: .module,
                    comment: "Explanation when there are no favourites."),
                systemImage: "heart"
            )
        case .unwatched:
            EmptyState(
                String(
                    localized: "All Caught Up", bundle: .module,
                    comment: "Title when every movie and show has been watched."),
                message: String(
                    localized: "Every movie and show here has been watched.", bundle: .module,
                    comment: "Explanation when every movie and show has been watched."),
                systemImage: "checkmark.circle"
            )
        }
    }
}

/// A poster grid of a library, a genre, the collections or one collection. A library or a genre has glass chips for
/// sorting and filtering floating over it, or scrolling away with it on the Mac, and a long grid sorted by name has a
/// letter index along its edge.
struct LibraryView: View {
    @State private var model: LibraryModel
    @State private var position = ScrollPosition(idType: Int.self)
    @State private var jump: Task<Void, Never>?
    @State private var probe = ""
    @State private var probeID = 0
    @Environment(\.media) private var media
    @Environment(MediaActions.self) private var actions
    #if targetEnvironment(macCatalyst)
        @ScaledMetric(relativeTo: .subheadline) private var columnWidth = 168.0
        private let gap = Spacing.large
    #else
        @ScaledMetric(relativeTo: .subheadline) private var columnWidth = 104.0
        private let gap = Spacing.small
    #endif

    init(scope: GridScope) {
        _model = State(initialValue: LibraryModel(scope: scope))
    }

    var body: some View {
        content
            .safeAreaInset(edge: .top, spacing: 0) {
                #if targetEnvironment(macCatalyst)
                    // Over a grid the heading is the top of the page itself, so it scrolls away with the posters.
                    if !showsGrid { macHeader.padding(.horizontal, Spacing.page) }
                #else
                    if model.scope.offersChips {
                        LibraryChips(model: model)
                    }
                #endif
            }
            .background(Color.background)
            .navigationTitle(model.scope.title)
            // Inline wherever the grid opens from. Pushed from the Library tab's large title it would take a large
            // title too, which belongs to the scroll content: pulling to refresh slid it down under the chips, which
            // stay pinned under the bar. From Home it was already inline.
            .navigationBarTitleDisplayModeInline()
            #if targetEnvironment(macCatalyst)
                .toolbar(removing: .title)
            #endif
            #if !targetEnvironment(macCatalyst)
                .toolbar {
                    if model.scope.offersChips {
                        ToolbarItem(placement: .primaryAction) {
                            SortMenu(model: model)
                        }
                    }
                }
            #endif
            .task(id: ReloadKey(options: model.options, revision: actions.revision)) {
                await model.reload(from: media)
            }
            .onChange(of: model.options) {
                #if targetEnvironment(macCatalyst)
                    // Asked before the grid is there, it would open scrolled a little way down, under the menu.
                    guard showsGrid else { return }
                #endif
                position.scrollTo(edge: .top)
            }
    }

    #if targetEnvironment(macCatalyst)
        private var showsGrid: Bool {
            if case .loaded = model.phase { true } else { false }
        }

        private var macHeader: some View {
            MacGridHeader(model: model) {
                if model.scope.offersChips { LibraryChips(model: model) }
            } sort: {
                if model.scope.offersChips { SortMenu(model: model).buttonStyle(.plain).menuIndicator(.hidden) }
            }
        }
    #endif

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .loading:
            Skeleton(.posterGrid(columnMinimum: columnWidth))
        case .failed(let message):
            FailureState(message: message) { Task { await model.reload(from: media) } }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        #if !targetEnvironment(macCatalyst)
            case .loaded where model.total == 0:
                emptyState
        #endif
        case .loaded:
            grid
        }
    }

    private var grid: some View {
        let letters = model.indexLetters
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                #if targetEnvironment(macCatalyst)
                    macHeader.padding(.bottom, Spacing.small)
                    // In the same page as the posters, so the heading stays where it is as filters come and go.
                    if model.total == 0 {
                        emptyState
                            .frame(maxWidth: .infinity)
                            .containerRelativeFrame(.vertical) { height, _ in height * 0.8 }
                    } else {
                        posters
                    }
                #else
                    posters
                #endif
            }
        }
        // Margins rather than padding, so jumping to the top or to a letter lines up with the margins. Padding sits
        // inside the scroll content, and the jump lined the grid itself up with the edge, leaving it shifted left.
        .contentMargins(.leading, Spacing.page, for: .scrollContent)
        // Room for the letter index, so it never sits on a poster.
        .contentMargins(
            .trailing, letters.isEmpty ? Spacing.page : max(Spacing.page, Spacing.large), for: .scrollContent
        )
        #if targetEnvironment(macCatalyst)
            // The heading has its own space above it, so it stays put when the grid takes over from the skeleton.
            .contentMargins(.bottom, Spacing.small, for: .scrollContent)
        #else
            .contentMargins(.vertical, Spacing.small, for: .scrollContent)
        #endif
        .scrollPosition($position)
        .id(probeID)
        .onScrollGeometryChange(for: String.self) { g in
            "off \(Int(g.contentOffset.y)) ins \(Int(g.contentInsets.top)) vis \(Int(g.visibleRect.minY)) box \(Int(g.bounds.minY)) h \(Int(g.containerSize.height))"
        } action: { _, new in probe = new }
        .overlay(alignment: .bottomLeading) {
            VStack(alignment: .leading) {
                Text(probe).font(.title3.bold())
                HStack {
                    Button("EDGE") { position.scrollTo(edge: .top) }
                    Button("YZERO") { position.scrollTo(y: 0) }
                    Button("ID0") { position.scrollTo(id: 0, anchor: .top) }
                    Button("ID4") { position.scrollTo(id: 4, anchor: .top) }
                    Button("RESET") { position = ScrollPosition(idType: Int.self); probeID += 1 }
                    Button("NEWEDGE") { position = ScrollPosition(idType: Int.self, edge: .top) }
                }.buttonStyle(.borderedProminent)
            }.padding().background(.red)
        }
        .overlay(alignment: .trailing) {
            if !letters.isEmpty {
                LetterIndex(letters: letters, jump: jumpTo)
                    .padding(.vertical, Spacing.medium)
                    .padding(.trailing, Spacing.xxSmall)
            }
        }
        .refreshable { await model.refresh(from: media) }
    }

    private var posters: some View {
        VStack(alignment: .leading, spacing: Spacing.large) {
            if case .person(let person) = model.scope {
                PersonHeader(person: person, total: model.total)
            }
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: columnWidth), spacing: gap, alignment: .top)],
                spacing: Spacing.large
            ) {
                ForEach(0..<model.total, id: \.self) { index in
                    GridPlace(model: model, index: index)
                }
            }
            .scrollTargetLayout()
        }
    }

    /// Scrolls to the titles under `letter`. A newer letter cancels the jump to an older one, so dragging along the
    /// index lands where the finger stops.
    private func jumpTo(_ letter: String) {
        jump?.cancel()
        jump = Task {
            guard let index = await model.position(of: letter, from: media), !Task.isCancelled else { return }
            position.scrollTo(id: index, anchor: .top)
        }
    }

    @ViewBuilder private var emptyState: some View {
        // A shortcut such as Favourites starts filtered; only filters chosen on top of it are worth clearing.
        if model.options.isFiltered, model.options != model.scope.initialOptions {
            EmptyState(
                String(localized: "No Matches", bundle: .module, comment: "Title when filters hide everything."),
                message: String(
                    localized: "Nothing in this library matches these filters.",
                    bundle: .module,
                    comment: "Explanation when filters hide everything."
                ),
                systemImage: "line.3.horizontal.decrease.circle",
                action: StateAction(
                    String(localized: "Clear Filters", bundle: .module, comment: "Button that turns off all filters.")
                ) {
                    model.options.unplayedOnly = false
                    model.options.favouritesOnly = false
                    model.options.genre = nil
                    model.options.year = nil
                }
            )
        } else {
            switch model.scope {
            case .library(let library):
                EmptyState(
                    String(localized: "This Library Is Empty", bundle: .module, comment: "Title for an empty library."),
                    message: String(
                        localized: "Movies and shows you add to it on your server appear here.",
                        bundle: .module,
                        comment: "Explanation for an empty library or collection."
                    ),
                    systemImage: library.kind.systemImage
                )
            case .genre:
                EmptyState(
                    String(localized: "Nothing in This Genre", bundle: .module, comment: "Title for an empty genre."),
                    message: String(
                        localized: "Movies and shows your server matches to this genre appear here.",
                        bundle: .module,
                        comment: "Explanation for an empty genre."
                    ),
                    systemImage: "theatermasks"
                )
            case .collections:
                EmptyState(
                    String(
                        localized: "No Collections", bundle: .module, comment: "Title when there are no collections."),
                    message: String(
                        localized: "Collections you make on your server appear here.",
                        bundle: .module,
                        comment: "Explanation when there are no collections."
                    ),
                    systemImage: "rectangle.stack"
                )
            case .collection:
                EmptyState(
                    String(
                        localized: "This Collection Is Empty", bundle: .module,
                        comment: "Title for an empty collection."),
                    message: String(
                        localized: "Movies and shows you add to it on your server appear here.",
                        bundle: .module,
                        comment: "Explanation for an empty library or collection."
                    ),
                    systemImage: "rectangle.stack"
                )
            case .shortcut(let shortcut):
                ShortcutEmptyState(shortcut: shortcut)
            case .person(let person):
                EmptyState(
                    String(
                        localized: "Nothing to Watch", bundle: .module,
                        comment: "Title on a person's page when nothing on the server features them."),
                    message: String(
                        localized: "Movies and shows with \(person.name) appear here once they're on your server.",
                        bundle: .module,
                        comment: "Explanation on a person's page when nothing on the server features them."
                    ),
                    systemImage: "person.crop.circle"
                )
            }
        }
    }

    /// What reloads the grid: new options, or a change to played marks or favourites.
    private struct ReloadKey: Hashable {
        let options: GridOptions
        let revision: Int
    }
}

/// The top of a person's page: their photo beside how many of their movies and shows are on the server.
private struct PersonHeader: View {
    let person: CastMember
    let total: Int
    @ScaledMetric(relativeTo: .title) private var size = 88.0

    var body: some View {
        HStack(spacing: Spacing.medium) {
            PersonPhoto(person: person) { photo in
                PersonPortrait(name: person.name, photo: photo)
            }
            .frame(width: size)
            Text(
                String(
                    localized: "\(total) movies and shows", bundle: .module,
                    comment: "A number of movies and shows: in Shortcuts, and on a person's page.")
            )
            .typography(.body)
            .foregroundStyle(.textSecondary)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}

/// One place in a grid: its poster once its page has loaded, a placeholder card until then. Coming on screen loads
/// its page, and the pages around it.
private struct GridPlace: View {
    let model: LibraryModel
    let index: Int
    @Environment(\.media) private var media

    var body: some View {
        Group {
            if let item = model.item(at: index) {
                PosterLink(item: item)
            } else {
                SkeletonCard(aspectRatio: 2 / 3)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(
                        String(localized: "Loading", bundle: .module, comment: "Spoken while content loads.")
                    )
            }
        }
        .task(id: model.generation) { await model.load(around: index, from: media) }
    }
}

/// The filter chips above a library grid: toggles for unwatched and favourites, then menus for genre and year. A
/// toggle the screen already implies, such as Unwatched on the Unwatched screen, is left out.
///
/// The toggles are a glass group, so their glass flows as selections change; the menus sit beside the group,
/// because a menu inside a glass group loses its own open and close morph.
private struct LibraryChips: View {
    @Bindable var model: LibraryModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: Spacing.xSmall) {
                toggles
                menus
            }
            #if !targetEnvironment(macCatalyst)
                .padding(.horizontal, Spacing.medium)
            #endif
            .padding(.vertical, Spacing.xSmall)
        }
        .scrollIndicators(.never)
    }

    private var toggles: some View {
        GlassChipGroup {
            if model.scope.offersUnwatchedChip {
                GlassChip(
                    String(
                        localized: "Unwatched", bundle: .module,
                        comment: "Unwatched: the library filter chip, and the Library tab's row and grid."),
                    systemImage: "circle.dashed",
                    isSelected: model.options.unplayedOnly
                ) { animate { model.options.unplayedOnly.toggle() } }
            }
            if model.scope.offersFavouritesChip {
                GlassChip(
                    String(
                        localized: "Favourites", bundle: .module,
                        comment: "Favourites: the library filter chip, and the Library tab's row and grid."),
                    systemImage: "heart",
                    isSelected: model.options.favouritesOnly
                ) { animate { model.options.favouritesOnly.toggle() } }
            }
        }
    }

    @ViewBuilder private var menus: some View {
        if !model.filters.genres.isEmpty {
            FilterMenu(
                title: String(localized: "Genre", bundle: .module, comment: "Library filter menu."),
                allTitle: String(localized: "All Genres", bundle: .module, comment: "Genre filter: no filter."),
                options: model.filters.genres,
                label: { $0 },
                selection: $model.options.genre
            )
        }
        if !model.filters.years.isEmpty {
            FilterMenu(
                title: String(localized: "Year", bundle: .module, comment: "Library filter menu."),
                allTitle: String(localized: "All Years", bundle: .module, comment: "Year filter: no filter."),
                options: model.filters.years,
                label: { String($0) },
                selection: $model.options.year
            )
        }
    }

    /// Makes a selection change inside Fakeflix's spring, so the chips and their neighbours move together.
    private func animate(_ change: () -> Void) {
        withAnimation(Motion.animation(reduceMotion: reduceMotion), change)
    }
}

/// The grid's order, as a menu in the toolbar: what to sort by, then which way round.
private struct SortMenu: View {
    let model: LibraryModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Menu {
            Picker(selection: sort) {
                ForEach(LibraryQuery.Sort.allCases, id: \.self) { sort in
                    Text(sort.title).tag(sort)
                }
            } label: {
                Text(
                    String(localized: "Sort By", bundle: .module, comment: "Heading of the sort options in a library."))
            }
            .pickerStyle(.inline)
            Picker(selection: ascending) {
                ForEach(model.options.sort.directions, id: \.self) { isAscending in
                    Text(model.options.sort.directionTitle(ascending: isAscending)).tag(isAscending)
                }
            } label: {
                Text(String(localized: "Order", bundle: .module, comment: "Heading of a library's sort directions."))
            }
            .pickerStyle(.inline)
        } label: {
            Label(
                String(localized: "Sort", bundle: .module, comment: "Toolbar button that opens a library's sort menu."),
                systemImage: "arrow.up.arrow.down"
            )
            #if targetEnvironment(macCatalyst)
                .macChip()
            #endif
        }
        .accessibilityValue(
            String(
                localized:
                    "\(model.options.sort.title), \(model.options.sort.directionTitle(ascending: model.options.ascending))",
                bundle: .module,
                comment:
                    "Spoken value of a library's sort button: what it sorts by, then which way, such as Name, A to Z."
            )
        )
    }

    /// What to sort by. Choosing another sort starts it its natural way round: names A to Z, everything else newest
    /// or highest first.
    private var sort: Binding<LibraryQuery.Sort> {
        Binding {
            model.options.sort
        } set: { sort in
            guard sort != model.options.sort else { return }
            animate { model.select(sort) }
        }
    }

    private var ascending: Binding<Bool> {
        Binding {
            model.options.ascending
        } set: { ascending in
            animate { model.options.ascending = ascending }
        }
    }

    private func animate(_ change: () -> Void) {
        withAnimation(Motion.animation(reduceMotion: reduceMotion), change)
    }
}

/// A glass menu chip for one filter, such as genre, that shows its choice once one is picked.
private struct FilterMenu<Option: Hashable>: View {
    let title: String
    let allTitle: String
    let options: [Option]
    let label: (Option) -> String
    @Binding var selection: Option?
    @Environment(\.accent) private var accent

    var body: some View {
        #if targetEnvironment(macCatalyst)
            menu.buttonStyle(.plain).menuIndicator(.hidden)
        #else
            // Clear glass while off, tinted prominent glass once a choice is made, like the toggle chips beside it.
            if selection == nil {
                // The glass style colours its label with the tint, so a plain label needs a plain tint.
                menu.buttonStyle(.glass).tint(.primary)
            } else {
                menu.buttonStyle(.glassProminent).tint(accent)
                    .rebuiltForAccent()
            }
        #endif
    }

    private var menu: some View {
        Menu {
            Picker(title, selection: $selection) {
                Text(allTitle).tag(Option?.none)
                ForEach(options, id: \.self) { option in
                    Text(label(option)).tag(Option?.some(option))
                }
            }
        } label: {
            HStack(spacing: Spacing.xxSmall + 2) {
                Text(selection.map(label) ?? title)
                Image(systemName: "chevron.down")
                    .imageScale(.small)
            }
            #if targetEnvironment(macCatalyst)
                .macChip(isSelected: selection != nil)
            #else
                .typography(.cardTitle)
                .frame(minHeight: 32)
            #endif
        }
    }
}

extension LibraryQuery.Sort {
    /// The two ways round, the natural one first: names A to Z, everything else newest or highest first.
    var directions: [Bool] {
        self == .name ? [true, false] : [false, true]
    }

    /// The name of one way round for this sort, such as "A to Z" or "Newest First".
    func directionTitle(ascending: Bool) -> String {
        switch (self, ascending) {
        case (.name, true):
            String(localized: "A to Z", bundle: .module, comment: "Library sort direction for names.")
        case (.name, false):
            String(localized: "Z to A", bundle: .module, comment: "Library sort direction for names.")
        case (.dateAdded, false), (.premiereDate, false):
            String(localized: "Newest First", bundle: .module, comment: "Library sort direction for dates.")
        case (.dateAdded, true), (.premiereDate, true):
            String(localized: "Oldest First", bundle: .module, comment: "Library sort direction for dates.")
        case (.rating, false):
            String(localized: "Highest First", bundle: .module, comment: "Library sort direction for ratings.")
        case (.rating, true):
            String(localized: "Lowest First", bundle: .module, comment: "Library sort direction for ratings.")
        }
    }

    /// The sort's name in the sort menu.
    var title: String {
        switch self {
        case .name:
            String(localized: "Name", bundle: .module, comment: "Library sort option: alphabetical.")
        case .dateAdded:
            String(localized: "Date Added", bundle: .module, comment: "Library sort option: newest additions first.")
        case .premiereDate:
            String(localized: "Release Date", bundle: .module, comment: "Library sort option: newest releases first.")
        case .rating:
            String(localized: "Rating", bundle: .module, comment: "Library sort option: highest rated first.")
        }
    }
}

#if DEBUG
    #Preview("Light") {
        TabStack { LibraryView(scope: .library(MockLibrary.libraries[0])) }
            .previewEnvironment()
    }

    #Preview("Dark") {
        TabStack { LibraryView(scope: .library(MockLibrary.libraries[0])) }
            .previewEnvironment()
            .preferredColorScheme(.dark)
    }

    #Preview("Largest text") {
        TabStack { LibraryView(scope: .library(MockLibrary.libraries[1])) }
            .previewEnvironment()
            .dynamicTypeSize(.accessibility5)
    }

    #Preview("Collection") {
        TabStack { LibraryView(scope: .collection(id: "collection-blender-open-movies", title: "Blender Open Movies")) }
            .previewEnvironment()
    }
#endif
