import Foundation

/// Where the listener is in each book, kept on the device.
///
/// The server keeps a place too, but Jellyfin drops one in a book's first and last few minutes (Minimum and Maximum
/// Audiobook Resume in its playback settings) and only learns of it when a report gets through. This copy is saved
/// every few seconds while a book plays, and whichever of the two is newer is where the book carries on.
public enum BookPositions {
    /// One book's place: which part, how far into it, and when it was saved.
    public struct Position: Codable, Sendable, Equatable {
        public let itemID: String
        public let ticks: Int
        public let saved: Date
        /// When it was last heard, earlier than ``saved`` when the book had been paused for a while by then. Nil in
        /// places saved before this was kept.
        public var heard: Date?
    }

    private static let key = "uk.aragan.fakeflix.audio.bookPositions"
    /// The most books kept; the least recently played go first.
    private static let limit = 300

    /// The place saved for `bookID`, if any.
    public static func position(of bookID: String) -> Position? {
        all()[bookID]
    }

    /// Saves the place in `bookID`.
    public static func save(_ position: Position, for bookID: String) {
        var positions = all()
        positions[bookID] = position
        if positions.count > limit {
            let oldest = positions.sorted { $0.value.saved < $1.value.saved }.prefix(positions.count - limit)
            for (id, _) in oldest { positions.removeValue(forKey: id) }
        }
        if let data = try? JSONEncoder().encode(positions) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    /// Forgets the place in `bookID`, as after Start Over or Mark as Finished.
    public static func remove(_ bookID: String) {
        var positions = all()
        guard positions.removeValue(forKey: bookID) != nil else { return }
        if let data = try? JSONEncoder().encode(positions) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    private static func all() -> [String: Position] {
        guard let data = UserDefaults.standard.data(forKey: key),
            let positions = try? JSONDecoder().decode([String: Position].self, from: data)
        else { return [:] }
        return positions
    }
}
