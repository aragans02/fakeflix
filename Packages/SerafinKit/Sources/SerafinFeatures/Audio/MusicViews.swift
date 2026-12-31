import JellyfinAPI
import SerafinCore
import SerafinDesign
import SerafinPlayback
import SwiftUI

// The audio screens use iOS-only navigation and controls; the package's macOS build, for tests, leaves them out.
#if os(iOS)

    // MARK: - Sections

    /// One of the music lists.
    struct MusicSectionView: View {
        let section: MusicSection

        var body: some View {
            Group {
                switch section {
                case .albums: AlbumsList()
                case .newAlbums: AlbumsList(sort: .added)
                case .artists: ArtistsList()
                case .songs: SongsList()
                case .genres: GenresList()
                case .playlists: PlaylistsList()
                case .favourites: FavouritesView()
                case .downloaded: DownloadedMusicView()
                }
            }
            .navigationTitle(section.title)
        }
    }

    struct AlbumsList: View {
        enum Sort: Hashable { case name, artist, added, year }
        @Environment(\.audioLibrary) private var library
        @Environment(\.musicViewID) private var viewID
        @State private var albums: Loadable<[BaseItemDto]> = .loading
        @State private var sort: Sort
        @Environment(AudioDownloads.self) private var downloads: AudioDownloads?
        @State private var filter = ""

        init(sort: Sort = .name) {
            _sort = State(initialValue: sort)
        }

        var body: some View {
            LoadedList(state: albums, retry: load, skeleton: .squareGrid(columnMinimum: 150)) { albums in
                FilteredItems(items: albums, term: filter) { albums in
                    ScrollView {
                        AlbumGrid(albums: albums)
                            .padding()
                    }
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
            .onConnectionChange { await load() }
            .onLibraryRefresh { await load() }
        }

        private func load() async {
            guard let library else { return }
            if musicIsOffline, let downloads {
                let found = downloads.offlineAlbums
                let sorted: [BaseItemDto] =
                    switch sort {
                    case .name, .year: found.sorted { ($0.name ?? "") < ($1.name ?? "") }
                    case .artist: found.sorted { ($0.albumArtist ?? "") < ($1.albumArtist ?? "") }
                    case .added: found
                    }
                albums = .loaded(sorted)
                return
            }
            let (fields, ascending): ([ItemSortBy], Bool) =
                switch sort {
                case .name: ([.sortName], true)
                case .artist: ([.albumArtist, .sortName], true)
                case .added: ([.dateCreated], false)
                case .year: ([.productionYear, .sortName], false)
                }
            do {
                let viewID = viewID
                try await loadInPages(
                    first: { try await library.albums(in: viewID, sortBy: fields, ascending: ascending, limit: 60) },
                    all: { try await library.albums(in: viewID, sortBy: fields, ascending: ascending) },
                    hasList: albums.isLoaded
                ) { albums = .loaded($0) }
            } catch is CancellationError {
            } catch {
                albums = .failed(UserMessage(error).message)
            }
        }
    }

    struct ArtistsList: View {
        @Environment(\.audioLibrary) private var library
        @Environment(\.musicViewID) private var viewID
        @State private var artists: Loadable<[BaseItemDto]> = .loading
        @State private var filter = ""
        @Environment(AudioDownloads.self) private var downloads: AudioDownloads?

        var body: some View {
            LoadedList(state: artists, retry: load, skeleton: .list(round: true)) { artists in
                FilteredItems(items: artists, term: filter) { artists in
                    List(artists, id: \.id) { artist in
                        AudioLink(AudioRoute.artist(artist)) {
                            ArtistRowLabel(artist: artist)
                        }
                        .listRowBackground(Color.clear)
                    }
                    .listStyle(.plain)
                }
            }
            .searchable(text: $filter)
            .task { await load() }
            .onConnectionChange { await load() }
            .onLibraryRefresh { await load() }
        }

        private func load() async {
            guard let library else { return }
            if musicIsOffline, let downloads { return artists = .loaded(downloads.offlineArtists) }
            do {
                let viewID = viewID
                try await loadInPages(
                    first: { try await library.artists(in: viewID, limit: 60) },
                    all: { try await library.artists(in: viewID) },
                    hasList: artists.isLoaded
                ) { artists = .loaded($0) }
            } catch is CancellationError {
            } catch {
                artists = .failed(UserMessage(error).message)
            }
        }
    }

    struct ArtistRowLabel: View {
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

    struct SongsList: View {
        @Environment(\.audioLibrary) private var library
        @Environment(\.musicViewID) private var viewID
        @Environment(AudioEngine.self) private var audio: AudioEngine?
        @State private var songs: Loadable<[BaseItemDto]> = .loading
        @State private var filter = ""
        @Environment(AudioDownloads.self) private var downloads: AudioDownloads?

        var body: some View {
            LoadedList(state: songs, retry: load) { songs in
                FilteredItems(items: songs, term: filter) { songs in
                    SongList(songs: songs, source: MusicSection.songs.title)
                }
            }
            .searchable(text: $filter)
            .task { await load() }
            .onConnectionChange { await load() }
            .onLibraryRefresh { await load() }
        }

        private func load() async {
            guard let library else { return }
            if musicIsOffline, let downloads {
                return songs = .loaded(downloads.songs.sorted { ($0.name ?? "") < ($1.name ?? "") })
            }
            do {
                let viewID = viewID
                try await loadInPages(
                    first: { try await library.songs(in: viewID, limit: 60) },
                    all: { try await library.songs(in: viewID) },
                    hasList: songs.isLoaded
                ) { songs = .loaded($0) }
            } catch is CancellationError {
            } catch {
                songs = .failed(UserMessage(error).message)
            }
        }
    }

    /// Songs under Play and Shuffle, each playing the list from itself.
    struct SongList: View {
        let songs: [BaseItemDto]
        /// The list's name, for the player's "Playing from".
        var source: String? = nil
        @Environment(AudioEngine.self) private var audio: AudioEngine?

        var body: some View {
            List {
                PlayShuffleButtons(songs: songs, source: source)
                    .listRowSeparator(.hidden)
                ForEach(Array(songs.enumerated()), id: \.offset) { offset, song in
                    SongRow(song: song, showsCover: true) {
                        audio?.play(songs: songs, startingAt: offset, source: source)
                    }
                }
            }
            .listStyle(.plain)
        }
    }

    /// A genre's albums, with a mix of the genre.
    struct GenreView: View {
        let genre: BaseItemDto
        @Environment(\.audioLibrary) private var library
        @Environment(\.musicViewID) private var viewID
        @Environment(AudioEngine.self) private var audio: AudioEngine?
        @State private var albums: Loadable<[BaseItemDto]> = .loading
        @Environment(AudioDownloads.self) private var downloads: AudioDownloads?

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
            .onConnectionChange { await load() }
        }

        private func load() async {
            guard let library, let id = genre.id else { return }
            if musicIsOffline, let downloads {
                let ids = Set(downloads.songs.filter { song in MixMaker.genres(of: song).values.contains { $0.caseInsensitiveCompare(genre.name ?? "") == .orderedSame } }.compactMap(\.albumID))
                return albums = .loaded(downloads.offlineAlbums.filter { $0.id.map(ids.contains) ?? false })
            }
            do {
                albums = .loaded(try await library.albums(inGenre: id, viewID: viewID))
            } catch is CancellationError {
            } catch {
                albums = .failed(UserMessage(error).message)
            }
        }

        private func playMix() async {
            guard let library, let audio, let id = genre.id else { return }
            if musicIsOffline, let downloads {
                let songs = downloads.songs.filter { song in MixMaker.genres(of: song).values.contains { $0.caseInsensitiveCompare(genre.name ?? "") == .orderedSame } }.shuffled()
                if !songs.isEmpty { audio.play(songs: songs, source: genre.name) }
                return
            }
            if let songs = try? await library.genreMix(id), !songs.isEmpty {
                audio.play(songs: songs, source: genre.name)
            }
        }
    }

    struct PlaylistsList: View {
        @Environment(\.audioLibrary) private var library
        @State private var playlists: Loadable<[BaseItemDto]> = .loading
        @State private var naming = false
        /// The playlists a swipe asked to delete, until it's confirmed.
        @State private var doomed: [BaseItemDto] = []
        @Environment(AudioDownloads.self) private var downloads: AudioDownloads?
        @State private var name = ""

        var body: some View {
            LoadedList(
                state: playlists, retry: load,
                emptyTitle: String(localized: "No Playlists", bundle: .module, comment: "Shown with no playlists.")
            ) { playlists in
                List {
                    ForEach(playlists, id: \.id) { playlist in
                        AudioLink(AudioRoute.playlist(playlist)) {
                            PlaylistRowLabel(playlist: playlist)
                        }
                        .listRowBackground(Color.clear)
                    }
                    .onDelete { offsets in doomed = offsets.map { playlists[$0] } }
                }
                .listStyle(.plain)
            }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button {
                            naming = true
                        } label: {
                            Label(
                                String(localized: "New Playlist", bundle: .module, comment: "Button."),
                                systemImage: "plus")
                        }
                        AudioLink(AudioRoute.imports) {
                            Label(
                                String(localized: "Import from Spotify or Apple Music", bundle: .module, comment: "Button."),
                                systemImage: "square.and.arrow.down")
                        }
                    } label: {
                        Image(systemName: "plus")
                            .accessibilityLabel(String(localized: "Add Playlist", bundle: .module, comment: "Button."))
                    }
                }
            }
            // A swipe is easily made by mistake, and a deleted playlist can't be brought back.
            .confirmationDialog(
                String(
                    localized: "Delete \(doomed.first?.name ?? "")?", bundle: .module,
                    comment: "Asks before deleting a playlist."),
                isPresented: Binding(get: { !doomed.isEmpty }, set: { if !$0 { doomed = [] } }),
                titleVisibility: .visible, presenting: doomed
            ) { playlists in
                Button(
                    String(localized: "Delete Playlist", bundle: .module, comment: "Button."), role: .destructive
                ) {
                    Task { await delete(playlists) }
                }
            } message: { _ in
                Text(String(localized: "The songs stay in your library.", bundle: .module, comment: "Delete note."))
            }
            .alert(String(localized: "New Playlist", bundle: .module, comment: "Alert title."), isPresented: $naming) {
                TextField(String(localized: "Name", bundle: .module, comment: "Playlist name field."), text: $name)
                Button(String(localized: "Create", bundle: .module, comment: "Button that makes a playlist.")) {
                    Task { await create() }
                }
                Button(String(localized: "Cancel", bundle: .module, comment: "Button."), role: .cancel) {}
            }
            .task { await load() }
            .onConnectionChange { await load() }
        }

        private func load() async {
            guard let library else { return }
            if musicIsOffline, let downloads { return playlists = .loaded(downloads.offlinePlaylists) }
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

    struct PlaylistRowLabel: View {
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

    /// A playlist's songs: play, shuffle, and change it in place, adding, removing, reordering and renaming.
    struct PlaylistView: View {
        let playlist: BaseItemDto
        @Environment(\.audioLibrary) private var library
        @Environment(AudioEngine.self) private var audio: AudioEngine?
        @Environment(AudioDownloads.self) private var downloads: AudioDownloads?
        @Environment(\.dismiss) private var dismiss
        @State private var songs: Loadable<[BaseItemDto]> = .loading
        @State private var name: String?
        @State private var addingSongs = false
        @State private var renaming = false
        @State private var newName = ""
        @State private var confirmingDelete = false
        @State private var editMode: EditMode = .inactive
        @State private var changes = 0
        @State private var isScrolled = false

        private var title: String { name ?? playlist.name ?? "" }
        /// On Repeat is remade by the app itself, and nothing can change while offline.
        private var canEdit: Bool { !musicIsOffline && playlist.name != LibraryRepository.onRepeatName }

        var body: some View {
            LoadedList(state: songs, retry: load) { songs in
                List {
                    header(songs)
                    if songs.isEmpty {
                        ContentUnavailableView(
                            String(localized: "No Songs Yet", bundle: .module, comment: "An empty playlist."),
                            systemImage: "music.note.list")
                            .listRowSeparator(.hidden)
                            .listRowBackground(Color.clear)
                    }
                    ForEach(Array(songs.enumerated()), id: \.offset) { offset, song in
                        SongRow(
                            song: song, showsCover: true,
                            removeFromPlaylist: canEdit ? { remove(at: IndexSet(integer: offset)) } : nil
                        ) {
                            audio?.play(songs: songs, startingAt: offset, source: title)
                        }
                    }
                    .onDelete(perform: canEdit ? { remove(at: $0) } : nil)
                    .onMove(perform: canEdit ? { move(from: $0, to: $1) } : nil)
                }
                .listStyle(.plain)
                .environment(\.editMode, $editMode)
            }
            .toolbar { toolbar }
            .navigationBarTitleDisplayMode(.inline)
            .pageBar(
                title, after: 250, isScrolled: $isScrolled,
                play: currentSongs.isEmpty || editMode.isEditing
                    ? nil : { playAll() }
            )
            .sheet(isPresented: $addingSongs, onDismiss: { Task { await load(fresh: true) } }) {
                if let id = playlist.id {
                    AddSongsSheet(playlistID: id, existing: Set(currentSongs.compactMap(\.id)))
                }
            }
            .alert(
                String(localized: "Rename Playlist", bundle: .module, comment: "Alert title."), isPresented: $renaming
            ) {
                TextField(String(localized: "Name", bundle: .module, comment: "Playlist name field."), text: $newName)
                Button(String(localized: "Save", bundle: .module, comment: "Button that renames a playlist.")) {
                    Task { await rename() }
                }
                .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
                Button(String(localized: "Cancel", bundle: .module, comment: "Button."), role: .cancel) {}
            }
            .confirmationDialog(
                String(localized: "Delete \(title)?", bundle: .module, comment: "Asks before deleting a playlist."),
                isPresented: $confirmingDelete, titleVisibility: .visible
            ) {
                Button(
                    String(localized: "Delete Playlist", bundle: .module, comment: "Button."), role: .destructive
                ) {
                    Task { await deletePlaylist() }
                }
            } message: {
                Text(String(localized: "The songs stay in your library.", bundle: .module, comment: "Delete note."))
            }
            .sensoryFeedback(.success, trigger: changes)
            .task { await load() }
            .onConnectionChange { await load() }
        }

        private func playAll() {
            audio?.play(songs: currentSongs, source: title)
        }

        private var currentSongs: [BaseItemDto] {
            if case .loaded(let songs) = songs { return songs }
            return []
        }

        private func header(_ songs: [BaseItemDto]) -> some View {
            #if targetEnvironment(macCatalyst)
                MacMusicHeader(
                    kind: String(localized: "Playlist", bundle: .module, comment: "Kind of item on a card."), title: title
                ) {
                    if playlist.name == LibraryRepository.onRepeatName {
                        OnRepeatCover(compact: true).clipShape(.rect(cornerRadius: 10, style: .continuous))
                    } else {
                        AudioCover(item: playlist, cornerRadius: 10, symbol: "music.note.list")
                    }
                } details: {
                    EmptyView()
                } buttons: {
                    PlayShuffleButtons(songs: songs, source: title) {
                        if canEdit {
                            Button {
                                addingSongs = true
                            } label: {
                                Label(
                                    String(localized: "Add Songs", bundle: .module, comment: "Button that adds to a playlist."),
                                    systemImage: "plus"
                                )
                                .macChip()
                            }
                        }
                    }
                }
            #else
            VStack(spacing: 12) {
                Group {
                    if playlist.name == LibraryRepository.onRepeatName {
                        // The name is written under the cover, so the cover goes without it.
                        OnRepeatCover(compact: true).clipShape(.rect(cornerRadius: 16, style: .continuous))
                    } else {
                        AudioCover(item: playlist, cornerRadius: 16, symbol: "music.note.list")
                    }
                }
                .frame(maxWidth: 220)
                .frame(maxWidth: .infinity)
                Text(title)
                    .font(.title2.bold())
                    .frame(maxWidth: .infinity, alignment: .leading)
                PlayShuffleButtons(songs: songs, source: title)
                if canEdit {
                    Button {
                        addingSongs = true
                    } label: {
                        Label(
                            String(localized: "Add Songs", bundle: .module, comment: "Button that adds to a playlist."),
                            systemImage: "plus"
                        )
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glass)
                }
            }
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            #endif
        }

        @ToolbarContentBuilder private var toolbar: some ToolbarContent {
            if case .loaded(let songs) = songs, !editMode.isEditing, !isScrolled {
                ToolbarItem(placement: .primaryAction) { DownloadToolbarButton(items: songs, collection: playlist) }
            }
            if canEdit {
                ToolbarItem(placement: .primaryAction) {
                    if editMode.isEditing {
                        Button(String(localized: "Done", bundle: .module, comment: "Ends editing a playlist.")) {
                            withAnimation { editMode = .inactive }
                        }
                        .fontWeight(.semibold)
                    } else {
                        Menu {
                            Button {
                                addingSongs = true
                            } label: {
                                Label(
                                    String(localized: "Add Songs", bundle: .module, comment: "Menu item."),
                                    systemImage: "plus")
                            }
                            Button {
                                withAnimation { editMode = .active }
                            } label: {
                                Label(
                                    String(localized: "Edit Songs", bundle: .module, comment: "Reorder or remove."),
                                    systemImage: "arrow.up.arrow.down")
                            }
                            Button {
                                newName = title
                                renaming = true
                            } label: {
                                Label(
                                    String(localized: "Rename…", bundle: .module, comment: "Menu item."),
                                    systemImage: "pencil")
                            }
                            Divider()
                            Button(role: .destructive) {
                                confirmingDelete = true
                            } label: {
                                Label(
                                    String(localized: "Delete Playlist", bundle: .module, comment: "Menu item."),
                                    systemImage: "trash")
                            }
                        } label: {
                            Image(systemName: "ellipsis")
                        }
                        .accessibilityLabel(
                            String(localized: "Edit Playlist", bundle: .module, comment: "Menu button."))
                    }
                }
            }
        }

        private func load() async {
            await load(fresh: false)
        }

        /// The playlist's songs; `fresh` after a change, so a cached answer from before it doesn't show.
        private func load(fresh: Bool) async {
            guard let library, let id = playlist.id else { return }
            if musicIsOffline, let downloads {
                // The playlist as saved with its download, or as last seen, with only the songs that are here.
                let seen = (try? await library.playlistSongs(id)).map(downloads.onlyDownloaded) ?? []
                return songs = .loaded(seen.isEmpty ? downloads.savedSongs(of: id) ?? [] : seen)
            }
            do {
                let found =
                    fresh
                    ? try await LibraryRepository.readingFresh { try await library.playlistSongs(id) }
                    : try await library.playlistSongs(id)
                songs = .loaded(found)
            } catch is CancellationError {
            } catch {
                songs = .failed(UserMessage(error).message)
            }
        }

        /// Takes songs out straight away, then tells the server; if it refuses, the playlist shows as it is there.
        private func remove(at offsets: IndexSet) {
            guard case .loaded(var current) = songs, let library, let id = playlist.id else { return }
            let entries = offsets.compactMap { current.indices.contains($0) ? current[$0].playlistItemID : nil }
            withAnimation(.snappy) {
                current.remove(atOffsets: offsets)
                songs = .loaded(current)
            }
            changes += 1
            Task {
                do {
                    try await library.removeFromPlaylist(id, entryIDs: entries)
                } catch {
                    await load(fresh: true)
                }
            }
        }

        private func move(from source: IndexSet, to destination: Int) {
            guard case .loaded(var current) = songs, let library, let id = playlist.id, let from = source.first,
                let entry = current[from].playlistItemID
            else { return }
            current.move(fromOffsets: source, toOffset: destination)
            songs = .loaded(current)
            guard let newIndex = current.firstIndex(where: { $0.playlistItemID == entry }) else { return }
            Task {
                do {
                    try await library.movePlaylistEntry(id, entryID: entry, to: newIndex)
                } catch {
                    await load(fresh: true)
                }
            }
        }

        private func rename() async {
            let trimmed = newName.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, let library, let id = playlist.id else { return }
            let before = name
            name = trimmed
            do {
                try await library.renamePlaylist(id, to: trimmed)
                changes += 1
            } catch {
                name = before
            }
        }

        private func deletePlaylist() async {
            guard let library, let id = playlist.id else { return }
            guard (try? await library.deletePlaylist(id)) != nil else { return }
            dismiss()
        }
    }

    /// Finds songs and adds each to a playlist with one tap, starting from what was played lately.
    struct AddSongsSheet: View {
        let playlistID: String
        /// Songs already in the playlist, ticked.
        let existing: Set<String>
        @Environment(\.audioLibrary) private var library
        @Environment(\.musicViewID) private var viewID
        @Environment(\.dismiss) private var dismiss
        @State private var term = ""
        @State private var results: [BaseItemDto] = []
        @State private var recent: [BaseItemDto] = []
        @State private var added: Set<String> = []
        @State private var searching = false

        private var isSearching: Bool { !term.trimmingCharacters(in: .whitespaces).isEmpty }

        var body: some View {
            NavigationStack {
                List {
                    if isSearching {
                        if results.isEmpty, !searching {
                            ContentUnavailableView.search(text: term)
                                .listRowSeparator(.hidden)
                        }
                        rows(results)
                    } else if !recent.isEmpty {
                        Section {
                            rows(recent)
                        } header: {
                            Text(String(localized: "Recently Played", bundle: .module, comment: "Section header."))
                        }
                    }
                }
                .listStyle(.plain)
                .searchable(
                    text: $term, placement: .navigationBarDrawer(displayMode: .always),
                    prompt: String(localized: "Songs", bundle: .module, comment: "Search field prompt."))
                .task(id: term) { await search() }
                .navigationTitle(String(localized: "Add Songs", bundle: .module, comment: "Sheet title."))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(role: .confirm) { dismiss() }
                    }
                }
                .sensoryFeedback(.success, trigger: added.count)
            }
            .task {
                recent = (try? await library?.recentlyPlayedSongs(in: viewID, limit: 30)) ?? []
            }
        }

        private func rows(_ songs: [BaseItemDto]) -> some View {
            ForEach(songs, id: \.id) { song in
                let id = song.id ?? ""
                let isIn = added.contains(id) || existing.contains(id)
                Button {
                    Task { await add(song) }
                } label: {
                    HStack(spacing: 12) {
                        AudioCover(item: song, cornerRadius: 4).frame(width: 44)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(song.name ?? "")
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Text((song.artists ?? []).first ?? song.albumArtist ?? "")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: isIn ? "checkmark.circle.fill" : "plus.circle")
                            .font(.title2)
                            .foregroundStyle(.tint)
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .disabled(added.contains(id))
                .accessibilityLabel(song.name ?? "")
                .accessibilityValue(
                    isIn
                        ? String(localized: "In the playlist", bundle: .module, comment: "Song already added.")
                        : "")
                .accessibilityHint(String(localized: "Adds it to the playlist", bundle: .module, comment: "Hint."))
            }
        }

        private func search() async {
            let trimmed = term.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, let library else { return results = [] }
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            searching = true
            defer { searching = false }
            if let found = try? await library.searchMusic(trimmed, scope: .songs), !Task.isCancelled {
                results = found
            }
        }

        private func add(_ song: BaseItemDto) async {
            guard let id = song.id, let library, !added.contains(id) else { return }
            withAnimation(.snappy) { _ = added.insert(id) }
            do {
                try await library.addToPlaylist(playlistID, songIDs: [id])
            } catch {
                withAnimation(.snappy) { _ = added.remove(id) }
            }
        }
    }

    /// Favourite songs, albums and artists.
    struct FavouritesView: View {
        enum Kind: Hashable { case songs, albums, artists }
        struct Found {
            let songs: [BaseItemDto]
            let albums: [BaseItemDto]
            let artists: [BaseItemDto]
        }

        @Environment(AudioDownloads.self) private var downloads: AudioDownloads?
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
                    case .songs where found.songs.isEmpty, .albums where found.albums.isEmpty,
                        .artists where found.artists.isEmpty:
                        ContentUnavailableView(
                            String(localized: "No Favourites Yet", bundle: .module, comment: "No favourites of a kind."),
                            systemImage: "heart",
                            description: Text(
                                String(
                                    localized: "Tap the heart on something you like and it shows here.", bundle: .module,
                                    comment: "How to add a favourite.")))
                    case .songs:
                        SongList(songs: found.songs, source: MusicSection.favourites.title)
                    case .albums:
                        ScrollView { AlbumGrid(albums: found.albums).padding() }
                    case .artists:
                        List(found.artists, id: \.id) { artist in
                            AudioLink(AudioRoute.artist(artist)) { ArtistRowLabel(artist: artist) }
                                .listRowBackground(Color.clear)
                        }
                        .listStyle(.plain)
                    }
                }
            }
            .task { await load() }
            .onConnectionChange { await load() }
        }

        private func load() async {
            guard let library else { return }
            if musicIsOffline, let downloads {
                let songs = downloads.songs.filter { $0.userData?.isFavorite == true }
                return favourites = .loaded(Found(songs: songs, albums: [], artists: []))
            }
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
    struct MusicSearchResults: View {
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

    struct SearchSections: View {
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
                            AudioLink(AudioRoute.artist(artist)) { ArtistRowLabel(artist: artist) }
                        }
                    }
                }
                if !albums.isEmpty {
                    Section(MusicSection.albums.title) {
                        ForEach(Array(albums.prefix(12)), id: \.id) { album in
                            AudioLink(AudioRoute.album(album)) {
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
                                audio?.play(songs: songs, startingAt: offset, source: MusicSource.search)
                            }
                        }
                    }
                }
                if !playlists.isEmpty {
                    Section(MusicSection.playlists.title) {
                        ForEach(playlists, id: \.id) { playlist in
                            AudioLink(AudioRoute.playlist(playlist)) {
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
    struct LoadedList<Value, Content: View>: View {
        let state: Loadable<Value>
        let retry: () async -> Void
        var emptyTitle: String? = nil
        var skeleton: Skeleton.Layout = .list()
        @ViewBuilder let content: (Value) -> Content

        var body: some View {
            switch state {
            case .loading:
                Skeleton(skeleton)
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

    /// The row over a list of songs, laid out like a streaming service's: how many songs and how long on the left,
    /// Shuffle and a big round Play on the right.
    struct PlayShuffleButtons<More: View>: View {
        let songs: [BaseItemDto]
        /// What the songs are from, for the player's "Playing from".
        let source: String?
        private let more: More

        /// Creates the buttons, with `more` of a page's own after them on the Mac.
        init(songs: [BaseItemDto], source: String? = nil, @ViewBuilder more: () -> More) {
            self.songs = songs
            self.source = source
            self.more = more()
        }

        @Environment(AudioEngine.self) private var audio: AudioEngine?

        private var summary: String {
            let ticks = songs.compactMap(\.runTimeTicks).reduce(0, +)
            guard !songs.isEmpty else { return "" }
            let count = String(
                localized: "\(songs.count) songs", bundle: .module, comment: "Number of songs in a list.")
            guard ticks > 0 else { return count }
            return "\(count) · \(AudioTime.length(Ticks.duration(ticks)))"
        }

        var body: some View {
            HStack(spacing: 20) {
                #if targetEnvironment(macCatalyst)
                    playButton
                    shuffleButton
                    more
                    Spacer(minLength: 0)
                    Text(summary)
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                #else
                    Text(summary)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    shuffleButton
                    playButton
                #endif
            }
            .buttonStyle(.plain)
            .disabled(songs.isEmpty)
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
        }

        private var shuffleButton: some View {
                Button {
                    audio?.play(songs: songs, shuffled: true, source: source)
                } label: {
                    Image(systemName: "shuffle")
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(.tint)
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                }
                .pointerLift()
                .accessibilityLabel(String(localized: "Shuffle", bundle: .module, comment: "Button that shuffles."))
        }

        private var playButton: some View {
                Button {
                    audio?.play(songs: songs, source: source)
                } label: {
                    Image(systemName: "play.fill")
                        .font(.title2.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 56, height: 56)
                        .background(.tint, in: .circle)
                        .contentShape(.circle)
                }
                .pointerLift()
                .accessibilityLabel(String(localized: "Play", bundle: .module, comment: "Button that starts playback."))
                .sensoryFeedback(.impact, trigger: audio?.current?.id)
        }
    }

    extension PlayShuffleButtons where More == EmptyView {
        init(songs: [BaseItemDto], source: String? = nil) {
            self.init(songs: songs, source: source) { EmptyView() }
        }
    }

    /// An album's cover, title and artist, opening the album.
    struct AlbumCard: View {
        let album: BaseItemDto

        var body: some View {
            AudioLink(AudioRoute.album(album)) {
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
            .pointerLift()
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
        /// The song's number on its album, shown where the cover would be.
        var number: Int? = nil
        var showsArtist = true
        /// Takes the song out of the playlist it's shown in. Nil outside a playlist.
        var removeFromPlaylist: (() -> Void)? = nil
        let play: () -> Void
        @Environment(AudioEngine.self) private var audio: AudioEngine?
        @Environment(MusicFavourites.self) private var favourites: MusicFavourites?
        @Environment(\.musicViewID) private var viewID
        @Environment(\.audioLibrary) private var library
        @State private var addingToPlaylist = false
        @State private var queued = 0
        @State private var isPointerInside = false
        @Environment(AudioDownloads.self) private var downloads: AudioDownloads?

        private var isCurrent: Bool { audio?.current?.id == song.id }

        // The Mac's own text styles are too small for a list of songs.
        #if targetEnvironment(macCatalyst)
            private static let titleFont = Font.system(size: 14, weight: .medium)
            private static let artistFont = Font.system(size: 13)
            private static let coverSide: CGFloat = 44
        #else
            private static let titleFont = Font.body
            private static let artistFont = Font.subheadline
            private static let coverSide: CGFloat = 52
        #endif

        /// Every artist on the song, as "benny blanco, Juice WRLD".
        private var artistLine: String {
            let names = song.artists ?? []
            return names.isEmpty ? (song.albumArtist ?? "") : names.joined(separator: ", ")
        }

        var body: some View {
            HStack(spacing: 8) {
                Button(action: play) {
                    HStack(spacing: 14) {
                        if showsCover {
                            AudioCover(item: song, cornerRadius: 4).frame(width: Self.coverSide)
                                .overlay {
                                    // Only the Mac has a pointer to show it for.
                                    if isPointerInside {
                                        Image(systemName: "play.fill")
                                            .foregroundStyle(.white)
                                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                                            .background(.black.opacity(0.5), in: .rect(cornerRadius: 4))
                                    }
                                }
                        } else if let number {
                            Text(isPointerInside ? "▶" : String(number))
                                .font(.body.monospacedDigit())
                                .foregroundStyle(isCurrent ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                                .frame(minWidth: 24, alignment: .trailing)
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            Text(song.name ?? "")
                                .font(Self.titleFont)
                                .foregroundStyle(isCurrent ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                                .lineLimit(1)
                            HStack(spacing: 5) {
                                if isCurrent {
                                    Image(systemName: "waveform")
                                        .symbolEffect(.variableColor.iterative, isActive: audio?.isPlaying == true)
                                        .foregroundStyle(.tint)
                                }
                                if downloads?.isDownloaded(song.id) == true {
                                    Image(systemName: "arrow.down.circle.fill")
                                        .foregroundStyle(.tint)
                                        .accessibilityLabel(
                                            String(localized: "Downloaded", bundle: .module, comment: "Marker."))
                                }
                                if favourites?.isFavourite(song) == true {
                                    Image(systemName: "heart.fill")
                                        .foregroundStyle(.tint)
                                        .accessibilityLabel(
                                            String(localized: "Favourite", bundle: .module, comment: "Marker."))
                                }
                                if showsArtist {
                                    Text(artistLine)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                            .font(Self.artistFont)
                        }
                        #if targetEnvironment(macCatalyst)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        #endif
                        #if targetEnvironment(macCatalyst)
                            if showsCover {
                                Text(song.album ?? "")
                                    .font(Self.artistFont)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            Text(song.runTimeTicks.map { AudioTime.clock(Ticks.duration($0)) } ?? "")
                                .font(Self.artistFont.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .frame(width: 60, alignment: .trailing)
                        #endif
                        Spacer(minLength: 0)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                Menu {
                    menu
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.body.weight(.bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                }
                .tint(.secondary)
                #if targetEnvironment(macCatalyst)
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                    .opacity(isPointerInside ? 1 : 0.4)
                #endif
                .accessibilityLabel(String(localized: "More", bundle: .module, comment: "Menu button."))
            }
            .padding(.vertical, 4)
            #if targetEnvironment(macCatalyst)
                .modifier(MacSongRowStyle(isPointerInside: $isPointerInside))
                .macListRow(margin: Spacing.panel - Spacing.xSmall)
            #endif
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            // Swipe right to play it next, left to add it to the end of the queue.
            .swipeActions(edge: .leading, allowsFullSwipe: true) {
                Button {
                    audio?.playNext([song])
                    queued += 1
                } label: {
                    Label(
                        String(localized: "Play Next", bundle: .module, comment: "Swipe action."),
                        systemImage: "text.line.first.and.arrowtriangle.forward")
                }
                .tint(.accentColor)
            }
            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                // In a playlist, a full swipe left takes the song out of it.
                if let removeFromPlaylist {
                    Button(role: .destructive, action: removeFromPlaylist) {
                        Label(
                            String(localized: "Remove", bundle: .module, comment: "Swipe action: out of the playlist."),
                            systemImage: "minus.circle")
                    }
                }
                Button {
                    audio?.addToQueue([song])
                    queued += 1
                } label: {
                    Label(
                        String(localized: "Add to Queue", bundle: .module, comment: "Swipe action."),
                        systemImage: "text.line.last.and.arrowtriangle.forward")
                }
                .tint(.indigo)
            }
            .sensoryFeedback(.success, trigger: queued)
            .contextMenu { menu }
            .sheet(isPresented: $addingToPlaylist) {
                AddToPlaylistSheet(songIDs: song.id.map { [$0] } ?? [])
            }
        }

        @ViewBuilder private var menu: some View {
            DownloadMenuItems(items: [song])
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
            if let removeFromPlaylist {
                Button(role: .destructive, action: removeFromPlaylist) {
                    Label(
                        String(localized: "Remove from This Playlist", bundle: .module, comment: "Menu item."),
                        systemImage: "text.badge.minus")
                }
            }
            Button {
                startMix()
            } label: {
                Label(
                    String(localized: "Start Mix", bundle: .module, comment: "Menu item that plays similar songs."),
                    systemImage: "dot.radiowaves.left.and.right")
            }
            Divider()
            // Not on the album's own page, where the numbers stand in for covers.
            if number == nil, let album = AudioRoute.album(of: song) {
                Button {
                    AudioNavigator.shared.open(album)
                } label: {
                    Label(
                        String(localized: "Go to Album", bundle: .module, comment: "Menu item that opens a song's album."),
                        systemImage: "square.stack")
                }
            }
            if let artist = AudioRoute.artist(of: song) {
                Button {
                    AudioNavigator.shared.open(artist)
                } label: {
                    Label(
                        String(
                            localized: "Go to Artist", bundle: .module, comment: "Menu item that opens a song's artist."),
                        systemImage: "music.mic")
                }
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
            guard let library, let audio else { return }
            Task {
                if let mix = try? await library.smartMix(from: song, in: viewID), !mix.isEmpty {
                    audio.play(songs: mix, source: MusicSource.mix(of: song))
                }
            }
        }
    }

    // MARK: - Album and artist

    /// An album: its cover, Play and Shuffle, and its songs.
    struct AlbumView: View {
        let album: BaseItemDto
        @Environment(\.musicViewID) private var viewID
        @Environment(\.audioLibrary) private var library
        @Environment(AudioEngine.self) private var audio: AudioEngine?
        @State private var tracks: Loadable<[BaseItemDto]> = .loading
        /// The album with its year and favourite mark, for one opened from a song, which carries only its name.
        @State private var details: BaseItemDto?
        @State private var isScrolled = false
        @State private var addingToPlaylist = false
        @Environment(AudioDownloads.self) private var downloads: AudioDownloads?

        var body: some View {
            // A list, not a scroll view, so songs can be swiped to the queue.
            List {
                #if targetEnvironment(macCatalyst)
                    MacMusicHeader(
                        kind: String(localized: "Album", bundle: .module, comment: "Kind of item on a card."),
                        title: album.name ?? ""
                    ) {
                        AudioCover(item: album, cornerRadius: 10)
                    } details: {
                        HStack(spacing: Spacing.small) {
                            if let artist = album.albumArtist {
                                if let route = AudioRoute.artist(of: album) {
                                    AudioLink(route) { Text(artist).foregroundStyle(.tint) }.buttonStyle(.plain)
                                } else {
                                    Text(artist)
                                }
                            }
                            Text(year).foregroundStyle(.secondary)
                        }
                    } buttons: {
                        PlayShuffleButtons(songs: loadedTracks, source: album.name)
                    }
                #else
                VStack(spacing: 16) {
                    AudioCover(item: album, cornerRadius: 14)
                        .frame(maxWidth: 280)
                        .shadow(color: .black.opacity(0.25), radius: 20, y: 10)
                        .padding(.top, 8)
                    header
                    PlayShuffleButtons(songs: loadedTracks, source: album.name)
                }
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
                #endif
                trackList
            }
            .listStyle(.plain)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !isScrolled {
                    ToolbarItem(placement: .primaryAction) {
                        DownloadToolbarButton(items: loadedTracks, collection: album)
                    }
                    ToolbarItem(placement: .primaryAction) { FavouriteButton(item: details ?? album) }
                }
                ToolbarItem(placement: .primaryAction) { albumMenu }
            }
            .pageBar(
                album.name ?? "", after: 310, isScrolled: $isScrolled,
                play: loadedTracks.isEmpty ? nil : { playAll() }
            )
            .sheet(isPresented: $addingToPlaylist) {
                AddToPlaylistSheet(songIDs: loadedTracks.compactMap(\.id))
            }
            .task { await load() }
            .onConnectionChange { await load() }
        }

        private var header: some View {
            VStack(alignment: .leading, spacing: 4) {
                Text(album.name ?? "")
                    .font(.title2.bold())
                if let artist = album.albumArtist {
                    if let artistID = album.albumArtists?.first?.id {
                        AudioLink(AudioRoute.artist(BaseItemDto(id: artistID, name: artist, type: .musicArtist))) {
                            Text(artist).font(.title3)
                        }
                    } else {
                        Text(artist).font(.title3).foregroundStyle(.tint)
                    }
                }
                Text(year)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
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

        private func playAll() {
            audio?.play(songs: loadedTracks, source: album.name)
        }

        private var loadedTracks: [BaseItemDto] {
            if case .loaded(let songs) = tracks { return songs }
            return []
        }

        /// The year it came out, or empty when the server doesn't say. How long it runs is beside Play.
        private var year: String {
            (details ?? album).productionYear.map { String($0) } ?? ""
        }

        @ViewBuilder private var trackList: some View {
            switch tracks {
            case .loading:
                SkeletonListRows(count: 10)
                    .padding(.top, 12)
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            case .failed(let message):
                AudioUnavailable(
                    title: String(localized: "Couldn't Load Songs", bundle: .module, comment: "Album failure title."),
                    symbol: "exclamationmark.triangle", message: message
                ) { Task { await load() } }
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            case .loaded(let songs):
                let discs = Set(songs.compactMap(\.parentIndexNumber)).count > 1
                ForEach(Array(songs.enumerated()), id: \.element.id) { offset, song in
                    if discs, song.parentIndexNumber != (offset > 0 ? songs[offset - 1].parentIndexNumber : nil) {
                        Text(
                            String(
                                localized: "Disc \(song.parentIndexNumber ?? 1)", bundle: .module,
                                comment: "Heading over an album's disc.")
                        )
                        .font(.headline)
                        .padding(.top, 12)
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                    }
                    SongRow(song: song, number: song.indexNumber ?? offset + 1) {
                        audio?.play(songs: songs, startingAt: offset, source: album.name)
                    }
                }
            }
        }

        private func load() async {
            guard let library, let id = album.id else { return }
            if musicIsOffline, let downloads { return tracks = .loaded(downloads.offlineSongs(ofAlbum: id)) }
            if album.userData == nil, details == nil {
                Task { details = try? await library.audioItem(id: id) }
            }
            do {
                tracks = .loaded(try await library.tracks(ofAlbum: id))
            } catch is CancellationError {
            } catch {
                tracks = .failed(UserMessage(error).message)
            }
        }

        private func playMix() async {
            guard let library, let audio else { return }
            if musicIsOffline, let downloads {
                let songs = downloads.songs.shuffled()
                if !songs.isEmpty { audio.play(songs: songs, source: MusicSource.mix(of: album)) }
                return
            }
            if let songs = try? await library.smartMix(from: album, in: viewID), !songs.isEmpty {
                audio.play(songs: songs, source: MusicSource.mix(of: album))
            }
        }
    }

    /// An artist: photo, biography, a mix and shuffle, and their albums.
    struct ArtistView: View {
        let artist: BaseItemDto
        @Environment(\.musicViewID) private var viewID
        @Environment(\.audioLibrary) private var library
        @Environment(AudioEngine.self) private var audio: AudioEngine?
        @State private var details: BaseItemDto?
        @State private var isScrolled = false
        @State private var albums: Loadable<[BaseItemDto]> = .loading
        @Environment(AudioDownloads.self) private var downloads: AudioDownloads?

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
                .padding(.horizontal, Spacing.panel)
                .padding(.bottom, 24)
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .primaryAction) { FavouriteButton(item: details ?? artist) }
            }
            .pageBar(
                artist.name ?? "", after: 230, isScrolled: $isScrolled, play: { Task { await shuffle() } }
            )
            .task { await load() }
            .onConnectionChange { await load() }
        }

        private var header: some View {
            #if targetEnvironment(macCatalyst)
                MacMusicHeader(
                    kind: String(localized: "Artist", bundle: .module, comment: "Kind of item on a card."),
                    title: artist.name ?? ""
                ) {
                    AudioCover(item: details ?? artist, cornerRadius: 104, symbol: "music.mic")
                } details: {
                    if case .loaded(let albums) = albums, !albums.isEmpty {
                        Text(
                            String(
                                localized: "\(albums.count) albums", bundle: .module, comment: "Number of albums in a list.")
                        )
                        .foregroundStyle(.secondary)
                    }
                } buttons: {
                    HStack(spacing: 20) {
                        Button {
                            Task { await shuffle() }
                        } label: {
                            Image(systemName: "play.fill")
                                .font(.title2.weight(.bold))
                                .foregroundStyle(.white)
                                .frame(width: 56, height: 56)
                                .background(.tint, in: .circle)
                                .contentShape(.circle)
                        }
                        .pointerLift()
                        .accessibilityLabel(
                            String(localized: "Play", bundle: .module, comment: "Button that starts playback."))
                        Button {
                            Task { await playMix() }
                        } label: {
                            Label(
                                String(localized: "Mix", bundle: .module, comment: "Button that plays a mix."),
                                systemImage: "dot.radiowaves.left.and.right"
                            )
                            .macChip()
                        }
                    }
                    .buttonStyle(.plain)
                }
            #else
            VStack(alignment: .leading, spacing: 12) {
                AudioCover(item: details ?? artist, cornerRadius: 90, symbol: "music.mic")
                    .frame(width: 180)
                    .shadow(color: .black.opacity(0.25), radius: 20, y: 10)
                    .frame(maxWidth: .infinity)
                Text(artist.name ?? "")
                    .font(.largeTitle.bold())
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
            #endif
        }

        @ViewBuilder private var discography: some View {
            switch albums {
            case .loading:
                SkeletonListRows(count: 6, thumbnail: 56)
                    .padding(.top, 12)
            case .failed(let message):
                AudioUnavailable(
                    title: String(localized: "Couldn't Load Albums", bundle: .module, comment: "Artist failure title."),
                    symbol: "exclamationmark.triangle", message: message
                ) { Task { await load() } }
            case .loaded(let albums) where albums.isEmpty:
                Text(
                    String(
                        localized: "No albums of theirs are in your library yet.", bundle: .module,
                        comment: "An artist's page with no albums.")
                )
                .foregroundStyle(.secondary)
            case .loaded(let albums):
                Text(String(localized: "Discography", bundle: .module, comment: "Heading over albums."))
                    .font(.title3.bold())
                AlbumGrid(albums: albums)
            }
        }

        private func load() async {
            guard let library, let id = artist.id else { return }
            if musicIsOffline, let downloads { return albums = .loaded(downloads.offlineAlbums(ofArtist: id)) }
            async let about = try? library.audioItem(id: id)
            do {
                albums = .loaded(try await library.albums(byArtist: id))
            } catch is CancellationError {
            } catch {
                albums = .failed(UserMessage(error).message)
            }
            if let about = await about { details = about }
        }

        private func playMix() async {
            guard let library, let audio else { return }
            if musicIsOffline, let downloads {
                let songs = downloads.offlineSongs(ofArtist: artist.id).shuffled()
                if !songs.isEmpty { audio.play(songs: songs, source: MusicSource.mix(of: artist)) }
                return
            }
            if let songs = try? await library.smartMix(from: details ?? artist, in: viewID), !songs.isEmpty {
                audio.play(songs: songs, source: MusicSource.mix(of: artist))
            }
        }

        private func shuffle() async {
            guard let library, let audio, let id = artist.id else { return }
            if musicIsOffline, let downloads {
                let songs = downloads.offlineSongs(ofArtist: id).shuffled()
                if !songs.isEmpty { audio.play(songs: songs, source: artist.name) }
                return
            }
            if let songs = try? await library.shuffledSongs(in: nil, artistID: id), !songs.isEmpty {
                audio.play(songs: songs, source: artist.name)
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

/// Shows a long list as soon as its first page arrives, then the whole of it. When the whole list is already on the
/// device it shows at once, without the first page being asked for at all.
///
/// - Parameters:
///   - hasList: Whether a list is showing already, which stays until the whole new one is here rather than shrink to
///     its first page.
///   - patience: How long the whole list has before the first page is asked for.
@MainActor
func loadInPages(
    first: @escaping @Sendable () async throws -> [BaseItemDto],
    all: @escaping @Sendable () async throws -> [BaseItemDto],
    hasList: Bool = false,
    patience: Duration = .milliseconds(250),
    show: ([BaseItemDto]) -> Void
) async throws {
    let whole = Task { try await all() }
    try await withTaskCancellationHandler {
        if hasList { return show(try await whole.value) }
        // A moment for the whole list to come from the cache. A task group would wait for the whole list whatever
        // the clock said, since it doesn't return until all its tasks have.
        let (answers, answer) = AsyncStream.makeStream(of: [BaseItemDto]?.self)
        let list = Task { answer.yield(try? await whole.value) }
        let clock = Task {
            try? await Task.sleep(for: patience)
            answer.yield(nil)
        }
        defer {
            list.cancel()
            clock.cancel()
        }
        var early: [BaseItemDto]?
        for await first in answers {
            early = first
            break
        }
        if let early { return show(early) }
        try Task.checkCancellation()
        if let page = try? await first() { show(page) }
        show(try await whole.value)
    } onCancel: {
        whole.cancel()
    }
}

