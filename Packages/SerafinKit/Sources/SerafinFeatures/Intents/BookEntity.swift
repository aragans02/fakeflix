import AppIntents
import Foundation
import SerafinCore

#if os(iOS)

    /// An audiobook, as Siri and Shortcuts see it.
    public struct AudiobookEntity: AppEntity {
        public static let typeDisplayRepresentation = TypeDisplayRepresentation(
            name: LocalizedStringResource("Audiobook", comment: "What Siri and Shortcuts call an audiobook."))

        public static let defaultQuery = AudiobookEntityQuery()

        /// The book's ID, made from its parts' folder.
        public let id: String
        /// The title.
        let title: String
        /// The author, when the server knows.
        let author: String?

        /// An entity for a book.
        init(_ book: Audiobook) {
            id = book.id
            title = book.title
            author = book.author
        }

        public var displayRepresentation: DisplayRepresentation {
            DisplayRepresentation(
                title: LocalizedStringResource(
                    "\(title)", comment: "Text from the library or the app, shown as it is."),
                subtitle: author.map {
                    LocalizedStringResource("\($0)", comment: "Text from the library or the app, shown as it is.")
                },
                image: DisplayRepresentation.Image(systemName: "book.closed")
            )
        }

        /// Books whose title or author holds `words`, or the title and author of "The Time Machine by H. G. Wells",
        /// titles that start with the words first.
        static func matches(_ books: [Audiobook], for words: String) -> [Audiobook] {
            let split = MusicEntity.splitArtist(words)
            let found = books.filter { book in
                if book.title.localizedStandardContains(words) { return true }
                if book.author?.localizedStandardContains(words) == true { return true }
                guard let split else { return false }
                return book.title.localizedStandardContains(split.name)
                    && book.author?.localizedStandardContains(split.artist) == true
            }
            func starts(_ book: Audiobook) -> Bool {
                book.title.range(of: words, options: [.anchored, .caseInsensitive, .diacriticInsensitive]) != nil
            }
            return found.filter(starts) + found.filter { !starts($0) }
        }
    }

    /// Finds audiobooks for Siri and Shortcuts. While the app lock is on it suggests nothing and refuses to search.
    public struct AudiobookEntityQuery: EntityStringQuery, EnumerableEntityQuery {
        /// The most books Siri and Shortcuts suggest: the ones being listened to, then the newest.
        private static let suggestionLimit = 30

        @Dependency private var session: AppSession
        @Dependency private var lock: AppLock

        /// Creates the query.
        public init() {}

        public func entities(for identifiers: [AudiobookEntity.ID]) async throws -> [AudiobookEntity] {
            let books = try await books()
            return identifiers.compactMap { id in books.first { $0.id == id } }.map(AudiobookEntity.init)
        }

        public func entities(matching string: String) async throws -> [AudiobookEntity] {
            AudiobookEntity.matches(try await books(), for: string).map(AudiobookEntity.init)
        }

        public func allEntities() async throws -> [AudiobookEntity] {
            try await books().map(AudiobookEntity.init)
        }

        @MainActor public func suggestedEntities() async throws -> [AudiobookEntity] {
            guard !lock.isEnabled else { return [] }
            return try await RecentSuggestions.names("books", for: session) {
                let books = try await self.books().sorted {
                    ($0.lastPlayed ?? .distantPast, $0.added ?? .distantPast)
                        > ($1.lastPlayed ?? .distantPast, $1.added ?? .distantPast)
                }
                return books.prefix(Self.suggestionLimit).map(AudiobookEntity.init)
            }
        }

        @MainActor private func books() async throws -> [Audiobook] {
            guard !lock.isEnabled else { throw IntentError.locked }
            return try await IntentDesk.open(session).books()
        }
    }

#endif
