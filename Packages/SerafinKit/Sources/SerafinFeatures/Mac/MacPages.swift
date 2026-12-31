#if targetEnvironment(macCatalyst)
    import JellyfinAPI
    import SerafinCore
    import SerafinDesign
    import SwiftUI

    /// A page the menu at the top of the Mac's window opens.
    enum MacPage: Hashable {
        case tab(AppTab)
        case library(MediaLibrary)
        case collections
        case favourites
        /// The Music page's playlists.
        case playlists
    }

    /// Opens a page from inside another, as Home's library tiles do.
    struct OpenMacPageAction: Sendable {
        let open: @MainActor @Sendable (MacPage) -> Void

        @MainActor func callAsFunction(_ page: MacPage) { open(page) }
    }

    extension EnvironmentValues {
        @Entry var openMacPage = OpenMacPageAction { _ in }
        /// Every library the server has, whatever its kind, for the menu and Home's tiles.
        @Entry var macLibraries: [BaseItemDto] = []
    }

    extension BaseItemDto {
        /// The page a library opens, or the server's web app for a kind Fakeflix has no page for.
        var macPage: MacPage {
            switch collectionType {
            case .music: .tab(.music)
            case .books: .tab(.books)
            case .boxsets: .collections
            case .playlists: .playlists
            case .livetv: .tab(.liveTV)
            default: MediaLibrary(view: self).map(MacPage.library) ?? .tab(.server)
            }
        }
    }

    /// The Mac's pages, under a menu that floats at the top of the window. The last few pages are kept, so going
    /// back to one finds it as it was.
    struct MacPages: View {
        @Binding var selection: AppTab
        @Binding var paths: TabPaths
        @Binding var searchRequest: SearchRequest
        /// The page showing when it isn't one of the app's tabs.
        @State private var shelf: MacPage?
        @State private var visited: [MacPage] = []
        /// The screens pushed onto each page that isn't a tab.
        @State private var shelfPaths: [MacPage: [Route]] = [:]
        @State private var libraries: [BaseItemDto] = []
        @State private var hasLiveTV = false
        @Environment(AppSession.self) private var session
        @Environment(\.openWindow) private var openWindow

        private var page: MacPage { shelf ?? .tab(selection) }

        var body: some View {
            ZStack(alignment: .top) {
                ForEach(visited, id: \.self) { visitedPage in
                    let isShowing = visitedPage == page
                    content(of: visitedPage)
                        .environment(\.isPageShowing, isShowing)
                        .opacity(isShowing ? 1 : 0)
                        .allowsHitTesting(isShowing)
                        .accessibilityHidden(!isShowing)
                        .zIndex(isShowing ? 1 : 0)
                }
                MacMenu(
                    page: page, libraries: libraries, hasLiveTV: hasLiveTV, open: open, openDownloads: openDownloads
                )
                // Level with the window's buttons, above where every page starts.
                .frame(maxHeight: .infinity, alignment: .top)
                .ignoresSafeArea(edges: .top)
                .zIndex(2)
            }
            .background(Color.background)
            .environment(\.openMacPage, OpenMacPageAction { open($0) })
            .environment(\.macLibraries, libraries)
            .onChange(of: page, initial: true) { _, page in
                visit(page)
                MacMemoryLog.page = String(describing: page).prefix(40).description
                MacMemoryLog.start()
            }
            // Asked for from outside, such as Spotlight or a menu command, a tab shows over any other page.
            .onChange(of: selection) { shelf = nil }
            .onChange(of: searchRequest) { shelf = nil }
            .onChange(of: paths) { shelf = nil }
            .task(id: session.account?.key) { await load() }
            .background { MacWindowSetup() }
            .environment(
                \.showSettings,
                ShowSettingsAction { openWindow(id: MacSettingsWindow.id, value: MacSettingsWindow.only) }
            )
            .onAppear {
                MacMenuBar.shared.showSettings = {
                    openWindow(id: MacSettingsWindow.id, value: MacSettingsWindow.only)
                }
                MacMenuBar.shared.open = { open($0) }
                MacMenuBar.shared.goBack = { goBack() }
                MacMenuBar.shared.openDownloads = { openDownloads() }
            }
            .onDisappear { MacMenuBar.shared.clear() }
            .onChange(of: libraries, initial: true) { MacMenuBar.shared.libraries = libraries }
            .onChange(of: hasLiveTV, initial: true) { MacMenuBar.shared.hasLiveTV = hasLiveTV }
            .onChange(of: page, initial: true) { MacMenuBar.shared.page = page }
            .onChange(of: canGoBack, initial: true) { MacMenuBar.shared.canGoBack = canGoBack }
        }

        private var canGoBack: Bool {
            if case .tab(let tab) = page { !paths[tab].isEmpty } else { shelfPaths[page]?.isEmpty == false }
        }

        private func goBack() {
            guard canGoBack else { return }
            if case .tab(let tab) = page {
                paths[tab].removeLast()
            } else {
                shelfPaths[page]?.removeLast()
            }
        }

        private func openDownloads() {
            open(.tab(.home))
            if paths.home.last != .downloads { paths.home.append(.downloads) }
        }

        private func path(of page: MacPage) -> Binding<[Route]> {
            Binding(get: { shelfPaths[page] ?? [] }, set: { shelfPaths[page] = $0 })
        }

        /// How many pages are kept: the one showing and the ones before it.
        private static let keptPages = 4

        /// Notes that `page` is showing, and lets go of the one seen longest ago once there are too many.
        private func visit(_ page: MacPage) {
            visited.removeAll { $0 == page }
            visited.append(page)
            if visited.count > Self.keptPages { visited.removeFirst(visited.count - Self.keptPages) }
        }

        /// Opens a page, or goes back to the first screen of the one already showing.
        private func open(_ page: MacPage) {
            if page == .playlists {
                open(.tab(.music))
                AudioNavigator.shared.open(.musicSection(.playlists))
            } else if case .tab(let tab) = page {
                if self.page == page { paths[tab] = [] }
                shelf = nil
                selection = tab
                if tab == .search { searchRequest = SearchRequest(number: searchRequest.number + 1) }
            } else {
                if self.page == page { shelfPaths[page] = [] }
                shelf = page
            }
        }

        @ViewBuilder private func content(of page: MacPage) -> some View {
            switch page {
            case .library(let library): TabStack(path: path(of: page)) { LibraryView(scope: .library(library)) }
            case .collections: TabStack(path: path(of: page)) { LibraryView(scope: .collections) }
            case .favourites: TabStack(path: path(of: page)) { LibraryView(scope: .shortcut(.favourites)) }
            case .playlists: EmptyView()
            case .tab(let tab):
                switch tab {
                case .home: TabStack(path: $paths.home) { HomeView() }
                case .library: TabStack(path: $paths.library) { LibrariesView().themeBackground() }
                case .music: MacMusicPage()
                case .books: BooksTab()
                case .search: TabStack(path: $paths.search) { SearchView().themeBackground() }
                case .liveTV: LiveTVTab()
                case .syncPlay: SyncPlayTab()
                case .server: MacServerPage()
                }
            }
        }

        private func load() async {
            guard let client = session.client, let userID = session.account?.user.id else { return }
            let views = Paths.getUserViews(parameters: Paths.GetUserViewsParameters(userID: userID))
            if let found = try? await client.send(views).value.items { libraries = found }
            var channels = Paths.GetLiveTvChannelsParameters()
            channels.userID = userID
            channels.limit = 1
            let first = try? await client.send(Paths.getLiveTvChannels(parameters: channels)).value.items
            hasLiveTV = first?.isEmpty == false
        }
    }

    /// The menu: the logo for Home, the server's libraries, then search and everything else. The page showing is in
    /// white, as focus is on Fakeflix for TV. A narrow window drops the names and keeps the symbols.
    private struct MacMenu: View {
        let page: MacPage
        let libraries: [BaseItemDto]
        let hasLiveTV: Bool
        let open: (MacPage) -> Void
        let openDownloads: () -> Void
        @Environment(\.showSettings) private var showSettings
        @Environment(\.colorScheme) private var scheme
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Namespace private var marker
        /// The entry under the pointer.
        @State private var hovered: MacPage?
        @State private var isOverMore = false

        private typealias Entry = MacPageEntry
        private var entries: [Entry] { Entry.all(libraries: libraries, hasLiveTV: hasLiveTV) }

        var body: some View {
            ViewThatFits(in: .horizontal) {
                bar(showsNames: true)
                bar(showsNames: false)
            }
            // Room for a page's back button on one side and its own buttons on the other.
            .padding(.horizontal, 170)
            .padding(.top, 4)
        }

        private func bar(showsNames: Bool) -> some View {
            HStack(spacing: 2) {
                Button {
                    open(.tab(.home))
                } label: {
                    FakeflixLogo(height: 22)
                        .padding(.horizontal, Spacing.small)
                        .frame(height: 34)
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .background { mark(.tab(.home)) }
                .onHover { hover(.tab(.home), $0) }
                .accessibilityLabel(String(localized: "Home", bundle: .module, comment: "Title of the home tab."))
                ForEach(entries) { entry in item(entry, showsName: showsNames) }
                Divider().frame(height: 18).padding(.horizontal, Spacing.xxSmall)
                item(
                    Entry(
                        page: .tab(.search),
                        name: String(localized: "Search", bundle: .module, comment: "Title of the search tab."),
                        symbol: "magnifyingglass"), showsName: false)
                more
                ProfileButton()
            }
            .padding(4)
            .glassEffect(.regular, in: .capsule)
            .fixedSize()
            .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: page)
        }

        private func item(_ entry: Entry, showsName: Bool) -> some View {
            let isShowing = entry.page == page
            return Button {
                open(entry.page)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: isShowing ? filled(entry.symbol) : entry.symbol)
                        .font(.system(size: 14, weight: .medium))
                    if showsName { Text(entry.name).font(.system(size: 14, weight: .medium)) }
                }
                .foregroundStyle(isShowing ? (scheme == .dark ? Color.black : Color.white) : Color.primary)
                .padding(.horizontal, Spacing.small)
                .frame(height: 34)
                .contentShape(.capsule)
            }
            .buttonStyle(.plain)
            .background { mark(entry.page) }
            .onHover { hover(entry.page, $0) }
            .help(entry.name)
            .accessibilityLabel(entry.name)
            .accessibilityAddTraits(isShowing ? .isSelected : [])
        }

        @ViewBuilder private func mark(_ marked: MacPage) -> some View {
            if marked == page {
                Capsule().fill(scheme == .dark ? Color.white : Color.black).matchedGeometryEffect(
                    id: "page", in: marker)
            } else if marked == hovered {
                Capsule().fill(Color.primary.opacity(0.15)).transition(.opacity)
            }
        }

        private func hover(_ page: MacPage, _ isInside: Bool) {
            withAnimation(.easeOut(duration: 0.12)) {
                if isInside {
                    hovered = page
                } else if hovered == page {
                    hovered = nil
                }
            }
        }

        private var more: some View {
            Menu {
                Button {
                    open(.tab(.library))
                } label: {
                    Label(
                        String(
                            localized: "Browse and Genres", bundle: .module,
                            comment: "Menu item that opens the libraries' newest titles and genres."),
                        systemImage: "square.grid.2x2")
                }
                Button(action: openDownloads) { Label(DownloadsView.title, systemImage: "arrow.down.circle") }
                Button {
                    open(.tab(.syncPlay))
                } label: {
                    Label(
                        String(
                            localized: "SyncPlay", bundle: .module, comment: "Title of the tab for watching together."),
                        systemImage: "person.2.wave.2")
                }
                Divider()
                Button {
                    open(.tab(.server))
                } label: {
                    Label(
                        String(
                            localized: "Server", bundle: .module,
                            comment: "Title of the tab with the server's own pages."), systemImage: "server.rack")
                }
                Button {
                    showSettings()
                } label: {
                    Label(
                        String(localized: "Settings", bundle: .module, comment: "Title of the settings screen."),
                        systemImage: "gearshape")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(isUnderMore ? (scheme == .dark ? Color.black : Color.white) : Color.primary)
                    .frame(width: 38, height: 34)
                    .contentShape(.capsule)
            }
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .background {
                if isUnderMore {
                    Capsule().fill(scheme == .dark ? Color.white : Color.black)
                } else if isOverMore {
                    Capsule().fill(Color.primary.opacity(0.15))
                }
            }
            .onHover { isOverMore = $0 }
            .accessibilityLabel(
                String(localized: "More", bundle: .module, comment: "Button that shows more choices."))
        }

        private var isUnderMore: Bool {
            page == .tab(.library) || page == .tab(.syncPlay) || page == .tab(.server)
        }

        private func filled(_ symbol: String) -> String {
            ["film", "tv", "heart", "rectangle.stack", "square.stack"].contains(symbol) ? "\(symbol).fill" : symbol
        }
    }
#endif
