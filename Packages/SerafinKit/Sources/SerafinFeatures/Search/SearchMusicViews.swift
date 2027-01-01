import JellyfinAPI
import SerafinCore
import SerafinDesign
import SerafinPlayback
import SwiftUI

// Music in the Search tab: the library's artists, albums and songs, then releases Lidarr can fetch that aren't
// here, each of which can be requested.

#if os(iOS)

    /// A heading over some of the music a search found.
    private struct MusicHeading: View {
        let title: String

        var body: some View {
            Text(title)
                .typography(.title)
                .foregroundStyle(.textPrimary)
                .accessibilityAddTraits(.isHeader)
        }
    }

    /// The music a search finds in the library: artists, albums, songs and playlists.
    struct LibraryMusicSection: View {
        /// The best first.
        let found: [BaseItemDto]
        @Environment(AudioEngine.self) private var audio: AudioEngine?

        private var artists: [BaseItemDto] { found.filter { $0.type == .musicArtist } }
        private var albums: [BaseItemDto] { found.filter { $0.type == .musicAlbum } }
        private var songs: [BaseItemDto] { found.filter { $0.type == .audio } }
        private var playlists: [BaseItemDto] { found.filter { $0.type == .playlist } }

        var body: some View {
            VStack(alignment: .leading, spacing: Spacing.xLarge) {
                if !artists.isEmpty {
                    row(String(localized: "Artists", bundle: .module, comment: "Search results section.")) {
                        ForEach(Array(artists.prefix(12)), id: \.id) { artist in
                            AudioLink(AudioRoute.artist(artist)) {
                                VStack(spacing: 6) {
                                    AudioCover(item: artist, cornerRadius: 50, symbol: "music.mic").frame(width: 100)
                                    Text(artist.name ?? "").font(.subheadline.weight(.medium)).lineLimit(1)
                                }
                                .frame(width: 104)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                if !songs.isEmpty {
                    VStack(alignment: .leading, spacing: Spacing.small) {
                        MusicHeading(title: String(localized: "Songs", bundle: .module, comment: "Search results section."))
                        let shown = Array(songs.prefix(6))
                        ForEach(Array(shown.enumerated()), id: \.offset) { offset, song in
                            SongRow(song: song, showsCover: true) {
                                audio?.play(songs: shown, startingAt: offset, source: MusicSource.search)
                            }
                        }
                    }
                }
                if !albums.isEmpty {
                    row(String(localized: "Albums", bundle: .module, comment: "Search results section.")) {
                        ForEach(Array(albums.prefix(12)), id: \.id) { album in
                            AlbumCard(album: album).frame(width: 130)
                        }
                    }
                }
                if !playlists.isEmpty {
                    VStack(alignment: .leading, spacing: Spacing.small) {
                        MusicHeading(title: MusicSection.playlists.title)
                        ForEach(Array(playlists.prefix(4)), id: \.id) { playlist in
                            AudioLink(AudioRoute.playlist(playlist)) { PlaylistRowLabel(playlist: playlist) }
                                .buttonStyle(.plain)
                        }
                    }
                }
            }
        }

        private func row<Cards: View>(_ title: String, @ViewBuilder cards: () -> Cards) -> some View {
            VStack(alignment: .leading, spacing: Spacing.small) {
                MusicHeading(title: title)
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 14) { cards() }
                }
                .scrollIndicators(.hidden)
                .scrollClipDisabled()
            }
        }
    }

    /// The music a search finds beyond the library, which can be requested.
    struct DiscoverMusicSection: View {
        let term: String
        /// What the library has, which isn't offered again.
        let inLibrary: [BaseItemDto]
        /// Told the names of what was found.
        let foundNames: ([String]) -> Void
        @Environment(\.audioLibrary) private var library
        @State private var found = MusicCatalogue.Findings()
        @State private var requested: Set<String> = []
        @State private var requestedSongs: Set<String> = []
        @State private var chosen: MusicRequestItem?

        /// Songs not in the library: none there by the same name and artist.
        private var missingSongs: [MusicTrack] {
            let here = names(of: .audio)
            return found.songs.filter { !here.contains(PlaylistMatcher.normalised($0.title + " " + $0.artist)) }
        }

        /// Releases not in the library: no album there by the same name and artist.
        private var missing: [MusicRelease] {
            let here = names(of: .musicAlbum)
            return found.releases.filter { !here.contains(PlaylistMatcher.normalised($0.title + " " + $0.artist)) }
        }

        private func names(of kind: BaseItemKind) -> Set<String> {
            Set(
                inLibrary.filter { $0.type == kind }.map {
                    PlaylistMatcher.normalised(($0.name ?? "") + " " + ($0.albumArtist ?? $0.artists?.first ?? ""))
                })
        }

        var body: some View {
            VStack(alignment: .leading, spacing: Spacing.xLarge) {
                if !missingSongs.isEmpty { songs }
                if !missing.isEmpty { releases }
            }
            .task(id: term) { await load() }
            .sheet(item: $chosen) { item in
                switch item {
                case .release(let release):
                    MusicRequestSheet(item: item, isRequested: requested.contains(release.id)) {
                        requested.insert(release.id)
                    }
                case .song(let song):
                    MusicRequestSheet(item: item, isRequested: requestedSongs.contains(song.link)) {
                        requestedSongs.insert(song.link)
                    }
                }
            }
        }

        private var songs: some View {
            VStack(alignment: .leading, spacing: Spacing.small) {
                MusicHeading(title: String(localized: "Discover Songs", bundle: .module, comment: "Heading over songs found beyond the library."))
                Text(
                    String(
                        localized: "Not in your library. Request a song and it's added when it's downloaded.",
                        bundle: .module, comment: "Explanation under Discover Songs."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                ForEach(Array(missingSongs.prefix(8))) { song in
                    Button {
                        chosen = .song(song)
                    } label: {
                        TrackRow(song: song, isRequested: requestedSongs.contains(song.link))
                    }
                    .buttonStyle(.plain)
                }
            }
        }

        private var releases: some View {
            VStack(alignment: .leading, spacing: Spacing.small) {
                MusicHeading(title: String(localized: "Discover Music", bundle: .module, comment: "Heading over releases found beyond the library."))
                Text(
                    String(
                        localized: "Not in your library. Request one and it's added when it's downloaded.",
                        bundle: .module, comment: "Explanation under Discover Music."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(missing) { release in
                            Button {
                                chosen = .release(release)
                            } label: {
                                ReleaseCard(release: release, isRequested: requested.contains(release.id))
                                    .frame(width: 130)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .scrollIndicators(.hidden)
                .scrollClipDisabled()
            }
        }

        private func load() async {
            guard let library else { return }
            // The library's results come first; these can wait until typing has stopped.
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else { return }
            async let asked = library.requestedReleaseIDs()
            async let askedSongs = library.requestedSongLinks()
            var answer = await MusicCatalogue.searchEverything(term, artists: false)
            guard !Task.isCancelled else { return }
            let order = SearchSuggestions.ranked(
                answer.songs.map { SearchSuggestions.Candidate(title: $0.title, maker: $0.artist) }, for: term,
                correction: answer.correction)
            answer.songs = order.map { answer.songs[$0] }
            found = answer
            foundNames(
                (answer.songs.prefix(12).flatMap { [$0.artist, $0.title] })
                    + answer.releases.prefix(8).flatMap { [$0.artist, $0.title] })
            requestedSongs.formUnion(await askedSongs)
            requested.formUnion(await asked)
        }
    }

    /// A release found beyond the library: its cover, title, artist, kind and year.
    struct ReleaseCard: View {
        let release: MusicRelease
        let isRequested: Bool

        var body: some View {
            VStack(alignment: .leading, spacing: 4) {
                AsyncImage(url: release.coverURL) { image in
                    image.resizable().aspectRatio(contentMode: .fill)
                } placeholder: {
                    GenreTileView(name: "").overlay {
                        Image(systemName: "music.note").font(.largeTitle).foregroundStyle(.white.opacity(0.8))
                    }
                }
                .aspectRatio(1, contentMode: .fit)
                .clipShape(.rect(cornerRadius: 8, style: .continuous))
                .overlay(alignment: .topTrailing) {
                    if isRequested {
                        SeerrBadge(status: .approved).padding(6)
                    }
                }
                Text(release.title).font(.subheadline.weight(.medium)).lineLimit(1)
                Text([release.artist, release.type, release.year].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            .contentShape(.rect)
            .accessibilityElement(children: .combine)
        }
    }

    /// Something from search to request: a whole release, or one song.
    enum MusicRequestItem: Identifiable {
        case release(MusicRelease)
        case song(MusicTrack)

        var id: String {
            switch self {
            case .release(let release): "r" + release.id
            case .song(let song): "s" + song.id
            }
        }

        var title: String {
            switch self {
            case .release(let release): release.title
            case .song(let song): song.title
            }
        }

        var artist: String {
            switch self {
            case .release(let release): release.artist
            case .song(let song): song.artist
            }
        }

        var coverURL: URL? {
            switch self {
            case .release(let release): release.coverURL
            case .song(let song): song.coverURL
            }
        }

        var detail: String {
            switch self {
            case .release(let release): [release.type, release.year].compactMap { $0 }.joined(separator: " · ")
            case .song(let song):
                [
                    String(localized: "Song", bundle: .module, comment: "Kind of music request."), song.album,
                    song.year,
                ].compactMap { $0 }.joined(separator: " · ")
            }
        }
    }

    /// A song found beyond the library, as a row: cover, title, artist and album.
    private struct TrackRow: View {
        let song: MusicTrack
        let isRequested: Bool

        var body: some View {
            HStack(spacing: 12) {
                AsyncImage(url: song.coverURL) { image in
                    image.resizable().aspectRatio(contentMode: .fill)
                } placeholder: {
                    Rectangle().fill(.quaternary)
                }
                .frame(width: 48, height: 48)
                .clipShape(.rect(cornerRadius: 5, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(song.title).font(.body).lineLimit(1)
                    Text([song.artist, song.album].compactMap { $0 }.joined(separator: " · "))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Image(systemName: isRequested ? "checkmark.circle.fill" : "plus.circle")
                    .font(.title3)
                    .foregroundStyle(isRequested ? AnyShapeStyle(.green) : AnyShapeStyle(.tint))
            }
            .padding(.vertical, 4)
            .contentShape(.rect)
            .accessibilityElement(children: .combine)
        }
    }

    /// Request a release or a song, with what it is first.
    struct MusicRequestSheet: View {
        let item: MusicRequestItem
        let isRequested: Bool
        let didRequest: () -> Void
        @Environment(\.audioLibrary) private var library
        @Environment(\.dismiss) private var dismiss
        @State private var isRequesting = false
        @State private var done = false
        @State private var failure: String?

        var body: some View {
            #if targetEnvironment(macCatalyst)
                // The close button sits in the page: in the sheet's navigation bar, clicks on it did nothing on the Mac.
                details
            #else
                NavigationStack {
                    details
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button(role: .close) { dismiss() }
                            }
                        }
                }
                .presentationDetents([.medium])
            #endif
        }

        private var details: some View {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 16) {
                    AsyncImage(url: item.coverURL) { image in
                        image.resizable().aspectRatio(contentMode: .fill)
                    } placeholder: {
                        Rectangle().fill(.quaternary)
                    }
                    .frame(width: 120, height: 120)
                    .clipShape(.rect(cornerRadius: 10, style: .continuous))
                    VStack(alignment: .leading, spacing: 6) {
                        Text(item.title).font(.title2.bold())
                        Text(item.artist).foregroundStyle(.tint)
                        Text(item.detail).foregroundStyle(.secondary)
                    }
                    #if targetEnvironment(macCatalyst)
                        Spacer(minLength: 0)
                        closeButton
                    #endif
                }
                if isRequested || done {
                    Label(
                        String(
                            localized: "Requested. Follow it in Your Requests on the Search tab.", bundle: .module,
                            comment: "Shown after a music request."),
                        systemImage: "checkmark.circle.fill"
                    )
                    .foregroundStyle(.green)
                } else {
                    Button {
                        Task { await request() }
                    } label: {
                        HStack {
                            if isRequesting { ProgressView() }
                            Label(
                                String(localized: "Request", bundle: .module, comment: "Button."),
                                systemImage: "plus.circle.fill")
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glassProminent)
                    .controlSize(.large)
                    .disabled(isRequesting)
                }
                if let failure {
                    Label(failure, systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding()
        }

        #if targetEnvironment(macCatalyst)
            private var closeButton: some View {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(width: 32, height: 32)
                        .glassEffect(.regular.interactive(), in: .circle)
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .accessibilityLabel(
                    String(localized: "Close", bundle: .module, comment: "Button that closes a screen."))
            }
        #endif

        private func request() async {
            guard let library else { return }
            isRequesting = true
            defer { isRequesting = false }
            do {
                switch item {
                case .release(let release): try await library.requestRelease(release)
                case .song(let song): try await library.requestSong(song)
                }
                done = true
                didRequest()
            } catch {
                failure = UserMessage(error).message
            }
        }
    }
#endif
