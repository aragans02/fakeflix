import CoreSpotlight
import SerafinCore
import SerafinDesign
import SerafinPlayback
import SwiftUI

/// The root of Fakeflix's interface: the connect flow until someone signs in, then the tabs, browsing as the
/// current account.
public struct RootView: View {
    @Environment(AppSession.self) private var session
    @Environment(AppLock.self) private var lock: AppLock?
    @Environment(AppRequests.self) private var requests: AppRequests?
    @AppStorage(Accent.storageKey) private var accent = Accent.standard
    @AppStorage(Accent.everywhereKey) private var themeEverywhere = true
    @AppStorage(Accent.backgroundsKey) private var themeBackgrounds = true
    @State private var musicFavourites = MusicFavourites()

    /// Creates the root view. It expects the app's ``AppSession`` in the environment.
    public init() {}

    public var body: some View {
        Group {
            switch session.state {
            case .loading:
                Color.background
                    .ignoresSafeArea()
            case .signedOut:
                ConnectFlow()
            case .signedIn(let account):
                if let library = session.library {
                    let media = LiveMediaSource(library: library, downloads: session.downloads)
                    MainTabs(
                        engine: session.player, media: media, artwork: session.artwork, downloads: session.downloads,
                        serverID: account.server.id
                    )
                    .environment(\.media, media)
                    .environment(\.artwork, session.artwork)
                    .environment(\.audioLibrary, library)
                    .environment(session.audio)
                    .environment(session.audioDownloads)
                    .environment(musicFavourites)
                    .environment(session.downloads)
                    .environment(
                        \.signInEnded,
                        SignInEndedAction(account: account.key) { [session] in
                            Task { try? await session.signOut(account.key) }
                        }
                    )
                    // Another account starts on fresh tabs rather than the last account's screens.
                    .id(account.key)
                }
            }
        }
        // The accent chosen in Settings, for system controls and for the controls that set their own tint.
        .tint(accent.color)
        .environment(\.accent, accent.color)
        .environment(\.themeEverywhere, themeEverywhere)
        .environment(\.themeBackgrounds, themeBackgrounds)
        // No scroll bar anywhere, in any direction. Sheets don't take this from here, so each sets it too.
        .scrollIndicators(.never)
        .modifier(AddressCheck())
        .modifier(BackgroundWarming())
        .modifier(JamUpkeep())
        .modifier(CarFavourites(favourites: musicFavourites))
        .appLock(lock)
        .openingIntro(unless: { [session] in session.audio?.isPlaying == true })
        // Here rather than on the tabs, so a result tapped while the app is still starting isn't lost.
        .onContinueUserActivity(CSSearchableItemActionType) { activity in
            if let id = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String {
                requests?.send(.show(itemID: id))
            }
        }
        .task(id: SpotlightTrigger(state: session.state, isLockOn: lock?.isEnabled ?? false), priority: .background) {
            await updateSpotlight()
        }
    }

    /// Writes the signed-in library to Spotlight, or empties it when no one is signed in or the lock is on, since
    /// Spotlight would show the library to whoever holds the device.
    private func updateSpotlight() async {
        guard let spotlight = session.spotlight else { return }
        switch session.state {
        case .loading:
            return
        case .signedOut:
            await spotlight.removeAll()
        case .signedIn(let account):
            guard lock?.isEnabled != true else {
                await spotlight.removeAll()
                return
            }
            // Another account's titles go now, even when this account's pass waits for a later launch.
            await spotlight.removeEntries(notOwnedBy: account.key)
            guard let library = session.library else { return }
            // Home's own requests go first.
            try? await Task.sleep(for: .seconds(10))
            guard !Task.isCancelled else { return }
            // The whole library can wait for a later launch while the device is saving power or data.
            guard !ProcessInfo.processInfo.isLowPowerModeEnabled, !NetworkWatcher.shared.isConstrained else { return }
            let artwork = session.artwork
            await spotlight.update(account: account.key, media: LiveMediaSource(library: library)) { item in
                await PosterThumbnail.jpeg(of: item, from: artwork)
            }
        }
    }
}

/// Lets the car's Now Playing screen show whether the song is a favourite, and change it.
private struct CarFavourites: ViewModifier {
    let favourites: MusicFavourites
    @Environment(AppSession.self) private var session

    func body(content: Content) -> some View {
        content
            .onChange(of: session.audio.map(ObjectIdentifier.init), initial: true) { connect(session) }
            .onChange(of: favourites.isFavourite(session.audio?.current)) { session.audio?.favouritesChanged() }
    }

    /// Gives a new player its like button. The player belongs to the session, so it holds the session weakly.
    private func connect(_ session: AppSession) {
        guard let audio = session.audio else { return }
        audio.favouriteTitle = String(
            localized: "Favourite", bundle: .module, comment: "Button that makes a song a favourite.")
        audio.isFavourite = { [favourites] in favourites.isFavourite($0) }
        audio.toggleFavourite = { [favourites, weak session] song in
            favourites.toggle(song, library: session?.library)
        }
    }
}

/// What decides what Spotlight holds.
private struct SpotlightTrigger: Equatable {
    let state: AppSession.State
    let isLockOn: Bool
}

/// Moves the current account's server to the address it answers best at whenever that may have changed: once the
/// account is chosen, when the device joins or leaves a network, when Fakeflix comes back to the foreground, and when
/// the player stops, since a move waits until it does.
private struct AddressCheck: ViewModifier {
    @Environment(AppSession.self) private var session
    @Environment(\.scenePhase) private var scenePhase
    private let network = NetworkWatcher.shared

    @State private var lastUnreachableCheck = Date.distantPast

    func body(content: Content) -> some View {
        content.task(id: trigger) {
            guard let trigger, trigger.isActive, trigger.connection.isOnline, trigger.isPlayerIdle else { return }
            // A network the device has just joined can take a moment to carry anything.
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            await session.checkAddress(
                prefersLocal: trigger.connection.prefersLocalAddresses,
                network: trigger.connection.fingerprint.isEmpty ? nil : trigger.connection.fingerprint)
        }
        // A request to the home address that can't get through means the device has left home, even before the
        // network says so: look again at once, but not more than every ten seconds.
        .onReceive(NotificationCenter.default.publisher(for: RequestLog.homeAddressUnreachable)) { _ in
            guard let trigger, trigger.isActive, trigger.isPlayerIdle,
                Date().timeIntervalSince(lastUnreachableCheck) > 10
            else { return }
            lastUnreachableCheck = Date()
            Task {
                await session.checkAddress(
                    prefersLocal: trigger.connection.prefersLocalAddresses,
                    network: trigger.connection.fingerprint.isEmpty ? nil : trigger.connection.fingerprint)
            }
        }
        .onChange(of: session.account?.server.url, initial: true) { _, url in
            NetworkConditions.shared.serverAddress(url)
        }
        .onChange(of: session.isPlayerIdle, initial: true) { _, idle in
            NetworkConditions.shared.streamingVideo(!idle)
        }
    }

    /// What starts a check, or nil when no account's server has more than one address.
    private var trigger: Trigger? {
        guard let server = session.account?.server, server.addresses.count > 1 else { return nil }
        return Trigger(
            serverID: server.id, addresses: server.addresses, connection: network.connection,
            isActive: scenePhase == .active, isPlayerIdle: session.isPlayerIdle)
    }

    private struct Trigger: Equatable {
        let serverID: String
        let addresses: [URL]
        let connection: NetworkWatcher.Connection
        let isActive: Bool
        let isPlayerIdle: Bool
    }
}

/// Ends a Jam when another account is signed in, and checks its connection when the app opens or the network changes.
private struct JamUpkeep: ViewModifier {
    @Environment(AppSession.self) private var session
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        #if os(iOS)
            content
                .onChange(of: session.account?.key) { _, key in Jam.shared.accountChanged(to: key) }
                .onChange(of: scenePhase) { _, phase in if phase == .active { Jam.shared.check() } }
                .onChange(of: NetworkWatcher.shared.connection) { Jam.shared.check() }
        #else
            content
        #endif
    }
}

/// Home, Library and Search tabs, with a sidebar on iPad. Settings opens as a sheet from the profile button on each
/// tab's first screen, as in Apple's media apps.
struct MainTabs: View {
    // Kept for the scene, so the app opens on the tab it was left on after iOS closes it in the background.
    @SceneStorage("selectedTab") private var selection = AppTab.home
    @State private var paths = TabPaths()
    @State private var showsSettings = false
    @State private var settingsPath: [Route] = []
    @State private var searchRequest = SearchRequest()
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(DownloadCenter.self) private var downloads: DownloadCenter?
    @State private var playback: PlaybackCoordinator
    @State private var actions: MediaActions
    @Namespace private var playerZoom
    /// What the tabs were made with, which playback takes again when the account's server moves to another address.
    private let engine: PlayerEngine?
    private let media: any MediaSource
    private let artwork: Artwork?

    /// Creates the tabs.
    ///
    /// - Parameters:
    ///   - engine: The account's player engine, or nil to pretend to play.
    ///   - media: The library, which playback refreshes when it stops.
    ///   - artwork: Loads the artwork the Lock Screen shows.
    ///   - downloads: The account's downloads, whose copies play instead of streams.
    ///   - serverID: The account's server, whose streaming caps apply.
    init(
        engine: PlayerEngine? = nil,
        media: any MediaSource = SampleMediaSource(),
        artwork: Artwork? = nil,
        downloads: DownloadCenter? = nil,
        serverID: String? = nil
    ) {
        self.engine = engine
        self.media = media
        self.artwork = artwork
        let actions = MediaActions()
        _actions = State(initialValue: actions)
        _playback = State(
            initialValue: PlaybackCoordinator(
                engine: engine, media: media, actions: actions, artwork: artwork, downloads: downloads,
                serverID: serverID)
        )
    }

    var body: some View {
        TabView(selection: $selection) {
            Tab(
                String(localized: "Home", bundle: .module, comment: "Title of the home tab."),
                systemImage: "house",
                value: AppTab.home
            ) {
                TabStack(path: $paths.home) { HomeView() }
            }
            Tab(
                String(localized: "Library", bundle: .module, comment: "Title of the library tab."),
                systemImage: "square.grid.2x2",
                value: AppTab.library
            ) {
                TabStack(path: $paths.library) { LibrariesView().themeBackground() }
            }
            #if os(iOS)
                Tab(
                    String(localized: "Music", bundle: .module, comment: "Title of the music tab."),
                    systemImage: "music.note",
                    value: AppTab.music
                ) {
                    MusicTab()
                }
                Tab(
                    String(localized: "Books", bundle: .module, comment: "Title of the books tab."),
                    systemImage: "headphones",
                    value: AppTab.books
                ) {
                    BooksTab()
                }
            #endif
            Tab(value: AppTab.search, role: .search) {
                TabStack(path: $paths.search) { SearchView().themeBackground() }
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        // On iPhone the search tab sits apart at the end of the tab bar and, chosen, becomes the system's search field
        // at the bottom of the screen. On iPad the search screen keeps its field under its title.
        .tabViewSearchActivation(sizeClass == .regular ? .automatic : .searchTabSelection)
        // Home's hero and every detail screen's are a share of the screen, measured here, outside the tabs, where the
        // tab bar doesn't reach: they match, and keep their size whatever the tab bar does.
        .heroScreen()
        .background {
            TabShortcuts(selection: $selection, searchRequest: $searchRequest, showsSettings: $showsSettings)
        }
        .sheet(isPresented: $showsSettings) {
            SettingsSheet(path: $settingsPath)
        }
        .environment(
            \.showSettings, ShowSettingsAction { [showsSettings = $showsSettings] in showsSettings.wrappedValue = true }
        )
        .modifier(
            OutsideRequests(
                selection: $selection, paths: $paths, searchRequest: $searchRequest, showsSettings: $showsSettings,
                playback: playback, actions: actions)
        )
        .environment(\.searchRequest, searchRequest)
        .modifier(TabChrome(playback: playback, playerZoom: playerZoom))
        .modifier(AudioChrome(playback: playback))
        // Go to Album or Artist, from the player or a song's menu, opens in the Music tab.
        .onChange(of: AudioNavigator.shared.requests) { selection = .music }
        .environment(\.playerZoomNamespace, playerZoom)
        .environment(playback)
        .environment(actions)
        // One place for the tap that confirms Mark as Watched and Favourite, from a detail screen or a card's menu.
        .sensoryFeedback(trigger: actions.confirmation) { _, confirmation in confirmation?.feedback }
        .onChange(of: actions.confirmation) { _, confirmation in
            if let confirmation {
                AccessibilityNotification.Announcement(confirmation.announcement).post()
            }
        }
        .alert(
            actions.failure?.title ?? "",
            isPresented: Binding(get: { actions.failure != nil }, set: { if !$0 { actions.failure = nil } })
        ) {
            Button(String(localized: "OK", bundle: .module, comment: "Button that closes an alert.")) {}
        } message: {
            Text(actions.failure?.message ?? "")
        }
        .modifier(DownloadFailureAlert(downloads: downloads))
        .modifier(DownloadProgressSync(downloads: downloads, actions: actions))
        // The account's server moved to another address, or the account signed in again: playback goes through the
        // new engine, and the screens ask the server again, which also brings back any that failed before.
        .onChange(of: engine.map { ObjectIdentifier($0) }) {
            playback.reconnect(engine: engine, media: media, artwork: artwork, downloads: downloads)
            actions.reload()
        }
    }
}

/// Sends the server the progress made with downloads when it may answer again: when the device joins a network, and
/// when Fakeflix comes back to the foreground. The screens reload once the server has it. Coming back to the
/// foreground also carries on writing the copies of downloads that arrived while Fakeflix couldn't.
private struct DownloadProgressSync: ViewModifier {
    let downloads: DownloadCenter?
    let actions: MediaActions
    @Environment(\.scenePhase) private var scenePhase
    private let network = NetworkWatcher.shared

    func body(content: Content) -> some View {
        content
            .onChange(of: network.connection) { _, connection in
                if connection.isOnline { sync() }
            }
            .onChange(of: scenePhase) { _, phase in
                guard phase == .active else { return }
                if let downloads {
                    Task { await downloads.prepareArrived() }
                }
                sync()
            }
    }

    private func sync() {
        guard let downloads else { return }
        Task {
            if await downloads.syncPlayback() {
                actions.reload()
            }
        }
    }
}

/// The alert for a download that couldn't start or be deleted.
private struct DownloadFailureAlert: ViewModifier {
    let downloads: DownloadCenter?

    func body(content: Content) -> some View {
        content.alert(
            downloads?.failure?.title ?? "",
            isPresented: Binding(get: { downloads?.failure != nil }, set: { if !$0 { downloads?.failure = nil } })
        ) {
            Button(String(localized: "OK", bundle: .module, comment: "Button that closes an alert.")) {}
        } message: {
            Text(downloads?.failure?.message ?? "")
        }
    }
}

/// Keyboard shortcuts that work anywhere in the tabs: Command-F searches, Command-comma opens Settings, and while
/// something plays, F opens the full-screen player. The player handles its own keys, Space, the arrows and F to leave, so these step aside while it
/// shows.
private struct TabShortcuts: View {
    @Binding var selection: AppTab
    @Binding var searchRequest: SearchRequest
    @Binding var showsSettings: Bool
    @Environment(PlaybackCoordinator.self) private var playback

    var body: some View {
        if !playback.isPlayerPresented {
            buttons
        }
    }

    private var buttons: some View {
        Group {
            Button(String(localized: "Search", bundle: .module, comment: "Title of the search tab.")) {
                selection = .search
                searchRequest = SearchRequest(number: searchRequest.number + 1)
            }
            .keyboardShortcut("f", modifiers: .command)
            .accessibilityHidden(true)
            Button(String(localized: "Settings", bundle: .module, comment: "Title of the settings screen.")) {
                showsSettings = true
            }
            .keyboardShortcut(",", modifiers: .command)
            .accessibilityHidden(true)
            if playback.nowPlaying != nil {
                Button(
                    String(
                        localized: "Show Player", bundle: .module,
                        comment: "Keyboard shortcut that opens the full-screen player.")
                ) {
                    playback.showPlayer()
                }
                .keyboardShortcut("f", modifiers: [])
                .accessibilityHidden(true)
            }
        }
        // The buttons exist only for their shortcuts, which still show in the iPad's keyboard shortcut list. With no
        // size they're nothing VoiceOver or a finger can land on.
        .frame(width: 0, height: 0)
        .clipped()
        .opacity(0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The app's tabs.
enum AppTab: String, Hashable {
    case home
    case library
    case music
    case books
    case search
}

/// The screens pushed onto each tab, kept together so Siri and Spotlight can push onto them.
struct TabPaths: Equatable {
    var home: [Route] = []
    var library: [Route] = []
    var search: [Route] = []

    subscript(tab: AppTab) -> [Route] {
        get {
            switch tab {
            case .home: home
            case .library: library
            case .search: search
            // The audio tabs keep their own screens; a page asked for there opens on Home.
            case .music, .books: []
            }
        }
        set {
            switch tab {
            case .home: home = newValue
            case .library: library = newValue
            case .search: search = newValue
            case .music, .books: break
            }
        }
    }

    /// Pushes an item's page onto the tab showing, unless it's already on top.
    ///
    /// - Returns: The tab to show.
    mutating func show(_ id: String, from tab: AppTab) -> AppTab {
        let tab = tab == .music || tab == .books ? AppTab.home : tab
        if self[tab].last != .item(id: id) {
            self[tab].append(.item(id: id))
        }
        return tab
    }
}

/// Does what Siri, Shortcuts and Spotlight ask, once the tabs show and the app lock is down.
private struct OutsideRequests: ViewModifier {
    @Binding var selection: AppTab
    @Binding var paths: TabPaths
    @Binding var searchRequest: SearchRequest
    @Binding var showsSettings: Bool
    let playback: PlaybackCoordinator
    let actions: MediaActions
    @Environment(AppRequests.self) private var requests: AppRequests?
    @Environment(AppLock.self) private var lock: AppLock?
    @Environment(\.media) private var media
    @Environment(\.audioLibrary) private var library

    func body(content: Content) -> some View {
        content
            .onChange(of: Gate(request: requests?.pending, isOpen: lock?.isOpen ?? true), initial: true) { _, gate in
                guard gate.isOpen, let request = requests?.take() else { return }
                handle(request)
            }
    }

    /// What decides whether a request can go ahead.
    private struct Gate: Equatable {
        let request: AppRequests.Request?
        /// Whether the app lock lets it, which it doesn't until the owner unlocks.
        let isOpen: Bool
    }

    private func handle(_ request: AppRequests.Request) {
        switch request {
        case .show(let id):
            putPlayerAway()
            selection = paths.show(id, from: selection)
        case .play(let id):
            // The player can't cover Settings while Settings is up.
            showsSettings = false
            Task { await play(id) }
        case .playFromStart(let id):
            showsSettings = false
            Task { await play(id, from: .beginning) }
        case .nextEpisode:
            playback.playNext()
        case .open(let section):
            putPlayerAway()
            open(section)
        case .openMusic(let id):
            putPlayerAway()
            Task { await openMusic(id) }
        case .openBook(let id):
            putPlayerAway()
            Task { await openBook(id) }
        case .search(let term):
            putPlayerAway()
            selection = .search
            // Without a term, as from the Search shortcut, the field waits for one.
            let term = term.trimmingCharacters(in: .whitespacesAndNewlines)
            searchRequest = SearchRequest(number: searchRequest.number + 1, term: term.isEmpty ? nil : term)
        }
    }

    /// Closes Settings and puts the full-screen player away, as its minimize button does, so a page or results shown
    /// for a request don't go unseen under them.
    private func putPlayerAway() {
        showsSettings = false
        if playback.isPlayerPresented {
            playback.dismissPlayer()
        }
    }

    /// Shows a tab, or one of its lists.
    private func open(_ section: AppSection) {
        switch section {
        case .home:
            paths.home = []
            selection = .home
        case .library:
            paths.library = []
            selection = .library
        case .favourites: push(.shortcut(.favourites), on: .library)
        case .unwatched: push(.shortcut(.unwatched), on: .library)
        case .downloads: push(.downloads, on: .library)
        case .settings: showsSettings = true
        case .search:
            selection = .search
            searchRequest = SearchRequest(number: searchRequest.number + 1)
        case .music: selection = .music
        case .books: selection = .books
        case .playlists: AudioNavigator.shared.open(.musicSection(.playlists))
        case .albums: AudioNavigator.shared.open(.musicSection(.albums))
        case .artists: AudioNavigator.shared.open(.musicSection(.artists))
        case .songs: AudioNavigator.shared.open(.musicSection(.songs))
        case .genres: AudioNavigator.shared.open(.musicSection(.genres))
        case .favouriteSongs: AudioNavigator.shared.open(.musicSection(.favourites))
        }
    }

    private func push(_ route: Route, on tab: AppTab) {
        if paths[tab].last != route { paths[tab].append(route) }
        selection = tab
    }

    /// Shows an album's, artist's or playlist's page, or the page of the album a song is on, in the Music tab.
    private func openMusic(_ id: String) async {
        guard let library else { return }
        do {
            guard let item = try await library.musicItems(ids: [id]).first else { return selection = .music }
            let route: AudioRoute? =
                switch item.type {
                case .musicAlbum: .album(item)
                case .musicArtist: .artist(item)
                case .playlist: .playlist(item)
                default: .album(of: item)
                }
            if let route { AudioNavigator.shared.open(route) } else { selection = .music }
        } catch {
            actions.failure = UserMessage(error)
        }
    }

    /// Shows an audiobook's page in the Books tab.
    private func openBook(_ id: String) async {
        selection = .books
        guard let library else { return }
        do {
            for view in try await library.audioViews(.books) {
                if let book = try await library.audiobooks(in: view.id).first(where: { $0.id == id }) {
                    return AudioNavigator.shared.open(book)
                }
            }
        } catch {
            actions.failure = UserMessage(error)
        }
    }

    /// Plays a movie or episode where the user left off, or a show's next episode. Anything else opens its page. A
    /// downloaded movie or episode plays from its download when the server can't be reached.
    private func play(_ id: String, from start: PlaybackCoordinator.Start = .resume) async {
        do {
            let details = try await media.details(of: id)
            guard let playable = details.playable else {
                selection = paths.show(id, from: selection)
                return
            }
            playback.play(playable, from: start)
        } catch {
            if let playable = await media.savedDetails(of: id)?.playable {
                playback.play(playable, from: start)
            } else {
                actions.failure = UserMessage(error)
            }
        }
    }
}

/// Settings as a sheet, with its own navigation for adding servers and the screens it opens, and Done to close it.
private struct SettingsSheet: View {
    @Binding var path: [Route]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        TabStack(path: $path) {
            SettingsView()
                .toolbar {
                    // A plain glass circle with an xmark: Settings saves as it goes, so there's nothing to confirm.
                    ToolbarItem(placement: .primaryAction) {
                        Button(role: .close) { dismiss() }
                            // The label's own colour, not the accent: a plain close button, as iOS draws them.
                            .tint(.primary)
                    }
                }
        }
        .scrollIndicators(.never)
        .presentationDetents([.large])
    }
}

/// The tab bar's behaviour: the tab bar minimizes on scroll, and the full-screen player covers everything. There's no
/// mini player for video: put away while it plays, a video carries on in Picture in Picture. On iPad the tab bar can
/// open into a sidebar.
private struct TabChrome: ViewModifier {
    @Bindable var playback: PlaybackCoordinator
    let playerZoom: Namespace.ID

    func body(content: Content) -> some View {
        #if os(iOS)
            content
                .tabBarMinimizeBehavior(.onScrollDown)
                // The player screen ends a video itself, offering an episode's next one. Away, as in Picture in Picture,
                // the end comes here.
                .onChange(of: playback.engine?.state) { _, state in
                    if state == .ended, !playback.isPlayerPresented {
                        playback.endedWithoutThePlayer()
                    }
                }
                .fullScreenCover(isPresented: $playback.isPlayerPresented) {
                    PlayerView()
                        .environment(playback)
                        // The player grows out of the control that opened it and shrinks back into it. Without one,
                        // as from a card's menu or coming back from Picture in Picture, it slides up as usual.
                        .modifier(PlayerZoom(source: playback.zoomSource, namespace: playerZoom))
                        // The player's own swipe down turns iPhone upright before closing; the zoom's built-in
                        // swipe would shrink it over a sideways screen.
                        .interactiveDismissDisabled()
                }
        #else
            content
                .sheet(isPresented: $playback.isPlayerPresented) {
                    PlayerView()
                        .environment(playback)
                }
        #endif
    }
}

/// The audio mini player above the tab bar while music or a book plays, the full audio player it opens, and the
/// pause when a video starts.
private struct AudioChrome: ViewModifier {
    let playback: PlaybackCoordinator
    @Environment(AudioEngine.self) private var audio: AudioEngine?
    @State private var showsPlayer = false

    func body(content: Content) -> some View {
        #if os(iOS)
            content
                .tabViewBottomAccessory(isEnabled: audio?.isActive == true) {
                    if let audio {
                        AudioMiniPlayer(audio: audio, showsPlayer: $showsPlayer)
                    }
                }
                .sheet(isPresented: $showsPlayer) {
                    if let audio {
                        AudioPlayerView(audio: audio)
                            .presentationDragIndicator(.hidden)
                    }
                }
                // Music and books pause for a video, which takes the audio over.
                .onChange(of: playback.isPlayerPresented) { _, presented in
                    if presented { audio?.pause() }
                }
                // A book may keep the screen on while it plays, as chosen in Settings.
                .onChange(of: audio?.isPlaying == true && audio?.kind == .audiobook, initial: true) { _, bookPlaying in
                    UIApplication.shared.isIdleTimerDisabled = bookPlaying && BookPreferences.keepAwake
                }
        #else
            content
        #endif
    }
}

#if os(iOS)
    /// Zooms the full-screen player out of the control with ID `source`, or leaves the standard slide up when there's
    /// none: asked to zoom from a control that isn't there, UIKit falls back to another transition and logs an error.
    private struct PlayerZoom: ViewModifier {
        let source: String?
        let namespace: Namespace.ID

        func body(content: Content) -> some View {
            if let source {
                content.navigationTransition(.zoom(sourceID: source, in: namespace))
            } else {
                content
            }
        }
    }
#endif

#if DEBUG
    #Preview("Light") {
        MainTabs()
    }

    #Preview("Dark") {
        MainTabs()
            .preferredColorScheme(.dark)
    }

    #Preview("Largest text") {
        MainTabs()
            .dynamicTypeSize(.accessibility5)
    }

    #Preview("Signed out") {
        RootView()
            .environment(AppSession.preview())
    }
#endif
