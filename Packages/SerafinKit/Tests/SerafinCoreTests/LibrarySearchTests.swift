import Foundation
import JellyfinAPI
import Testing

@testable import SerafinCore

@Suite struct LibrarySearchTests {
    private let shelf = SearchShelf([
        .item(BaseItemDto(id: "film", name: "Nosferatu", originalTitle: "Eine Symphonie des Grauens", type: .movie)),
        .item(BaseItemDto(id: "show", name: "Sherlock Holmes", type: .series)),
        .item(BaseItemDto(id: "episode", name: "The Speckled Band", seriesName: "Sherlock Holmes", type: .episode)),
        .item(BaseItemDto(albumArtist: "Beethoven", id: "song", name: "Moonlight Sonata", type: .audio)),
    ])

    private func ids(_ term: String) -> [String] { shelf.search(term).matches.map(\.find.id) }

    @Test func anEpisodeIsFoundByItsShowAndAFilmByItsOriginalTitle() {
        #expect(ids("sherlock speckled").first == "episode")
        #expect(ids("sherlok holmes").first == "show")
        #expect(ids("symphonie grauens") == ["film"])
        #expect(ids("bethoven moonlight") == ["song"])
    }

    @Test func theServersCopyReplacesTheDevicesAndNewThingsJoin() {
        let fresh = BaseItemDto(
            id: "film", name: "Nosferatu", type: .movie, userData: UserItemDataDto(isPlayed: true, key: ""))
        let new = BaseItemDto(id: "new", name: "Nosferatu Returns", type: .movie)
        let merged = shelf.search("nosferatu").merging([new, fresh], for: "nosferatu")
        #expect(merged.matches.map(\.find.id) == ["film", "new"])
        #expect(merged.matches.first?.find.item?.userData?.isPlayed == true)
        #expect(merged.correction == nil)
    }

    @Test func wikipediasTitlesLoseWhatTellsThemApart() {
        let answer = Data(
            #"["nosfartu",["Nosferatu","Nosferatu (2024 film)","(What) Now"],["","",""],["","",""]]"#.utf8)
        #expect(WebSpelling.titles(in: answer) == ["Nosferatu", "Nosferatu", "(What) Now"])
        #expect(WebSpelling.titles(in: Data("{}".utf8)).isEmpty)
        #expect(WebSpelling.language(of: "காதல்") == "ta")
        #expect(WebSpelling.language(of: "metropolis") == "en")
    }

    @Test func deezersSongsAreRead() throws {
        let answer = Data(
            #"{"data":[{"id":7,"title":"Moonlight Sonata","duration":300,"artist":{"name":"Beethoven"},"album":{"title":"Sonatas","cover_medium":"https://example.com/c.jpg"}},{"id":8}],"total":2}"#
                .utf8)
        let tracks = MusicCatalogue.deezerTracks(from: answer)
        let track = try #require(tracks.first)
        #expect(tracks.count == 1)
        #expect(track.title == "Moonlight Sonata")
        #expect(track.artist == "Beethoven")
        #expect(track.durationMs == 300_000)
        #expect(MusicCatalogue.deezerTracks(from: Data(#"{"error":{"code":4}}"#.utf8)).isEmpty)
    }
}
