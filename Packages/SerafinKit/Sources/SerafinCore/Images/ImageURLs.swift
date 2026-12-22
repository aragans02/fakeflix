import Foundation
import JellyfinAPI

/// Where an image is drawn, which decides which of an item's images suits it.
public enum ImageRole: Hashable, Sendable, CaseIterable {
    /// A 2:3 poster: the item's primary image, or its show's for a season without one. An episode's poster is always
    /// its show's, since an episode's own primary image is a 16:9 still.
    case poster
    /// A 16:9 card: an episode's still, otherwise a thumb, otherwise a backdrop, falling back to the show's.
    case landscape
    /// The full-bleed art behind a detail screen: the item's backdrop, otherwise its show's.
    case backdrop
    /// A 16:9 card in Continue Watching or Next Up: a thumb, otherwise a backdrop, otherwise the show's backdrop, and
    /// only then an episode's still. Never a movie's or a show's poster, which is 2:3.
    case watching
    /// The title logo: the item's own, otherwise its show's.
    case logo
}

/// Builds the addresses of item images on one server, sized for where they are drawn.
///
/// Episodes and seasons without their own art use their show's, so every card has something to show. Item IDs and
/// tags come from the server and are untrusted: an ID that is not plain letters, digits and dashes gets no URL.
public struct ImageURLs: Hashable, Sendable {
    /// The JPEG quality Fakeflix asks for at home, a balance of sharpness and size.
    public static let defaultQuality = 90
    /// The quality asked for away from home, where every byte comes through the remote connection. On a phone's
    /// screen it looks much the same at around a third of the size, as WebP.
    public static let awayQuality = 72

    /// The quality to ask for on the connection now.
    public static var currentQuality: Int {
        NetworkConditions.shared.wantsFullQualityImages ? defaultQuality : awayQuality
    }

    /// The server the images come from.
    public let serverURL: URL

    /// Creates the builder for a server.
    public init(serverURL: URL) {
        self.serverURL = serverURL
    }

    /// The address of `item`'s image for `role`, or nil when neither the item nor its show has one.
    ///
    /// - Parameters:
    ///   - role: Where the image is drawn.
    ///   - item: The item.
    ///   - maxWidth: The width to ask the server for, in pixels.
    ///   - quality: The JPEG quality to ask for.
    public func url(_ role: ImageRole, of item: BaseItemDto, maxWidth: Int, quality: Int = currentQuality) -> URL? {
        guard let source = Self.source(role, of: item) else { return nil }
        return url(itemID: source.itemID, type: source.type, tag: source.tag, maxWidth: maxWidth, quality: quality)
    }

    /// The address of one image, or nil when `itemID` is not a plain ID.
    ///
    /// - Parameters:
    ///   - itemID: The item that has the image.
    ///   - type: Which of its images.
    ///   - tag: The image's tag, which changes when the image does, so caches never serve a stale one.
    ///   - index: Which of several images of the type, as for a chapter's picture, or nil for the first.
    ///   - maxWidth: The width to ask the server for, in pixels.
    ///   - quality: The JPEG quality to ask for.
    public func url(
        itemID: String, type: ImageType, tag: String?, index: Int? = nil, maxWidth: Int, quality: Int = currentQuality
    ) -> URL? {
        guard ItemID.isPlain(itemID), index.map({ $0 >= 0 }) ?? true else { return nil }
        let path = "Items/\(itemID)/Images/\(type.rawValue)" + (index.map { "/\($0)" } ?? "")
        var components = URLComponents(url: serverURL.appending(path: path), resolvingAgainstBaseURL: false)
        var query = [
            URLQueryItem(name: "maxWidth", value: String(max(1, maxWidth))),
            URLQueryItem(name: "quality", value: String(min(max(quality, 1), 100))),
        ]
        if let tag, !tag.isEmpty {
            query.append(URLQueryItem(name: "tag", value: tag))
        }
        // Below full quality, WebP is about a third smaller than JPEG at the same look.
        if quality < Self.defaultQuality {
            query.append(URLQueryItem(name: "format", value: ImageFormat.webp.rawValue))
        }
        components?.queryItems = query
        return components?.url
    }

    /// The address of tile `index` of the trickplay thumbnails `width` pixels wide that the server made of the version
    /// `mediaSourceID` of an item, or nil when the ID isn't a plain ID or `width` or `index` can't be a tile's.
    ///
    /// The version's ID goes in the path as well as in `mediaSourceId`. Jellyfin 10.10 serves the tiles of the item in
    /// the path and ignores `mediaSourceId`, which later servers read first, and each version of an item is an item of
    /// its own whose ID is the version's, the main version's being the item's.
    public func trickplayTileURL(mediaSourceID: String, width: Int, index: Int) -> URL? {
        guard ItemID.isPlain(mediaSourceID), width > 0, index >= 0 else { return nil }
        let path = "Videos/\(mediaSourceID)/Trickplay/\(width)/\(index).jpg"
        var components = URLComponents(url: serverURL.appending(path: path), resolvingAgainstBaseURL: false)
        components?.queryItems = [URLQueryItem(name: "mediaSourceId", value: mediaSourceID)]
        return components?.url
    }

    /// The address of a user's profile picture, or nil when `userID` is not a plain ID or the user has no picture.
    ///
    /// - Parameters:
    ///   - userID: The user.
    ///   - tag: The picture's tag, which changes when the picture does, so caches never serve a stale one.
    public func userImageURL(userID: String, tag: String?) -> URL? {
        guard ItemID.isPlain(userID), let tag, !tag.isEmpty else { return nil }
        var components = URLComponents(url: serverURL.appending(path: "UserImage"), resolvingAgainstBaseURL: false)
        components?.queryItems = [
            URLQueryItem(name: "userId", value: userID),
            URLQueryItem(name: "tag", value: tag),
        ]
        return components?.url
    }

    /// One image of one item.
    struct Source: Equatable {
        let itemID: String
        let type: ImageType
        let tag: String
    }

    /// Which image suits `role` for `item`, trying the item's own images before its show's.
    static func source(_ role: ImageRole, of item: BaseItemDto) -> Source? {
        let candidates: [Source?]
        switch role {
        case .poster:
            let show = source(item.seriesID, .primary, item.seriesPrimaryImageTag)
            let album = source(item.albumID, .primary, item.albumPrimaryImageTag)
            candidates =
                switch item.type {
                case .episode: [show, own(.primary, of: item)]
                // A song shows its album's cover, the one a listener sees and changes on the server. The picture inside
                // the song's own file can be an old one or a video's still, and is loaded song by song.
                case .audio: [album, own(.primary, of: item)]
                // An audiobook part without its own picture takes its album's.
                default: [own(.primary, of: item), show, album]
                }
        case .landscape:
            candidates = [
                item.type == .episode ? own(.primary, of: item) : nil,
                own(.thumb, of: item),
                source(item.parentThumbItemID, .thumb, item.parentThumbImageTag),
                source(item.seriesID, .thumb, item.seriesThumbImageTag),
                ownBackdrop(of: item),
                source(item.parentBackdropItemID, .backdrop, item.parentBackdropImageTags?.first),
            ]
        case .backdrop:
            candidates = [
                ownBackdrop(of: item),
                source(item.parentBackdropItemID, .backdrop, item.parentBackdropImageTags?.first),
            ]
        case .watching:
            candidates = [
                own(.thumb, of: item),
                source(item.parentThumbItemID, .thumb, item.parentThumbImageTag),
                source(item.seriesID, .thumb, item.seriesThumbImageTag),
                ownBackdrop(of: item),
                source(item.parentBackdropItemID, .backdrop, item.parentBackdropImageTags?.first),
                item.type == .episode ? own(.primary, of: item) : nil,
            ]
        case .logo:
            candidates = [
                own(.logo, of: item),
                source(item.parentLogoItemID, .logo, item.parentLogoImageTag),
            ]
        }
        return candidates.lazy.compactMap { $0 }.first
    }

    private static func own(_ type: ImageType, of item: BaseItemDto) -> Source? {
        source(item.id, type, item.imageTags?[type.rawValue])
    }

    private static func ownBackdrop(of item: BaseItemDto) -> Source? {
        source(item.id, .backdrop, item.backdropImageTags?.first)
    }

    private static func source(_ itemID: String?, _ type: ImageType, _ tag: String?) -> Source? {
        guard let itemID, !itemID.isEmpty, let tag, !tag.isEmpty else { return nil }
        return Source(itemID: itemID, type: type, tag: tag)
    }
}
