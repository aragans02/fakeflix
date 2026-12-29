import Foundation
import JellyfinAPI
import SerafinDesign

/// An item as screens show it: the card to draw, and the server's item behind it.
///
/// SwiftUI copies and compares the items cards are made from every time it updates them. The server's item is about
/// 2 KB with dozens of references, so it's kept in a box: a copy of an item copies one reference, and two copies of
/// the same item compare equal without comparing the server's item field by field.
struct MediaItem: Identifiable, Hashable, Sendable {
    /// What cards and headers draw.
    var card: MediaCard
    private var box: SourceBox?
    /// The pictures saved with the item's download, for an item shown from what was saved with it rather than from
    /// the server, whose pictures it draws instead of the server's. Nil for an item from the server or the samples.
    var savedArtwork: SavedArtwork?

    /// An item with its card and, from the server, its item. Nil for the built-in samples, which draw generated art.
    ///
    /// - Parameter savedArtwork: For an item shown from what was saved with its download, the pictures saved with it.
    init(card: MediaCard, source: BaseItemDto?, savedArtwork: SavedArtwork? = nil) {
        self.card = card
        box = source.map(SourceBox.init)
        self.savedArtwork = savedArtwork
    }

    /// The server's item, for its artwork. Nil for the built-in samples, which draw generated art instead.
    var source: BaseItemDto? {
        get { box?.item }
        set { box = newValue.map(SourceBox.init) }
    }

    var id: String { card.id }

    /// Whether the item is shown from what was saved with its download rather than from the server, as with no
    /// connection. It plays from its file, and nothing that needs the server is offered for it.
    var isSaved: Bool { savedArtwork != nil }

    static func == (lhs: Self, rhs: Self) -> Bool {
        guard lhs.card == rhs.card, lhs.savedArtwork == rhs.savedArtwork else { return false }
        return lhs.box === rhs.box || lhs.box?.item == rhs.box?.item
    }

    /// Hashes the card alone, which two equal items always share.
    func hash(into hasher: inout Hasher) {
        hasher.combine(card)
    }

    /// The server's item, shared by every copy of a ``MediaItem``.
    private final class SourceBox: Sendable {
        let item: BaseItemDto

        init(_ item: BaseItemDto) {
            self.item = item
        }
    }
}

extension MediaItem {
    /// The server's item as a card, or nil when it is a kind Fakeflix doesn't show, or has no ID.
    init?(_ item: BaseItemDto) {
        guard let id = item.id, !id.isEmpty, let kind = MediaCard.Kind(item.type) else { return nil }
        let userData = item.userData
        var progress = (userData?.playedPercentage ?? 0) / 100
        if progress == 0, let position = userData?.playbackPositionTicks, let length = item.runTimeTicks, length > 0 {
            progress = Double(position) / Double(length)
        }
        var episode: MediaCard.EpisodeInfo?
        if kind == .episode, let seriesID = item.seriesID {
            episode = MediaCard.EpisodeInfo(
                seriesID: seriesID,
                seriesTitle: item.seriesName ?? "",
                seasonNumber: item.parentIndexNumber ?? 0,
                episodeNumber: item.indexNumber ?? 0
            )
        }
        card = MediaCard(
            id: id,
            kind: kind,
            title: item.name ?? "",
            year: item.productionYear,
            // Zero means the server never measured the file, not that it's empty.
            runtime: item.runTimeTicks.flatMap { $0 > 0 ? .milliseconds($0 / 10_000) : nil },
            rating: item.officialRating,
            progress: progress,
            isPlayed: userData?.isPlayed ?? false,
            isFavourite: userData?.isFavorite ?? false,
            overview: item.overview.map(PlainText.init).flatMap(\.text),
            episode: episode
        )
        source = item
    }

    /// The server's items as cards, leaving out kinds Fakeflix doesn't show.
    static func from(_ items: [BaseItemDto]) -> [MediaItem] {
        items.compactMap(MediaItem.init)
    }

    /// What's new in a library, as cards for Home's latest row.
    ///
    /// The server gathers several new episodes of one season into that season. "Season 2" alone doesn't say which
    /// show is new, so the season stands for its series. Each item appears once.
    static func latest(_ items: [BaseItemDto]) -> [MediaItem] {
        var seen: Set<String> = []
        return items.compactMap { item in
            let shown = item.type == .season ? series(of: item) ?? item : item
            guard let mediaItem = MediaItem(shown), seen.insert(mediaItem.id).inserted else { return nil }
            return mediaItem
        }
    }

    /// The series a season or an episode belongs to, made from what the season or episode says about it, or nil when
    /// that leaves it without a name, or without a poster when `requiresPoster`. The parent artwork is usually the
    /// series', so the series keeps its backdrop and logo for Home's hero, and the date added says how new it is.
    static func series(of season: BaseItemDto, requiresPoster: Bool = true) -> BaseItemDto? {
        guard let id = season.seriesID, !id.isEmpty, let name = season.seriesName else { return nil }
        let poster = season.seriesPrimaryImageTag
        guard poster != nil || !requiresPoster else { return nil }
        var series = BaseItemDto(
            id: id, imageTags: poster.map { [ImageType.primary.rawValue: $0] }, name: name, type: .series)
        series.parentBackdropItemID = season.parentBackdropItemID
        series.parentBackdropImageTags = season.parentBackdropImageTags
        series.parentLogoItemID = season.parentLogoItemID
        series.parentLogoImageTag = season.parentLogoImageTag
        series.dateCreated = season.dateCreated
        series.dateLastMediaAdded = season.dateLastMediaAdded ?? season.dateCreated
        return series
    }
}

extension MediaItem {
    /// For an episode, its show, made from what the episode says about it so the show's screen can show its hero at
    /// once; nil for anything else, or an episode that doesn't name its show.
    var show: MediaItem? {
        guard card.kind == .episode else { return nil }
        guard let source else {
            // A sample episode's show is one of the samples.
            return MockMedia.series(of: card).map { MediaItem(card: $0, source: nil) }
        }
        return Self.series(of: source, requiresPoster: false).flatMap(MediaItem.init)
    }

    /// For an episode, the season it's in, or nil when it doesn't say.
    var seasonID: String? {
        guard card.kind == .episode else { return nil }
        guard let source else { return SampleMediaSource.seasonID(ofEpisode: id) }
        return source.seasonID.flatMap { $0.isEmpty ? nil : $0 }
    }
}

extension MediaCard.Kind {
    /// The card kind for a server item kind, or nil for kinds Fakeflix doesn't show, such as music or folders.
    init?(_ type: BaseItemKind?) {
        switch type {
        case .movie: self = .movie
        case .series: self = .series
        case .season: self = .season
        case .episode: self = .episode
        case .boxSet: self = .collection
        default: return nil
        }
    }
}

/// A server's description as plain text.
///
/// Overviews come from metadata providers and sometimes carry HTML. Fakeflix never renders it: tags are dropped,
/// the few common entities are decoded, and line breaks are kept.
struct PlainText {
    /// The text, or nil when nothing is left.
    let text: String?

    init(_ html: String) {
        var text = html.replacingOccurrences(
            of: "<br\\s*/?>", with: "\n", options: [.regularExpression, .caseInsensitive])
        text = text.replacingOccurrences(of: "</p>", with: "\n\n", options: .caseInsensitive)
        text = text.replacingOccurrences(of: "<[^>]*>", with: "", options: .regularExpression)
        // Ampersands go last, so "&amp;lt;" becomes "&lt;" rather than "<".
        let entities = [
            ("&nbsp;", " "), ("&quot;", "\""), ("&#39;", "'"), ("&apos;", "'"), ("&lt;", "<"), ("&gt;", ">"),
            ("&amp;", "&"),
        ]
        for (entity, character) in entities {
            text = text.replacingOccurrences(of: entity, with: character)
        }
        text = text.replacingOccurrences(of: "\n{3,}", with: "\n\n", options: .regularExpression)
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        self.text = trimmed.isEmpty ? nil : trimmed
    }
}

extension Genre {
    /// A genre from the server's list, or nil without an ID or a name.
    init?(_ item: BaseItemDto) {
        guard let id = item.id, !id.isEmpty, let name = item.name, !name.isEmpty else { return nil }
        let counts = [item.movieCount, item.seriesCount].compactMap { $0 }
        self.init(id: id, name: name, count: counts.isEmpty ? nil : counts.reduce(0, +))
    }
}
