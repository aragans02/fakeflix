import Foundation
import JellyfinAPI
import Testing

@testable import SerafinCore

/// Midnight GMT on Sunday 1 November 2026, in minutes since 1970.
private let sunday = 1_793_491_200 / 60
private let gmt = TimeZone(secondsFromGMT: 0)!

private func minutes(day: Int, hour: Int, minute: Int = 0) -> Int { sunday + (day * 24 + hour) * 60 + minute }
private func date(day: Int, hour: Int, minute: Int = 0) -> Date {
    Date(timeIntervalSince1970: Double(minutes(day: day, hour: hour, minute: minute)) * 60)
}

@Suite struct HabitMomentTests {
    @Test func namesTheDayAndPart() {
        let evening = HabitMoment(date(day: 6, hour: 19), timeZone: gmt)
        #expect(evening.weekday == 6)
        #expect(evening.part == .evening)
        // One in the morning on Sunday is still Saturday night.
        let late = HabitMoment(date(day: 7, hour: 1), timeZone: gmt)
        #expect(late.weekday == 6)
        #expect(late.part == .night)
        #expect(late.stretch == HabitMoment(date(day: 6, hour: 23), timeZone: gmt).stretch)
        #expect(HabitMoment(date(day: 7, hour: 4), timeZone: gmt).weekday == 0)
    }

    @Test func goesByLocalTime() {
        let moment = HabitMoment(minutes: minutes(day: 1, hour: 23), offset: 120)
        #expect(moment.minute == 60)
        #expect(moment.weekday == 1)
    }

    @Test func nearbyTimesOnLikeDaysAreClosest() {
        let monday = HabitMoment(date(day: 1, hour: 8), timeZone: gmt)
        #expect(monday.closeness(to: HabitMoment(date(day: 8, hour: 8), timeZone: gmt)) == 1)
        let tuesday = monday.closeness(to: HabitMoment(date(day: 2, hour: 8), timeZone: gmt))
        let saturday = monday.closeness(to: HabitMoment(date(day: 6, hour: 8), timeZone: gmt))
        #expect(tuesday > saturday)
        #expect(monday.closeness(to: HabitMoment(date(day: 1, hour: 20), timeZone: gmt)) < 0.01)
        // Either side of midnight is close too.
        let before = HabitMoment(date(day: 1, hour: 23, minute: 45), timeZone: gmt)
        #expect(before.closeness(to: HabitMoment(date(day: 2, hour: 0, minute: 15), timeZone: gmt)) > 0.9)
    }
}

@Suite struct MusicHabitsTests {
    /// Forty songs of piano by four artists, and forty of jazz by four others.
    private static let library: [BaseItemDto] = (0..<80).map { index in
        let isPiano = index < 40
        let artist = "\(isPiano ? "pianist" : "band")-\(index % 4)"
        return BaseItemDto(
            albumArtists: [NameIDPair(id: artist, name: artist)], genres: [isPiano ? "Piano;Classical" : "Jazz"],
            id: "song-\(index)", name: "Song \(index)", type: .audio)
    }

    /// Piano every weekday morning from a playlist, and jazz every evening, for three weeks.
    private static let plays: [MusicPlay] = (1..<22).flatMap { day in
        (0..<5).flatMap { turn in
            [
                MusicPlay(
                    song: "song-\((day * 5 + turn) % 20)", minutes: minutes(day: day, hour: 8, minute: turn * 4),
                    source: "Slow Mornings"),
                MusicPlay(
                    song: "song-\(40 + (day * 5 + turn) % 20)", minutes: minutes(day: day, hour: 20, minute: turn * 4)),
            ]
        }
    }

    private static func habits(_ plays: [MusicPlay] = plays, day: Int = 23, hour: Int) -> MusicHabits {
        MusicHabits(plays: plays, library: library, at: date(day: day, hour: hour, minute: 10), timeZone: gmt)
    }

    @Test func learnsWhatGoesWithTheTime() {
        let morning = Self.habits(hour: 8)
        #expect(morning.knowsThisTime)
        #expect(["piano", "classical"].contains(morning.genres.first))
        #expect(morning.artists.first?.hasPrefix("pianist") == true)
        #expect(morning.sources == ["Slow Mornings"])
        let evening = Self.habits(hour: 20)
        #expect(evening.genres.first == "jazz")
        #expect(evening.sources.isEmpty)
        #expect(evening.score(Self.library[45]) > evening.score(Self.library[5]))
        #expect(morning.score(Self.library[45]) < morning.score(Self.library[5]))
    }

    @Test func oneLongSittingIsNotAHabit() {
        let party = (0..<60).map { MusicPlay(song: "song-\($0)", minutes: minutes(day: 22, hour: 20, minute: $0)) }
        let habits = Self.habits(party, hour: 20)
        #expect(!habits.knowsThisTime)
        #expect(habits.mix(title: "", label: "", from: Self.library) == nil)
    }

    @Test func leansOnUsualTasteAtATimeItDoesNotKnow() {
        let habits = Self.habits(Self.plays.filter { $0.moment.part == .evening }, hour: 14)
        #expect(!habits.knowsThisTime)
        #expect(habits.genres.first == "jazz")
    }

    @Test func nothingLearntScoresNothing() {
        let habits = Self.habits([], hour: 8)
        #expect(Self.library.allSatisfy { habits.score($0) == 0 && !habits.isUnwanted($0) })
        #expect(habits.genres.isEmpty)
        #expect(habits.ranked(Self.library).count == 80)
    }

    @Test func songsAlwaysSkippedAreLeftOut() {
        let skips = (18..<23).map { MusicPlay(song: "song-1", minutes: minutes(day: $0, hour: 9), outcome: .skipped) }
        let habits = Self.habits(skips, hour: 8)
        #expect(habits.isUnwanted(Self.library[1]))
        #expect(!habits.ranked(Self.library).contains { $0.id == "song-1" })
        // One skip isn't enough to lose a song.
        #expect(!Self.habits([skips[0]], hour: 8).isUnwanted(Self.library[1]))
        // Nor are a few, for one that's mostly played.
        let loved = (1..<22).map { MusicPlay(song: "song-1", minutes: minutes(day: $0, hour: 9)) }
        #expect(!Self.habits(skips + loved, hour: 8).isUnwanted(Self.library[1]))
    }

    @Test func friendsInAJamTeachNothing() {
        let shared = Self.plays.map {
            MusicPlay(song: $0.song, minutes: $0.minutes, outcome: .shared, source: $0.source)
        }
        let habits = Self.habits(shared, hour: 8)
        #expect(!habits.knowsThisTime)
        #expect(habits.genres.isEmpty)
        #expect(habits.sources.isEmpty)
    }

    @Test func theMixFitsTheTimeAndStaysPut() throws {
        let mix = try #require(
            Self.habits(hour: 8).mix(title: "Morning Mix", label: "Morning", from: Self.library, size: 20))
        #expect(mix.songs.allSatisfy { ($0.genres ?? []).contains("Piano;Classical") })
        #expect(Set(mix.songs.compactMap(\.id)).count == mix.songs.count)
        // Something they haven't played, too.
        #expect(mix.songs.contains { Int($0.id?.dropFirst(5) ?? "") ?? 0 >= 20 })
        let again = Self.habits(hour: 8).mix(
            title: "Morning Mix", label: "Morning", from: Self.library.reversed(), size: 20)
        #expect(again?.songs.map(\.id) == mix.songs.map(\.id))
        let tomorrow = Self.habits(day: 24, hour: 8).mix(
            title: "Morning Mix", label: "Morning", from: Self.library, size: 20)
        #expect(tomorrow?.songs.map(\.id) != mix.songs.map(\.id))
    }

    @Test func theTimesArtistsComeFirst() {
        let evening = MixMaker.topArtists(
            in: Self.library, listens: ["song-0": [1, 2, 3]], habits: Self.habits(hour: 20))
        #expect(evening.prefix(3).allSatisfy { $0.id.hasPrefix("band") })
        #expect(evening.contains { $0.id == "pianist-0" })
        #expect(Set(evening.map(\.id)).count == evening.count)
        #expect(MixMaker.topArtists(in: Self.library, listens: ["song-0": [1, 2, 3]]).first?.id == "pianist-0")
    }
}

@Suite struct HabitStoreTests {
    private func store() -> (HabitStore, URL) {
        let folder = URL.temporaryDirectory.appending(path: "habits-\(UUID().uuidString)")
        return (HabitStore(folder: folder), folder)
    }

    @Test func keepsWhatWasPlayedBetweenLaunches() async {
        let (store, folder) = store()
        await store.note("a", .heard, from: "Mornings", for: "user", at: date(day: 1, hour: 8), timeZone: gmt)
        await store.note("b", .skipped, for: "user", at: date(day: 1, hour: 9), timeZone: gmt)
        let plays = await HabitStore(folder: folder).plays(for: "user", at: date(day: 2, hour: 8), timeZone: gmt)
        #expect(plays.map(\.song) == ["a", "b"])
        #expect(plays.first?.source == "Mornings")
        #expect(plays.last?.outcome == .skipped)
        #expect(await store.plays(for: "another").isEmpty)
    }

    @Test func takesInOtherDevicesListensOnce() async {
        let (store, _) = store()
        await store.note("a", .heard, for: "user", at: date(day: 1, hour: 8), timeZone: gmt)
        let log = [
            "a": [minutes(day: 1, hour: 8, minute: 1), minutes(day: 1, hour: 12)], "b": [minutes(day: 1, hour: 7)],
        ]
        let now = date(day: 2, hour: 8)
        let plays = await store.plays(for: "user", merging: log, at: now, timeZone: gmt)
        #expect(plays.map(\.song) == ["b", "a", "a"])
        #expect(await store.plays(for: "user", merging: log, at: now, timeZone: gmt) == plays)
    }

    @Test func startingAgainForgetsTheServersLogToo() async {
        let (store, _) = store()
        await store.note("a", .heard, for: "user", at: date(day: 1, hour: 8), timeZone: gmt)
        await store.startAgain(for: "user", at: date(day: 1, hour: 10))
        let log = ["a": [minutes(day: 1, hour: 8), minutes(day: 1, hour: 11)]]
        let plays = await store.plays(for: "user", merging: log, at: date(day: 2, hour: 8), timeZone: gmt)
        #expect(plays.map(\.minutes) == [minutes(day: 1, hour: 11)])
        #expect(await store.start(for: "user") == date(day: 1, hour: 10))
    }

    @Test func forgetsWhatIsOld() async {
        let (store, _) = store()
        await store.note("old", .heard, for: "user", at: date(day: 0, hour: 8), timeZone: gmt)
        await store.note("new", .heard, for: "user", at: date(day: 200, hour: 8), timeZone: gmt)
        #expect(await store.plays(for: "user", at: date(day: 200, hour: 9)).map(\.song) == ["new"])
    }
}

@Suite struct WatchTasteTests {
    private static func movie(_ id: String, _ genre: String, watched: Date? = nil, rating: Float = 7) -> BaseItemDto {
        BaseItemDto(
            communityRating: rating, genres: [genre], id: id, type: .movie,
            userData: UserItemDataDto(isPlayed: watched != nil, key: id, lastPlayedDate: watched))
    }

    private static func episode(_ id: String, of show: String, watched: Date) -> BaseItemDto {
        BaseItemDto(
            id: id, seriesID: show, type: .episode,
            userData: UserItemDataDto(isPlayed: true, key: id, lastPlayedDate: watched))
    }

    private static func show(_ id: String, _ genre: String) -> BaseItemDto {
        BaseItemDto(communityRating: 7, genres: [genre], id: id, type: .series)
    }

    /// Comedies on weekday evenings, and science fiction films on Saturday nights.
    private static let watched: [BaseItemDto] =
        [1, 2, 3, 4, 8, 9, 10, 11].map { episode("episode-\($0)", of: "sitcom", watched: date(day: $0, hour: 19)) }
        + [6, 13, 20, 27].map { movie("film-\($0)", "Science Fiction", watched: date(day: $0, hour: 21)) }
    private static let candidates =
        (0..<10).map { movie("new-film-\($0)", "Science Fiction") } + (0..<10).map { show("new-show-\($0)", "Comedy") }
        + [show("sitcom", "Comedy"), movie("western", "Western", rating: 10)]

    private static func taste(day: Int, hour: Int, start: Date? = nil) -> WatchTaste {
        WatchTaste(
            watched: watched, shows: [show("sitcom", "Comedy")], start: start, at: date(day: day, hour: hour),
            timeZone: gmt)
    }

    @Test func suggestsWhatSuitsTheEvening() {
        let saturday = Self.taste(day: 34, hour: 21)
        #expect(saturday.genres.first == "Science Fiction")
        let films = saturday.suggestions(from: Self.candidates, limit: 6)
        #expect(films.count == 6)
        #expect(films.filter { $0.type == .movie }.count >= 4)
        let tuesday = Self.taste(day: 30, hour: 19).suggestions(from: Self.candidates, limit: 6)
        #expect(tuesday.filter { $0.type == .series }.count >= 4)
    }

    @Test func leavesOutWhatIsStartedAndWhatDoesNotFit() {
        let picked = Self.taste(day: 30, hour: 19).suggestions(from: Self.candidates, limit: 30).compactMap(\.id)
        #expect(!picked.contains("sitcom"))
        #expect(!picked.contains("western"))
    }

    @Test func saysNothingUntilEnoughIsWatched() {
        #expect(!Self.taste(day: 34, hour: 21, start: date(day: 14, hour: 0)).isKnown)
        #expect(
            Self.taste(day: 34, hour: 21, start: date(day: 14, hour: 0)).suggestions(from: Self.candidates, limit: 5)
                .isEmpty)
    }
}
