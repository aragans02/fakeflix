import Foundation
import JellyfinAPI

/// A mix made on the device from the library's songs: an artist's mix, a daily mix around a genre, or a genre to
/// browse. Jellyfin's own instant mixes match whole genre tags, and tags like "Hip Hop;Uk Drill" match almost
/// nothing, so Fakeflix splits the tags and makes its own.
public struct MusicMix: Hashable, Sendable, Identifiable, Codable {
    public enum Kind: Hashable, Sendable, Codable { case artist, daily, genre, moment }

    public let id: String
    public let kind: Kind
    /// The name on the card, such as "Dave Mix" or "Daily Mix 1".
    public let title: String
    /// The artists in it, such as "Tems, SL and AJ Tracey".
    public let subtitle: String
    /// The short label on the cover's band, such as "Dave" or "Hip Hop".
    public let label: String
    /// Whose picture is on the cover.
    public let cover: BaseItemDto?
    public let songs: [BaseItemDto]

    public init(
        id: String, kind: Kind, title: String, subtitle: String, label: String, cover: BaseItemDto?,
        songs: [BaseItemDto]
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.subtitle = subtitle
        self.label = label
        self.cover = cover
        self.songs = songs
    }

    /// The same mix with another cover, such as the artist item with its picture.
    public func with(cover: BaseItemDto?) -> MusicMix {
        MusicMix(id: id, kind: kind, title: title, subtitle: subtitle, label: label, cover: cover, songs: songs)
    }
}

/// Makes mixes from a library's songs, by artist and by genre.
public enum MixMaker {
    /// The genres a song carries, each tag split at `;`, `/`, `|`, `\` and `,`, keyed in lower case with the name as
    /// first written. Bare numbers, which some taggers leave behind, are dropped.
    public static func genres(of song: BaseItemDto) -> [String: String] {
        var found: [String: String] = [:]
        for tag in song.genres ?? [] {
            for part in tag.split(whereSeparator: { ";/|\\,".contains($0) }) {
                let name = part.trimmingCharacters(in: .whitespaces)
                guard !name.isEmpty, Int(name) == nil else { continue }
                let key = name.lowercased()
                if found[key] == nil { found[key] = name.capitalizedFirstLetters }
            }
        }
        return found
    }

    /// The ID of the artist a song is filed under.
    public static func artistID(of song: BaseItemDto) -> String? {
        song.albumArtists?.first?.id ?? song.artistItems?.first?.id
    }

    /// The name of the artist a song is filed under.
    public static func artistName(of song: BaseItemDto) -> String? {
        song.albumArtists?.first?.name ?? song.albumArtist ?? song.artistItems?.first?.name
    }

    /// Whether `artistID` sings on a song, as its album's artist or one of its own.
    public static func song(_ song: BaseItemDto, isBy artistID: String) -> Bool {
        (song.albumArtists ?? []).contains { $0.id == artistID } || (song.artistItems ?? []).contains { $0.id == artistID }
    }

    /// A mix around one artist: about a third their songs, the rest songs from the genres they share with others,
    /// topped up at random when the library is small.
    public static func artistMix(
        artistID: String, name: String, cover: BaseItemDto?, from library: [BaseItemDto], size: Int = 50
    ) -> MusicMix {
        let own = library.filter { song($0, isBy: artistID) }.shuffled()
        var weights: [String: Int] = [:]
        for song in own { for key in genres(of: song).keys { weights[key, default: 0] += 1 } }
        let others = library.filter { !song($0, isBy: artistID) }
        let similar =
            others
            .map { song in (song, genres(of: song).keys.reduce(0) { $0 + (weights[$1] ?? 0) } + Int.random(in: 0...2)) }
            .filter { $0.1 > 2 }
            .sorted { $0.1 > $1.1 }
            .map(\.0)
        var picked = Array(similar.prefix(size - min(own.count, size / 3)))
        if picked.count + min(own.count, size / 3) < size {
            let chosen = Set(picked.compactMap(\.id))
            picked += others.filter { !chosen.contains($0.id ?? "") }.shuffled()
                .prefix(size - picked.count - min(own.count, size / 3))
        }
        let songs = interleave(Array(own.prefix(size / 3)), picked.shuffled())
        return MusicMix(
            id: "artist-\(artistID)", kind: .artist, title: "\(name) Mix", subtitle: subtitle(of: songs, leaving: name),
            label: "\(name) Mix", cover: cover, songs: songs)
    }

    /// Songs sharing a genre, shuffled.
    public static func genreMix(key: String, name: String, from library: [BaseItemDto], size: Int = 60) -> MusicMix {
        let songs = Array(library.filter { genres(of: $0)[key] != nil }.shuffled().prefix(size))
        return MusicMix(
            id: "genre-\(key)", kind: .genre, title: name, subtitle: subtitle(of: songs, leaving: nil), label: name,
            cover: nil, songs: songs)
    }

    /// The genres with the most songs, biggest first, as (key, name, song count).
    public static func topGenres(in library: [BaseItemDto], minimumSongs: Int = 3) -> [(key: String, name: String, count: Int)] {
        var counts: [String: Int] = [:]
        var names: [String: String] = [:]
        for song in library {
            for (key, name) in genres(of: song) {
                counts[key, default: 0] += 1
                if names[key] == nil { names[key] = name }
            }
        }
        return counts.filter { $0.value >= minimumSongs }
            .sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
            .map { (key: $0.key, name: names[$0.key] ?? $0.key, count: $0.value) }
    }

    /// Daily mixes: each starts from one of the big genres, takes in the genres that go with it, and leaves out
    /// genres an earlier daily mix already centred on, so the mixes differ.
    public static func dailyMixes(from library: [BaseItemDto], count: Int = 6, size: Int = 50) -> [MusicMix] {
        let top = topGenres(in: library, minimumSongs: 4)
        var mixes: [MusicMix] = []
        var usedSongs: [String: Int] = [:]
        for genre in top where mixes.count < count {
            let pool = library.filter { genres(of: $0)[genre.key] != nil }
            // Skip a genre whose songs are mostly in a mix already: it would sound the same.
            let overlap = pool.filter { usedSongs[$0.id ?? ""] != nil }.count
            guard pool.count >= 4, Double(overlap) / Double(pool.count) < 0.6 else { continue }
            for song in pool { usedSongs[song.id ?? "", default: 0] += 1 }
            let songs = Array(pool.shuffled().prefix(size))
            let lead = leadArtist(of: songs)
            mixes.append(
                MusicMix(
                    id: "daily-\(genre.key)", kind: .daily, title: "Daily Mix \(mixes.count + 1)",
                    subtitle: "\(genre.name) · \(subtitle(of: songs, leaving: nil))", label: "Daily Mix \(mixes.count + 1)",
                    cover: lead, songs: songs))
        }
        return mixes
    }

    /// Artists ranked by how much they're listened to: the device's listen log first, then the server's play counts.
    /// Once there are habits for this time of day, the artists that go with it come before the rest.
    public static func topArtists(
        in library: [BaseItemDto], listens: [String: [Int]], habits: MusicHabits? = nil, limit: Int = 6
    ) -> [(id: String, name: String)] {
        var score: [String: Int] = [:]
        var names: [String: String] = [:]
        for song in library {
            guard let id = artistID(of: song) else { continue }
            names[id] = artistName(of: song)
            score[id, default: 0] += (listens[song.id ?? ""]?.count ?? 0) * 3 + (song.userData?.playCount ?? 0)
        }
        var ranked = score.filter { $0.value > 0 }.sorted { $0.value > $1.value }.map(\.key)
        if ranked.count < 3 {
            // Too little listening yet: fill with the artists who have the most songs.
            var songCounts: [String: Int] = [:]
            for song in library { if let id = artistID(of: song) { songCounts[id, default: 0] += 1 } }
            ranked += songCounts.sorted { $0.value > $1.value }.map(\.key).filter { !ranked.contains($0) }
        }
        if let habits, habits.knowsThisTime {
            let fitting = habits.artists.prefix(limit / 2).filter { names[$0] != nil }
            ranked = fitting + ranked.filter { !fitting.contains($0) }
        }
        return ranked.prefix(limit).compactMap { id in names[id].map { (id: id, name: $0) } }
    }

    /// The artists most often in a list of songs, written "A, B and C", leaving out `name`.
    static func subtitle(of songs: [BaseItemDto], leaving name: String?) -> String {
        var counts: [String: Int] = [:]
        for song in songs { if let artist = artistName(of: song), artist != name { counts[artist, default: 0] += 1 } }
        let names = counts.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }.prefix(3).map(\.key)
        switch names.count {
        case 0: return name ?? ""
        case 1: return names[0]
        default: return names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
        }
    }

    /// The artist with the most songs in a list, as an item that has their picture.
    static func leadArtist(of songs: [BaseItemDto]) -> BaseItemDto? {
        var counts: [String: (Int, String)] = [:]
        for song in songs {
            if let id = artistID(of: song) { counts[id] = ((counts[id]?.0 ?? 0) + 1, artistName(of: song) ?? "") }
        }
        guard let top = counts.max(by: { $0.value.0 < $1.value.0 }) else { return nil }
        return BaseItemDto(id: top.key, name: top.value.1, type: .musicArtist)
    }

    /// One from `a`, two from `b`, and so on, then whatever is left.
    static func interleave(_ a: [BaseItemDto], _ b: [BaseItemDto]) -> [BaseItemDto] {
        var result: [BaseItemDto] = []
        var i = 0
        var j = 0
        while i < a.count || j < b.count {
            if i < a.count {
                result.append(a[i])
                i += 1
            }
            for _ in 0..<2 where j < b.count {
                result.append(b[j])
                j += 1
            }
        }
        return result
    }
}

extension String {
    /// "uk drill" as "Uk Drill"; names already holding capitals stay as written.
    fileprivate var capitalizedFirstLetters: String {
        self == lowercased() ? capitalized : self
    }
}

// MARK: - Library access

extension LibraryRepository {
    /// Every song in a music library with its genres and play counts, for making mixes.
    public func mixSongs(in viewID: String?) async throws -> [BaseItemDto] {
        try await musicQuery(mixSongParameters(in: viewID))
    }

    /// The most songs ``mixSongs(in:)`` reads.
    static let mixSongLimit = 3000

    /// What ``mixSongs(in:)`` asks for.
    func mixSongParameters(in viewID: String?) -> Paths.GetItemsParameters {
        var parameters = musicParameters(parent: viewID, types: [.audio])
        parameters.fields = Self.musicListFields + [.genres]
        parameters.enableImageTypes = [.primary]
        parameters.limit = Self.mixSongLimit
        return parameters
    }

    /// A mix starting from a song, album or artist. Jellyfin's instant mix when it finds enough, otherwise one made
    /// here from split genres.
    public func smartMix(from item: BaseItemDto, in viewID: String?) async throws -> [BaseItemDto] {
        if let id = item.id, let server = try? await instantMix(from: id, limit: 60) {
            // Songs only: an instant mix can reach into other libraries.
            let songs = server.filter { $0.type == .audio }
            if songs.count >= 15 { return songs }
        }
        let library = try await mixSongs(in: viewID)
        let artistID: String?
        let artistName: String?
        switch item.type {
        case .musicArtist:
            artistID = item.id
            artistName = item.name
        default:
            artistID = item.albumArtists?.first?.id ?? item.artistItems?.first?.id
            artistName = item.albumArtists?.first?.name ?? item.albumArtist ?? item.artistItems?.first?.name
        }
        guard let artistID else { return library.shuffled().prefix(50).map { $0 } }
        var songs = MixMaker.artistMix(artistID: artistID, name: artistName ?? "", cover: nil, from: library).songs
        // A song's mix starts with that song.
        if item.type == .audio, let id = item.id {
            songs.removeAll { $0.id == id }
            songs.insert(item, at: 0)
        }
        return songs
    }
}
