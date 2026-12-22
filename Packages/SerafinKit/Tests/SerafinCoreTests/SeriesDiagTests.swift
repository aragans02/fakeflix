import Foundation
import JellyfinAPI
import Testing

@testable import SerafinCore

// Throwaway: BookSeries.make as it stands in SerafinFeatures (iOS only), run on the Mac.
struct DiagSeries: Hashable, Identifiable {
    let id: String
    let name: String
    let books: [Audiobook]

    static func make(from playlists: [(playlist: BaseItemDto, partIDs: [String])], books: [Audiobook]) -> [DiagSeries] {
        var bookOfPart: [String: Audiobook] = [:]
        for book in books {
            for part in book.parts { if let id = part.id { bookOfPart[id] = book } }
        }
        return playlists.compactMap { entry in
            var seen = Set<String>()
            let ordered = entry.partIDs.compactMap { bookOfPart[$0] }.filter { seen.insert($0.id).inserted }
            guard let id = entry.playlist.id, !ordered.isEmpty else { return nil }
            return DiagSeries(id: id, name: entry.playlist.name ?? "", books: ordered)
        }
    }
}

@Suite struct SeriesDiagTests {
    @Test func seriesKeepNamesAndBooks() {
        let names = ["A", "B", "C", "D"]
        let lists = names.map { (playlist: BaseItemDto(id: "id-\($0)", name: $0, type: .playlist), partIDs: ["part-\($0)"]) }
        let books = names.map { Audiobook(id: "book-\($0)", parts: [BaseItemDto(id: "part-\($0)", name: $0)]) }
        let made = DiagSeries.make(from: lists, books: books)
        #expect(made.map(\.id) == names.map { "id-\($0)" })
        #expect(made.map(\.name) == names)
        #expect(made.map { $0.books.map(\.id) } == names.map { ["book-\($0)"] })
    }
}
