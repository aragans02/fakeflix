import JellyfinAPI
import SerafinCore
import SerafinDesign
import SerafinPlayback
import SwiftUI

// The audio screens use iOS-only navigation and controls; the package's macOS build, for tests, leaves them out.
#if os(iOS)

/// How far through a book the listener is, from the server's place or the one saved on this device, whichever is
/// newer, so books started for only a few minutes, which Jellyfin doesn't keep a place for, count as started.
struct BookProgress {
    let listenedTicks: Int
    let lastPlayed: Date?

    init(_ book: Audiobook) {
        var listened = book.listenedTicks
        var played = book.lastPlayed
        if let local = BookPositions.position(of: book.id),
            local.saved > (book.lastPlayed ?? .distantPast).addingTimeInterval(-60),
            let part = book.parts.firstIndex(where: { $0.id == local.itemID })
        {
            listened = book.parts[..<part].compactMap(\.runTimeTicks).reduce(0, +) + local.ticks
            played = max(local.saved, book.lastPlayed ?? .distantPast)
        }
        listenedTicks = listened
        lastPlayed = played
    }

    func isInProgress(_ book: Audiobook) -> Bool {
        listenedTicks > 0 && listenedTicks < (book.durationTicks ?? .max)
    }

    /// Whether the listener has got to the end, or near enough.
    func isFinished(_ book: Audiobook) -> Bool {
        (fraction(book) ?? 0) >= 0.98
    }

    func fraction(_ book: Audiobook) -> Double? {
        guard let total = book.durationTicks, total > 0 else { return nil }
        return min(1, Double(listenedTicks) / Double(total))
    }
}

/// The Books tab: audiobooks from the server's books libraries, plappa-style.
struct BooksTab: View {
    @State private var path: [AudioRoute] = []

    var body: some View {
        NavigationStack(path: $path) {
            BooksHome()
                .themeBackground()
                .hidesBarInBackground()
                .navigationDestination(for: AudioRoute.self) { route in
                    AudioDestination(route: route)
                }
        }
    }
}

/// The Books tab's first screen: Continue Listening, then every book.
private struct BooksHome: View {
    enum Sort: Hashable { case title, author, added, recent }
    enum Show: Hashable { case all, unfinished, finished, downloaded }

    @Environment(\.audioLibrary) private var library
    @Environment(\.artwork) private var artwork
    @Environment(AudioEngine.self) private var audio: AudioEngine?
    @State private var books: Loadable<[Audiobook]> = .loading
    @State private var series: [BookSeries] = []
    @State private var isOffline = false
    @Environment(AudioDownloads.self) private var downloads: AudioDownloads?
    @State private var sort = Sort.title
    @State private var show = Show.all
    @State private var filter = ""

    var body: some View {
        content
            .navigationTitle(String(localized: "Books", bundle: .module, comment: "Title of the books tab."))
            #if targetEnvironment(macCatalyst)
                .toolbar(removing: .title)
            #else
                .searchable(
                    text: $filter,
                    prompt: String(
                        localized: "Search title or author", bundle: .module, comment: "Prompt of the books filter.")
                )
                .toolbar { toolbar }
                .profileToolbar()
            #endif
            .task { await load() }
            .onChange(of: NetworkWatcher.shared.connection.isOnline) { Task { await load() } }
            .refreshable {
                await LibraryRepository.readingFresh { await load() }
            }
            .onLibraryRefresh { await load() }
            // Listening moves the books along: their progress reloads once the server has it.
            .onChange(of: audio?.progressGeneration) {
                Task {
                    try? await Task.sleep(for: .seconds(1))
                    await LibraryRepository.readingFresh { await load() }
                }
            }
    }

    @ViewBuilder private var content: some View {
        switch books {
        case .loading:
            Skeleton(.list(thumbnail: 64))
        case .failed(let message):
            AudioUnavailable(
                title: String(localized: "Couldn't Load Books", bundle: .module, comment: "Books tab failure title."),
                symbol: "exclamationmark.triangle", message: message
            ) { Task { await load() } }
        case .loaded(let all) where all.isEmpty:
            AudioUnavailable(
                title: String(localized: "No Audiobooks", bundle: .module, comment: "Books tab empty title."),
                symbol: "headphones",
                message: String(
                    localized: "Add a Books library with your audiobooks to your Jellyfin server and they show here.",
                    bundle: .module, comment: "Books tab empty message."))
        case .loaded(let all):
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    #if targetEnvironment(macCatalyst)
                        macHeader(count: all.count)
                    #endif
                    if isOffline {
                        OfflineChip(title: OfflineChip.offline) { Task { await load() } }
                            .padding(.horizontal, Spacing.page)
                    }
                    let listening = all.filter { BookProgress($0).isInProgress($0) }
                        .sorted {
                            (BookProgress($0).lastPlayed ?? .distantPast) > (BookProgress($1).lastPlayed ?? .distantPast)
                        }
                    if !listening.isEmpty, filter.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            Text(
                                String(
                                    localized: "Continue Listening", bundle: .module,
                                    comment: "Row of books the user has started."))
                                .font(.title2.bold())
                                .padding(.horizontal, Spacing.page)
                                .accessibilityAddTraits(.isHeader)
                            ScrollView(.horizontal) {
                                LazyHStack(alignment: .top, spacing: Self.rowSpacing) {
                                    ForEach(listening) { book in
                                        ContinueCard(book: book).frame(width: 160)
                                    }
                                }
                                .padding(.horizontal, Spacing.page)
                            }
                            .scrollClipDisabled()
                        }
                    }
                    if !series.isEmpty, filter.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            Text(String(localized: "Series", bundle: .module, comment: "Row of book series."))
                                .font(.title2.bold())
                                .padding(.horizontal, Spacing.page)
                                .accessibilityAddTraits(.isHeader)
                            ScrollView(.horizontal) {
                                LazyHStack(alignment: .top, spacing: Self.rowSpacing) {
                                    ForEach(series) { one in SeriesCard(series: one) }
                                }
                                .padding(.horizontal, Spacing.page)
                            }
                            .scrollClipDisabled()
                            .scrollIndicators(.hidden)
                        }
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        if !listening.isEmpty, filter.isEmpty {
                            Text(String(localized: "All Books", bundle: .module, comment: "Heading over every book."))
                                .font(.title2.bold())
                                .padding(.bottom, 8)
                                .accessibilityAddTraits(.isHeader)
                        }
                        let books = shown(all)
                        if books.isEmpty {
                            nothingShown
                        } else {
                            #if targetEnvironment(macCatalyst)
                                LazyVGrid(
                                    columns: [GridItem(.adaptive(minimum: 160), spacing: Spacing.large, alignment: .top)],
                                    alignment: .leading, spacing: Spacing.large
                                ) {
                                    ForEach(books) { MacBookCard(book: $0) }
                                }
                            #else
                                LazyVStack(alignment: .leading, spacing: 0) {
                                    ForEach(books) { book in
                                        BookRow(book: book)
                                    }
                                }
                            #endif
                        }
                    }
                    .padding(.horizontal, Spacing.page)
                }
                .padding(.bottom, 24)
            }
        }
    }

    /// Why no books are listed: the search matches none, or the filter leaves none, with a button that lifts it.
    @ViewBuilder private var nothingShown: some View {
        let term = filter.trimmingCharacters(in: .whitespaces)
        if term.isEmpty {
            ContentUnavailableView {
                Label(
                    String(localized: "No Books Here", bundle: .module, comment: "Title when a filter leaves no books."),
                    systemImage: "line.3.horizontal.decrease")
            } description: {
                Text(
                    String(
                        localized: "None of your books match this filter.", bundle: .module,
                        comment: "Explanation when a filter leaves no books."))
            } actions: {
                Button(
                    String(localized: "Show All Books", bundle: .module, comment: "Button that lifts the books filter.")
                ) {
                    withAnimation(.snappy) { show = .all }
                }
                .buttonStyle(.bordered)
            }
        } else {
            ContentUnavailableView.search(text: term)
        }
    }

    #if targetEnvironment(macCatalyst)
        private static let rowSpacing = Spacing.large

        /// The page's name, how many books there are, and the search, filter and order, in the page itself.
        private func macHeader(count: Int) -> some View {
            HStack(spacing: Spacing.small) {
                Text(String(localized: "Books", bundle: .module, comment: "Title of the books tab."))
                    .font(.system(size: 28, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Text(count, format: .number)
                    .font(.system(size: 17))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .padding(.trailing, Spacing.xSmall)
                Menu {
                    showPicker.pickerStyle(.inline)
                } label: {
                    Label(
                        String(localized: "Show", bundle: .module, comment: "Menu of book filters."),
                        systemImage: "line.3.horizontal.decrease"
                    )
                    .macChip(isSelected: show != .all)
                }
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                Spacer(minLength: 0)
                HStack(spacing: Spacing.xSmall) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField(
                        String(
                            localized: "Search title or author", bundle: .module,
                            comment: "Prompt of the books filter."), text: $filter
                    )
                    .textFieldStyle(.plain)
                }
                .font(.system(size: 13))
                .padding(.horizontal, Spacing.small)
                .frame(width: 220, height: 32)
                .background(.primary.opacity(0.08), in: .capsule)
                Menu {
                    sortPicker.pickerStyle(.inline)
                } label: {
                    Label(
                        String(localized: "Sort", bundle: .module, comment: "Button that opens the sort menu."),
                        systemImage: "arrow.up.arrow.down"
                    )
                    .macChip()
                }
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
            }
            .padding(.horizontal, Spacing.page)
            .padding(.top, Spacing.xSmall)
        }
    #else
        private static let rowSpacing: CGFloat = 16
    #endif

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Menu {
                sortPicker
                showPicker
            } label: {
                // Filled while a filter hides some books, so a short list isn't a mystery.
                Image(systemName: "line.3.horizontal.decrease.circle\(show == .all ? "" : ".fill")")
                    .accessibilityLabel(String(localized: "Sort and Filter", bundle: .module, comment: "Menu button."))
            }
        }
    }

    private var sortPicker: some View {
        Picker(selection: $sort) {
            Text(String(localized: "Title", bundle: .module, comment: "Sort order.")).tag(Sort.title)
            Text(String(localized: "Author", bundle: .module, comment: "Sort order.")).tag(Sort.author)
            Text(String(localized: "Recently Added", bundle: .module, comment: "Sort order.")).tag(Sort.added)
            Text(String(localized: "Recently Played", bundle: .module, comment: "Sort order.")).tag(Sort.recent)
        } label: {
            Label(
                String(localized: "Sort By", bundle: .module, comment: "Menu of sort orders."),
                systemImage: "arrow.up.arrow.down")
        }
    }

    private var showPicker: some View {
        Picker(selection: $show) {
            Text(String(localized: "All", bundle: .module, comment: "Filter of books.")).tag(Show.all)
            Text(String(localized: "Not Finished", bundle: .module, comment: "Filter of books.")).tag(Show.unfinished)
            Text(String(localized: "Finished", bundle: .module, comment: "Filter of books.")).tag(Show.finished)
            Text(String(localized: "Downloaded", bundle: .module, comment: "Filter of books.")).tag(Show.downloaded)
        } label: {
            Label(
                String(localized: "Show", bundle: .module, comment: "Menu of book filters."),
                systemImage: "line.3.horizontal.decrease")
        }
    }

    private func shown(_ all: [Audiobook]) -> [Audiobook] {
        let term = filter.trimmingCharacters(in: .whitespaces)
        let matching = all.filter { book in
            switch show {
            case .all: true
            case .unfinished: !book.isFinished || BookProgress(book).isInProgress(book)
            case .finished: book.isFinished
            case .downloaded: downloads?.areDownloaded(book.parts) == true
            }
        }
        .filter {
            term.isEmpty || $0.title.localizedCaseInsensitiveContains(term)
                || ($0.author ?? "").localizedCaseInsensitiveContains(term)
        }
        return matching.sorted { a, b in
            switch sort {
            case .title:
                return a.title.localizedStandardCompare(b.title) == .orderedAscending
            case .author:
                let order = (a.author ?? "").localizedStandardCompare(b.author ?? "")
                return order == .orderedSame
                    ? a.title.localizedStandardCompare(b.title) == .orderedAscending : order == .orderedAscending
            case .added:
                return (a.added ?? .distantPast) > (b.added ?? .distantPast)
            case .recent:
                return (BookProgress(a).lastPlayed ?? .distantPast) > (BookProgress(b).lastPlayed ?? .distantPast)
            }
        }
    }

    /// The series as they look with only what's downloaded: each with its downloaded books, and none left empty.
    private static func downloaded(_ series: [BookSeries], _ downloads: AudioDownloads?) -> [BookSeries] {
        guard let downloads else { return [] }
        return series.compactMap { entry in
            let books = entry.books.filter { downloads.areDownloaded($0.parts) }
            return books.isEmpty ? nil : BookSeries(id: entry.id, name: entry.name, books: books)
        }
    }

    private func load() async {
        guard let library else { return books = .loaded([]) }
        // No connection at all: straight to what's downloaded, without waiting for the server to time out.
        if !NetworkWatcher.shared.connection.isOnline {
            let saved = downloads?.books ?? []
            isOffline = true
            books = saved.isEmpty ? .failed(OfflineText.nothingSaved) : .loaded(saved)
            series = Self.downloaded(series, downloads)
            return
        }
        do {
            var found: [Audiobook] = []
            for view in try await library.audioViews(.books) {
                found += try await library.audiobooks(in: view.id)
            }
            books = .loaded(found)
            isOffline = false
            // Covers further down load while the screen is quiet.
            if let artwork {
                let covers = found.map(\.first)
                LoadScheduler.shared.schedule(.next, key: "book-covers", cooldown: .seconds(300)) {
                    await artwork.prefetch(.poster, of: covers, limit: 120)
                }
            }
            if let playlists = try? await library.bookPlaylists() {
                series = BookSeries.make(from: playlists, books: found)
            }
        } catch is CancellationError {
        } catch {
            if case .loaded = books, !isOffline { return }
            // With no server, the downloaded books still play.
            if let saved = downloads?.books, !saved.isEmpty {
                isOffline = true
                books = .loaded(saved)
                series = Self.downloaded(series, downloads)
                return
            }
            books = .failed(UserMessage(error).message)
        }
    }
}

/// A book's cover with how far through it the listener is.
struct BookCover: View {
    let book: Audiobook
    var cornerRadius: CGFloat = 10
    /// A thin bar along the bottom for progress and a small tick, for list rows.
    var compact = false
    #if targetEnvironment(macCatalyst)
        /// The Mac draws its own progress bars with a track around them, too much to lay over a cover.
        private var hasThinBar: Bool { true }
    #else
        private var hasThinBar: Bool { compact }
    #endif
    private var progress: BookProgress { BookProgress(book) }

    var body: some View {
        AudioCover(item: book.first, cornerRadius: cornerRadius, symbol: "book.closed")
            .overlay(alignment: .bottom) {
                if hasThinBar, progress.isInProgress(book), let fraction = progress.fraction(book) {
                    GeometryReader { proxy in
                        Rectangle()
                            .fill(.tint)
                            .frame(width: proxy.size.width * fraction, height: 4)
                            .frame(maxHeight: .infinity, alignment: .bottom)
                    }
                    .clipShape(.rect(cornerRadius: cornerRadius, style: .continuous))
                } else if progress.isInProgress(book), let fraction = progress.fraction(book) {
                    ProgressView(value: fraction)
                        .progressViewStyle(.linear)
                        .tint(.white)
                        .padding(8)
                        .background(.black.opacity(0.35), in: .capsule)
                        .padding(8)
                }
            }
            .overlay(alignment: .topTrailing) {
                if book.isFinished, !progress.isInProgress(book) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(compact ? .subheadline : .title3)
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .tint)
                        .padding(6)
                }
            }
    }
}

/// A book in the list: cover, title, author, how long it is or how much is left, and year.
struct BookRow: View {
    let book: Audiobook
    @Environment(AudioDownloads.self) private var downloads: AudioDownloads?

    var body: some View {
        AudioLink(AudioRoute.book(book)) {
            HStack(spacing: 14) {
                BookCover(book: book, cornerRadius: 6, compact: true)
                    .frame(width: 76)
                VStack(alignment: .leading, spacing: 4) {
                    Text(book.title)
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    if let author = book.author {
                        Label(author, systemImage: "pencil")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    if let time {
                        Text(time)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if downloads?.areDownloaded(book.parts) == true {
                        Label(
                            String(localized: "Downloaded", bundle: .module, comment: "Marker on a book."),
                            systemImage: "arrow.down.circle.fill"
                        )
                        .font(.caption)
                        .foregroundStyle(.tint)
                    }
                }
                Spacer(minLength: 8)
                if let year = book.year {
                    Text(String(year))
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.tint)
                }
            }
            .padding(.vertical, 8)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .accessibilityElement(children: .combine)
    }

    /// How much is left of a started book, that it's finished, or how long it is.
    private var time: String? {
        let progress = BookProgress(book)
        if book.isFinished, !progress.isInProgress(book) {
            return String(localized: "Finished", bundle: .module, comment: "A book heard to the end.")
        }
        guard let total = book.durationTicks else { return nil }
        guard progress.isInProgress(book) else { return AudioTime.length(Ticks.duration(total)) }
        let left = AudioTime.length(Ticks.duration(total - progress.listenedTicks))
        return String(localized: "\(left) left", bundle: .module, comment: "Time left in a book.")
    }
}

/// A series in the Books tab: its first book's cover, its name and how many books.
private struct SeriesCard: View {
    let series: BookSeries

    var body: some View {
        AudioLink(AudioRoute.bookSeries(series)) {
            VStack(alignment: .leading, spacing: 6) {
                ZStack(alignment: .topTrailing) {
                    // The next books peek out behind the first, like a stack.
                    ForEach(Array(series.books.prefix(3).enumerated().reversed()), id: \.offset) { offset, book in
                        BookCover(book: book)
                            .offset(x: CGFloat(offset) * 6, y: CGFloat(-offset) * 6)
                            .opacity(offset == 0 ? 1 : 0.55)
                    }
                }
                .padding(.top, 12)
                .padding(.trailing, 12)
                Text(series.name)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                Text(String(localized: "\(series.books.count) books", bundle: .module, comment: "Books in a series."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(width: 140, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }
}

/// A series' books in order, with Play from where you are.
struct BookSeriesView: View {
    let series: BookSeries
    @Environment(AudioEngine.self) private var audio: AudioEngine?

    /// The book to carry on with: the first not finished, in series order.
    private var next: Audiobook? {
        series.books.first { !BookProgress($0).isFinished($0) } ?? series.books.first
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(series.name)
                    .font(.largeTitle.bold())
                Text(String(localized: "\(series.books.count) books", bundle: .module, comment: "Books in a series."))
                    .foregroundStyle(.secondary)
                if let next {
                    Button {
                        audio?.play(book: next)
                    } label: {
                        Label(
                            String(localized: "Play \(next.title)", bundle: .module, comment: "Plays the next book of a series."),
                            systemImage: "play.fill"
                        )
                        .lineLimit(1)
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glassProminent)
                    .controlSize(.large)
                }
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(series.books.enumerated()), id: \.element.id) { offset, book in
                        HStack(alignment: .center, spacing: 10) {
                            Text("\(offset + 1)")
                                .font(.title3.bold().monospacedDigit())
                                .foregroundStyle(.secondary)
                                .frame(width: 26, alignment: .leading)
                            BookRow(book: book)
                        }
                    }
                }
            }
            .padding()
        }
        .navigationBarTitleDisplayMode(.inline)
    }
}

#if targetEnvironment(macCatalyst)
    /// The books being listened to, latest first, for the Mac's Home.
    struct ContinueListeningRow: View {
        @Environment(\.audioLibrary) private var library
        @Environment(AudioEngine.self) private var audio: AudioEngine?
        @State private var books: [Audiobook] = []

        var body: some View {
            Group {
                if books.isEmpty {
                    // Something to hang the loading on until there are books.
                    Color.clear.frame(height: 0)
                } else {
                    MediaRow(
                        String(
                            localized: "Continue Listening", bundle: .module,
                            comment: "Row of books the user has started."), style: .posters, items: books
                    ) { ContinueCard(book: $0) }
                }
            }
            .task(id: audio?.progressGeneration) {
                guard let all = try? await library?.audiobooks(in: nil) else { return }
                books = all.filter { BookProgress($0).isInProgress($0) }
                    .sorted {
                        (BookProgress($0).lastPlayed ?? .distantPast)
                            > (BookProgress($1).lastPlayed ?? .distantPast)
                    }
            }
        }
    }
#endif

#if targetEnvironment(macCatalyst)
    /// A book in the Mac's grid: its cover, with a button over it under the pointer that plays it.
    private struct MacBookCard: View {
        let book: Audiobook
        @State private var isPointerInside = false
        @Environment(AudioEngine.self) private var audio: AudioEngine?

        var body: some View {
            AudioLink(AudioRoute.book(book)) {
                VStack(alignment: .leading, spacing: Spacing.xSmall) {
                    BookCover(book: book).cardHoverEffect()
                    VStack(alignment: .leading, spacing: 2) {
                        Text(book.title).typography(.cardTitle).foregroundStyle(.textPrimary).lineLimit(2)
                        if let author = book.author {
                            Text(author).typography(.caption).foregroundStyle(.textSecondary).lineLimit(1)
                        }
                    }
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .overlay(alignment: .top) {
                Color.clear.aspectRatio(1, contentMode: .fit).overlay(alignment: .bottomTrailing) {
                    if isPointerInside {
                        Button {
                            audio?.play(book: book)
                        } label: {
                            Image(systemName: "play.fill")
                                .font(.system(size: 16))
                                .foregroundStyle(.black)
                                .frame(width: 40, height: 40)
                                .background(.white, in: .circle)
                                .contentShape(.circle)
                        }
                        .buttonStyle(.card)
                        .pointerLift()
                        .padding(10)
                        .accessibilityLabel(
                            String(localized: "Play", bundle: .module, comment: "Button that starts playback."))
                    }
                }
            }
            .onHover { isPointerInside = $0 }
        }
    }
#endif

/// A started book, with a button that carries on listening.
private struct ContinueCard: View {
    let book: Audiobook
    @Environment(AudioEngine.self) private var audio: AudioEngine?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            AudioLink(AudioRoute.book(book)) {
                BookCover(book: book)
                    #if targetEnvironment(macCatalyst)
                        .cardHoverEffect()
                    #endif
            }
            .buttonStyle(.plain)
            #if targetEnvironment(macCatalyst)
                .overlay(alignment: .bottomTrailing) { resumeButton }
            #endif
            .accessibilityLabel(remaining.isEmpty ? book.title : "\(book.title), \(remaining)")
            Text(book.title)
                .font(.subheadline.weight(.medium))
                .lineLimit(1)
            HStack {
                Text(remaining)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                #if !targetEnvironment(macCatalyst)
                    Spacer()
                    Button {
                        audio?.play(book: book)
                    } label: {
                        Image(systemName: "play.fill")
                            .accessibilityLabel(String(localized: "Resume", bundle: .module, comment: "Button."))
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)
                #endif
            }
        }
        #if targetEnvironment(macCatalyst)
            .frame(maxWidth: .infinity)
        #else
            .frame(width: 160)
        #endif
    }

    #if targetEnvironment(macCatalyst)
        private var resumeButton: some View {
            Button {
                audio?.play(book: book)
            } label: {
                Image(systemName: "play.fill")
                    .font(.system(size: 15))
                    .foregroundStyle(.black)
                    .frame(width: 36, height: 36)
                    .background(.white, in: .circle)
                    .contentShape(.circle)
            }
            .buttonStyle(.card)
            .pointerLift()
            .padding(12)
            .accessibilityLabel(String(localized: "Resume", bundle: .module, comment: "Button."))
        }
    #endif

    private var remaining: String {
        guard let total = book.durationTicks else { return "" }
        let left = AudioTime.length(Ticks.duration(total - BookProgress(book).listenedTicks))
        return String(localized: "\(left) left", bundle: .module, comment: "Time left in a book, such as 3 hr left.")
    }
}

/// A book: cover, Play or Resume, what it's about, and its chapters.
struct BookView: View {
    let book: Audiobook
    @Environment(\.audioLibrary) private var library
    @Environment(AudioEngine.self) private var audio: AudioEngine?
    @State private var detailed: [BaseItemDto]?
    @State private var showsWholeOverview = false
    @State private var isScrolled = false
    @Environment(\.dismiss) private var dismiss

    private var parts: [BaseItemDto] { detailed ?? book.parts }
    #if targetEnvironment(macCatalyst)
        private static let overviewWidth: CGFloat = 860
    #else
        private static let overviewWidth = CGFloat.infinity
    #endif
    /// The chapters with how long each runs, worked out once for the parts: a long book has thousands, and doing it
    /// for every row as it's drawn froze the page.
    @State private var listed: [(chapter: AudioChapter, length: Duration)] = []
    @State private var listedFor: [String] = []

    private func listChapters() {
        // The parts come without their chapters at first, so how many each has counts as a change too.
        let source = parts.map { "\($0.id ?? "") \($0.chapters?.count ?? 0)" }
        guard source != listedFor || listed.isEmpty else { return }
        listedFor = source
        let chapters = AudioEngine.chapters(of: parts)
        listed = chapters.indices.map { i in
            let chapter = chapters[i]
            let end =
                i + 1 < chapters.count && chapters[i + 1].part == chapter.part
                ? chapters[i + 1].start : Ticks.duration(parts[chapter.part].runTimeTicks ?? 0)
            return (chapter, end - chapter.start)
        }
    }
    private var isThisBookPlaying: Bool {
        audio?.kind == .audiobook && audio?.queue.map(\.id) == book.parts.map(\.id)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                #if targetEnvironment(macCatalyst)
                    MacMusicHeader(
                        kind: String(localized: "Audiobook", bundle: .module, comment: "Kind of item on a card."),
                        title: book.title
                    ) {
                        BookCover(book: book, cornerRadius: 10)
                    } details: {
                        VStack(alignment: .leading, spacing: 4) {
                            if let author = book.author { Text(author) }
                            Text(summary).foregroundStyle(.secondary)
                        }
                    } buttons: {
                        buttons.frame(maxWidth: 260)
                    }
                #else
                    BookCover(book: book, cornerRadius: 14)
                        .frame(maxWidth: 260)
                        .shadow(color: .black.opacity(0.25), radius: 20, y: 10)
                        .padding(.top, 8)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(book.title)
                            .font(.title2.bold())
                        if let author = book.author {
                            Text(author)
                                .font(.title3)
                                .foregroundStyle(.tint)
                        }
                        Text(summary)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    buttons
                #endif
                if let overview = book.first.overview, !overview.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(overview)
                            .font(.callout)
                            .lineLimit(showsWholeOverview ? nil : 4)
                        Button(
                            showsWholeOverview
                                ? String(localized: "Less", bundle: .module, comment: "Button that shortens text.")
                                : String(localized: "More", bundle: .module, comment: "Button that shows all text.")
                        ) {
                            withAnimation(.snappy) { showsWholeOverview.toggle() }
                        }
                        .font(.callout.weight(.semibold))
                    }
                    .frame(maxWidth: Self.overviewWidth, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                chapterList
            }
            .padding(.horizontal, Spacing.page)
            .padding(.bottom, 24)
            #if !targetEnvironment(macCatalyst)
                .readableWidth()
            #endif
        }
        .navigationBarTitleDisplayMode(.inline)
        .pageBar(book.title, after: 300, isScrolled: $isScrolled, play: playFromBar)
        .toolbar {
            ToolbarItem(placement: .primaryAction) { DownloadToolbarButton(items: parts) }
        }
        .task { await loadDetails() }
        .onAppear(perform: listChapters)
        .onChange(of: detailed?.count) { listChapters() }
    }

    private var buttons: some View {
        HStack(spacing: 12) {
            Button {
                if isThisBookPlaying {
                    audio?.togglePlayPause()
                } else {
                    audio?.play(book: book)
                }
            } label: {
                Label(playTitle, systemImage: isThisBookPlaying && audio?.isPlaying == true
                    ? "pause.fill" : "play.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
            Menu {
                DownloadMenuItems(items: parts)
                if book.isFinished || BookProgress(book).isInProgress(book) {
                    Button {
                        Task { await mark(played: false) }
                    } label: {
                        Label(
                            String(
                                localized: "Start Over", bundle: .module,
                                comment: "Menu item that clears a book's progress."),
                            systemImage: "arrow.counterclockwise")
                    }
                }
                if !book.isFinished {
                    Button {
                        Task { await mark(played: true) }
                    } label: {
                        Label(
                            String(
                                localized: "Mark as Finished", bundle: .module,
                                comment: "Menu item that marks a book heard."),
                            systemImage: "checkmark.circle")
                    }
                }
            } label: {
                Image(systemName: "ellipsis")
                    #if targetEnvironment(macCatalyst)
                        .macChip()
                    #else
                        .frame(width: 24, height: 24)
                    #endif
                    .accessibilityLabel(String(localized: "More", bundle: .module, comment: "Menu button."))
            }
            #if targetEnvironment(macCatalyst)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
            #else
                .buttonStyle(.glass)
            #endif
        }
        .controlSize(.large)
    }

    /// Plays the book from the bar, or nil while it's playing, which needs no button.
    private var playFromBar: (() -> Void)? {
        guard !isThisBookPlaying else { return nil }
        return { audio?.play(book: book) }
    }

    private var playTitle: String {
        if isThisBookPlaying, audio?.isPlaying == true {
            return String(localized: "Pause", bundle: .module, comment: "Button that pauses playback.")
        }
        if BookProgress(book).isInProgress(book) || isThisBookPlaying {
            return String(localized: "Resume", bundle: .module, comment: "Button that carries on a book.")
        }
        return String(localized: "Play", bundle: .module, comment: "Button that starts playback.")
    }

    private var summary: String {
        var parts: [String] = []
        if let year = book.year { parts.append(String(year)) }
        if let total = book.durationTicks {
            parts.append(AudioTime.clock(Ticks.duration(total)))
            if BookProgress(book).isInProgress(book) {
                let left = AudioTime.length(Ticks.duration(total - BookProgress(book).listenedTicks))
                parts.append(String(localized: "\(left) left", bundle: .module, comment: "Time left in a book."))
            }
        }
        if book.isFinished {
            parts.append(String(localized: "Finished", bundle: .module, comment: "A book heard to the end."))
        }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder private var chapterList: some View {
        if listed.count > 1 {
            LazyVStack(alignment: .leading, spacing: 0) {
                Text(String(localized: "Chapters", bundle: .module, comment: "Heading over a book's chapters."))
                    .font(.title2.bold())
                    .padding(.bottom, 8)
                    .accessibilityAddTraits(.isHeader)
                ForEach(listed, id: \.chapter.id) { entry in
                    BookChapterRow(
                        chapter: entry.chapter, length: entry.length, bookPartIDs: book.parts.map(\.id)
                    ) {
                        audio?.play(
                            book: Audiobook(id: book.id, parts: parts, folderName: book.folderName), from: entry.chapter)
                    }
                }
            }
        }
    }

    private func loadDetails() async {
        guard let library, detailed == nil, book.parts.count <= 40 else { return }
        var loaded: [BaseItemDto] = []
        for part in book.parts {
            guard let id = part.id, let item = try? await library.audioItem(id: id) else { return }
            loaded.append(item)
        }
        detailed = loaded
    }

    private func mark(played: Bool) async {
        guard let library else { return }
        BookPositions.remove(book.id)
        for part in book.parts {
            guard let id = part.id else { continue }
            _ = try? await (played ? library.markPlayed(id: id) : library.markUnplayed(id: id))
        }
        await library.refreshAudio()
        // Back to the list, which loads the book's new progress.
        dismiss()
    }
}
#endif

/// A chapter in a book's list: number, title and length, and while this book plays, a speaker on the chapter playing.
/// On its own so that only the rows on screen follow playback, not the whole list.
private struct BookChapterRow: View {
    let chapter: AudioChapter
    let length: Duration
    let bookPartIDs: [String?]
    let play: () -> Void
    @Environment(AudioEngine.self) private var audio: AudioEngine?

    private var isCurrent: Bool {
        guard let audio, audio.kind == .audiobook, audio.currentChapter?.id == chapter.id else { return false }
        return audio.queue.map(\.id) == bookPartIDs
    }

    var body: some View {
        let current = isCurrent
        Button(action: play) {
            HStack(spacing: 14) {
                Group {
                    if current {
                        Image(systemName: "speaker.wave.2.fill")
                            .symbolEffect(.variableColor.iterative, isActive: audio?.isPlaying == true)
                    } else {
                        Text(String(chapter.id + 1))
                    }
                }
                .font(.body.monospacedDigit())
                .foregroundStyle(current ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                .frame(minWidth: 28, alignment: .leading)
                Text(chapter.displayTitle)
                    .foregroundStyle(current ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                Text(AudioTime.clock(length))
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 12)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        Divider()
    }
}
