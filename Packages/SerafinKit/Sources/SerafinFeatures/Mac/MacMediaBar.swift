#if targetEnvironment(macCatalyst)
    import JellyfinAPI
    import Nuke
    import NukeUI
    import Observation
    import SerafinCore
    import SerafinDesign
    import SwiftUI

    /// What the Mac's Home features: a shuffle of films and shows with art of their own, as many and for as long each as
    /// the server's Media Bar plugin says.
    @Observable @MainActor final class MacMediaBarModel {
        private(set) var items: [MediaItem] = []
        private(set) var settings = MediaBarSettings.standard
        private(set) var hasLoaded = false
        var index = 0

        var item: MediaItem? { items.indices.contains(index) ? items[index] : nil }

        func load(client: JellyfinClient, library: LibraryRepository) async {
            guard !hasLoaded else { return }
            settings = await library.mediaBarSettings()
            guard settings.isEnabled else {
                hasLoaded = true
                return
            }
            var parameters = Paths.GetItemsParameters()
            parameters.userID = library.userID
            parameters.isRecursive = true
            parameters.includeItemTypes = [.movie, .series]
            parameters.imageTypes = [.backdrop]
            parameters.hasOverview = true
            parameters.isPlayed = settings.includesWatched ? nil : false
            parameters.sortBy = [.random]
            parameters.limit = settings.limit
            parameters.fields = [.overview, .genres]
            guard let found = try? await client.send(Paths.getItems(parameters: parameters)).value.items else { return }
            items = MediaItem.from(found)
            hasLoaded = true
        }

        func move(by step: Int) {
            guard !items.isEmpty else { return }
            index = (index + step + items.count) % items.count
        }

        func changeFavourite(_ isFavourite: Bool, of id: String) {
            guard let place = items.firstIndex(where: { $0.id == id }) else { return }
            items[place].card.isFavourite = isFavourite
        }
    }

    /// The media bar across the top of Home: one title at a time, filling the window's width, with its logo, what it's
    /// rated and what it's about.
    struct MacMediaBar: View {
        @State private var model = MacMediaBarModel()
        @State private var isPointerInside = false
        @State private var progress: CGFloat = 0
        @Environment(AppSession.self) private var session
        @Environment(PlaybackCoordinator.self) private var playback
        @Environment(MediaActions.self) private var actions
        @Environment(\.media) private var media
        @Environment(\.navigate) private var navigate
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
        @Environment(\.scenePhase) private var scenePhase

        /// What restarts the wait before the next title.
        private struct Turn: Equatable {
            let id: String?
            let moves: Bool
        }

        private var moves: Bool {
            !isPointerInside && !reduceMotion && !voiceOver && !playback.isPlayerPresented && scenePhase == .active
                && model.items.count > 1
        }

        var body: some View {
            Group {
                if let item = model.item {
                    page(item)
                } else if !model.hasLoaded {
                    Color.clear.containerRelativeFrame(.vertical) { height, _ in height * 0.8 }
                } else {
                    // Nothing to feature: only room for the menu.
                    Color.clear.frame(height: 96)
                }
            }
            .task(id: session.account?.key) {
                guard let client = session.client, let library = session.library else { return }
                await model.load(client: client, library: library)
            }
            .task(id: Turn(id: model.item?.id, moves: moves)) { await turn() }
        }

        private func turn() async {
            progress = 0
            guard moves else { return }
            withAnimation(.linear(duration: Double(model.settings.interval.components.seconds))) { progress = 1 }
            try? await Task.sleep(for: model.settings.interval)
            guard !Task.isCancelled else { return }
            show { model.move(by: 1) }
        }

        private func show(_ change: () -> Void) {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.5), change)
        }

        private func page(_ item: MediaItem) -> some View {
            ZStack(alignment: .bottomLeading) {
                Backdrop(item: item)
                    .id(item.id)
                    .transition(.opacity)
                shade
                VStack(alignment: .leading, spacing: Spacing.medium) {
                    Title(item: item)
                    Facts(item: item)
                    if let overview = item.card.overview {
                        Text(overview)
                            .font(.system(size: 16))
                            .lineSpacing(3)
                            .lineLimit(3)
                            .frame(maxWidth: 640, alignment: .leading)
                            .foregroundStyle(.white.opacity(0.86))
                    }
                    buttons(item).padding(.top, Spacing.xSmall)
                }
                .id(item.id)
                .transition(.opacity)
                .padding(.leading, Spacing.page)
                .padding(.bottom, Spacing.page + Spacing.large)
            }
            .overlay(alignment: .bottomTrailing) {
                turner
                    .padding(.trailing, Spacing.page)
                    .padding(.bottom, Spacing.page + Spacing.large)
            }
            .overlay(alignment: .bottom) {
                if model.items.count > 1 { dots.padding(.bottom, Spacing.page + Spacing.small) }
            }
            .containerRelativeFrame(.vertical) { height, _ in max(height * 0.86, 480) }
            .clipped()
            .environment(\.colorScheme, .dark)
            .onHover { isPointerInside = $0 }
        }

        /// Darkens the picture under the words and into the rows, and leaves the rest of it alone.
        private var shade: some View {
            ZStack {
                LinearGradient(
                    stops: [
                        .init(color: .black.opacity(0.78), location: 0),
                        .init(color: .black.opacity(0.4), location: 0.38),
                        .init(color: .clear, location: 0.7),
                    ], startPoint: .leading, endPoint: .trailing)
                LinearGradient(
                    stops: [
                        .init(color: .black.opacity(0.45), location: 0), .init(color: .clear, location: 0.2),
                        .init(color: .clear, location: 0.6), .init(color: Color.background, location: 1),
                    ], startPoint: .top, endPoint: .bottom)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }

        private func buttons(_ item: MediaItem) -> some View {
            HStack(spacing: Spacing.small) {
                Button {
                    MacPlay.start(item, playback: playback, media: media) { navigate(item.route) }
                } label: {
                    Label(
                        String(localized: "Play", bundle: .module, comment: "Button that starts playback."),
                        systemImage: "play.fill"
                    )
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, Spacing.large)
                    .frame(height: 46)
                    .background(.white, in: .capsule)
                    .contentShape(.capsule)
                }
                .buttonStyle(.card)
                round(
                    "info", String(localized: "Details", bundle: .module, comment: "Button that opens a title's page.")
                ) { navigate(item.route) }
                round(
                    item.card.isFavourite ? "heart.fill" : "heart", LibraryShortcut.favourites.title,
                    isOn: item.card.isFavourite
                ) {
                    let favourite = !item.card.isFavourite
                    model.changeFavourite(favourite, of: item.id)
                    Task { await actions.setFavourite(favourite, for: item, in: media) }
                }
            }
        }

        private func round(
            _ symbol: String, _ label: String, isOn: Bool = false, action: @escaping () -> Void
        ) -> some View {
            Button(action: action) {
                Image(systemName: symbol)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(isOn ? AnyShapeStyle(.red) : AnyShapeStyle(.white))
                    .frame(width: 46, height: 46)
                    .glassEffect(.regular.interactive(), in: .circle)
                    .contentShape(.circle)
            }
            .buttonStyle(.plain)
            .help(label)
            .accessibilityLabel(label)
        }

        /// Which title this is, with the way to the ones beside it.
        private var turner: some View {
            HStack(spacing: 0) {
                step("chevron.left", -1, String(localized: "Previous", bundle: .module, comment: "Button."))
                Text(verbatim: "\(model.index + 1) / \(model.items.count)")
                    .font(.system(size: 15, weight: .semibold))
                    .monospacedDigit()
                    .frame(minWidth: 56)
                step("chevron.right", 1, String(localized: "Next", bundle: .module, comment: "Button."))
            }
            .foregroundStyle(.white)
            .glassEffect(.regular, in: .capsule)
        }

        /// A dot for each title, the one showing drawn out into a bar that fills until the next, as on Fakeflix for TV.
        private var dots: some View {
            HStack(spacing: 7) {
                ForEach(model.items.indices, id: \.self) { index in
                    let isShowing = index == model.index
                    Capsule()
                        .fill(.white.opacity(0.35))
                        .frame(width: isShowing ? 36 : 7, height: 7)
                        .overlay(alignment: .leading) {
                            if isShowing { Capsule().fill(.white).frame(width: moves ? max(36 * progress, 7) : 36) }
                        }
                        .contentShape(.rect.inset(by: -5))
                        .onTapGesture { show { model.index = index } }
                }
            }
            // The arrows beside the count do the same for anyone not using a mouse.
            .accessibilityHidden(true)
        }

        private func step(_ symbol: String, _ step: Int, _ label: String) -> some View {
            Button {
                show { model.move(by: step) }
            } label: {
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .semibold))
                    .frame(width: 38, height: 38)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
        }

        private struct Backdrop: View {
            let item: MediaItem

            var body: some View {
                Color.clear
                    .overlay {
                        ItemArtwork(item, role: .backdrop) { image in
                            if let image {
                                image.resizable().scaledToFill()
                            } else {
                                Color.background
                            }
                        }
                    }
                    .clipped()
                    .accessibilityHidden(true)
            }
        }

        /// The title's logo, or its name in type when it has none.
        private struct Title: View {
            let item: MediaItem

            var body: some View {
                ItemArtwork(item, role: .logo, width: 460) { logo in
                    if let logo {
                        logo.resizable().scaledToFit()
                            .frame(maxWidth: 460, maxHeight: 190, alignment: .bottomLeading)
                    } else {
                        Text(item.card.title)
                            .font(.system(size: 56, weight: .bold))
                            .foregroundStyle(.white)
                            .lineLimit(2)
                            .minimumScaleFactor(0.6)
                    }
                }
                .shadow(color: .black.opacity(0.35), radius: 14)
                .frame(maxWidth: 620, alignment: .leading)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(item.card.title)
                .accessibilityAddTraits(.isHeader)
            }
        }

        /// The ratings, year, age rating and length, then the genres.
        private struct Facts: View {
            let item: MediaItem

            var body: some View {
                VStack(alignment: .leading, spacing: Spacing.xSmall) {
                    HStack(spacing: Spacing.medium) {
                        if let score = item.source?.communityRating, score > 0 {
                            Label {
                                Text(Double(score), format: .number.precision(.fractionLength(1)))
                            } icon: {
                                Image(systemName: "star.fill").foregroundStyle(.yellow)
                            }
                        }
                        if let critics = item.source?.criticRating, critics > 0 {
                            Text(verbatim: "🍅 \(Int(critics))%")
                                .accessibilityLabel(
                                    String(
                                        localized: "\(Int(critics)) per cent from critics", bundle: .module,
                                        comment: "Spoken critics' score."))
                        }
                        if let year = item.card.year { Text(verbatim: String(year)) }
                        if let rating = item.card.rating {
                            Text(rating)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(.white.opacity(0.5)) }
                        }
                        if item.card.kind == .movie, let runtime = item.card.runtime {
                            let end = Date.now.addingTimeInterval(Double(runtime.components.seconds))
                            Text(
                                "Ends at \(end, format: .dateTime.hour().minute())", bundle: .module,
                                comment: "When a film started now would finish.")
                        }
                    }
                    if let genres = item.source?.genres, !genres.isEmpty {
                        Text(genres.prefix(3).formatted(.list(type: .and, width: .narrow)))
                            .foregroundStyle(.white.opacity(0.7))
                    }
                }
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.white)
            }
        }
    }

    /// Starts a title from a card or the media bar: a film where it was left, a show at its next episode.
    @MainActor enum MacPlay {
        static func start(
            _ item: MediaItem, playback: PlaybackCoordinator, media: any MediaSource, otherwise: @escaping () -> Void
        ) {
            switch item.card.kind {
            case .movie, .episode:
                playback.play(item)
            case .series:
                Task {
                    if let episode = try? await media.playable(ofSeries: item.id) {
                        playback.play(episode)
                    } else {
                        otherwise()
                    }
                }
            case .season, .collection:
                otherwise()
            }
        }
    }

    /// Home's tiles for the server's libraries, with the pictures the server has for them.
    struct MacLibraryTiles: View {
        @Environment(\.macLibraries) private var libraries
        @Environment(\.openMacPage) private var open
        @Environment(\.artwork) private var artwork
        @Environment(\.displayScale) private var scale

        private struct Tile: Identifiable {
            let library: BaseItemDto
            let id: String
        }

        var body: some View {
            let tiles = libraries.compactMap { library in library.id.map { Tile(library: library, id: $0) } }
            if !tiles.isEmpty {
                MediaRow(
                    String(localized: "My Media", bundle: .module, comment: "Home row of the server's libraries."),
                    style: .landscape, items: tiles
                ) { tile in
                    Button {
                        open(tile.library.macPage)
                    } label: {
                        VStack(alignment: .leading, spacing: Spacing.xSmall) {
                            picture(tile.library)
                            Text(tile.library.name ?? "")
                                .typography(.cardTitle)
                                .foregroundStyle(.textPrimary)
                                .lineLimit(1)
                        }
                    }
                    .buttonStyle(.card)
                }
            }
        }

        private func picture(_ library: BaseItemDto) -> some View {
            Color.clear
                .aspectRatio(16 / 9, contentMode: .fit)
                .overlay {
                    if let artwork, let request = artwork.request(.poster, of: library, width: 380, scale: scale) {
                        LazyImage(request: request) { state in
                            if let image = state.image { image.resizable().scaledToFill() } else { Color.surface }
                        }
                        .pipeline(artwork.pipeline)
                    } else {
                        Color.surface
                    }
                }
                .clipShape(.rounded(.small))
                .accessibilityHidden(true)
        }
    }

    /// What the Mac adds to a poster: how many episodes are left to watch, and under the pointer, playing it, marking it
    /// watched, favouriting it and the rest of its menu.
    struct MacCardControls: ViewModifier {
        let item: MediaItem
        let aspectRatio: CGFloat
        @State private var isPointerInside = false
        @Environment(PlaybackCoordinator.self) private var playback
        @Environment(MediaActions.self) private var actions
        @Environment(\.media) private var media
        @Environment(\.navigate) private var navigate
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        private var unwatched: Int {
            item.card.isWatched ? 0 : item.source?.userData?.unplayedItemCount ?? 0
        }

        private var rating: Float { item.source?.communityRating ?? 0 }

        func body(content: Content) -> some View {
            content
                .overlay(alignment: .top) {
                    Color.clear
                        .aspectRatio(aspectRatio, contentMode: .fit)
                        .overlay { if isPointerInside { controls } }
                        .overlay(alignment: .topTrailing) {
                            if unwatched > 0, !isPointerInside { badge }
                        }
                        .overlay(alignment: .bottomTrailing) {
                            if rating > 0, !isPointerInside, !item.card.isInProgress { score }
                        }
                }
                .scaleEffect(isPointerInside && !reduceMotion ? 1.05 : 1)
                .zIndex(isPointerInside ? 1 : 0)
                .animation(
                    reduceMotion ? nil : .timingCurve(0.2, 0.7, 0.2, 1, duration: 0.2), value: isPointerInside
                )
                .onHover { isPointerInside = $0 }
        }

        private var badge: some View {
            Text(verbatim: unwatched > 99 ? "99+" : String(unwatched))
                .font(.system(size: 12, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(.black)
                .padding(.horizontal, 7)
                .frame(minWidth: 26, minHeight: 24)
                .background(Color(white: 0.95), in: .rect(cornerRadius: 8, style: .continuous))
                .padding(Spacing.xSmall)
                .allowsHitTesting(false)
                .accessibilityLabel(
                    String(
                        localized: "\(unwatched) unwatched", bundle: .module,
                        comment: "Spoken count of a show's episodes left to watch."))
        }

        private var score: some View {
            HStack(spacing: 3) {
                Image(systemName: "star.fill").font(.system(size: 9)).foregroundStyle(.yellow)
                Text(Double(rating), format: .number.precision(.fractionLength(1)))
                    .font(.system(size: 12, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(.white)
            }
            .padding(.horizontal, 6)
            .frame(height: 22)
            .background(.black.opacity(0.78), in: .rect(cornerRadius: 6, style: .continuous))
            .padding(Spacing.xSmall)
            .allowsHitTesting(false)
            .accessibilityElement(children: .combine)
        }

        private var controls: some View {
            ZStack {
                // The picture still opens the title: only the buttons take clicks.
                RoundedRectangle(cornerRadius: Radius.small.rawValue, style: .continuous)
                    .fill(.black.opacity(0.5))
                    .overlay {
                        RoundedRectangle(cornerRadius: Radius.small.rawValue, style: .continuous)
                            .strokeBorder(.white, lineWidth: 3)
                    }
                    .allowsHitTesting(false)
                if item.card.kind != .collection, item.card.kind != .season {
                    Button {
                        MacPlay.start(item, playback: playback, media: media) { navigate(item.route) }
                    } label: {
                        Image(systemName: "play.fill")
                            .font(.system(size: 20))
                            .foregroundStyle(.black)
                            .frame(width: 52, height: 52)
                            .background(.white, in: .circle)
                            .contentShape(.circle)
                    }
                    .buttonStyle(.card)
                    .accessibilityLabel(
                        String(localized: "Play", bundle: .module, comment: "Button that starts playback."))
                }
                HStack(spacing: 0) {
                    small(
                        "checkmark", item.card.isWatched,
                        item.card.isWatched
                            ? String(
                                localized: "Mark as Unwatched", bundle: .module,
                                comment: "Button and menu item that marks an item not watched.")
                            : String(
                                localized: "Mark as Watched", bundle: .module,
                                comment: "Button and menu item that marks an item watched.")
                    ) { await actions.setPlayed(!item.card.isWatched, for: item, in: media) }
                    small(
                        item.card.isFavourite ? "heart.fill" : "heart", item.card.isFavourite,
                        LibraryShortcut.favourites.title
                    ) { await actions.setFavourite(!item.card.isFavourite, for: item, in: media) }
                    Spacer(minLength: 0)
                    Menu {
                        CardMenuItems(item: item)
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 34, height: 34)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                    .accessibilityLabel(
                        String(localized: "More", bundle: .module, comment: "Button that shows more choices."))
                }
                .padding(4)
                .frame(maxHeight: .infinity, alignment: .bottom)
            }
        }

        private func small(
            _ symbol: String, _ isOn: Bool, _ label: String, action: @escaping () async -> Void
        ) -> some View {
            Button {
                Task { await action() }
            } label: {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(isOn ? AnyShapeStyle(.red) : AnyShapeStyle(.white))
                    .frame(width: 34, height: 34)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help(label)
            .accessibilityLabel(label)
        }
    }

    /// A grid's heading on the Mac: its name, how many titles it has, its filters, and one picked at random.
    struct MacGridHeader<Filters: View>: View {
        let model: LibraryModel
        @ViewBuilder let filters: () -> Filters
        @Environment(\.media) private var media
        @Environment(\.navigate) private var navigate

        var body: some View {
            HStack(spacing: Spacing.medium) {
                Text(model.scope.title)
                    .font(.system(size: 28, weight: .semibold))
                    .lineLimit(1)
                    .layoutPriority(1)
                    .accessibilityAddTraits(.isHeader)
                if model.total > 0 {
                    Text(model.total, format: .number)
                        .font(.system(size: 17))
                        .monospacedDigit()
                        .foregroundStyle(.textSecondary)
                }
                filters()
                Spacer(minLength: 0)
                if model.total > 1 {
                    Button {
                        Task {
                            let page = try? await media.page(
                                of: model.scope, options: model.options, start: .random(in: 0..<model.total), limit: 1)
                            if let item = page?.items.first ?? nil { navigate(item.route) }
                        }
                    } label: {
                        Label(
                            String(
                                localized: "Surprise Me", bundle: .module, comment: "Card that shuffles everything."),
                            systemImage: "shuffle")
                    }
                    .buttonStyle(.glass)
                    .fixedSize()
                }
            }
            .padding(.horizontal, Spacing.page)
            .padding(.vertical, Spacing.xSmall)
        }
    }
#endif
