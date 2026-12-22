import JellyfinAPI

extension Artwork {
    /// Which picture `item` shows in `role`: the same for two songs with one album's cover, and different once the
    /// server has a new picture. Nil when there's none. For telling whether a picture already loaded is still right.
    public static func pictureID(_ role: ImageRole, of item: BaseItemDto) -> String? {
        ImageURLs.source(role, of: item).map { "\($0.itemID)/\($0.type.rawValue)/\($0.tag)" }
    }
}
