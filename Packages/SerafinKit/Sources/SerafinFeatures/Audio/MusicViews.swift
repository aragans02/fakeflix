import JellyfinAPI
import SerafinCore
import SerafinDesign
import SerafinPlayback
import SwiftUI

// The audio screens use iOS-only navigation and controls; the package's macOS build, for tests, leaves them out.
#if os(iOS)

    /// The Music tab: a home of what's recent, mixes and genres, with albums, artists, songs, genres, playlists,
    /// favourites and search behind it.
    struct MusicTab: View {
        @State private var path: [AudioRoute] = []
        @State private var viewID: String?

        var body: some View {
            NavigationStack(path: $path) {
                MusicHome(viewID: $viewID)
                    .navigationDestination(for: AudioRoute.self) { route in
                        AudioDestination(route: route)
                    }
            }
            .environment(\.musicViewID, viewID)
        }
    }

    /// The screen for a route in the Music or Books tab.
    struct AudioDestination: View {
        let route: AudioRoute

        var body: some View {
            switch route {
            case .album(let album): AlbumView(album: album)
            case .artist(let artist): ArtistView(artist: artist)
            case .book(let book): BookView(book: book)
            case .musicSection(let section): MusicSectionView(section: section)
            case .genre(let genre): GenreView(genre: genre)
            case .playlist(let playlist): PlaylistView(playlist: playlist)
            }
        }
    }

    // MARK: - Home

    /// What the Music home shows besides the section links, loaded together.
    @Observable @MainActor final class MusicHomeModel {
        private(set) var recentlyPlayed: [BaseItemDto] = []
        private(set) var recentlyAdded: [BaseItemDto] = []
        private(set) var mixArtists: [BaseItemDto] = []
        private(set) var genres: [BaseItemDto] = []

        func load(_ viewID: String?, library: LibraryRepository?) async {
            guard let library else { return }
            async let played = try? library.recentlyPlayedAlbums(in: viewID)
            async let added = try? library.recentlyAddedAlbums(in: viewID)
            async let artists = try? library.recentArtists(in: viewID)
            async let genres = try? library.musicGenres(in: viewID)
            recentlyPlayed = await played ?? []
            recentlyAdded = await added ?? []
            mixArtists = await artists ?? []
            self.genres = await genres ?? []
        }
    }

    /// The Music tab's first screen.
    private struct MusicHome: View {
        @Binding var viewID: String?
        @Environment(\.audioLibrary) private var library
        @Environment(AudioEngine.self) private var audio: AudioEngine?
        @State private var views: Loadable<[BaseItemDto]> = .loading
        @State private var model = MusicHomeModel()
        @State private var search = ""
        @State private var scope = MusicSearchScope.all

        var body: some View {
            content
                .navigationTitle(String(localized: "Music", bundle: .module, comment: "Title of the music tab."))
                .searchable(
                    text: $search,
                    prompt: String(
                        localized: "Artists, albums and songs", bundle: .module, comment: "Prompt of music search."))
                .searchScopes($scope) {
                    ForEach(MusicSearchScope.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .toolbar { libraryMenu }
                .profileToolbar()
                .task { await loadViews() }
                .task(id: viewID) { await model.load(viewID, library: library) }
                .refreshable {
                    await library?.refreshAudio()
                    await model.load(viewID, library: library)
                }
        }

        @ViewBuilder private var content: some View {
            if !search.trimmingCharacters(in: .whitespaces).isEmpty {
                MusicSearchResults(term: search, scope: scope)
            } else {
                switch views {
                case .loading:
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                case .failed(let message):
                    AudioUnavailable(
                        title: String(
                            localized: "Couldn't Load Music", bundle: .module, comment: "Music tab failure title."),
                        symbol: "exclamationmark.triangle", message: message
                    ) { Task { await loadViews() } }
                case .loaded(let views) where views.isEmpty:
                    AudioUnavailable(
                        title: String(localized: "No Music Library", bundle: .module, comment: "Music tab empty title."),
                        symbol: "music.note.house",
                        message: String(
                            localized: "Add a music library to your Jellyfin server and it shows here.",
                            bundle: .module, comment: "Music tab empty message."))
                case .loaded:
                    home
                }
            }
        }

        private var home: some View {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    VStack(spacing: 12) {
                        Button {
                            Task { await surpriseMe() }
                        } label: {
                            Label(
                                String(
                                    localized: "Surprise Me", bundle: .module,
                                    comment: "Button that plays random songs from the library."),
                                systemImage: "dice.fill"
                            )
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.glassProminent)
                        .controlSize(.large)
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible())], spacing: 12) {
                            ForEach(MusicSection.allCases, id: \.self) { section in
                                SectionTile(section: section)
                            }
                        }
                    }
                    .padding(.horizontal)
                    if !model.recentlyPlayed.isEmpty {
                        AlbumRow(
                            title: String(
                                localized: "Recently Played", bundle: .module, comment: "Row of recent albums."),
                            albums: model.recentlyPlayed)
                    }
                    if !model.mixArtists.isEmpty {
                        MixRow(artists: model.mixArtists)
                    }
                    if !model.recentlyAdded.isEmpty {
                        AlbumRow(
                            title: String(localized: "Recently Added", bundle: .module, comment: "Row of new albums."),
                            albums: model.recentlyAdded)
                    }
                    if !model.genres.isEmpty {
                        GenreMixRow(genres: model.genres)
                    }
                }
                .padding(.bottom, 24)
            }
        }

        @ToolbarContentBuilder private var libraryMenu: some ToolbarContent {
            if case .loaded(let views) = views, views.count > 1 {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Picker(selection: $viewID) {
                            ForEach(views, id: \.id) { view in
                                Text(view.name ?? "").tag(view.id)
                            }
                        } label: {
                            EmptyView()
                        }
                    } label: {
                        Image(systemName: "books.vertical")
                            .accessibilityLabel(
                                String(localized: "Library", bundle: .module, comment: "Menu of libraries."))
                    }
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

        private func surpriseMe() async {
            guard let library, let audio else { return }
            if let songs = try? await library.shuffledSongs(in: viewID, limit: 100), !songs.isEmpty {
                audio.play(songs: songs)
            }
        }
    }

    /// A link to one of the music lists.
    private struct SectionTile: View {
        let section: MusicSection

        var body: some View {
            NavigationLink(value: AudioRoute.musicSection(section)) {
                HStack(spacing: 10) {
                    Image(systemName: section.symbol)
                        .font(.title3)
                        .foregroundStyle(.tint)
                        .frame(width: 28)
                    Text(section.title)
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Spacer(minLength: 0)
                }
                .padding(14)
                .background(.surface, in: .rect(cornerRadius: 16, style: .continuous))
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .hoverEffect(.lift)
        }
    }

    /// A row of albums that scrolls sideways.
    private struct AlbumRow: View {
        let title: String
        let albums: [BaseItemDto]

        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                Text(title)
                    .font(.title3.bold())
                    .padding(.horizontal)
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 16) {
                        ForEach(albums, id: \.id) { album in
                            AlbumCard(album: album).frame(width: 150)
                        }
                    }
                    .padding(.horizontal)
                }
                .scrollIndicators(.hidden)
                .scrollClipDisabled()
            }
        }
    }

    /// Mixes built from the artists played lately: each plays songs like that artist's.
    private struct MixRow: View {
        let artists: [BaseItemDto]
        @Environment(\.audioLibrary) private var library
        @Environment(AudioEngine.self) private var audio: AudioEngine?
        @State private var starting: String?

        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                Text(String(localized: "Your Mixes", bundle: .module, comment: "Row of instant mixes."))
                    .font(.title3.bold())
                    .padding(.horizontal)
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 16) {
                        ForEach(artists, id: \.id) { artist in
                            Button {
                                Task { await start(artist) }
                            } label: {
                                MixCard(artist: artist, isStarting: starting == artist.id)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal)
                }
                .scrollIndicators(.hidden)
                .scrollClipDisabled()
            }
        }

        private func start(_ artist: BaseItemDto) async {
            guard let library, let audio, let id = artist.id else { return }
            starting = id
            defer { starting = nil }
            if let songs = try? await library.instantMix(from: id), !songs.isEmpty { audio.play(songs: songs) }
        }
    }

    /// An artist's mix: their picture with a Mix badge.
    private struct MixCard: View {
        let artist: BaseItemDto
        let isStarting: Bool

        var body: some View {
            VStack(alignment: .leading, spacing: 6) {
                AudioCover(item: artist, cornerRadius: 16, symbol: "music.mic")
                    .overlay {
                        LinearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: .center, endPoint: .bottom)
                            .clipShape(.rect(cornerRadius: 16, style: .continuous))
                    }
                    .overlay(alignment: .bottomLeading) {
                        Label(
                            String(localized: "Mix", bundle: .module, comment: "Badge on a mix."),
                            systemImage: "dot.radiowaves.left.and.right"
                        )
                        .font(.caption.bold())
                        .foregroundStyle(.white)
                        .padding(10)
                    }
                    .overlay {
                        if isStarting { ProgressView().tint(.white) }
                    }
                Text(String(localized: "\(artist.name ?? "") Mix", bundle: .module, comment: "Name of an artist's mix."))
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
            }
            .frame(width: 150)
            .contentShape(.rect)
        }
    }

    /// Genres as coloured tiles, each playing a mix of that genre.
    private struct GenreMixRow: View {
        let genres: [BaseItemDto]
        @Environment(\.audioLibrary) private var library
        @Environment(AudioEngine.self) private var audio: AudioEngine?

        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                Text(String(localized: "Genre Mixes", bundle: .module, comment: "Row of genre mixes."))
                    .font(.title3.bold())
                    .padding(.horizontal)
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 12) {
                        ForEach(Array(genres.prefix(16)), id: \.id) { genre in
                            Button {
                                Task { await play(genre) }
                            } label: {
                                GenreTileView(name: genre.name ?? "")
                                    .frame(width: 150, height: 84)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal)
                }
                .scrollIndicators(.hidden)
                .scrollClipDisabled()
            }
        }

        private func play(_ genre: BaseItemDto) async {
            guard let library, let audio, let id = genre.id else { return }
            if let songs = try? await library.genreMix(id), !songs.isEmpty { audio.play(songs: songs) }
        }
    }

    /// A genre's name on a gradient picked from the name, so each genre keeps its colour.
    struct GenreTileView: View {
        let name: String

        private var hue: Double {
            let hash = name.lowercased().unicodeScalars.reduce(7) { ($0 &* 31) &+ Int($1.value) }
            return Double(abs(hash % 360)) / 360
        }

        var body: some View {
            Text(name)
                .font(.headline)
                .foregroundStyle(.white)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .padding(12)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                .background(
                    LinearGradient(
                        colors: [
                            Color(hue: hue, saturation: 0.65, brightness: 0.55),
                            Color(hue: (hue + 0.08).truncatingRemainder(dividingBy: 1), saturation: 0.75, brightness: 0.35),
                        ], startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: .rect(cornerRadius: 16, style: .continuous))
        }
    }

    // MARK: - Sections

    /// One of the music lists.
    private struct MusicSectionView: View {
        let section: MusicSection

        var body: some View {
            Group {
                switch section {
                case .albums: AlbumsList()
                case .artists: ArtistsList()
                case .songs: SongsList()
                case .genres: GenresList()
                case .playlists: PlaylistsList()
                case .favourites: FavouritesView()
                }
            }
            .navigationTitle(section.title)
        }
    }

    private struct AlbumsList: View {
        enum Sort: Hashable { case name, artist, added, year }
        @Environment(\.audioLibrary) private var library
        @Environment(\.musicViewID) private var viewID
        @State private var albums: Loadable<[BaseItemDto]> = .loading
        @State private var sort = Sort.name
        @State private var filter = ""

        var body: some View {
            LoadedList(state: albums, retry: load) { albums in
                ScrollView {
                    AlbumGrid(albums: albums.filtered(by: filter))
                        .padding()
                }
            }
            .searchable(text: $filter)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Picker(selection: $sort) {
                            Text(String(localized: "Name", bundle: .module, comment: "Sort order.")).tag(Sort.name)
                            Text(String(localized: "Artist", bundle: .module, comment: "Sort order.")).tag(Sort.artist)
                            Text(String(localized: "Recently Added", bundle: .module, comment: "Sort order.")).tag(
                                Sort.added)
                            Text(String(localized: "Year", bundle: .module, comment: "Sort order.")).tag(Sort.year)
                        } label: {
                            EmptyView()
                        }
                    } label: {
                        Image(systemName: "arrow.up.arrow.down")
                            .accessibilityLabel(
                                String(localized: "Sort By", bundle: .module, comment: "Menu of sort orders."))
                    }
                }
            }
            .task(id: sort) { await load() }
        }

        private func load() async {
            guard let library else { return }
            let (fields, ascending): ([ItemSortBy], Bool) =
                switch sort {
                case .name: ([.sortName], true)
                case .artist: ([.albumArtist, .sortName], true)
                case .added: ([.dateCreated], false)
                case .year: ([.productionYear, .sortName], false)
                }
            do {
                albums = .loaded(try await library.albums(in: viewID, sortBy: fields, ascending: ascending))
            } catch is CancellationError {
            } catch {
                albums = .failed(UserMessage(error).message)
            }
        }
    }

    private struct ArtistsList: View {
        @Environment(\.audioLibrary) private var library
        @Environment(\.musicViewID) private var viewID
        @State private var artists: Loadable<[BaseItemDto]> = .loading
        @State private var filter = ""

        var body: some View {
            LoadedList(state: artists, retry: load) { artists in
                List(artists.filtered(by: filter), id: \.id) { artist in
                    NavigationLink(value: AudioRoute.artist(artist)) {
                        ArtistRowLabel(artist: artist)
                    }
                }
                .listStyle(.plain)
            }
            .searchable(text: $filter)
            .task { await load() }
        }

        private func load() async {
            guard let library else { return }
            do {
                artists = .loaded(try await library.artists(in: viewID))
            } catch is CancellationError {
            } catch {
                artists = .failed(UserMessage(error).message)
            }
        }
    }

    private struct ArtistRowLabel: View {
        let artist: BaseItemDto

        var body: some View {
            HStack(spacing: 12) {
                AudioCover(item: artist, cornerRadius: 28, symbol: "music.mic")
                    .frame(width: 56)
                Text(artist.name ?? "")
                    .font(.body)
            }
            .padding(.vertical, 2)
        }
    }

    private struct SongsList: View {
        @Environment(\.audioLibrary) private var library
        @Environment(\.musicViewID) private var viewID
        @Environment(AudioEngine.self) private var audio: AudioEngine?
        @State private var songs: Loadable<[BaseItemDto]> = .loading
        @State private var filter = ""

        var body: some View {
            LoadedList(state: songs, retry: load) { songs in
                SongList(songs: songs.filtered(by: filter))
            }
            .searchable(text: $filter)
            .task { await load() }
        }

        private func load() async {
            guard let library else { return }
            do {
                songs = .loaded(try await library.songs(in: viewID))
            } catch is CancellationError {
            } catch {
                songs = .failed(UserMessage(error).message)
            }
        }
    }

    /// Songs under Play and Shuffle, each playing the list from itself.
    private struct SongList: View {
        let songs: [BaseItemDto]
        @Environment(AudioEngine.self) private var audio: AudioEngine?

        var body: some View {
            List {
                PlayShuffleButtons(songs: songs)
                    .listRowSeparator(.hidden)
                ForEach(Array(songs.enumerated()), id: \.offset) { offset, song in
                    SongRow(song: song, showsCover: true) {
                        audio?.play(songs: songs, startingAt: offset)
                    }
                }
            }
            .listStyle(.plain)
        }
    }

    private struct GenresList: View {
        @Environment(\.audioLibrary) private var library
        @Environment(\.musicViewID) private var viewID
        @State private var genres: Loadable<[BaseItemDto]> = .loading

        var body: some View {
            LoadedList(state: genres, retry: load) { genres in
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
                        ForEach(genres, id: \.id) { genre in
                            NavigationLink(value: AudioRoute.genre(genre)) {
                                GenreTileView(name: genre.name ?? "").frame(height: 90)
                            }
                            .buttonStyle(.plain)
                            .hoverEffect(.lift)
                        }
                    }
                    .padding()
                }
            }
            .task { await load() }
        }

        private func load() async {
            guard let library else { return }
            do {
                genres = .loaded(try await library.musicGenres(in: viewID))
            } catch is CancellationError {
            } catch {
                genres = .failed(UserMessage(error).message)
            }
        }
    }

    /// A genre's albums, with a mix of the genre.
    private struct GenreView: View {
        let genre: BaseItemDto
        @Environment(\.audioLibrary) private var library
        @Environment(\.musicViewID) private var viewID
        @Environment(AudioEngine.self) private var audio: AudioEngine?
        @State private var albums: Loadable<[BaseItemDto]> = .loading

        var body: some View {
            LoadedList(state: albums, retry: load) { albums in
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Button {
                            Task { await playMix() }
                        } label: {
                            Label(
                                String(localized: "Play Genre Mix", bundle: .module, comment: "Button."),
                                systemImage: "dot.radiowaves.left.and.right"
                            )
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.glassProminent)
                        .controlSize(.large)
                        AlbumGrid(albums: albums)
                    }
                    .padding()
                }
            }
            .navigationTitle(genre.name ?? "")
            .task { await load() }
        }

        private func load() async {
            guard let library, let id = genre.id else { return }
            do {
                albums = .loaded(try await library.albums(inGenre: id, viewID: viewID))
            } catch is CancellationError {
            } catch {
                albums = .failed(UserMessage(error).message)
            }
        }

        private func playMix() async {
            guard let library, let audio, let id = genre.id else { return }
            if let songs = try? await library.genreMix(id), !songs.isEmpty { audio.play(songs: songs) }
        }
    }

    private struct PlaylistsList: View {
        @Environment(\.audioLibrary) private var library
        @State private var playlists: Loadable<[BaseItemDto]> = .loading
        @State private var naming = false
        @State private var name = ""

        var body: some View {
            LoadedList(
                state: playlists, retry: load,
                emptyTitle: String(localized: "No Playlists", bundle: .module, comment: "Shown with no playlists.")
            ) { playlists in
                List {
                    ForEach(playlists, id: \.id) { playlist in
                        NavigationLink(value: AudioRoute.playlist(playlist)) {
                            PlaylistRowLabel(playlist: playlist)
                        }
                    }
                    .onDelete { offsets in
                        let doomed = offsets.map { playlists[$0] }
                        Task { await delete(doomed) }
                    }
                }
                .listStyle(.plain)
            }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        naming = true
                    } label: {
                        Image(systemName: "plus")
                            .accessibilityLabel(String(localized: "New Playlist", bundle: .module, comment: "Button."))
                    }
                }
            }
            .alert(String(localized: "New Playlist", bundle: .module, comment: "Alert title."), isPresented: $naming) {
                TextField(String(localized: "Name", bundle: .module, comment: "Playlist name field."), text: $name)
                Button(String(localized: "Create", bundle: .module, comment: "Button that makes a playlist.")) {
                    Task { await create() }
                }
                Button(String(localized: "Cancel", bundle: .module, comment: "Button."), role: .cancel) {}
            }
            .task { await load() }
        }

        private func load() async {
            guard let library else { return }
            do {
                playlists = .loaded(try await library.musicPlaylists())
            } catch is CancellationError {
            } catch {
                playlists = .failed(UserMessage(error).message)
            }
        }

        private func create() async {
            let name = name.trimmingCharacters(in: .whitespaces)
            self.name = ""
            guard let library, !name.isEmpty else { return }
            _ = try? await library.createPlaylist(named: name, songIDs: [])
            await load()
        }

        private func delete(_ playlists: [BaseItemDto]) async {
            guard let library else { return }
            for id in playlists.compactMap(\.id) { try? await library.deletePlaylist(id) }
            await load()
        }
    }

    private struct PlaylistRowLabel: View {
        let playlist: BaseItemDto

        var body: some View {
            HStack(spacing: 12) {
                AudioCover(item: playlist, cornerRadius: 8, symbol: "music.note.list")
                    .frame(width: 56)
                VStack(alignment: .leading, spacing: 2) {
                    Text(playlist.name ?? "")
                    if let count = playlist.childCount {
                        Text(String(localized: "\(count) songs", bundle: .module, comment: "Songs in a playlist."))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    /// A playlist's songs: play, shuffle, remove with a swipe.
    private struct PlaylistView: View {
        let playlist: BaseItemDto
        @Environment(\.audioLibrary) private var library
        @Environment(AudioEngine.self) private var audio: AudioEngine?
        @State private var songs: Loadable<[BaseItemDto]> = .loading

        var body: some View {
            LoadedList(state: songs, retry: load) { songs in
                List {
                    VStack(spacing: 12) {
                        AudioCover(item: playlist, cornerRadius: 16, symbol: "music.note.list")
                            .frame(maxWidth: 220)
                        Text(playlist.name ?? "")
                            .font(.title2.bold())
                        PlayShuffleButtons(songs: songs)
                    }
                    .frame(maxWidth: .infinity)
                    .listRowSeparator(.hidden)
                    ForEach(Array(songs.enumerated()), id: \.offset) { offset, song in
                        SongRow(song: song, showsCover: true) {
                            audio?.play(songs: songs, startingAt: offset)
                        }
                    }
                    .onDelete { offsets in
                        let removed = offsets.map { songs[$0] }
                        Task { await remove(removed) }
                    }
                }
                .listStyle(.plain)
            }
            .navigationBarTitleDisplayMode(.inline)
            .task { await load() }
        }

        private func load() async {
            guard let library, let id = playlist.id else { return }
            do {
                songs = .loaded(try await library.playlistSongs(id))
            } catch is CancellationError {
            } catch {
                songs = .failed(UserMessage(error).message)
            }
        }

        private func remove(_ removed: [BaseItemDto]) async {
            guard let library, let id = playlist.id else { return }
            try? await library.removeFromPlaylist(id, entryIDs: removed.compactMap(\.playlistItemID))
            await load()
        }
    }

    /// Favourite songs, albums and artists.
    private struct FavouritesView: View {
        enum Kind: Hashable { case songs, albums, artists }
        struct Found {
            let songs: [BaseItemDto]
            let albums: [BaseItemDto]
            let artists: [BaseItemDto]
        }

        @Environment(\.audioLibrary) private var library
        @Environment(\.musicViewID) private var viewID
        @State private var favourites: Loadable<Found> = .loading
        @State private var kind = Kind.songs

        var body: some View {
            VStack(spacing: 0) {
                Picker(selection: $kind) {
                    Text(MusicSection.songs.title).tag(Kind.songs)
                    Text(MusicSection.albums.title).tag(Kind.albums)
                    Text(MusicSection.artists.title).tag(Kind.artists)
                } label: {
                    EmptyView()
                }
                .pickerStyle(.segmented)
                .padding()
                LoadedList(state: favourites, retry: load) { found in
                    switch kind {
                    case .songs:
                        SongList(songs: found.songs)
                    case .albums:
                        ScrollView { AlbumGrid(albums: found.albums).padding() }
                    case .artists:
                        List(found.artists, id: \.id) { artist in
                            NavigationLink(value: AudioRoute.artist(artist)) { ArtistRowLabel(artist: artist) }
                        }
                        .listStyle(.plain)
                    }
                }
            }
            .task { await load() }
        }

        private func load() async {
            guard let library else { return }
            do {
                let found = try await library.musicFavourites(in: viewID)
                favourites = .loaded(Found(songs: found.songs, albums: found.albums, artists: found.artists))
            } catch is CancellationError {
            } catch {
                favourites = .failed(UserMessage(error).message)
            }
        }
    }

    // MARK: - Search

    /// What a music search finds, by kind.
    private struct MusicSearchResults: View {
        let term: String
        let scope: MusicSearchScope
        @Environment(\.audioLibrary) private var library
        @Environment(AudioEngine.self) private var audio: AudioEngine?
        @State private var results: Loadable<[BaseItemDto]> = .loading

        var body: some View {
            LoadedList(
                state: results, retry: search,
                emptyTitle: String(localized: "No Results", bundle: .module, comment: "Search found nothing.")
            ) { found in
                SearchSections(found: found)
            }
            .task(id: "\(term)|\(scope)") {
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled else { return }
                await search()
            }
        }

        private func search() async {
            guard let library else { return }
            do {
                results = .loaded(try await library.searchMusic(term, scope: scope))
            } catch is CancellationError {
            } catch {
                results = .failed(UserMessage(error).message)
            }
        }
    }

    private struct SearchSections: View {
        let found: [BaseItemDto]
        @Environment(AudioEngine.self) private var audio: AudioEngine?

        var body: some View {
            let artists = found.filter { $0.type == .musicArtist }
            let albums = found.filter { $0.type == .musicAlbum }
            let songs = found.filter { $0.type == .audio }
            let playlists = found.filter { $0.type == .playlist }
            List {
                if !artists.isEmpty {
                    Section(MusicSection.artists.title) {
                        ForEach(Array(artists.prefix(8)), id: \.id) { artist in
                            NavigationLink(value: AudioRoute.artist(artist)) { ArtistRowLabel(artist: artist) }
                        }
                    }
                }
                if !albums.isEmpty {
                    Section(MusicSection.albums.title) {
                        ForEach(Array(albums.prefix(12)), id: \.id) { album in
                            NavigationLink(value: AudioRoute.album(album)) {
                                HStack(spacing: 12) {
                                    AudioCover(item: album, cornerRadius: 6).frame(width: 52)
                                    VStack(alignment: .leading) {
                                        Text(album.name ?? "")
                                        Text(album.albumArtist ?? "")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                }
                if !songs.isEmpty {
                    Section(MusicSection.songs.title) {
                        ForEach(Array(songs.enumerated()), id: \.offset) { offset, song in
                            SongRow(song: song, showsCover: true) {
                                audio?.play(songs: songs, startingAt: offset)
                            }
                        }
                    }
                }
                if !playlists.isEmpty {
                    Section(MusicSection.playlists.title) {
                        ForEach(playlists, id: \.id) { playlist in
                            NavigationLink(value: AudioRoute.playlist(playlist)) {
                                PlaylistRowLabel(playlist: playlist)
                            }
                        }
                    }
                }
            }
            .listStyle(.plain)
        }
    }

    // MARK: - Shared pieces

    /// A list that shows loading, failure and empty states for itself.
    private struct LoadedList<Value, Content: View>: View {
        let state: Loadable<Value>
        let retry: () async -> Void
        var emptyTitle: String? = nil
        @ViewBuilder let content: (Value) -> Content

        var body: some View {
            switch state {
            case .loading:
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed(let message):
                AudioUnavailable(
                    title: String(localized: "Couldn't Load Music", bundle: .module, comment: "Music failure title."),
                    symbol: "exclamationmark.triangle", message: message
                ) { Task { await retry() } }
            case .loaded(let value):
                if let emptyTitle, (value as? [BaseItemDto])?.isEmpty == true {
                    ContentUnavailableView(emptyTitle, systemImage: "music.note")
                } else {
                    content(value)
                }
            }
        }
    }

    /// Play and Shuffle side by side.
    private struct PlayShuffleButtons: View {
        let songs: [BaseItemDto]
        @Environment(AudioEngine.self) private var audio: AudioEngine?

        var body: some View {
            HStack(spacing: 12) {
                Button {
                    audio?.play(songs: songs)
                } label: {
                    Label(
                        String(localized: "Play", bundle: .module, comment: "Button that starts playback."),
                        systemImage: "play.fill"
                    )
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                Button {
                    audio?.play(songs: songs, shuffled: true)
                } label: {
                    Label(
                        String(localized: "Shuffle", bundle: .module, comment: "Button that shuffles."),
                        systemImage: "shuffle"
                    )
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glass)
            }
            .controlSize(.large)
            .disabled(songs.isEmpty)
        }
    }

    /// An album's cover, title and artist, opening the album.
    struct AlbumCard: View {
        let album: BaseItemDto

        var body: some View {
            NavigationLink(value: AudioRoute.album(album)) {
                VStack(alignment: .leading, spacing: 4) {
                    AudioCover(item: album)
                    Text(album.name ?? "")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(album.albumArtist ?? album.productionYear.map(String.init) ?? "")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .hoverEffect(.lift)
            .accessibilityElement(children: .combine)
        }
    }

    /// Albums in a grid of covers, each opening its album.
    struct AlbumGrid: View {
        let albums: [BaseItemDto]

        var body: some View {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 16, alignment: .top)], spacing: 20) {
                ForEach(albums, id: \.id) { album in
                    AlbumCard(album: album)
                }
            }
        }
    }

    /// One song in a list, with its number or cover, its name, its artist and how long it runs. Long-press for
    /// favourite, playlist, mix and queue actions.
    struct SongRow: View {
        let song: BaseItemDto
        var showsCover = false
        var showsArtist = true
        let play: () -> Void
        @Environment(AudioEngine.self) private var audio: AudioEngine?
        @Environment(MusicFavourites.self) private var favourites: MusicFavourites?
        @Environment(\.audioLibrary) private var library
        @State private var addingToPlaylist = false

        private var isCurrent: Bool { audio?.current?.id == song.id }

        var body: some View {
            Button(action: play) {
                HStack(spacing: 12) {
                    leading
                    VStack(alignment: .leading, spacing: 2) {
                        Text(song.name ?? "")
                            .font(.body)
                            .foregroundStyle(isCurrent ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                            .lineLimit(1)
                        if showsArtist, let artist = song.artists?.first ?? song.albumArtist {
                            Text(artist)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 8)
                    if favourites?.isFavourite(song) == true {
                        Image(systemName: "heart.fill")
                            .font(.caption)
                            .foregroundStyle(.pink)
                            .accessibilityLabel(String(localized: "Favourite", bundle: .module, comment: "Marker."))
                    }
                    if let ticks = song.runTimeTicks {
                        Text(AudioTime.clock(Ticks.duration(ticks)))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 6)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .contextMenu { menu }
            .sheet(isPresented: $addingToPlaylist) {
                AddToPlaylistSheet(songIDs: song.id.map { [$0] } ?? [])
            }
        }

        @ViewBuilder private var leading: some View {
            if showsCover {
                AudioCover(item: song, cornerRadius: 6).frame(width: 44)
            } else {
                Group {
                    if isCurrent {
                        Image(systemName: "speaker.wave.2.fill")
                            .symbolEffect(.variableColor.iterative, isActive: audio?.isPlaying == true)
                            .foregroundStyle(.tint)
                    } else {
                        Text(song.indexNumber.map(String.init) ?? "")
                            .foregroundStyle(.secondary)
                    }
                }
                .font(.subheadline.monospacedDigit())
                .frame(width: 28)
            }
        }

        @ViewBuilder private var menu: some View {
            Button {
                favourites?.toggle(song, library: library)
            } label: {
                if favourites?.isFavourite(song) == true {
                    Label(
                        String(localized: "Remove from Favourites", bundle: .module, comment: "Button."),
                        systemImage: "heart.slash")
                } else {
                    Label(
                        String(localized: "Add to Favourites", bundle: .module, comment: "Button."),
                        systemImage: "heart")
                }
            }
            Button {
                addingToPlaylist = true
            } label: {
                Label(
                    String(localized: "Add to Playlist…", bundle: .module, comment: "Menu item."),
                    systemImage: "text.badge.plus")
            }
            Button {
                startMix()
            } label: {
                Label(
                    String(localized: "Start Mix", bundle: .module, comment: "Menu item that plays similar songs."),
                    systemImage: "dot.radiowaves.left.and.right")
            }
            Divider()
            Button {
                audio?.playNext([song])
            } label: {
                Label(
                    String(localized: "Play Next", bundle: .module, comment: "Menu item that queues a song next."),
                    systemImage: "text.line.first.and.arrowtriangle.forward")
            }
            Button {
                audio?.addToQueue([song])
            } label: {
                Label(
                    String(localized: "Add to Queue", bundle: .module, comment: "Menu item that queues a song last."),
                    systemImage: "text.line.last.and.arrowtriangle.forward")
            }
        }

        private func startMix() {
            guard let library, let audio, let id = song.id else { return }
            Task {
                if let mix = try? await library.instantMix(from: id), !mix.isEmpty { audio.play(songs: mix) }
            }
        }
    }

    // MARK: - Album and artist

    /// An album: its cover, Play and Shuffle, and its songs.
    struct AlbumView: View {
        let album: BaseItemDto
        @Environment(\.audioLibrary) private var library
        @Environment(AudioEngine.self) private var audio: AudioEngine?
        @State private var tracks: Loadable<[BaseItemDto]> = .loading
        @State private var addingToPlaylist = false

        var body: some View {
            ScrollView {
                VStack(spacing: 16) {
                    AudioCover(item: album, cornerRadius: 14)
                        .frame(maxWidth: 280)
                        .shadow(color: .black.opacity(0.25), radius: 20, y: 10)
                        .padding(.top, 8)
                    header
                    PlayShuffleButtons(songs: loadedTracks)
                    trackList
                }
                .padding(.horizontal)
                .padding(.bottom, 24)
                .readableWidth()
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .primaryAction) { FavouriteButton(item: album) }
                ToolbarItem(placement: .primaryAction) { albumMenu }
            }
            .sheet(isPresented: $addingToPlaylist) {
                AddToPlaylistSheet(songIDs: loadedTracks.compactMap(\.id))
            }
            .task { await load() }
        }

        private var header: some View {
            VStack(spacing: 4) {
                Text(album.name ?? "")
                    .font(.title2.bold())
                    .multilineTextAlignment(.center)
                if let artist = album.albumArtist {
                    if let artistID = album.albumArtists?.first?.id {
                        NavigationLink(value: AudioRoute.artist(BaseItemDto(id: artistID, name: artist))) {
                            Text(artist).font(.title3)
                        }
                    } else {
                        Text(artist).font(.title3).foregroundStyle(.tint)
                    }
                }
                Text(details)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }

        private var albumMenu: some View {
            Menu {
                Button {
                    addingToPlaylist = true
                } label: {
                    Label(
                        String(localized: "Add to Playlist…", bundle: .module, comment: "Menu item."),
                        systemImage: "text.badge.plus")
                }
                Button {
                    Task { await playMix() }
                } label: {
                    Label(
                        String(localized: "Start Mix", bundle: .module, comment: "Menu item that plays similar songs."),
                        systemImage: "dot.radiowaves.left.and.right")
                }
                Button {
                    audio?.playNext(loadedTracks)
                } label: {
                    Label(
                        String(localized: "Play Next", bundle: .module, comment: "Menu item that queues a song next."),
                        systemImage: "text.line.first.and.arrowtriangle.forward")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .accessibilityLabel(String(localized: "More", bundle: .module, comment: "Menu button."))
            }
        }

        private var loadedTracks: [BaseItemDto] {
            if case .loaded(let songs) = tracks { return songs }
            return []
        }

        private var details: String {
            var parts: [String] = []
            if let year = album.productionYear { parts.append(String(year)) }
            if let length = AudioTime.length(ticks: album.runTimeTicks) { parts.append(length) }
            return parts.joined(separator: " · ")
        }

        @ViewBuilder private var trackList: some View {
            switch tracks {
            case .loading:
                ProgressView().padding(.top, 40)
            case .failed(let message):
                AudioUnavailable(
                    title: String(localized: "Couldn't Load Songs", bundle: .module, comment: "Album failure title."),
                    symbol: "exclamationmark.triangle", message: message
                ) { Task { await load() } }
            case .loaded(let songs):
                let discs = Set(songs.compactMap(\.parentIndexNumber)).count > 1
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(songs.enumerated()), id: \.element.id) { offset, song in
                        if discs, song.parentIndexNumber != (offset > 0 ? songs[offset - 1].parentIndexNumber : nil) {
                            Text(
                                String(
                                    localized: "Disc \(song.parentIndexNumber ?? 1)", bundle: .module,
                                    comment: "Heading over an album's disc.")
                            )
                            .font(.headline)
                            .padding(.top, 16)
                        }
                        SongRow(
                            song: song,
                            showsArtist: song.artists?.first != nil && song.artists?.first != album.albumArtist
                        ) {
                            audio?.play(songs: songs, startingAt: offset)
                        }
                        Divider().padding(.leading, 40)
                    }
                }
            }
        }

        private func load() async {
            guard let library, let id = album.id else { return }
            do {
                tracks = .loaded(try await library.tracks(ofAlbum: id))
            } catch is CancellationError {
            } catch {
                tracks = .failed(UserMessage(error).message)
            }
        }

        private func playMix() async {
            guard let library, let audio, let id = album.id else { return }
            if let songs = try? await library.instantMix(from: id), !songs.isEmpty { audio.play(songs: songs) }
        }
    }

    /// An artist: photo, biography, a mix and shuffle, and their albums.
    struct ArtistView: View {
        let artist: BaseItemDto
        @Environment(\.audioLibrary) private var library
        @Environment(AudioEngine.self) private var audio: AudioEngine?
        @State private var details: BaseItemDto?
        @State private var albums: Loadable<[BaseItemDto]> = .loading

        var body: some View {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    header
                    if let overview = (details ?? artist).overview, !overview.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(String(localized: "About", bundle: .module, comment: "Heading over a biography."))
                                .font(.title3.bold())
                            ExpandableText(overview, lineLimit: 4)
                        }
                    }
                    discography
                }
                .padding(.horizontal)
                .padding(.bottom, 24)
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .primaryAction) { FavouriteButton(item: details ?? artist) }
            }
            .task { await load() }
        }

        private var header: some View {
            VStack(spacing: 12) {
                AudioCover(item: details ?? artist, cornerRadius: 90, symbol: "music.mic")
                    .frame(width: 180)
                    .shadow(color: .black.opacity(0.25), radius: 20, y: 10)
                Text(artist.name ?? "")
                    .font(.largeTitle.bold())
                    .multilineTextAlignment(.center)
                HStack(spacing: 12) {
                    Button {
                        Task { await playMix() }
                    } label: {
                        Label(
                            String(localized: "Mix", bundle: .module, comment: "Button that plays a mix."),
                            systemImage: "dot.radiowaves.left.and.right"
                        )
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glassProminent)
                    Button {
                        Task { await shuffle() }
                    } label: {
                        Label(
                            String(localized: "Shuffle", bundle: .module, comment: "Button that shuffles."),
                            systemImage: "shuffle"
                        )
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glass)
                }
                .controlSize(.large)
            }
            .frame(maxWidth: .infinity)
        }

        @ViewBuilder private var discography: some View {
            switch albums {
            case .loading:
                ProgressView().frame(maxWidth: .infinity).padding(.top, 40)
            case .failed(let message):
                AudioUnavailable(
                    title: String(localized: "Couldn't Load Albums", bundle: .module, comment: "Artist failure title."),
                    symbol: "exclamationmark.triangle", message: message
                ) { Task { await load() } }
            case .loaded(let albums):
                Text(String(localized: "Discography", bundle: .module, comment: "Heading over albums."))
                    .font(.title3.bold())
                AlbumGrid(albums: albums)
            }
        }

        private func load() async {
            guard let library, let id = artist.id else { return }
            details = try? await library.audioItem(id: id)
            do {
                albums = .loaded(try await library.albums(byArtist: id))
            } catch is CancellationError {
            } catch {
                albums = .failed(UserMessage(error).message)
            }
        }

        private func playMix() async {
            guard let library, let audio, let id = artist.id else { return }
            if let songs = try? await library.instantMix(from: id), !songs.isEmpty { audio.play(songs: songs) }
        }

        private func shuffle() async {
            guard let library, let audio, let id = artist.id else { return }
            if let songs = try? await library.shuffledSongs(in: nil, artistID: id), !songs.isEmpty {
                audio.play(songs: songs)
            }
        }
    }

    extension Array where Element == BaseItemDto {
        /// The items whose name, artist or album contains `term`, or all of them for an empty term.
        func filtered(by term: String) -> [BaseItemDto] {
            let term = term.trimmingCharacters(in: .whitespaces)
            guard !term.isEmpty else { return self }
            return filter {
                ($0.name ?? "").localizedCaseInsensitiveContains(term)
                    || ($0.albumArtist ?? "").localizedCaseInsensitiveContains(term)
                    || ($0.album ?? "").localizedCaseInsensitiveContains(term)
            }
        }
    }
#endif
