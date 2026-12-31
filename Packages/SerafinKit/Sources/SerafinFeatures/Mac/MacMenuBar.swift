#if targetEnvironment(macCatalyst)
    import JellyfinAPI
    import Observation
    import SerafinCore
    import SerafinDesign
    import SerafinPlayback
    import SwiftUI
    import UIKit

    /// A page as the window's menu and the menu bar list it.
    struct MacPageEntry: Identifiable {
        let page: MacPage
        let name: String
        let symbol: String
        var id: MacPage { page }

        /// The server's libraries, what's watched most first, then live TV.
        static func all(libraries: [BaseItemDto], hasLiveTV: Bool) -> [MacPageEntry] {
            var seen: Set<MacPage> = []
            var entries = libraries.compactMap { library -> MacPageEntry? in
                let page = library.macPage
                // Collections and playlists have a tile on Home, and live TV an entry of its own.
                guard ![.tab(.server), .tab(.liveTV), .collections, .playlists].contains(page),
                    seen.insert(page).inserted
                else { return nil }
                return MacPageEntry(page: page, name: library.name ?? "", symbol: symbol(of: library.collectionType))
            }
            entries.sort { rank($0.page) < rank($1.page) }
            if hasLiveTV {
                entries.append(
                    MacPageEntry(
                        page: .tab(.liveTV),
                        name: String(localized: "Live TV", bundle: .module, comment: "Title of the live TV tab."),
                        symbol: "tv"))
            }
            return entries
        }

        static func rank(_ page: MacPage) -> Int {
            switch page {
            case .library(let library): library.kind.homeOrder
            case .tab(.music): 4
            case .tab(.books): 5
            case .collections: 7
            case .playlists: 8
            default: 6
            }
        }

        static func symbol(of kind: CollectionType?) -> String {
            switch kind {
            case .movies: "film"
            case .tvshows: "tv"
            case .music: "music.note"
            case .books: "headphones"
            case .boxsets: "rectangle.stack"
            case .playlists: "music.note.list"
            case .livetv: "play.tv"
            case .homevideos, .photos: "photo.on.rectangle"
            default: "square.stack"
            }
        }
    }

    /// What the menu bar at the top of the Mac's screen acts on: the pages in the window.
    @Observable @MainActor final class MacMenuBar {
        static let shared = MacMenuBar()

        var libraries: [BaseItemDto] = []
        var hasLiveTV = false
        var canGoBack = false
        /// The page showing.
        var page = MacPage.tab(.home)
        /// Opens a page, or nil while no one is signed in.
        var open: ((MacPage) -> Void)?
        @ObservationIgnored var goBack: () -> Void = {}
        @ObservationIgnored var openDownloads: () -> Void = {}
        @ObservationIgnored var showSettings: () -> Void = {}

        /// Forgets the window, as on signing out.
        func clear() {
            open = nil
            libraries = []
            hasLiveTV = false
            canGoBack = false
        }
    }

    /// Fakeflix's menus in the menu bar, with their keyboard shortcuts.
    public struct MacCommands: Commands {
        private let session: AppSession
        private var bar: MacMenuBar { .shared }

        /// Creates the menus for `session`.
        public init(session: AppSession) { self.session = session }

        public var body: some Commands {
            // There's one window, so nothing to make a new one of.
            CommandGroup(replacing: .newItem) {}
            CommandGroup(replacing: .appSettings) {
                Button(String(localized: "Settings…", bundle: .module, comment: "Item in the Mac's app menu.")) {
                    bar.showSettings()
                }
                .keyboardShortcut(",", modifiers: .command)
                .disabled(bar.open == nil)
            }
            CommandMenu(String(localized: "Go", bundle: .module, comment: "Menu in the Mac's menu bar, of pages.")) {
                Button(String(localized: "Back", bundle: .module, comment: "Item in the Mac's Go menu.")) {
                    bar.goBack()
                }
                .keyboardShortcut("[", modifiers: .command)
                .disabled(!bar.canGoBack)
                Divider()
                Group {
                    Button(String(localized: "Home", bundle: .module, comment: "Title of the home tab.")) {
                        bar.open?(.tab(.home))
                    }
                    .keyboardShortcut("1", modifiers: .command)
                    ForEach(Array(entries.enumerated()), id: \.element.id) { place, entry in
                        Button(entry.name) { bar.open?(entry.page) }
                            .keyboardShortcut(shortcut(at: place))
                    }
                    Divider()
                    Button(String(localized: "Search", bundle: .module, comment: "Title of the search tab.")) {
                        bar.open?(.tab(.search))
                    }
                    .keyboardShortcut("f", modifiers: .command)
                    Button(DownloadsView.title) { bar.openDownloads() }
                    Button(
                        String(
                            localized: "SyncPlay", bundle: .module, comment: "Title of the tab for watching together.")
                    ) { bar.open?(.tab(.syncPlay)) }
                    Button(
                        String(
                            localized: "Server", bundle: .module,
                            comment: "Title of the tab with the server's own pages.")
                    ) { bar.open?(.tab(.server)) }
                }
                .disabled(bar.open == nil)
            }
            CommandMenu(String(localized: "Controls", bundle: .module, comment: "Menu in the Mac's menu bar.")) {
                Group {
                    Button(String(localized: "Play or Pause", bundle: .module, comment: "Item in the Controls menu.")) {
                        session.audio?.togglePlayPause()
                    }
                    .keyboardShortcut("p", modifiers: .command)
                    Button(String(localized: "Next", bundle: .module, comment: "Button.")) { session.audio?.next() }
                        .keyboardShortcut(.rightArrow, modifiers: .command)
                    Button(String(localized: "Previous", bundle: .module, comment: "Button.")) {
                        session.audio?.previous()
                    }
                    .keyboardShortcut(.leftArrow, modifiers: .command)
                }
                .disabled(session.audio?.isActive != true)
            }
        }

        private var entries: [MacPageEntry] { MacPageEntry.all(libraries: bar.libraries, hasLiveTV: bar.hasLiveTV) }

        /// Command-2 for the first library, up to Command-9.
        private func shortcut(at place: Int) -> KeyboardShortcut? {
            guard place < 8, let digit = String(place + 2).first else { return nil }
            return KeyboardShortcut(KeyEquivalent(digit), modifiers: .command)
        }
    }

    /// Lets the artwork run to the top of the window, under its close button, with no title in the way, and keeps the
    /// window big enough for a row of cards.
    struct MacWindowSetup: UIViewRepresentable {
        func makeUIView(context: Context) -> UIView { Probe() }

        func updateUIView(_ view: UIView, context: Context) {}

        private final class Probe: UIView {
            override func didMoveToWindow() {
                super.didMoveToWindow()
                isUserInteractionEnabled = false
                guard let scene = window?.windowScene else { return }
                scene.titlebar?.titleVisibility = .hidden
                scene.titlebar?.toolbar = nil
                scene.sizeRestrictions?.minimumSize = CGSize(width: 900, height: 620)
                Self.dropExtras(adding: scene)
            }

            /// The main windows opened so far.
            private static let scenes = NSHashTable<UIWindowScene>.weakObjects()
            /// When the first of them opened.
            private static var firstOpened: ContinuousClock.Instant?

            /// Closes all but the widest main window as the app starts. A Settings window that was closed can come
            /// back as another main one, playing a trailer of its own. Windows opened later stay.
            private static func dropExtras(adding scene: UIWindowScene) {
                let first = firstOpened ?? .now
                firstOpened = first
                scenes.add(scene)
                guard scenes.count > 1, first.duration(to: .now) < .seconds(5) else { return }
                Task {
                    // Their sizes settle first.
                    try? await Task.sleep(for: .seconds(1))
                    func width(_ scene: UIWindowScene) -> CGFloat {
                        scene.effectiveGeometry.coordinateSpace.bounds.width
                    }
                    let open = scenes.allObjects.filter { $0.activationState != .unattached }
                    for extra in open.sorted(by: { width($0) > width($1) }).dropFirst() {
                        UIApplication.shared.requestSceneSessionDestruction(extra.session, options: nil)
                    }
                }
            }
        }
    }
#endif
