import JellyfinAPI
import SerafinCore
import SerafinDesign
import SerafinPlayback
import SwiftUI

// Music in the Search tab: the library's artists, albums and songs, then releases Lidarr can fetch that aren't
// here, each of which can be requested.

#if os(iOS)

    /// The music a search finds, in the library and beyond it.
    struct SearchMusicSection: View {
        let term: String
        @Environment(\.audioLibrary) private var library
        @Environment(AudioEngine.self) private var audio: AudioEngine?
        @State private var found: [BaseItemDto] = []
        @State private var releases: [MusicRelease] = []
        @State private var requested: Set<String> = []
        @State private var chosen: MusicRelease?

        private var artists: [BaseItemDto] { found.filter { $0.type == .musicArtist } }
        private var albums: [BaseItemDto] { found.filter { $0.type == .musicAlbum } }
        private var songs: [BaseItemDto] { found.filter { $0.type == .audio } }

        /// Releases not in the library: no album there by the same name and artist.
        private var missing: [MusicRelease] {
            let here = Set(albums.map { PlaylistMatcher.normalised(($0.name ?? "") + " " + ($0.albumArtist ?? "")) })
            return releases.filter { !here.contains(PlaylistMatcher.normalised($0.title + " " + $0.artist)) }
        }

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
                if !albums.isEmpty {
                    row(String(localized: "Albums", bundle: .module, comment: "Search results section.")) {
                        ForEach(Array(albums.prefix(12)), id: \.id) { album in
                            AlbumCard(album: album).frame(width: 130)
                        }
                    }
                }
                if !songs.isEmpty {
                    VStack(alignment: .leading, spacing: Spacing.small) {
                        heading(String(localized: "Songs", bundle: .module, comment: "Search results section."))
                        let shown = Array(songs.prefix(6))
                        ForEach(Array(shown.enumerated()), id: \.offset) { offset, song in
                            SongRow(song: song, showsCover: true) {
                                audio?.play(songs: shown, startingAt: offset)
                            }
                        }
                    }
                }
                if !missing.isEmpty {
                    VStack(alignment: .leading, spacing: Spacing.small) {
                        heading(String(localized: "Discover Music", bundle: .module, comment: "Heading over releases found beyond the library."))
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
                                        chosen = release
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
            }
            .task(id: term) { await load() }
            .sheet(item: $chosen) { release in
                ReleaseRequestSheet(release: release, isRequested: requested.contains(release.id)) {
                    requested.insert(release.id)
                }
            }
        }

        private func heading(_ title: String) -> some View {
            Text(title)
                .typography(.title)
                .foregroundStyle(.textPrimary)
                .accessibilityAddTraits(.isHeader)
        }

        private func row<Cards: View>(_ title: String, @ViewBuilder cards: () -> Cards) -> some View {
            VStack(alignment: .leading, spacing: Spacing.small) {
                heading(title)
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 14) { cards() }
                }
                .scrollIndicators(.hidden)
                .scrollClipDisabled()
            }
        }

        private func load() async {
            guard let library else { return }
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            async let inLibrary = try? library.searchMusic(term, scope: .all)
            async let online = try? MusicCatalogue.search(term)
            async let asked = library.requestedReleaseIDs()
            found = (await inLibrary ?? []).filter { $0.type != .playlist }
            releases = await online ?? []
            requested = await asked
        }
    }

    /// A release found beyond the library: its cover, title, artist, kind and year.
    private struct ReleaseCard: View {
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

    /// Request a release, with what it is first.
    private struct ReleaseRequestSheet: View {
        let release: MusicRelease
        let isRequested: Bool
        let didRequest: () -> Void
        @Environment(\.audioLibrary) private var library
        @Environment(\.dismiss) private var dismiss
        @State private var isRequesting = false
        @State private var done = false
        @State private var failure: String?

        var body: some View {
            NavigationStack {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(alignment: .top, spacing: 16) {
                        AsyncImage(url: release.coverURL) { image in
                            image.resizable().aspectRatio(contentMode: .fill)
                        } placeholder: {
                            Rectangle().fill(.quaternary)
                        }
                        .frame(width: 120, height: 120)
                        .clipShape(.rect(cornerRadius: 10, style: .continuous))
                        VStack(alignment: .leading, spacing: 6) {
                            Text(release.title).font(.title2.bold())
                            Text(release.artist).foregroundStyle(.tint)
                            Text([release.type, release.year].compactMap { $0 }.joined(separator: " · "))
                                .foregroundStyle(.secondary)
                        }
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
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(role: .close) { dismiss() }
                    }
                }
            }
            .presentationDetents([.medium])
        }

        private func request() async {
            guard let library else { return }
            isRequesting = true
            defer { isRequesting = false }
            do {
                try await library.requestRelease(release)
                done = true
                didRequest()
            } catch {
                failure = UserMessage(error).message
            }
        }
    }
#endif
