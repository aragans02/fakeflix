import SerafinCore
import SerafinDesign
import SwiftUI

#if canImport(UIKit)
    import UIKit
#endif

/// A screen pushed onto a tab's navigation stack.
enum Route: Hashable {
    /// A movie, series or episode.
    case item(id: String)
    /// A movie, series or episode opened from a card showing it: the same screen as ``item(id:)``, carrying the card's
    /// item so the navigation bar's buttons show with the screen rather than once its details load. The screen zooms
    /// in from the card, whose zoom is keyed by `zoomID`, or by the item's ID when that's nil.
    case card(MediaItem, zoomID: String? = nil)
    /// A movie or series featured at the top of Home: the same screen as ``item(id:)``, zooming in from the artwork
    /// of the hero's page `heroID` rather than from a card showing the same item. It carries the item, and for a show
    /// the episode Play starts, so the screen shows its hero at once while the rest loads. A featured episode opens its
    /// show's screen, on the episode's season.
    case featured(MediaItem, playable: MediaItem?, heroID: String)
    /// One library's full grid.
    case library(MediaLibrary)
    /// The genres of every library.
    case genres
    /// The movies and shows in one genre.
    case genre(Genre)
    /// Every collection.
    case collections
    /// The movies and shows in one collection.
    case collection(id: String, title: String)
    /// Every movie and show filtered or sorted one way, such as Favourites, from the Library tab.
    case shortcut(LibraryShortcut)
    /// A season's episodes, on its show's page with the season picked. Jellyfin lists them under the show, so the
    /// route carries both. Kept for links to a season; nothing in the app opens a season on its own.
    case season(id: String, seriesID: String)
    /// A person's page: the movies and shows they're in or worked on, from search or a cast row.
    case person(CastMember)
    /// Adding another server, from Settings.
    case addServer
    /// Signing in to a saved server, from Settings or after adding one.
    case signIn(Server)
    /// A saved server's addresses, from Settings.
    case serverAddresses(serverID: String)
    /// Adding another address to a saved server, from its addresses.
    case addAddress(Server)
    /// The open-source licences, from Settings.
    case licences
    /// Audio and subtitle languages, and how subtitles look, from Settings.
    case audioAndSubtitles
    /// Which stretches the server marks, such as intros, skip by themselves, from Settings.
    case skipSegments
    /// One page of Settings, such as Music.
    case settings(SettingsPage)
    /// The accent colour, from Settings.
    case accentColour
    /// The account's downloads, from Settings or the Library tab.
    case downloads
    /// A music or book screen opened from outside the Music and Books tabs, such as from search or the downloads.
    case audio(AudioRoute)
}

/// Pushes a route onto the current tab's navigation stack, or shows one in place of the screen on top, for buttons
/// that are not navigation links.
struct NavigateAction: Sendable {
    fileprivate let push: @MainActor @Sendable (Route) -> Void
    fileprivate let replace: @MainActor @Sendable (Route) -> Void

    /// Pushes `route`.
    @MainActor func callAsFunction(_ route: Route) {
        push(route)
    }

    /// Shows `route` in place of the screen on top, so going back skips that screen.
    @MainActor func callAsFunction(replacingTopWith route: Route) {
        replace(route)
    }
}

extension EnvironmentValues {
    /// The namespace that pairs cards with the screens they zoom into, one per tab.
    @Entry var zoomNamespace: Namespace.ID?

    /// The namespace that pairs the full-screen player with the controls it grows out of: the play pills on Home's
    /// hero and on detail screens.
    @Entry var playerZoomNamespace: Namespace.ID?

    /// The latest request for the search tab: Command-F asking for the field, or Siri for a term's results.
    @Entry var searchRequest = SearchRequest()

    /// Pushes a route onto the current tab's navigation stack.
    @Entry var navigate = NavigateAction(push: { _ in }, replace: { _ in })
}

/// A request for the search tab.
struct SearchRequest: Equatable {
    /// Goes up with each request, so asking twice still asks.
    var number = 0
    /// The term to show results for, or nil to put the cursor in the search field.
    var term: String?
}

/// One tab's navigation stack, with every route registered and its own zoom namespace.
struct TabStack<Root: View>: View {
    @Namespace private var zoom
    @State private var ownPath: [Route] = []
    private let sharedPath: Binding<[Route]>?
    private let root: Root

    /// Creates a stack.
    ///
    /// - Parameters:
    ///   - path: The screens pushed onto the root, which the tabs also push onto for Siri and Spotlight. Without it
    ///     the stack keeps its own, as in previews.
    ///   - root: The tab's first screen.
    init(path: Binding<[Route]>? = nil, @ViewBuilder root: () -> Root) {
        sharedPath = path
        self.root = root()
    }

    private var path: Binding<[Route]> {
        sharedPath ?? $ownPath
    }

    var body: some View {
        NavigationStack(path: path) {
            root
                .hidesBarInBackground()
                .navigationDestination(for: Route.self) { route in
                    RouteDestination(route: route)
                        .hidesBarInBackground()
                }
        }
        .environment(\.zoomNamespace, zoom)
        .environment(\.audioRoutesAsRoutes, true)
        .environment(
            \.navigate,
            NavigateAction(
                push: { [path] route in path.wrappedValue.append(route) },
                replace: { [path] route in path.wrappedValue = Array(path.wrappedValue.dropLast()) + [route] }
            )
        )
    }
}

extension EnvironmentValues {
    /// Whether the page a view is on is the one showing. The Mac keeps the others behind it.
    @Entry var isPageShowing = true
    /// Whether a stack's bar stays inside the window. In Settings it's the window's title bar, as usual on the Mac.
    @Entry var barStaysInWindow = true
}

extension View {
    /// Takes a screen's bar away while another page shows on the Mac, where every bar shares the window's title bar.
    func hidesBarInBackground() -> some View {
        #if targetEnvironment(macCatalyst)
            modifier(BackgroundBar())
        #else
            self
        #endif
    }

    /// Keeps the bar of the stack a screen is in from becoming the Mac window's title bar.
    func keepsBarInWindow() -> some View {
        #if targetEnvironment(macCatalyst)
            modifier(BarInWindow())
        #else
            self
        #endif
    }
}

#if targetEnvironment(macCatalyst)
    private struct BackgroundBar: ViewModifier {
        @Environment(\.isPageShowing) private var isPageShowing

        func body(content: Content) -> some View {
            content.toolbarVisibility(isPageShowing ? .automatic : .hidden, for: .navigationBar)
                .keepsBarInWindow()
        }
    }

    private struct BarInWindow: ViewModifier {
        @Environment(\.barStaysInWindow) private var staysInWindow

        func body(content: Content) -> some View {
            content.background { if staysInWindow { WindowBar().frame(width: 0, height: 0) } }
        }
    }

    /// Keeps a stack's bar in the window. Left to itself it becomes the window's title bar, which takes the pointer from
    /// everything under it, the menu at the top of the window included.
    private struct WindowBar: UIViewControllerRepresentable {
        func makeUIViewController(context: Context) -> UIViewController { Finder() }

        func updateUIViewController(_ controller: UIViewController, context: Context) {}

        private final class Finder: UIViewController {
            override func didMove(toParent parent: UIViewController?) {
                super.didMove(toParent: parent)
                settle()
            }

            override func viewWillAppear(_ animated: Bool) {
                super.viewWillAppear(animated)
                settle()
            }

            private func settle() {
                guard let bar = navigationController?.navigationBar, bar.preferredBehavioralStyle != .pad else {
                    return
                }
                bar.preferredBehavioralStyle = .pad
            }
        }
    }
#endif

/// The screen for a route.
private struct RouteDestination: View {
    let route: Route
    @Environment(\.navigate) private var navigate

    var body: some View {
        switch route {
        case .item(let id):
            ItemDetailView(id: id)
        case .card(let item, let zoomID):
            ItemDetailView(id: item.id, preview: item, zoomSource: zoomID)
        case .featured(let item, let playable, let heroID):
            ItemDetailView(featured: item, playable: playable, heroID: heroID)
        case .library(let library):
            LibraryView(scope: .library(library))
        case .genres:
            GenresView()
        case .genre(let genre):
            LibraryView(scope: .genre(genre))
        case .collections:
            LibraryView(scope: .collections)
        case .collection(let id, let title):
            LibraryView(scope: .collection(id: id, title: title))
        case .shortcut(let shortcut):
            LibraryView(scope: .shortcut(shortcut))
        case .season(let id, let seriesID):
            ItemDetailView(seriesID: seriesID, seasonID: id)
        case .person(let person):
            LibraryView(scope: .person(person))
        case .addServer:
            // A server someone is signed in to already takes the address, and its addresses show instead of sign-in.
            AddServerView { server in
                navigate(.signIn(server))
            } onAddress: { serverID in
                navigate(replacingTopWith: .serverAddresses(serverID: serverID))
            }
        case .signIn(let server):
            SignInView(server: server)
        case .serverAddresses(let serverID):
            ServerAddressesView(serverID: serverID)
        case .addAddress(let server):
            AddAddressView(server: server)
        case .licences:
            LicencesView()
        case .audioAndSubtitles:
            AudioAndSubtitlesView()
        case .skipSegments:
            SkipSegmentsView()
        case .settings(let page):
            SettingsPageView(page: page)
        case .accentColour:
            AccentColourView()
        case .downloads:
            DownloadsView()
        case .audio(let route):
            #if os(iOS)
                AudioDestination(route: route)
            #else
                EmptyView()
            #endif
        }
    }
}

extension View {
    /// Zooms this screen in from the card with `id`, when there is one and the tab has a zoom namespace. iOS only.
    func zoomTransition(from id: String?, in namespace: Namespace.ID?) -> some View {
        modifier(ZoomTransition(id: id, namespace: namespace))
    }
}

private struct ZoomTransition: ViewModifier {
    let id: String?
    let namespace: Namespace.ID?

    func body(content: Content) -> some View {
        #if os(iOS)
            if let id, let namespace {
                content.navigationTransition(.zoom(sourceID: id, in: namespace))
            } else {
                content
            }
        #else
            content
        #endif
    }
}
