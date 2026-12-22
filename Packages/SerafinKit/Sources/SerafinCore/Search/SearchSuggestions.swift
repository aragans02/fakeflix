import Foundation

/// What the user is probably typing, and names put in the order they match it.
public enum SearchSuggestions {
    /// Up to `limit` of `names` that what's typed is the start of, or a misspelling of, the likeliest first. A name
    /// that is already what's typed isn't one of them, and neither is one that differs only in case or accents from
    /// another.
    ///
    /// - Parameter names: Names from everywhere, the likelier ones first where they match equally well.
    public static func completions(of typed: String, from names: [String], limit: Int = 5) -> [String] {
        let term = SearchText.folded(typed)
        guard !term.isEmpty else { return [] }
        var seen: Set<String> = [term]
        let unique = names.filter { name in
            let folded = SearchText.folded(name)
            return !folded.isEmpty && name.count <= 60 && seen.insert(folded).inserted
        }
        let index = SearchIndex(
            unique.enumerated().map { offset, name in
                SearchIndex.Entry(title: name, boost: 0.1 * (1 - Double(offset) / Double(unique.count)))
            })
        return index.search(typed, limit: limit).hits.map { unique[$0.entry] }
    }

    /// `typed` as it was probably meant, from names that are spelt right, such as an encyclopedia's titles; or nil
    /// when it's right already, is the start of one of them, or is like none of them.
    public static func correction(of typed: String, from names: [String]) -> String? {
        let term = SearchText.folded(typed)
        guard term.count >= 4, !names.contains(where: { startsWithWords(SearchText.folded($0), term) }) else {
            return nil
        }
        let index = SearchIndex(names.map { SearchIndex.Entry(title: $0) })
        let answer = index.search(typed)
        guard let best = answer.hits.first, best.score >= 0.6, answer.correction != nil else { return nil }
        let name = names[best.entry]
        return SearchText.folded(name) == term ? nil : name
    }

    /// A name to put in order, and how much it's wanted whatever is typed.
    public struct Candidate: Sendable {
        /// What it's called.
        public let title: String
        /// Who it's by.
        public let maker: String?
        /// From 0 to about 0.5, added to how well it matches.
        public let boost: Double
        /// What it scores at least, for something its source is sure of, such as a song found by its album.
        public let floor: Double

        /// Creates a candidate.
        public init(title: String, maker: String? = nil, boost: Double = 0, floor: Double = 0) {
            self.title = title
            self.maker = maker
            self.boost = boost
            self.floor = floor
        }
    }

    /// The positions of `candidates` in the order they match `typed`, best first. What doesn't match, which its source
    /// found for a reason of its own such as a name in another language, comes last in the order given.
    ///
    /// - Parameter correction: What was probably meant, which candidates may match instead.
    public static func ranked(_ candidates: [Candidate], for typed: String, correction: String? = nil) -> [Int] {
        let index = index(of: candidates)
        var scores = candidates.map(\.floor)
        for term in [typed, correction].compactMap(\.self) {
            for hit in index.search(term, limit: candidates.count).hits {
                scores[hit.entry] = max(scores[hit.entry], hit.score)
            }
        }
        return candidates.indices.sorted { a, b in scores[a] != scores[b] ? scores[a] > scores[b] : a < b }
    }

    /// The positions of the `candidates` that match `typed`, best first.
    public static func matching(_ candidates: [Candidate], for typed: String) -> [Int] {
        index(of: candidates).search(typed, limit: candidates.count).hits.map(\.entry)
    }

    /// `typed` with its misspelt words put right, from titles and makers that are spelt right, or nil when it needs
    /// nothing put right or is like none of them.
    public static func correction(of typed: String, among candidates: [Candidate]) -> String? {
        guard typed.count >= 4 else { return nil }
        let answer = index(of: candidates).search(typed)
        return (answer.hits.first?.score ?? 0) >= 0.6 ? answer.correction : nil
    }

    private static func index(of candidates: [Candidate]) -> SearchIndex {
        SearchIndex(
            candidates.map {
                SearchIndex.Entry(title: $0.title, makers: [$0.maker].compactMap(\.self), boost: $0.boost)
            })
    }

    /// `text` with case, accents, punctuation and spacing evened out, for telling whether two names are the same.
    public static func plain(_ text: String) -> String { SearchText.folded(text) }

    private static func startsWithWords(_ name: String, _ term: String) -> Bool {
        name.hasPrefix(term) || name.replacing(" ", with: "").hasPrefix(term.replacing(" ", with: ""))
    }
}
