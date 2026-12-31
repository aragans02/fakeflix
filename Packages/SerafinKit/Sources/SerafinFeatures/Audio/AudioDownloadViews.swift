import JellyfinAPI
import SerafinCore
import SerafinDesign
import SerafinPlayback
import SwiftUI

// Download controls for songs, albums, playlists, mixes and books, and the list of what's saved.

#if os(iOS)

    /// Menu items to download a set of songs or book parts, stop it, or remove it.
    struct DownloadMenuItems: View {
        let items: [BaseItemDto]
        @Environment(AudioDownloads.self) private var downloads: AudioDownloads?

        var body: some View {
            if let downloads, !items.isEmpty {
                if downloads.areDownloaded(items) {
                    Button(role: .destructive) {
                        downloads.delete(items.compactMap(\.id))
                    } label: {
                        Label(
                            String(localized: "Remove Download", bundle: .module, comment: "Menu item."),
                            systemImage: "trash")
                    }
                } else if items.contains(where: { downloads.isDownloading($0.id) }) {
                    Button(role: .destructive) {
                        downloads.delete(items.compactMap(\.id).filter { !downloads.isDownloaded($0) })
                    } label: {
                        Label(
                            String(localized: "Stop Downloading", bundle: .module, comment: "Menu item."),
                            systemImage: "stop.circle")
                    }
                } else {
                    Button {
                        downloads.download(items)
                    } label: {
                        Label(
                            String(localized: "Download", bundle: .module, comment: "Menu item."),
                            systemImage: "arrow.down.circle")
                    }
                }
            }
        }
    }

    /// A toolbar button that downloads a set of songs or book parts, showing how far it's got, then that it's done.
    struct DownloadToolbarButton: View {
        let items: [BaseItemDto]
        /// The playlist or album the items are, remembered with them so it shows with no connection.
        var collection: BaseItemDto? = nil
        @Environment(AudioDownloads.self) private var downloads: AudioDownloads?
        @State private var confirmingRemoval = false

        private var fraction: Double? {
            guard let downloads, items.contains(where: { downloads.isDownloading($0.id) }) else { return nil }
            let parts = items.map { item -> Double in
                guard let id = item.id else { return 0 }
                return downloads.isDownloaded(id) ? 1 : (downloads.progress[id] ?? 0)
            }
            return parts.reduce(0, +) / Double(max(parts.count, 1))
        }

        var body: some View {
            if let downloads, !items.isEmpty {
                Button {
                    if downloads.areDownloaded(items) {
                        confirmingRemoval = true
                    } else if fraction == nil {
                        if let collection { downloads.remember(collection, songs: items) }
                        downloads.download(items)
                    }
                } label: {
                    if let fraction {
                        ProgressView(value: fraction)
                            .progressViewStyle(.circular)
                            .accessibilityLabel(String(localized: "Downloading", bundle: .module, comment: "State."))
                    } else if downloads.areDownloaded(items) {
                        Image(systemName: "arrow.down.circle.fill")
                            .foregroundStyle(.tint)
                            .accessibilityLabel(String(localized: "Downloaded", bundle: .module, comment: "State."))
                    } else {
                        Image(systemName: "arrow.down.circle")
                            .accessibilityLabel(String(localized: "Download", bundle: .module, comment: "Button."))
                    }
                }
                .confirmationDialog(
                    String(localized: "Remove the download?", bundle: .module, comment: "Confirmation title."),
                    isPresented: $confirmingRemoval, titleVisibility: .visible
                ) {
                    Button(
                        String(localized: "Remove Download", bundle: .module, comment: "Confirmation button."),
                        role: .destructive
                    ) {
                        downloads.delete(items.compactMap(\.id))
                    }
                }
            }
        }
    }

    /// The songs saved on this device, with those still coming.
    struct DownloadedMusicView: View {
        @Environment(AudioDownloads.self) private var downloads: AudioDownloads?
        @Environment(AudioEngine.self) private var audio: AudioEngine?

        var body: some View {
            let songs = downloads?.songs ?? []
            let coming = (downloads.map { Array($0.saved.values) } ?? []).filter { !$0.isComplete && $0.item.type == .audio }
            List {
                if !coming.isEmpty {
                    Section {
                        ForEach(coming, id: \.item.id) { entry in
                            HStack(spacing: 12) {
                                AudioCover(item: entry.item, cornerRadius: 4).frame(width: 44)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(entry.item.name ?? "").lineLimit(1)
                                    if let id = entry.item.id, downloads?.failed.contains(id) == true {
                                        Text(String(localized: "Download failed", bundle: .module, comment: "State."))
                                            .font(.caption)
                                            .foregroundStyle(.orange)
                                    } else {
                                        ProgressView(value: entry.item.id.flatMap { downloads?.progress[$0] } ?? 0)
                                    }
                                }
                            }
                            .listRowBackground(Color.clear)
                        }
                    } header: {
                        Text(String(localized: "Downloading", bundle: .module, comment: "Section header."))
                    }
                }
                Section {
                    if songs.isEmpty {
                        Text(
                            String(
                                localized: "Songs you download show here and play with no connection. Download from an album, playlist, mix or a song's menu.",
                                bundle: .module, comment: "No downloaded songs."))
                            .foregroundStyle(.secondary)
                            .listRowBackground(Color.clear)
                    } else {
                        PlayShuffleButtons(songs: songs, source: MusicSection.downloaded.title)
                        ForEach(Array(songs.enumerated()), id: \.offset) { offset, song in
                            SongRow(song: song, showsCover: true) {
                                audio?.play(songs: songs, startingAt: offset, source: MusicSection.downloaded.title)
                            }
                        }
                    }
                }
            }
            .listStyle(.plain)
            .toolbar {
                if !songs.isEmpty, let downloads {
                    ToolbarItem(placement: .primaryAction) {
                        Text(downloads.usedBytes.formatted(.byteCount(style: .file)))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    /// The Music tab when the server can't be reached: what's downloaded.
    struct OfflineMusicView: View {
        let message: String
        let retry: () -> Void
        @Environment(AudioDownloads.self) private var downloads: AudioDownloads?

        var body: some View {
            let offline = !NetworkWatcher.shared.connection.isOnline
            if (downloads?.songs ?? []).isEmpty {
                AudioUnavailable(
                    title: offline
                        ? String(localized: "You're Offline", bundle: .module, comment: "Title with no connection.")
                        : String(localized: "Couldn't Load Music", bundle: .module, comment: "Music tab failure title."),
                    symbol: offline ? "wifi.slash" : "exclamationmark.triangle", message: message, retry: retry)
            } else {
                VStack(spacing: 0) {
                    Label(
                        offline
                            ? OfflineText.banner
                            : String(
                                localized: "Can't reach your server. Showing your downloads.", bundle: .module,
                                comment: "Offline banner."),
                        systemImage: "wifi.slash"
                    )
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal)
                    .padding(.vertical, 8)
                    DownloadedMusicView()
                }
            }
        }
    }

    /// The audiobooks saved on the device, which play with no connection.
    struct DownloadedBooksView: View {
        @Environment(AudioDownloads.self) private var downloads: AudioDownloads?

        #if targetEnvironment(macCatalyst)
            var body: some View {
                let books = downloads?.books ?? []
                if books.isEmpty { list } else { grid(books) }
            }

            private func grid(_ books: [Audiobook]) -> some View {
                ScrollView {
                    VStack(alignment: .leading, spacing: Spacing.large) {
                        LazyVGrid(
                            columns: [GridItem(.adaptive(minimum: 160), spacing: Spacing.large, alignment: .top)],
                            alignment: .leading, spacing: Spacing.large
                        ) {
                            ForEach(books) { book in
                                MacBookCard(book: book).contextMenu {
                                    Button(role: .destructive) {
                                        downloads?.delete(book.parts.compactMap(\.id))
                                    } label: {
                                        Label(
                                            String(
                                                localized: "Remove Download", bundle: .module,
                                                comment: "Confirmation button."), systemImage: "trash")
                                    }
                                }
                            }
                        }
                        footer
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, Spacing.page)
                    .padding(.vertical, Spacing.small)
                }
            }
        #else
            var body: some View { list }
        #endif

        private var list: some View {
            let books = downloads?.books ?? []
            return List {
                if books.isEmpty {
                    Text(
                        String(
                            localized: "Books you download show here and play with no connection. Download one with the arrow at the top of its page.",
                            bundle: .module, comment: "No downloaded books."))
                        .foregroundStyle(.secondary)
                        .listRowBackground(Color.clear)
                } else {
                    Section {
                        ForEach(books) { book in
                            BookRow(book: book)
                                .listRowBackground(Color.clear)
                                .swipeActions {
                                    Button(role: .destructive) {
                                        downloads?.delete(book.parts.compactMap(\.id))
                                    } label: {
                                        Label(
                                            String(localized: "Delete", bundle: .module, comment: "Swipe action that deletes a download."),
                                            systemImage: "trash")
                                    }
                                }
                        }
                    } footer: {
                        footer
                    }
                }
            }
            .scrollContentBackground(.hidden)
        }

        @ViewBuilder private var footer: some View {
            if let downloads {
                let size = ByteCountFormatter.string(fromByteCount: downloads.usedBytes, countStyle: .file)
                Text(
                    String(
                        localized: "Music and books use \(size) on this device.", bundle: .module,
                        comment: "Footer under downloaded books. The value is a size."))
            }
        }
    }

    /// What the tabs say with no connection.
    enum OfflineText {
        static var nothingSaved: String {
            String(
                localized: "You're offline. Anything you download plays here with no connection.", bundle: .module,
                comment: "Shown on a tab with no connection and nothing downloaded.")
        }

        static var banner: String {
            String(
                localized: "You're offline. Showing your downloads.", bundle: .module,
                comment: "Banner over the downloads when there's no connection.")
        }
    }
#endif
