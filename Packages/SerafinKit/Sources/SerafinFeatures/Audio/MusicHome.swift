import JellyfinAPI
import SerafinCore
import SerafinDesign
import SerafinPlayback
import SwiftUI

// The audio screens use iOS-only navigation and controls; the package's macOS build, for tests, leaves them out.
#if os(iOS)

    /// The Music tab: a home laid out like a streaming service's, with shortcuts, mixes made for the listener, recents
    /// and new albums, and the lists, search and mixes behind it.
    struct MusicTab: View {
        @State private var path: [AudioRoute] = []
        @State private var viewID: String?
        @State private var model = MusicHomeModel()

        var body: some View {
            NavigationStack(path: $path) {
                MusicHome(viewID: $viewID)
                    .navigationDestination(for: AudioRoute.self) { route in
                        AudioDestination(route: route)
                    }
            }
            .environment(\.musicViewID, viewID)
            .environment(model)
            // Go to Album or Artist, from the player or a song's menu.
            .onChange(of: AudioNavigator.shared.pending, initial: true) {
                guard let route = AudioNavigator.shared.take(), path.last != route else { return }
                path.append(route)
            }
        }
    }

    /// The screen for a route in the Music or Books tab.
    struct AudioDestination: View {
        let route: AudioRoute

        var body: some View {
            page.themeBackground()
        }

        @ViewBuilder private var page: some View {
            switch route {
            case .album(let album): AlbumView(album: album)
            case .artist(let artist): ArtistView(artist: artist)
            case .book(let book): BookView(book: book)
            case .musicSection(let section): MusicSectionView(section: section)
            case .genre(let genre): GenreView(genre: genre)
            case .playlist(let playlist): PlaylistView(playlist: playlist)
            case .mix(let mix): MixView(mix: mix)
            case .musicSearch: MusicSearchView()
            case .imports: ImportsView()
            case .bookSeries(let series): BookSeriesView(series: series)
            case .importDetail(let saved): ImportDetailView(saved: saved)
            case .remoteArtist(let artist): RemoteArtistView(artist: artist)
            }
        }
    }

    // MARK: - Model

    /// What the Music home shows, loaded together, with the mixes made from the library's songs. On Repeat is
    /// brought up to date here, at most every half hour unless the listener pulls to refresh.
    @Observable @MainActor final class MusicHomeModel {
        private(set) var isLoaded = false
        private(set) var recentlyPlayed: [BaseItemDto] = []
        private(set) var recentlyAdded: [BaseItemDto] = []
        private(set) var playlists: [BaseItemDto] = []
        private(set) var onRepeat: BaseItemDto?
        private(set) var artistMixes: [MusicMix] = []
        private(set) var dailyMixes: [MusicMix] = []
        /// What suits this time of day, once there's a habit to go by.
        private var moment: Moment?
        /// The mix for now, such as Friday Evening Mix.
        var momentMix: MusicMix? { isMomentCurrent ? moment?.mix : nil }
        /// The playlists, those usually played at this time of day first.
        var playlistsForNow: [BaseItemDto] {
            guard isMomentCurrent, let usual = moment?.playlists else { return playlists }
            let first = usual.compactMap { name in playlists.first { $0.name == name } }
            return first + playlists.filter { playlist in !first.contains { $0.id == playlist.id } }
        }
        private var isMomentCurrent: Bool { HabitStore.isLearning && moment?.stretch == HabitMoment(.now).stretch }
        /// Whether the home was made for an earlier part of the day.
        var isFromEarlier: Bool { moment.map { $0.stretch != HabitMoment(.now).stretch } ?? false }

        /// What suits one part of one day.
        private struct Moment: Codable {
            var stretch: Int
            var mix: MusicMix?
            var playlists: [String]

            init(_ habits: MusicHabits, songs: [BaseItemDto]) {
                stretch = habits.moment.stretch
                mix = habits.mix(
                    title: MomentWords.title(habits.moment), label: MomentWords.label(habits.moment.part), from: songs)
                playlists = habits.sources
            }
        }

        /// A mix for each of the library's genres, for browsing.
        private(set) var genres: [MusicMix] = []
        private var lastLoad: (viewID: String?, at: Date)?
        /// Whether the home was last made from the downloads, with no connection.
        private(set) var isOffline = false

        /// The home as it last showed, kept on the device so the tab opens with it at once, before the server
        /// answers.
        private struct Snapshot: Codable {
            var viewID: String?
            var recentlyPlayed: [BaseItemDto]
            var recentlyAdded: [BaseItemDto]
            var playlists: [BaseItemDto]
            var onRepeat: BaseItemDto?
            var artistMixes: [MusicMix]
            var dailyMixes: [MusicMix]
            var genres: [MusicMix]
            var moment: Moment?
        }

        private static func snapshotFile(for userID: String) -> URL? {
            guard ItemID.isPlain(userID) else { return nil }
            return FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
                .appending(path: "music-home-\(userID).json")
        }

        /// Shows the home as it was last time, straight away, and returns the library it was for. Nothing happens
        /// once the home has loaded.
        func restore(library: LibraryRepository?) async -> String?? {
            guard !isLoaded, let library, let file = Self.snapshotFile(for: library.userID) else { return nil }
            let snapshot = await Task.detached(priority: .userInitiated) { () -> Snapshot? in
                guard let data = try? Data(contentsOf: file) else { return nil }
                return try? JSONDecoder().decode(Snapshot.self, from: data)
            }.value
            guard let snapshot, !isLoaded else { return nil }
            recentlyPlayed = snapshot.recentlyPlayed
            recentlyAdded = snapshot.recentlyAdded
            playlists = snapshot.playlists
            onRepeat = snapshot.onRepeat
            artistMixes = snapshot.artistMixes
            dailyMixes = snapshot.dailyMixes
            genres = snapshot.genres
            moment = snapshot.moment
            isLoaded = true
            return .some(snapshot.viewID)
        }

        /// Keeps the home as it shows now, for the next launch. Written away from the main thread, protected until
        /// the device is first unlocked, like the rest of the cache.
        private func saveSnapshot(viewID: String?, userID: String) {
            guard let file = Self.snapshotFile(for: userID) else { return }
            let snapshot = Snapshot(
                viewID: viewID, recentlyPlayed: recentlyPlayed, recentlyAdded: recentlyAdded, playlists: playlists,
                onRepeat: onRepeat, artistMixes: artistMixes, dailyMixes: dailyMixes, genres: genres, moment: moment)
            Task.detached(priority: .utility) {
                guard let data = try? JSONEncoder().encode(snapshot) else { return }
                try? data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            }
        }

        /// Makes the home from what's downloaded: the same rows, holding only what plays with no connection.
        func loadOffline(_ downloads: AudioDownloads?, library: LibraryRepository?) async {
            guard let downloads else { return }
            isOffline = true
            lastLoad = nil
            let all = downloads.songs
            let albums = downloads.offlineAlbums
            // Most recently played first, from what was saved with each song.
            func lastPlayed(_ album: BaseItemDto) -> Date {
                all.filter { $0.albumID == album.id }.compactMap { $0.userData?.lastPlayedDate }.max() ?? .distantPast
            }
            recentlyPlayed = albums.filter { lastPlayed($0) > .distantPast }.sorted { lastPlayed($0) > lastPlayed($1) }
            recentlyAdded = albums
            let lists = downloads.offlinePlaylists
            onRepeat = lists.first { $0.name == LibraryRepository.onRepeatName }
            playlists = lists.filter { $0.id != onRepeat?.id }
            let log = (try? await library?.listens()) ?? [:]
            let habits = await library?.musicHabits(in: all, listens: log)
            let made = await Task.detached(priority: .userInitiated) {
                let wanted = all.filter { habits?.isUnwanted($0) != true }
                let artists = MixMaker.topArtists(in: all, listens: log, habits: habits)
                let artistMixes = artists.map {
                    MixMaker.artistMix(artistID: $0.id, name: $0.name, cover: nil, from: wanted)
                }
                let genres = MixMaker.topGenres(in: all).prefix(30).map {
                    MixMaker.genreMix(key: $0.key, name: $0.name, from: all)
                }
                return (
                    artistMixes, MixMaker.dailyMixes(from: wanted), Array(genres), habits.map { Moment($0, songs: all) }
                )
            }.value
            moment = made.3
            artistMixes = made.0
            dailyMixes = made.1
            genres = made.2
            isLoaded = true
        }

        /// Loads the home, unless it loaded for the same library in the last five minutes and `force` is false.
        ///
        /// - Parameter quick: Only reads the rows again, as when fresh answers have just arrived in the cache, leaving
        ///   On Repeat and imported playlists alone.
        func load(_ viewID: String?, library: LibraryRepository?, force: Bool = false, quick: Bool = false) async {
            guard let library else { return }
            if !force, !isOffline, let lastLoad, lastLoad.viewID == viewID, Date().timeIntervalSince(lastLoad.at) < 300 {
                return
            }
            lastLoad = (viewID, Date())
            isOffline = false
            async let played = try? library.recentlyPlayedAlbums(in: viewID)
            async let added = try? library.recentlyAddedAlbums(in: viewID)
            async let songs = try? library.mixSongs(in: viewID)
            async let listens = try? library.listens()

            /// Returns whether the server answered.
            func loadPlaylists() async -> Bool {
                guard let lists = try? await library.musicPlaylists() else { return false }
                onRepeat = lists.first { $0.name == LibraryRepository.onRepeatName }
                playlists = lists.filter { $0.id != onRepeat?.id }
                return true
            }
            // The quick rows show first; the mixes, made from every song in the library, follow when they're ready.
            // A row the server didn't answer for keeps what it had, rather than emptying the home and the copy kept
            // for next time.
            let newPlayed = await played
            let newAdded = await added
            if let newPlayed { recentlyPlayed = newPlayed }
            if let newAdded { recentlyAdded = newAdded }
            let hasPlaylists = await loadPlaylists()
            if newPlayed != nil || newAdded != nil || hasPlaylists { isLoaded = true }
            let log = await listens ?? [:]
            guard let all = await songs, newPlayed != nil, newAdded != nil, hasPlaylists else {
                // Tried again the next time the tab shows, not in five minutes.
                lastLoad = nil
                isLoaded = true
                return
            }
            let habits = await library.musicHabits(in: all, listens: log)
            let made = await Task.detached(priority: .userInitiated) {
                // Songs that always get skipped stay out of the mixes; browsing a genre still has everything.
                let wanted = all.filter { !habits.isUnwanted($0) }
                let artists = MixMaker.topArtists(in: all, listens: log, habits: habits)
                let artistMixes = artists.map {
                    MixMaker.artistMix(artistID: $0.id, name: $0.name, cover: nil, from: wanted)
                }
                let daily = MixMaker.dailyMixes(from: wanted)
                let genres = MixMaker.topGenres(in: all).prefix(30).map {
                    MixMaker.genreMix(key: $0.key, name: $0.name, from: all)
                }
                return (artistMixes, daily, Array(genres), Moment(habits, songs: all))
            }.value
            // Covers need the artist items themselves, which carry their pictures.
            let coverIDs = made.0.compactMap { $0.id.replacingOccurrences(of: "artist-", with: "") }
                + (made.1 + [made.3.mix].compactMap { $0 }).compactMap(\.cover?.id)
            // Without an answer, the covers already here do.
            let covers = (try? await library.musicItems(ids: Array(Set(coverIDs))))
                ?? (artistMixes + dailyMixes + [moment?.mix].compactMap { $0 }).compactMap(\.cover)
            func cover(_ id: String?) -> BaseItemDto? { covers.first { $0.id == id } }
            artistMixes = made.0.map { $0.with(cover: cover($0.id.replacingOccurrences(of: "artist-", with: ""))) }
            dailyMixes = made.1.map { $0.with(cover: cover($0.cover?.id)) }
            var newMoment = made.3
            newMoment.mix = newMoment.mix.map { $0.with(cover: cover($0.cover?.id)) }
            moment = newMoment
            genres = made.2
            isLoaded = true
            saveSnapshot(viewID: viewID, userID: library.userID)
            if quick { return }

            // The page shows now; On Repeat and imported playlists catch up behind it.
            let key = "uk.aragan.fakeflix.onRepeat.updated.\(library.userID)"
            let last = UserDefaults.standard.double(forKey: key)
            if force || Date().timeIntervalSince1970 - last > 1800 {
                if (try? await library.refreshOnRepeat(listens: log)) != nil {
                    UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: key)
                }
            }
            // Songs that have arrived since go into the playlists imported from Spotify and Apple Music.
            try? await library.syncImports()
            guard await loadPlaylists() else { return }
            saveSnapshot(viewID: viewID, userID: library.userID)
        }
    }

    // MARK: - Home

    /// The Music tab's first screen.
    private struct MusicHome: View {
        @Binding var viewID: String?
        @Environment(\.audioLibrary) private var library
        @Environment(MusicHomeModel.self) private var model
        @Environment(AudioDownloads.self) private var downloads: AudioDownloads?
        @Environment(\.artwork) private var artwork
        @Environment(\.scenePhase) private var scenePhase
        @AppStorage(HabitStore.learningKey) private var isLearning = true
        @State private var views: Loadable<[BaseItemDto]> = .loading

        var body: some View {
            content
                .themeBackground()
                .toolbar(.hidden, for: .navigationBar)
                .safeAreaInset(edge: .top, spacing: 0) {
                    MusicHeader(views: loadedViews, viewID: $viewID)
                }
                .task {
                    // Last time's home shows at once; the server's answers replace it as they arrive.
                    if !musicIsOffline, let restored = await model.restore(library: library), viewID == nil {
                        viewID = restored
                    }
                    await loadViews()
                }
                .onChange(of: NetworkWatcher.shared.connection.isOnline) { _, online in
                    Task {
                        if online {
                            await loadViews()
                            await model.load(viewID, library: library, force: true)
                        } else {
                            await model.loadOffline(downloads, library: library)
                        }
                    }
                }
                .task(id: model.isLoaded) {
                    // Covers further along the rows load while the screen is quiet, so scrolling finds them there.
                    guard model.isLoaded, !model.isOffline, let artwork else { return }
                    let items = model.recentlyPlayed + model.recentlyAdded + model.playlists
                        + model.artistMixes.compactMap(\.cover) + model.dailyMixes.compactMap(\.cover)
                    LoadScheduler.shared.schedule(.next, key: "music-home-covers", cooldown: .seconds(120)) {
                        await artwork.prefetch(.poster, of: items, limit: 80)
                    }
                }
                .onLibraryRefresh {
                    guard viewID != nil, !musicIsOffline, !model.isOffline else { return }
                    await model.load(viewID, library: library, force: true, quick: true)
                }
                .task(id: viewID) {
                    if musicIsOffline { return await model.loadOffline(downloads, library: library) }
                    guard viewID != nil else { return }
                    await model.load(viewID, library: library)
                }
                .onAppear {
                    guard viewID != nil, !musicIsOffline else { return }
                    Task { await model.load(viewID, library: library) }
                }
                // Coming back in the evening to a home made for the morning.
                .onChange(of: scenePhase) { _, phase in
                    guard phase == .active, model.isFromEarlier, viewID != nil, !musicIsOffline, !model.isOffline
                    else { return }
                    Task { await model.load(viewID, library: library, force: true, quick: true) }
                }
                // Settings opens over this tab, so what was learnt comes and goes behind it.
                .onChange(of: isLearning) {
                    Task {
                        if musicIsOffline || model.isOffline {
                            await model.loadOffline(downloads, library: library)
                        } else if viewID != nil {
                            await model.load(viewID, library: library, force: true, quick: true)
                        }
                    }
                }
                // A new download shows on the home while offline.
                .onChange(of: downloads?.songs.count) {
                    if model.isOffline { Task { await model.loadOffline(downloads, library: library) } }
                }
        }

        private var loadedViews: [BaseItemDto] {
            if case .loaded(let views) = views { return views }
            return []
        }

        @ViewBuilder private var content: some View {
            if musicIsOffline || views.isFailed {
                offline
            } else {
                feed
            }
        }

        /// The usual home, made from the downloads, under a small marker; or, with nothing downloaded, saying so.
        @ViewBuilder private var offline: some View {
            if (downloads?.songs ?? []).isEmpty {
                AudioUnavailable(
                    title: String(localized: "You're Offline", bundle: .module, comment: "Title with no connection."),
                    symbol: "wifi.slash", message: OfflineText.nothingSaved
                ) { Task { await loadViews() } }
            } else if model.isLoaded, model.isOffline {
                MusicHomeFeed(viewID: viewID, offlineNotice: views.failureMessage ?? OfflineChip.offline) {
                    Task {
                        await loadViews()
                        if !views.isFailed, !musicIsOffline { await model.load(viewID, library: library, force: true) }
                    }
                }
            } else {
                // Again if a load from the server, which can't be reached, has since replaced the offline home.
                Skeleton(.squareRows)
                    .task(id: model.isOffline) {
                        if !model.isOffline { await model.loadOffline(downloads, library: library) }
                    }
            }
        }

        @ViewBuilder private var feed: some View {
            switch views {
            case .loading:
                if model.isLoaded, !model.isOffline {
                    MusicHomeFeed(viewID: viewID)
                } else {
                    Skeleton(.squareRows)
                }
            case .failed:
                offline
            case .loaded(let views) where views.isEmpty:
                AudioUnavailable(
                    title: String(localized: "No Music Library", bundle: .module, comment: "Music tab empty title."),
                    symbol: "music.note.house",
                    message: String(
                        localized: "Add a music library to your Jellyfin server and it shows here.",
                        bundle: .module, comment: "Music tab empty message."))
            case .loaded:
                if model.isLoaded {
                    MusicHomeFeed(viewID: viewID)
                        .refreshable {
                            await LibraryRepository.readingFresh {
                                await model.load(viewID, library: library, force: true)
                            }
                        }
                } else {
                    Skeleton(.squareRows)
                }
            }
        }

        private func loadViews() async {
            guard let library else { return views = .loaded([]) }
            do {
                let found = try await library.audioViews(.music)
                if viewID == nil || !found.contains(where: { $0.id == viewID }) { viewID = found.first?.id }
                views = .loaded(found)
            } catch {
                views = .failed(UserMessage(error).message)
            }
        }
    }

    /// The bar along the top: the profile picture, then chips for the Jam, search and each list, then for importing
    /// and the theme, which are opened least.
    private struct MusicHeader: View {
        let views: [BaseItemDto]
        @Binding var viewID: String?
        @State private var showsTheme = false
        @State private var showsJam = false
        private let jam = Jam.shared

        var body: some View {
            HStack(spacing: 6) {
                ProfileButton()
                // Outside the row that scrolls, so it's always in sight.
                Button {
                    showsJam = true
                } label: {
                    ChipLabel(title: jam.chipTitle, symbol: "person.2.wave.2.fill", isSelected: jam.isOn)
                }
                .buttonStyle(.plain)
                .fixedSize()
                .accessibilityHint(
                    String(
                        localized: "Lets friends control the music from their phones.", bundle: .module,
                        comment: "Spoken hint for the Jam chip."))
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        AudioLink(AudioRoute.musicSearch) {
                            ChipLabel(
                                title: String(localized: "Search", bundle: .module, comment: "Chip opening music search."),
                                symbol: "magnifyingglass")
                        }
                        ForEach(MusicSection.chips, id: \.self) { section in
                            AudioLink(AudioRoute.musicSection(section)) {
                                ChipLabel(title: section.title)
                            }
                        }
                        AudioLink(AudioRoute.imports) {
                            ChipLabel(
                                title: String(localized: "Import", bundle: .module, comment: "Chip opening playlist import."),
                                symbol: "square.and.arrow.down")
                        }
                        Button {
                            showsTheme = true
                        } label: {
                            ChipLabel(
                                title: String(localized: "Theme", bundle: .module, comment: "Chip opening the theme colour."),
                                symbol: "paintpalette")
                        }
                        if views.count > 1 {
                            Menu {
                                Picker(selection: $viewID) {
                                    ForEach(views, id: \.id) { Text($0.name ?? "").tag($0.id) }
                                } label: {
                                    EmptyView()
                                }
                            } label: {
                                ChipLabel(
                                    title: views.first { $0.id == viewID }?.name ?? "", symbol: "books.vertical")
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .padding(.trailing)
                }
                .scrollIndicators(.hidden)
            }
            .padding(.leading, 8)
            .padding(.vertical, 2)
            .background { ThemeTopColour() }
            .sheet(isPresented: $showsJam) { JamView() }
            .sheet(isPresented: $showsTheme) {
                NavigationStack {
                    AccentColourView()
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button(role: .close) { showsTheme = false }
                            }
                        }
                }
                .presentationDetents([.medium, .large])
            }
        }
    }

    /// A rounded chip in the header.
    private struct ChipLabel: View {
        let title: String
        var symbol: String?
        var isSelected = false

        var body: some View {
            HStack(spacing: 5) {
                if let symbol { Image(systemName: symbol).font(.subheadline.weight(.semibold)) }
                Text(title).font(.subheadline.weight(.medium))
            }
            .padding(.horizontal, 15)
            .padding(.vertical, 8)
            .foregroundStyle(isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            .background(
                isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.primary.opacity(0.1)), in: .capsule)
            // The chip looks the same size, but takes taps over the full 44 points.
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
    }

    /// The home's rows, top to bottom.
    private struct MusicHomeFeed: View {
        let viewID: String?
        /// With no connection or no server, why, shown in a small marker over the rows made from the downloads.
        var offlineNotice: String? = nil
        var retry: (() -> Void)? = nil
        @AppStorage(HabitStore.learningKey) private var isLearning = true
        @Environment(MusicHomeModel.self) private var model
        @Environment(AppSession.self) private var session: AppSession?

        var body: some View {
            ScrollView {
                VStack(alignment: .leading, spacing: 32) {
                    if let offlineNotice {
                        OfflineChip(title: offlineNotice, retry: retry)
                            .padding(.horizontal)
                            .padding(.bottom, -16)
                    }
                    QuickGrid()
                    madeFor
                    if !model.artistMixes.isEmpty {
                        CardRow(title: String(localized: "Your Top Mixes", bundle: .module, comment: "Home row.")) {
                            ForEach(model.artistMixes) { mix in BigMixCard(mix: mix) }
                        }
                    }
                    if !model.recentlyPlayed.isEmpty {
                        CardRow(title: String(localized: "Recents", bundle: .module, comment: "Home row.")) {
                            ForEach(model.recentlyPlayed, id: \.id) { album in SmallAlbumCard(album: album) }
                        }
                    }
                    if !model.playlists.isEmpty {
                        CardRow(
                            title: String(localized: "Your Playlists", bundle: .module, comment: "Home row."),
                            all: .playlists
                        ) {
                            ForEach(model.playlists, id: \.id) { playlist in SmallPlaylistCard(playlist: playlist) }
                        }
                    }
                    if !model.recentlyAdded.isEmpty {
                        CardRow(title: MusicSection.newAlbums.title, all: .newAlbums) {
                            ForEach(model.recentlyAdded, id: \.id) { album in SmallAlbumCard(album: album) }
                        }
                    }
                }
                .padding(.top, 8)
                .padding(.bottom, 32)
            }
        }

        private var madeFor: some View {
            let name = (session?.account?.user.name ?? "").split(separator: " ").first.map(String.init) ?? ""
            let title =
                name.isEmpty
                ? String(localized: "Made For You", bundle: .module, comment: "Home row of personal mixes.")
                : String(localized: "Made For \(name)", bundle: .module, comment: "Home row of a listener's mixes.")
            return CardRow(title: title) {
                if isLearning, let mix = model.momentMix { BigMixCard(mix: mix) }
                DJCard(viewID: viewID)
                if let onRepeat = model.onRepeat {
                    AudioLink(AudioRoute.playlist(onRepeat)) {
                        BigCardLabel(
                            subtitle: String(
                                localized: "The songs you can't stop playing, updated as you listen.", bundle: .module,
                                comment: "Description of On Repeat.")
                        ) { OnRepeatCover() }
                    }
                }
                SurpriseCard(viewID: viewID)
                ForEach(model.dailyMixes) { mix in BigMixCard(mix: mix) }
            }
        }
    }

    /// Up to eight shortcuts in two columns: On Repeat, favourites, mixes, playlists and recent albums.
    private struct QuickGrid: View {
        @AppStorage(HabitStore.learningKey) private var isLearning = true
        @Environment(MusicHomeModel.self) private var model
        @Environment(\.dynamicTypeSize) private var dynamicTypeSize

        private struct Tile: Identifiable {
            let id: String
            let title: String
            let route: AudioRoute
            let cover: AnyView
        }

        private var tiles: [Tile] {
            var tiles: [Tile] = []
            if let onRepeat = model.onRepeat {
                tiles.append(
                    Tile(id: "onRepeat", title: onRepeat.name ?? "", route: .playlist(onRepeat), cover: AnyView(OnRepeatCover(compact: true))))
            }
            tiles.append(
                Tile(
                    id: "favourites", title: MusicSection.favourites.title, route: .musicSection(.favourites),
                    cover: AnyView(FavouritesCover())))
            var mixes = ([isLearning ? model.momentMix : nil].compactMap { $0 } + model.artistMixes).makeIterator()
            var playlists = (isLearning ? model.playlistsForNow : model.playlists).makeIterator()
            var albums = model.recentlyPlayed.makeIterator()
            // Mix, playlist and album in turn, so the grid holds a little of each.
            while tiles.count < 8 {
                var added = false
                if let mix = mixes.next() {
                    tiles.append(Tile(id: mix.id, title: mix.title, route: .mix(mix), cover: AnyView(MixCover(mix: mix, compact: true))))
                    added = true
                }
                if tiles.count < 8, let playlist = playlists.next() {
                    tiles.append(
                        Tile(
                            id: playlist.id ?? "", title: playlist.name ?? "", route: .playlist(playlist),
                            cover: AnyView(AudioCover(item: playlist, cornerRadius: 0, symbol: "music.note.list"))))
                    added = true
                }
                if tiles.count < 8, let album = albums.next() {
                    tiles.append(
                        Tile(
                            id: album.id ?? "", title: album.name ?? "", route: .album(album),
                            cover: AnyView(AudioCover(item: album, cornerRadius: 0))))
                    added = true
                }
                if !added { break }
            }
            return Array(tiles.prefix(tiles.count - tiles.count % 2))
        }

        var body: some View {
            // The largest text needs a tile's whole width for its name, so there's one column of fewer tiles.
            let isLarge = dynamicTypeSize.isAccessibilitySize
            let tiles = isLarge ? Array(tiles.prefix(4)) : tiles
            if tiles.count >= 2 {
                LazyVGrid(
                    columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: isLarge ? 1 : 2), spacing: 8
                ) {
                    ForEach(tiles) { tile in
                        AudioLink(tile.route) {
                            HStack(spacing: 10) {
                                tile.cover.frame(width: 56, height: 56).clipped()
                                Text(tile.title)
                                    .font(.footnote.bold())
                                    .foregroundStyle(.primary)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                                Spacer(minLength: 4)
                            }
                            .padding(.vertical, isLarge ? 4 : 0)
                            .frame(minHeight: 56, maxHeight: isLarge ? nil : 56)
                            .background(Color.primary.opacity(0.08))
                            .clipShape(.rect(cornerRadius: 6, style: .continuous))
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .hoverEffect(.lift)
                        .accessibilityLabel(tile.title)
                    }
                }
                .padding(.horizontal)
            }
        }
    }

    /// A titled row of cards that scrolls sideways. With `all`, the title opens the whole list, as on the Home tab.
    private struct CardRow<Cards: View>: View {
        let title: String
        var all: MusicSection? = nil
        @ViewBuilder let cards: Cards

        var body: some View {
            VStack(alignment: .leading, spacing: 14) {
                heading
                    .accessibilityAddTraits(.isHeader)
                    .padding(.horizontal)
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 14) { cards }
                        .buttonStyle(.plain)
                        .padding(.horizontal)
                }
                .scrollIndicators(.hidden)
                .scrollClipDisabled()
            }
        }

        @ViewBuilder private var heading: some View {
            if let all {
                AudioLink(AudioRoute.musicSection(all)) {
                    HStack(spacing: Spacing.xxSmall) {
                        Text(title)
                            .font(.title2.bold())
                        Image(systemName: "chevron.right")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            } else {
                Text(title)
                    .font(.title2.bold())
            }
        }
    }

    /// A big square cover with a description under it.
    private struct BigCardLabel<Cover: View>: View {
        let subtitle: String
        @ViewBuilder let cover: Cover

        var body: some View {
            VStack(alignment: .leading, spacing: 8) {
                cover
                    .frame(width: 168, height: 168)
                    .clipShape(.rect(cornerRadius: 8, style: .continuous))
                Text(subtitle)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            .frame(width: 168, alignment: .leading)
            .contentShape(.rect)
            .hoverEffect(.lift)
        }
    }

    /// A mix's big card, opening the mix.
    private struct BigMixCard: View {
        let mix: MusicMix

        var body: some View {
            AudioLink(AudioRoute.mix(mix)) {
                BigCardLabel(subtitle: mix.subtitle) { MixCover(mix: mix) }
            }
            .accessibilityLabel("\(mix.title), \(mix.subtitle)")
        }
    }

    /// Plays the whole library shuffled.
    private struct SurpriseCard: View {
        let viewID: String?
        @Environment(\.audioLibrary) private var library
        @Environment(AudioEngine.self) private var audio: AudioEngine?
        @Environment(AudioDownloads.self) private var downloads: AudioDownloads?
        @Environment(MusicHomeModel.self) private var model
        @State private var isStarting = false

        var body: some View {
            Button {
                Task { await start() }
            } label: {
                BigCardLabel(
                    subtitle: String(
                        localized: "Your whole library, shuffled.", bundle: .module, comment: "Surprise Me description.")
                ) {
                    GradientCover(
                        colours: [Color(red: 0.96, green: 0.45, blue: 0.2), Color(red: 0.85, green: 0.15, blue: 0.45)],
                        symbol: "dice.fill",
                        title: String(localized: "Surprise Me", bundle: .module, comment: "Card that shuffles everything."))
                    .overlay { if isStarting { ProgressView().tint(.white) } }
                }
            }
            .sensoryFeedback(.impact, trigger: isStarting) { _, new in new }
        }

        private func start() async {
            guard let library, let audio else { return }
            isStarting = true
            defer { isStarting = false }
            if musicIsOffline || model.isOffline {
                let songs = Array((downloads?.songs ?? []).shuffled().prefix(100))
                if !songs.isEmpty { audio.play(songs: songs, source: MusicSource.surprise) }
                return
            }
            if let songs = try? await library.shuffledSongs(in: viewID, limit: 100), !songs.isEmpty {
                audio.play(songs: songs, source: MusicSource.surprise)
            }
        }
    }

    /// An album's small card: cover, name, and "Album • Artist".
    private struct SmallAlbumCard: View {
        let album: BaseItemDto

        var body: some View {
            AudioLink(AudioRoute.album(album)) {
                SmallCardLabel(
                    title: album.name ?? "",
                    subtitle: [
                        String(localized: "Album", bundle: .module, comment: "Kind of item on a card."),
                        album.albumArtist,
                    ].compactMap { $0 }.joined(separator: " • ")
                ) { AudioCover(item: album, cornerRadius: 6) }
            }
        }
    }

    /// A playlist's small card.
    private struct SmallPlaylistCard: View {
        let playlist: BaseItemDto

        var body: some View {
            AudioLink(AudioRoute.playlist(playlist)) {
                SmallCardLabel(
                    title: playlist.name ?? "",
                    subtitle: [
                        String(localized: "Playlist", bundle: .module, comment: "Kind of item on a card."),
                        playlist.childCount.map {
                            String(localized: "\($0) songs", bundle: .module, comment: "Songs in a playlist.")
                        },
                    ].compactMap { $0 }.joined(separator: " • ")
                ) { AudioCover(item: playlist, cornerRadius: 6, symbol: "music.note.list") }
            }
        }
    }

    private struct SmallCardLabel<Cover: View>: View {
        let title: String
        let subtitle: String
        @ViewBuilder let cover: Cover

        var body: some View {
            VStack(alignment: .leading, spacing: 6) {
                cover.frame(width: 136, height: 136)
                Text(title)
                    .font(.subheadline.bold())
                    .lineLimit(1)
                Text(subtitle)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(width: 136, alignment: .leading)
            .contentShape(.rect)
            .hoverEffect(.lift)
            .accessibilityElement(children: .combine)
        }
    }

    // MARK: - Covers

    /// A hue picked from a string, so the same mix or genre always gets the same colour.
    func stableHue(_ text: String) -> Double {
        let hash = text.lowercased().unicodeScalars.reduce(7) { ($0 &* 31) &+ Int($1.value) }
        return Double(abs(hash % 360)) / 360
    }

    /// A mix's cover: the artist's picture with a coloured band carrying the mix's name.
    struct MixCover: View {
        let mix: MusicMix
        var compact = false

        var body: some View {
            let hue = stableHue(mix.id)
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    if mix.cover != nil {
                        AudioCover(item: mix.cover, cornerRadius: 0, symbol: "music.mic")
                    } else {
                        GenreTileView(name: "").clipShape(.rect)
                    }
                }
                .overlay {
                    if !compact {
                        GeometryReader { geometry in
                            let side = geometry.size.width
                            HStack(spacing: side * 0.03) {
                                Rectangle()
                                    .fill(Color(hue: hue, saturation: 0.3, brightness: 1))
                                    .frame(width: side * 0.035)
                                Text(mix.label)
                                    .font(.system(size: side * 0.085, weight: .heavy))
                                    .foregroundStyle(.black)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.5)
                                    .padding(.horizontal, side * 0.04)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                                    .background(Color(hue: hue, saturation: 0.3, brightness: 1))
                            }
                            .frame(height: side * 0.13)
                            .frame(maxHeight: .infinity, alignment: .bottom)
                            .padding(.bottom, side * 0.1)
                        }
                    }
                }
                .clipped()
                .accessibilityHidden(true)
        }
    }

    /// A gradient with a symbol and, when there's room, a title: for On Repeat, favourites and Surprise Me.
    struct GradientCover: View {
        let colours: [Color]
        let symbol: String
        var title: String?

        var body: some View {
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .background(LinearGradient(colors: colours, startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay {
                    GeometryReader { geometry in
                        let side = geometry.size.width
                        ZStack(alignment: .bottomLeading) {
                            Image(systemName: symbol)
                                .font(.system(size: side * 0.38, weight: .bold))
                                .foregroundStyle(.white.opacity(0.95))
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                            if let title, side > 80 {
                                Text(title)
                                    .font(.system(size: side * 0.1, weight: .heavy))
                                    .foregroundStyle(.white)
                                    .padding(side * 0.07)
                            }
                        }
                    }
                }
                .accessibilityHidden(true)
        }
    }

    /// On Repeat's cover.
    struct OnRepeatCover: View {
        var compact = false

        var body: some View {
            GradientCover(
                colours: [Color(red: 0.13, green: 0.16, blue: 0.47), Color(red: 0.55, green: 0.2, blue: 0.62)],
                symbol: "repeat",
                title: compact ? nil : LibraryRepository.onRepeatName)
        }
    }

    /// The favourites cover.
    struct FavouritesCover: View {
        var body: some View {
            GradientCover(
                colours: [Color(red: 0.29, green: 0.16, blue: 0.85), Color(red: 0.6, green: 0.8, blue: 0.85)],
                symbol: "heart.fill")
        }
    }

    /// A genre's name on a gradient picked from the name, so each genre keeps its colour.
    struct GenreTileView: View {
        let name: String

        var body: some View {
            let hue = stableHue(name)
            Text(name)
                .font(.headline)
                .foregroundStyle(.white)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .padding(12)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(
                    LinearGradient(
                        colors: [
                            Color(hue: hue, saturation: 0.65, brightness: 0.6),
                            Color(hue: (hue + 0.08).truncatingRemainder(dividingBy: 1), saturation: 0.75, brightness: 0.38),
                        ], startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: .rect(cornerRadius: 8, style: .continuous))
        }
    }

    // MARK: - Mix, genres and search

    /// A mix's songs, to play, shuffle or keep as a playlist.
    struct MixView: View {
        let mix: MusicMix
        @Environment(\.audioLibrary) private var library
        @Environment(AudioEngine.self) private var audio: AudioEngine?
        @Environment(AudioDownloads.self) private var downloads: AudioDownloads?
        @State private var saved = false
        @State private var isScrolled = false

        /// The mix's songs, or with no connection those of them that are downloaded.
        private var songs: [BaseItemDto] {
            if musicIsOffline, let downloads { return downloads.onlyDownloaded(mix.songs) }
            return mix.songs
        }

        var body: some View {
            let songs = songs
            return List {
                VStack(alignment: .leading, spacing: 12) {
                    MixCover(mix: mix)
                        .frame(maxWidth: 240)
                        .clipShape(.rect(cornerRadius: 8, style: .continuous))
                        .shadow(color: .black.opacity(0.3), radius: 20, y: 10)
                        .frame(maxWidth: .infinity)
                    Text(mix.title)
                        .font(.title2.bold())
                    Text(mix.subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    PlayShuffleButtons(songs: songs, source: mix.title)
                }
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                if songs.isEmpty {
                    ContentUnavailableView(
                        String(localized: "Nothing in This Mix Yet", bundle: .module, comment: "Empty mix."),
                        systemImage: "music.note")
                }
                ForEach(Array(songs.enumerated()), id: \.offset) { offset, song in
                    SongRow(song: song, showsCover: true) {
                        audio?.play(songs: songs, startingAt: offset, source: mix.title)
                    }
                }
            }
            .listStyle(.plain)
            .navigationBarTitleDisplayMode(.inline)
            .pageBar(
                mix.title, after: 280, isScrolled: $isScrolled,
                play: songs.isEmpty ? nil : { playAll() }
            )
            .toolbar {
                if !isScrolled {
                    ToolbarItem(placement: .primaryAction) { DownloadToolbarButton(items: mix.songs) }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        Task { await save() }
                    } label: {
                        Label(
                            saved
                                ? String(localized: "Saved", bundle: .module, comment: "Mix saved as a playlist.")
                                : String(localized: "Save as Playlist", bundle: .module, comment: "Button."),
                            systemImage: saved ? "checkmark" : "plus")
                    }
                    .disabled(saved || mix.songs.isEmpty)
                }
            }
        }

        private func playAll() {
            audio?.play(songs: songs, source: mix.title)
        }

        private func save() async {
            guard let library else { return }
            if (try? await library.createPlaylist(named: mix.title, songIDs: mix.songs.compactMap(\.id))) != nil {
                saved = true
            }
        }
    }

    /// The library's genres, split from their tags, each opening a mix of it.
    struct GenresList: View {
        @Environment(MusicHomeModel.self) private var model

        var body: some View {
            ScrollView { GenreGrid(genres: model.genres).padding() }
                .overlay {
                    if model.genres.isEmpty {
                        ContentUnavailableView(
                            String(localized: "No Genres", bundle: .module, comment: "No genres in the library."),
                            systemImage: "guitars")
                    }
                }
        }
    }

    struct GenreGrid: View {
        let genres: [MusicMix]

        var body: some View {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible())], spacing: 12) {
                ForEach(genres) { genre in
                    AudioLink(AudioRoute.mix(genre)) {
                        GenreTileView(name: genre.title).frame(height: 96)
                    }
                    .buttonStyle(.plain)
                    .hoverEffect(.lift)
                }
            }
        }
    }

#endif

/// Names for what's suggested at a time of day.
enum MomentWords {
    /// A mix's name for the day and time, such as "Friday Evening Mix".
    static func title(_ moment: HabitMoment, calendar: Calendar = .current) -> String {
        let day = calendar.standaloneWeekdaySymbols[moment.weekday]
        return switch moment.part {
        case .morning:
            String(localized: "\(day) Morning Mix", bundle: .module, comment: "A mix's name, such as Friday Morning Mix.")
        case .afternoon:
            String(
                localized: "\(day) Afternoon Mix", bundle: .module, comment: "A mix's name, such as Friday Afternoon Mix.")
        case .evening:
            String(localized: "\(day) Evening Mix", bundle: .module, comment: "A mix's name, such as Friday Evening Mix.")
        case .night:
            String(localized: "\(day) Night Mix", bundle: .module, comment: "A mix's name, such as Friday Night Mix.")
        }
    }

    /// The short name on the mix's cover.
    static func label(_ part: HabitMoment.Part) -> String {
        switch part {
        case .morning: String(localized: "Morning Mix", bundle: .module, comment: "Short name on a mix's cover.")
        case .afternoon: String(localized: "Afternoon Mix", bundle: .module, comment: "Short name on a mix's cover.")
        case .evening: String(localized: "Evening Mix", bundle: .module, comment: "Short name on a mix's cover.")
        case .night: String(localized: "Night Mix", bundle: .module, comment: "Short name on a mix's cover.")
        }
    }

    /// The time as the DJ says it, such as "Friday evening". The DJ speaks English, whatever the device does.
    static func spoken(_ moment: HabitMoment) -> String {
        let days = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
        let part =
            switch moment.part {
            case .morning: "morning"
            case .afternoon: "afternoon"
            case .evening: "evening"
            case .night: "night"
            }
        return "\(days[moment.weekday]) \(part)"
    }
}
