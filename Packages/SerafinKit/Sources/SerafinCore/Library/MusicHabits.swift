import Foundation
import JellyfinAPI

/// What a listener likes at one moment, read from what they've played and skipped: the genres, artists and songs they
/// tend to play at that time on that kind of day, leaning on their usual taste while little is known about the time.
///
/// With nothing learnt, every song scores the same and nothing is suggested.
public struct MusicHabits: Sendable {
    /// The moment it's about.
    public let moment: HabitMoment
    /// Whether enough has been played around this time, on enough different days, to call it a habit.
    public let knowsThisTime: Bool
    /// The genres that go with this moment, the strongest first, keyed as ``MixMaker/genres(of:)`` keys them.
    public let genres: [String]
    /// The IDs of the artists that go with this moment, the strongest first.
    public let artists: [String]
    /// What's often played from at this time, such as a playlist's name, the most usual first.
    public let sources: [String]

    private let genreShares: [String: Double]
    private let artistShares: [String: Double]
    /// How much each song has been heard around this time, or at any, from 0 to 1.
    private let songs: [String: Double]
    /// How much each song has been skipped, from 0 to 1.
    private let skips: [String: Double]
    /// Songs heard in the last few hours.
    private let justHeard: Set<String>
    private let heard: Set<String>
    private let isEmpty: Bool

    /// How long a song counts as just heard, in minutes.
    private static let rest = 3 * 60
    /// What a skip takes from a song's artist and genres, against the 1 a listen adds.
    private static let skipCost = 0.5

    /// - Parameters:
    ///   - plays: What's been played and skipped.
    ///   - library: The library's songs, with their genres.
    ///   - date: The moment to read habits for.
    public init(plays: [MusicPlay], library: [BaseItemDto], at date: Date = .now, timeZone: TimeZone = .current) {
        let moment = HabitMoment(date, timeZone: timeZone)
        self.moment = moment
        let byID = Dictionary(
            library.compactMap { song in song.id.map { ($0, song) } }, uniquingKeysWith: { a, _ in a })
        let nowMinutes = Int(date.timeIntervalSince1970 / 60)

        var genres = HabitShares()
        var artists = HabitShares()
        var heardNow: [String: Double] = [:]
        var heardUsually: [String: Double] = [:]
        var skipped: [String: Double] = [:]
        var sources: [String: [Int: Double]] = [:]
        var near = 0.0
        var nearDays: Set<Int> = []
        var justHeard: Set<String> = []

        for play in plays where play.outcome != .shared && play.minutes <= nowMinutes {
            let then = play.moment
            let usual = moment.freshness(of: then)
            let now = usual * moment.closeness(to: then)
            let sign = play.outcome == .heard ? 1 : -Self.skipCost
            if play.outcome == .heard {
                heardNow[play.song, default: 0] += now
                heardUsually[play.song, default: 0] += usual
                near += now
                if now > 0.2 { nearDays.insert(then.day) }
                if nowMinutes - play.minutes < Self.rest { justHeard.insert(play.song) }
                // A playlist counts once a day, however many of its songs were played.
                if let source = play.source {
                    let known = sources[source]?[then.day] ?? 0
                    sources[source, default: [:]][then.day] = max(known, now)
                }
            } else {
                skipped[play.song, default: 0] += usual
            }
            guard let song = byID[play.song] else { continue }
            if let artist = MixMaker.artistID(of: song) { artists.add(artist, now: sign * now, usual: sign * usual) }
            let tags = MixMaker.genres(of: song).keys
            for tag in tags {
                genres.add(tag, now: sign * now / Double(tags.count), usual: sign * usual / Double(tags.count))
            }
        }

        let trust = near / (near + 6)
        knowsThisTime = near >= 5 && nearDays.count >= 3
        genreShares = genres.settled(trust: trust)
        artistShares = artists.settled(trust: trust)
        self.genres = Self.ranked(genreShares)
        self.artists = Self.ranked(artistShares)
        songs = heardUsually.reduce(into: [:]) { songs, entry in
            let now = heardNow[entry.key] ?? 0
            songs[entry.key] = 1 - exp(-(trust * now * 2 + (1 - trust) * entry.value) / 2)
        }
        skips = skipped.reduce(into: [:]) { skips, entry in
            skips[entry.key] = entry.value / (entry.value + (heardUsually[entry.key] ?? 0) + 1)
        }
        // A habit takes more than one day.
        var sourceWeights: [String: Double] = [:]
        for (source, days) in sources where days.values.filter({ $0 > 0.2 }).count >= 2 {
            let weight = days.values.reduce(0, +)
            if weight >= 1 { sourceWeights[source] = weight }
        }
        self.sources = Self.ranked(sourceWeights)
        self.justHeard = justHeard
        heard = Set(heardUsually.keys)
        isEmpty = plays.allSatisfy { $0.outcome == .shared }
    }

    private static func ranked(_ shares: [String: Double]) -> [String] {
        shares.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.map(\.key)
    }

    /// How well a song suits the moment. Around 1 for one that's right for it, 0 for one there's nothing to say about,
    /// and less for one that gets skipped.
    public func score(_ song: BaseItemDto) -> Double {
        guard !isEmpty, let id = song.id else { return 0 }
        let genre = MixMaker.genres(of: song).keys.compactMap { genreShares[$0] }.max() ?? 0
        let artist = MixMaker.artistID(of: song).flatMap { artistShares[$0] } ?? 0
        return 0.4 * genre + 0.3 * artist + 0.3 * (songs[id] ?? 0) - 1.2 * (skips[id] ?? 0)
    }

    /// Whether a song is skipped so much more than it's heard that it's best left out.
    public func isUnwanted(_ song: BaseItemDto) -> Bool {
        (song.id.flatMap { skips[$0] } ?? 0) >= 0.6
    }

    /// `songs` without the unwanted ones, those that suit the moment best first. A little chance is mixed in, so it
    /// isn't the same few every time.
    public func ranked(_ songs: [BaseItemDto]) -> [BaseItemDto] {
        var generator = SystemRandomNumberGenerator()
        return ranked(songs, using: &generator)
    }

    func ranked(_ songs: [BaseItemDto], using generator: inout some RandomNumberGenerator) -> [BaseItemDto] {
        var scored: [(song: BaseItemDto, score: Double)] = []
        for song in songs where !isUnwanted(song) {
            let rested = justHeard.contains(song.id ?? "") ? -0.6 : 0
            scored.append((song, score(song) + rested + Double.random(in: 0..<0.25, using: &generator)))
        }
        return scored.sorted { $0.score > $1.score }.map(\.song)
    }

    /// A mix for this moment: mostly songs that go with it, with some of the same kind the listener hasn't got to
    /// know. The same all through one evening, and another the next. Nil until there's a habit to go by.
    ///
    /// - Parameters:
    ///   - title: The mix's name, such as "Friday Evening Mix".
    ///   - label: The short name for its cover, such as "Evening Mix".
    public func mix(title: String, label: String, from library: [BaseItemDto], size: Int = 50) -> MusicMix? {
        guard knowsThisTime else { return nil }
        var generator = SeededGenerator(seed: moment.stretch)
        // In an order that doesn't depend on how the server listed them.
        let candidates = library.filter { score($0) > 0.15 }.sorted { ($0.id ?? "") < ($1.id ?? "") }
        let ranked = ranked(candidates, using: &generator)
        func isKnown(_ song: BaseItemDto) -> Bool {
            heard.contains(song.id ?? "") || (song.userData?.playCount ?? 0) > 0
        }
        var perArtist: [String: Int] = [:]
        func take(_ songs: [BaseItemDto], _ count: Int) -> [BaseItemDto] {
            var picked: [BaseItemDto] = []
            for song in songs where picked.count < count {
                let artist = MixMaker.artistID(of: song) ?? ""
                guard perArtist[artist, default: 0] < max(4, size / 6) else { continue }
                perArtist[artist, default: 0] += 1
                picked.append(song)
            }
            return picked
        }
        let new = take(ranked.filter { !isKnown($0) }, size * 3 / 10)
        let songs = (take(ranked.filter(isKnown), size - new.count) + new).shuffled(using: &generator)
        guard songs.count >= 10 else { return nil }
        let genre = genres.first.flatMap { key in songs.lazy.compactMap { MixMaker.genres(of: $0)[key] }.first }
        let artists = MixMaker.subtitle(of: songs, leaving: nil)
        return MusicMix(
            id: "moment-\(moment.stretch)", kind: .moment, title: title,
            subtitle: [genre, artists].compactMap { $0 }.joined(separator: " · "), label: label,
            cover: MixMaker.leadArtist(of: songs), songs: songs)
    }
}

extension LibraryRepository {
    /// What the user likes to listen to at `date`, from what they've played and skipped.
    ///
    /// - Parameters:
    ///   - songs: The library's songs, from ``mixSongs(in:)``.
    ///   - listens: The listen log, from ``listens()``.
    public nonisolated func musicHabits(
        in songs: [BaseItemDto], listens: [String: [Int]], at date: Date = .now
    ) async -> MusicHabits {
        MusicHabits(plays: await HabitStore.shared.plays(for: userID, merging: listens), library: songs, at: date)
    }
}
