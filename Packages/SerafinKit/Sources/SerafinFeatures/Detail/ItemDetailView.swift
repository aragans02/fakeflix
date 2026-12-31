import NukeUI
import SerafinCore
import SerafinDesign
import SwiftUI

/// A movie, show or episode: the hero header, the overview, then the rows below.
///
/// A show's page follows the TV app: its episodes come first, one season at a time under a season menu, then cast and
/// crew, similar titles and the information columns.
struct ItemDetailView: View {
    @State private var model: ItemDetailModel
    @Environment(\.media) private var media
    @Environment(MediaActions.self) private var actions
    @Environment(\.zoomNamespace) private var zoom
    @Environment(AppSession.self) private var session: AppSession?
    @Environment(DownloadCenter.self) private var downloads: DownloadCenter?
    @Environment(\.themeEverywhere) private var themeEverywhere
    @Environment(\.accent) private var accent
    private let zoomSource: String?
    private let arrivesFromHomeHero: Bool

    /// Creates the screen.
    ///
    /// - Parameters:
    ///   - id: The movie, series or episode.
    ///   - preview: The item as the card that opened the screen showed it, whose watched and favorite marks the
    ///     navigation bar shows until the details load.
    ///   - zoomSource: What the card the screen zooms in from is keyed by, when not the item's ID.
    init(id: String, preview: MediaItem? = nil, zoomSource: String? = nil) {
        _model = State(initialValue: ItemDetailModel(id: id, preview: preview))
        self.zoomSource = zoomSource ?? id
        arrivesFromHomeHero = false
    }

    /// Creates a show's screen listing one of its seasons, for a link to the season. Nothing on screen shows the show
    /// to zoom in from.
    ///
    /// - Parameters:
    ///   - seriesID: The show.
    ///   - seasonID: The season to list.
    init(seriesID: String, seasonID: String) {
        _model = State(initialValue: ItemDetailModel(id: seriesID, seasonID: seasonID))
        zoomSource = nil
        arrivesFromHomeHero = false
    }

    /// Creates the screen for an item featured in Home's hero, which it zooms in from, showing the item at once.
    ///
    /// - Parameters:
    ///   - item: The featured movie or show, or the show of a featured episode.
    ///   - playable: For a show, the episode its Play button starts, when the hero knows it.
    ///   - heroID: The hero page the screen zooms out of: the featured item's identifier.
    init(featured item: MediaItem, playable: MediaItem?, heroID: String) {
        _model = State(initialValue: ItemDetailModel(showing: item, playable: playable))
        zoomSource = HomeHeroLayout.zoomID(for: heroID)
        arrivesFromHomeHero = true
    }

    var body: some View {
        Group {
            switch model.phase {
            case .loading:
                Skeleton(.detail)
            case .failed(let message):
                FailureState(message: message) { Task { await model.load(from: media) } }
            case .loaded(let details):
                DetailContent(details: details, model: model, arrivesFromHomeHero: arrivesFromHomeHero)
            }
        }
        .background(Color.background)
        .zoomTransition(from: zoomSource, in: zoom)
        .task(id: actions.revision) {
            await model.load(from: media)
            // Once the server answers, what it couldn't say before: whether the account may download, and any picture
            // the item's download is missing.
            if let downloads, let item = model.details?.item, !model.showsSavedDetails {
                await downloads.checkPermissionIfUnknown()
                await downloads.saveMissingArtwork(of: item)
            }
        }
        .onChange(of: downloads?.state(of: model.id) == .notDownloaded) { _, isGone in
            // A page showing what was saved with a download that's just been deleted loads again, from the server or
            // to say it can't be reached, rather than offering a Play that has nothing to play.
            if isGone, model.showsSavedDetails {
                Task { await model.load(from: media) }
            }
        }
        .toolbar {
            // From the first frame when a card opened the screen, so the buttons come in with it, as from Home's hero.
            if let item = model.details?.item ?? model.preview {
                DetailToolbar(
                    item: item,
                    canRefreshMetadata: model.canRefreshMetadata,
                    shareURL: session?.account.flatMap { item.webLink(on: $0.server.sharingAddress) },
                    season: model.selectedSeason,
                    seasonEpisodes: model.selectedSeasonID.flatMap { model.episodes[$0] }
                )
            }
        }
        // The artwork's colour once it's known, neutral until then: never the chosen accent, which would show for a
        // moment and then change.
        // With the theme colour everywhere, the theme's; otherwise the artwork's.
        .tint(themeEverywhere ? accent : model.tint ?? ArtworkTint.neutral)
    }
}

/// The scrolling page under the hero.
private struct DetailContent: View {
    let details: ItemDetails
    let model: ItemDetailModel
    let arrivesFromHomeHero: Bool
    /// The hero's size, which decides how wide a backdrop to ask for.
    @State private var heroSize: CGSize = .zero
    /// Whether the page has been scrolled at all, which brings the top edge's blur over what passes under the
    /// navigation bar.
    @State private var isScrolled = false
    /// Where the top safe area ends, below the navigation bar, which the hero's text and pill fade out before
    /// reaching.
    @State private var safeAreaTop: CGFloat = 0
    @Environment(PlaybackCoordinator.self) private var playback
    @Environment(\.playerZoomNamespace) private var playerZoom
    @Environment(\.media) private var media
    @Environment(\.artwork) private var artwork
    @Environment(\.themeEverywhere) private var themeEverywhere
    @Environment(\.accent) private var accent
    @Environment(\.displayScale) private var displayScale
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.xLarge) {
                hero
                about
                if isSeries {
                    episodes
                    cast
                    similar
                } else {
                    chapters
                    cast
                    moreEpisodes
                    similar
                }
                InformationColumns(columns: details.information)
                    .padding(.horizontal, Spacing.page)
            }
            .padding(.bottom, Spacing.xLarge)
            .heroScrollContent()
        }
        // The hero runs under the navigation bar, whose glass back button floats over the artwork.
        .ignoresSafeArea(edges: .top)
        .onScrollGeometryChange(for: CGFloat.self) { geometry in
            geometry.contentOffset.y + geometry.contentInsets.top
        } action: { _, offset in
            let scrolled = HomeHeroLayout.isScrolled(offset: offset, wasScrolled: isScrolled)
            if scrolled != isScrolled {
                isScrolled = scrolled
            }
        }
        .onGeometryChange(for: CGFloat.self) {
            $0.safeAreaInsets.top
        } action: {
            safeAreaTop = $0
        }
        .environment(\.heroSafeAreaTop, safeAreaTop)
        // Anything scrolling up under the navigation bar softens into it, as on Home. At rest the artwork runs clear to
        // the top, and while the screen zooms in the effect would show as a band across the top, so it stays hidden.
        .scrollEdgeEffectStyle(.soft, for: .top)
        .scrollEdgeEffectHidden(!isScrolled, for: .top)
        // Each season's picture downloads ahead, at the hero's size, so picking a season never waits for it.
        .task(id: SeasonPrefetch(seasons: details.seasons.map(\.id), hero: heroGeometry)) {
            model.prefetchSeasonArtwork(artwork: artwork, hero: heroGeometry)
        }
        .onChange(of: heroGeometry.isCompact) {
            model.heroChanged(to: heroGeometry, artwork: artwork)
        }
    }

    private var isSeries: Bool {
        details.item.card.kind == .series
    }

    private var hero: some View {
        ItemArtwork(
            details.item, role: .backdrop, width: ArtworkMemory.backdropWidth(for: details.item.id, filling: heroSize),
            onLoad: { [model] in model.backdropLoaded($0) }
        ) { backdrop in
            ItemArtwork(details.item, role: .logo, width: HomeHeroPage.logoWidth) { logo in
                HeroHeader(
                    card: playCard,
                    // A picked season's own picture, once it has one; the show's otherwise.
                    backdrop: model.seasonArtwork?.image ?? backdrop,
                    logo: logo,
                    tint: themeEverywhere ? accent : model.tint ?? ArtworkTint.neutral,
                    playZoomNamespace: playerZoom,
                    startOver: {
                        playback.play(playable, from: .beginning, zoomSource: pillZoom)
                    },
                    arrivesFromHomeHero: arrivesFromHomeHero,
                    badges: model.badges,
                    nextEpisode: isSeries ? model.playable?.card : nil,
                    artworkID: model.seasonArtwork?.seasonID ?? details.item.id,
                    artworkAnchor: model.seasonArtwork?.isPoster == true ? .top : .center,
                    ratings: heroRatings,
                    actions: heroActions
                ) {
                    playback.play(playable, zoomSource: pillZoom)
                }
            }
        }
        .onGeometryChange(for: CGSize.self) {
            $0.size
        } action: {
            heroSize = $0
        }
    }

    /// The title's scores and when it would end, which the Mac's wide header has room for.
    private var heroRatings: AnyView? {
        #if targetEnvironment(macCatalyst)
            AnyView(MacHeroRatings(item: details.item))
        #else
            nil
        #endif
    }

    /// The Mac's buttons beside Play, which other devices have in the bar.
    private var heroActions: AnyView? {
        #if targetEnvironment(macCatalyst)
            AnyView(MacHeroActions(item: details.item))
        #else
            nil
        #endif
    }

    /// What the hero's Play starts: the item, or for a show its episode.
    private var playable: MediaItem {
        model.playable ?? details.item
    }

    /// The hero's size, and whether the screen is compact, which decide the size and kind of a season's picture.
    private var heroGeometry: ItemDetailModel.HeroGeometry {
        ItemDetailModel.HeroGeometry(size: heroSize, scale: displayScale, isCompact: sizeClass != .regular)
    }

    /// The play pill's zoom source, so the player grows out of it.
    private var pillZoom: String {
        HeroHeader.playZoomID(for: playCard.id)
    }

    /// The card the hero describes. A show's pill resumes or starts the episode Play opens, so it shows that
    /// episode's progress.
    private var playCard: MediaCard {
        var card = details.item.card
        if isSeries, let next = model.playable?.card, next.kind == .episode {
            card.progress = next.progress
            card.runtime = next.runtime
        }
        return card
    }

    /// The overview, kept to a readable line length on wide screens. A show's is kept to three lines, with More for
    /// the rest. Genres are listed under Information.
    @ViewBuilder private var about: some View {
        if let overview = details.item.card.overview {
            Group {
                if isSeries {
                    ExpandableText(overview, lineLimit: 3)
                } else {
                    Text(overview)
                }
            }
            .typography(.body)
            .foregroundStyle(.textPrimary)
            .textSelection(.enabled)
            .frame(maxWidth: 680, alignment: .leading)
            .padding(.horizontal, Spacing.page)
        }
    }

    /// A show's episodes, one season at a time.
    @ViewBuilder private var episodes: some View {
        if let selected = model.selectedSeasonID {
            EpisodesSection(
                seasons: details.seasons,
                selection: Binding {
                    selected
                } set: { seasonID in
                    model.selectSeason(seasonID, from: media, artwork: artwork, hero: heroGeometry)
                },
                model: model
            ) {
                model.followSelectedSeason(from: media, artwork: artwork, hero: heroGeometry)
            }
        }
    }

    @ViewBuilder private var chapters: some View {
        if !details.chapters.isEmpty {
            MediaRow(
                String(localized: "Chapters", bundle: .module, comment: "Row of a movie's or episode's chapters."),
                style: .landscape,
                items: details.chapters
            ) { chapter in
                ChapterLink(chapter: chapter, item: details.item)
            }
        }
    }

    @ViewBuilder private var cast: some View {
        if !details.cast.isEmpty {
            MediaRow(
                String(localized: "Cast & Crew", bundle: .module, comment: "Row of an item's cast and crew."),
                style: .people,
                items: details.cast
            ) { person in
                PersonLink(person: person)
            }
        }
    }

    @ViewBuilder private var moreEpisodes: some View {
        if !details.seasonEpisodes.isEmpty {
            MediaRow(
                String(localized: "More Episodes", bundle: .module, comment: "Row of other episodes."),
                style: .landscape,
                items: details.seasonEpisodes
            ) { LandscapeLink(item: $0) }
        }
    }

    @ViewBuilder private var similar: some View {
        if !details.similar.isEmpty {
            MediaRow(
                String(localized: "More Like This", bundle: .module, comment: "Row of similar titles."),
                style: .posters,
                items: details.similar
            ) { PosterLink(item: $0) }
        }
    }
}

/// What the season pictures were prefetched for: the seasons, at one hero size.
private struct SeasonPrefetch: Equatable {
    let seasons: [String]
    let hero: ItemDetailModel.HeroGeometry
}

/// A show's episodes, one season at a time: the season menu, then a row of episode cards on a phone, with the next
/// one peeking in, or two columns of them on a wider screen.
private struct EpisodesSection: View {
    let seasons: [ShowSeason]
    @Binding var selection: String
    let model: ItemDetailModel
    /// Loads the season's episodes again after they failed to.
    let retry: () -> Void
    @Environment(\.media) private var media
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.small) {
            SeasonMenu(seasons: seasons.map(\.menuEntry), selection: $selection)
                .padding(.horizontal, Spacing.page)
                .sensoryFeedback(.selection, trigger: selection)
            if let episodes = model.episodes[selection] {
                if episodes.isEmpty {
                    Text(
                        String(
                            localized: "No episodes in this season yet.", bundle: .module,
                            comment: "Shown under the season menu for a season with no episodes.")
                    )
                    .typography(.body)
                    .foregroundStyle(.textSecondary)
                    .padding(.horizontal, Spacing.page)
                } else if sizeClass == .regular {
                    EpisodeGrid(episodes: episodes)
                } else {
                    // A season's row starts afresh, at its episode to watch next.
                    EpisodeRow(episodes: episodes, start: model.startingEpisode(in: selection))
                        .id(selection)
                }
            } else if model.failedSeasons.contains(selection) {
                SeasonFailure(retry: retry)
                    .padding(.horizontal, Spacing.page)
            } else {
                EpisodePlaceholders()
                    .task(id: selection) { await model.loadEpisodes(of: selection, from: media) }
            }
        }
    }
}

extension ShowSeason {
    /// The season as its show's season menu lists it, with how many episodes it has.
    var menuEntry: SeasonMenu.Season {
        SeasonMenu.Season(
            id: id,
            title: title,
            detail: episodeCount.map { count in
                String(
                    localized: "\(count) episodes", bundle: .module,
                    comment: "How many episodes a season has, under its name in the season menu, such as 10 episodes.")
            }
        )
    }
}

/// A season's episodes in a row that scrolls sideways, each card about four fifths of the row wide so the next one
/// peeks in. It starts at the episode to watch next.
///
/// Every card shows its whole synopsis, and the row is as tall as the season's longest needs: each card's words get the
/// height of the tallest, measured hidden, so the lazy row never changes height as it scrolls.
private struct EpisodeRow: View {
    let episodes: [MediaItem]
    let start: String?
    @State private var position = ScrollPosition(idType: String.self)
    /// How wide the cards are, as laid out, which the hidden measure of their words matches.
    @State private var laidOutWidth: CGFloat = 0
    @State private var textHeight: CGFloat?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: Spacing.small) {
                ForEach(episodes) { episode in
                    EpisodeLink(item: episode, textHeight: textHeight)
                        .containerRelativeFrame(.horizontal) { length, _ in cardWidth(in: length) }
                        .onGeometryChange(for: CGFloat.self) {
                            $0.size.width
                        } action: {
                            laidOutWidth = $0
                        }
                }
            }
            .scrollTargetLayout()
        }
        .background(alignment: .topLeading) {
            if laidOutWidth > 0 {
                EpisodeCard<EmptyView>.textHeight(of: episodes.map(\.card)) { textHeight = $0 }
                    .frame(width: laidOutWidth)
            }
        }
        .contentMargins(.horizontal, Spacing.page, for: .scrollContent)
        .scrollTargetBehavior(.viewAligned)
        .scrollPosition($position, anchor: .leading)
        .onAppear {
            if let start, start != episodes.first?.id {
                position.scrollTo(id: start, anchor: .leading)
            }
        }
    }

    /// About four fifths of the row, or more at accessibility text sizes, where the words need the room.
    private func cardWidth(in length: CGFloat) -> CGFloat {
        max((length - Spacing.page) * (dynamicTypeSize.isAccessibilitySize ? 0.9 : 0.8), 0)
    }
}

/// A season's episodes in two columns, for iPad, each with its whole synopsis: a row of the grid is as tall as its
/// longer card.
private struct EpisodeGrid: View {
    let episodes: [MediaItem]

    /// Two columns on iPad, and on the Mac as many as fit.
    static var columns: [GridItem] {
        #if targetEnvironment(macCatalyst)
            [GridItem(.adaptive(minimum: 300), spacing: Spacing.large, alignment: .top)]
        #else
            Array(repeating: GridItem(.flexible(), spacing: Spacing.large, alignment: .top), count: 2)
        #endif
    }

    var body: some View {
        LazyVGrid(
            columns: EpisodeGrid.columns,
            spacing: Spacing.large
        ) {
            ForEach(episodes) { episode in
                EpisodeLink(item: episode)
            }
        }
        .padding(.horizontal, Spacing.page)
    }
}

/// Where a season's episodes go while they load, laid out as the row or grid they stand in for.
private struct EpisodePlaceholders: View {
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        Group {
            if sizeClass == .regular {
                LazyVGrid(
                    columns: EpisodeGrid.columns,
                    spacing: Spacing.large
                ) {
                    ForEach(0..<4, id: \.self) { _ in
                        SkeletonCard(aspectRatio: 16 / 9)
                    }
                }
                .padding(.horizontal, Spacing.page)
            } else {
                // In a row of its own, as the episodes are: sized against the page instead, cards four fifths of its
                // width would widen the page, and with it the cards, on every pass.
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: Spacing.small) {
                        ForEach(0..<3, id: \.self) { _ in
                            SkeletonCard(aspectRatio: 16 / 9)
                                .containerRelativeFrame(.horizontal) { length, _ in
                                    max((length - Spacing.page) * 0.8, 0)
                                }
                        }
                    }
                }
                .contentMargins(.horizontal, Spacing.page, for: .scrollContent)
                .scrollDisabled(true)
            }
        }
        .redacted(reason: .placeholder)
        .accessibilityHidden(true)
    }
}

/// Says a season's episodes didn't load, with Try Again.
private struct SeasonFailure: View {
    let retry: () -> Void

    var body: some View {
        HStack(spacing: Spacing.small) {
            Text(
                String(
                    localized: "These episodes didn't load.", bundle: .module,
                    comment: "Shown under the season menu when a season's episodes fail to load.")
            )
            .typography(.body)
            .foregroundStyle(.textSecondary)
            Button(
                String(localized: "Try Again", bundle: .module, comment: "Button that retries a request."),
                action: retry
            )
            .buttonStyle(.bordered)
        }
    }
}

/// A chapter's card, which plays the item from the chapter's start.
private struct ChapterLink: View {
    let chapter: Chapter
    let item: MediaItem
    @Environment(PlaybackCoordinator.self) private var playback
    @Environment(\.artwork) private var artwork
    @Environment(\.displayScale) private var scale
    @State private var width: CGFloat = 0

    var body: some View {
        Button {
            playback.play(item, from: .position(chapter.start))
        } label: {
            picture { image in
                ThumbnailCard(
                    title: chapter.name, caption: chapter.startText, image: image,
                    // A chapter the file has no picture for shows its number instead.
                    number: chapter.imageTag == nil ? chapter.index + 1 : nil)
            }
            .onGeometryChange(for: CGFloat.self) {
                $0.size.width
            } action: {
                width = $0
            }
        }
        .buttonStyle(.card)
        .accessibilityHint(
            String(
                localized: "Plays from this chapter", bundle: .module,
                comment: "Hint on a chapter card, which plays the movie or episode from the chapter's start."))
    }

    @ViewBuilder private func picture(@ViewBuilder content: @escaping (Image?) -> some View) -> some View {
        if let artwork, width > 0,
            let request = artwork.request(
                chapter: chapter.index, of: item.id, tag: chapter.imageTag, width: width, scale: scale)
        {
            LazyImage(request: request) { state in content(state.image) }
                .pipeline(artwork.pipeline)
        } else {
            content(nil)
        }
    }
}

/// Mark as Watched and Favourite as glass buttons in the navigation bar, then a More menu with Mark as Unwatched, the
/// download item, or for a show Download Season and Download Next Unwatched, Refresh Metadata for administrators, and
/// Share. An item shown from what was saved with its download has Mark as Watched, Mark as Unwatched and the download
/// item, since the rest needs the server; a mark made then reaches the server once it answers.
private struct DetailToolbar: ToolbarContent {
    let item: MediaItem
    let canRefreshMetadata: Bool
    let shareURL: URL?
    /// For a show, the season its page lists.
    let season: ShowSeason?
    /// The listed season's episodes, once they've loaded.
    let seasonEpisodes: [MediaItem]?
    @Environment(\.media) private var media
    @Environment(MediaActions.self) private var actions
    @Environment(DownloadCenter.self) private var downloads: DownloadCenter?

    var body: some ToolbarContent {
        #if !targetEnvironment(macCatalyst)
            markButtons
        #endif
        downloadButton
        if offersUnwatched || offersRefresh || shareURL != nil {
            moreMenu
        }
    }

    /// Download, shown in the bar rather than in More: a film's or an episode's state, or a show's season and next
    /// episodes.
    @ToolbarContentBuilder private var downloadButton: some ToolbarContent {
        if let downloads, offersDownload {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    DownloadMenuItem(item: item, downloads: downloads)
                } label: {
                    DownloadStateIcon(state: downloads.state(of: item.id))
                }
            }
        } else if let downloads, offersShowDownloads {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    ShowDownloadMenuItems(
                        show: item, season: season, seasonEpisodes: seasonEpisodes, downloads: downloads)
                } label: {
                    Label(
                        String(localized: "Download", bundle: .module, comment: "Menu item that downloads a video."),
                        systemImage: "arrow.down.circle")
                }
            }
        }
    }

    /// Mark as Watched, and Favourite for an item from the server.
    private var markButtons: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Button {
                Task { await actions.setPlayed(!item.card.isWatched, for: item, in: media) }
            } label: {
                Label(
                    item.card.isWatched ? Self.markUnwatched : Self.markWatched,
                    // Filled only once it's watched: a film started again shows as in progress.
                    systemImage: item.card.isWatched ? "checkmark.circle.fill" : "checkmark.circle"
                )
            }
            if !item.isSaved {
                Button {
                    Task { await actions.setFavourite(!item.card.isFavourite, for: item, in: media) }
                } label: {
                    Label(
                        item.card.isFavourite
                            ? String(
                                localized: "Remove from Favourites", bundle: .module,
                                comment: "Button and menu item that takes an item out of the favourites.")
                            : String(
                                localized: "Add to Favourites", bundle: .module,
                                comment: "Button and menu item that adds an item to the favourites."),
                        systemImage: item.card.isFavourite ? "heart.fill" : "heart"
                    )
                }
            }
        }
    }

    /// The More menu.
    private var moreMenu: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Menu {
                if offersUnwatched {
                    Button {
                        Task { await actions.setPlayed(false, for: item, in: media) }
                    } label: {
                        Label(Self.markUnwatched, systemImage: "circle")
                    }
                }
                if offersRefresh {
                    Button {
                        Task { await actions.refreshMetadata(of: item, in: media) }
                    } label: {
                        Label(
                            String(
                                localized: "Refresh Metadata", bundle: .module,
                                comment: "Menu item that asks the server to look up an item's details again."),
                            systemImage: "arrow.clockwise"
                        )
                    }
                }
                if let shareURL {
                    ShareLink(item: shareURL, subject: Text(item.card.title)) {
                        Label(
                            String(localized: "Share", bundle: .module, comment: "Menu item that shares a link."),
                            systemImage: "square.and.arrow.up"
                        )
                    }
                }
            } label: {
                Label(
                    String(localized: "More", bundle: .module, comment: "Menu of more things to do with an item."),
                    systemImage: "ellipsis")
            }
        }
    }

    /// Whether the menu offers Mark as Unwatched: for an item played, or part watched, which either way goes back to
    /// unwatched.
    private var offersUnwatched: Bool {
        item.card.isPlayed || item.card.isInProgress
    }

    /// Whether the menu offers the download item, for a movie or an episode.
    private var offersDownload: Bool {
        downloads?.offersDownloadItem(for: item) ?? false
    }

    /// Whether the menu offers downloading a show's episodes: for a show from the server, for an account allowed to
    /// download.
    private var offersShowDownloads: Bool {
        guard let downloads, item.card.kind == .series, item.source != nil else { return false }
        return downloads.isAllowed
    }

    private var offersRefresh: Bool {
        canRefreshMetadata && !item.isSaved
    }

    static var markWatched: String {
        String(
            localized: "Mark as Watched", bundle: .module, comment: "Button and menu item that marks an item watched.")
    }

    static var markUnwatched: String {
        String(
            localized: "Mark as Unwatched", bundle: .module,
            comment: "Button and menu item that marks an item not watched.")
    }
}

extension MediaItem {
    /// The item's page in the Jellyfin web app on `server`, for sharing, or nil when the item isn't from a server.
    func webLink(on serverURL: URL) -> URL? {
        guard let source, let id = source.id, ItemID.isPlain(id), let serverID = source.serverID,
            ItemID.isPlain(serverID)
        else { return nil }
        // The web app routes after the fragment, which a URL's own path and query can't carry.
        return URL(string: serverURL.appending(path: "web/").absoluteString + "#/details?id=\(id)&serverId=\(serverID)")
    }
}

#if DEBUG
    #Preview("Movie") {
        TabStack { ItemDetailView(id: "movie-the-general") }
            .previewEnvironment()
    }

    #Preview("Show, one season") {
        TabStack { ItemDetailView(id: "series-caminandes") }
            .previewEnvironment()
    }

    #Preview("Show, sixteen seasons, dark") {
        TabStack { ItemDetailView(id: "series-oz") }
            .previewEnvironment()
            .preferredColorScheme(.dark)
    }

    #Preview("Show with Specials, largest text") {
        TabStack { ItemDetailView(id: "series-sherlock-holmes") }
            .previewEnvironment()
            .dynamicTypeSize(.accessibility5)
    }

    #Preview("Show on a link to its Specials") {
        TabStack { ItemDetailView(seriesID: "series-sherlock-holmes", seasonID: "series-sherlock-holmes-s0") }
            .previewEnvironment()
    }

    #Preview("Episode, largest text") {
        TabStack { ItemDetailView(id: "series-caminandes-s1e2") }
            .previewEnvironment()
            .dynamicTypeSize(.accessibility5)
    }
#endif

/// A download's state as a bar icon: an arrow to download, a ring filling as it arrives, a tick once it's saved.
struct DownloadStateIcon: View {
    let state: DownloadCenter.ItemState

    var body: some View {
        switch state {
        case .notDownloaded:
            Label(Self.download, systemImage: "arrow.down.circle")
        case .failed:
            Label(Self.download, systemImage: "exclamationmark.arrow.circlepath")
        case .waiting, .preparing:
            Label(Self.download, systemImage: "clock.arrow.circlepath")
        case .downloading(let fraction):
            ZStack {
                Circle().stroke(.secondary.opacity(0.35), lineWidth: 2.5)
                Circle()
                    .trim(from: 0, to: fraction ?? 0.05)
                    .stroke(.tint, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Image(systemName: "stop.fill").font(.system(size: 7))
            }
            .frame(width: 20, height: 20)
            .accessibilityLabel(Self.download)
        case .finished:
            Label(
                String(localized: "Downloaded", bundle: .module, comment: "Shown once a video is saved on the device."),
                systemImage: "checkmark.circle.fill")
        }
    }

    private static var download: String {
        String(localized: "Download", bundle: .module, comment: "Menu item that downloads a video.")
    }
}
