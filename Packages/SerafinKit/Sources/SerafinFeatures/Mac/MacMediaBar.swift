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
            parameters.fields = [.overview, .genres, .remoteTrailers]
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
        @State private var trailer = MacTrailer()
        @State private var isOnScreen = true
        @State private var progress: CGFloat = 0
        @AppStorage(MacTrailer.playsKey) private var playsTrailers = true
        @AppStorage(MacTrailer.mutedKey) private var isMuted = true
        @State private var isPaused = false
        @Environment(\.isPageShowing) private var isPageShowing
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
            isOnScreen && isPageShowing && !isPaused && !reduceMotion && !voiceOver && !playback.isPlayerPresented
                && scenePhase == .active && !model.items.isEmpty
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
            if isPaused {
                trailer.pause()
                return
            }
            // Paused and carried on, the same trailer goes on from where it was.
            if moves, trailer.resume(for: model.item?.id) {
                await followTrailer()
                return
            }
            progress = 0
            trailer.stop()
            guard moves, let item = model.item else { return }
            if playsTrailers, model.settings.playsTrailers, let video = item.source?.youTubeTrailer {
                // The picture first, so passing quickly through the titles starts nothing.
                try? await Task.sleep(for: .milliseconds(900))
                guard !Task.isCancelled else { return }
                trailer.play(video, for: item.id, muted: isMuted)
                // Time for the player to arrive and for the picture to sharpen.
                if await trailer.starts(within: .seconds(20)) {
                    await followTrailer()
                    return
                }
                guard !Task.isCancelled else { return }
            }
            await wait(model.settings.interval)
        }

        /// Shows how far the trailer is, and moves on when it ends.
        private func followTrailer() async {
            let shown = ContinuousClock.now
            while !Task.isCancelled, trailer.isPlaying {
                progress = trailer.progress
                if !model.settings.waitsForTrailers, .now - shown > model.settings.interval { break }
                try? await Task.sleep(for: .milliseconds(250))
            }
            guard !Task.isCancelled else { return }
            next()
        }

        private func wait(_ interval: Duration) async {
            guard model.items.count > 1 else { return }
            withAnimation(.linear(duration: Double(interval.components.seconds))) { progress = 1 }
            try? await Task.sleep(for: interval)
            guard !Task.isCancelled else { return }
            next()
        }

        private func next() {
            guard model.items.count > 1 else { return trailer.stop() }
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
                MacTrailerView(trailer: trailer)
                    .opacity(trailer.isPlaying && trailer.itemID == item.id ? 1 : 0)
                    .animation(.easeInOut(duration: 0.8), value: trailer.isPlaying)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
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
                .environment(\.colorScheme, .dark)
            }
            .overlay(alignment: .bottomTrailing) {
                HStack(spacing: Spacing.small) {
                    trailerButtons
                    turner
                }
                .environment(\.colorScheme, .dark)
                .padding(.trailing, Spacing.page)
                .padding(.bottom, Spacing.page + Spacing.large)
            }
            .overlay(alignment: .bottom) {
                if model.items.count > 1 {
                    dots.padding(.bottom, Spacing.page + Spacing.small).environment(\.colorScheme, .dark)
                }
            }
            .containerRelativeFrame(.vertical) { height, _ in max(height * 0.86, 480) }
            .clipped()
            .onScrollVisibilityChange(threshold: 0.4) { isOnScreen = $0 }
            .onChange(of: isMuted) { trailer.setMuted(isMuted) }
            .onChange(of: model.index) { isPaused = false }
            .onDisappear { trailer.stop() }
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
                        .init(color: .clear, location: 0.5), .init(color: .black.opacity(0.6), location: 0.9),
                    ], startPoint: .top, endPoint: .bottom)
                // Into the page, whichever colour it is.
                LinearGradient(
                    stops: [
                        .init(color: Color.background.opacity(0), location: 0.88),
                        .init(color: Color.background, location: 1),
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
                .pointerLift()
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
            .pointerLift()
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

        /// Pause and sound for the trailer, while one plays.
        @ViewBuilder private var trailerButtons: some View {
            if trailer.itemID != nil, trailer.itemID == model.item?.id, trailer.isPlaying || isPaused {
                HStack(spacing: 0) {
                    trailerButton(
                        isPaused ? "play.fill" : "pause.fill",
                        isPaused
                            ? String(localized: "Play Trailer", bundle: .module, comment: "Button.")
                            : String(localized: "Pause Trailer", bundle: .module, comment: "Button.")
                    ) { isPaused.toggle() }
                    trailerButton(
                        isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                        isMuted
                            ? String(localized: "Turn Sound On", bundle: .module, comment: "Button.")
                            : String(localized: "Turn Sound Off", bundle: .module, comment: "Button.")
                    ) { isMuted.toggle() }
                }
                .foregroundStyle(.white)
                .glassEffect(.regular, in: .capsule)
                .transition(.opacity)
            }
        }

        private func trailerButton(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
            Button(action: action) {
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .semibold))
                    .frame(width: 38, height: 38)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help(label)
            .accessibilityLabel(label)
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

    /// Home's tiles for the server's libraries: one size and one style, each with its symbol and name.
    struct MacLibraryTiles: View {
        @Environment(\.macLibraries) private var libraries
        @Environment(\.openMacPage) private var open

        private struct Tile: Identifiable {
            let library: BaseItemDto
            let id: String
        }

        var body: some View {
            let tiles = libraries.compactMap { library in library.id.map { Tile(library: library, id: $0) } }
                .sorted { MacPageEntry.rank($0.library.macPage) < MacPageEntry.rank($1.library.macPage) }
            if !tiles.isEmpty {
                VStack(alignment: .leading, spacing: Spacing.small) {
                    RowHeader(
                        String(localized: "My Media", bundle: .module, comment: "Home row of the server's libraries."))
                    // One row while they fit at a comfortable width, and more rows beyond that.
                    LazyVGrid(
                        columns: Array(
                            repeating: GridItem(.flexible(), spacing: Spacing.small), count: min(tiles.count, 7)),
                        spacing: Spacing.small
                    ) {
                        ForEach(tiles) { tile in
                            MacLibraryTile(library: tile.library) { open(tile.library.macPage) }
                        }
                    }
                }
                .padding(.horizontal, Spacing.page)
            }
        }
    }

    /// One library: its name on the app's own colour, the same on every tile, with its symbol large and faint behind.
    private struct MacLibraryTile: View {
        let library: BaseItemDto
        let open: () -> Void
        @State private var isPointerInside = false
        @Environment(\.accent) private var accent
        @Environment(\.colorScheme) private var scheme

        private var shape: RoundedRectangle { .rect(cornerRadius: 16, style: .continuous) }

        var body: some View {
            Button(action: open) {
                Text(library.name ?? "")
                    .font(.system(size: 17, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .foregroundStyle(.white)
                    .padding(Spacing.medium)
                    .frame(maxWidth: .infinity, minHeight: 104, alignment: .bottomLeading)
                    .background {
                        colour.overlay(alignment: .topTrailing) {
                            Image(systemName: MacPageEntry.symbol(of: library.collectionType))
                                .font(.system(size: 64, weight: .medium))
                                .foregroundStyle(.white.opacity(isPointerInside ? 0.34 : 0.2))
                                .rotationEffect(.degrees(-8))
                                .offset(x: 10, y: -4)
                                .accessibilityHidden(true)
                        }
                    }
                    .clipShape(shape)
                    .overlay { shape.strokeBorder(.white.opacity(isPointerInside ? 0.45 : 0.1)) }
                    .contentShape(shape)
            }
            .buttonStyle(.card)
            .pointerLift()
            .animation(.easeOut(duration: 0.15), value: isPointerInside)
            .onHover { isPointerInside = $0 }
        }

        /// The theme's colour from Settings, deep enough at both ends for white words.
        private var colour: some View {
            LinearGradient(
                colors: [
                    accent.mix(with: .black, by: scheme == .dark ? 0.3 : 0.12),
                    accent.mix(with: .black, by: scheme == .dark ? 0.68 : 0.42),
                ], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }

    /// A grid's heading on the Mac: its name, how many titles it has, its filters, and one picked at random.
    struct MacGridHeader<Filters: View, Sort: View>: View {
        let model: LibraryModel
        @ViewBuilder let filters: () -> Filters
        @ViewBuilder let sort: () -> Sort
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
                            systemImage: "shuffle"
                        )
                        .macChip()
                    }
                    .buttonStyle(.plain)
                    .fixedSize()
                }
                sort().fixedSize()
            }
            .padding(.horizontal, Spacing.page)
            .padding(.vertical, Spacing.xSmall)
        }
    }
#endif
