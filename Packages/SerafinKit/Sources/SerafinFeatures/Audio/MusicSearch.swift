import JellyfinAPI
import SerafinCore
import SerafinPlayback
import SwiftUI

// Music search laid out like Spotify's: a rounded field with Cancel, recent searches and genres before anything is
// typed, then suggestions to finish the words and one list of everything found, the library's and what can be
// requested together.
#if os(iOS)

    // MARK: - What's found

    /// One thing a music search finds: something in the library, or a song or release that can be requested.
    enum MusicHit: Identifiable, Hashable {
        case library(BaseItemDto)
        case song(MusicTrack)
        case release(MusicRelease)
        case artist(MusicArtist)

        var id: String {
            switch self {
            case .library(let item): "l" + (item.id ?? "")
            case .song(let song): "s" + song.id
            case .release(let release): "r" + release.id
            case .artist(let artist): "a" + artist.id
            }
        }

        var title: String {
            switch self {
            case .library(let item): item.name ?? ""
            case .song(let song): song.title
            case .release(let release): release.title
            case .artist(let artist): artist.name
            }
        }

        /// "Song • Artist", "Album • Artist", "Artist" or "Playlist".
        var subtitle: String {
            switch self {
            case .library(let item):
                switch item.type {
                case .musicArtist: return Self.word(.artist)
                case .playlist: return Self.word(.playlist)
                case .musicAlbum:
                    return [Self.word(.album), item.albumArtist].compactMap { $0 }.joined(separator: " • ")
                default:
                    let artist = (item.artists ?? []).joined(separator: ", ")
                    return [Self.word(.song), artist.isEmpty ? item.albumArtist : artist].compactMap { $0 }
                        .joined(separator: " • ")
                }
            case .song(let song): return "\(Self.word(.song)) • \(song.artist)"
            case .release(let release):
                let kind = release.type == "Single" ? Self.word(.single) : release.type == "EP" ? "EP" : Self.word(.album)
                return "\(kind) • \(release.artist)"
            case .artist: return Self.word(.artist)
            }
        }

        var isArtist: Bool {
            if case .library(let item) = self { return item.type == .musicArtist }
            if case .artist = self { return true }
            return false
        }

        var isSong: Bool {
            switch self {
            case .library(let item): item.type == .audio
            case .song: true
            case .release, .artist: false
            }
        }

        /// The names a match is judged by: the title, and the artist.
        var artist: String {
            switch self {
            case .library(let item): item.albumArtist ?? item.artists?.first ?? ""
            case .song(let song): song.artist
            case .release(let release): release.artist
            case .artist(let artist): artist.name
            }
        }

        enum Word { case song, album, single, artist, playlist }

        static func word(_ word: Word) -> String {
            switch word {
            case .song: String(localized: "Song", bundle: .module, comment: "Kind of music search result.")
            case .album: String(localized: "Album", bundle: .module, comment: "Kind of music search result.")
            case .single: String(localized: "Single", bundle: .module, comment: "Kind of music search result.")
            case .artist: String(localized: "Artist", bundle: .module, comment: "Kind of music search result.")
            case .playlist: String(localized: "Playlist", bundle: .module, comment: "Kind of music search result.")
            }
        }

        /// How well the hit matches `term`: the whole name, then the start of it, then the start of a word, then
        /// anywhere; the library's before what can be requested, and artists before the rest when equal.
        func score(_ term: String) -> Double {
            let name = PlaylistMatcher.normalised(title)
            let artistName = PlaylistMatcher.normalised(artist)
            let term = PlaylistMatcher.normalised(term)
            var score = 0.0
            if name == term {
                score = 10
            } else if name.hasPrefix(term) {
                score = 7
            } else if name.split(separator: " ").contains(where: { $0.hasPrefix(term) }) {
                score = 5
            } else if name.contains(term) {
                score = 3
            } else if artistName.contains(term) || term.contains(artistName) && !artistName.isEmpty {
                score = 2
            }
            // What's already here comes first, an artist above all, as Spotify puts the artist on top.
            guard score > 0 else { return 0 }
            if case .library = self { score += 4 }
            if isArtist { score += 1.5 }
            return score
        }
    }

    // MARK: - Recent searches

    /// What was opened or played from music search lately, newest first, for each account.
    @Observable @MainActor final class MusicRecents {
        private(set) var hits: [MusicHit] = []
        private var key = ""

        struct Stored: Codable {
            var item: BaseItemDto?
            var song: MusicTrack?
            var release: MusicRelease?
            var artist: MusicArtist?

            var hit: MusicHit? {
                if let item { return .library(item) }
                if let song { return .song(song) }
                if let artist { return .artist(artist) }
                return release.map(MusicHit.release)
            }

            init(_ hit: MusicHit) {
                switch hit {
                case .library(let item): self.item = item
                case .song(let song): self.song = song
                case .release(let release): self.release = release
                case .artist(let artist): self.artist = artist
                }
            }
        }

        func load(userID: String) {
            let key = "uk.aragan.fakeflix.music.recents.\(userID)"
            guard key != self.key else { return }
            self.key = key
            let stored = UserDefaults.standard.data(forKey: key)
                .flatMap { try? JSONDecoder().decode([Stored].self, from: $0) } ?? []
            hits = stored.compactMap(\.hit)
        }

        func add(_ hit: MusicHit) {
            hits.removeAll { $0.id == hit.id }
            hits.insert(hit, at: 0)
            hits = Array(hits.prefix(20))
            save()
        }

        func remove(_ hit: MusicHit) {
            hits.removeAll { $0.id == hit.id }
            save()
        }

        func clear() {
            hits = []
            save()
        }

        private func save() {
            guard !key.isEmpty, let data = try? JSONEncoder().encode(hits.map(Stored.init)) else { return }
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    // MARK: - The screen

    /// Music search: a rounded field with Cancel; recent searches and genres before anything is typed; then
    /// suggestions that finish the words, and one list of what's found.
    struct MusicSearchView: View {
        @Environment(MusicHomeModel.self) private var model
        @Environment(\.audioLibrary) private var library
        @Environment(AudioEngine.self) private var audio: AudioEngine?
        @Environment(AudioDownloads.self) private var downloads: AudioDownloads?
        @Environment(\.dismiss) private var dismiss
        @State private var recents = MusicRecents()
        @State private var query = ""
        @State private var hits: [MusicHit] = []
        @State private var isSearching = false
        @State private var requested: Set<String> = []
        @State private var chosen: MusicRequestItem?
        @FocusState private var fieldFocused: Bool

        private var term: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

        var body: some View {
            VStack(spacing: 0) {
                header
                List {
                    if term.isEmpty {
                        start
                    } else {
                        suggestions
                        results
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .scrollDismissesKeyboard(.immediately)
            }
            .themeBackground()
            .toolbar(.hidden, for: .navigationBar)
            .onAppear {
                if let id = library?.userID { recents.load(userID: id) }
                fieldFocused = true
            }
            .task(id: term) { await search() }
            .sheet(item: $chosen) { item in
                MusicRequestSheet(item: item, isRequested: requested.contains(item.id)) {
                    requested.insert(item.id)
                }
            }
        }

        // MARK: Field

        private var header: some View {
            HStack(spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField(
                        String(localized: "What do you want to listen to?", bundle: .module, comment: "Prompt of music search."),
                        text: $query
                    )
                    .focused($fieldFocused)
                    .submitLabel(.search)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    if !query.isEmpty {
                        Button {
                            query = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(String(localized: "Clear", bundle: .module, comment: "Clears the search."))
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .background(Color.primary.opacity(0.1), in: .capsule)
                Button(String(localized: "Cancel", bundle: .module, comment: "Button that closes the search.")) {
                    dismiss()
                }
                .buttonStyle(.glass)
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
        }

        // MARK: Before typing

        @ViewBuilder private var start: some View {
            if !recents.hits.isEmpty {
                Section {
                    ForEach(recents.hits) { hit in
                        row(hit, recent: true)
                    }
                } header: {
                    HStack {
                        Text(String(localized: "Recent searches", bundle: .module, comment: "Heading over recent searches."))
                            .font(.title2.bold())
                            .foregroundStyle(.primary)
                        Spacer()
                        Button(String(localized: "Clear", bundle: .module, comment: "Clears recent searches.")) {
                            recents.clear()
                        }
                        .font(.subheadline)
                    }
                    .textCase(nil)
                }
            }
            if !model.genres.isEmpty {
                Section {
                    GenreGrid(genres: model.genres)
                        .navigationLinkIndicatorVisibility(.hidden)
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                } header: {
                    Text(String(localized: "Browse all", bundle: .module, comment: "Heading over genres."))
                        .font(.title2.bold())
                        .foregroundStyle(.primary)
                        .textCase(nil)
                }
            }
        }

        // MARK: While typing

        /// Up to four ways to finish what's typed, from the names found.
        @ViewBuilder private var suggestions: some View {
            let lowered = term.lowercased()
            let names = hits.flatMap { [$0.title, $0.isArtist ? "" : $0.artist] }
                .map { $0.lowercased() }
                .filter { $0.hasPrefix(lowered) && $0 != lowered }
            let unique = names.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
            ForEach(unique.prefix(4), id: \.self) { suggestion in
                HStack(spacing: 14) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    let typed = Text(String(suggestion.prefix(lowered.count))).foregroundStyle(.secondary)
                    let rest = Text(String(suggestion.dropFirst(lowered.count))).foregroundStyle(.primary)
                    Text("\(typed)\(rest)").lineLimit(1)
                    Spacer()
                    Button {
                        query = suggestion + " "
                    } label: {
                        Image(systemName: "arrow.up.left").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(String(localized: "Fill In", bundle: .module, comment: "Puts a suggestion in the field."))
                }
                .contentShape(.rect)
                .onTapGesture { query = suggestion }
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            }
        }

        @ViewBuilder private var results: some View {
            if hits.isEmpty {
                Group {
                    if isSearching {
                        ProgressView().frame(maxWidth: .infinity).padding(.top, 40)
                    } else {
                        ContentUnavailableView.search(text: term)
                    }
                }
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            } else {
                ForEach(hits) { hit in row(hit, recent: false) }
            }
        }

        // MARK: Rows

        /// A row: cover (round for an artist), title, "Kind • Artist", and what can be done with it.
        @ViewBuilder private func row(_ hit: MusicHit, recent: Bool) -> some View {
            let label = HitLabel(hit: hit)
            HStack(spacing: 8) {
                switch hit {
                case .library(let item) where item.type == .audio:
                    Button {
                        play(item)
                        recents.add(hit)
                    } label: {
                        label
                    }
                    .buttonStyle(.plain)
                case .library(let item):
                    AudioLink(route(item)) { label }
                        .buttonStyle(.plain)
                        .navigationLinkIndicatorVisibility(.hidden)
                        .simultaneousGesture(TapGesture().onEnded { recents.add(hit) })
                case .song(let song):
                    Button {
                        chosen = .song(song)
                        recents.add(hit)
                    } label: {
                        label
                    }
                    .buttonStyle(.plain)
                case .release(let release):
                    Button {
                        chosen = .release(release)
                        recents.add(hit)
                    } label: {
                        label
                    }
                    .buttonStyle(.plain)
                case .artist(let artist):
                    AudioLink(.remoteArtist(artist)) { label }
                        .buttonStyle(.plain)
                        .navigationLinkIndicatorVisibility(.hidden)
                        .simultaneousGesture(TapGesture().onEnded { recents.add(hit) })
                }
                HitActions(hit: hit, isRequested: isRequested(hit)) { item in chosen = item }
                if recent {
                    Button {
                        recents.remove(hit)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.body.weight(.medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 36, height: 44)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(String(localized: "Remove", bundle: .module, comment: "Removes a recent search."))
                }
            }
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
        }

        private func route(_ item: BaseItemDto) -> AudioRoute {
            switch item.type {
            case .musicArtist: .artist(item)
            case .playlist: .playlist(item)
            default: .album(item)
            }
        }

        private func isRequested(_ hit: MusicHit) -> Bool {
            switch hit {
            case .library: false
            case .song(let song): requested.contains("s" + song.id) || requested.contains(song.link)
            case .release(let release): requested.contains("r" + release.id) || requested.contains(release.id)
            case .artist: false
            }
        }

        /// Plays a song found, with the other songs found after it.
        private func play(_ song: BaseItemDto) {
            let songs = hits.compactMap { hit -> BaseItemDto? in
                if case .library(let item) = hit, item.type == .audio { return item }
                return nil
            }
            audio?.play(songs: songs, startingAt: songs.firstIndex { $0.id == song.id } ?? 0,
                source: MusicSource.search)
        }

        // MARK: Searching

        private func search() async {
            let term = term
            guard !term.isEmpty else {
                isSearching = false
                return hits = []
            }
            isSearching = true
            // Typing on cancels this search, and the next one is still going then.
            defer { if !Task.isCancelled { isSearching = false } }
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }

            if musicIsOffline || library == nil {
                hits = offlineHits(term)
                return
            }
            async let inLibrary = try? library?.searchMusic(term, scope: .all)
            async let songs = try? MusicCatalogue.searchSongs(term)
            async let releases = try? MusicCatalogue.search(term)
            async let artists = try? MusicCatalogue.searchArtists(term)
            async let askedSongs = library?.requestedSongLinks()
            async let askedReleases = library?.requestedReleaseIDs()
            let found = await inLibrary ?? []
            guard !Task.isCancelled else { return }
            // The library's results show at once; what can be requested joins them.
            hits = Self.ranked(found.map(MusicHit.library), term: term)

            let here = Set(found.map { PlaylistMatcher.normalised(($0.name ?? "") + " " + ($0.albumArtist ?? $0.artists?.first ?? "")) })
            let remoteSongs = (await songs ?? [])
                .filter { !here.contains(PlaylistMatcher.normalised($0.title + " " + $0.artist)) }
                .prefix(10)
                .map(MusicHit.song)
            let remoteReleases = (await releases ?? [])
                .filter { !here.contains(PlaylistMatcher.normalised($0.title + " " + $0.artist)) }
                .prefix(8)
                .map(MusicHit.release)
            // Artists not in the library, to open their page and request their music.
            let libraryArtists = Set(found.filter { $0.type == .musicArtist }.map { PlaylistMatcher.normalised($0.name ?? "") })
            let remoteArtists = (await artists ?? [])
                .filter { !libraryArtists.contains(PlaylistMatcher.normalised($0.name)) }
                .prefix(3)
                .map(MusicHit.artist)
            requested.formUnion(await askedSongs ?? [])
            requested.formUnion(await askedReleases ?? [])
            guard !Task.isCancelled else { return }
            hits = Self.ranked(found.map(MusicHit.library) + remoteArtists + remoteSongs + remoteReleases, term: term)
        }

        /// With no connection, what's downloaded that matches.
        private func offlineHits(_ term: String) -> [MusicHit] {
            guard let downloads else { return [] }
            let items = downloads.offlineArtists + downloads.offlineAlbums + downloads.offlinePlaylists + downloads.songs
            let matching = items.filter {
                ($0.name ?? "").localizedCaseInsensitiveContains(term)
                    || ($0.albumArtist ?? "").localizedCaseInsensitiveContains(term)
            }
            return Self.ranked(matching.map(MusicHit.library), term: term)
        }

        /// Best match first, keeping the order found among equals.
        private static func ranked(_ hits: [MusicHit], term: String) -> [MusicHit] {
            var seen = Set<String>()
            return hits.enumerated()
                .filter { seen.insert($0.element.id).inserted }
                .map { (offset: $0.offset, hit: $0.element, score: $0.element.score(term)) }
                .sorted { $0.score != $1.score ? $0.score > $1.score : $0.offset < $1.offset }
                .map(\.hit)
        }
    }

    /// A hit's cover, title and subtitle.
    private struct HitLabel: View {
        let hit: MusicHit
        @Environment(AudioEngine.self) private var audio: AudioEngine?

        var body: some View {
            HStack(spacing: 14) {
                cover
                    .frame(width: 56, height: 56)
                    .clipShape(hit.isArtist ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: 4, style: .continuous)))
                VStack(alignment: .leading, spacing: 3) {
                    Text(hit.title)
                        .font(.body)
                        .foregroundStyle(isCurrent ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                        .lineLimit(1)
                    Text(hit.subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .contentShape(.rect)
            .accessibilityElement(children: .combine)
        }

        private var isCurrent: Bool {
            if case .library(let item) = hit { return audio?.current?.id == item.id && item.id != nil }
            return false
        }

        @ViewBuilder private var cover: some View {
            switch hit {
            case .library(let item):
                AudioCover(
                    item: item, cornerRadius: 0,
                    symbol: item.type == .musicArtist ? "music.mic" : item.type == .playlist ? "music.note.list" : "music.note")
            case .song(let song): RemoteCover(url: song.coverURL)
            case .release(let release): RemoteCover(url: release.coverURL)
            case .artist(let artist): RemoteCover(url: artist.imageURL)
            }
        }
    }

    private struct RemoteCover: View {
        let url: URL?

        var body: some View {
            AsyncImage(url: url) { image in
                image.resizable().aspectRatio(contentMode: .fill)
            } placeholder: {
                Rectangle().fill(.quaternary).overlay { Image(systemName: "music.note").foregroundStyle(.secondary) }
            }
        }
    }

    /// What can be done with a hit, at the end of its row: for a song in the library, a menu and ⊕ to add it to the
    /// favourites (a green tick once it's there); for something not in the library, ⊕ to request it (a green tick once
    /// requested).
    private struct HitActions: View {
        let hit: MusicHit
        let isRequested: Bool
        let request: (MusicRequestItem) -> Void
        @Environment(AudioEngine.self) private var audio: AudioEngine?
        @Environment(MusicFavourites.self) private var favourites: MusicFavourites?
        @Environment(\.audioLibrary) private var library
        @State private var addingToPlaylist = false

        var body: some View {
            switch hit {
            case .library(let item) where item.type == .audio:
                Menu {
                    Button {
                        audio?.playNext([item])
                    } label: {
                        Label(
                            String(localized: "Play Next", bundle: .module, comment: "Swipe action."),
                            systemImage: "text.line.first.and.arrowtriangle.forward")
                    }
                    Button {
                        audio?.addToQueue([item])
                    } label: {
                        Label(
                            String(localized: "Add to Queue", bundle: .module, comment: "Swipe action."),
                            systemImage: "text.line.last.and.arrowtriangle.forward")
                    }
                    Button {
                        addingToPlaylist = true
                    } label: {
                        Label(
                            String(localized: "Add to Playlist…", bundle: .module, comment: "Menu item."),
                            systemImage: "text.badge.plus")
                    }
                    DownloadMenuItems(items: [item])
                    if let album = item.albumID {
                        AudioLink(.album(BaseItemDto(id: album, name: item.album, type: .musicAlbum))) {
                            Label(String(localized: "Go to Album", bundle: .module, comment: "Menu item."), systemImage: "square.stack")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.body.weight(.bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 36, height: 44)
                        .contentShape(.rect)
                }
                .tint(.secondary)
                .accessibilityLabel(String(localized: "More", bundle: .module, comment: "Menu button."))
                let liked = favourites?.isFavourite(item) == true
                Button {
                    favourites?.toggle(item, library: library)
                } label: {
                    mark(done: liked)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(
                    liked
                        ? String(localized: "Remove from Favourites", bundle: .module, comment: "Button.")
                        : String(localized: "Add to Favourites", bundle: .module, comment: "Button."))
                .sheet(isPresented: $addingToPlaylist) {
                    AddToPlaylistSheet(songIDs: item.id.map { [$0] } ?? [])
                }
            case .library:
                EmptyView()
            case .song(let song):
                Button {
                    request(.song(song))
                } label: {
                    mark(done: isRequested)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Request", bundle: .module, comment: "Button."))
            case .release(let release):
                Button {
                    request(.release(release))
                } label: {
                    mark(done: isRequested)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Request", bundle: .module, comment: "Button."))
            case .artist:
                EmptyView()
            }
        }

        private func mark(done: Bool) -> some View {
            Image(systemName: done ? "checkmark.circle.fill" : "plus.circle")
                .font(.title2)
                .foregroundStyle(done ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary))
                .frame(width: 40, height: 44)
                .contentShape(.rect)
        }
    }

    // MARK: - An artist not in the library

    /// An artist from the music Lidarr knows of: photo, their popular songs and their releases, each to request; and,
    /// when some of their music is already here, a way to it.
    struct RemoteArtistView: View {
        let artist: MusicArtist
        @Environment(\.audioLibrary) private var library
        @State private var songs: [MusicTrack] = []
        @State private var releases: [MusicRelease] = []
        @State private var inLibrary: BaseItemDto?
        @State private var requested: Set<String> = []
        @State private var chosen: MusicRequestItem?
        @State private var isLoading = true

        var body: some View {
            List {
                VStack(spacing: 10) {
                    RemoteCover(url: artist.imageURL)
                        .frame(width: 180, height: 180)
                        .clipShape(.circle)
                    Text(artist.name).font(.title.bold()).multilineTextAlignment(.center)
                    if let about = artist.disambiguation {
                        Text(about).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                    if let inLibrary {
                        AudioLink(.artist(inLibrary)) {
                            Label(
                                String(localized: "In Your Library", bundle: .module, comment: "Link to an artist's page in the library."),
                                systemImage: "music.note.house")
                        }
                        .buttonStyle(.borderedProminent)
                        .navigationLinkIndicatorVisibility(.hidden)
                    }
                }
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)

                if isLoading {
                    ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear).listRowSeparator(.hidden)
                }
                if !songs.isEmpty {
                    Section {
                        ForEach(songs.prefix(10)) { song in
                            HStack(spacing: 8) {
                                Button {
                                    chosen = .song(song)
                                } label: {
                                    HitLabel(hit: .song(song))
                                }
                                .buttonStyle(.plain)
                                HitActions(hit: .song(song), isRequested: requested.contains("s" + song.id) || requested.contains(song.link)) {
                                    chosen = $0
                                }
                            }
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                        }
                    } header: {
                        heading(String(localized: "Popular", bundle: .module, comment: "Heading over an artist's popular songs."))
                    }
                }
                releaseSection(
                    String(localized: "Albums", bundle: .module, comment: "Heading over an artist's albums."),
                    releases.filter { $0.type == "Album" })
                releaseSection(
                    String(localized: "Singles and EPs", bundle: .module, comment: "Heading over an artist's singles and EPs."),
                    releases.filter { $0.type != "Album" })
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .themeBackground()
            .navigationTitle(artist.name)
            .navigationBarTitleDisplayMode(.inline)
            .task { await load() }
            .sheet(item: $chosen) { item in
                MusicRequestSheet(item: item, isRequested: requested.contains(item.id)) { requested.insert(item.id) }
            }
        }

        @ViewBuilder private func releaseSection(_ title: String, _ releases: [MusicRelease]) -> some View {
            if !releases.isEmpty {
                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: 12) {
                            ForEach(releases) { release in
                                Button {
                                    chosen = .release(release)
                                } label: {
                                    ReleaseCard(release: release, isRequested: requested.contains("r" + release.id) || requested.contains(release.id))
                                        .frame(width: 140)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal)
                    }
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                } header: {
                    heading(title)
                }
            }
        }

        private func heading(_ text: String) -> some View {
            Text(text).font(.title2.bold()).foregroundStyle(.primary).textCase(nil)
        }

        private func load() async {
            defer { isLoading = false }
            async let found = try? MusicCatalogue.releases(of: artist)
            async let tracks = try? MusicCatalogue.searchSongs(artist.name)
            async let here = try? library?.searchMusic(artist.name, scope: .artists)
            async let askedSongs = library?.requestedSongLinks()
            async let askedReleases = library?.requestedReleaseIDs()
            let name = PlaylistMatcher.normalised(artist.name)
            inLibrary = (await here ?? []).first { PlaylistMatcher.normalised($0.name ?? "") == name }
            songs = (await tracks ?? []).filter { PlaylistMatcher.normalised($0.artist).contains(name) }
            releases = await found ?? []
            requested.formUnion(await askedSongs ?? [])
            requested.formUnion(await askedReleases ?? [])
        }
    }
#endif
