#if targetEnvironment(macCatalyst)
    import JellyfinAPI
    import SerafinCore
    import SerafinDesign
    import SwiftUI

    /// A row further down the Mac's Home, the ones Fakeflix for TV has: favourites, the best rated, a shuffle of
    /// unwatched titles in each of a few genres, and collections.
    enum MacShelf: Hashable, Identifiable {
        case favourites
        case topRated
        /// A genre by the server's name for it.
        case genre(String)
        case collections

        static let all: [MacShelf] =
            [.favourites, .topRated]
            + ["Action", "Comedy", "Science Fiction", "Animation", "Drama", "Thriller"].map(MacShelf.genre)
            + [.collections]

        var id: Self { self }

        var title: String {
            switch self {
            case .favourites: LibraryShortcut.favourites.title
            case .topRated:
                String(localized: "Top Rated", bundle: .module, comment: "Home row of the best rated titles.")
            // Named as on the server, which is where the names come from.
            case .genre(let name): name
            case .collections: String(localized: "Collections", bundle: .module, comment: "Home row of collections.")
            }
        }

        /// The page with everything in the row, for the rows that have one.
        var page: MacPage? {
            switch self {
            case .favourites: .favourites
            case .collections: .collections
            case .topRated, .genre: nil
            }
        }

        /// Whether the row picks at random, so loading it again would swap what's in it.
        var isShuffled: Bool {
            if case .genre = self { true } else { false }
        }

        func parameters(userID: String) -> Paths.GetItemsParameters {
            var parameters = Paths.GetItemsParameters()
            parameters.userID = userID
            parameters.isRecursive = true
            parameters.limit = 20
            parameters.includeItemTypes = [.movie, .series]
            parameters.sortBy = [.sortName]
            switch self {
            case .favourites:
                parameters.isFavorite = true
            case .topRated:
                parameters.sortBy = [.communityRating]
                parameters.sortOrder = [.descending]
            case .genre(let name):
                parameters.genres = [name]
                parameters.isPlayed = false
                parameters.sortBy = [.random]
            case .collections:
                parameters.includeItemTypes = [.boxSet]
            }
            return parameters
        }
    }

    /// One ``MacShelf``, loaded as it nears the screen, and left out while the server has nothing for it.
    struct MacShelfRow: View {
        let shelf: MacShelf
        @State private var items: [MediaItem] = []
        @State private var hasLoaded = false
        @Environment(AppSession.self) private var session
        @Environment(MediaActions.self) private var actions
        @Environment(\.openMacPage) private var open

        var body: some View {
            Group {
                if !items.isEmpty {
                    MediaRow(
                        shelf.title, style: .posters, items: items, seeAll: shelf.page.map { page in { open(page) } }
                    ) { PosterLink(item: $0, zoomScope: shelf.title) }
                } else {
                    // Something to hang the loading on. Once there turns out to be nothing, it takes no room.
                    Color.clear.frame(height: hasLoaded ? 0 : 280)
                }
            }
            .task(id: actions.revision) { await load() }
        }

        private func load() async {
            guard !(hasLoaded && shelf.isShuffled), let client = session.client,
                let userID = session.account?.user.id
            else { return }
            let request = Paths.getItems(parameters: shelf.parameters(userID: userID))
            guard let found = try? await client.send(request).value.items else { return }
            items = MediaItem.from(found)
            hasLoaded = true
        }
    }
#endif
