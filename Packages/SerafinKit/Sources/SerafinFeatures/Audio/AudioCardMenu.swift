import JellyfinAPI
import SerafinCore
import SerafinPlayback
import SwiftUI

// The long-press menu on album, playlist and book cards, so they can be played or saved without opening them first.
#if os(iOS)

    /// What an album, playlist or book card offers when held: Play, Shuffle and Play Next for music, Add to or Remove
    /// from Favourites for an album, and Play or Resume and the download items for a book.
    struct AudioCardMenu: View {
        let route: AudioRoute
        @Environment(\.audioLibrary) private var library
        @Environment(AudioEngine.self) private var audio: AudioEngine?
        @Environment(AudioDownloads.self) private var downloads: AudioDownloads?
        @Environment(MusicFavourites.self) private var favourites: MusicFavourites?

        /// Whether `route` has a menu.
        static func hasMenu(_ route: AudioRoute) -> Bool {
            switch route {
            case .album, .playlist, .book: true
            default: false
            }
        }

        var body: some View {
            switch route {
            case .album(let album):
                musicItems(album.name) { await songs(ofAlbum: album) }
                if album.id != nil {
                    Button {
                        favourites?.toggle(album, library: library)
                    } label: {
                        if favourites?.isFavourite(album) == true {
                            Label(
                                String(localized: "Remove from Favourites", bundle: .module, comment: "Button."),
                                systemImage: "heart.slash")
                        } else {
                            Label(
                                String(localized: "Add to Favourites", bundle: .module, comment: "Button."),
                                systemImage: "heart")
                        }
                    }
                }
            case .playlist(let playlist):
                musicItems(playlist.name) { await songs(ofPlaylist: playlist) }
            case .book(let book):
                Button {
                    audio?.play(book: book)
                } label: {
                    Label(
                        String(localized: "Play", bundle: .module, comment: "Menu item that plays or resumes a book."),
                        systemImage: "play.fill")
                }
                DownloadMenuItems(items: book.parts)
            default:
                EmptyView()
            }
        }

        @ViewBuilder private func musicItems(
            _ source: String?, _ songs: @escaping @MainActor () async -> [BaseItemDto]
        ) -> some View {
            Button {
                Task { if let audio { audio.play(songs: await songs(), source: source) } }
            } label: {
                Label(String(localized: "Play", bundle: .module, comment: "Button that plays."), systemImage: "play.fill")
            }
            Button {
                Task { if let audio { audio.play(songs: await songs(), shuffled: true, source: source) } }
            } label: {
                Label(String(localized: "Shuffle", bundle: .module, comment: "Button that shuffles."), systemImage: "shuffle")
            }
            Button {
                Task { if let audio { audio.playNext(await songs()) } }
            } label: {
                Label(
                    String(localized: "Play Next", bundle: .module, comment: "Menu item that queues a song next."),
                    systemImage: "text.line.first.and.arrowtriangle.forward")
            }
        }

        private func songs(ofAlbum album: BaseItemDto) async -> [BaseItemDto] {
            guard let id = album.id else { return [] }
            if musicIsOffline, let downloads { return downloads.offlineSongs(ofAlbum: id) }
            return (try? await library?.tracks(ofAlbum: id)) ?? []
        }

        private func songs(ofPlaylist playlist: BaseItemDto) async -> [BaseItemDto] {
            guard let id = playlist.id else { return [] }
            if musicIsOffline, let downloads { return downloads.savedSongs(of: id) ?? [] }
            return (try? await library?.playlistSongs(id)) ?? []
        }
    }

#endif
