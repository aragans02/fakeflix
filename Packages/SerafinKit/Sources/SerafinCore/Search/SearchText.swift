import Foundation

/// Turns names and what the user types into words that can be compared: whatever the case, accents, punctuation or
/// script, and by how they sound.
///
/// Names in any script keep words in that script and gain a spelling in Latin letters, so "kadhal" finds "காதல்" and
/// "zhou jielun" finds "周杰伦".
enum SearchText {
    /// One word of a name.
    struct Word: Hashable, Sendable {
        let text: String
        /// Whether it's another way to write the name's own words, such as a spelling in Latin letters or two words
        /// run together, which counts a little less than the word itself.
        let isAlternate: Bool
    }

    // MARK: - Folding

    /// `text` in lower case, without accents or punctuation, with one space between words. Scripts written without
    /// spaces, such as Chinese and Japanese, get one between characters.
    static func folded(_ text: String) -> String {
        if let ascii = foldedASCII(text) { return ascii }
        var result = String.UnicodeScalarView()
        var pendingSpace = false
        func append(_ scalars: some Sequence<Unicode.Scalar>, alone: Bool = false) {
            if pendingSpace || alone, !result.isEmpty { result.append(" ") }
            pendingSpace = alone
            result.append(contentsOf: scalars)
        }
        let decomposed = text.decomposedStringWithCompatibilityMapping.lowercased()
        let scalars = Array(decomposed.unicodeScalars)
        for (index, scalar) in scalars.enumerated() {
            if let letters = letterVariants[scalar] {
                append(letters.unicodeScalars)
                continue
            }
            if isDropped(scalar) { continue }
            if scalar == "&" {
                pendingSpace = true
                append("and".unicodeScalars)
                pendingSpace = true
            } else if let letter = stylised(
                scalar, before: index > 0 ? scalars[index - 1] : nil,
                after: index + 1 < scalars.count ? scalars[index + 1] : nil)
            {
                append([letter])
            } else {
                switch scalar.properties.generalCategory {
                case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
                    .decimalNumber,
                    .letterNumber, .otherNumber:
                    append([scalar], alone: standsAlone(scalar))
                case .nonspacingMark, .spacingMark, .enclosingMark:
                    // A vowel sign or tone belongs to the letter before it, even one that stands alone.
                    if !result.isEmpty { result.append(scalar) }
                default:
                    pendingSpace = true
                }
            }
        }
        return String(result).precomposedStringWithCanonicalMapping
    }

    /// ``folded(_:)`` for plain ASCII, which most names are, or nil when `text` isn't.
    private static func foldedASCII(_ text: String) -> String? {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(text.utf8.count)
        var pendingSpace = false
        let source = Array(text.utf8)
        func append(_ byte: UInt8) {
            if pendingSpace, !bytes.isEmpty { bytes.append(32) }
            pendingSpace = false
            bytes.append(byte)
        }
        func scalar(_ index: Int) -> Unicode.Scalar? {
            source.indices.contains(index) ? Unicode.Scalar(source[index]) : nil
        }
        for (index, byte) in source.enumerated() {
            switch byte {
            case 128...: return nil
            case 97...122, 48...57: append(byte)
            case 65...90: append(byte + 32)
            case 39, 96: continue
            case 38:
                pendingSpace = true
                for letter in "and".utf8 { append(letter) }
                pendingSpace = true
            default:
                if let letter = stylised(Unicode.Scalar(byte), before: scalar(index - 1), after: scalar(index + 1)) {
                    append(UInt8(letter.value))
                } else {
                    pendingSpace = true
                }
            }
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    /// The letter a symbol stands for inside a stylised name, as in "Ke$ha" and "P!nk".
    private static func stylised(
        _ scalar: Unicode.Scalar, before: Unicode.Scalar?, after: Unicode.Scalar?
    ) -> Unicode.Scalar? {
        guard scalar == "$" || scalar == "!", let after, after.properties.isAlphabetic else { return nil }
        if scalar == "$" { return "s" }
        return before?.properties.isAlphabetic == true ? "i" : nil
    }

    /// Letters that accents alone don't explain, written the way most people type them.
    private static let letterVariants: [Unicode.Scalar: String] = [
        "ß": "ss", "ø": "o", "æ": "ae", "œ": "oe", "ł": "l", "đ": "d", "ð": "d", "þ": "th", "ı": "i", "ħ": "h",
        "ŋ": "ng", "ə": "e", "ς": "σ", "ى": "ي", "ة": "ه", "ک": "ك", "ی": "ي", "ٱ": "ا",
    ]

    /// Marks and signs that change nothing: accents, apostrophes, and the vowel points of Hebrew and Arabic.
    private static func isDropped(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x27, 0x60, 0xB4, 0x2018, 0x2019, 0x02BC, 0x02BB, 0x02B9, 0x02BE, 0x02BF, 0xFF07: true
        case 0x0300...0x036F, 0x0591...0x05C7, 0x0610...0x061A, 0x0640, 0x064B...0x065F, 0x0670, 0x06D6...0x06ED: true
        case 0x200B...0x200F, 0xFE00...0xFE0F, 0xFEFF, 0xAD: true
        default: false
        }
    }

    /// Whether a letter is a word of its own, as in scripts written without spaces.
    private static func standsAlone(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x3040...0x30FF, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0x20000...0x3FFFF: true
        default: false
        }
    }

    // MARK: - Latin letters

    /// How `text` is written in Latin letters, folded: none for text already in them, and more than one where a
    /// script is read in several ways, as Chinese characters are in Japanese.
    static func latinSpellings(of text: String) -> [String] {
        guard text.unicodeScalars.contains(where: { $0.value >= 0x370 && $0.properties.isAlphabetic }) else {
            return []
        }
        var spellings: [String] = []
        #if canImport(Darwin)
            if text.unicodeScalars.contains(where: { (0x3040...0x30FF).contains($0.value) || standsAlone($0) }),
                let reading = japaneseReading(of: text)
            {
                spellings.append(folded(reading))
            }
        #endif
        if var latin = text.applyingTransform(.toLatin, reverse: false) {
            // India's scripts are transcribed with c for the sound that's typed ch or s.
            if text.unicodeScalars.contains(where: { (0x0900...0x0DFF).contains($0.value) }) {
                latin = latin.replacingOccurrences(of: "c", with: "ch").replacingOccurrences(of: "chh", with: "ch")
            }
            spellings.append(folded(latin))
        }
        let own = folded(text)
        return spellings.reduce(into: []) { found, spelling in
            if !spelling.isEmpty, spelling != own, !found.contains(spelling) { found.append(spelling) }
        }
    }

    #if canImport(Darwin)
        /// `text` as Japanese reads it, in Latin letters, from the system's own dictionary.
        private static func japaneseReading(of text: String) -> String? {
            let string = text as CFString
            let range = CFRange(location: 0, length: CFStringGetLength(string))
            guard
                let tokenizer = CFStringTokenizerCreate(
                    nil, string, range, kCFStringTokenizerUnitWord, Locale(identifier: "ja") as CFLocale)
            else { return nil }
            var words: [String] = []
            while !CFStringTokenizerAdvanceToNextToken(tokenizer).isEmpty {
                if let reading = CFStringTokenizerCopyCurrentTokenAttribute(
                    tokenizer, kCFStringTokenizerAttributeLatinTranscription) as? String
                {
                    words.append(reading)
                }
            }
            return words.isEmpty ? nil : words.joined(separator: " ")
        }
    #endif

    // MARK: - Words

    /// The words of a name, with the other ways each is written: in Latin letters, run together where punctuation
    /// joins them ("Spider-Man" and "spiderman"), run together as a whole, and numbers as digits.
    static func words(of text: String) -> [Word] {
        var words: [Word] = []
        var seen: Set<String> = []
        func add(_ word: String, alternate: Bool) {
            if !word.isEmpty, seen.insert(word).inserted { words.append(Word(text: word, isAlternate: alternate)) }
        }
        let own = folded(text).split(separator: " ").map(String.init)
        for word in own { add(word, alternate: false) }
        for word in own { if let digits = number(word) { add(digits, alternate: true) } }
        if own.count > 1 {
            // Words that punctuation alone keeps apart.
            for chunk in text.split(whereSeparator: \.isWhitespace) where !chunk.allSatisfy(\.isLetter) {
                let parts = folded(String(chunk)).split(separator: " ")
                if parts.count > 1 { add(parts.joined(), alternate: true) }
            }
            if own.count <= 8 { add(own.joined(), alternate: true) }
        }
        for spelling in latinSpellings(of: text) {
            let latin = spelling.split(separator: " ").map(String.init)
            for word in latin { add(word, alternate: true) }
            if latin.count > 1, latin.count <= 8 { add(latin.joined(), alternate: true) }
        }
        return words
    }

    /// The first letters of a long title's words, as in "lotr", without its leading article, or nil for a short one.
    static func initials(of text: String) -> String? {
        var words = folded(text).split(separator: " ")
        if let first = words.first, ["the", "a", "an"].contains(first) { words.removeFirst() }
        guard (3...8).contains(words.count) else { return nil }
        let initials = String(words.compactMap(\.first))
        return initials.utf8.count == words.count ? initials : nil
    }

    /// Words too common to say much, whose absence from a name doesn't rule it out.
    static let commonWords: Set<String> = [
        "the", "a", "an", "of", "and", "by", "in", "on", "to", "for", "from", "with", "le", "la", "les", "el", "los",
        "de", "der", "die", "das", "il", "ft", "feat",
    ]

    /// A number word or Roman numeral as digits.
    static func number(_ word: String) -> String? { numbers[word] }

    private static let numbers: [String: String] = [
        "one": "1", "two": "2", "three": "3", "four": "4", "five": "5", "six": "6", "seven": "7", "eight": "8",
        "nine": "9", "ten": "10", "eleven": "11", "twelve": "12", "thirteen": "13", "twenty": "20", "hundred": "100",
        "ii": "2", "iii": "3", "iv": "4", "v": "5", "vi": "6", "vii": "7", "viii": "8", "ix": "9", "xi": "11",
        "xii": "12",
    ]

    // MARK: - Sound

    /// A rough spelling of how a word in Latin letters sounds, the same for spellings people mix up: "kadhal" and
    /// "katal", "Beyonse" and "Beyoncé", "filip" and "Phillip". Empty for a word in another script or with digits.
    static func sound(of word: String) -> String {
        let letters = Array(word.utf8)
        guard letters.count >= 3, letters.allSatisfy({ (97...122).contains($0) }) else { return "" }
        var sound: [UInt8] = []
        func add(_ letter: Character) {
            guard let byte = letter.asciiValue, sound.last != byte else { return }
            sound.append(byte)
        }
        var index = 0
        while index < letters.count {
            let letter = Character(Unicode.Scalar(letters[index]))
            let next: Character? = index + 1 < letters.count ? Character(Unicode.Scalar(letters[index + 1])) : nil
            var length = 1
            switch (letter, next) {
            case ("p", "h"): add("f"); length = 2
            case ("c", "h"), ("s", "h"): add("s"); length = 2
            case ("z", "h"): add("l"); length = 2
            case ("t", "h"), ("d", "h"): add("t"); length = 2
            // As in "night" and "though".
            case ("g", "h") where index > 0 && (index + 2 == letters.count || letters[index + 2] == 116): length = 2
            case ("k", "h"), ("g", "h"), ("c", "k"): add("k"); length = 2
            case ("b", "h"): add("b"); length = 2
            case ("k", "n") where index == 0, ("w", "r") where index == 0: break
            case ("c", "e"), ("c", "i"), ("c", "y"): add("s")
            case ("e", "e"), ("e", "a"), ("i", "e"), ("e", "i"): add("i"); length = 2
            case ("o", "o"), ("o", "u"): add("u"); length = 2
            case ("c", _), ("q", _), ("g", _), ("k", _): add("k")
            case ("x", _): add("k"); add("s")
            case ("d", _), ("t", _): add("t")
            case ("z", _), ("s", _): add("s")
            case ("w", _), ("v", _): add("v")
            case ("y", _), ("i", _): add("i")
            case ("h", _) where index > 0: break
            // A silent e at the end.
            case ("e", nil) where letters.count > 3: break
            default: add(letter)
            }
            index += length
        }
        return sound.count >= 3 ? String(decoding: sound, as: UTF8.self) : ""
    }
}
