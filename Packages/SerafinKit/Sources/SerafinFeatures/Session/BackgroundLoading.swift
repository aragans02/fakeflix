import JellyfinAPI
import Network
import SerafinCore
import SwiftUI
import Synchronization

extension AppSession {
    /// Loads what each tab opens with, and its pictures, into the caches while nothing else needs the connection, so
    /// every tab opens straight away, at home or out. Each piece waits its turn in the background lane and gives way to
    /// anything the user opens meanwhile; pieces done in the last half hour are skipped.
    ///
    /// Back home, pictures loaded at the lower quality used while out are loaded again sharply.
    ///
    /// - Parameter all: Whether to load everything now, ignoring when each piece last ran, as for the system's
    ///   background refresh.
    public func warmCaches(all: Bool = false) async {
        guard let library, let artwork else { return }
        let scheduler = LoadScheduler.shared
        let cooldown: Duration = all ? .zero : .seconds(1800)
        let lane: LoadScheduler.Lane = all ? .now : .later

        // Home: Continue Watching, Next Up and each library's newest.
        await scheduler.run(lane, key: "warm-home", cooldown: cooldown) {
            guard let home = try? await library.home() else { return }
            await artwork.prefetch(.watching, of: home.resume + home.nextUp, limit: 30)
            await artwork.prefetch(.poster, of: home.latest.values.flatMap { $0.prefix(15) }, limit: 90)
            // The details of what's likely to be opened next, in one request, on Wi-Fi.
            if NetworkConditions.shared.kind != .mobile {
                let ids = (home.resume.prefix(8) + home.nextUp.prefix(8)).compactMap(\.id)
                await library.prefetchItems(ids: ids)
            }
        }

        // Music: the first screen's rows, the lists behind it and their covers.
        await scheduler.run(lane, key: "warm-music", cooldown: cooldown) {
            for view in (try? await library.audioViews(.music)) ?? [] {
                let id = view.id
                async let played = try? library.recentlyPlayedAlbums(in: id)
                async let added = try? library.recentlyAddedAlbums(in: id)
                async let songs = try? library.mixSongs(in: id)
                let covers = (await played ?? []) + (await added ?? [])
                _ = await songs
                await artwork.prefetch(.poster, of: covers, limit: 40)
            }
            if let playlists = try? await library.musicPlaylists() {
                await artwork.prefetch(.poster, of: playlists, limit: 30)
            }
        }
        await scheduler.run(lane, key: "warm-music-lists", cooldown: cooldown) {
            for view in (try? await library.audioViews(.music)) ?? [] {
                _ = try? await library.albums(in: view.id)
                _ = try? await library.artists(in: view.id)
            }
        }

        // Books: the list and series, and the covers.
        await scheduler.run(lane, key: "warm-books", cooldown: cooldown) {
            var covers: [BaseItemDto] = []
            for view in (try? await library.audioViews(.books)) ?? [] {
                covers += ((try? await library.audiobooks(in: view.id)) ?? []).map(\.first)
            }
            _ = try? await library.bookPlaylists()
            await artwork.prefetch(.poster, of: covers, limit: 120)
        }

        // Everything, at home: every list in full and every cover, so the whole library opens at once when out.
        if NetworkConditions.shared.isHome, !NetworkConditions.shared.isConstrained {
            await scheduler.run(lane, key: "warm-everything", cooldown: all ? .zero : .seconds(12 * 3600)) {
                await self.warmWholeLibrary(library: library, artwork: artwork)
            }
        }

        // Sharper pictures, once back home.
        if NetworkConditions.shared.isHome {
            await scheduler.run(lane, key: "upgrade-pictures", cooldown: all ? .zero : .seconds(600)) {
                await artwork.upgradePictures(limit: 80)
            }
        }
    }
}

extension AppSession {
    /// Loads every list the Music, Books and library screens show, in full, and every cover in them. Covers already
    /// kept aren't loaded again, so after the first time this only fetches what's new. Stops as soon as the device
    /// leaves home.
    fileprivate func warmWholeLibrary(library: LibraryRepository, artwork: Artwork) async {
        let conditions = NetworkConditions.shared
        func stillHome() -> Bool {
            conditions.isHome && !conditions.isConstrained && !Task.isCancelled
                && !PlaybackActivity.shared.isVideoPlaying
        }

        for view in (try? await library.audioViews(.music)) ?? [] {
            guard stillHome() else { return }
            let albums = (try? await library.albums(in: view.id)) ?? []
            let artists = (try? await library.artists(in: view.id)) ?? []
            _ = try? await library.songs(in: view.id)
            await artwork.prefetch(.poster, of: albums, limit: albums.count)
            guard stillHome() else { return }
            await artwork.prefetch(.poster, of: artists, limit: artists.count)
        }
        if stillHome(), let playlists = try? await library.musicPlaylists() {
            await artwork.prefetch(.poster, of: playlists, limit: playlists.count)
        }
        for view in (try? await library.audioViews(.books)) ?? [] {
            guard stillHome() else { return }
            let covers = ((try? await library.audiobooks(in: view.id)) ?? []).map(\.first)
            await artwork.prefetch(.poster, of: covers, limit: covers.count)
        }

        // Movies and shows: each library's grid, page by page as the grid asks for it, and the posters.
        let media = LiveMediaSource(library: library)
        let pageSize = LibraryModel.pageSize
        for mediaLibrary in (try? await media.libraries()) ?? [] {
            var start = 0
            while stillHome() {
                guard
                    let page = try? await media.page(
                        of: .library(mediaLibrary), options: GridOptions(), start: start, limit: pageSize)
                else { break }
                let sources = page.items.compactMap { $0?.source }
                await artwork.prefetch(.poster, of: sources, limit: sources.count)
                start += pageSize
                if page.items.isEmpty || start >= page.total { break }
            }
        }
    }
}

/// Starts ``AppSession/warmCaches(all:)`` when the app comes to the foreground, when the device joins another network
/// and when the server moves address, so the caches fill whenever there's room.
struct BackgroundWarming: ViewModifier {
    @Environment(AppSession.self) private var session
    @Environment(\.scenePhase) private var scenePhase
    private let network = NetworkWatcher.shared

    func body(content: Content) -> some View {
        content.task(id: Trigger(active: scenePhase == .active, connection: network.connection,
                                 address: session.account?.server.url)) {
            guard scenePhase == .active, session.account != nil else { return }
            // Screens opening now load first; the warming waits its turn anyway, but needn't start straight away.
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            await session.warmCaches()
            #if os(iOS)
                await session.runSmartDownloads()
            #endif
        }
    }

    private struct Trigger: Equatable {
        let active: Bool
        let connection: NetworkWatcher.Connection
        let address: URL?
    }
}

extension AppSession {
    /// The identifier of the system's background refresh, which the app's Info.plist lists.
    public static let backgroundRefreshIdentifier = "app.getserafin.serafin.refresh"

    /// What the system's background refresh does: on Wi-Fi without Low Data Mode, loads every tab's first screen and
    /// its pictures, so the app opens with today's lists even out of the house.
    public func backgroundRefresh() async {
        await load()
        guard await Self.isOnUnmeteredNetwork() else { return }
        NetworkConditions.shared.update(isOnline: true, isExpensive: false, isConstrained: false)
        await warmCaches(all: true)
    }

    /// Whether the device is on a network that doesn't cost by the byte and isn't saving data, asked of the system.
    private static func isOnUnmeteredNetwork() async -> Bool {
        let monitor = NWPathMonitor()
        let path: NWPath? = await withCheckedContinuation { continuation in
            let answered = Mutex(false)
            monitor.pathUpdateHandler = { path in
                guard answered.withLock({ was in defer { was = true }; return !was }) else { return }
                continuation.resume(returning: path)
            }
            monitor.start(queue: .global(qos: .utility))
            DispatchQueue.global().asyncAfter(deadline: .now() + 3) {
                guard answered.withLock({ was in defer { was = true }; return !was }) else { return }
                continuation.resume(returning: nil)
            }
        }
        monitor.cancel()
        guard let path else { return false }
        return path.status == .satisfied && !path.isExpensive && !path.isConstrained
    }
}
