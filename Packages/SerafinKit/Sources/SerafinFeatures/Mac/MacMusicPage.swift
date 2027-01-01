#if targetEnvironment(macCatalyst)
    import JellyfinAPI
    import Observation
    import SerafinCore
    import SerafinDesign
    import SerafinPlayback
    import SwiftUI

    /// What the panel beside the music shows, shared with the buttons in the bar along the bottom of the window.
    @Observable @MainActor final class MacAudioPanel {
        static let shared = MacAudioPanel()

        enum Page { case song, lyrics, queue }

        /// The page it's on, or nil once it's closed.
        private(set) var page: Page? = .song
        /// Whether the window is wide enough for the panel beside the library.
        var hasRoom = true
        /// Whether the listener opened the panel. In a smaller window it takes the library's place, so it waits to be
        /// asked for.
        private var isAskedFor = false

        /// The page in view, or nil while the panel is closed or waiting to be asked for.
        var showing: Page? { hasRoom || isAskedFor ? page : nil }

        func open(_ page: Page) {
            self.page = page
            isAskedFor = true
        }

        func close() {
            page = nil
            isAskedFor = false
        }

        /// Opens `page`, or closes the panel when it's the one showing.
        func toggle(_ page: Page) {
            if showing == page { close() } else { open(page) }
        }
    }

    /// Music on the Mac: the listener's library down the side, the music itself in the middle, and what's playing on the
    /// other side.
    struct MacMusicPage: View {
        @Environment(AudioEngine.self) private var audio: AudioEngine?
        @State private var width: CGFloat = 0
        private let panel = MacAudioPanel.shared

        /// The space the window's menu takes at the top.
        private static let top: CGFloat = 54

        private var playing: AudioEngine? {
            guard panel.showing != nil, width > 0, let audio, audio.isActive, audio.kind == .music else { return nil }
            return audio
        }

        var body: some View {
            HStack(spacing: Spacing.xSmall) {
                if width > 820, panel.hasRoom || playing == nil {
                    MacMusicLibrary()
                        .frame(width: 280)
                        .macPanel()
                        .transition(.move(edge: .leading).combined(with: .opacity))
                }
                MusicTab()
                    .environment(\.themeBase, .macPanel)
                    .macPanel()
                if let playing {
                    MacNowPlaying(audio: playing)
                        .frame(width: 320)
                        .macPanel()
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
            .padding(.horizontal, Spacing.xSmall)
            .padding(.bottom, Spacing.xSmall)
            .padding(.top, Self.top)
            .ignoresSafeArea(edges: .top)
            .background(Color.macWindow.ignoresSafeArea())
            .animation(.snappy(duration: 0.3), value: playing == nil)
            .onGeometryChange(for: CGFloat.self) {
                $0.size.width
            } action: {
                width = $0
                panel.hasRoom = $0 > 1080
            }
        }
    }

    extension Color {
        /// Behind a page made of panels.
        static let macWindow = Color(
            uiColor: UIColor { $0.userInterfaceStyle == .dark ? .black : UIColor(white: 0.92, alpha: 1) })
        /// A panel on ``macWindow``.
        static let macPanel = Color(
            uiColor: UIColor { UIColor(white: $0.userInterfaceStyle == .dark ? 0.075 : 1, alpha: 1) })
    }

    extension View {
        /// Makes a part of a page one of its panels.
        func macPanel() -> some View {
            frame(maxHeight: .infinity)
                .background(Color.macPanel)
                .clipShape(.rounded(.small))
        }
    }

    // MARK: - Library

    /// Playlists, albums and artists in a list that's always there, each opening in the middle.
    private struct MacMusicLibrary: View {
        private enum Kind: CaseIterable, Identifiable {
            case playlists, albums, artists

            var id: Self { self }

            var title: String {
                switch self {
                case .playlists: MusicSection.playlists.title
                case .albums: MusicSection.albums.title
                case .artists: MusicSection.artists.title
                }
            }
        }

        private struct Entry: Identifiable {
            let id: String
            let title: String
            let subtitle: String
            let item: BaseItemDto
            let route: AudioRoute
            var isRound = false
        }

        @State private var kind: Kind?
        @State private var filter = ""
        @State private var playlists: [BaseItemDto] = []
        @State private var recents: [BaseItemDto] = []
        @State private var albums: [BaseItemDto] = []
        @State private var artists: [BaseItemDto] = []
        @Environment(\.audioLibrary) private var library

        var body: some View {
            VStack(alignment: .leading, spacing: Spacing.small) {
                HStack {
                    Label(
                        String(localized: "Your Library", bundle: .module, comment: "Heading over the music sidebar."),
                        systemImage: "books.vertical.fill"
                    )
                    .font(.system(size: 15, weight: .bold))
                    .accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button {
                        AudioNavigator.shared.open(.imports)
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 14, weight: .semibold))
                            .frame(width: 28, height: 28)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .pointerLift()
                    .help(String(localized: "Import a Playlist", bundle: .module, comment: "Button."))
                    .accessibilityLabel(String(localized: "Import a Playlist", bundle: .module, comment: "Button."))
                }
                .padding(.horizontal, Spacing.medium)
                HStack(spacing: Spacing.xSmall) {
                    ForEach(Kind.allCases) { one in
                        Button {
                            kind = kind == one ? nil : one
                        } label: {
                            Text(one.title).macChip(isSelected: kind == one)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(kind == one ? .isSelected : [])
                    }
                }
                .padding(.horizontal, Spacing.medium)
                HStack(spacing: Spacing.xSmall) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField(
                        String(localized: "Search in Your Library", bundle: .module, comment: "Music sidebar field."),
                        text: $filter
                    )
                    .textFieldStyle(.plain)
                }
                .font(.system(size: 13))
                .padding(.horizontal, Spacing.small)
                .frame(height: 32)
                .background(.primary.opacity(0.08), in: .capsule)
                .padding(.horizontal, Spacing.medium)
                ScrollView {
                    LazyVStack(spacing: 0) {
                        if kind != .albums, kind != .artists, filter.isEmpty {
                            MacLibraryRow(
                                title: MusicSection.favourites.title,
                                subtitle: String(
                                    localized: "Songs you've liked", bundle: .module, comment: "Under Favourites."),
                                open: { AudioNavigator.shared.open(.musicSection(.favourites)) }
                            ) {
                                LinearGradient(
                                    colors: [.indigo, .cyan], startPoint: .topLeading, endPoint: .bottomTrailing
                                )
                                .overlay { Image(systemName: "heart.fill").foregroundStyle(.white) }
                                .clipShape(.rect(cornerRadius: 6, style: .continuous))
                            }
                        }
                        ForEach(entries) { entry in
                            MacLibraryRow(
                                title: entry.title, subtitle: entry.subtitle,
                                open: { AudioNavigator.shared.open(entry.route) }
                            ) {
                                AudioCover(
                                    item: entry.item, cornerRadius: entry.isRound ? 24 : 6,
                                    symbol: entry.isRound ? "music.mic" : "music.note.list")
                            }
                        }
                    }
                    .padding(.horizontal, Spacing.xSmall)
                    .padding(.bottom, Spacing.small)
                }
            }
            .padding(.top, Spacing.medium)
            .task { await load() }
            .task(id: kind) { await loadAll() }
            .onLibraryRefresh { await load() }
        }

        private var entries: [Entry] {
            let shown: [Entry]
            switch kind {
            case .playlists: shown = playlists.compactMap(entry)
            case .albums: shown = albums.compactMap(entry)
            case .artists: shown = artists.compactMap(entry)
            case nil: shown = playlists.compactMap(entry) + recents.compactMap(entry)
            }
            let term = filter.trimmingCharacters(in: .whitespaces)
            guard !term.isEmpty else { return shown }
            return shown.filter {
                $0.title.localizedStandardContains(term) || $0.subtitle.localizedStandardContains(term)
            }
        }

        private func entry(_ item: BaseItemDto) -> Entry? {
            guard let id = item.id else { return nil }
            let name = item.name ?? ""
            switch item.type {
            case .playlist:
                let count = item.childCount.map {
                    String(localized: "\($0) songs", bundle: .module, comment: "Songs in a playlist.")
                }
                let kind = String(localized: "Playlist", bundle: .module, comment: "Kind of item on a card.")
                return Entry(
                    id: id, title: name, subtitle: [kind, count].compactMap { $0 }.joined(separator: " • "),
                    item: item, route: .playlist(item))
            case .musicArtist:
                return Entry(
                    id: id, title: name,
                    subtitle: String(localized: "Artist", bundle: .module, comment: "Kind of item on a card."),
                    item: item, route: .artist(item), isRound: true)
            default:
                let kind = String(localized: "Album", bundle: .module, comment: "Kind of item on a card.")
                return Entry(
                    id: id, title: name, subtitle: [kind, item.albumArtist].compactMap { $0 }.joined(separator: " • "),
                    item: item, route: .album(item))
            }
        }

        private func load() async {
            guard let library else { return }
            async let lists = try? library.musicPlaylists()
            async let played = try? library.recentlyPlayedAlbums(in: nil)
            if let found = await lists { playlists = found }
            if let found = await played { recents = found }
        }

        /// The whole list of a kind loads the first time it's asked for.
        private func loadAll() async {
            guard let library else { return }
            if kind == .albums, albums.isEmpty { albums = (try? await library.albums(in: nil)) ?? [] }
            if kind == .artists, artists.isEmpty { artists = (try? await library.artists(in: nil)) ?? [] }
        }
    }

    /// A row in the music sidebar.
    private struct MacLibraryRow<Cover: View>: View {
        let title: String
        let subtitle: String
        let open: () -> Void
        @ViewBuilder let cover: Cover
        @State private var isPointerInside = false

        var body: some View {
            Button(action: open) {
                HStack(spacing: Spacing.small) {
                    cover.frame(width: 48, height: 48)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title).font(.system(size: 14, weight: .medium)).lineLimit(1)
                        if !subtitle.isEmpty {
                            Text(subtitle).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(Spacing.xSmall)
                .background(.primary.opacity(isPointerInside ? 0.1 : 0), in: .rect(cornerRadius: 8, style: .continuous))
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .onHover { isPointerInside = $0 }
            .accessibilityElement(children: .combine)
        }
    }

    // MARK: - Now playing

    /// What's playing: the song with a taste of its lyrics and what's next, all its lyrics, or the whole queue.
    private struct MacNowPlaying: View {
        let audio: AudioEngine
        private let panel = MacAudioPanel.shared

        var body: some View {
            VStack(spacing: 0) {
                HStack {
                    Text(heading).font(.system(size: 14, weight: .bold)).lineLimit(1)
                    Spacer()
                    Button {
                        panel.close()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.secondary)
                            .frame(width: 26, height: 26)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(
                        String(localized: "Close", bundle: .module, comment: "Button that closes a screen."))
                }
                .padding(.horizontal, Spacing.medium)
                .padding(.vertical, Spacing.small)
                switch panel.page {
                case .lyrics: LyricsView(audio: audio).padding(.horizontal, Spacing.medium)
                case .queue: MacQueue(audio: audio, limit: nil)
                default: song
                }
            }
        }

        private var heading: String {
            switch panel.page {
            case .lyrics: String(localized: "Lyrics", bundle: .module, comment: "Lyrics view.")
            case .queue: String(localized: "Queue", bundle: .module, comment: "Title of the queue.")
            default: audio.source ?? String(localized: "Now Playing", bundle: .module, comment: "Queue section header.")
            }
        }

        private var song: some View {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.medium) {
                    AudioCover(item: audio.current, cornerRadius: 8, pixels: Artwork.nowPlayingPixels)
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(audio.current?.name ?? "").font(.system(size: 21, weight: .bold)).lineLimit(2)
                            Text(audio.current.map(AudioEngine.artists(of:)) ?? "")
                                .font(.system(size: 14)).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        if let song = audio.current { FavouriteButton(item: song) }
                    }
                    MacLyricsPreview(audio: audio) { panel.open(.lyrics) }
                    if audio.hasNext {
                        VStack(alignment: .leading, spacing: 0) {
                            HStack {
                                Text("Next Up", bundle: .module, comment: "Queue section header.")
                                    .font(.system(size: 14, weight: .bold))
                                Spacer()
                                Button(String(localized: "Open Queue", bundle: .module, comment: "Button.")) {
                                    panel.open(.queue)
                                }
                                .buttonStyle(.plain)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.secondary)
                            }
                            .padding(Spacing.small)
                            MacQueue(audio: audio, limit: 3)
                        }
                        .background(.primary.opacity(0.06), in: .rounded(.small))
                    }
                }
                .padding(.horizontal, Spacing.medium)
                .padding(.bottom, Spacing.medium)
            }
        }
    }

    /// The lines being sung, on a card that opens all of them. Nothing for a song without lyrics.
    private struct MacLyricsPreview: View {
        let audio: AudioEngine
        let open: () -> Void
        @State private var model = LyricsModel()
        @Environment(\.audioLibrary) private var library
        @Environment(\.accent) private var accent

        var body: some View {
            Group {
                if case .loaded(let lines) = model.lines, !lines.isEmpty {
                    let current = model.current(at: audio.position) ?? 0
                    Button(action: open) {
                        VStack(alignment: .leading, spacing: Spacing.xSmall) {
                            Text("Lyrics", bundle: .module, comment: "Lyrics view.")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(.white.opacity(0.8))
                            ForEach(Array(lines.enumerated().dropFirst(current).prefix(4)), id: \.offset) {
                                place, line in
                                Text(line.text.isEmpty ? "♪" : line.text)
                                    .font(.system(size: 18, weight: .bold))
                                    .foregroundStyle(.white.opacity(place == current ? 1 : 0.55))
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(Spacing.medium)
                        .background(accent.mix(with: .black, by: 0.45), in: .rounded(.small))
                        .contentShape(.rect)
                    }
                    .buttonStyle(.card)
                } else {
                    // Something to hang the loading on.
                    Color.clear.frame(height: 0)
                }
            }
            .task(id: audio.current?.id) { await model.load(audio.current, library: library) }
        }
    }

    /// The songs still to come, each played with a click.
    private struct MacQueue: View {
        let audio: AudioEngine
        /// The most songs to list, or nil for all of them in a list that scrolls.
        let limit: Int?

        var body: some View {
            if let limit {
                rows(limit: limit)
            } else {
                ScrollView { rows(limit: nil).padding(.bottom, Spacing.medium) }
            }
        }

        private func rows(limit: Int?) -> some View {
            let start = min(audio.index + (limit == nil ? 0 : 1), audio.queue.count)
            let songs = Array(audio.queue.enumerated().dropFirst(start).prefix(limit ?? 200))
            return LazyVStack(spacing: 0) {
                ForEach(songs, id: \.offset) { place, song in
                    MacLibraryRow(
                        title: song.name ?? "", subtitle: AudioEngine.artists(of: song),
                        open: { if place != audio.index { audio.jump(to: place) } }
                    ) { AudioCover(item: song, cornerRadius: 4) }
                    .contextMenu {
                        if place != audio.index {
                            Button(role: .destructive) {
                                audio.removeFromQueue(at: IndexSet(integer: place))
                            } label: {
                                Label(
                                    String(localized: "Remove from Queue", bundle: .module, comment: "Menu item."),
                                    systemImage: "minus.circle")
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, Spacing.xSmall)
        }
    }
#endif
