import Foundation
import SerafinCore

/// What sort of thing the user meant, when a film, a book and some music share the name they said.
enum SpokenSort: String, CaseIterable, Sendable {
    case video, book, music
}

/// Something in the library a spoken name might mean.
struct SpokenFinding: Sendable {
    /// How near a title is to what was said, the nearest first.
    enum Closeness: Int, Comparable, Sendable {
        /// The title itself.
        case exact
        /// The title starts with it, or it's by the artist or author who was named.
        case near
        /// The title has it somewhere.
        case partial
        /// Search thought it alike, as when Siri mishears a name.
        case alike

        static func < (left: Closeness, right: Closeness) -> Bool { left.rawValue < right.rawValue }
    }

    enum Subject: Sendable {
        case video(MediaItem)
        case music(MusicEntity)
        /// A book by its ID and title.
        case book(id: String, title: String)
    }

    let subject: Subject
    let closeness: Closeness

    var sort: SpokenSort {
        switch subject {
        case .video: .video
        case .music: .music
        case .book: .book
        }
    }

    /// Whether this is what the words around the name asked for.
    func fits(_ kind: SpokenCommand.Kind?) -> Bool {
        switch (kind, subject) {
        case (nil, _), (.video, .video), (.book, .book), (.audio, .music), (.audio, .book), (.music(nil), .music): true
        case (.music(let kind?), .music(let music)):
            // An artist whose songs are here without a page of their own is still found, by their songs.
            music.kind == kind || (kind == .artist && music.kind == .song && closeness == .near)
        default: false
        }
    }

    /// How near `title`, by `creator`, is to what was said. "Maple Leaf Rag by Scott Joplin" is that song exactly.
    static func closeness(of title: String, by creator: String?, to words: String) -> Closeness {
        let (name, said, maker) = (plain(title), plain(words), plain(creator ?? ""))
        guard !said.isEmpty else { return .alike }
        func isSame(_ left: String, _ right: String) -> Bool {
            left.replacing(" ", with: "") == right.replacing(" ", with: "")
        }
        if isSame(name, said) { return .exact }
        if !maker.isEmpty {
            if isSame(maker, said) { return .near }
            if let split = MusicEntity.splitArtist(words),
                " \(maker) ".contains(" \(plain(split.artist)) ")
                    || isSame(maker, plain(split.artist))
            {
                let wanted = plain(split.name)
                if isSame(name, wanted) { return .exact }
                if " \(name) ".contains(" \(wanted) ") { return .near }
            }
        }
        if "\(name) ".hasPrefix("\(said) ") { return .near }
        return " \(name) ".contains(" \(said) ") ? .partial : .alike
    }

    /// The findings nearest to what was said, the best of each sort, in the order the library gave them. An artist
    /// comes before a playlist, song or album of the same name.
    static func best(_ findings: [SpokenFinding]) -> [SpokenFinding] {
        guard let nearest = findings.map(\.closeness).min() else { return [] }
        func order(_ finding: SpokenFinding) -> Int {
            guard case .music(let music) = finding.subject else { return 0 }
            return switch music.kind {
            case .artist: 0
            case .playlist: 1
            case .song: 2
            case .album: 3
            }
        }
        let ranked = findings.filter { $0.closeness == nearest }.enumerated()
            // A name that only sounds alike goes by the search's own order.
            .sorted {
                nearest == .alike
                    ? $0.offset < $1.offset : (order($0.element), $0.offset) < (order($1.element), $1.offset)
            }
            .map(\.element)
        var seen: Set<SpokenSort> = []
        return ranked.filter { seen.insert($0.sort).inserted }
    }

    private static let digits = [
        "one": "1", "two": "2", "three": "3", "four": "4", "five": "5", "six": "6", "seven": "7", "eight": "8",
        "nine": "9", "ten": "10",
    ]

    /// Letters and digits in lowercase, without accents, a leading article or punctuation, and with numbers as
    /// digits, since Siri writes some out and not others.
    private static func plain(_ words: String) -> String {
        IntentLibrary.comparable(words)
            .replacing("&", with: " and ")
            .replacing(/['’.]/, with: "")
            .split { !$0.isLetter && !$0.isNumber }
            .map { digits[String($0)] ?? String($0) }
            .joined(separator: " ")
    }
}
