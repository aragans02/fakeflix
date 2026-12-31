import CoreGraphics
import Foundation
import JellyfinAPI
import Nuke

/// Loads item images for one signed-in account through the app's shared image pipeline.
///
/// Every request asks the server for an image as wide as the view that shows it, carries the account's
/// `Authorization` header rather than a token in the URL, and is decoded no larger than that width even if the
/// server sends more. The caches keep each image under the server's ID and the image's path rather than its whole
/// address, so an image loaded at one of the server's addresses is there at the others.
public struct Artwork: Sendable {
    /// Requested widths are rounded up to a multiple of this many pixels, so nearby sizes share the cache.
    static let widthStep = 100

    /// Builds the image addresses on the account's server.
    public let urls: ImageURLs
    /// The pipeline every image loads through.
    public let pipeline: ImagePipeline
    /// The account's `Authorization` header.
    let authorization: String
    /// The server the images come from.
    let serverID: String

    init(urls: ImageURLs, pipeline: ImagePipeline, authorization: String, serverID: String) {
        self.urls = urls
        self.pipeline = pipeline
        self.authorization = authorization
        self.serverID = serverID
    }

    /// The key the caches keep the image at `url` under: the server's ID and the image's path and query on the
    /// server, which are the same at every address the server has. Nil for an address that isn't on the server.
    ///
    /// The quality and format asked for are left out, so a picture loaded at home is shown away from home rather than
    /// loaded again at a lower quality, and the other way round until it's replaced by a sharper one.
    func cacheKey(of url: URL) -> String? {
        Downloads.path(of: url, under: urls.serverURL).map { "\(serverID)\(Self.withoutQuality($0))" }
    }

    /// `path` with the `quality` and `format` parts of its query taken out.
    static func withoutQuality(_ path: String) -> String {
        guard var components = URLComponents(string: path) else { return path }
        components.queryItems = components.queryItems?.filter { $0.name != "quality" && $0.name != "format" }
        if components.queryItems?.isEmpty == true { components.queryItems = nil }
        return components.string ?? path
    }

    /// What tells the picture `item` shows in `role` from any other: whose it is and its tag, which changes when the
    /// picture is changed on the server. Songs of one album share it. Nil when there's no such picture.
    public static func pictureID(_ role: ImageRole, of item: BaseItemDto) -> String? {
        ImageURLs.source(role, of: item).map { "\($0.itemID)/\($0.type.rawValue)/\($0.tag)" }
    }

    /// The request for `item`'s image in `role`, drawn `width` points wide on a screen of `scale`, or nil when the
    /// item and its show have no such image.
    ///
    /// - Parameter allowsConstrainedNetwork: Whether the image may download over a connection in Low Data Mode. A
    ///   download made before anyone asks to see the image passes false.
    /// The one width, in pixels, every view of what's playing loads its cover at: the player, its blurred backdrop, the
    /// mini player and the Lock Screen. One download serves them all.
    public static let nowPlayingPixels: CGFloat = 1024

    public func request(
        _ role: ImageRole, of item: BaseItemDto, width: CGFloat, scale: CGFloat, allowsConstrainedNetwork: Bool = true
    ) -> ImageRequest? {
        let pixels = Self.pixelWidth(points: width, scale: scale)
        ArtworkWidths.shared.note(pixels, for: role)
        let url = urls.url(role, of: item, maxWidth: pixels)
        return request(url, pixels: pixels, allowsConstrainedNetwork: allowsConstrainedNetwork)
    }

    /// The request for `item`'s image in `role` at the width screens most often show it, for loading it before it's
    /// on screen. Nil when the item has no such image or no screen has shown that role yet.
    public func prefetchRequest(_ role: ImageRole, of item: BaseItemDto) -> ImageRequest? {
        guard let pixels = ArtworkWidths.shared.usual(for: role) else { return nil }
        return request(urls.url(role, of: item, maxWidth: pixels), pixels: pixels, allowsConstrainedNetwork: false)
    }

    /// Loads the pictures of `items` in `role` into the disk cache, a few at a time, so they show at once when their
    /// screen opens. Pictures already there aren't loaded again.
    public func prefetch(_ role: ImageRole, of items: [BaseItemDto], limit: Int = 40) async {
        // On mobile data, only the first few: what's likely to be seen soonest.
        let limit = NetworkConditions.shared.kind == .mobile ? min(limit, 16) : limit
        let requests = items.prefix(limit).compactMap { prefetchRequest(role, of: $0) }
        await prefetch(requests)
    }

    /// Loads `requests` into the disk cache, four at a time, skipping any already there.
    public func prefetch(_ requests: [ImageRequest]) async {
        let pipeline = pipeline
        let missing = requests.filter { pipeline.cache.cachedData(for: $0) == nil }
        await withTaskGroup(of: Void.self) { group in
            for (index, request) in missing.enumerated() {
                if index >= 4 { await group.next() }
                // Stops when a video starts, so the stream has the connection; the rest loads another time.
                if Task.isCancelled || PlaybackActivity.shared.isVideoPlaying { break }
                group.addTask { _ = try? await pipeline.data(for: request) }
            }
        }
    }

    /// Loads again, at full quality, pictures that were loaded at the lower quality used away from home, so the disk
    /// cache ends up sharp. For running at home in the background.
    public func upgradePictures(limit: Int = 60) async {
        let paths = ImageUpgrades.shared.take(limit)
        var redo: [String] = []
        for path in paths {
            if Task.isCancelled || PlaybackActivity.shared.isVideoPlaying {
                redo.append(path)
                continue
            }
            guard var components = URLComponents(string: path) else { continue }
            components.queryItems = components.queryItems?.filter { $0.name != "quality" && $0.name != "format" }
            components.queryItems?.append(URLQueryItem(name: "quality", value: String(ImageURLs.defaultQuality)))
            guard let relative = components.string,
                let url = URL(string: urls.serverURL.absoluteString.trimmingSuffix("/") + relative),
                var request = request(url, pixels: 0)
            else { continue }
            request.thumbnail = nil
            request.options.insert(.reloadIgnoringCachedData)
            if (try? await pipeline.data(for: request)) == nil { redo.append(path) }
        }
        ImageUpgrades.shared.putBack(redo)
    }

    /// The request for a cast or crew member's photo, drawn `width` points wide on a screen of `scale`, or nil when
    /// the server has none.
    public func request(person: BaseItemPerson, width: CGFloat, scale: CGFloat) -> ImageRequest? {
        guard let id = person.id, let tag = person.primaryImageTag else { return nil }
        let pixels = Self.pixelWidth(points: width, scale: scale)
        return request(urls.url(itemID: id, type: .primary, tag: tag, maxWidth: pixels), pixels: pixels)
    }

    /// The request for the picture of an item's chapter, drawn `width` points wide on a screen of `scale`, or nil when
    /// the chapter has none.
    ///
    /// - Parameters:
    ///   - chapter: The chapter's position among the item's chapters, from 0.
    ///   - itemID: The movie or episode.
    ///   - tag: The chapter picture's tag.
    public func request(chapter: Int, of itemID: String, tag: String?, width: CGFloat, scale: CGFloat) -> ImageRequest?
    {
        guard let tag, !tag.isEmpty else { return nil }
        let pixels = Self.pixelWidth(points: width, scale: scale)
        return request(
            urls.url(itemID: itemID, type: .chapter, tag: tag, index: chapter, maxWidth: pixels), pixels: pixels)
    }

    /// The request for a user's profile picture, drawn `width` points wide on a screen of `scale`, or nil when the
    /// user has none. The server sends the picture at its own size; it's decoded no larger than the view.
    public func request(userImage userID: String, tag: String?, width: CGFloat, scale: CGFloat) -> ImageRequest? {
        request(urls.userImageURL(userID: userID, tag: tag), pixels: Self.pixelWidth(points: width, scale: scale))
    }

    /// `item`'s picture in `role`, `width` points wide on a screen of `scale`, as the server sends it, for saving with
    /// a download. Nil when the item and its show have no such picture.
    ///
    /// - Throws: The image pipeline's error when the picture can't be loaded.
    public func data(_ role: ImageRole, of item: BaseItemDto, width: CGFloat, scale: CGFloat) async throws -> Data? {
        guard var request = request(role, of: item, width: width, scale: scale) else { return nil }
        // Only the data is wanted, which the disk cache keeps for the request without the decoded size.
        request.thumbnail = nil
        return try await pipeline.data(for: request).0
    }

    /// Tile `index` of the trickplay thumbnails `width` pixels wide that the server made of the version
    /// `mediaSourceID` of an item, as the server sends it, through the pipeline's disk cache: for cutting into
    /// thumbnails, or for saving with a download. Nil when the ID isn't a plain ID.
    ///
    /// A tile holds many thumbnails, so it's loaded whole rather than decoded to a view's size, with the account's
    /// `Authorization` header like every other image.
    ///
    /// - Throws: The image pipeline's error when the tile can't be loaded, such as the server's 404 for a tile past
    ///   the last.
    public func data(trickplayTile index: Int, width: Int, mediaSourceID: String) async throws -> Data? {
        guard let url = urls.trickplayTileURL(mediaSourceID: mediaSourceID, width: width, index: index) else {
            return nil
        }
        var urlRequest = URLRequest(url: url)
        urlRequest.setValue(authorization, forHTTPHeaderField: "Authorization")
        var request = ImageRequest(urlRequest: urlRequest)
        if let key = cacheKey(of: url) {
            request.imageID = key
        }
        return try await pipeline.data(for: request).0
    }

    /// The request for a picture saved on the device, such as a download's poster, drawn `width` points wide on a
    /// screen of `scale`: decoded no larger than that, as a picture from the server is.
    public static func request(file url: URL, width: CGFloat, scale: CGFloat) -> ImageRequest {
        var request = ImageRequest(url: url)
        request.thumbnail = Self.thumbnail(pixels: Self.pixelWidth(points: width, scale: scale))
        return request
    }

    private func request(_ url: URL?, pixels: Int, allowsConstrainedNetwork: Bool = true) -> ImageRequest? {
        guard let url else { return nil }
        if pixels == 0 {
            var urlRequest = URLRequest(url: url)
            urlRequest.setValue(authorization, forHTTPHeaderField: "Authorization")
            var request = ImageRequest(urlRequest: urlRequest)
            if let key = cacheKey(of: url) { request.imageID = key }
            return request
        }
        var urlRequest = URLRequest(url: url)
        urlRequest.setValue(authorization, forHTTPHeaderField: "Authorization")
        urlRequest.allowsConstrainedNetworkAccess = allowsConstrainedNetwork
        var request = ImageRequest(urlRequest: urlRequest)
        request.thumbnail = Self.thumbnail(pixels: pixels)
        if let key = cacheKey(of: url) {
            request.imageID = key
        }
        return request
    }

    /// Decodes an image no wider than `pixels`: a box as wide as that and taller than any poster, so only the width
    /// limits the decoded size.
    private static func thumbnail(pixels: Int) -> ImageRequest.ThumbnailOptions {
        ImageRequest.ThumbnailOptions(
            size: CGSize(width: pixels, height: pixels * 4),
            unit: .pixels,
            contentMode: .aspectFit
        )
    }

    /// The widest image Fakeflix asks for, in pixels: wider than any hero on any screen it runs on. A view measured
    /// wider than that in a passing layout, or not at all, asks for this rather than overflowing.
    static let maximumPixelWidth = 6000

    /// The width in pixels to ask for: `points` at `scale`, rounded up to the next ``widthStep``, and never more than
    /// ``maximumPixelWidth``.
    static func pixelWidth(points: CGFloat, scale: CGFloat) -> Int {
        let wanted = points * max(scale, 1)
        guard wanted.isFinite, wanted < CGFloat(maximumPixelWidth) else { return maximumPixelWidth }
        let exact = max(1, Int(wanted.rounded(.up)))
        return (exact + widthStep - 1) / widthStep * widthStep
    }
}

extension ImagePipeline {
    /// The most image data the disk cache keeps: room for every cover of a large library, which the app loads on home
    /// Wi-Fi so screens away from home don't wait for pictures.
    nonisolated static let diskCacheLimit = 1024 * 1024 * 1024
    /// The most memory decoded images keep, about 80 posters. Nuke's own limit is 15% of the device's memory, up to
    /// 768 MB, which ten minutes of browsing a large library fills. Images that drop out decode again from the disk
    /// cache, already sized for their views.
    nonisolated static let memoryCacheLimit = 80 * 1024 * 1024
    /// The largest image download allowed. Sized images are far smaller; this stops a server sending something huge.
    nonisolated static let responseLimit = 20 * 1024 * 1024
    /// The name of the image disk cache's folder in Caches.
    nonisolated static let diskCacheName = AppData.name("uk.aragan.fakeflix.images")

    /// The pipeline Fakeflix loads every image through.
    ///
    /// - Parameters:
    ///   - pinning: Accepts the user's pinned certificates, as for every other request.
    ///   - diskCacheName: The folder in Caches for the 200 MB disk cache, or nil for none, as in tests.
    ///   - sessionConfiguration: The `URLSession` configuration. It is ephemeral, since the disk cache does the
    ///     caching; tests pass one with a stub protocol.
    nonisolated static func serafin(
        pinning: PinningDelegate?,
        diskCacheName: String? = ImagePipeline.diskCacheName,
        sessionConfiguration: URLSessionConfiguration = .ephemeral
    ) -> ImagePipeline {
        let loader = DataLoader(configuration: sessionConfiguration)
        loader.delegate = pinning
        var configuration = ImagePipeline.Configuration(dataLoader: loader)
        configuration.imageCache = ImageCache(costLimit: memoryCacheLimit)
        if let diskCacheName, let cache = try? DataCache(name: diskCacheName) {
            cache.sizeLimit = diskCacheLimit
            configuration.dataCache = cache
        }
        configuration.maximumResponseDataSize = responseLimit
        return ImagePipeline(configuration: configuration)
    }
}
