import JellyfinAPI
import SerafinCore
import SerafinDesign
import SerafinPlayback
import SwiftUI

// The audio screens use iOS-only navigation and controls; the package's macOS build, for tests, leaves them out.
#if os(iOS)

/// The Music tab: albums, artists and songs from the server's music libraries.
struct MusicTab: View {
    @State private var path: [AudioRoute] = []

    var body: some View {
        NavigationStack(path: $path) {
            MusicHome()
                .navigationDestination(for: AudioRoute.self) { route in
                    AudioDestination(route: route)
                }
        }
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
        }
    }
}

/// The Music tab's first screen.
private struct MusicHome: View {
    enum Section: Hashable { case albums, artists, songs }
    enum AlbumSort: Hashable { case name, artist, added, year }

    @Environment(\.audioLibrary) private var library
    @Environment(AudioEngine.self) private var audio: AudioEngine?
    @State private var views: Loadable<[BaseItemDto]> = .loading
    @State private var viewID: String?
    @State private var section = Section.albums
    @State private var sort = AlbumSort.name
    @State private var albums: [BaseItemDto] = []
    @State private var artists: [BaseItemDto] = []
    @State private var songs: [BaseItemDto] = []
    @State private var isLoading = false
    @State private var failure: String?
    @State private var filter = ""

    var body: some View {
        content
            .navigationTitle(String(localized: "Music", bundle: .module, comment: "Title of the music tab."))
            .searchable(
                text: $filter,
                prompt: String(localized: "Filter", bundle: .module, comment: "Prompt of a list's filter field."))
            .toolbar { toolbar }
            .profileToolbar()
            .task { await loadViews() }
            .task(id: LoadKey(viewID: viewID, section: section, sort: sort)) { await loadSection() }
            .refreshable {
                await library?.refreshAudio()
                await loadSection()
            }
    }

    private struct LoadKey: Equatable {
        let viewID: String?
        let section: Section
        let sort: AlbumSort
    }

    @ViewBuilder private var content: some View {
        switch views {
        case .loading:
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let message):
            AudioUnavailable(
                title: String(localized: "Couldn't Load Music", bundle: .module, comment: "Music tab failure title."),
                symbol: "exclamationmark.triangle", message: message
            ) { Task { await loadViews() } }
        case .loaded(let views) where views.isEmpty:
            AudioUnavailable(
                title: String(localized: "No Music Library", bundle: .module, comment: "Music tab empty title."),
                symbol: "music.note.house",
                message: String(
                    localized: "Add a music library to your Jellyfin server and it shows here.", bundle: .module,
                    comment: "Music tab empty message."))
        case .loaded:
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Picker(selection: $section) {
                        Text(String(localized: "Albums", bundle: .module, comment: "Music section.")).tag(Section.albums)
                        Text(String(localized: "Artists", bundle: .module, comment: "Music section.")).tag(
                            Section.artists)
                        Text(String(localized: "Songs", bundle: .module, comment: "Music section.")).tag(Section.songs)
                    } label: {
                        EmptyView()
                    }
                    .pickerStyle(.segmented)
                    if let failure {
                        AudioUnavailable(
                            title: String(
                                localized: "Couldn't Load Music", bundle: .module, comment: "Music tab failure title."),
                            symbol: "exclamationmark.triangle", message: failure
                        ) { Task { await loadSection() } }
                    } else if isLoading && currentIsEmpty {
                        ProgressView().frame(maxWidth: .infinity).padding(.top, 60)
                    } else {
                        switch section {
                        case .albums: AlbumGrid(albums: filtered(albums))
                        case .artists: artistList
                        case .songs: songList
                        }
                    }
                }
                .padding(.horizontal)
                .padding(.bottom, 24)
            }
        }
    }

    private var currentIsEmpty: Bool {
        switch section {
        case .albums: albums.isEmpty
        case .artists: artists.isEmpty
        case .songs: songs.isEmpty
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Menu {
                Button {
                    Task { await shuffleAll() }
                } label: {
                    Label(
                        String(localized: "Shuffle All", bundle: .module, comment: "Button that shuffles a library."),
                        systemImage: "shuffle")
                }
                if section == .albums {
                    Picker(selection: $sort) {
                        Text(String(localized: "Name", bundle: .module, comment: "Sort order.")).tag(AlbumSort.name)
                        Text(String(localized: "Artist", bundle: .module, comment: "Sort order.")).tag(AlbumSort.artist)
                        Text(String(localized: "Recently Added", bundle: .module, comment: "Sort order.")).tag(
                            AlbumSort.added)
                        Text(String(localized: "Year", bundle: .module, comment: "Sort order.")).tag(AlbumSort.year)
                    } label: {
                        Label(
                            String(localized: "Sort By", bundle: .module, comment: "Menu of sort orders."),
                            systemImage: "arrow.up.arrow.down")
                    }
                }
                if case .loaded(let views) = views, views.count > 1 {
                    Picker(selection: $viewID) {
                        ForEach(views, id: \.id) { view in
                            Text(view.name ?? "").tag(view.id)
                        }
                    } label: {
                        Label(
                            String(localized: "Library", bundle: .module, comment: "Menu of libraries."),
                            systemImage: "books.vertical")
                    }
                }
            } label: {
                Image(systemName: "ellipsis")
                    .accessibilityLabel(String(localized: "More", bundle: .module, comment: "Menu button."))
            }
        }
    }

    private var artistList: some View {
        LazyVStack(spacing: 0) {
            ForEach(filtered(artists), id: \.id) { artist in
                NavigationLink(value: AudioRoute.artist(artist)) {
                    HStack(spacing: 12) {
                        AudioCover(item: artist, cornerRadius: 28, symbol: "music.mic")
                            .frame(width: 56)
                        Text(artist.name ?? "")
                            .font(.body)
                            .foregroundStyle(.primary)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.vertical, 6)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                Divider().padding(.leading, 68)
            }
        }
    }

    private var songList: some View {
        let shown = filtered(songs)
        return LazyVStack(spacing: 0) {
            ForEach(Array(shown.enumerated()), id: \.element.id) { offset, song in
                SongRow(song: song, showsCover: true) {
                    audio?.play(songs: shown, startingAt: offset)
                }
                Divider().padding(.leading, 60)
            }
        }
    }

    private func filtered(_ items: [BaseItemDto]) -> [BaseItemDto] {
        let term = filter.trimmingCharacters(in: .whitespaces)
        guard !term.isEmpty else { return items }
        return items.filter {
            ($0.name ?? "").localizedCaseInsensitiveContains(term)
                || ($0.albumArtist ?? "").localizedCaseInsensitiveContains(term)
                || ($0.album ?? "").localizedCaseInsensitiveContains(term)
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

    private func loadSection() async {
        guard let library, let viewID else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            switch section {
            case .albums:
                let (fields, ascending): ([ItemSortBy], Bool) =
                    switch sort {
                    case .name: ([.sortName], true)
                    case .artist: ([.albumArtist, .sortName], true)
                    case .added: ([.dateCreated], false)
                    case .year: ([.productionYear, .sortName], false)
                    }
                albums = try await library.albums(in: viewID, sortBy: fields, ascending: ascending)
            case .artists:
                artists = try await library.artists(in: viewID)
            case .songs:
                songs = try await library.songs(in: viewID)
            }
            failure = nil
        } catch is CancellationError {
        } catch {
            failure = UserMessage(error).message
        }
    }

    private func shuffleAll() async {
        guard let library, let audio else { return }
        if let songs = try? await library.shuffledSongs(in: viewID), !songs.isEmpty {
            audio.play(songs: songs)
        }
    }
}

/// Albums in a grid of covers, each opening its album.
struct AlbumGrid: View {
    let albums: [BaseItemDto]

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 16, alignment: .top)], spacing: 20) {
            ForEach(albums, id: \.id) { album in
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
    }
}

/// One song in a list, with its number or cover, its name, its artist and how long it runs.
struct SongRow: View {
    let song: BaseItemDto
    var showsCover = false
    var showsArtist = true
    let play: () -> Void
    @Environment(AudioEngine.self) private var audio: AudioEngine?

    private var isCurrent: Bool { audio?.current?.id == song.id }

    var body: some View {
        Button(action: play) {
            HStack(spacing: 12) {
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
                if let ticks = song.runTimeTicks {
                    Text(AudioTime.clock(Ticks.duration(ticks)))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 8)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .contextMenu {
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
    }
}

/// An album: its cover, Play and Shuffle, and its songs.
struct AlbumView: View {
    let album: BaseItemDto
    @Environment(\.audioLibrary) private var library
    @Environment(AudioEngine.self) private var audio: AudioEngine?
    @State private var tracks: Loadable<[BaseItemDto]> = .loading

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                AudioCover(item: album, cornerRadius: 14)
                    .frame(maxWidth: 280)
                    .shadow(color: .black.opacity(0.25), radius: 20, y: 10)
                    .padding(.top, 8)
                VStack(spacing: 4) {
                    Text(album.name ?? "")
                        .font(.title2.bold())
                        .multilineTextAlignment(.center)
                    if let artist = album.albumArtist {
                        Text(artist)
                            .font(.title3)
                            .foregroundStyle(.tint)
                    }
                    Text(details)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: 12) {
                    Button {
                        if case .loaded(let songs) = tracks { audio?.play(songs: songs) }
                    } label: {
                        Label(String(localized: "Play", bundle: .module, comment: "Button that starts playback."),
                            systemImage: "play.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glassProminent)
                    Button {
                        if case .loaded(let songs) = tracks { audio?.play(songs: songs.shuffled()) }
                    } label: {
                        Label(String(localized: "Shuffle", bundle: .module, comment: "Button that shuffles."),
                            systemImage: "shuffle")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glass)
                }
                .controlSize(.large)
                trackList
            }
            .padding(.horizontal)
            .padding(.bottom, 24)
            .readableWidth()
        }
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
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
                        Text(String(localized: "Disc \(song.parentIndexNumber ?? 1)", bundle: .module,
                            comment: "Heading over an album's disc."))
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
}

/// An artist's albums, with Shuffle for all their songs.
struct ArtistView: View {
    let artist: BaseItemDto
    @Environment(\.audioLibrary) private var library
    @Environment(AudioEngine.self) private var audio: AudioEngine?
    @State private var albums: Loadable<[BaseItemDto]> = .loading

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 16) {
                    AudioCover(item: artist, cornerRadius: 50, symbol: "music.mic")
                        .frame(width: 100)
                    VStack(alignment: .leading, spacing: 8) {
                        Text(artist.name ?? "")
                            .font(.title2.bold())
                        Button {
                            Task { await shuffle() }
                        } label: {
                            Label(String(localized: "Shuffle", bundle: .module, comment: "Button that shuffles."),
                                systemImage: "shuffle")
                        }
                        .buttonStyle(.glassProminent)
                    }
                }
                switch albums {
                case .loading:
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 40)
                case .failed(let message):
                    AudioUnavailable(
                        title: String(
                            localized: "Couldn't Load Albums", bundle: .module, comment: "Artist failure title."),
                        symbol: "exclamationmark.triangle", message: message
                    ) { Task { await load() } }
                case .loaded(let albums):
                    Text(String(localized: "Albums", bundle: .module, comment: "Music section."))
                        .font(.title3.bold())
                    AlbumGrid(albums: albums)
                }
            }
            .padding(.horizontal)
            .padding(.bottom, 24)
        }
        .navigationTitle(artist.name ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func load() async {
        guard let library, let id = artist.id else { return }
        do {
            albums = .loaded(try await library.albums(byArtist: id))
        } catch is CancellationError {
        } catch {
            albums = .failed(UserMessage(error).message)
        }
    }

    private func shuffle() async {
        guard let library, let audio, let id = artist.id else { return }
        if let songs = try? await library.shuffledSongs(in: nil, artistID: id), !songs.isEmpty {
            audio.play(songs: songs)
        }
    }
}
#endif
