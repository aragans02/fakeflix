import JellyfinAPI
import SerafinCore
import SerafinPlayback
import SwiftUI

// What the music screens show with no connection: the same screens, made from the downloaded songs.
#if os(iOS)

    /// Whether the device has no connection, when the music screens show only what's downloaded.
    @MainActor var musicIsOffline: Bool { !NetworkWatcher.shared.connection.isOnline }

    extension View {
        /// Runs `action` when the device gains or loses its connection, so a screen can swap between the server's
        /// content and what's downloaded.
        func onConnectionChange(_ action: @escaping @MainActor () async -> Void) -> some View {
            onChange(of: NetworkWatcher.shared.connection.isOnline) { Task { await action() } }
        }
    }

    extension AudioDownloads {
        /// The albums with downloaded songs, newest download first, made from what was saved with the songs.
        var offlineAlbums: [BaseItemDto] {
            var order: [String] = []
            var albums: [String: BaseItemDto] = [:]
            for song in songs {
                guard let id = song.albumID, albums[id] == nil else { continue }
                order.append(id)
                if let saved = collections[id]?.item {
                    albums[id] = saved
                } else {
                    var album = BaseItemDto(id: id, name: song.album ?? "", type: .musicAlbum)
                    album.albumID = id
                    album.albumPrimaryImageTag = song.albumPrimaryImageTag
                    album.albumArtist = song.albumArtist
                    album.albumArtists = song.albumArtists
                    album.productionYear = song.productionYear
                    albums[id] = album
                }
            }
            return order.compactMap { albums[$0] }
        }

        /// An album's downloaded songs, in disc and track order.
        func offlineSongs(ofAlbum albumID: String?) -> [BaseItemDto] {
            if let saved = savedSongs(of: albumID), !saved.isEmpty { return saved }
            return songs.filter { $0.albumID == albumID }.sorted {
                ($0.parentIndexNumber ?? 1, $0.indexNumber ?? 0) < ($1.parentIndexNumber ?? 1, $1.indexNumber ?? 0)
            }
        }

        /// The artists of the downloaded songs, by name.
        var offlineArtists: [BaseItemDto] {
            var artists: [String: BaseItemDto] = [:]
            for song in songs {
                guard let id = MixMaker.artistID(of: song), artists[id] == nil else { continue }
                artists[id] = BaseItemDto(id: id, name: MixMaker.artistName(of: song) ?? "", type: .musicArtist)
            }
            return artists.values.sorted { ($0.name ?? "").localizedStandardCompare($1.name ?? "") == .orderedAscending }
        }

        /// An artist's downloaded albums.
        func offlineAlbums(ofArtist artistID: String?) -> [BaseItemDto] {
            guard let artistID else { return [] }
            let ids = Set(songs.filter { MixMaker.song($0, isBy: artistID) }.compactMap(\.albumID))
            return offlineAlbums.filter { $0.id.map(ids.contains) ?? false }
        }

        /// An artist's downloaded songs.
        func offlineSongs(ofArtist artistID: String?) -> [BaseItemDto] {
            guard let artistID else { return [] }
            return songs.filter { MixMaker.song($0, isBy: artistID) }
        }

        /// The downloaded playlists.
        var offlinePlaylists: [BaseItemDto] { savedPlaylists.map(\.playlist) }

        /// The downloaded songs among `songs`, in their order.
        func onlyDownloaded(_ songs: [BaseItemDto]) -> [BaseItemDto] {
            songs.filter { isDownloaded($0.id) }
        }
    }
#endif
