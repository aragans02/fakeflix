import Foundation
import JellyfinAPI

// What the app and the Jam service on the server say to each other, as JSON over one WebSocket. The service is in
// `jam-server`, and its types in `jam.go` and `jellyfin.go` match these.

/// A song, album, artist or playlist in the short form guests are shown.
public struct JamItem: Codable, Hashable, Sendable {
    /// An artist's name, with the ID when it's known.
    public struct Artist: Codable, Hashable, Sendable {
        public var id: String?
        public var name: String

        public init(id: String?, name: String) {
            self.id = id
            self.name = name
        }
    }

    public var id: String
    /// `song`, `album`, `artist` or `playlist`.
    public var type: String
    public var name: String
    public var artists: [Artist]?
    public var albumArtist: Artist?
    public var album: String?
    public var albumID: String?
    /// The item whose cover to show, and the cover's version.
    public var img: String?
    public var tag: String?
    /// How long it runs, in Jellyfin's ticks.
    public var ticks: Int?
    public var index: Int?
    public var disc: Int?
    public var year: Int?
    public var count: Int?
    public var fav: Bool?

    private static let kinds: [(name: String, type: BaseItemKind)] = [
        ("song", .audio), ("album", .musicAlbum), ("artist", .musicArtist), ("playlist", .playlist),
    ]

    /// The short form of `item`, or nil when it isn't music.
    public init?(_ item: BaseItemDto) {
        guard let id = item.id, let kind = Self.kinds.first(where: { $0.type == item.type }) else { return nil }
        self.id = id
        type = kind.name
        name = item.name ?? ""
        if let known = item.artistItems, !known.isEmpty {
            artists = known.map { Artist(id: $0.id, name: $0.name ?? "") }
        } else if let names = item.artists, !names.isEmpty {
            artists = names.map { Artist(id: nil, name: $0) }
        }
        if let first = item.albumArtists?.first {
            albumArtist = Artist(id: first.id, name: first.name ?? "")
        } else if let name = item.albumArtist {
            albumArtist = Artist(id: nil, name: name)
        }
        album = item.album
        albumID = item.albumID
        // A song shows its album's cover, as in the app, or its own when the album has none.
        if item.type == .audio, let albumID = item.albumID, let albumTag = item.albumPrimaryImageTag {
            img = albumID
            tag = albumTag
        } else if let ownTag = item.imageTags?["Primary"] {
            img = id
            tag = ownTag
        }
        ticks = item.runTimeTicks
        index = item.indexNumber
        disc = item.parentIndexNumber
        year = item.productionYear
        count = item.childCount
        fav = item.userData?.isFavorite
    }

    /// The item as the player and the library take it, or nil when its ID or kind isn't one the app knows.
    public var item: BaseItemDto? {
        guard ItemID.isPlain(id), let kind = Self.kinds.first(where: { $0.name == type }) else { return nil }
        var item = BaseItemDto(id: id, name: name, type: kind.type)
        item.artistItems = artists?.map { NameIDPair(id: $0.id, name: $0.name) }
        item.artists = artists?.map(\.name)
        item.albumArtists = albumArtist.map { [NameIDPair(id: $0.id, name: $0.name)] }
        item.albumArtist = albumArtist?.name
        item.album = album
        item.albumID = albumID
        if let img, let tag {
            if img == id { item.imageTags = ["Primary": tag] } else { item.albumPrimaryImageTag = tag }
        }
        item.runTimeTicks = ticks
        item.indexNumber = index
        item.parentIndexNumber = disc
        item.productionYear = year
        item.childCount = count
        if let fav { item.userData = UserItemDataDto(isFavorite: fav, itemID: id, key: id) }
        return item
    }
}

/// The host's Music home, which guests see as their own.
public struct JamHome: Encodable, Hashable, Sendable {
    /// One of the home's mixes, its songs by ID.
    public struct Mix: Encodable, Hashable, Sendable {
        public var id: String
        public var kind: String
        public var title: String
        public var subtitle: String
        public var label: String
        public var cover: JamItem?
        public var songs: [String]

        public init(_ mix: MusicMix) {
            id = mix.id
            kind =
                switch mix.kind {
                case .artist: "artist"
                case .daily: "daily"
                case .genre: "genre"
                case .moment: "moment"
                }
            title = mix.title
            subtitle = mix.subtitle
            label = mix.label
            cover = mix.cover.flatMap(JamItem.init)
            songs = mix.songs.compactMap(\.id)
        }
    }

    /// Whose Jam it is.
    public var name: String
    /// The app's accent colour, by name.
    public var accent: String
    public var recents: [JamItem]
    public var added: [JamItem]
    public var playlists: [JamItem]
    public var onRepeat: JamItem?
    public var artistMixes: [Mix]
    public var dailyMixes: [Mix]
    public var genres: [Mix]

    public init(
        name: String, accent: String, recents: [JamItem], added: [JamItem], playlists: [JamItem], onRepeat: JamItem?,
        artistMixes: [Mix], dailyMixes: [Mix], genres: [Mix]
    ) {
        self.name = name
        self.accent = accent
        self.recents = recents
        self.added = added
        self.playlists = playlists
        self.onRepeat = onRepeat
        self.artistMixes = artistMixes
        self.dailyMixes = dailyMixes
        self.genres = genres
    }
}

/// What the host's player is doing.
public struct JamNow: Encodable, Hashable, Sendable {
    /// The equaliser, each band's gain in decibels, lowest first.
    public struct Bands: Codable, Hashable, Sendable {
        public var on: Bool
        public var gains: [Float]

        public init(on: Bool, gains: [Float]) {
            self.on = on
            self.gains = gains
        }
    }

    public var active = false
    /// `music`, or `book` while an audiobook plays.
    public var kind = "music"
    public var playing = false
    public var buffering = false
    /// Where playback is, in milliseconds.
    public var ms = 0
    /// How long the song runs, in milliseconds.
    public var length = 0
    public var index = 0
    public var count = 0
    /// The song's ID, for music.
    public var song: String?
    public var shuffled = false
    /// `off`, `all` or `one`.
    public var `repeat` = "off"
    public var eq = Bands(on: false, gains: [])
    /// How many seconds the sleep timer has left, or zero without one.
    public var sleep = 0
    public var quality: String?
    public var lossless = false
    public var original = true
    /// A book's chapter and title, which guests can't look up.
    public var title: String?
    public var artist: String?

    public init() {}

    /// Whether guests need telling, given what they were last told `elapsed` seconds ago: anything but the clock
    /// has changed, or the clock isn't where playing on would have taken it, as after a jump.
    public func differs(from last: JamNow, elapsed: Double) -> Bool {
        var a = self
        var b = last
        let expected = Double(last.ms) + (last.playing && !last.buffering ? elapsed * 1000 : 0)
        if abs(Double(ms) - min(expected, Double(max(last.length, last.ms)))) > 1500 { return true }
        let expectedSleep = last.sleep > 0 ? Double(last.sleep) - elapsed : 0
        if (sleep > 0) != (last.sleep > 0) || abs(Double(sleep) - expectedSleep) > 3 { return true }
        a.ms = 0
        b.ms = 0
        a.sleep = 0
        b.sleep = 0
        return a != b
    }
}

/// Someone in the Jam.
public struct JamGuest: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

/// Something a guest did, for the app to carry out.
public struct JamCommand: Decodable, Hashable, Sendable {
    /// What the answer is sent back under.
    public var cid: String
    /// The name of the guest who asked.
    public var name: String
    public var action: String
    public var songs: [JamItem]
    public var start: Int
    public var shuffle: Bool
    public var index: Int
    public var to: Int
    public var item: String?
    public var ms: Int
    public var minutes: Int
    public var on: Bool
    public var gains: [Float]

    private enum Key: String, CodingKey {
        case cid, name, action = "a", songs, start, shuffle, index, to, item, ms, minutes, on, gains
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        cid = try values.decode(String.self, forKey: .cid)
        name = try values.decodeIfPresent(String.self, forKey: .name) ?? ""
        action = try values.decode(String.self, forKey: .action)
        songs = try values.decodeIfPresent([JamItem].self, forKey: .songs) ?? []
        start = try values.decodeIfPresent(Int.self, forKey: .start) ?? 0
        shuffle = try values.decodeIfPresent(Bool.self, forKey: .shuffle) ?? false
        index = try values.decodeIfPresent(Int.self, forKey: .index) ?? 0
        to = try values.decodeIfPresent(Int.self, forKey: .to) ?? 0
        item = try values.decodeIfPresent(String.self, forKey: .item)
        ms = try values.decodeIfPresent(Int.self, forKey: .ms) ?? 0
        minutes = try values.decodeIfPresent(Int.self, forKey: .minutes) ?? 0
        on = try values.decodeIfPresent(Bool.self, forKey: .on) ?? false
        gains = try values.decodeIfPresent([Float].self, forKey: .gains) ?? []
    }

    /// Where the song the guest tapped is in the queue now: where they saw it, or its nearest copy when the queue has
    /// moved since. Nil when it's gone.
    public func place(in queue: [String?]) -> Int? {
        guard let item else { return nil }
        if queue.indices.contains(index), queue[index] == item { return index }
        return queue.indices.filter { queue[$0] == item }.min { abs($0 - index) < abs($1 - index) }
    }
}

/// A message from the Jam service.
public enum JamEvent: Sendable, Equatable {
    /// The Jam is running. The code goes in the link; with the key, this device can come back to the same Jam.
    case started(code: String, key: String, expires: Date)
    case guests([JamGuest])
    case command(JamCommand)
    /// A guest made an item a favourite, or stopped it being one.
    case favourite(item: String, on: Bool)
    /// A guest made or changed a playlist.
    case playlistsChanged
    /// The Jam is over.
    case ended
    /// The server has as many Jams as it takes.
    case full

    private struct Message: Decodable {
        var t: String
        var code: String?
        var key: String?
        var expires: Double?
        var guests: [JamGuest]?
        var what: String?
        var item: String?
        var on: Bool?
    }

    /// Reads a message, or returns nil for one this version of the app doesn't know.
    public init?(_ data: Data) {
        guard let message = try? JSONDecoder().decode(Message.self, from: data) else { return nil }
        switch message.t {
        case "jam":
            guard let code = message.code, let key = message.key, JamEvent.isCode(code) else { return nil }
            self = .started(code: code, key: key, expires: Date(timeIntervalSince1970: message.expires ?? 0))
        case "guests":
            self = .guests(message.guests ?? [])
        case "cmd":
            guard let command = try? JSONDecoder().decode(JamCommand.self, from: data) else { return nil }
            self = .command(command)
        case "changed":
            if message.what == "favourite", let item = message.item {
                self = .favourite(item: item, on: message.on ?? false)
            } else if message.what == "playlists" {
                self = .playlistsChanged
            } else {
                return nil
            }
        case "ended":
            self = .ended
        case "full":
            self = .full
        default:
            return nil
        }
    }

    /// Whether `code` is safe to put in a link.
    static func isCode(_ code: String) -> Bool {
        (16...64).contains(code.count)
            && code.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
    }
}

/// A message to the Jam service.
public enum JamReport: Encodable, Sendable {
    case hello(code: String?, key: String?)
    case home(JamHome)
    case queue(index: Int, ids: [String])
    case now(JamNow)
    case result(cid: String, ok: Bool, error: String)
    case remove(guest: String)
    /// Lets everyone go and makes a new link.
    case relink
    case end

    private enum Key: String, CodingKey {
        case t, code, key, home, index, ids, now, cid, ok, error, guest
    }

    public func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: Key.self)
        switch self {
        case .hello(let code, let key):
            try values.encode("hello", forKey: .t)
            try values.encodeIfPresent(code, forKey: .code)
            try values.encodeIfPresent(key, forKey: .key)
        case .home(let home):
            try values.encode("home", forKey: .t)
            try values.encode(home, forKey: .home)
        case .queue(let index, let ids):
            try values.encode("queue", forKey: .t)
            try values.encode(index, forKey: .index)
            try values.encode(ids, forKey: .ids)
        case .now(let now):
            try values.encode("now", forKey: .t)
            try values.encode(now, forKey: .now)
        case .result(let cid, let ok, let error):
            try values.encode("result", forKey: .t)
            try values.encode(cid, forKey: .cid)
            try values.encode(ok, forKey: .ok)
            try values.encode(error, forKey: .error)
        case .remove(let guest):
            try values.encode("remove", forKey: .t)
            try values.encode(guest, forKey: .guest)
        case .relink:
            try values.encode("relink", forKey: .t)
        case .end:
            try values.encode("end", forKey: .t)
        }
    }
}
