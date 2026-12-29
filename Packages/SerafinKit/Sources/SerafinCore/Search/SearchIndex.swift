import Foundation

/// The names in a library, ready to be searched on the device in a few milliseconds, so results change with every
/// letter typed and need no connection.
///
/// A word typed matches a name's word that is the same, that starts with it, that sounds like it, or that is a typo
/// or two away. The words can come from different places, as in "yellow coldplay" or "dune 2021", and from any script.
struct SearchIndex: Sendable {
    /// Something to find.
    struct Entry: Sendable {
        /// What it's called.
        var title: String
        /// Other names for it, such as a film's original title.
        var otherTitles: [String] = []
        /// Who made it, or the show it belongs to.
        var makers: [String] = []
        /// The album a song is on.
        var album: String?
        /// Its genres.
        var genres: [String] = []
        /// Words that narrow a search but find nothing alone: the year, and what kind of thing it is.
        var details: [String] = []
        /// Whether its initials find it, as "lotr" does.
        var hasInitials = false
        /// Added to its score, up to about 0.3, for things more likely to be wanted: an artist over their songs, and
        /// what's played often.
        var boost = 0.0
    }

    /// Something found.
    struct Hit: Sendable {
        /// Its place in the entries.
        let entry: Int
        /// How well it matches: about 1 for the words alone, more for a title typed in full.
        let score: Double
    }

    /// What a search found.
    struct Answer: Sendable {
        /// The best first.
        var hits: [Hit] = []
        /// The words as they were probably meant, when what was typed matches nothing as it stands.
        var correction: String?
    }

    // MARK: - Contents

    /// Where a word stands in an entry, and so how much it counts.
    private enum Field: UInt8 {
        case title, otherTitle, maker, album, genre, detail, initials

        var weight: Double {
            switch self {
            case .title: 1
            case .otherTitle: 0.92
            case .maker: 0.86
            case .album: 0.6
            case .genre: 0.5
            case .detail: 0.6
            case .initials: 0.8
            }
        }

        /// Whether only the whole word matches.
        var isExact: Bool { self == .detail || self == .initials }
    }

    private struct Posting {
        let entry: Int32
        let field: Field
        let isAlternate: Bool
    }

    /// One of the different words in the library.
    private struct Term {
        let text: String
        let letters: Range<Int>
        /// Which letters it has, as a bit each, to rule out words too different before comparing them.
        let mask: UInt64
        let sound: String
        /// Whether it stands anywhere that takes more than an exact match.
        var isLoose = false
        /// Whether it's a word of a name, rather than another way to write one, so it can be offered as a correction.
        var isProper = false
    }

    private var terms: [Term] = []
    private var letters: [UInt16] = []
    private var postings: [[Posting]] = []
    /// Each entry's title, folded, and in Latin letters where it isn't.
    private var titles: [[String]] = []
    private var boosts: [Double] = []

    /// How many entries there are.
    var count: Int { titles.count }

    init(_ entries: [Entry]) {
        var ids: [String: Int] = [:]
        // The same artists, albums and genres come up on many songs.
        var known: [String: [SearchText.Word]] = [:]
        titles.reserveCapacity(entries.count)

        for (index, entry) in entries.enumerated() {
            var added: Set<Int> = []
            func add(_ word: String, _ field: Field, alternate: Bool) {
                let id: Int
                if let known = ids[word] {
                    id = known
                } else {
                    id = terms.count
                    ids[word] = id
                    let start = letters.count
                    letters.append(contentsOf: word.utf16)
                    terms.append(
                        Term(
                            text: word, letters: start..<letters.count, mask: Self.mask(letters[start...]),
                            sound: SearchText.sound(of: word)))
                    postings.append([])
                }
                if !field.isExact { terms[id].isLoose = true }
                if !alternate, !field.isExact { terms[id].isProper = true }
                // The fields come in order of weight, so a word's first place in an entry is its best.
                guard added.insert(id).inserted else { return }
                postings[id].append(Posting(entry: Int32(index), field: field, isAlternate: alternate))
            }
            func add(_ text: String, _ field: Field) {
                let words: [SearchText.Word]
                if let found = known[text] {
                    words = found
                } else {
                    words = SearchText.words(of: text)
                    if field != .title { known[text] = words }
                }
                for word in words { add(word.text, field, alternate: word.isAlternate) }
            }
            add(entry.title, .title)
            for title in entry.otherTitles { add(title, .otherTitle) }
            for maker in entry.makers { add(maker, .maker) }
            if let album = entry.album { add(album, .album) }
            for genre in entry.genres { add(genre, .genre) }
            for detail in entry.details { add(detail, .detail, alternate: false) }
            if entry.hasInitials {
                // A long title is known by the part before its subtitle too.
                for name in [entry.title, String(entry.title.prefix { $0 != ":" })] {
                    if let initials = SearchText.initials(of: name) { add(initials, .initials, alternate: true) }
                }
            }
            titles.append(
                ([entry.title] + entry.otherTitles).flatMap {
                    [SearchText.folded($0)] + SearchText.latinSpellings(of: $0)
                })
            boosts.append(entry.boost)
        }
    }

    // MARK: - Searching

    /// The entries that match `query`, best first, up to `limit`.
    func search(_ query: String, limit: Int = 200) -> Answer {
        let folded = SearchText.folded(query)
        let words = folded.split(separator: " ").prefix(12).map(String.init)
        guard !words.isEmpty, !titles.isEmpty else { return Answer() }

        var scores: [Int32: Double] = [:]
        let direct = matches(words, wholeQuery: true)
        scores = direct.scores
        // Words run together that a name keeps apart are caught by the name's own run-together form; words kept apart
        // that a name runs together are caught here, as "cold play" for "Coldplay".
        if words.count > 1, words.count <= 4 {
            scores.merge(
                matches([words.joined()], wholeQuery: false).scores.mapValues { $0 * 0.95 }, uniquingKeysWith: max)
        }
        // A query in another script also finds names written in Latin letters.
        let latin = SearchText.latinSpellings(of: query)
        for spelling in latin {
            let words = spelling.split(separator: " ").map(String.init)
            scores.merge(matches(words, wholeQuery: false).scores.mapValues { $0 * 0.9 }, uniquingKeysWith: max)
            if words.count > 1 {
                scores.merge(
                    matches([words.joined()], wholeQuery: false).scores.mapValues { $0 * 0.9 }, uniquingKeysWith: max)
            }
        }

        let phrases = [folded] + latin
        var hits = scores.map { entry, score in
            Hit(
                entry: Int(entry),
                score: score + boosts[Int(entry)] * min(1, score)
                    + titleBonus(of: Int(entry), for: phrases, wordCount: words.count))
        }
        hits.sort { $0.score != $1.score ? $0.score > $1.score : $0.entry < $1.entry }
        // What only half matches is noise beside something that matches well.
        if let best = hits.first?.score {
            let cut = best * (best > 0.9 ? 0.5 : 0.6)
            hits = Array(hits.prefix { $0.score >= cut }.prefix(limit))
        }
        // The words weren't wrong when the best match came from running them together or from another spelling.
        let isDirect = hits.first.map { direct.scores[Int32($0.entry)] == scores[Int32($0.entry)] } ?? false
        return Answer(hits: hits, correction: isDirect ? direct.correction : nil)
    }

    /// More for a title that is what was typed, starts with it or holds it as a phrase, and for one with little else.
    private func titleBonus(of entry: Int, for phrases: [String], wordCount: Int) -> Double {
        var best = 0.0
        for title in titles[entry] {
            for phrase in phrases where !title.isEmpty {
                let bare = Self.withoutArticle(title)
                var bonus = 0.0
                if title == phrase || bare == phrase || bare == Self.withoutArticle(phrase) {
                    bonus = 0.6
                } else if title.hasPrefix(phrase) || bare.hasPrefix(phrase) {
                    bonus = 0.25
                } else if wordCount > 1, title.contains(phrase) {
                    bonus = 0.15
                }
                bonus += 0.1 * min(1, Double(phrase.utf8.count) / Double(title.utf8.count))
                best = max(best, bonus)
            }
        }
        return best
    }

    private static func withoutArticle(_ title: String) -> String {
        for article in ["the ", "a ", "an "] where title.hasPrefix(article) {
            return String(title.dropFirst(article.count))
        }
        return title
    }

    /// The entries that have every word typed, or every one but one of three or more, with how well they match; and
    /// the words as they were probably meant.
    private func matches(_ words: [String], wholeQuery: Bool) -> (scores: [Int32: Double], correction: String?) {
        let counted = words.map { SearchText.commonWords.contains($0) ? 0.2 : 1.0 }
        let total = counted.reduce(0, +)
        // Only common words were typed, such as "the": they count as much as any other.
        let meaningful = counted.contains(1)
        let mayMiss = counted.count(where: { $0 == 1 }) >= 3 ? 1.0 : 0
        var sums: [Int32: (score: Double, missed: Double)] = [:]
        var corrected = words
        var isCorrected = false
        var missedBefore = 0.0

        for (index, word) in words.enumerated() {
            let isLast = index == words.count - 1
            let found = matchingTerms(word, isLast: isLast)
            var best: [Int32: Double] = [:]
            for (term, weight) in found.terms {
                for posting in postings[term] {
                    // A year or a kind alone would match far too much.
                    if posting.field == .detail, words.count == 1 { continue }
                    if posting.field.isExact, weight < 1 { continue }
                    let score = weight * posting.field.weight * (posting.isAlternate ? 0.95 : 1)
                    if score > best[posting.entry, default: 0] { best[posting.entry] = score }
                }
            }
            if let correction = found.correction {
                corrected[index] = correction
                isCorrected = true
            }
            let weight = meaningful ? counted[index] : 1
            let missing = meaningful && counted[index] < 1 ? 0 : 1.0
            if index == 0 {
                sums = best.mapValues { ($0 * weight, 0) }
                // Entries without the first word may still have all the others.
                missedBefore = missing
                continue
            }
            var next: [Int32: (score: Double, missed: Double)] = [:]
            for (entry, sum) in sums {
                if let score = best[entry] {
                    next[entry] = (sum.score + score * weight, sum.missed)
                } else if sum.missed + missing <= mayMiss {
                    next[entry] = (sum.score, sum.missed + missing)
                }
            }
            if missedBefore <= mayMiss {
                for (entry, score) in best where sums[entry] == nil { next[entry] = (score * weight, missedBefore) }
            }
            missedBefore += missing
            sums = next
        }
        let divisor = meaningful ? total : Double(words.count)
        let scores = sums.mapValues { sum in
            sum.score / divisor * (sum.missed > 0 ? 0.75 : 1)
        }
        return (scores, wholeQuery && isCorrected ? corrected.joined(separator: " ") : nil)
    }

    /// The library's words that `word` may mean, with how sure each is, from 0 to 1; and the likeliest of them when
    /// none is what was typed.
    private func matchingTerms(_ word: String, isLast: Bool) -> (terms: [(Int, Double)], correction: String?) {
        let typed = Array(word.utf16)
        let mask = Self.mask(typed[...])
        let sound = SearchText.sound(of: word)
        let digits = SearchText.number(word)
        let budget = Self.typos(allowedIn: typed.count, isNumber: word.allSatisfy(\.isNumber))
        var rows = Rows(width: typed.count + budget + 2)
        var found: [(Int, Double)] = []
        var hasDirectMatch = false
        var correction: (term: Int, rank: Double)?

        for index in terms.indices {
            let term = terms[index]
            let length = term.letters.count
            var weight = 0.0
            var isDirect = false
            if length == typed.count, term.mask == mask, letters[term.letters].elementsEqual(typed) {
                weight = 1
                isDirect = true
            } else if !term.isLoose {
                if let digits, term.text == digits { weight = 0.95 } else { continue }
            } else if length > typed.count, mask & ~term.mask == 0, letters[term.letters].starts(with: typed) {
                let share = Double(typed.count) / Double(length)
                weight = (isLast ? 0.76 : 0.55) + 0.2 * share
                isDirect = true
            } else if let digits, term.text == digits {
                weight = 0.95
                isDirect = true
            } else {
                if !sound.isEmpty, !term.sound.isEmpty {
                    if sound == term.sound {
                        weight = 0.74
                    } else if isLast, sound.utf8.count >= 4, term.sound.hasPrefix(sound) {
                        weight = 0.56
                    }
                }
                if budget > 0, length + budget >= typed.count, (mask & ~term.mask).nonzeroBitCount <= budget {
                    let typos = distance(typed, letters[term.letters], within: budget, rows: &rows)
                    // Few people get the first letter wrong.
                    let start = typed.first == letters[term.letters.lowerBound] ? 0 : 0.1
                    if let whole = typos.whole, whole < 3 || start == 0 {
                        weight = max(weight, 0.92 - 0.14 * Double(whole) - start)
                    }
                    if isLast, typed.count >= 4, let prefix = typos.prefix,
                        prefix < budget || typed.count >= 8 || budget == 1
                    {
                        weight = max(weight, 0.74 - 0.16 * Double(prefix) - start)
                    }
                }
                if weight == 0, typed.count >= (typed.contains { $0 > 127 } ? 2 : 4), length > typed.count,
                    mask & ~term.mask == 0, contains(letters[term.letters], typed)
                {
                    weight = 0.45
                    isDirect = true
                }
            }
            guard weight > 0 else { continue }
            hasDirectMatch = hasDirectMatch || isDirect
            // Not from a loose likeness, and not from letters to digits, as in "Se7en".
            if !isDirect, term.isProper, weight >= 0.48,
                term.text.contains(where: \.isNumber) == word.contains(where: \.isNumber)
            {
                // Between words equally close, the one the library has more of.
                let rank = weight + 0.02 * log2(Double(postings[index].count) + 1)
                if rank > correction?.rank ?? 0 { correction = (index, rank) }
            }
            found.append((index, weight))
        }
        if hasDirectMatch {
            // The word is one the library knows, so what's merely close to it matters much less.
            let known = found.contains { $0.1 == 1 }
            found = found.map {
                (
                    $0.0,
                    $0.1 < 0.93 && terms[$0.0].text.utf16.starts(with: typed) == false
                        ? $0.1 * (known ? 0.6 : 0.8) : $0.1
                )
            }
        }
        return (found, hasDirectMatch ? nil : correction.map { terms[$0.term].text })
    }

    // MARK: - Comparing letters

    /// How many typos a word of `length` letters may have.
    private static func typos(allowedIn length: Int, isNumber: Bool) -> Int {
        if isNumber { return 0 }
        switch length {
        case ..<4: return 0
        case 4...5: return 1
        case 6...8: return 2
        default: return 3
        }
    }

    private static func mask(_ letters: ArraySlice<UInt16>) -> UInt64 {
        letters.reduce(0) { $0 | 1 << UInt64($1 & 63) }
    }

    private func contains(_ text: ArraySlice<UInt16>, _ part: [UInt16]) -> Bool {
        guard text.count >= part.count else { return false }
        for start in text.startIndex...(text.endIndex - part.count) where text[start...].starts(with: part) {
            return true
        }
        return false
    }

    /// Working space for ``distance(_:_:within:rows:)``, kept between words.
    private struct Rows {
        var before: [Int]
        var last: [Int]
        var current: [Int]

        init(width: Int) {
            before = Array(repeating: 0, count: width + 1)
            last = before
            current = before
        }
    }

    /// How many letters are wrong, missing, extra or swapped between what was typed and a word, and between it and
    /// the start of the word that's closest to it; nil for more than `limit`.
    private func distance(
        _ typed: [UInt16], _ word: ArraySlice<UInt16>, within limit: Int, rows: inout Rows
    ) -> (whole: Int?, prefix: Int?) {
        let columns = typed.count
        for column in 0...columns { rows.last[column] = column }
        var prefix = columns <= limit ? columns : Int.max
        let start = word.startIndex
        // Letters past what the typed ones could reach change neither answer but the whole word's, which is then out.
        let reach = min(word.count, columns + limit)
        for row in 1...max(reach, 1) where reach > 0 {
            let letter = word[start + row - 1]
            rows.current[0] = row
            var smallest = row
            for column in 1...columns {
                let same = typed[column - 1] == letter
                var value = min(
                    rows.last[column] + 1, rows.current[column - 1] + 1, rows.last[column - 1] + (same ? 0 : 1))
                if row > 1, column > 1, typed[column - 1] == word[start + row - 2], typed[column - 2] == letter {
                    value = min(value, rows.before[column - 2] + 1)
                }
                rows.current[column] = value
                smallest = min(smallest, value)
            }
            prefix = min(prefix, rows.current[columns])
            if smallest > limit { return (nil, prefix <= limit ? prefix : nil) }
            (rows.before, rows.last, rows.current) = (rows.last, rows.current, rows.before)
        }
        let whole = word.count == reach ? rows.last[columns] : Int.max
        return (whole <= limit ? whole : nil, prefix <= limit ? prefix : nil)
    }
}
