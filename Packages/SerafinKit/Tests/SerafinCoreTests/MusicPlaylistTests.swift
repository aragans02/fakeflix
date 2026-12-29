import Foundation
import JellyfinAPI
import Testing

@testable import SerafinCore

@Suite struct MusicPlaylistTests {
    private static let music = String(repeating: "a", count: 32)
    private static let books = String(repeating: "b", count: 32)
    private static let gone = String(repeating: "c", count: 32)

    @Test func aLongListGoesInSeveralRequests() async throws {
        let host = "playlist-batches.example.com"
        StubURLProtocol.stub("\(host):443", path: "/Playlists/\(Self.music)/Items", .json(204, ""))
        let ids = (0..<230).map { String(format: "%032x", $0) }
        try await library(on: host).addToPlaylist(Self.music, songIDs: ids)
        let requests = StubURLProtocol.requests(to: "\(host):443", path: "/Playlists/\(Self.music)/Items")
        #expect(requests.count == 3)
    }

    @Test func batchesKeepEveryIDInOrder() {
        let ids = (0..<201).map(String.init)
        let batches = LibraryRepository.batches(of: ids)
        #expect(batches.map(\.count) == [100, 100, 1])
        #expect(batches.flatMap { $0 } == ids)
        #expect(LibraryRepository.batches(of: []).isEmpty)
    }

    /// One playlist deleted since the list was read doesn't empty the shelf, and music playlists aren't read in full.
    @Test func bookPlaylistsPassOverMusicAndPlaylistsThatHaveGone() async throws {
        let host = "book-playlists.example.com"
        let lists = [Self.music, Self.books, Self.gone].map { #"{"Id":"\#($0)","Type":"Playlist","Name":"List"}"# }
        StubURLProtocol.stub(
            "\(host):443", path: "/Items", .json(200, #"{"Items":[\#(lists.joined(separator: ","))]}"#))
        StubURLProtocol.stub(
            "\(host):443", path: "/Playlists/\(Self.music)/Items",
            .json(200, #"{"Items":[{"Id":"song-1","Type":"Audio"}]}"#))
        StubURLProtocol.stub(
            "\(host):443", path: "/Playlists/\(Self.books)/Items",
            .json(200, #"{"Items":[{"Id":"part-1","Type":"AudioBook"}]}"#))
        StubURLProtocol.stub("\(host):443", path: "/Playlists/\(Self.gone)/Items", .json(404, "{}"))

        let found = try await library(on: host).bookPlaylists()
        #expect(found.map(\.id) == [Self.books])
        #expect(found.first?.partIDs == ["part-1"])
        #expect(StubURLProtocol.requests(to: "\(host):443", path: "/Playlists/\(Self.music)/Items").count == 1)
    }

    /// Each playlist keeps its own name and books, however many there are and whichever answers first.
    @Test func bookPlaylistsKeepTheirOwnNamesAndBooks() async throws {
        let host = "book-playlist-names.example.com"
        let ids = (0..<6).map { String(repeating: String($0), count: 32) }
        let lists = ids.map { #"{"Id":"\#($0)","Type":"Playlist","Name":"List \#($0.prefix(1))"}"# }
        StubURLProtocol.stub(
            "\(host):443", path: "/Items", .json(200, #"{"Items":[\#(lists.joined(separator: ","))]}"#))
        for (index, id) in ids.enumerated() {
            // The fourth is music, between two series.
            let type = index == 3 ? "Audio" : "AudioBook"
            let parts = (0..<3).map { #"{"Id":"part-\#(index)-\#($0)","Type":"\#(type)"}"# }
            StubURLProtocol.stub(
                "\(host):443", path: "/Playlists/\(id)/Items",
                .json(200, #"{"Items":[\#(parts.joined(separator: ","))]}"#))
        }

        let found = try await library(on: host).bookPlaylists()
        let books = [0, 1, 2, 4, 5]
        #expect(found.map(\.id) == books.map { ids[$0] })
        #expect(found.map(\.name) == books.map { "List \($0)" })
        #expect(found.map(\.partIDs) == books.map { book in (0..<3).map { "part-\(book)-\($0)" } })
    }

    /// The Music tab lists every music playlist, in order, and leaves out the ones of books.
    @Test func musicPlaylistsKeepTheirOrderAndLeaveOutBooks() async throws {
        let host = "music-playlist-names.example.com"
        let ids = (0..<5).map { String(repeating: String($0), count: 32) }
        let lists = ids.map { #"{"Id":"\#($0)","Type":"Playlist","Name":"List \#($0.prefix(1))"}"# }
        StubURLProtocol.stub(
            "\(host):443", path: "/Items", .json(200, #"{"Items":[\#(lists.joined(separator: ","))]}"#))
        StubURLProtocol.stub(
            "\(host):443", path: "/UserViews",
            .json(200, #"{"Items":[{"Id":"\#(Self.music)","CollectionType":"music"}]}"#))
        for (index, id) in ids.enumerated() {
            let type = index == 0 || index == 3 ? "AudioBook" : "Audio"
            StubURLProtocol.stub(
                "\(host):443", path: "/Playlists/\(id)/Items",
                .json(200, #"{"Items":[{"Id":"song-\#(index)","Type":"\#(type)"}]}"#))
        }
        let found = try await library(on: host).musicPlaylists()
        #expect(found.map(\.name) == ["List 1", "List 2", "List 4"])
    }

    /// A series has its own name and books in the playlist's order, a book in many files counting once.
    @Test func seriesPairEachNameWithItsBooks() {
        let books = ["one", "two", "three"].map { name in
            let parts = (1...2).map { (part: Int) in BaseItemDto(id: "\(name)-\(part)", indexNumber: part) }
            return Audiobook(id: name, parts: parts)
        }
        let playlists = [
            BookPlaylist(id: "a", name: "First", partIDs: ["two-1", "two-2", "one-1", "one-2"]),
            BookPlaylist(id: "b", name: "Not here", partIDs: ["elsewhere"]),
            BookPlaylist(id: "c", name: "Second", partIDs: ["three-1", "three-2"]),
        ]
        let series = BookSeries.make(from: playlists, books: books)
        #expect(series.map(\.id) == ["a", "c"])
        #expect(series.map(\.name) == ["First", "Second"])
        #expect(series.map { $0.books.map(\.id) } == [["two", "one"], ["three"]])
    }

    /// A device that keeps adding to the log still reads it again, so it doesn't drop what others have added.
    @Test func addingToTheListenLogDoesNotKeepItLonger() {
        let cache = ListenLogCache()
        cache.update(ListenPreferences(id: "one"), for: "user")
        #expect(cache.value(for: "user")?.id == "one")
        cache.update(ListenPreferences(id: "two"), for: "user")
        #expect(cache.value(for: "user")?.id == "two")
    }
}
