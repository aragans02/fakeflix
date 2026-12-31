#if targetEnvironment(macCatalyst)
    import JellyfinAPI
    import NukeUI
    import SerafinCore
    import SerafinDesign
    import SwiftUI

    /// How Home's row of libraries looks, chosen in Settings.
    enum MacMediaStyle: String, CaseIterable, Identifiable {
        /// A beam from the logo's red to the theme colour.
        case logo
        /// A beam from a colour beside the theme colour to the theme colour.
        case theme
        /// A picture from each library.
        case pictures

        /// Where the choice is kept in `UserDefaults`.
        static let key = "macMediaStyle"

        var id: Self { self }

        var title: String {
            switch self {
            case .logo:
                String(
                    localized: "Fakeflix Red", bundle: .module,
                    comment: "Look of Home's row of libraries: a gradient from the logo's red.")
            case .theme:
                String(
                    localized: "Theme Colour", bundle: .module,
                    comment: "Look of Home's row of libraries: a gradient around the theme colour.")
            case .pictures:
                String(
                    localized: "Pictures", bundle: .module,
                    comment: "Look of Home's row of libraries: a picture from each library.")
            }
        }

        /// Where the beam's colours begin, or nil for pictures.
        var beam: BeamColours.Start? {
            switch self {
            case .logo: .logo
            case .theme: .neighbour
            case .pictures: nil
            }
        }
    }

    /// A title whose picture stands for its library.
    private struct LibraryPicture {
        let item: BaseItemDto
        let role: ImageRole

        /// Picks something from `library` for today: a title with a wide picture, or one with a cover when none has.
        /// The same one all day, so Home doesn't change each time it's opened.
        static func today(
            in library: BaseItemDto, client: JellyfinClient, userID: String, day: Int
        ) async -> LibraryPicture? {
            var parameters = Paths.GetItemsParameters()
            parameters.userID = userID
            parameters.parentID = library.id
            parameters.isRecursive = true
            parameters.sortBy = [.sortName]
            parameters.includeItemTypes = kinds(of: library.collectionType)
            for (type, role) in [(ImageType.backdrop, ImageRole.backdrop), (.primary, .poster)] {
                parameters.imageTypes = [type]
                parameters.startIndex = nil
                parameters.limit = 1
                guard let first = try? await client.send(Paths.getItems(parameters: parameters)).value,
                    let total = first.totalRecordCount, total > 0
                else { continue }
                // A large prime, so one day's title isn't the alphabet's next after the day before's.
                parameters.startIndex = day * 7919 % total
                let chosen = try? await client.send(Paths.getItems(parameters: parameters)).value.items?.first
                if let item = chosen ?? first.items?.first { return LibraryPicture(item: item, role: role) }
            }
            return nil
        }

        private static func kinds(of collection: CollectionType?) -> [BaseItemKind]? {
            switch collection {
            case .movies: [.movie]
            case .tvshows: [.series]
            case .music: [.musicAlbum]
            case .books: [.audioBook, .book]
            case .boxsets: [.boxSet]
            case .playlists: [.playlist]
            default: nil
            }
        }
    }

    /// Home's tiles for the server's libraries: one size and one style, chosen in Settings.
    struct MacLibraryTiles: View {
        @Environment(\.macLibraries) private var libraries
        @Environment(\.openMacPage) private var open
        @Environment(AppSession.self) private var session
        @AppStorage(MacMediaStyle.key) private var style = MacMediaStyle.logo
        /// Today's picture for each library, by the library's ID.
        @State private var pictures: [String: LibraryPicture] = [:]

        private struct Tile: Identifiable {
            let library: BaseItemDto
            let id: String
            let column: Int
        }

        /// What the pictures were chosen for.
        private struct Choice: Hashable {
            let style: MacMediaStyle
            let account: String?
            let libraries: [String]
        }

        var body: some View {
            let sorted = libraries.filter { $0.id != nil }
                .sorted { MacPageEntry.rank($0.macPage) < MacPageEntry.rank($1.macPage) }
            let columns = min(sorted.count, 7)
            let tiles = sorted.enumerated().compactMap { index, library in
                library.id.map { Tile(library: library, id: $0, column: index % max(columns, 1)) }
            }
            if !tiles.isEmpty {
                VStack(alignment: .leading, spacing: Spacing.small) {
                    RowHeader(
                        String(localized: "My Media", bundle: .module, comment: "Home row of the server's libraries."))
                    // One row while they fit at a comfortable width, and more rows beyond that.
                    LazyVGrid(
                        columns: Array(repeating: GridItem(.flexible(), spacing: Spacing.small), count: columns),
                        spacing: Spacing.small
                    ) {
                        ForEach(tiles) { tile in
                            MacLibraryTile(
                                name: tile.library.name ?? "", style: style, picture: pictures[tile.id],
                                column: tile.column, columns: columns
                            ) { open(tile.library.macPage) }
                        }
                    }
                }
                .padding(.horizontal, Spacing.page)
                .task(
                    id: Choice(style: style, account: session.account?.user.id, libraries: tiles.map(\.id))
                ) { await choosePictures(for: tiles.map(\.library)) }
            }
        }

        private func choosePictures(for libraries: [BaseItemDto]) async {
            guard style == .pictures, let client = session.client, let userID = session.account?.user.id else {
                pictures = [:]
                return
            }
            while !Task.isCancelled {
                let today = Calendar.current.startOfDay(for: .now)
                let day = max(0, Int(today.timeIntervalSinceReferenceDate / 86_400))
                await withTaskGroup(of: (String, LibraryPicture?).self) { group in
                    for library in libraries {
                        guard let id = library.id else { continue }
                        group.addTask {
                            (id, await LibraryPicture.today(in: library, client: client, userID: userID, day: day))
                        }
                    }
                    for await (id, picture) in group where picture != nil { pictures[id] = picture }
                }
                // The next ones come with the new day, for a window left open.
                guard let next = Calendar.current.date(byAdding: .day, value: 1, to: today) else { return }
                try? await Task.sleep(for: .seconds(max(60, next.timeIntervalSinceNow + 5)))
            }
        }
    }

    /// One library: its name over its part of the row's beam, or over its picture.
    private struct MacLibraryTile: View {
        let name: String
        let style: MacMediaStyle
        let picture: LibraryPicture?
        let column: Int
        let columns: Int
        let open: () -> Void
        @State private var isPointerInside = false
        @Environment(\.accent) private var accent

        private var shape: RoundedRectangle { .rect(cornerRadius: 16, style: .continuous) }

        var body: some View {
            Button(action: open) {
                Text(name)
                    .font(.system(size: 18, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .foregroundStyle(.white)
                    .padding(.horizontal, Spacing.medium)
                    .padding(.vertical, 14)
                    .frame(maxWidth: .infinity, minHeight: 124, alignment: .bottomLeading)
                    .background {
                        LinearGradient(
                            colors: [.clear, .black.opacity(style == .pictures ? 0.72 : 0.42)],
                            startPoint: style == .pictures ? .top : .center, endPoint: .bottom)
                    }
                    .background { Color.white.opacity(isPointerInside ? 0.14 : 0) }
                    .background { ground }
                    .clipShape(shape)
                    .contentShape(shape)
            }
            .buttonStyle(.card)
            .pointerLift()
            .animation(.easeOut(duration: 0.15), value: isPointerInside)
            .onHover { isPointerInside = $0 }
        }

        @ViewBuilder private var ground: some View {
            if let start = style.beam {
                BeamTile(start, theme: accent, column: column, of: columns, spacing: Spacing.small)
            } else {
                LibraryPictureView(picture: picture)
            }
        }
    }

    /// A library's picture, cropped to its tile, over plain grey until it has loaded.
    private struct LibraryPictureView: View {
        let picture: LibraryPicture?
        @Environment(\.artwork) private var artwork
        @Environment(\.displayScale) private var scale
        @State private var width: CGFloat = 0

        var body: some View {
            Color(white: 0.16)
                .overlay {
                    if let artwork, let picture, width > 0,
                        let request = artwork.request(picture.role, of: picture.item, width: width, scale: scale)
                    {
                        LazyImage(request: request) { state in
                            if let image = state.image { image.resizable().scaledToFill() }
                        }
                        .pipeline(artwork.pipeline)
                        .id(Artwork.pictureID(picture.role, of: picture.item))
                        .transition(.opacity)
                    }
                }
                .clipped()
                .measuresPicture($width)
                .accessibilityHidden(true)
        }
    }

    /// Settings' looks for Home's row of libraries, each shown small.
    struct MacMediaStylePicker: View {
        @Binding var selection: MacMediaStyle
        @Environment(\.accent) private var accent

        private var shape: RoundedRectangle { .rect(cornerRadius: 12, style: .continuous) }

        var body: some View {
            HStack(spacing: Spacing.large) {
                ForEach(MacMediaStyle.allCases) { style in
                    let isSelected = style == selection
                    Button {
                        selection = style
                    } label: {
                        VStack(spacing: Spacing.xSmall) {
                            sample(of: style)
                                .frame(height: 84)
                                .clipShape(shape)
                                .padding(4)
                                .overlay {
                                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                                        .strokeBorder(isSelected ? accent : .clear, lineWidth: 3)
                                }
                            Text(style.title)
                                .font(.callout)
                                .fontWeight(isSelected ? .semibold : .regular)
                                .foregroundStyle(.textPrimary)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(style.title)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            .padding(.vertical, Spacing.xSmall)
        }

        @ViewBuilder private func sample(of style: MacMediaStyle) -> some View {
            if let start = style.beam {
                BeamTile(start, theme: accent)
            } else {
                SampleScene()
            }
        }
    }

    /// Hills at sunset, standing for a picture.
    private struct SampleScene: View {
        var body: some View {
            Canvas { context, size in
                func fill(_ points: [(Double, Double)], _ red: Double, _ green: Double, _ blue: Double) {
                    var path = Path()
                    path.addLines(points.map { CGPoint(x: $0.0 * size.width, y: $0.1 * size.height) })
                    path.closeSubpath()
                    context.fill(path, with: .color(Color(red: red, green: green, blue: blue)))
                }
                fill([(0, 0), (1, 0), (1, 1), (0, 1)], 0.88, 0.54, 0.31)
                fill([(0, 0), (1, 0), (1, 0.45), (0, 0.45)], 0.76, 0.42, 0.35)
                fill([(0, 0), (1, 0), (1, 0.22), (0, 0.22)], 0.54, 0.29, 0.39)
                let sun = size.height * 0.28
                context.fill(
                    Path(
                        ellipseIn: CGRect(x: size.width * 0.66, y: size.height * 0.34, width: sun, height: sun)),
                    with: .color(Color(red: 1, green: 0.88, blue: 0.66)))
                fill(
                    [(0, 0.6), (0.19, 0.35), (0.35, 0.56), (0.53, 0.27), (0.76, 0.62), (1, 0.46), (1, 1), (0, 1)],
                    0.36, 0.2, 0.31)
                fill(
                    [(0, 0.81), (0.26, 0.6), (0.52, 0.83), (0.8, 0.65), (1, 0.77), (1, 1), (0, 1)], 0.18, 0.11, 0.2)
            }
            .accessibilityHidden(true)
        }
    }
#endif
