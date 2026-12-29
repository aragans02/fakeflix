import CoreSpotlight
import Foundation
import JellyfinAPI
import SerafinCore
import SerafinDesign
import SerafinPlayback
import Testing

@testable import SerafinFeatures

@MainActor
@Suite struct AppRequestsTests {
    @Test func aRequestWaitsUntilTheTabsTakeIt() {
        let requests = AppRequests()
        requests.send(.play(itemID: "movie-sintel"))
        #expect(requests.pending == .play(itemID: "movie-sintel"))
        #expect(requests.take() == .play(itemID: "movie-sintel"))
        #expect(requests.pending == nil)
        #expect(requests.take() == nil)
    }

    @Test func aNewerRequestReplacesOneNotYetTaken() {
        let requests = AppRequests()
        requests.send(.show(itemID: "movie-sintel"))
        requests.send(.search("The Kid"))
        #expect(requests.take() == .search("The Kid"))
    }

    @Test(arguments: ["../../System/Info", "a/b", "id?x=1", ""])
    func anItemIDJellyfinWouldNotIssueIsDropped(id: String) {
        let requests = AppRequests()
        requests.send(.show(itemID: id))
        requests.send(.play(itemID: id))
        #expect(requests.pending == nil)
    }
}

@Suite struct IntentLibraryTests {
    private func library(_ media: any MediaSource = SampleMediaSource()) -> IntentLibrary {
        IntentLibrary(media: media) { _ in nil }
    }

    private func items(_ titles: [String]) -> [MediaItem] {
        titles.map { MediaItem(card: MediaCard(id: $0, kind: .movie, title: $0), source: nil) }
    }

    @Test func continueWatchingPlaysWhatWasStartedMostRecently() async throws {
        let media = TestMediaSource(watching: [MockMedia.movies[1], MockMedia.episodes[0]])
        #expect(try await library(media).continueWatching().id == MockMedia.movies[1].id)
    }

    @Test func continueWatchingPassesOverWhatCannotPlayStraightAway() async throws {
        let media = TestMediaSource(watching: [MockMedia.series[0], MockMedia.episodes[0]])
        #expect(try await library(media).continueWatching().id == MockMedia.episodes[0].id)
    }

    @Test func withNothingStartedContinueWatchingSaysSo() async {
        await #expect(throws: IntentError.nothingToContinue) {
            try await library(TestMediaSource(watching: [])).continueWatching()
        }
    }

    @Test func exactTitlesComeFirstThenTitlesStartingWithTheWords() {
        let ranked = IntentLibrary.ranked(
            items(["Billy the Kid", "The Kid Brother", "Kid Auto Races", "The Kid"]), for: "KID")
        #expect(ranked.map(\.card.title) == ["The Kid", "The Kid Brother", "Kid Auto Races", "Billy the Kid"])
    }

    @Test func accentsAndArticlesDoNotCount() {
        let ranked = IntentLibrary.ranked(items(["Metropolis Revisited", "Métropolis"]), for: "the metropolis")
        #expect(ranked.first?.card.title == "Métropolis")
    }

    @Test func aSpokenTitleFindsItsMovie() async throws {
        let entities = try await library().entities(matching: "Sintel")
        let sintel = try #require(entities.first)
        #expect(sintel.id == "movie-sintel")
        #expect(sintel.caption == "Movie · 2010")
    }

    @Test func suggestionsAreContinueWatchingThenNextUp() async throws {
        let entities = try await library().suggestions()
        let expected = (MockLibrary.continueWatching + MockLibrary.nextUp).prefix(IntentLibrary.suggestionLimit)
        #expect(entities.map(\.id) == expected.map(\.id))
    }

    @Test func savedTitlesThatHaveLeftTheServerAreLeftOut() async throws {
        let entities = try await library().entities(for: ["movie-spring", "movie-gone", "series-oz"])
        #expect(entities.map(\.id) == ["movie-spring", "series-oz"])
    }

    @Test func titlesComeWithTheirPosters() async throws {
        let poster = Data([1, 2, 3])
        let library = IntentLibrary(media: SampleMediaSource()) { item in item.id == "movie-sintel" ? poster : nil }
        let entities = try await library.entities(matching: "Sintel")
        #expect(entities.first?.poster == poster)
    }

    @Test func aFailureReadsTheWayTheAppSaysIt() {
        #expect(
            IntentError(SerafinError.serverUnreachable)
                == .failed(
                    "Can't Reach the Server. Check that the server is running and that you're connected to the internet."
                )
        )
        #expect(IntentError(IntentError.locked) == .locked)
    }
}

@Suite struct MediaEntityTests {
    @Test func captionsSayWhatKindOfTitleItIs() throws {
        let sintel = try #require(MockMedia.movies.first { $0.id == "movie-sintel" })
        let caminandes = try #require(MockMedia.series.first { $0.id == "series-caminandes" })
        let episode = try #require(MockMedia.episodes.first)
        #expect(MediaEntity.caption(for: sintel) == "Movie · 2010")
        #expect(MediaEntity.caption(for: caminandes) == "Show · 2013")
        #expect(MediaEntity.caption(for: episode) == episode.eyebrowText)
        #expect(MediaEntity.caption(for: MediaCard(id: "untitled", kind: .movie, title: "Untitled")) == "Movie")
    }

    @Test func spotlightShowsTheTitleCaptionAndPoster() throws {
        let sintel = try #require(MockMedia.movies.first { $0.id == "movie-sintel" })
        let attributes = MediaEntity(MediaItem(card: sintel, source: nil), poster: Data([1])).attributeSet
        #expect(attributes.title == "Sintel")
        #expect(attributes.displayName == "Sintel")
        #expect(attributes.contentDescription == "Movie · 2010")
        #expect(attributes.thumbnailData == Data([1]))
    }
}

@Suite struct TabPathsTests {
    @Test func aTitleOpensOnTheTabShowing() {
        var paths = TabPaths()
        paths.library = [.genres]
        #expect(paths.show("movie-sintel", from: .library) == .library)
        #expect(paths.library == [.genres, .item(id: "movie-sintel")])
        #expect(paths.home.isEmpty)
    }

    @Test func aTitleOpensOnSearchWhenSearchIsShowing() {
        var paths = TabPaths()
        #expect(paths.show("movie-sintel", from: .search) == .search)
        #expect(paths.search == [.item(id: "movie-sintel")])
        #expect(paths.home.isEmpty)
    }

    @Test func theTitleShowingIsNotOpenedTwice() {
        var paths = TabPaths()
        _ = paths.show("movie-sintel", from: .home)
        _ = paths.show("movie-sintel", from: .home)
        #expect(paths.home == [.item(id: "movie-sintel")])
    }
}

@MainActor
@Suite struct OutsideRequestTests {
    @Test func aBookIsAskedForByItsFolderWhichIsNoItemID() {
        let requests = AppRequests()
        requests.send(.openBook(id: "folder/The Time Machine"))
        #expect(requests.take() == .openBook(id: "folder/The Time Machine"))
    }

    @Test(arguments: ["../../System/Info", ""])
    func musicAndPlayingFromTheStartNeedAnItemIDToo(id: String) {
        let requests = AppRequests()
        requests.send(.openMusic(itemID: id))
        requests.send(.playFromStart(itemID: id))
        #expect(requests.pending == nil)
    }
}

@Suite struct MusicEntityTests {
    private let song = BaseItemDto(
        albumArtist: "Scott Joplin", artists: ["Scott Joplin"], id: "song1", name: "Maple Leaf Rag", type: .audio)

    @Test func aSongSaysWhoItIsBy() throws {
        let entity = try #require(MusicEntity(song))
        #expect(entity.kind == .song)
        #expect(entity.caption == "Song · Scott Joplin")
    }

    @Test func onlyMusicBecomesMusic() {
        #expect(MusicEntity(BaseItemDto(id: "movie1", name: "Sintel", type: .movie)) == nil)
        #expect(MusicEntity(BaseItemDto(id: "book1", name: "The Time Machine", type: .audioBook)) == nil)
        #expect(MusicEntity(BaseItemDto(id: "a/b", name: "Maple Leaf Rag", type: .audio)) == nil)
    }

    @Test func eachMatchIsOfferedOnceInOrder() {
        let album = BaseItemDto(id: "album1", name: "Ragtime", type: .musicAlbum)
        #expect(MusicEntity.matches([album, song, album]).map(\.id) == ["album1", "song1"])
    }

    @Test func aNameAndItsArtistComeApartAtTheLastBy() throws {
        let split = try #require(MusicEntity.splitArtist("Stand by Me by The Example Band"))
        #expect(split.name == "Stand by Me")
        #expect(split.artist == "The Example Band")
        #expect(MusicEntity.splitArtist("Maple Leaf Rag") == nil)
    }
}

@Suite struct RequestableEntityTests {
    @Test func theIDCarriesTheKindAndNumber() throws {
        let entity = RequestableEntity(tmdbID: 45745, mediaType: "movie", name: "Sintel", year: "2010")
        #expect(entity.nameAndYear == "Sintel (2010)")
        let parts = try #require(RequestableEntity.parts(of: entity.id))
        #expect(parts.mediaType == "movie")
        #expect(parts.tmdbID == 45745)
    }

    @Test(arguments: ["", "movie", "person-3", "movie-x", "tv--4", "movie-0"])
    func anythingElseIsNotATitle(id: String) {
        #expect(RequestableEntity.parts(of: id) == nil)
    }
}

@MainActor
@Suite struct IntentChoiceTests {
    @Test func aSwitchCanBeSetOrTurnedTheOtherWay() {
        #expect(SwitchChoice.on.value(from: true))
        #expect(!SwitchChoice.off.value(from: true))
        #expect(!SwitchChoice.toggle.value(from: true))
        #expect(SwitchChoice.toggle.value(from: false))
    }

    @Test func everyEqualiserPresetCanBeChosen() {
        let choices = Set(EqualiserChoice.allCases.map(\.rawValue)).subtracting(["off"])
        #expect(choices == Set(Equaliser.Preset.allCases.map(\.rawValue)))
    }

    @Test func everyStreamingQualityCanBeChosen() {
        #expect(Set(StreamingQualityChoice.allCases.map(\.quality)) == Set(PlaybackQuality.allCases))
    }

    @Test func everySettingButTheEqualiserHasAPlaceOfItsOwn() {
        let keys = SettingChoice.allCases.compactMap(\.key)
        #expect(keys.count == SettingChoice.allCases.count - 1)
        #expect(Set(keys).count == keys.count)
        #expect(SettingChoice.equaliser.key == nil)
    }

    @Test func everyChoiceHasAName() {
        #expect(MixChoice.caseDisplayRepresentations.count == MixChoice.allCases.count)
        #expect(AppSection.caseDisplayRepresentations.count == AppSection.allCases.count)
        #expect(SleepTimerChoice.caseDisplayRepresentations.count == SleepTimerChoice.allCases.count)
        #expect(SettingChoice.caseDisplayRepresentations.count == SettingChoice.allCases.count)
        #expect(EqualiserChoice.caseDisplayRepresentations.count == EqualiserChoice.allCases.count)
        #expect(StreamingQualityChoice.caseDisplayRepresentations.count == StreamingQualityChoice.allCases.count)
    }
}

#if os(iOS)
    @Suite struct NowPlayingWordsTests {
        @Test func aSongNamesItsArtistAndAlbum() {
            #expect(
                NowPlayingWords.song(title: "Maple Leaf Rag", artist: "Scott Joplin", album: "Ragtime")
                    == "Maple Leaf Rag by Scott Joplin, from Ragtime")
            #expect(NowPlayingWords.song(title: "Maple Leaf Rag", artist: "", album: nil) == "Maple Leaf Rag")
        }

        @Test func aBookNamesItsAuthorAndChapter() {
            #expect(
                NowPlayingWords.book(title: "The Time Machine", author: "H. G. Wells", chapter: "Chapter 3")
                    == "The Time Machine by H. G. Wells, Chapter 3")
            #expect(
                NowPlayingWords.book(title: "The Time Machine", author: nil, chapter: "The Time Machine")
                    == "The Time Machine")
        }

        @Test func anEpisodeNamesItsShow() {
            #expect(NowPlayingWords.video(title: "Llama Drama", series: "Caminandes") == "Caminandes, Llama Drama")
            #expect(NowPlayingWords.video(title: "Sintel", series: nil) == "Sintel")
        }
    }

    @Suite struct AudiobookEntityTests {
        private let books = ["A Trip in The Time Machine", "The Time Machine", "The Lost World"].map { title in
            Audiobook(
                id: title,
                parts: [
                    BaseItemDto(
                        albumArtist: title == "The Lost World" ? "Arthur Conan Doyle" : "H. G. Wells", id: title,
                        name: title, type: .audioBook)
                ])
        }

        @Test func titlesThatStartWithTheWordsComeFirst() {
            #expect(
                AudiobookEntity.matches(books, for: "the time machine").map(\.title)
                    == ["The Time Machine", "A Trip in The Time Machine"])
        }

        @Test func anAuthorFindsTheirBooks() {
            #expect(AudiobookEntity.matches(books, for: "conan doyle").map(\.title) == ["The Lost World"])
            #expect(AudiobookEntity.matches(books, for: "The Lost World by Arthur Conan Doyle").count == 1)
        }
    }
#endif

@Suite struct SpokenCommandTests {
    @Test(arguments: [
        ("Shuffle my music", SpokenCommand.mix(.shuffle)),
        ("please can you play some music for me", .mix(.shuffle)),
        ("Put some music on in Fakeflix", .mix(.shuffle)),
        ("play my favourites", .mix(.favourites)),
        ("start the DJ", .mix(.dj)),
        ("play something like this", .similar(nil)),
        ("play music like Scott Joplin", .similar("scott joplin")),
        ("find me something to watch", .surprise(.anything)),
        ("carry on with my show", .continueWatching),
        ("read me my book", .continueListening),
        ("stop the music", .pause),
        ("carry on", .resume),
        ("skip this song", .next),
        ("play the last song", .previous),
        ("go back 30 seconds", .skip(seconds: -30)),
        ("skip forward two minutes", .skip(seconds: 120)),
        ("play at one and a half times speed", .speed(1.5)),
        ("speed up", .faster),
        ("stop in twenty minutes", .sleep(minutes: 20)),
        ("turn off in an hour and a half", .sleep(minutes: 90)),
        ("stop playing after this chapter", .sleepAtChapterEnd),
        ("cancel the sleep timer", .sleepOff),
        ("What's playing?", .whatsPlaying),
        ("how long is left in my book", .timeLeft),
        ("I like this song", .keep),
        ("bookmark this", .keep),
        ("turn shuffle off", .shuffle(false)),
        ("play this song on repeat", .repeats(.one)),
        ("add this to my gym playlist", .addToPlaylist("gym")),
        ("open my downloads", .open(.downloads)),
        ("search for Sintel", .search("sintel")),
        ("Sintel", .search("sintel")),
    ])
    func everydayWordingIsUnderstood(said: String, command: SpokenCommand) {
        #expect(SpokenCommand(said) == command)
    }

    private func title(_ said: String) throws -> SpokenCommand.Title {
        guard case .play(let title)? = SpokenCommand(said) else {
            Issue.record("“\(said)” isn't something to play")
            throw CancellationError()
        }
        return title
    }

    @Test(arguments: [
        ("watch Sintel", "sintel", SpokenCommand.Kind.video),
        ("play the next episode of Caminandes", "caminandes", .video),
        ("read The Time Machine", "the time machine", .book),
        ("read something by H. G. Wells", "h. g. wells", .book),
        ("put on some Scott Joplin", "scott joplin", .music(nil)),
        ("play songs by Scott Joplin", "scott joplin", .music(.artist)),
        ("play the album Ragtime", "ragtime", .music(.album)),
        ("play my gym playlist", "gym", .music(.playlist)),
        ("listen to The Lost World", "the lost world", .audio),
    ])
    func theWordsAroundANameSayWhatItIs(said: String, name: String, kind: SpokenCommand.Kind) throws {
        let title = try title(said)
        #expect(title.name == name)
        #expect(title.kind == kind)
    }

    @Test func aNameAloneCouldBeAnything() throws {
        let title = try title("play Sintel")
        #expect(title.name == "sintel")
        #expect(title.kind == nil)
    }

    @Test func shuffledAndFromTheStartAreHeard() throws {
        #expect(try title("play Ragtime on shuffle").isShuffled)
        #expect(try title("read The Time Machine from the beginning").fromStart)
    }

    @Test func aTitleWithSuchWordsOfItsOwnIsKeptWhole() throws {
        #expect(try title("play the song of the lark").said == "the song of the lark")
        #expect(try title("play Skip to My Lou").name == "skip to my lou")
    }

    @Test(arguments: ["", "  ", "?!"])
    func nothingSaidIsNothing(said: String) {
        #expect(SpokenCommand(said) == nil)
    }
}

@Suite struct SpokenFindingTests {
    private func closeness(_ title: String, by creator: String? = nil, _ words: String) -> SpokenFinding.Closeness {
        SpokenFinding.closeness(of: title, by: creator, to: words)
    }

    @Test func punctuationArticlesAndNumberWordsDoNotCount() {
        #expect(closeness("The Time Machine", "time machine") == .exact)
        #expect(closeness("Spider-Woman", "spiderwoman") == .exact)
        #expect(closeness("Chapter 2", "chapter two") == .exact)
    }

    @Test func aSongIsItsNameAndArtist() {
        #expect(closeness("Maple Leaf Rag", by: "Scott Joplin", "maple leaf rag by scott joplin") == .exact)
        #expect(closeness("Maple Leaf Rag", by: "Another Band", "maple leaf rag by scott joplin") == .alike)
        #expect(closeness("The Time Machine", by: "H. G. Wells", "hg wells") == .near)
    }

    @Test func nearerTitlesComeBeforeLooserOnes() {
        #expect(closeness("Ragtime Favourites", "ragtime") == .near)
        #expect(closeness("Best of Ragtime", "ragtime") == .partial)
        #expect(closeness("Bragtimes", "ragtime") == .alike)
    }

    private func music(_ id: String, _ type: BaseItemKind, _ name: String) throws -> SpokenFinding {
        let entity = try #require(MusicEntity(BaseItemDto(id: id, name: name, type: type)))
        return SpokenFinding(subject: .music(entity), closeness: closeness(name, "sintel"))
    }

    @Test func theBestOfEachSortIsKeptAndAnArtistComesFirst() throws {
        let film = SpokenFinding(
            subject: .video(MediaItem(card: MediaCard(id: "film", kind: .movie, title: "Sintel"), source: nil)),
            closeness: .exact)
        let best = SpokenFinding.best([
            try music("album", .musicAlbum, "Sintel"), try music("artist", .musicArtist, "Sintel"), film,
            try music("song", .audio, "Sintel Theme"),
        ])
        #expect(best.count == 2)
        guard case .music(let music)? = best.first(where: { $0.sort == .music })?.subject else {
            Issue.record("No music was kept")
            return
        }
        #expect(music.id == "artist")
    }

    @Test func aFindingFitsTheKindAskedFor() throws {
        let album = try music("album", .musicAlbum, "Sintel")
        #expect(album.fits(nil))
        #expect(album.fits(.audio))
        #expect(album.fits(.music(.album)))
        #expect(!album.fits(.music(.song)))
        #expect(!album.fits(.video))
    }
}
