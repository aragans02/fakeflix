import AVFoundation
import JellyfinAPI
import SerafinCore
import SerafinPlayback
import SwiftUI

#if os(iOS)

    /// A DJ made on the device, in the spirit of Spotify's: it picks songs in short sets from what the listener plays
    /// and what's in the library, and between sets a voice says what's coming, the music dipping under it.
    ///
    /// It learns as it goes: each round is chosen afresh from what's been played and skipped, so what goes down well at
    /// this time of day comes up more, and what gets skipped stops coming.
    ///
    /// The sets come from the listen log (the songs and artists played most lately), songs not played in a while,
    /// songs new to the library, and the listener's leading genres. When the queue nears its end, another round is
    /// added. Shuffling or moving songs around keeps working: an introduction belongs to the song that starts its set,
    /// wherever that song ends up. Playing anything else ends the DJ.
    @Observable @MainActor final class MusicDJ {
        /// The key in `UserDefaults` for whether the DJ speaks.
        static let voiceKey = "uk.aragan.fakeflix.dj.voice"

        private(set) var isOn = false
        private(set) var isPreparing = false
        /// What the DJ said last, shown on its card while it plays.
        private(set) var lastLine: String?

        /// The introduction to say when each set's first song starts, by song ID.
        @ObservationIgnored private var intros: [String: String] = [:]
        /// The songs the DJ has queued, so playing something else can be told apart.
        @ObservationIgnored private var queued: Set<String> = []
        @ObservationIgnored private var spoken: Set<String> = []
        @ObservationIgnored private var pool: [BaseItemDto] = []
        @ObservationIgnored private var listens: [String: [Int]] = [:]
        @ObservationIgnored private var library: LibraryRepository?
        @ObservationIgnored private var listenerName = ""
        @ObservationIgnored private weak var audio: AudioEngine?
        @ObservationIgnored private let voice = DJVoice()
        @ObservationIgnored private var round = 0
        /// Whether another round is being chosen.
        @ObservationIgnored private var isExtending = false
        /// Counts starts and stops, so the DJ follows playback once however often it's started again.
        @ObservationIgnored private var run = 0

        static let shared = MusicDJ()

        /// Starts the DJ: picks the first sets and plays them.
        func start(
            audio: AudioEngine, library: LibraryRepository?, downloads: AudioDownloads?, viewID: String?, name: String
        ) async {
            isPreparing = true
            defer { isPreparing = false }
            self.audio = audio
            self.library = library
            listenerName = name
            round = 0
            spoken = []
            intros = [:]
            queued = []
            if musicIsOffline || library == nil {
                pool = downloads?.songs ?? []
                listens = [:]
            } else {
                async let songs = try? library?.mixSongs(in: viewID)
                async let log = try? library?.listens()
                pool = await songs ?? downloads?.songs ?? []
                listens = await log ?? [:]
            }
            let sets = makeSets(await habits())
            guard !sets.isEmpty else { return }
            let songs = sets.flatMap(\.songs)
            remember(sets)
            isOn = true
            run += 1
            audio.play(songs: songs, source: String(localized: "DJ", bundle: .module, comment: "The DJ card's title."))
            watch(run)
            speakIfDue()
        }

        func stop() {
            isOn = false
            run += 1
            intros = [:]
            queued = []
            voice.stop()
            audio?.duck(false)
            lastLine = nil
        }

        // MARK: Following playback

        /// Follows the playing song: introduces a set as it starts, tops the queue up near its end, and ends the DJ
        /// when something else plays.
        private func watch(_ run: Int) {
            guard isOn, let audio else { return }
            withObservationTracking {
                _ = audio.current?.id
                _ = audio.queue.count
            } onChange: { [weak self] in
                Task { @MainActor in
                    guard let self, self.isOn, self.run == run else { return }
                    self.followPlayback()
                    self.watch(run)
                }
            }
        }

        private func followPlayback() {
            guard let audio, let id = audio.current?.id else { return stop() }
            // A song slipped in with Play Next is fine; a new queue of something else ends the DJ.
            guard queued.contains(id) || audio.queue.contains(where: { queued.contains($0.id ?? "") }) else {
                return stop()
            }
            speakIfDue()
            if audio.queue.count - audio.index <= 3 { Task { await extend(run) } }
        }

        private func speakIfDue() {
            guard let audio, let id = audio.current?.id, let line = intros[id], !spoken.contains(id) else { return }
            spoken.insert(id)
            lastLine = line
            guard UserDefaults.standard.object(forKey: Self.voiceKey) as? Bool ?? true else { return }
            audio.duck(true)
            voice.say(line) { [weak audio] in audio?.duck(false) }
        }

        /// Another round of sets after the queue, leaving out what's already been played.
        private func extend(_ run: Int) async {
            guard !isExtending else { return }
            isExtending = true
            defer { isExtending = false }
            let habits = await habits()
            guard let audio, isOn, self.run == run else { return }
            let sets = makeSets(habits)
            guard !sets.isEmpty else { return }
            remember(sets)
            audio.addToQueue(sets.flatMap(\.songs))
        }

        /// What the listener likes at this time of day, with everything played and skipped up to now.
        private func habits() async -> MusicHabits {
            guard let library else { return MusicHabits(plays: [], library: []) }
            return await library.musicHabits(in: pool, listens: listens)
        }

        private func remember(_ sets: [DJSet]) {
            for set in sets {
                if let first = set.songs.first?.id { intros[first] = set.intro }
                for song in set.songs { if let id = song.id { queued.insert(id) } }
            }
        }

        // MARK: Choosing

        struct DJSet {
            let intro: String
            let songs: [BaseItemDto]
        }

        /// Up to six sets of about five songs, none already queued.
        private func makeSets(_ habits: MusicHabits) -> [DJSet] {
            round += 1
            let pool = pool.filter { !habits.isUnwanted($0) }
            let time = habits.knowsThisTime ? MomentWords.spoken(habits.moment) : nil
            var used = queued
            var sets: [DJSet] = []
            func take(_ candidates: [BaseItemDto], count: Int = 5) -> [BaseItemDto] {
                var picked: [BaseItemDto] = []
                for song in candidates where picked.count < count {
                    guard let id = song.id, !used.contains(id) else { continue }
                    used.insert(id)
                    picked.append(song)
                }
                return picked
            }
            func add(_ intro: String, _ songs: [BaseItemDto]) {
                if songs.count >= 2 { sets.append(DJSet(intro: intro, songs: songs)) }
            }
            let byID = Dictionary(pool.compactMap { song in song.id.map { ($0, song) } }, uniquingKeysWith: { a, _ in a })
            let count = { (song: BaseItemDto) in self.listens[song.id ?? ""]?.count ?? 0 }
            /// The best of `songs` for now, in no particular order.
            func pick(_ songs: [BaseItemDto]) -> [BaseItemDto] { habits.ranked(songs).prefix(12).shuffled() }
            let name = listenerName.isEmpty ? "" : ", \(listenerName)"

            // The songs that go with this time of day, once that's known, or else those played most lately.
            let favourites = listens.sorted { $0.value.count > $1.value.count }.compactMap { byID[$0.key] }
            if let time {
                let suited = favourites.filter { habits.score($0) > 0.3 }
                add(
                    round == 1
                        ? "Hey\(name), it's your DJ. Here's what you like on a \(time)." : "More for your \(time).",
                    take(pick(suited)))
            }
            let opening =
                round == 1 && sets.isEmpty
                ? "Hey\(name), it's your DJ. Let's start with the songs you can't stop playing."
                : "Back to the ones you keep coming back to."
            add(opening, take(pick(Array(favourites.prefix(20)))))

            // The artists played most lately.
            let artists = MixMaker.topArtists(in: pool, listens: listens, habits: habits, limit: 4).shuffled()
            if let artist = artists.first {
                let songs = pool.filter { MixMaker.song($0, isBy: artist.id) }.sorted { count($0) < count($1) }
                add("Up next, some \(artist.name). You've had them on repeat lately.", take(Array(songs.prefix(15)).shuffled()))
            }

            // Songs not played in a while.
            let cutoff = Date().addingTimeInterval(-60 * 86_400)
            let old = pool.filter {
                ($0.userData?.playCount ?? 0) >= 2 && ($0.userData?.lastPlayedDate).map { $0 < cutoff } == true
            }
            add("Here's a throwback. Songs you haven't played in a while.", take(pick(old)))

            // New to the library and not played yet.
            let fresh = pool.filter { ($0.userData?.playCount ?? 0) == 0 }
                .sorted { ($0.dateCreated ?? .distantPast) > ($1.dateCreated ?? .distantPast) }
            add("Something new in your library. Give these a go.", take(pick(Array(fresh.prefix(40)))))

            // A genre that goes with this time of day, or one of what's been played most.
            let played = pool.filter { count($0) > 0 }
            let genres = MixMaker.topGenres(in: played.isEmpty ? pool : played, minimumSongs: 2)
            let fitting = genres.filter { habits.knowsThisTime && habits.genres.prefix(3).contains($0.key) }
            if let genre = (fitting.isEmpty ? genres : fitting).randomElement() {
                let songs = pool.filter { MixMaker.genres(of: $0)[genre.key] != nil }
                add("Keeping the \(genre.name) going.", take(pick(songs)))
            }

            if artists.count > 1 {
                let artist = artists[1]
                let songs = pool.filter { MixMaker.song($0, isBy: artist.id) }
                add("Now a bit of \(artist.name).", take(songs.shuffled()))
            }

            // With little to go on, as with a new account, a shuffle of the library.
            if sets.count < 2 {
                add(
                    round == 1 ? "Hey\(name), it's your DJ. Let's see what's in your library." : "More from your library.",
                    take(pool.shuffled(), count: 8))
            }
            return sets
        }
    }

    /// Speaks the DJ's lines in the best English voice on the device, over the app's own audio session.
    @MainActor final class DJVoice: NSObject, AVSpeechSynthesizerDelegate {
        private let synthesizer = AVSpeechSynthesizer()
        private var finished: (() -> Void)?

        override init() {
            super.init()
            synthesizer.delegate = self
            synthesizer.usesApplicationAudioSession = true
        }

        /// The voice chosen in Settings, else the best British voice on the device, premium before enhanced before
        /// the default, else any English one.
        private static var voice: AVSpeechSynthesisVoice? { DJVoices.chosen }

        func say(_ line: String, voice: AVSpeechSynthesisVoice? = nil, finished: @escaping () -> Void) {
            synthesizer.stopSpeaking(at: .immediate)
            self.finished = finished
            let utterance = AVSpeechUtterance(string: line)
            utterance.voice = voice ?? Self.voice
            utterance.rate = AVSpeechUtteranceDefaultSpeechRate
            utterance.pitchMultiplier = 1.0
            utterance.preUtteranceDelay = 0.4
            utterance.postUtteranceDelay = 0.2
            synthesizer.speak(utterance)
        }

        func stop() {
            finished = nil
            synthesizer.stopSpeaking(at: .immediate)
        }

        nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
            Task { @MainActor in self.done() }
        }

        nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
            Task { @MainActor in self.done() }
        }

        private func done() {
            let finished = finished
            self.finished = nil
            finished?()
        }
    }

    /// The DJ's card on the Music home: starts the DJ, or shows what it said last while it plays.
    struct DJCard: View {
        let viewID: String?
        @Environment(\.audioLibrary) private var library
        @Environment(AudioEngine.self) private var audio: AudioEngine?
        @Environment(AudioDownloads.self) private var downloads: AudioDownloads?
        @Environment(AppSession.self) private var session: AppSession?
        private let dj = MusicDJ.shared

        var body: some View {
            Button {
                Task { await start() }
            } label: {
                VStack(alignment: .leading, spacing: 8) {
                    ZStack {
                        LinearGradient(
                            colors: [Color(red: 0.1, green: 0.75, blue: 0.85), Color(red: 0.25, green: 0.2, blue: 0.85)],
                            startPoint: .topLeading, endPoint: .bottomTrailing)
                        VStack(spacing: 6) {
                            Image(systemName: dj.isOn ? "waveform" : "waveform.circle.fill")
                                .font(.system(size: 44, weight: .semibold))
                                .symbolEffect(.variableColor.iterative, isActive: dj.isOn && audio?.isPlaying == true)
                            Text(String(localized: "DJ", bundle: .module, comment: "Name of the DJ mix."))
                                .font(.title.bold())
                        }
                        .foregroundStyle(.white)
                        if dj.isPreparing { ProgressView().tint(.white).offset(y: 52) }
                    }
                    .frame(width: 168, height: 168)
                    .clipShape(.rect(cornerRadius: 8, style: .continuous))
                    Text(
                        dj.isOn
                            ? (dj.lastLine ?? String(localized: "Playing now.", bundle: .module, comment: "DJ card while on."))
                            : String(
                                localized: "Your music, picked and introduced by your own DJ.", bundle: .module,
                                comment: "DJ card description."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .frame(width: 168, alignment: .leading)
                }
            }
            .buttonStyle(.plain)
            .disabled(dj.isPreparing)
            .accessibilityLabel(String(localized: "DJ", bundle: .module, comment: "Name of the DJ mix."))
        }

        private func start() async {
            guard let audio else { return }
            let name = (session?.account?.user.name ?? "").split(separator: " ").first.map(String.init) ?? ""
            await dj.start(audio: audio, library: library, downloads: downloads, viewID: viewID, name: name)
        }
    }
#endif

/// The English voices the DJ can speak in, the most natural first.
enum DJVoices {
    /// The key in `UserDefaults` for the voice chosen in Settings, by identifier.
    static let key = "uk.aragan.fakeflix.dj.voiceID"

    /// English voices, British first, then by quality: premium, then enhanced, then the default ones.
    static var all: [AVSpeechSynthesisVoice] {
        AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix("en") && !$0.voiceTraits.contains(.isNoveltyVoice) }
            .sorted {
                if $0.quality != $1.quality { return $0.quality.rawValue > $1.quality.rawValue }
                if ($0.language == "en-GB") != ($1.language == "en-GB") { return $0.language == "en-GB" }
                return $0.name < $1.name
            }
    }

    /// The voice chosen in Settings, or the best there is.
    static var chosen: AVSpeechSynthesisVoice? {
        if let id = UserDefaults.standard.string(forKey: key), let voice = AVSpeechSynthesisVoice(identifier: id) {
            return voice
        }
        return all.first ?? AVSpeechSynthesisVoice(language: "en-GB")
    }

    /// Whether the device has a voice better than the default ones.
    static var hasNaturalVoice: Bool { all.contains { $0.quality != .default } }

    static func quality(_ voice: AVSpeechSynthesisVoice) -> String {
        switch voice.quality {
        case .premium: String(localized: "Premium", bundle: .module, comment: "Quality of a speaking voice.")
        case .enhanced: String(localized: "Enhanced", bundle: .module, comment: "Quality of a speaking voice.")
        default: String(localized: "Basic", bundle: .module, comment: "Quality of a speaking voice.")
        }
    }

    static func region(_ voice: AVSpeechSynthesisVoice) -> String {
        Locale.current.localizedString(forIdentifier: voice.language) ?? voice.language
    }
}
