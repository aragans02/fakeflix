import Foundation
import Testing

@testable import SerafinCore

@Suite struct SearchTextTests {
    @Test func caseAccentsAndPunctuationGo() {
        #expect(SearchText.folded("  The Général's  Häxan! ") == "the generals haxan")
        #expect(SearchText.folded("Simon & Schuster") == "simon and schuster")
        #expect(SearchText.folded("STRAßE Ærø") == "strasse aero")
        #expect(SearchText.folded("Ke$ha P!nk") == "kesha pink")
        #expect(SearchText.folded("...") == "")
    }

    @Test func otherScriptsKeepTheirVowelSigns() {
        #expect(SearchText.folded("காதல்") == "காதல்")
        #expect(SearchText.folded("हिन्दी") == "हिन्दी")
        #expect(SearchText.folded("周杰伦") == "周 杰 伦")
        #expect(SearchText.folded("مُحَمَّد") == "محمد")
        #expect(SearchText.folded("방탄소년단") == "방탄소년단")
    }

    @Test func otherScriptsAreSpeltInLatinLetters() {
        #expect(SearchText.latinSpellings(of: "Metropolis").isEmpty)
        #expect(SearchText.latinSpellings(of: "Häxan").isEmpty)
        #expect(SearchText.latinSpellings(of: "Метрополис") == ["metropolis"])
        #expect(SearchText.latinSpellings(of: "காதல்") == ["katal"])
        #expect(SearchText.latinSpellings(of: "周杰伦").contains("zhou jie lun"))
    }

    @Test func spellingsPeopleMixUpSoundTheSame() {
        for (a, b) in [
            ("kadhal", "katal"), ("beyonse", "beyonce"), ("filip", "phillip"),
            ("sandhosham", "chantosham"), ("vazhkai", "valkai"),
        ] {
            #expect(SearchText.sound(of: a) == SearchText.sound(of: b), "\(a) and \(b)")
        }
        #expect(SearchText.sound(of: "metropolis") != SearchText.sound(of: "nosferatu"))
        #expect(SearchText.sound(of: "காதல்").isEmpty)
    }

    @Test func initialsLeaveOutALeadingArticle() {
        #expect(SearchText.initials(of: "The Cabinet of Dr. Caligari") == "codc")
        #expect(SearchText.initials(of: "Metropolis") == nil)
    }
}

@Suite struct SearchIndexTests {
    /// Public-domain films, music and books.
    private static let entries: [SearchIndex.Entry] = [
        .init(
            title: "Nosferatu", otherTitles: ["Nosferatu, eine Symphonie des Grauens"], genres: ["Horror"],
            details: ["1922", "film", "movie"], boost: 0.1),
        .init(title: "Metropolis", genres: ["Science Fiction"], details: ["1927", "film", "movie"], boost: 0.1),
        .init(
            title: "The Cabinet of Dr. Caligari", otherTitles: ["Das Cabinet des Dr. Caligari"],
            details: ["1920", "film"], hasInitials: true, boost: 0.1),
        .init(title: "The Kid", details: ["1921", "film"], boost: 0.1),
        .init(title: "The Kid Brother", details: ["1927", "film"], boost: 0.1),
        .init(title: "Sherlock Holmes", details: ["1916", "film"], boost: 0.1),
        .init(title: "Sherlock Holmes", details: ["1922", "film"], boost: 0.1),
        .init(
            title: "The Adventures of Sherlock Holmes", makers: ["Arthur Conan Doyle"], details: ["book", "audiobook"]),
        .init(title: "Ludwig van Beethoven", details: ["artist"], boost: 0.15),
        .init(title: "Symphony No. 5", makers: ["Ludwig van Beethoven"], album: "Symphonies", details: ["song"]),
        .init(title: "Moonlight Sonata", makers: ["Ludwig van Beethoven"], album: "Piano Sonatas", details: ["song"]),
        .init(title: "Clair de Lune", makers: ["Claude Debussy"], album: "Suite Bergamasque", details: ["song"]),
        .init(title: "Rock-a-bye Baby", details: ["song"]),
        .init(title: "Броненосец Потёмкин", details: ["1925", "film"], boost: 0.1),
        .init(title: "திருக்குறள்", makers: ["Thiruvalluvar"], details: ["book"]),
        .init(title: "紅楼夢", details: ["book"]),
        .init(title: "Henry V", details: ["book"]),
        .init(title: "Greensleeves", details: ["song"]),
    ]
    private let index = SearchIndex(entries)

    private func titles(_ query: String) -> [String] {
        index.search(query).hits.map { Self.entries[$0.entry].title }
    }

    @Test(arguments: [
        ("metropolis", "Metropolis"), ("METRO", "Metropolis"), ("m", "Metropolis"),
        // Typos: wrong, missing, extra and swapped letters, and a wrong start.
        ("metropilis", "Metropolis"), ("metroplis", "Metropolis"), ("metroppolis", "Metropolis"),
        ("metorpolis", "Metropolis"), ("netropolis", "Metropolis"), ("nosfaratoo", "Nosferatu"),
        ("nosfer", "Nosferatu"), ("nosfre", "Nosferatu"), ("bethoven", "Ludwig van Beethoven"),
        ("beetoven", "Ludwig van Beethoven"), ("greensleves", "Greensleeves"),
        // Words together and apart.
        ("greensleeves", "Greensleeves"), ("green sleeves", "Greensleeves"), ("moonlightsonata", "Moonlight Sonata"),
        ("rockabye baby", "Rock-a-bye Baby"),
        // Words from different places, in any order.
        ("moonlight beethoven", "Moonlight Sonata"), ("beethoven moonlite", "Moonlight Sonata"),
        ("debussy lune", "Clair de Lune"), ("caligari cabinet", "The Cabinet of Dr. Caligari"),
        // Other names, initials, numbers.
        ("symphonie des grauens", "Nosferatu"), ("codc", "The Cabinet of Dr. Caligari"), ("henry 5", "Henry V"),
        ("henry five", "Henry V"), ("symphony five", "Symphony No. 5"),
        // Other scripts, both ways.
        ("Потемкин", "Броненосец Потёмкин"), ("bronenosets", "Броненосец Потёмкин"),
        ("potemkin", "Броненосец Потёмкин"), ("திருக்குறள்", "திருக்குறள்"), ("thirukkural", "திருக்குறள்"),
        ("tirukural", "திருக்குறள்"), ("楼夢", "紅楼夢"), ("метрополис", "Metropolis"),
    ])
    func theBestMatchComesFirst(query: String, expected: String) {
        #expect(titles(query).first == expected, "\(query): \(titles(query).prefix(4))")
    }

    @Test func anExactTitleBeatsALongerOne() {
        #expect(titles("the kid").prefix(2) == ["The Kid", "The Kid Brother"])
        #expect(titles("kid").prefix(2) == ["The Kid", "The Kid Brother"])
    }

    @Test func aYearPicksBetweenTheSameTitles() {
        let first = index.search("sherlock holmes 1922").hits.first.map { Self.entries[$0.entry].details[0] }
        #expect(first == "1922")
        #expect(titles("1922").isEmpty)
        #expect(titles("sherlock holmes book").first == "The Adventures of Sherlock Holmes")
    }

    @Test func aCorrectionIsOfferedOnlyWhenWordsAreWrong() {
        #expect(index.search("metropilis").correction == "metropolis")
        #expect(index.search("bethoven moonlight").correction == "beethoven moonlight")
        #expect(index.search("metropolis").correction == nil)
        #expect(index.search("metrop").correction == nil)
        #expect(index.search("greensleeves").correction == nil)
    }

    @Test func wordsThatFindSomethingAnotherWayAreNotCorrected() {
        let index = SearchIndex([
            .init(title: "Dark Knight"), .init(title: "Se7en"),
            .init(title: "A Trip to the Moon: Restored", hasInitials: true),
            .init(title: "Trip"), .init(title: "A. Beethoven", details: ["artist"]), .init(title: "Abelard"),
        ])
        #expect(index.search("darknight").hits.first?.entry == 0)
        #expect(index.search("darknight").correction == nil)
        #expect(index.search("seven").hits.first?.entry == 1)
        #expect(index.search("seven").correction == nil)
        #expect(index.search("tttm").hits.first?.entry == 2)
        #expect(index.search("ab beethoven").correction == nil)
    }

    @Test func nonsenseFindsNothing() {
        #expect(titles("qwxzvv").isEmpty)
        #expect(titles("").isEmpty)
        #expect(titles("!!").isEmpty)
        #expect(SearchIndex([]).search("kid").hits.isEmpty)
    }

    @Test func aWordTheLibraryKnowsLeavesOutWhatIsOnlyClose() {
        let index = SearchIndex([.init(title: "Heat"), .init(title: "Heart"), .init(title: "Head On")])
        #expect(index.search("heat").hits.map(\.entry) == [0])
    }

    /// Fast enough to run on every letter typed, in a library of forty thousand songs.
    @Test func aLargeLibraryIsQuick() {
        let syllables = ["ka", "lo", "mi", "ren", "tas", "vu", "shi", "por", "del", "ga", "nu", "wex", "bri", "om"]
        var seed: UInt64 = 7
        func word() -> String {
            (0..<3).map { _ in
                seed = seed &* 6_364_136_223_846_793_005 &+ 1
                return syllables[Int(seed >> 33) % syllables.count]
            }.joined()
        }
        let index = SearchIndex(
            (0..<40_000).map { _ in .init(title: "\(word()) \(word())", makers: [word()], album: word()) }
                + [.init(title: "Metropolis")])
        let took = ContinuousClock().measure {
            for query in ["m", "me", "met", "metr", "metropilis", "kalomi rentas"] { _ = index.search(query) }
        }
        #expect(index.search("metropilis").hits.first?.entry == 40_000)
        #expect(took < .seconds(6), "\(took)")
    }
}

@Suite struct SearchSuggestionsTests {
    private let names = ["Metropolis", "The Metropolitan Opera", "Nosferatu", "METROPOLIS", "Faust"]

    @Test func whatsTypedIsFinishedOnce() {
        #expect(SearchSuggestions.completions(of: "metrop", from: names) == ["Metropolis", "The Metropolitan Opera"])
        #expect(SearchSuggestions.completions(of: "metropolis", from: names).contains("Metropolis") == false)
        #expect(SearchSuggestions.completions(of: "nosfer", from: names) == ["Nosferatu"])
        #expect(SearchSuggestions.completions(of: "nosfartu", from: names) == ["Nosferatu"])
        #expect(SearchSuggestions.completions(of: " ", from: names).isEmpty)
    }

    @Test func onlyAMisspellingIsCorrected() {
        #expect(SearchSuggestions.correction(of: "nosfartu", from: names) == "Nosferatu")
        #expect(SearchSuggestions.correction(of: "nosfer", from: names) == nil)
        #expect(SearchSuggestions.correction(of: "Nosferatu", from: names) == nil)
        #expect(SearchSuggestions.correction(of: "potemkin", from: names) == nil)
        #expect(SearchSuggestions.correction(of: "nosfartu", from: []) == nil)
    }

    @Test func candidatesThatMatchComeFirstAndTheRestStay() {
        let candidates: [SearchSuggestions.Candidate] = [
            .init(title: "Something Else"), .init(title: "Moonlight Serenade"),
            .init(title: "Moonlight Sonata", maker: "Beethoven"),
        ]
        #expect(SearchSuggestions.ranked(candidates, for: "moonlight beethoven") == [2, 0, 1])
        #expect(SearchSuggestions.ranked(candidates, for: "moonlight") == [2, 1, 0])
        #expect(SearchSuggestions.ranked(candidates, for: "xx", correction: "serenade").first == 1)
    }

    @Test func wordsAreCorrectedFromTitlesAndMakersTogether() {
        let candidates: [SearchSuggestions.Candidate] = [
            .init(title: "Moonlight Sonata", maker: "Beethoven"), .init(title: "Clair de Lune", maker: "Debussy"),
        ]
        #expect(SearchSuggestions.correction(of: "bethoven moonlight", among: candidates) == "beethoven moonlight")
        #expect(SearchSuggestions.correction(of: "beethoven", among: candidates) == nil)
        #expect(SearchSuggestions.matching(candidates, for: "debusy") == [1])
        #expect(SearchSuggestions.matching(candidates, for: "wagner").isEmpty)
    }
}
