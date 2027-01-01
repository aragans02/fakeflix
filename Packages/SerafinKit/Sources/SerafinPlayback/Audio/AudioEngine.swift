import AVFoundation
import Foundation
import JellyfinAPI
import Observation
import SerafinCore
import os

#if canImport(UIKit)
    import MediaPlayer
    import UIKit
#endif

/// What the audio player is playing, which decides its controls: songs skip between tracks, books skip by seconds and
/// keep their speed and chapters.
public enum AudioKind: Sendable, Hashable {
    case music
    case audiobook
}

/// A chapter of a book: a chapter marked inside a file, or a whole part when the part has none.
public struct AudioChapter: Identifiable, Hashable, Sendable {
    public let id: Int
    /// Which part of the queue the chapter is in.
    public let part: Int
    /// Where it starts in its part.
    public let start: Duration
    /// Its name, or nil when the file gives it none.
    public let title: String?
}

/// What happens at the end of the queue.
public enum AudioRepeat: String, Sendable, Hashable, Codable {
    /// Stop.
    case off
    /// Start the queue again.
    case all
    /// Play the same song again.
    case one
}

/// What the file playing is, for the quality badge: codec, bit rate, sample rate and bit depth.
public struct AudioQuality: Hashable, Sendable {
    public let codec: String
    public let bitrate: Int?
    public let sampleRate: Int?
    public let bitDepth: Int?
    /// Whether the file itself is playing, rather than a copy the server converted.
    public let isOriginal: Bool

    /// Whether the codec keeps every bit of the original recording.
    public var isLossless: Bool { ["FLAC", "ALAC", "WAV", "AIFF", "APE", "WV"].contains(codec) }

    /// The badge's text, such as FLAC 24/96 or MP3 320.
    public var summary: String {
        if isLossless, let bitDepth, let sampleRate {
            let khz = Double(sampleRate) / 1000
            let rate = khz.rounded() == khz ? String(Int(khz)) : String(format: "%.1f", khz)
            return "\(codec) \(bitDepth)/\(rate)"
        }
        if let bitrate { return "\(codec) \(bitrate / 1000)" }
        return codec
    }
}

/// Why something couldn't play.
public enum AudioFailure: Sendable, Hashable {
    /// The item has no address Fakeflix can stream.
    case unplayable
    /// The server's stream failed.
    case streamFailed
}

/// Plays songs and audiobooks from the server, one queue at a time, in the background and from the Lock Screen,
/// Control Center, AirPods and CarPlay's Now Playing.
///
/// Each item streams from Jellyfin's universal audio endpoint, which sends the file as it is when the device can
/// play it and otherwise converts it to AAC over HLS. Where the listener is goes back to the server, so books resume
/// on any device and songs count as played.
@Observable @MainActor public final class AudioEngine {
    /// The speeds a book can play at, as chosen in Settings.
    public static var rates: [Float] { BookPreferences.rates }
    /// How far the skip buttons go in a book, as chosen in Settings.
    public static var skipBack: Duration { .seconds(BookPreferences.skipBackSeconds) }
    public static var skipForward: Duration { .seconds(BookPreferences.skipForwardSeconds) }

    /// The items queued, in play order.
    public private(set) var queue: [BaseItemDto] = []
    /// The position in ``queue`` of the item playing.
    public private(set) var index = 0
    /// Whether it plays songs or a book.
    public private(set) var kind = AudioKind.music
    /// What the queue was started from, such as an album's or a playlist's name, for the player's "Playing from". Nil
    /// for a book, a queue brought back from last time, or songs with no one place they came from.
    public private(set) var source: String?
    /// The book's title and author while a book plays.
    public private(set) var bookTitle: String?
    public private(set) var bookAuthor: String?
    /// The book playing, whose place is saved on the device as it plays.
    public private(set) var bookID: String?
    /// The book's chapters across all its parts, in order. Empty for music.
    public private(set) var chapters: [AudioChapter] = []
    /// Whether it's playing, rather than paused or stopped.
    public private(set) var isPlaying = false {
        didSet { PlaybackAudioSession.musicIsPlaying(isPlaying) }
    }
    /// Whether it's waiting for the stream.
    public private(set) var isBuffering = false
    /// Where playback is in the current item.
    public private(set) var position: Duration = .zero
    /// How long the current item runs.
    public private(set) var duration: Duration = .zero
    /// The speed a book plays at. Songs always play at normal speed.
    public private(set) var rate: Float = 1
    /// When the sleep timer pauses playback, if it's set for a time.
    public private(set) var sleepDeadline: Date?
    /// Whether the sleep timer pauses at the end of the current chapter.
    public private(set) var sleepsAtChapterEnd = false
    /// Why the last item couldn't play, until something else plays.
    public private(set) var failure: AudioFailure?
    /// Whether the songs after the current one play in a random order.
    public private(set) var isShuffled = false
    /// What happens at the end of the queue.
    public private(set) var repeatMode = AudioRepeat.off
    /// What's playing, for the quality badge, once the server has said.
    public private(set) var quality: AudioQuality?
    /// What the player reports about the stream, for finding out why something doesn't play.
    public private(set) var diagnostics = ""
    /// Whether the current item is being converted by the server because playing the file as it is stalled.
    public private(set) var isConverting = false
    /// Goes up whenever the listener's place in a book changes on the server, so screens showing progress can reload.
    public private(set) var progressGeneration = 0

    /// Called with a song's ID once it has played for 30 seconds or half its length, whichever comes first, for the
    /// listen log behind On Repeat.
    public var onListen: (@MainActor (String) -> Void)?
    /// Called with a song's ID when the listener skips to the next one before it counts as listened to.
    public var onSkip: (@MainActor (String) -> Void)?
    /// The file saved on the device for an item, if it's been downloaded: played instead of the stream.
    public var localFile: (@MainActor (String) -> URL?)?
    /// A downloaded item's saved details, such as a book part's chapters, for when the server can't be asked.
    public var savedDetails: (@MainActor (String) -> BaseItemDto?)?
    /// Looks for the address the server answers at now, when a stream has stopped coming, as after leaving home with
    /// music on. A server that has moved comes back through ``reconnect(client:artwork:)`` before this returns.
    public var findServer: (@MainActor () async -> Void)?
    /// Whether a song is one of the listener's favourites, and what makes it one or stops it being one: for the like
    /// button that the car's Now Playing screen can offer.
    public var isFavourite: (@MainActor (BaseItemDto) -> Bool)?
    public var toggleFavourite: (@MainActor (BaseItemDto) -> Void)?
    /// What that button is called, in the listener's language.
    public var favouriteTitle = ""
    /// Whether the current item's listen has been counted.
    private var listenCounted = false

    /// Each book's listening history and bookmarks.
    public let journal: BookJournal

    /// The item playing, if any.
    public var current: BaseItemDto? { queue.indices.contains(index) ? queue[index] : nil }
    /// Whether anything is loaded, playing or paused.
    public var isActive: Bool { current != nil }
    /// Whether there's an item after this one.
    public var hasNext: Bool { index + 1 < queue.count }
    /// Whether ``next()`` has somewhere to go in the music queue, which starts again at its end when it repeats.
    public var canGoNext: Bool { hasNext || (kind == .music && repeatMode != .off) }
    /// From now until the sleep timer ends, for a countdown. Never backwards, which would crash the screen: a timer
    /// can run out while the app is suspended, before it's had the chance to clear itself.
    public var sleepCountdown: ClosedRange<Date>? { sleepDeadline.map { min(.now, $0)...$0 } }

    /// The chapter playing, in a book.
    public var currentChapter: AudioChapter? {
        chapters.last { $0.part < index || ($0.part == index && $0.start <= position + .milliseconds(250)) }
    }

    /// Where the current chapter ends in its part: the next chapter's start, or the part's end.
    public func end(of chapter: AudioChapter) -> Duration {
        if let next = chapters.first(where: { $0.id == chapter.id + 1 }), next.part == chapter.part {
            return next.start
        }
        return chapter.part == index ? duration : Self.runTime(of: queue[safe: chapter.part])
    }

    /// Where the listener is in the whole book, from its start.
    public var bookPosition: Duration {
        queue[..<min(index, queue.count)].reduce(Duration.zero) { $0 + Self.runTime(of: $1) } + position
    }

    /// How long the whole book runs.
    public var bookDuration: Duration {
        queue.reduce(Duration.zero) { $0 + Self.runTime(of: $1) }
    }

    /// Where the listener is in the book playing, for a bookmark there or its history. Nil for music.
    public var bookPlace: BookPlace? {
        guard kind == .audiobook, let itemID = current?.id else { return nil }
        return BookPlace(itemID: itemID, ticks: Ticks.from(position), bookTicks: Ticks.from(bookPosition))
    }

    private static let logger = Logger(serafinCategory: "audio")
    private var client: JellyfinClient
    private let userID: String
    private var artwork: Artwork?
    /// Two players, so the next song can be ready before this one ends and the two can overlap in a crossfade.
    @ObservationIgnored private let players = [AVPlayer(), AVPlayer()]
    @ObservationIgnored private var active = 0
    /// The player of the song that's on.
    private var player: AVPlayer { players[active] }
    /// The other player: the next song waiting, or the last one fading out.
    private var standby: AVPlayer { players[1 - active] }
    @ObservationIgnored private var timeObservers: [Any] = []
    /// The next song, loaded on the standby player near the end of this one.
    @ObservationIgnored private var upNext: UpNext?
    @ObservationIgnored private var fadeTask: Task<Void, Never>?
    /// The volume music plays at: full, or lowered under the DJ.
    @ObservationIgnored private var volumeLevel: Float = 1

    private struct UpNext {
        let index: Int
        let id: String
        let item: AVPlayerItem
        let session: String
    }

    /// Where the crossfade between songs is kept, in whole seconds. Zero plays songs back to back, without a gap.
    public static let crossfadeKey = "uk.aragan.fakeflix.audio.crossfade"
    private static var crossfadeSeconds: Int { min(max(UserDefaults.standard.integer(forKey: crossfadeKey), 0), 12) }
    @ObservationIgnored private var endWatch: (any NSObjectProtocol)?
    /// Set while a new item waits to be ready before moving to where it starts, so the clock doesn't show zero.
    @ObservationIgnored private var pendingStart: Task<Void, Never>?
    /// Notices a stream that never gets ready.
    @ObservationIgnored private var readinessWatch: Task<Void, Never>?
    @ObservationIgnored private var sleepTask: Task<Void, Never>?
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var reporter: AudioReporter?
    @ObservationIgnored private var lastReport = ContinuousClock.now
    @ObservationIgnored private var lastChapterID: Int?
    /// When the position last moved, or playback last started, for noticing a stream that never gets going.
    @ObservationIgnored private var lastMovement = ContinuousClock.now
    @ObservationIgnored private var lastSeconds: Double = -1
    /// The queue in its own order while shuffled, so turning shuffle off puts it back.
    @ObservationIgnored private var unshuffled: [BaseItemDto]?
    /// Counts jumps, so a slow one that lands after a newer one started is ignored.
    @ObservationIgnored private var seekNumber = 0
    @ObservationIgnored private var landedSeek = 0
    /// Whether the current item was already put back where it was after the player lost its place. Only once each, so
    /// one that can't be put back isn't tried for ever.
    @ObservationIgnored private var hasFoundPlace = false
    /// Whether the last item played to its end with nothing after it.
    @ObservationIgnored private var hasEnded = false
    /// Whether the server is being asked where a book was left, before anything of it loads.
    @ObservationIgnored private var isFindingPlace = false
    /// Whether the server moved to another address after the current item was loaded from the last one.
    @ObservationIgnored private var movedSinceLoad = false
    /// Looks for the server again after a stream stopped coming, before trying anything else.
    @ObservationIgnored private var recovery: Task<Void, Never>?
    /// Whether a call or another app paused what was playing.
    @ObservationIgnored private var wasInterrupted = false
    /// When playback was paused, until it plays again or moves, and whether by an interruption: for how far a book
    /// goes back when it carries on.
    @ObservationIgnored private var pausedAt: Date?
    @ObservationIgnored private var pausedByInterruption = false
    /// Waits to see whether a player that stopped by itself stays that way.
    @ObservationIgnored private var pauseWatch: Task<Void, Never>?
    @ObservationIgnored private var systemWatches: [any NSObjectProtocol] = []
    /// Takes the device's audio before the player starts, so it never runs without being heard.
    @ObservationIgnored private var activation: Task<Void, Never>?
    /// The equaliser's filters on each song loaded.
    @ObservationIgnored private var filters: [ObjectIdentifier: Filter] = [:]

    /// The equaliser's filters on one song, and how long they've let nothing through.
    private struct Filter {
        let item: AVPlayerItem
        let processor: EqualiserProcessor
        /// Whether these replaced filters that had gone silent.
        let isReplacement: Bool
        var watch = SilenceWatch()
    }

    #if canImport(UIKit)
        @ObservationIgnored private var nowPlaying: MPNowPlayingSession?
        /// Where the clock on the Lock Screen was last set.
        @ObservationIgnored private var published: PublishedClock?
        /// The covers of what's playing and what follows, by ``Artwork/pictureID(_:of:)``.
        @ObservationIgnored private var covers: [String: MPMediaItemArtwork] = [:]
        @ObservationIgnored private var coverTasks: [String: Task<Void, Never>] = [:]
        /// The same covers as the Lock Screen shows them from edge to edge.
        @ObservationIgnored private var tallCovers: [String: MPMediaItemAnimatedArtwork] = [:]
        @ObservationIgnored private var tallCoverTasks: [String: Task<Void, Never>] = [:]
    #endif

    /// Creates the player for one signed-in account.
    ///
    /// - Parameters:
    ///   - client: Talks to the account's server.
    ///   - userID: The account's user.
    ///   - artwork: Loads the covers the Lock Screen shows.
    public init(client: JellyfinClient, userID: String, artwork: Artwork?) {
        self.client = client
        self.userID = userID
        self.artwork = artwork
        journal = BookJournal(userID: userID)
        for candidate in players {
            candidate.automaticallyWaitsToMinimizeStalling = true
            let owner = ObjectIdentifier(candidate)
            let observer = candidate.addPeriodicTimeObserver(
                forInterval: CMTime(value: 1, timescale: 2), queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, ObjectIdentifier(self.player) == owner else { return }
                    self.tick()
                }
            }
            timeObservers.append(observer)
        }
        watchSystemAudio()
        watchEqualiser()
    }

    /// Takes the account's new connection after its server moved to another address. What plays carries on for as
    /// long as its stream does, and is loaded again from the new address if that stops.
    public func reconnect(client: JellyfinClient, artwork: Artwork?) {
        self.client = client
        self.artwork = artwork
        movedSinceLoad = true
        // The song waiting to follow was asked for at the last address.
        if fadeTask == nil { clearUpNext() }
        // So was a cover that hasn't come.
        if let current { loadArtwork(for: current, again: true) }
        if let reporter { Task { await reporter.move(to: client) } }
        // A queue that couldn't be read at the last address may be readable here.
        if !isActive { Task { await restoreMusicSession() } }
    }

    // MARK: - Calls, other apps and headphones

    /// Pauses for a call or another app's audio, and carries on afterwards when iOS suggests it. Unplugged or
    /// disconnected headphones pause too, rather than leave the player saying it plays.
    private func watchSystemAudio() {
        #if canImport(UIKit)
            let centre = NotificationCenter.default
            systemWatches.append(
                centre.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) {
                    [weak self] note in
                    let kind = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt)
                        .flatMap { AVAudioSession.InterruptionType(rawValue: $0) }
                    let options = AVAudioSession.InterruptionOptions(
                        rawValue: note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
                    let resumes = options.contains(.shouldResume)
                    MainActor.assumeIsolated {
                        switch kind {
                        case .began: self?.interruptionBegan()
                        case .ended: self?.interruptionEnded(resumes: resumes)
                        default: break
                        }
                    }
                })
            systemWatches.append(
                centre.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) {
                    [weak self] note in
                    let reason = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt)
                        .flatMap { AVAudioSession.RouteChangeReason(rawValue: $0) }
                    guard reason == .oldDeviceUnavailable else { return }
                    MainActor.assumeIsolated {
                        guard let self, self.isPlaying else { return }
                        self.pause()
                    }
                })
            // iOS's audio system started again, after which what was loaded plays nothing.
            systemWatches.append(
                centre.addObserver(
                    forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main
                ) { [weak self] _ in
                    MainActor.assumeIsolated {
                        guard let self, self.player.currentItem != nil, self.pendingStart == nil, !self.hasEnded else {
                            return
                        }
                        self.load(
                            index: self.index, at: self.position, autoplay: self.isPlaying,
                            converting: self.isConverting)
                    }
                })
            // The song's name or cover may have changed on the server while the app was away.
            systemWatches.append(
                centre.addObserver(
                    forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main
                ) { [weak self] _ in
                    MainActor.assumeIsolated { self?.refreshDetails() }
                })
        #endif
    }

    func interruptionBegan() {
        guard isPlaying else { return }
        pause()
        wasInterrupted = true
        pausedByInterruption = true
    }

    func interruptionEnded(resumes: Bool) {
        let carriesOn = wasInterrupted && resumes
        wasInterrupted = false
        if carriesOn { play() }
    }

    // MARK: - Starting

    /// Plays songs, starting with the one at `start`, or in a random order when `shuffled`. `source` names what they
    /// were started from, such as an album.
    public func play(
        songs: [BaseItemDto], startingAt start: Int = 0, shuffled: Bool = false, source: String? = nil
    ) {
        guard !songs.isEmpty else { return }
        self.source = source
        unshuffled = nil
        isShuffled = false
        if shuffled {
            unshuffled = songs
            isShuffled = true
            return playQueue(songs.shuffled(), at: 0)
        }
        playQueue(songs, at: start)
    }

    private func playQueue(_ songs: [BaseItemDto], at start: Int) {
        loadTask?.cancel()
        // A book's place is saved before the queue stops being the book.
        savePlace()
        endReport(at: position)
        isFindingPlace = false
        sleepsAtChapterEnd = false
        kind = .music
        bookID = nil
        bookTitle = nil
        bookAuthor = nil
        chapters = []
        setRate(1, remember: false)
        queue = songs
        load(index: min(max(start, 0), songs.count - 1), at: .zero, autoplay: true)
        saveMusicSession()
    }

    // MARK: - Shuffle, repeat and the queue

    /// Plays the songs after this one in a random order, or back in their own order.
    public func toggleShuffle() {
        guard kind == .music, let current else { return }
        if isShuffled, let original = unshuffled {
            if let place = original.firstIndex(where: { $0.id == current.id }) {
                queue = original
                index = place
            } else {
                queue = [current] + original
                index = 0
            }
            unshuffled = nil
            isShuffled = false
        } else {
            unshuffled = queue
            var rest = queue
            rest.remove(at: index)
            queue = [current] + rest.shuffled()
            index = 0
            isShuffled = true
        }
        queueChanged()
    }

    /// Turns shuffle on or off, as from the car. Nothing changes when it's already that way.
    public func setShuffled(_ shuffled: Bool) {
        if shuffled != isShuffled { toggleShuffle() }
    }

    /// Off, then the whole queue, then one song, then off again.
    public func cycleRepeat() {
        let next: AudioRepeat =
            switch repeatMode {
            case .off: .all
            case .all: .one
            case .one: .off
            }
        setRepeat(next)
    }

    /// Sets what happens at the end of the queue, as from the car.
    public func setRepeat(_ mode: AudioRepeat) {
        guard kind == .music else { return }
        repeatMode = mode
        queueChanged()
    }

    /// Saves the queue after a change to it, and shows its new length and place in Now Playing.
    private func queueChanged() {
        saveMusicSession()
        updateNowPlaying()
    }

    /// Takes a song out of the queue. The one playing stays.
    public func removeFromQueue(at offsets: IndexSet) {
        guard kind == .music else { return }
        let removing = offsets.filter { $0 != index }
        let before = removing.filter { $0 < index }.count
        for offset in removing.sorted(by: >) {
            let removed = queue.remove(at: offset)
            if let place = unshuffled?.firstIndex(where: { $0.id == removed.id }) { unshuffled?.remove(at: place) }
        }
        index -= before
        queueChanged()
    }

    /// Moves songs in the queue, keeping the one playing playing.
    public func moveInQueue(from source: IndexSet, to destination: Int) {
        guard kind == .music, isActive else { return }
        // Followed by its place rather than its ID, since a song can be in the queue twice.
        let staying = queue.indices.filter { !source.contains($0) }
        let places = staying.filter { $0 < destination } + Array(source) + staying.filter { $0 >= destination }
        queue = places.map { queue[$0] }
        index = places.firstIndex(of: index) ?? index
        queueChanged()
    }

    /// Plays a book where the listener left off, or from `chapter` when one is given.
    public func play(book: Audiobook, from chapter: AudioChapter? = nil) {
        play(book: book, startingAt: chapter.map { ($0.part, $0.start) })
    }

    /// Plays a book from `place`, such as a bookmark. The book that's already on moves there.
    public func play(book: Audiobook, from place: BookPlace) {
        if kind == .audiobook, bookID == book.id, queue.map(\.id) == book.parts.map(\.id) {
            jump(to: place)
        } else if let start = Self.start(of: place, in: book.parts) {
            play(book: book, startingAt: start)
        }
    }

    private func play(book: Audiobook, startingAt start: (part: Int, position: Duration)?) {
        loadTask?.cancel()
        setAside()
        forgetPause()
        unshuffled = nil
        isShuffled = false
        kind = .audiobook
        source = nil
        bookTitle = book.title
        bookAuthor = book.author
        let parts = book.parts
        queue = parts
        chapters = Self.chapters(of: parts)
        rate = UserDefaults.standard.object(forKey: Self.rateKey) as? Float ?? 1
        bookID = book.id
        // The place known on this device shows at once; the server's may move it.
        let known = Self.resumePoint(of: book)
        index = queue.indices.contains(known.part) ? known.part : 0
        position = Ticks.duration(known.ticks)
        duration = Self.runTime(of: current)
        isPlaying = true
        isBuffering = true
        isFindingPlace = start == nil
        // The parts' chapters come with each part's details, which lists don't carry.
        loadTask = Task { [weak self] in
            guard let self else { return }
            if let start {
                self.load(index: start.part, at: start.position, autoplay: true)
            } else {
                // Where the book was left on any device: the server's place is read fresh first, so a book carries
                // on where another Jellyfin app left it, not where a cached list last saw it.
                let latest = await self.latestPlace(of: parts)
                guard !Task.isCancelled, self.bookID == book.id else { return }
                // Not if a chapter or another place was picked meanwhile. Paused meanwhile, it waits there paused.
                if self.isFindingPlace {
                    let resume = Self.resumePoint(
                        of: Audiobook(id: book.id, parts: latest ?? parts, folderName: book.folderName))
                    // Not heard for a while, it starts a little before, as after a long pause.
                    let rewind = BookPreferences.rewind(
                        pausedAt: Self.lastHeard(book, at: resume), interrupted: false)
                    let from = Self.back(rewind, from: Ticks.duration(resume.ticks), inPart: resume.part, of: parts)
                    self.load(index: from.part, at: from.position, autoplay: self.isPlaying)
                }
            }
            let detailed = await self.details(of: parts)
            guard !Task.isCancelled, self.queue.map(\.id) == parts.map(\.id) else { return }
            self.queue = detailed
            self.chapters = Self.chapters(of: detailed)
            // The chapters are numbered afresh, so the last one's number says nothing about these.
            self.lastChapterID = nil
            self.updateNowPlaying()
        }
    }

    /// Ends what's playing before a book takes the player over, saving a book's place or the music queue, so nothing
    /// is reported or saved about the last one under the new one's name.
    private func setAside() {
        savePlace()
        saveMusicSession()
        endReport(at: position)
        clearUpNext()
        recovery?.cancel()
        recovery = nil
        pendingStart?.cancel()
        pendingStart = nil
        readinessWatch?.cancel()
        settleSeeks()
        stopStarting()
        player.pause()
        player.replaceCurrentItem(with: nil)
        failure = nil
        hasEnded = false
        isConverting = false
        lastChapterID = nil
    }

    /// Tells the server the item that's on has stopped at `place`.
    private func endReport(at place: Duration) {
        guard let ending = reporter else { return }
        reporter = nil
        Task { await ending.stop(at: place) }
        if kind == .audiobook { progressGeneration += 1 }
    }

    /// Where a book carries on: the place saved on the device, unless the server's is newer, as after listening on
    /// another device.
    static func resumePoint(of book: Audiobook) -> (part: Int, ticks: Int) {
        let server = book.resumePoint ?? (0, 0)
        guard let local = BookPositions.position(of: book.id),
            let part = book.parts.firstIndex(where: { $0.id == local.itemID })
        else { return server }
        // The server's last-played time moves with this device's own reports too, so it has to be clearly newer.
        let serverPlayed = book.lastPlayed ?? .distantPast
        if serverPlayed > local.saved.addingTimeInterval(60), book.listenedTicks > 0 {
            return server
        }
        return (part, local.ticks)
    }

    /// When the place a book carries on from was heard: as this device saved it, or as the server says when the place
    /// came from there.
    static func lastHeard(_ book: Audiobook, at resume: (part: Int, ticks: Int)) -> Date? {
        guard let local = BookPositions.position(of: book.id), book.parts[safe: resume.part]?.id == local.itemID,
            abs(local.ticks - resume.ticks) <= 10 * Ticks.perSecond
        else { return book.lastPlayed }
        return local.heard ?? local.saved
    }

    /// The place `offset` before `position` in a book's `part`, carrying into the part before.
    static func back(_ offset: Duration, from position: Duration, inPart part: Int, of parts: [BaseItemDto]) -> (
        part: Int, position: Duration
    ) {
        let target = position - offset
        guard target < .zero, part > 0, let before = parts[safe: part - 1], runTime(of: before) > .zero else {
            return (part, max(.zero, target))
        }
        return (part - 1, max(.zero, runTime(of: before) + target))
    }

    /// Forgets the last pause, once playback has carried on or been moved somewhere by hand.
    private func forgetPause() {
        pausedAt = nil
        pausedByInterruption = false
    }

    /// Plays one item of the queue from the start.
    public func jump(to queueIndex: Int) {
        guard queue.indices.contains(queueIndex) else { return }
        load(index: queueIndex, at: .zero, autoplay: true)
    }

    /// Plays from a chapter's start.
    public func jump(to chapter: AudioChapter) {
        jump(toPart: chapter.part, at: chapter.start)
    }

    /// Plays the book that's on from `place`, such as a bookmark.
    public func jump(to place: BookPlace) {
        guard kind == .audiobook, let start = Self.start(of: place, in: queue) else { return }
        jump(toPart: start.part, at: start.position)
    }

    private func jump(toPart part: Int, at start: Duration) {
        if part == index, !hasEnded, pendingStart == nil, failure == nil, player.currentItem != nil {
            forgetPause()
            Task { await seek(to: start) }
            play()
        } else {
            load(index: part, at: start, autoplay: true)
        }
    }

    /// Where playing from `place` starts in `parts`. Never in the last ten seconds of the book: starting where a book
    /// ended would only end it again.
    static func start(of place: BookPlace, in parts: [BaseItemDto]) -> (part: Int, position: Duration)? {
        guard let found = place.find(in: parts.map { ($0.id, $0.runTimeTicks ?? 0) }) else { return nil }
        var position = Ticks.duration(found.ticks)
        let length = runTime(of: parts[found.part])
        if found.part == parts.count - 1, length > .zero {
            position = min(position, max(.zero, length - .seconds(10)))
        }
        return (found.part, position)
    }

    /// The chapter of `chapters`, those of `parts`, that `place` is in.
    public static func chapter(at place: BookPlace, in chapters: [AudioChapter], of parts: [BaseItemDto])
        -> AudioChapter?
    {
        guard let found = place.find(in: parts.map { ($0.id, $0.runTimeTicks ?? 0) }) else { return nil }
        let position = Ticks.duration(found.ticks)
        return chapters.last { $0.part < found.part || ($0.part == found.part && $0.start <= position) }
    }

    /// Adds songs to play after the current one.
    public func playNext(_ songs: [BaseItemDto]) {
        guard kind == .music, isActive else { return play(songs: songs) }
        queue.insert(contentsOf: songs, at: index + 1)
        // They stay in the queue when shuffle is turned off, after the same song.
        if let original = unshuffled {
            let place = original.firstIndex { $0.id == current?.id }.map { $0 + 1 } ?? original.count
            unshuffled?.insert(contentsOf: songs, at: place)
        }
        queueChanged()
    }

    /// Adds songs to the end of the queue.
    public func addToQueue(_ songs: [BaseItemDto]) {
        guard kind == .music, isActive else { return play(songs: songs) }
        queue.append(contentsOf: songs)
        unshuffled?.append(contentsOf: songs)
        queueChanged()
    }

    // MARK: - Controls

    public func play() {
        guard isActive else { return }
        wasInterrupted = false
        // Still on its way to where it starts: it plays once it's there.
        if isFindingPlace || pendingStart != nil {
            isPlaying = true
            return
        }
        // Played to the end: it carries on with anything queued since, or starts again.
        if hasEnded { return load(index: hasNext ? index + 1 : 0, at: .zero, autoplay: true) }
        // A book goes back a little after an interruption or a long pause, to pick up the thread.
        let rewind =
            kind == .audiobook
            ? BookPreferences.rewind(pausedAt: pausedAt, interrupted: pausedByInterruption) : .zero
        forgetPause()
        let from = Self.back(rewind, from: position, inPart: index, of: queue)
        if from.part != index { return load(index: from.part, at: from.position, autoplay: true) }
        // A queue brought back from last time has no stream yet, and one that failed needs a new one: it starts where
        // it was left.
        if player.currentItem == nil || player.currentItem?.status == .failed || failure != nil {
            return load(index: index, at: from.position, autoplay: true)
        }
        if from.position != position { Task { await seek(to: from.position) } }
        isPlaying = true
        lastMovement = .now
        startPlayer()
        report(force: true)
    }

    /// Starts the player once the device's audio is ours. Started before that, as to AirPods still being connected or
    /// just after a call, it can run with nothing to be heard. When the audio can't be had, that's a pause.
    private func startPlayer() {
        activation?.cancel()
        let item = player.currentItem
        activation = Task { [weak self] in
            let isReady = await self?.activateSession() ?? false
            guard let self, !Task.isCancelled else { return }
            self.activation = nil
            guard self.isPlaying, self.pendingStart == nil, self.player.currentItem === item else { return }
            guard isReady else { return self.pause() }
            self.lastMovement = .now
            self.player.playImmediately(atRate: self.kind == .audiobook ? self.rate : 1)
            self.updateNowPlaying()
        }
    }

    /// Gives up on a start still waiting for the device's audio.
    private func stopStarting() {
        activation?.cancel()
        activation = nil
    }

    public func pause() {
        stopStarting()
        finishFade()
        player.pause()
        if isPlaying { pausedAt = .now }
        isPlaying = false
        wasInterrupted = false
        // The clock that says whether it's waiting stops while paused.
        if !isFindingPlace, pendingStart == nil { isBuffering = false }
        updateNowPlaying()
        report(force: true)
    }

    public func togglePlayPause() {
        isPlaying ? pause() : play()
    }

    /// Lowers the music under something spoken over it, such as the DJ, or brings it back up, over a moment.
    public func duck(_ lowered: Bool) {
        let target: Float = lowered ? 0.22 : 1
        volumeLevel = target
        let start = player.volume
        duckTask?.cancel()
        duckTask = Task { @MainActor [weak self] in
            for step in 1...10 {
                guard let self, !Task.isCancelled else { return }
                self.player.volume = start + (target - start) * Float(step) / 10
                try? await Task.sleep(for: .milliseconds(40))
            }
        }
    }

    @ObservationIgnored private var duckTask: Task<Void, Never>?

    /// The next song, or in a book the next chapter.
    public func next() {
        // A song that hasn't started, as when tapping through the queue, was never given a chance.
        if kind == .music, !listenCounted, position >= .seconds(1), let id = current?.id { onSkip?(id) }
        if kind == .audiobook, let chapter = currentChapter, let following = chapters.first(where: {
            $0.id == chapter.id + 1
        }) {
            jump(to: following)
        } else if hasNext {
            load(index: index + 1, at: .zero, autoplay: true)
        } else if kind == .music, repeatMode != .off, !queue.isEmpty {
            load(index: 0, at: .zero, autoplay: true)
        }
    }

    /// Back to the start of this song or chapter, or to the one before when it has only just started.
    public func previous() {
        if kind == .audiobook, let chapter = currentChapter {
            let into = chapter.part == index ? position - chapter.start : position
            if into < .seconds(3), let before = chapters.first(where: { $0.id == chapter.id - 1 }) {
                jump(to: before)
            } else {
                jump(to: chapter)
            }
            return
        }
        if position < .seconds(3), index > 0 {
            load(index: index - 1, at: .zero, autoplay: true)
        } else {
            Task { await seek(to: .zero) }
        }
    }

    /// Moves `offset` through the book or song, carrying into the part before or after in a book with several.
    public func skip(by offset: Duration) async {
        let target = position + offset
        if target < .zero, index > 0, kind == .audiobook {
            let before = Self.runTime(of: queue[index - 1])
            load(index: index - 1, at: max(.zero, before + target), autoplay: isPlaying)
        } else if target > duration, duration > .zero, hasNext, kind == .audiobook {
            load(index: index + 1, at: target - duration, autoplay: isPlaying)
        } else {
            await seek(to: duration > .zero ? min(max(.zero, target), duration) : max(.zero, target))
        }
    }

    /// Moves to `target` in the current item.
    ///
    /// A file that streams as it is can only jump where the server lets it read from; somewhere it can't, the jump
    /// waits for ever. So a target outside what the player can reach, or a jump that hasn't landed after four seconds,
    /// starts the item again at the target from the server's converted stream, which can begin anywhere.
    public func seek(to target: Duration) async {
        position = target
        forgetPause()
        let seconds = Double(Ticks.from(target)) / Double(Ticks.perSecond)
        let time = CMTime(seconds: seconds, preferredTimescale: 600)
        // Jumping past a chapter's end isn't the end the sleep timer waits for.
        lastChapterID = nil
        // Ended, or still on its way to another start: it loads again from here.
        if hasEnded || isFindingPlace || pendingStart != nil {
            return load(index: index, at: target, autoplay: isPlaying, converting: isConverting)
        }
        // With nothing loaded, or a stream that failed, pressing play starts here.
        guard failure == nil, let item = player.currentItem else { return }
        if !isConverting, !Self.canReach(seconds, in: item) {
            Self.logger.error("Seek to \(seconds, privacy: .public)s is outside the seekable ranges; converting")
            load(index: index, at: target, autoplay: isPlaying, converting: true)
            return
        }
        seekNumber += 1
        let number = seekNumber
        landedSeek = 0
        updateNowPlaying()
        Task { [weak self, player] in
            _ = await player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
            if let self, self.seekNumber == number { self.landedSeek = number }
        }
        for _ in 0..<40 where landedSeek != number && seekNumber == number {
            try? await Task.sleep(for: .milliseconds(100))
        }
        guard seekNumber == number else { return }
        if landedSeek != number {
            Self.logger.error("Seek to \(seconds, privacy: .public)s didn't land; converting")
            item.cancelPendingSeeks()
            if !isConverting {
                load(index: index, at: target, autoplay: isPlaying, converting: true)
                return
            }
        }
        lastMovement = .now
        updateNowPlaying()
        report(force: true)
    }

    /// Whether a jump is still on its way, while the player's own clock shows where it was before.
    private var isSeeking: Bool { landedSeek != seekNumber }

    /// Forgets any jump on its way, as when another item takes over.
    private func settleSeeks() {
        seekNumber += 1
        landedSeek = seekNumber
    }

    /// Whether the player can jump to `seconds` in `item` now. An item that doesn't know yet says yes.
    static func canReach(_ seconds: Double, in item: AVPlayerItem) -> Bool {
        let ranges = item.seekableTimeRanges.map(\.timeRangeValue)
        guard !ranges.isEmpty else { return true }
        return ranges.contains { range in
            seconds >= range.start.seconds - 1 && seconds <= CMTimeRangeGetEnd(range).seconds + 1
        }
    }

    /// Moves to `target` in the whole book, from its start.
    public func seek(inBook target: Duration) async {
        var remaining = max(.zero, target)
        for (part, item) in queue.enumerated() {
            let length = Self.runTime(of: item)
            if remaining < length || part == queue.count - 1 {
                if part == index {
                    await seek(to: remaining)
                } else {
                    load(index: part, at: remaining, autoplay: isPlaying)
                }
                return
            }
            remaining -= length
        }
    }

    /// Plays a book at `rate`, remembered for the next book.
    public func setRate(_ rate: Float, remember: Bool = true) {
        self.rate = rate
        if remember { UserDefaults.standard.set(rate, forKey: Self.rateKey) }
        player.defaultRate = kind == .audiobook ? rate : 1
        if isPlaying, pendingStart == nil, activation == nil { player.rate = kind == .audiobook ? rate : 1 }
        updateNowPlaying()
    }

    /// Pauses after `minutes`, or at the end of the chapter, or cancels the timer for nil.
    public func setSleepTimer(minutes: Int?, atChapterEnd: Bool = false) {
        sleepTask?.cancel()
        sleepDeadline = nil
        sleepsAtChapterEnd = atChapterEnd
        guard let minutes else { return }
        let deadline = Date.now.addingTimeInterval(TimeInterval(minutes * 60))
        sleepDeadline = deadline
        sleepTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(minutes * 60))
            guard !Task.isCancelled, let self else { return }
            self.sleepDeadline = nil
            self.pause()
        }
    }

    /// Stops and empties the queue.
    public func stop() {
        savePlace()
        if kind == .music { UserDefaults.standard.removeObject(forKey: sessionKey) }
        loadTask?.cancel()
        endReport(at: position)
        recovery?.cancel()
        recovery = nil
        pendingStart?.cancel()
        pendingStart = nil
        readinessWatch?.cancel()
        settleSeeks()
        clearUpNext()
        stopStarting()
        player.pause()
        player.replaceCurrentItem(with: nil)
        filters = [:]
        #if canImport(UIKit)
            nowPlaying?.nowPlayingInfoCenter.nowPlayingInfo = nil
            published = nil
        #endif
        if let endWatch { NotificationCenter.default.removeObserver(endWatch) }
        endWatch = nil
        setSleepTimer(minutes: nil)
        queue = []
        chapters = []
        index = 0
        unshuffled = nil
        isShuffled = false
        isPlaying = false
        isBuffering = false
        isConverting = false
        isFindingPlace = false
        hasEnded = false
        wasInterrupted = false
        failure = nil
        quality = nil
        source = nil
        forgetCovers(except: [])
        forgetPause()
        position = .zero
        duration = .zero
        bookID = nil
        bookTitle = nil
        bookAuthor = nil
        Task { await PlaybackAudioSession.deactivate() }
    }

    // MARK: - Loading

    private static let rateKey = "uk.aragan.fakeflix.audio.rate"

    private func load(index newIndex: Int, at start: Duration, autoplay: Bool, converting: Bool = false) {
        guard queue.indices.contains(newIndex), let id = queue[newIndex].id else { return }
        // The last item's place goes to the server before the next one starts.
        endReport(at: position)
        clearUpNext()
        recovery?.cancel()
        recovery = nil
        pendingStart?.cancel()
        pendingStart = nil
        readinessWatch?.cancel()
        settleSeeks()
        stopStarting()
        forgetPause()
        failure = nil
        hasEnded = false
        isFindingPlace = false
        movedSinceLoad = false
        index = newIndex
        hasFoundPlace = false
        listenCounted = false
        position = start
        duration = Self.runTime(of: queue[newIndex])
        lastChapterID = nil
        isConverting = converting
        isPlaying = autoplay
        lastMovement = .now
        lastSeconds = -1
        // Still running, the player would play the new item's first moment before moving to where it starts.
        if !autoplay || start > .zero { player.pause() }
        guard let made = makeItem(for: newIndex, converting: converting) else {
            player.pause()
            player.replaceCurrentItem(with: nil)
            isPlaying = false
            isBuffering = false
            failure = .unplayable
            updateNowPlaying()
            return
        }
        let (item, session) = made
        player.volume = volumeLevel
        player.replaceCurrentItem(with: item)
        attachEqualiser(to: item)
        watchEnd(of: item)
        let starting = AudioReporter(client: client, itemID: id, playSession: session)
        reporter = starting
        let paused = !autoplay
        Task { await starting.start(at: start, isPaused: paused) }
        lastReport = .now
        if start > .zero {
            isBuffering = true
            pendingStart = Task { [weak self] in await self?.begin(item, at: start, converting: converting) }
        } else {
            isBuffering = autoplay
            if autoplay { play() }
            readinessWatch = Task { [weak self, player] in
                for _ in 0..<48 where item.status == .unknown {
                    try? await Task.sleep(for: .milliseconds(250))
                    if Task.isCancelled { return }
                }
                guard item.status != .readyToPlay, player.currentItem === item else { return }
                self?.streamTimedOut()
            }
        }
        updateNowPlaying()
        loadArtwork(for: queue[newIndex])
        loadDetails(of: id, converting: converting)
    }

    /// Waits for `item` to be ready, since a jump before that is dropped, moves it to `start`, then plays it unless
    /// it's been paused meanwhile. One that never gets there is tried another way.
    private func begin(_ item: AVPlayerItem, at start: Duration, converting: Bool) async {
        for _ in 0..<120 where item.status == .unknown {
            try? await Task.sleep(for: .milliseconds(100))
            if Task.isCancelled { return }
        }
        guard !Task.isCancelled, player.currentItem === item else { return }
        guard item.status == .readyToPlay else {
            pendingStart = nil
            return streamTimedOut()
        }
        let seconds = Double(Ticks.from(start)) / Double(Ticks.perSecond)
        guard converting || Self.canReach(seconds, in: item) else {
            return load(index: index, at: start, autoplay: isPlaying, converting: true)
        }
        seekNumber += 1
        let number = seekNumber
        Task { [weak self, player] in
            _ = await player.seek(
                to: CMTime(seconds: seconds, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
            if let self, self.seekNumber == number { self.landedSeek = number }
        }
        // The server takes a while to convert up to a place far into a book; the file itself doesn't.
        for _ in 0..<(converting ? 300 : 80) where landedSeek != number {
            try? await Task.sleep(for: .milliseconds(100))
            if Task.isCancelled { return }
        }
        guard !Task.isCancelled, player.currentItem === item else { return }
        pendingStart = nil
        guard landedSeek == number else {
            settleSeeks()
            item.cancelPendingSeeks()
            return streamTimedOut()
        }
        if isPlaying { play() } else { isBuffering = false }
        updateNowPlaying()
    }

    /// The player item for the song or part at `index`, and the play session it reports under.
    private func makeItem(for index: Int, converting: Bool) -> (AVPlayerItem, String)? {
        guard queue.indices.contains(index), let id = queue[index].id else { return nil }
        let session = UUID().uuidString.replacingOccurrences(of: "-", with: "")
        let fileType = Self.mimeType(of: queue[index])
        // A downloaded file plays from the device, with or without a connection.
        // One that wouldn't play from there comes converted from the server instead.
        let local = converting ? nil : localFile?(id)
        // A file iOS plays as it is comes whole, with byte ranges, so seeking lands exactly where it's asked to.
        let url =
            local
            ?? (!converting && fileType != nil
                ? staticURL(itemID: id, playSession: session)
                : streamURL(itemID: id, playSession: session, converting: converting))
        guard let url else { return nil }
        // Jellyfin labels some files with types iOS doesn't know, such as audio/m4b, and the player then waits for
        // ever. The file's own format, from its extension, is the type the player is told instead.
        var options: [String: Any] = [:]
        if local == nil, !converting, let type = fileType {
            options[AVURLAssetOverrideMIMETypeKey] = type
        }
        let item = AVPlayerItem(asset: AVURLAsset(url: url, options: options))
        item.audioTimePitchAlgorithm = .timeDomain
        // A book reads well ahead, so a weak connection doesn't interrupt it; songs keep iOS's own choice.
        item.preferredForwardBufferDuration = kind == .audiobook ? 600 : 0
        return (item, session)
    }

    // MARK: - Gapless and crossfade

    /// The song that plays after this one by itself, if any. A song on repeat plays again from the same player.
    private var followingIndex: Int? {
        guard kind == .music, repeatMode != .one, !queue.isEmpty else { return nil }
        if hasNext { return index + 1 }
        return repeatMode == .all ? 0 : nil
    }

    /// Whether the waiting song is still the one that comes next, after any change to the queue.
    private var upNextIsCurrent: Bool {
        guard let upNext, let following = followingIndex else { return false }
        return upNext.index == following && queue[following].id == upNext.id
    }

    /// Near the end of a song, loads the next one on the standby player, so it starts without a gap.
    private func prepareUpNext() {
        guard let following = followingIndex, let id = queue[following].id else {
            if upNext != nil, fadeTask == nil { clearUpNext() }
            return
        }
        guard !upNextIsCurrent, fadeTask == nil, duration > .zero,
            duration - position <= .seconds(30 + Self.crossfadeSeconds)
        else { return }
        guard let made = makeItem(for: following, converting: false) else { return }
        let (item, session) = made
        standby.volume = 0
        standby.replaceCurrentItem(with: item)
        attachEqualiser(to: item)
        upNext = UpNext(index: following, id: id, item: item, session: session)
        loadArtwork(for: queue[following])
    }

    /// Starts the crossfade once the song is within its length of the end, with the next song ready.
    /// Returns whether it started.
    private func crossfadeIfDue() -> Bool {
        let seconds = Self.crossfadeSeconds
        guard seconds > 0, isPlaying, upNextIsCurrent, let upNext, upNext.item.status == .readyToPlay,
            duration > .seconds(seconds * 2), duration - position <= .seconds(seconds)
        else { return false }
        promote(fadingOver: seconds)
        return true
    }

    /// Makes the waiting song the one that's on: straight away at the end of the last one, or fading in over
    /// `seconds` while the last one fades out.
    private func promote(fadingOver seconds: Int) {
        guard let upNext else { return }
        self.upNext = nil
        stopStarting()
        let outgoing = player
        endReport(at: position)
        recovery?.cancel()
        recovery = nil
        settleSeeks()
        hasEnded = false
        movedSinceLoad = false
        if let endWatch { NotificationCenter.default.removeObserver(endWatch) }
        endWatch = nil
        pendingStart?.cancel()
        pendingStart = nil
        readinessWatch?.cancel()
        active = 1 - active
        failure = nil
        index = upNext.index
        hasFoundPlace = false
        listenCounted = false
        position = .zero
        duration = Self.runTime(of: queue[index])
        lastChapterID = nil
        isConverting = false
        lastMovement = .now
        lastSeconds = -1
        watchEnd(of: upNext.item)
        reporter = AudioReporter(client: client, itemID: upNext.id, playSession: upNext.session)
        player.volume = seconds > 0 ? 0 : volumeLevel
        player.playImmediately(atRate: 1)
        isPlaying = true
        let reporter = reporter
        Task { await reporter?.start(at: .zero, isPaused: false) }
        lastReport = .now
        updateNowPlaying()
        loadArtwork(for: queue[index])
        loadDetails(of: upNext.id, converting: false)
        saveMusicSession()
        if seconds > 0 {
            fade(from: outgoing, over: seconds)
        } else {
            outgoing.pause()
            outgoing.replaceCurrentItem(with: nil)
        }
    }

    /// Fades the song that was on out and the new one in, at equal power, so the loudness holds through the overlap.
    private func fade(from outgoing: AVPlayer, over seconds: Int) {
        let incoming = player
        let steps = seconds * 20
        fadeTask = Task { [weak self] in
            for step in 1...steps {
                guard !Task.isCancelled, let self else { return }
                let progress = Float(step) / Float(steps)
                incoming.volume = self.volumeLevel * sin(progress * .pi / 2)
                outgoing.volume = self.volumeLevel * cos(progress * .pi / 2)
                try? await Task.sleep(for: .milliseconds(50))
            }
            guard !Task.isCancelled, let self else { return }
            outgoing.pause()
            outgoing.replaceCurrentItem(with: nil)
            incoming.volume = self.volumeLevel
            self.fadeTask = nil
        }
    }

    /// Ends a crossfade at once: the last song stops, the new one plays at full volume.
    private func finishFade() {
        guard let fadeTask else { return }
        fadeTask.cancel()
        self.fadeTask = nil
        standby.pause()
        standby.replaceCurrentItem(with: nil)
        player.volume = volumeLevel
    }

    /// Drops the waiting song, and any song still fading out.
    private func clearUpNext() {
        finishFade()
        guard upNext != nil else { return }
        upNext = nil
        standby.replaceCurrentItem(with: nil)
    }

    /// The type of a file that plays as it is, from its container or extension. Nil for anything the server converts,
    /// which arrives as HLS and says so itself.
    static func mimeType(of item: BaseItemDto) -> String? {
        let fromPath = item.path.flatMap { path in
            path.split(separator: ".").last.map { String($0).lowercased() }
        }
        let container = (item.container?.split(separator: ",").first.map(String.init) ?? fromPath)?.lowercased()
        switch container {
        case "m4b", "m4a", "mp4", "aac": return "audio/mp4"
        case "mp3": return "audio/mpeg"
        case "flac": return "audio/flac"
        case "wav": return "audio/wav"
        default: return nil
        }
    }

    /// The file itself, as it's stored on the server.
    private func staticURL(itemID: String, playSession: String) -> URL? {
        guard ItemID.isPlain(itemID), let token = client.accessToken else { return nil }
        let base = client.configuration.url.appending(path: "Audio/\(itemID)/stream")
        var components = URLComponents(url: base, resolvingAgainstBaseURL: false)
        components?.queryItems = [
            URLQueryItem(name: "static", value: "true"),
            URLQueryItem(name: "DeviceId", value: client.configuration.deviceID),
            URLQueryItem(name: "PlaySessionId", value: playSession),
            URLQueryItem(name: "ApiKey", value: token),
        ]
        return components?.url
    }

    /// The universal audio address: the file itself when iOS plays its format, otherwise AAC over HLS.
    private func streamURL(itemID: String, playSession: String, converting: Bool) -> URL? {
        guard ItemID.isPlain(itemID), let token = client.accessToken else { return nil }
        let base = client.configuration.url.appending(path: "Audio/\(itemID)/universal")
        var components = URLComponents(url: base, resolvingAgainstBaseURL: false)
        components?.queryItems = [
            URLQueryItem(name: "UserId", value: userID),
            URLQueryItem(name: "DeviceId", value: client.configuration.deviceID),
            // Converting, no file container is accepted as it is, so the server sends AAC over HLS.
            URLQueryItem(
                name: "Container",
                value: converting ? "ts|aac" : "mp3,aac,m4a|aac,m4b|aac,m4a|alac,m4b|alac,flac,wav"),
            URLQueryItem(name: "TranscodingContainer", value: "ts"),
            URLQueryItem(name: "TranscodingProtocol", value: "hls"),
            URLQueryItem(name: "AudioCodec", value: "aac"),
            URLQueryItem(name: "MaxStreamingBitrate", value: "140000000"),
            URLQueryItem(name: "PlaySessionId", value: playSession),
            URLQueryItem(name: "EnableRedirection", value: "true"),
            URLQueryItem(name: "EnableRemoteMedia", value: "false"),
            URLQueryItem(name: "ApiKey", value: token),
        ]
        return components?.url
    }

    /// Runs music through the equaliser once the item's audio track is known. Books play as they are, and so does
    /// music while the equaliser is off: iOS can fall silent or crackle with filters on two players at once, which is
    /// how songs follow each other here, so they're only there when they're wanted.
    private func attachEqualiser(to item: AVPlayerItem, replacing: Bool = false) {
        guard kind == .music, Equaliser.shared.isOn else { return }
        let asset = item.asset
        Task { [weak self] in
            guard let track = try? await asset.loadTracks(withMediaType: .audio).first, let self,
                self.players.contains(where: { $0.currentItem === item }), Equaliser.shared.isOn,
                replacing || item.audioMix == nil, let made = Equaliser.audioMix(for: track)
            else { return }
            item.audioMix = made.mix
            self.filters = self.filters.filter { _, filter in
                self.players.contains { $0.currentItem === filter.item }
            }
            self.filters[ObjectIdentifier(item)] = Filter(
                item: item, processor: made.processor, isReplacement: replacing)
        }
    }

    /// Puts the equaliser on the songs loaded when it's turned on, and takes it off when it's turned off.
    private func watchEqualiser() {
        withObservationTracking {
            _ = Equaliser.shared.isOn
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                for item in self.players.compactMap(\.currentItem) {
                    if Equaliser.shared.isOn {
                        self.attachEqualiser(to: item)
                    } else {
                        self.removeEqualiser(from: item)
                    }
                }
                self.watchEqualiser()
            }
        }
    }

    private func removeEqualiser(from item: AVPlayerItem) {
        filters[ObjectIdentifier(item)] = nil
        if item.audioMix != nil { item.audioMix = nil }
    }

    /// Notices a song that moves on while its filters let nothing through. They're made again the first time; if that
    /// doesn't bring the sound back, the song plays without them.
    private func checkForSilence() {
        guard let item = player.currentItem, var filter = filters[ObjectIdentifier(item)] else { return }
        let isSilent = filter.watch.isSilent(
            at: position, buffersHeard: filter.processor.buffersHeard,
            isPlaying: isPlaying && !isSeeking && player.timeControlStatus == .playing)
        filters[ObjectIdentifier(item)] = filter
        guard isSilent else { return }
        Self.logger.error("Equaliser went silent; again: \(filter.isReplacement, privacy: .public)")
        removeEqualiser(from: item)
        if !filter.isReplacement { attachEqualiser(to: item, replacing: true) }
    }

    private func watchEnd(of item: AVPlayerItem) {
        if let endWatch { NotificationCenter.default.removeObserver(endWatch) }
        endWatch = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.itemEnded() }
        }
    }

    /// The stream didn't get going, or stopped coming. The server may have to be found again first, as after leaving
    /// home; then the item is loaded again.
    private func streamTimedOut() {
        guard recovery == nil, current != nil, let stalled = player.currentItem else { return }
        Self.logger.error("Audio stream stalled; converting: \(self.isConverting, privacy: .public)")
        let isOnDevice = (stalled.asset as? AVURLAsset)?.url.isFileURL == true
        guard let findServer, !movedSinceLoad, !isOnDevice else { return tryAgain() }
        isBuffering = true
        recovery = Task { [weak self] in
            await findServer()
            guard let self, !Task.isCancelled, self.player.currentItem === stalled else { return }
            self.recovery = nil
            // The stream may have picked up by itself.
            if !self.movedSinceLoad, stalled.error == nil, self.player.timeControlStatus == .playing { return }
            self.tryAgain()
        }
    }

    /// Loads the item again where it was: the same way from a server that has moved, otherwise converted by the
    /// server. When even that didn't play, the failure shows.
    private func tryAgain() {
        if movedSinceLoad || !isConverting {
            load(index: index, at: position, autoplay: isPlaying, converting: movedSinceLoad ? isConverting : true)
            return
        }
        player.pause()
        isPlaying = false
        isBuffering = false
        failure = .streamFailed
    }

    private func itemEnded() {
        endReport(at: duration)
        if kind == .audiobook, sleepsAtChapterEnd, hasNext {
            // The chapter ended with its part: the next one waits, paused, for the next listen.
            sleepsAtChapterEnd = false
            load(index: index + 1, at: .zero, autoplay: false)
            savePlace()
        } else if kind == .music, repeatMode == .one {
            load(index: index, at: .zero, autoplay: true)
        } else if upNextIsCurrent, upNext?.item.status == .readyToPlay {
            // Ready and waiting: the next song starts with no gap.
            promote(fadingOver: 0)
        } else if hasNext {
            load(index: index + 1, at: .zero, autoplay: true)
        } else if kind == .music, repeatMode == .all {
            load(index: 0, at: .zero, autoplay: true)
        } else {
            hasEnded = true
            isPlaying = false
            isBuffering = false
            position = duration
            updateNowPlaying()
            if kind == .audiobook {
                setSleepTimer(minutes: nil)
                // Heard to the end: the next listen starts from the beginning.
                if let bookID { BookPositions.remove(bookID) }
                journal.save()
            }
        }
    }

    /// Counts the current song as listened to once enough of it has played.
    private func countListen() {
        guard kind == .music, !listenCounted, isPlaying, let id = current?.id, duration > .zero,
            position >= min(.seconds(30), duration / 2)
        else { return }
        listenCounted = true
        onListen?(id)
    }

    /// Every half second: the position, the state, progress reports and the chapter sleep timer.
    private func tick() {
        guard player.currentItem != nil, pendingStart == nil, !hasEnded else { return }
        let seconds = player.currentTime().seconds
        // Until a jump lands the player's clock shows where it was, which would move the slider back.
        if !isSeeking {
            switch PlayerReading.of(
                seconds, isReady: player.currentItem?.status == .readyToPlay && player.currentItem?.error == nil,
                after: position)
            {
            case .moved(let place): position = place
            case .unknown: break
            case .lost where hasFoundPlace: position = .zero
            case .lost:
                // Nothing here moved it: the player lost its place, as when its stream was dropped during a pause.
                Self.logger.error("The player went back to the start by itself; going back to where it was")
                hasFoundPlace = true
                let place = position
                Task { await seek(to: place) }
                return
            }
        }
        countListen()
        if kind == .music {
            prepareUpNext()
            if crossfadeIfDue() { return }
        }
        if !isPlaying || abs(seconds - lastSeconds) > 0.1 {
            lastMovement = .now
            lastSeconds = seconds
        }
        updateDiagnostics()
        // Playing, yet not moving for twelve seconds: the stream has stalled.
        if isPlaying, ContinuousClock.now - lastMovement > .seconds(12) {
            lastMovement = .now
            streamTimedOut()
            return
        }
        if let itemDuration = player.currentItem?.duration.seconds, itemDuration.isFinite, itemDuration > 0,
            duration == .zero
        {
            duration = .milliseconds(Int64(itemDuration * 1000))
        }
        isBuffering = player.timeControlStatus == .waitingToPlayAtSpecifiedRate
        if let error = player.currentItem?.error, failure == nil, recovery == nil {
            Self.logger.error("Audio failed: \(error.localizedDescription, privacy: .private)")
            streamTimedOut()
            return
        }
        checkForSilence()
        if isPlaying, player.timeControlStatus == .paused, !isSeeking, activation == nil { watchPause() }
        if let chapter = currentChapter, chapter.id != lastChapterID {
            if sleepsAtChapterEnd, lastChapterID != nil {
                sleepsAtChapterEnd = false
                pause()
            }
            lastChapterID = chapter.id
            updateNowPlaying()
        }
        if isPlaying, !isBuffering, !isSeeking, let bookID, let bookPlace { journal.heard(bookID, at: bookPlace) }
        keepClockRight()
        report(force: false)
    }

    /// The player stopped though nothing here asked it to, as when headphones pause it themselves. If it stays that
    /// way, that's a pause like any other. Not at once: a call says so a moment later, and it's carried on after.
    private func watchPause() {
        guard pauseWatch == nil, let item = player.currentItem else { return }
        pauseWatch = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1500))
            guard let self else { return }
            self.pauseWatch = nil
            guard self.isPlaying, self.player.currentItem === item, item.error == nil,
                self.player.timeControlStatus == .paused, self.pendingStart == nil, self.recovery == nil,
                !self.hasEnded, !self.isSeeking, self.activation == nil
            else { return }
            self.pause()
        }
    }

    private func updateDiagnostics() {
        guard let item = player.currentItem else { return diagnostics = "" }
        let status =
            switch item.status {
            case .readyToPlay: "ready"
            case .failed: "failed"
            default: "loading"
            }
        let control =
            switch player.timeControlStatus {
            case .playing: "playing"
            case .paused: "paused"
            default: "waiting(\(player.reasonForWaitingToPlay?.rawValue ?? "-"))"
            }
        let buffered = item.loadedTimeRanges.last.map { Self.wholeSeconds(CMTimeRangeGetEnd($0.timeRangeValue)) } ?? 0
        let seekable = item.seekableTimeRanges.last.map { Self.wholeSeconds(CMTimeRangeGetEnd($0.timeRangeValue)) } ?? 0
        let http = item.errorLog()?.events.last.map { "http \($0.errorStatusCode) \($0.errorComment ?? "")" } ?? ""
        let error = (item.error as NSError?).map { "err \($0.domain) \($0.code)" } ?? ""
        diagnostics = [
            isConverting ? "converted" : "direct", status, control, "buf \(buffered)s", "seek ≤\(seekable)s", http, error,
        ].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// The whole seconds in `time`, or 0 when it has no number, as the end of a stream whose length isn't known yet.
    nonisolated static func wholeSeconds(_ time: CMTime) -> Int {
        let seconds = time.seconds
        return seconds.isFinite ? Int(seconds) : 0
    }

    /// Saves the place in the book playing, and its listening history, on the device.
    private func savePlace() {
        journal.save()
        guard kind == .audiobook, let bookID, let itemID = current?.id, pendingStart == nil, !isFindingPlace,
            !hasEnded
        else { return }
        BookPositions.save(
            .init(itemID: itemID, ticks: Ticks.from(position), saved: .now, heard: pausedAt ?? .now), for: bookID)
    }

    private func report(force: Bool) {
        guard let reporter, force || ContinuousClock.now - lastReport >= .seconds(10) else { return }
        lastReport = .now
        savePlace()
        saveMusicSession()
        let at = position
        let paused = !isPlaying
        Task { await reporter.progress(at: at, isPaused: paused) }
    }

    /// The parts with the server's latest place in each, in one request, or nil when it doesn't answer within four
    /// seconds, so a slow server never holds a book back for long.
    private func latestPlace(of parts: [BaseItemDto]) async -> [BaseItemDto]? {
        let ids = parts.compactMap(\.id).filter(ItemID.isPlain)
        guard !ids.isEmpty else { return nil }
        let client = client
        var parameters = Paths.GetItemsParameters(userID: userID)
        parameters.ids = ids
        parameters.enableUserData = true
        parameters.enableImages = false
        let request = Paths.getItems(parameters: parameters)
        let fresh = await withTaskGroup(of: [BaseItemDto]?.self) { group in
            group.addTask { try? await client.send(request).value.items }
            group.addTask {
                try? await Task.sleep(for: .seconds(4))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
        guard let fresh else { return nil }
        var places: [String: UserItemDataDto] = [:]
        for item in fresh {
            if let id = item.id, let data = item.userData { places[id] = data }
        }
        return parts.map { part in
            var part = part
            if let id = part.id, let data = places[id] { part.userData = data }
            return part
        }
    }

    func details(of parts: [BaseItemDto]) async -> [BaseItemDto] {
        let client = client
        let userID = userID
        // Answers go by the part's ID, not its place in the book, as in ``LibraryRepository/bookPlaylists()``, where an
        // optimised build gave every task the first place. Here that would put another part's audio first.
        return await withTaskGroup(of: BaseItemDto?.self) { group in
            var answered: [String: BaseItemDto] = [:]
            var asked = 0
            for id in parts.compactMap(\.id) where ItemID.isPlain(id) {
                // Four at a time, so a book in many parts leaves room for its own stream.
                if asked >= 4, let item = await group.next() ?? nil, let done = item.id { answered[done] = item }
                if Task.isCancelled { break }
                asked += 1
                group.addTask { try? await client.send(Paths.getItem(itemID: id, userID: userID)).value }
            }
            for await item in group {
                if let item, let done = item.id { answered[done] = item }
            }
            return parts.map { part in
                guard let id = part.id else { return part }
                return answered[id] ?? savedDetails?(id) ?? part
            }
        }
    }

    /// A book's chapters: those marked inside each part, or each part as one chapter when it has none.
    public static func chapters(of parts: [BaseItemDto]) -> [AudioChapter] {
        var chapters: [AudioChapter] = []
        for (part, item) in parts.enumerated() {
            let marked = (item.chapters ?? []).sorted { ($0.startPositionTicks ?? 0) < ($1.startPositionTicks ?? 0) }
            if marked.count > 1 || (marked.count == 1 && parts.count == 1) {
                for chapter in marked {
                    chapters.append(
                        AudioChapter(
                            id: chapters.count, part: part, start: Ticks.duration(chapter.startPositionTicks ?? 0),
                            title: chapter.name))
                }
            } else {
                chapters.append(
                    AudioChapter(
                        id: chapters.count, part: part, start: .zero,
                        title: item.name))
            }
        }
        return chapters
    }

    // MARK: - Details from the server

    /// Reads the item that has just started afresh, for its quality and in case its name, artists or cover have
    /// changed on the server since the list it was played from was loaded.
    private func loadDetails(of itemID: String, converting: Bool) {
        quality = nil
        fetchDetails(of: itemID, converting: converting)
    }

    /// Reads the current item again, as when the app comes back to the screen.
    private func refreshDetails() {
        guard let id = current?.id else { return }
        fetchDetails(of: id, converting: isConverting)
    }

    private func fetchDetails(of itemID: String, converting: Bool) {
        let client = client
        let userID = userID
        Task { [weak self] in
            guard let item = try? await client.send(Paths.getItem(itemID: itemID, userID: userID)).value,
                let self, self.current?.id == itemID
            else { return }
            self.quality = Self.quality(of: item, converting: converting || self.isConverting)
            self.take(item)
        }
    }

    /// Puts the server's latest details of an item in the queue in place of the ones it was queued with, and shows
    /// them wherever it's playing.
    func take(_ item: BaseItemDto) {
        guard let id = item.id else { return }
        for place in queue.indices where queue[place].id == id { queue[place] = item }
        if let places = unshuffled?.indices {
            for place in places where unshuffled?[place].id == id { unshuffled?[place] = item }
        }
        guard current?.id == id else { return }
        updateNowPlaying()
        loadArtwork(for: item)
    }

    static func quality(of item: BaseItemDto, converting: Bool) -> AudioQuality? {
        let source = item.mediaSources?.first
        let stream = source?.mediaStreams?.first { $0.type == .audio }
        guard let codec = (stream?.codec ?? source?.container)?.uppercased() else { return nil }
        if converting {
            return AudioQuality(codec: "AAC", bitrate: nil, sampleRate: nil, bitDepth: nil, isOriginal: false)
        }
        let named = codec == "MP4A" ? "AAC" : codec
        return AudioQuality(
            codec: named, bitrate: stream?.bitRate ?? source?.bitrate, sampleRate: stream?.sampleRate,
            bitDepth: stream?.bitDepth, isOriginal: true)
    }

    // MARK: - Music between launches

    private struct MusicSession: Codable {
        var ids: [String]
        var original: [String]?
        var index: Int
        var ticks: Int
        var repeatMode: AudioRepeat
    }

    private var sessionKey: String { "uk.aragan.fakeflix.audio.musicSession.\(userID)" }

    /// Saves the music queue, so it comes back after the app closes.
    private func saveMusicSession() {
        guard kind == .music, !queue.isEmpty else { return }
        let session = MusicSession(
            ids: queue.compactMap(\.id), original: unshuffled?.compactMap(\.id), index: index,
            ticks: Ticks.from(position), repeatMode: repeatMode)
        if let data = try? JSONEncoder().encode(session) {
            UserDefaults.standard.set(data, forKey: sessionKey)
        }
    }

    /// Brings back the music queue from last time, paused where it was, if nothing is playing.
    public func restoreMusicSession() async {
        guard !isActive, let data = UserDefaults.standard.data(forKey: sessionKey),
            let session = try? JSONDecoder().decode(MusicSession.self, from: data), !session.ids.isEmpty
        else { return }
        let wanted = Array(Set(session.ids + (session.original ?? []))).filter(ItemID.isPlain)
        var byID: [String: BaseItemDto] = [:]
        // A long queue goes in several requests: the IDs travel in the address, which servers limit in length.
        for start in stride(from: 0, to: wanted.count, by: 100) {
            var parameters = Paths.GetItemsParameters(userID: userID)
            parameters.ids = Array(wanted[start..<min(start + 100, wanted.count)])
            parameters.fields = [.primaryImageAspectRatio, .sortName]
            parameters.enableUserData = true
            guard let found = try? await client.send(Paths.getItems(parameters: parameters)).value.items else {
                // With no connection, a queue that's all on the device still comes back.
                byID = [:]
                for id in wanted { byID[id] = savedDetails?(id) }
                guard byID.count == wanted.count else { return }
                break
            }
            for item in found {
                if let id = item.id { byID[id] = item }
            }
        }
        guard !isActive else { return }
        let songs = session.ids.compactMap { byID[$0] }
        guard !songs.isEmpty else { return }
        // Songs gone from the library since then move the place up.
        let place = Self.place(session.index, in: session.ids, keeping: { byID[$0] != nil })
        kind = .music
        queue = songs
        index = min(place.index, songs.count - 1)
        unshuffled = session.original.map { $0.compactMap { byID[$0] } }
        isShuffled = unshuffled != nil
        repeatMode = session.repeatMode
        position = place.isKept ? Ticks.duration(session.ticks) : .zero
        duration = Self.runTime(of: songs[index])
        isPlaying = false
    }

    /// Where the song at `index` of `ids` is once only the IDs `kept` allows are left, and whether it's among them.
    static func place(_ index: Int, in ids: [String], keeping kept: (String) -> Bool) -> (index: Int, isKept: Bool) {
        guard ids.indices.contains(index) else { return (0, false) }
        return (ids[..<index].filter(kept).count, kept(ids[index]))
    }

    static func runTime(of item: BaseItemDto?) -> Duration {
        Ticks.duration(item?.runTimeTicks ?? 0)
    }

    /// Takes the device's audio, and returns whether it's ours. Just after a call it can take a moment.
    private func activateSession() async -> Bool {
        #if canImport(UIKit)
            let mode: AVAudioSession.Mode = kind == .audiobook ? .spokenAudio : .default
            for attempt in 0..<3 {
                if attempt > 0 { try? await Task.sleep(for: .milliseconds(400)) }
                if Task.isCancelled { return false }
                let isActive = await PlaybackAudioSession.onSessionQueue {
                    let logger = Logger(serafinCategory: "audio")
                    let session = AVAudioSession.sharedInstance()
                    // Only when it's different: setting it again can move the sound to another output mid-song.
                    if session.category != .playback || session.mode != mode
                        || session.routeSharingPolicy != .longFormAudio
                        || session.categoryOptions.contains(.mixWithOthers)
                    {
                        do {
                            try session.setCategory(.playback, mode: mode, policy: .longFormAudio)
                        } catch {
                            logger.error(
                                "Could not set the audio category: \(error.localizedDescription, privacy: .public)")
                        }
                    }
                    do {
                        try session.setActive(true)
                        return true
                    } catch {
                        logger.error(
                            "Could not start the audio session: \(error.localizedDescription, privacy: .public)")
                        return false
                    }
                }
                guard isActive else { continue }
                Self.becomeActive(nowPlayingSession())
                return true
            }
            return false
        #else
            return true
        #endif
    }

    // MARK: - Now Playing

    /// Loads an item's cover for Now Playing, unless it's here already, as between two songs of one album. A cover
    /// that doesn't come is asked for a few more times, since a car often starts out on a poor connection. `again`
    /// gives up on a request already made, as when the server has moved.
    private func loadArtwork(for item: BaseItemDto, again: Bool = false) {
        #if canImport(UIKit)
            let wanted = [current, upNext.flatMap { queue[safe: $0.index] }].compactMap { $0.flatMap(Self.coverID) }
            forgetCovers(except: Set(wanted))
            guard let id = Self.coverID(item) else { return }
            if let cover = covers[id] {
                makeTallCover(from: cover, id: id)
                return
            }
            if again { coverTasks.removeValue(forKey: id)?.cancel() }
            guard coverTasks[id] == nil else { return }
            // A book's cover keeps its own shape; a song's is squared, since the car shows others with bars beside them.
            let isSquare = kind == .music
            coverTasks[id] = Task { [weak self] in
                for wait in [0, 2, 8, 30, 60] {
                    if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
                    guard !Task.isCancelled, let artwork = self?.artwork else { break }
                    let data = try? await artwork.data(.poster, of: item, width: Artwork.nowPlayingPixels, scale: 1)
                    guard let data, let image = await Self.cover(from: data, id: id, square: isSquare) else { continue }
                    guard !Task.isCancelled, let self else { return }
                    self.covers[id] = Self.artwork(of: image)
                    self.coverTasks[id] = nil
                    self.updateNowPlaying()
                    if let cover = self.covers[id] { self.makeTallCover(from: cover, id: id) }
                    return
                }
                if !Task.isCancelled { self?.coverTasks[id] = nil }
            }
        #endif
    }

    #if canImport(UIKit)
        /// Has a cover made into the picture that fills the Lock Screen from edge to edge, and shows it there.
        /// Until it's ready, a moment later, and on a device whose Lock Screen has no such picture, the plain one shows.
        private func makeTallCover(from cover: MPMediaItemArtwork, id: String) {
            guard tallCovers[id] == nil, tallCoverTasks[id] == nil,
                MPNowPlayingInfoCenter.supportedAnimatedArtworkKeys.contains(MPNowPlayingInfoProperty3x4AnimatedArtwork),
                let image = cover.image(at: cover.bounds.size)?.cgImage
            else { return }
            tallCoverTasks[id] = Task { [weak self] in
                let picture = await TallCovers.picture(of: image)
                // Forgotten meanwhile, when the queue moved on.
                guard let self, self.tallCoverTasks[id] != nil else { return }
                self.tallCoverTasks[id] = nil
                guard let picture else { return }
                self.tallCovers[id] = Self.tallArtwork(of: picture, id: id)
                self.updateNowPlaying()
            }
        }

        /// The tall picture for the Lock Screen, with a video in which nothing moves, since iOS wants one. The system
        /// asks for both on a queue of its own, so they're set up outside the main actor.
        nonisolated private static func tallArtwork(of picture: CGImage, id: String) -> MPMediaItemAnimatedArtwork {
            let still = UIImage(cgImage: picture)
            return MPMediaItemAnimatedArtwork(
                artworkID: TallCovers.fileName(id), previewImageRequestHandler: { _ in still },
                videoAssetFileURLRequestHandler: { _ in await TallCovers.shared.video(of: picture, id: id) })
        }
    #endif

    /// Lets go of every cover, loaded or on its way, but the ones in `kept`.
    private func forgetCovers(except kept: Set<String>) {
        #if canImport(UIKit)
            covers = covers.filter { kept.contains($0.key) }
            for (id, task) in coverTasks where !kept.contains(id) {
                task.cancel()
                coverTasks[id] = nil
            }
            tallCovers = tallCovers.filter { kept.contains($0.key) }
            tallCoverTasks = tallCoverTasks.filter { kept.contains($0.key) }
        #endif
    }

    /// Tells Now Playing what's on and where it is, on the Lock Screen, in Control Center and in the car.
    ///
    /// The engine sets the clock itself. The system can read it from a player instead, but songs here take turns on
    /// two players, and it can lose the time and length when they swap, which leaves dashes and an empty bar.
    private func updateNowPlaying() {
        #if canImport(UIKit)
            guard isActive, nowPlaying != nil || player.currentItem != nil else { return }
            configureCommands()
            guard var info = nowPlayingDetails(at: index) else { return }
            let clock = clockNow()
            info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = clock.seconds
            info[MPNowPlayingInfoPropertyPlaybackRate] = Double(clock.rate)
            if clock.length > 0 { info[MPMediaItemPropertyPlaybackDuration] = clock.length }
            published = clock
            nowPlayingSession().nowPlayingInfoCenter.nowPlayingInfo = info
        #endif
    }

    /// Sets the Lock Screen's clock again when it no longer agrees with the player, as when a stream starts or stops
    /// to wait. In between, the system moves it along by itself.
    private func keepClockRight() {
        #if canImport(UIKit)
            if published?.agrees(with: clockNow()) != true { updateNowPlaying() }
        #endif
    }

    /// The clock as it should be on the Lock Screen. It stands still while the player waits for the stream.
    private func clockNow() -> PublishedClock {
        let isMoving = isPlaying && pendingStart == nil && activation == nil && player.timeControlStatus == .playing
        return PublishedClock(
            itemID: current?.id, seconds: Self.seconds(position), length: Self.seconds(duration),
            rate: isMoving ? player.rate : 0, at: .now)
    }

    private static func seconds(_ duration: Duration) -> Double {
        Double(Ticks.from(duration)) / Double(Ticks.perSecond)
    }

    #if canImport(UIKit)
        /// What the Lock Screen was last told.
        var lockScreenInfo: [String: Any]? { nowPlaying?.nowPlayingInfoCenter.nowPlayingInfo }

        /// What Now Playing shows for the queue's item at `place`, all but its clock.
        private func nowPlayingDetails(at place: Int) -> [String: Any]? {
            guard let item = queue[safe: place] else { return nil }
            var info: [String: Any] = [
                MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
                MPNowPlayingInfoPropertyIsLiveStream: false,
                MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
            ]
            // What tells one item from the next, so a new song is never taken for a change to the last one.
            if let id = item.id {
                info[MPNowPlayingInfoPropertyExternalContentIdentifier] = id
                if let number = UInt64(id.filter { $0 != "-" }.prefix(16), radix: 16) {
                    info[MPMediaItemPropertyPersistentID] = NSNumber(value: number)
                }
            }
            switch kind {
            case .music:
                info[MPMediaItemPropertyTitle] = item.name ?? ""
                info[MPMediaItemPropertyArtist] = Self.artists(of: item)
                info[MPMediaItemPropertyAlbumTitle] = item.album ?? ""
                info[MPNowPlayingInfoPropertyPlaybackQueueIndex] = place
                info[MPNowPlayingInfoPropertyPlaybackQueueCount] = queue.count
            case .audiobook:
                info[MPMediaItemPropertyTitle] = currentChapter?.title ?? bookTitle ?? item.name ?? ""
                info[MPMediaItemPropertyArtist] = bookAuthor ?? ""
                info[MPMediaItemPropertyAlbumTitle] = bookTitle ?? ""
                info[MPNowPlayingInfoPropertyDefaultPlaybackRate] = Double(rate)
                if let chapter = currentChapter, let number = chapters.firstIndex(of: chapter) {
                    info[MPNowPlayingInfoPropertyChapterNumber] = number
                    info[MPNowPlayingInfoPropertyChapterCount] = chapters.count
                }
            }
            info[MPMediaItemPropertyArtwork] = Self.coverID(item).flatMap { covers[$0] }
            if let id = Self.coverID(item), let tall = tallCovers[id] {
                info[MPNowPlayingInfoProperty3x4AnimatedArtwork] = tall
            }
            return info
        }
    #endif

    /// Who sings a song: everyone the song itself names, or else its album's artist. A song on a compilation has its
    /// own artists rather than "Various Artists".
    public nonisolated static func artists(of song: BaseItemDto) -> String {
        let names = (song.artists ?? []).filter { !$0.isEmpty }
        return names.isEmpty ? song.albumArtist ?? "" : names.joined(separator: ", ")
    }

    private static func coverID(_ item: BaseItemDto) -> String? {
        Artwork.pictureID(.poster, of: item)
    }

    #if canImport(UIKit)
        /// The Lock Screen's artwork. The system asks it for images on a queue of its own, so it's made outside the
        /// main actor: a handler made on the main actor would trap when called from there.
        nonisolated private static func artwork(of image: UIImage) -> MPMediaItemArtwork {
            MPMediaItemArtwork(boundsSize: image.size) { _ in image }
        }

        /// The picture in `data`, known by `id`, away from the main actor. When `square`, a picture of another shape
        /// loses any plain bars around its cover, then what's still outside a square in its middle, which the car
        /// would otherwise show with bars beside it.
        nonisolated private static func cover(from data: Data, id: String, square: Bool) async -> UIImage? {
            await Task.detached(priority: .userInitiated) {
                guard var image = UIImage(data: data) else { return nil }
                // Only a picture that's stored upright: its bars are looked for in the file's own pixels.
                if square, image.imageOrientation == .up, let whole = image.cgImage,
                    let trimmed = CoverTrim.trimmed(whole, id: id)
                {
                    image = UIImage(cgImage: trimmed)
                }
                let side = min(image.size.width, image.size.height)
                guard side > 0 else { return nil }
                var size = image.size
                if square, max(size.width, size.height) > side * 1.01 { size = CGSize(width: side, height: side) }
                // Always drawn afresh, as a plain picture no larger than was asked for, whatever kind of file it came
                // from: the Lock Screen can show a small copy of a file and still leave its large cover empty.
                let scale = min(Artwork.nowPlayingPixels / max(size.width, size.height), 1)
                let format = UIGraphicsImageRendererFormat()
                format.scale = 1
                format.opaque = true
                format.preferredRange = .standard
                let canvas = CGSize(
                    width: max((size.width * scale).rounded(), 1), height: max((size.height * scale).rounded(), 1))
                let drawn = CGSize(width: image.size.width * scale, height: image.size.height * scale)
                let picture = image
                return UIGraphicsImageRenderer(size: canvas, format: format).image { _ in
                    picture.draw(
                        in: CGRect(
                            x: (canvas.width - drawn.width) / 2, y: (canvas.height - drawn.height) / 2,
                            width: drawn.width, height: drawn.height))
                }
            }.value
        }

        /// Makes the session the one the Lock Screen shows. Its completion runs on a system queue, so it's set up
        /// outside the main actor.
        nonisolated private static func becomeActive(_ session: MPNowPlayingSession) {
            session.becomeActiveIfPossible { _ in }
        }

        private func nowPlayingSession() -> MPNowPlayingSession {
            if let nowPlaying { return nowPlaying }
            // Both players, for good: one that plays outside the session has the system show that one instead.
            let session = MPNowPlayingSession(players: players)
            session.automaticallyPublishesNowPlayingInfo = false
            let commands = session.remoteCommandCenter
            commands.playCommand.addTarget { @Sendable [weak self] _ in
                Task { @MainActor in self?.play() }
                return .success
            }
            commands.pauseCommand.addTarget { @Sendable [weak self] _ in
                Task { @MainActor in self?.pause() }
                return .success
            }
            commands.togglePlayPauseCommand.addTarget { @Sendable [weak self] _ in
                Task { @MainActor in self?.togglePlayPause() }
                return .success
            }
            commands.nextTrackCommand.addTarget { @Sendable [weak self] _ in
                Task { @MainActor in self?.next() }
                return .success
            }
            commands.previousTrackCommand.addTarget { @Sendable [weak self] _ in
                Task { @MainActor in self?.previous() }
                return .success
            }
            commands.skipForwardCommand.preferredIntervals = [NSNumber(value: BookPreferences.skipForwardSeconds)]
            commands.skipForwardCommand.addTarget { @Sendable [weak self] _ in
                Task { @MainActor in await self?.skip(by: AudioEngine.skipForward) }
                return .success
            }
            commands.skipBackwardCommand.preferredIntervals = [NSNumber(value: BookPreferences.skipBackSeconds)]
            commands.skipBackwardCommand.addTarget { @Sendable [weak self] _ in
                Task { @MainActor in await self?.skip(by: .zero - AudioEngine.skipBack) }
                return .success
            }
            commands.changePlaybackPositionCommand.addTarget { @Sendable [weak self] event in
                guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
                let target = Duration.milliseconds(Int64(event.positionTime * 1000))
                Task { @MainActor in await self?.seek(to: target) }
                return .success
            }
            commands.changePlaybackRateCommand.supportedPlaybackRates = Self.rates.map { NSNumber(value: $0) }
            commands.changePlaybackRateCommand.addTarget { @Sendable [weak self] event in
                guard let event = event as? MPChangePlaybackRateCommandEvent else { return .commandFailed }
                let rate = event.playbackRate
                Task { @MainActor in self?.setRate(rate) }
                return .success
            }
            commands.changeShuffleModeCommand.addTarget { @Sendable [weak self] event in
                guard let event = event as? MPChangeShuffleModeCommandEvent else { return .commandFailed }
                let isOn = event.shuffleType != .off
                Task { @MainActor in self?.setShuffled(isOn) }
                return .success
            }
            commands.changeRepeatModeCommand.addTarget { @Sendable [weak self] event in
                guard let event = event as? MPChangeRepeatModeCommandEvent else { return .commandFailed }
                let mode: AudioRepeat =
                    switch event.repeatType {
                    case .one: .one
                    case .all: .all
                    default: .off
                    }
                Task { @MainActor in self?.setRepeat(mode) }
                return .success
            }
            commands.likeCommand.addTarget { @Sendable [weak self] _ in
                Task { @MainActor in
                    guard let self, self.kind == .music, let song = self.current else { return }
                    self.toggleFavourite?(song)
                    self.favouritesChanged()
                }
                return .success
            }
            nowPlaying = session
            return session
        }

        private func configureCommands() {
            let commands = nowPlayingSession().remoteCommandCenter
            let isBook = kind == .audiobook
            commands.nextTrackCommand.isEnabled = !isBook && canGoNext
            commands.previousTrackCommand.isEnabled = !isBook
            commands.skipForwardCommand.isEnabled = isBook
            commands.skipBackwardCommand.isEnabled = isBook
            // Settings may have changed the skip lengths since the last book.
            commands.skipForwardCommand.preferredIntervals = [NSNumber(value: BookPreferences.skipForwardSeconds)]
            commands.skipBackwardCommand.preferredIntervals = [NSNumber(value: BookPreferences.skipBackSeconds)]
            commands.changePlaybackRateCommand.isEnabled = isBook
            commands.changePlaybackRateCommand.supportedPlaybackRates = Self.rates.map { NSNumber(value: $0) }
            // Shown as on or off, wherever they were changed.
            commands.changeShuffleModeCommand.isEnabled = !isBook
            commands.changeShuffleModeCommand.currentShuffleType = isShuffled ? .items : .off
            commands.changeRepeatModeCommand.isEnabled = !isBook
            commands.changeRepeatModeCommand.currentRepeatType =
                switch repeatMode {
                case .off: .off
                case .all: .all
                case .one: .one
                }
            commands.likeCommand.isEnabled = !isBook && toggleFavourite != nil
            commands.likeCommand.localizedTitle = favouriteTitle
            commands.likeCommand.isActive = current.flatMap { isFavourite?($0) } ?? false
        }
    #endif

    /// Shows whether the song is a favourite after that has changed anywhere in the app.
    public func favouritesChanged() {
        updateNowPlaying()
    }
}

/// Where the Lock Screen's clock was set, and how fast it has moved since.
struct PublishedClock {
    let itemID: String?
    let seconds: Double
    let length: Double
    let rate: Float
    let at: ContinuousClock.Instant

    /// Whether this clock, left to run, shows what `now` says, to within a second.
    func agrees(with now: PublishedClock) -> Bool {
        guard itemID == now.itemID, rate == now.rate, abs(length - now.length) < 0.5 else { return false }
        let elapsed = (now.at - at) / .seconds(1)
        return abs(seconds + elapsed * Double(rate) - now.seconds) < 1
    }
}

/// What the player's clock says about where a song is.
enum PlayerReading: Equatable {
    case moved(Duration)
    /// Nothing to go by. A stream that has failed or isn't ready reads as zero, which isn't where the listener is.
    case unknown
    /// Back at the start, though nobody asked for that.
    case lost

    static func of(_ seconds: Double, isReady: Bool, after last: Duration) -> PlayerReading {
        guard isReady, seconds.isFinite, seconds >= 0 else { return .unknown }
        if last > .seconds(3), seconds < 1 { return .lost }
        return .moved(.milliseconds(Int64(seconds * 1000)))
    }
}

/// Notices when a song moves on for four seconds while nothing is heard of it.
struct SilenceWatch {
    private var buffersHeard = -1
    private var since: Duration?

    mutating func isSilent(at position: Duration, buffersHeard heard: Int, isPlaying: Bool) -> Bool {
        guard isPlaying, heard == buffersHeard, let since, position >= since else {
            buffersHeard = heard
            since = isPlaying ? position : nil
            return false
        }
        return position - since >= .seconds(4)
    }
}

/// Tells the server where one item's playback is, one report at a time and in order, so a progress report can't
/// land after the stop.
actor AudioReporter {
    private var client: JellyfinClient
    private let itemID: String
    private let playSession: String
    private var last: Task<Void, Never>?
    private var hasStopped = false
    private static let logger = Logger(serafinCategory: "audio")

    init(client: JellyfinClient, itemID: String, playSession: String) {
        self.client = client
        self.itemID = itemID
        self.playSession = playSession
    }

    /// Reports through `client` from now on, as when the server moved to another address.
    func move(to client: JellyfinClient) {
        self.client = client
    }

    func start(at position: Duration, isPaused: Bool) async {
        let state = state(at: position, isPaused: isPaused)
        await send { [client] in try await client.send(Paths.reportPlaybackStart(state)) }
    }

    func progress(at position: Duration, isPaused: Bool) async {
        guard !hasStopped else { return }
        let state = state(at: position, isPaused: isPaused)
        await send { [client] in try await client.send(Paths.reportPlaybackProgress(state)) }
    }

    func stop(at position: Duration) async {
        guard !hasStopped else { return }
        hasStopped = true
        let info = PlaybackStopInfo(
            itemID: itemID, playSessionID: playSession, positionTicks: Ticks.from(position))
        await send { [client] in try await client.send(Paths.reportPlaybackStopped(info)) }
    }

    private func state(at position: Duration, isPaused: Bool) -> PlaybackStateInfo {
        PlaybackStateInfo(
            canSeek: true, isPaused: isPaused, itemID: itemID, playMethod: .directPlay,
            playSessionID: playSession, positionTicks: Ticks.from(position))
    }

    private func send(_ work: @escaping @Sendable () async throws -> Void) async {
        let previous = last
        let task = Task {
            await previous?.value
            do {
                try await work()
            } catch {
                Self.logger.error("Audio report failed: \(error.localizedDescription, privacy: .public)")
            }
        }
        last = task
        await task.value
    }
}

extension Array {
    fileprivate subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
