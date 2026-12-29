import Foundation

/// What the user asked Fakeflix for in their own words, after saying "Ask Fakeflix".
///
/// Siri hands an app free wording only as the answer to a question, and understanding it is then up to the app. This
/// reads it on the device: it knows the many ways of asking for what a player does, and takes anything else after a
/// word like "play" as a name to look for in the library. The library, not this, decides what a name is.
enum SpokenCommand: Equatable {
    /// What sort of thing a name is, as far as the words say.
    enum Kind: Equatable {
        case video, book
        /// Any music, or only an artist, album, song or playlist.
        case music(MusicEntity.Kind?)
        /// Something to listen to: music or a book.
        case audio
    }

    /// Something to play by name.
    struct Title: Equatable {
        var name: String
        /// The name with the words around it, for a title that has such words of its own, as "The Book of Love" does.
        var said = ""
        var kind: Kind?
        var isShuffled = false
        var fromStart = false
    }

    case play(Title)
    case mix(MixChoice)
    case similar(String?)
    case surprise(SurpriseChoice)
    case continueWatching, continueListening
    case resume, pause, next, previous
    /// Forward, or back for a negative number.
    case skip(seconds: Int)
    case speed(Double)
    case faster, slower
    case sleep(minutes: Int)
    case sleepAtChapterEnd, sleepOff
    case whatsPlaying, timeLeft, keep
    case shuffle(Bool)
    case repeats(RepeatChoice)
    case addToPlaylist(String)
    case queue(Title, QueuePlaceChoice)
    case download(Title)
    case open(AppSection)
    case search(String)

    /// Reads what was said, or nil when there was nothing in it.
    init?(_ said: String) {
        let words = Self.tidied(said)
        guard !words.isEmpty else { return nil }
        self =
            Self.timer(words) ?? Self.control(words) ?? Self.moving(words) ?? Self.queueing(words)
            ?? Self.asking(words) ?? .search(words)
    }

    // MARK: Tidying

    /// Lowercase, without punctuation at the ends, courtesies, or the app's own name.
    static func tidied(_ said: String) -> String {
        var words = said.lowercased().replacing("’", with: "'")
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        var before = ""
        while words != before {
            before = words
            words = words.trimmingCharacters(in: CharacterSet(charactersIn: " ,.!?"))
            words = words.replacing(
                /^(hey|hi|ok|okay|um|erm|please|siri|fakeflix|can you|could you|would you|will you|can we|can i|could i|i want you to|i want to|i wanna|i'd like to|i would like to|i'd like you to|let's|let me|just|go on and|go ahead and)\b[ ,]*(?=.)/,
                with: "")
            words = words.replacing(/(.)[ ,]+(please|for me|thanks|thank you|(in|on|with|from|using) fakeflix)$/) {
                "\($0.1)"
            }
        }
        // "I want some jazz" asks for it as "play" does.
        return words.replacing(
            /^(i want|i'd like|i would like|give me|i feel like|i fancy|i'm in the mood for)\ /, with: "play ")
    }

    // MARK: Numbers

    private static let numberWords: [String: Double] = [
        "a": 1, "an": 1, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8,
        "nine": 9, "ten": 10, "eleven": 11, "twelve": 12, "fifteen": 15, "twenty": 20, "twenty-five": 25,
        "twenty five": 25, "thirty": 30, "forty": 40, "forty-five": 45, "forty five": 45, "fifty": 50, "sixty": 60,
        "ninety": 90, "half": 0.5, "half a": 0.5, "half an": 0.5, "a couple of": 2, "a few": 3,
        "one and a half": 1.5, "one and a quarter": 1.25, "one point five": 1.5, "one point two": 1.2,
        "one point two five": 1.25, "double": 2, "normal": 1,
    ]

    private static func number(_ words: some StringProtocol) -> Double? {
        let words = words.trimmingCharacters(in: .whitespaces)
        return Double(words) ?? numberWords[words]
    }

    /// The seconds in "20 minutes", "half an hour", "an hour and a half" or "90 seconds", wherever they are.
    static func seconds(in words: String) -> Int? {
        if words.contains("hour and a half") { return 90 * 60 }
        guard
            let match = words.firstMatch(
                of:
                    /\b([0-9.]+|half an?|a couple of|a few|twenty[ -]five|forty[ -]five|[a-z]+) ?(second|sec|minute|min|hour|hr)s?\b/
            ),
            let count = number(match.1)
        else { return nil }
        let unit = match.2.hasPrefix("sec") ? 1.0 : match.2.hasPrefix("min") ? 60 : 3600
        let seconds = count * unit
        return seconds > 0 && seconds <= 24 * 3600 ? Int(seconds) : nil
    }

    // MARK: Controls

    private static func timer(_ words: String) -> SpokenCommand? {
        let mentions = words.contains("sleep timer") || words.contains(/^(set |start )?(a |the )?timer\b/)
        if mentions, words.contains(/^(cancel|stop|clear|remove|delete|turn off|switch off)\b|\boff$/) {
            return .sleepOff
        }
        let stops = words.contains(
            /^(pause|stop|turn off|switch off|turn it off|stop playing|go to sleep|shut off|shut down|end)\b/)
        guard mentions || stops else { return nil }
        if words.contains(/\b(end of|after) (the |this )?chapter\b/) { return .sleepAtChapterEnd }
        if let seconds = seconds(in: words) { return .sleep(minutes: max(1, seconds / 60)) }
        return mentions ? .sleep(minutes: 30) : nil
    }

    private static func control(_ words: String) -> SpokenCommand? {
        let thing =
            /(the |this |my )?(music|song|track|tune|book|audiobook|chapter|film|movie|show|episode|video|playing|playback|it|this|that)/
        switch words {
        case let words
        where words.wholeMatch(of: /(pause|stop)( playing)?( .+)?/).map({ rest in
            rest.3.map { String($0.dropFirst()).wholeMatch(of: thing) != nil } ?? true
        }) ?? false:
            return .pause
        case "be quiet", "quiet", "shut up", "silence": return .pause
        case "play", "press play", "resume", "unpause", "carry on", "keep going", "continue", "carry on playing",
            "resume playing", "continue playing", "keep playing", "play it", "start playing", "resume the music",
            "resume the song", "play on":
            return .resume
        case "shuffle", "shuffle everything", "shuffle all": return .mix(.shuffle)
        case "faster", "speed up", "speed it up", "play faster", "go faster", "a bit faster": return .faster
        case "slower", "slow down", "slow it down", "play slower", "go slower", "a bit slower": return .slower
        case "surprise me": return .surprise(.anything)
        default: break
        }
        if words.wholeMatch(
            of:
                /(play |go to |skip to )?(the )?next( (song|track|one|chapter|episode|tune))?|skip( (this|it|the))?( (song|track|chapter|one|tune))?/
        )
            != nil
        {
            return .next
        }
        if words.wholeMatch(
            of:
                /(play |go to )?(the )?(previous|last)( (song|track|one|chapter|tune))|previous|go back|back|go back (a|one) (song|track|chapter)|(start|play) (this|it|the song|the chapter)( song| chapter)? (again|over)|restart( .*)?/
        )
            != nil
        {
            return .previous
        }
        if words.contains(
            /\b(what's|what is|whats|what was) (this|that|playing|on)\b|\bwhat am i (listening to|watching|hearing)\b|\bwho (is|sings|sang|wrote|made) this\b|\bwhat (song|track|book|film|movie|album|episode|chapter) (is|am)\b|\bname (of )?this\b/
        ) {
            return .whatsPlaying
        }
        if words.contains(/\bhow (long|much|far)\b.*\b(left|remaining|to go|until the end)\b|\btime left\b/) {
            return .timeLeft
        }
        if words.contains(
            /^i (really )?(like|love) (this|it)\b|^(like|love|favou?rite|heart|save) (this|it|that)( (song|track|one|tune))?$|^add (this|it)( song)? to (my )?(favou?rites|liked songs)$|\bbookmark\b|^(save|remember|mark) (my|this) (place|spot|page)$/
        ) {
            return .keep
        }
        if words.contains("shuffl") {
            if words.contains(/\boff\b|^(stop|don't|no)\b/) { return .shuffle(false) }
            if words.contains(/^(turn|switch|put) .*on\b|^shuffle on$|^shuffle (this|these|the queue|it)$/) {
                return .shuffle(true)
            }
        }
        if words.contains(/^(stop repeating|don't repeat)|\brepeat off$|^(turn|switch) off (the )?repeat/) {
            return .repeats(.off)
        }
        if words.contains(/^(repeat|loop) (this|the song|it)\b|^play (this|it)( song)? on repeat$|^keep repeating this/)
        {
            return .repeats(.one)
        }
        if words.contains(
            /^(repeat|loop)( (all|everything|on|the queue|the album|the playlist|them all))?$|^(turn|switch) (on )?(the )?repeat( on)?$/
        ) {
            return .repeats(.all)
        }
        return nil
    }

    /// Skipping some time, and speeds.
    private static func moving(_ words: String) -> SpokenCommand? {
        if words.contains(/^(skip|jump|go|fast[ -]?forward|rewind|wind|move|back)\b/), let seconds = seconds(in: words)
        {
            return .skip(seconds: words.contains(/\b(back|backwards?|rewind)\b/) ? -seconds : seconds)
        }
        if words == "rewind" || words == "rewind a bit" || words == "go back a bit" { return .skip(seconds: -30) }
        if words == "fast forward" || words == "skip ahead" || words == "skip forward" || words == "skip a bit" {
            return .skip(seconds: 30)
        }
        if let match = words.firstMatch(
            of:
                /\b(?:at|to|speed) ?((?:one and a (?:half|quarter)|one point (?:two five|two|five)|double|normal|half|two|three|[0-9.]+)) ?(?:x|×|times)?(?: (?:normal )?speed)?$/
        ),
            words.contains(/\bspeed\b|\btimes\b|[0-9]x\b|×/), let rate = number(match.1), (0.25...4).contains(rate)
        {
            return .speed(rate)
        }
        return nil
    }

    // MARK: Names

    private static func queueing(_ words: String) -> SpokenCommand? {
        if let match = words.wholeMatch(of: /(?:queue(?: up)?|add) (.+?)(?: to (?:the |my )?queue)?/),
            words.hasPrefix("queue") || words.hasSuffix("queue")
        {
            return .queue(title(String(match.1), kind: .music(nil)), .last)
        }
        if let match = words.wholeMatch(of: /play (.+) next/) {
            return .queue(title(String(match.1), kind: .music(nil)), .next)
        }
        if let match = words.wholeMatch(
            of:
                /(?:add|put|save) (?:this|it|that)(?: song| track| one)? (?:to|on|in|into|onto) (?:my |the )?(.+?)(?: playlist)?/
        ) {
            return .addToPlaylist(String(match.1))
        }
        return nil
    }

    private static func asking(_ words: String) -> SpokenCommand? {
        if words.contains(
            /^(continue|carry on|keep|resume|go back to)( with)? (watching|(my |the )(show|series|film|movie|episode))|^(play )?what i was watching/
        ) {
            return .continueWatching
        }
        if words.contains(
            /^(continue|carry on|keep|resume|go back to|play|start|read)( me)?( with)?( reading| listening)?( to)?( with)? ?(my |the )(audio ?)?book$|^(continue|carry on|keep|resume) (reading|listening)( to)?$|^read to me$|^(play )?what i was (listening to|reading)/
        ) {
            return .continueListening
        }
        if let match = words.wholeMatch(of: /find (?:me )?((?:something|anything|some|more)\b.*)/) {
            return playing(String(match.1), verb: "play")
        }
        if let match = words.wholeMatch(of: /(?:search|look|find|show me)(?: (?:for|up))? (.+)/) {
            if words.hasPrefix("show me"), let section = section(String(match.1)) { return .open(section) }
            return .search(String(match.1))
        }
        if let match = words.wholeMatch(of: /(?:download|save) (.+)/) {
            return .download(title(String(match.1), kind: nil))
        }
        if let match = words.wholeMatch(of: /(?:request|ask for|order) (.+)/) { return .search(String(match.1)) }
        if let match = words.wholeMatch(of: /(?:open|show|go to|take me to|bring up)(?: me)? (.+)/) {
            return section(String(match.1)).map { .open($0) } ?? .search(String(match.1))
        }
        guard
            let match = words.wholeMatch(
                of:
                    /(play|watch|listen to|hear|read|put on|stick on|throw on|start|start playing|shuffle|put|stick|get)(?: me)? (.+)/
            )
        else { return mix(words).map { .mix($0) } }
        let verb = String(match.1)
        var object = String(match.2)
        if ["put", "stick", "get"].contains(verb) {
            // "Put some music on". Without the "on" it isn't asking to play.
            guard object.hasSuffix(" on") else { return nil }
            object.removeLast(3)
        }
        return playing(object, verb: verb)
    }

    /// What "play", "watch", "read" and the like ask for, from the words after them.
    private static func playing(_ object: String, verb: String) -> SpokenCommand {
        if verb != "watch", verb != "read", let mix = mix(object) { return .mix(mix) }
        if let match = object.wholeMatch(
            of: /(?:(?:some |any |more )?(?:something|anything|songs|music|stuff|more) )?(?:like|similar to) (.+)/),
            verb != "watch", verb != "read"
        {
            let seed = String(match.1)
            return .similar(["this", "it", "that", "this song", "this one"].contains(seed) ? nil : seed)
        }
        if object.wholeMatch(
            of: /(something|anything)( good| new| random| else| fun)*( to watch)?|(a|any|some) ?(random )?(tv|telly)/)
            != nil
        {
            return verb == "listen to" || verb == "hear" ? .mix(.shuffle) : .surprise(.anything)
        }
        if object.wholeMatch(of: /something( good| new)? to listen to/) != nil { return .mix(.shuffle) }
        if object.wholeMatch(of: /(something( good)? to read|a book|an audiobook)/) != nil { return .continueListening }
        if object.wholeMatch(of: /(a|any|some)( random| good| new)? ?(film|movie)s?/) != nil {
            return .surprise(.movie)
        }
        if object.wholeMatch(of: /(a|any|some)( random| good| new)? ?(tv )?(show|series)/) != nil {
            return .surprise(.show)
        }
        let kind: Kind? =
            switch verb {
            case "watch": .video
            case "read": .book
            case "listen to", "hear": .audio
            case "shuffle": .music(nil)
            default: nil
            }
        var title = title(object, kind: kind)
        if verb == "shuffle" { title.isShuffled = true }
        return .play(title)
    }

    /// One of Fakeflix's own mixes, by any of its names, or nil.
    static func mix(_ words: String) -> MixChoice? {
        switch words {
        case let words
        where words.wholeMatch(
            of:
                /(?:(?:some|any|all|all of|my|the|all my|all of my|some of my|a bit of|random) )*(?:music|songs|tunes|tracks|music library)(?: on shuffle)?/
        )
            != nil:
            .shuffle
        case let words where words.wholeMatch(of: /(?:(?:start|turn on|the|my|a) )*d\.?j\.?/) != nil: .dj
        case let words
        where words.wholeMatch(
            of:
                /(?:my )?on repeat(?: playlist| mix)?|(?:my )?(?:most played|top)(?: songs| music| tracks)?|what i(?:'ve been| have been)? (?:play|playing|listen to|listening to)(?: the)?(?: most| a lot)?/
        )
            != nil:
            .onRepeat
        case let words
        where words.wholeMatch(
            of:
                /(?:(?:some of|all|the|my) )*(?:favou?rites|(?:favou?rite|liked|loved)(?: songs| music| tracks| tunes)|songs i (?:like|love))/
        )
            != nil:
            .favourites
        case let words
        where words.wholeMatch(
            of: /(?:(?:some|something|the|my) )*(?:new|newest|latest|recently added)(?: music| songs| albums| tracks)/)
            != nil:
            .recentlyAdded
        case let words
        where words.wholeMatch(
            of:
                /(?:(?:some|the|my) )*(?:recently played|recent)(?: music| songs| tracks)?|what i (?:was playing|played)(?: last| earlier| before)?/
        )
            != nil:
            .recentlyPlayed
        case let words
        where words.wholeMatch(
            of: /(?:(?:some|the|my) )*(?:downloads|(?:downloaded|offline)(?: music| songs| tracks))/) != nil:
            .downloaded
        default: nil
        }
    }

    /// A part of the app by any of its names, or nil.
    static func section(_ words: String) -> AppSection? {
        let name = words.replacing(/^(my|the|all my|all the)\ /, with: "")
            .replacing(/\ (tab|page|screen|section|list)$/, with: "")
        return switch name {
        case "home", "home screen", "start": .home
        case "library", "films", "movies", "shows", "tv shows", "series": .library
        case "music", "tunes": .music
        case "books", "audiobooks", "audio books": .books
        case "search": .search
        case "downloads", "downloaded", "offline": .downloads
        case "settings", "options", "preferences": .settings
        case "favourites", "favorites", "favourite films", "favorite movies", "favourite movies", "favourite shows",
            "favorite shows":
            .favourites
        case "unwatched", "unwatched films", "unwatched movies", "unwatched shows": .unwatched
        case "playlists": .playlists
        case "albums": .albums
        case "artists", "bands": .artists
        case "songs", "tracks": .songs
        case "genres", "music genres": .genres
        case "favourite songs", "favorite songs", "favourite music", "favorite music", "liked songs": .favouriteSongs
        default: nil
        }
    }

    /// A name, with what the words around it say about it: "the film", "by", "from the start", "on shuffle".
    static func title(_ words: String, kind: Kind?) -> Title {
        var name = words
        var title = Title(name: words, said: words, kind: kind)
        if let match = name.wholeMatch(of: /(.+) from the (?:start|beginning)/) {
            name = String(match.1)
            title.fromStart = true
        }
        if let match = name.wholeMatch(of: /(.+?)(?: on shuffle| shuffled)/) {
            name = String(match.1)
            title.isShuffled = true
        }
        let before: [(Regex<(Substring, Substring)>, Kind)] = [
            (/(?:(?:the|an|my|some) )?(?:next |latest |new )?episodes? of (.+)/, .video),
            (/(?:the |my )?(?:film|movie|show|tv show|series|tv series|episode|video) (.+)/, .video),
            (/(?:the |my )?(?:audio ?book|book)(?: called)? (.+)/, .book),
            (/(?:the |my )?playlist(?: called)? (.+)/, .music(.playlist)),
            (/(?:the |an )?album(?: called)? (.+)/, .music(.album)),
            (/(?:the |a )?(?:song|track|tune)(?: called)? (.+)/, .music(.song)),
            (/(?:the )?(?:artist|band|singer) (.+)/, .music(.artist)),
            (
                /(?:(?:some|a bit of|more|the|all) )*(?:music|songs|tracks|tunes|something|anything|stuff) (?:by|from) (.+)/,
                .music(.artist)
            ),
        ]
        let after: [(Regex<(Substring, Substring)>, Kind)] = [
            (/(?:the |my )?(.+) playlist/, .music(.playlist)),
            (/(?:the )?(.+) album/, .music(.album)),
            (/(?:the )?(.+) (?:audio ?book)/, .book),
            (/(?:some )?(.+) (?:music|songs)/, .music(nil)),
        ]
        for (pattern, kind) in before + after {
            guard let match = name.wholeMatch(of: pattern) else { continue }
            name = String(match.1)
            // "Read something by H. G. Wells" is still about a book.
            if title.kind != .video, title.kind != .book { title.kind = kind }
            break
        }
        // "Some Scott Joplin", "a bit of ragtime".
        if let match = name.wholeMatch(of: /(?:some|a bit of|a little|more) (.+)/) {
            name = String(match.1)
            title.kind = title.kind ?? .music(nil)
        }
        title.name = name
        return title
    }
}
