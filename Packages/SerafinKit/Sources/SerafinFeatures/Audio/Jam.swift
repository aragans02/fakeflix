import Foundation
import JellyfinAPI
import Observation
import SerafinCore
import SerafinDesign
import SerafinPlayback
import os

// The Jam controls the audio screens' player, which is iOS-only; the package's macOS build, for tests, leaves it out.
#if os(iOS)

    /// A Jam: guests open a link in their browser and control the music on this device, much like Spotify's.
    ///
    /// The app keeps a connection open to the Jam service beside the server, tells it what's playing and carries out
    /// what guests ask for. The music, the queue and the library stay the app's own. Losing the connection, as when
    /// changing network, doesn't end the Jam: the app comes back to it with the same link.
    @Observable @MainActor final class Jam {
        enum State: Equatable {
            case off
            case starting
            case on
            /// It couldn't start, and why.
            case failed(JamProblem)
        }

        static let shared = Jam()

        private(set) var state = State.off
        /// The link guests open, while the Jam is on.
        private(set) var link: URL?
        /// Who's in it now.
        private(set) var guests: [JamGuest] = []
        /// Whether the service can be reached at the moment. A Jam stays on through a short loss.
        private(set) var isConnected = false
        /// Whether guests on other networks can open the link.
        private(set) var worksAnywhere = true

        /// Whether a Jam is on, connected or coming back.
        var isOn: Bool { state == .on }

        private static let logger = Logger(serafinCategory: "jam")
        @ObservationIgnored private weak var session: AppSession?
        @ObservationIgnored private weak var favourites: MusicFavourites?
        @ObservationIgnored private var account: SessionKey?
        @ObservationIgnored private var home = MusicHomeModel()
        @ObservationIgnored private var viewID: String?
        @ObservationIgnored private let hold = JamAudioHold()
        @ObservationIgnored private var connection: JamConnection?
        @ObservationIgnored private var running: Task<Void, Never>?
        @ObservationIgnored private var clock: Task<Void, Never>?
        @ObservationIgnored private var homeReload: Task<Void, Never>?
        @ObservationIgnored private var code: String?
        @ObservationIgnored private var key: String?
        /// Whether something else took the audio over while music was playing, so it can carry on afterwards.
        @ObservationIgnored private var wasInterrupted = false
        /// Counts Jams, so what's left of one can't act on the next.
        @ObservationIgnored private var number = 0

        // What guests were last told, so only changes are sent.
        @ObservationIgnored private var sentNow: (now: JamNow, at: ContinuousClock.Instant)?
        @ObservationIgnored private var sentQueue: (index: Int, ids: [String])?

        private var audio: AudioEngine? { session?.audio }
        private var library: LibraryRepository? { session?.library }

        // MARK: Starting and ending

        /// Starts a Jam for the signed-in account.
        func start(session: AppSession, favourites: MusicFavourites?) {
            guard state != .starting, !isOn, let account = session.account else { return }
            number += 1
            self.session = session
            self.favourites = favourites
            self.account = account.key
            state = .starting
            home = MusicHomeModel()
            code = nil
            key = nil
            hold.onInterruption = { [weak self] in
                guard let self else { return }
                self.wasInterrupted = self.audio?.isPlaying == true
                if self.wasInterrupted { self.audio?.pause() }
            }
            hold.onResumeSuggested = { [weak self] in
                guard let self, self.wasInterrupted else { return }
                self.wasInterrupted = false
                self.audio?.play()
            }
            let number = number
            running = Task { [weak self] in await self?.run(number) }
        }

        /// Ends the Jam for everyone. The music carries on.
        func end() {
            let ending = connection
            finish(.off, closing: false)
            Task {
                await ending?.send(.end)
                // Closing straight away could lose the message.
                try? await Task.sleep(for: .seconds(1))
                ending?.close()
            }
        }

        /// Ends the Jam when another account, or no one, is signed in.
        func accountChanged(to key: SessionKey?) {
            guard state != .off, account != key else { return }
            end()
        }

        /// Takes a guest out. They can't come back with this link.
        func remove(_ guest: JamGuest) {
            guests.removeAll { $0.id == guest.id }
            report(.remove(guest: guest.id))
        }

        /// Lets everyone go and makes a new link.
        func makeNewLink() {
            report(.relink)
        }

        /// Checks the connection when the app is opened or the network changes, rather than waiting to find out.
        func check() {
            guard isOn else { return }
            hold.keepGoing()
            let checking = connection
            Task {
                guard let checking, await !checking.isAlive(within: .seconds(4)) else { return }
                checking.close()
            }
        }

        private func finish(_ state: State, closing: Bool = true) {
            number += 1
            running?.cancel()
            running = nil
            clock?.cancel()
            clock = nil
            homeReload?.cancel()
            homeReload = nil
            if closing { connection?.close() }
            connection = nil
            isConnected = false
            guests = []
            link = nil
            code = nil
            key = nil
            sentNow = nil
            sentQueue = nil
            wasInterrupted = false
            hold.stop(isPlaying: audio?.isPlaying == true || session?.isPlayerIdle == false)
            self.state = state
        }

        // MARK: The connection

        /// Connects, and connects again whenever the connection drops, until the Jam ends.
        private func run(_ number: Int) async {
            var failures = 0
            while !Task.isCancelled, self.number == number {
                let began = ContinuousClock.now
                do {
                    try await connect(number)
                } catch let failure as JamService.Failure where failure != .unreachable && !isOn {
                    if self.number == number { finish(.failed(JamProblem(failure))) }
                    return
                } catch {
                    guard !Task.isCancelled, self.number == number else { return }
                    Self.logger.error("The Jam's connection ended: \(error.localizedDescription, privacy: .private)")
                }
                guard !Task.isCancelled, self.number == number else { return }
                connection?.close()
                connection = nil
                isConnected = false
                // A Jam that has never connected gives up after a few tries; one that's on keeps trying.
                failures = ContinuousClock.now - began > .seconds(30) ? 0 : failures + 1
                if !isOn, failures >= 3 { return finish(.failed(.unreachable)) }
                try? await Task.sleep(for: .seconds(min(20, 1 << min(failures, 5))))
            }
        }

        /// One connection, from opening it to losing it.
        private func connect(_ number: Int) async throws {
            guard let session else { throw JamService.Failure.notSignedIn }
            let (service, authorization, pinning) = try await session.jamService()
            guard self.number == number else { return }
            let connection = service.connect(authorization: authorization, pinning: pinning)
            self.connection = connection
            worksAnywhere = service.worksAnywhere
            await connection.send(.hello(code: code, key: key))
            // Without an answer in time it's closed, which ends the wait below.
            let patience = Task {
                try? await Task.sleep(for: .seconds(20))
                if !Task.isCancelled { connection.close() }
            }
            defer { patience.cancel() }
            do {
                while !Task.isCancelled {
                    let event = try await connection.next()
                    guard self.number == number, self.connection === connection else { return }
                    patience.cancel()
                    take(event, from: service)
                }
            } catch {
                throw connection.refusal ?? error
            }
        }

        private func take(_ event: JamEvent, from service: JamService) {
            switch event {
            case .started(let code, let key, _):
                self.code = code
                self.key = key
                link = service.link(code: code)
                isConnected = true
                sentNow = nil
                sentQueue = nil
                if state != .on {
                    state = .on
                    hold.start()
                    follow(number)
                    startClock(number)
                }
                tell()
                reloadHome(fresh: false)
            case .guests(let found):
                guests = found
            case .command(let command):
                let number = number
                Task {
                    let problem = await perform(command)
                    guard self.number == number else { return }
                    report(.result(cid: command.cid, ok: problem == nil, error: problem ?? ""))
                    tell()
                }
            case .favourite(let id, let on):
                favourites?.note(id, on)
                refreshLibrary()
            case .playlistsChanged:
                refreshLibrary()
                reloadHome(fresh: true)
            case .ended:
                finish(.off)
            case .full:
                finish(.failed(.full))
            }
        }

        private func report(_ report: JamReport) {
            guard let connection else { return }
            // Sent one after another from the main actor, so they arrive in order.
            let last = sending
            sending = Task {
                await last?.value
                await connection.send(report)
            }
        }

        @ObservationIgnored private var sending: Task<Void, Never>?

        /// Lets the app's own screens show what a guest changed on the server.
        private func refreshLibrary() {
            guard let library else { return }
            Task {
                await library.refreshAudio()
                NotificationCenter.default.post(name: LibraryRepository.didRefresh, object: library.userID)
            }
        }

        // MARK: Telling guests

        /// Tells guests as soon as the player changes.
        private func follow(_ number: Int) {
            withObservationTracking {
                guard let audio else { return }
                _ = audio.queue.count
                _ = audio.current?.id
                _ = audio.index
                _ = audio.isPlaying
                _ = audio.isBuffering
                _ = audio.isShuffled
                _ = audio.repeatMode
                _ = audio.quality
                _ = audio.sleepDeadline
                _ = Equaliser.shared.isOn
                _ = Equaliser.shared.gains
            } onChange: { [weak self] in
                Task { @MainActor in
                    guard let self, self.number == number, self.isOn else { return }
                    self.tell()
                    self.follow(number)
                }
            }
        }

        /// Catches what isn't announced, such as a jump in a song or songs changing places, and repeats the player's
        /// clock now and then so guests' own clocks don't drift.
        private func startClock(_ number: Int) {
            clock?.cancel()
            clock = Task { [weak self] in
                var beat = 0
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(1))
                    guard let self, !Task.isCancelled, self.number == number else { return }
                    self.tell()
                    beat += 1
                    if beat % 15 == 0 {
                        self.hold.keepGoing()
                        self.check()
                    }
                }
            }
        }

        /// Sends the queue and what's playing, if they've changed since guests were last told.
        private func tell() {
            guard isOn, let audio else { return }
            hold.musicIsPlaying(audio.isPlaying)
            guard isConnected else { return }
            let ids = audio.kind == .music ? audio.queue.map { $0.id ?? "" } : []
            let index = audio.kind == .music && !ids.isEmpty ? audio.index : 0
            if sentQueue?.index != index || sentQueue?.ids != ids {
                sentQueue = (index, ids)
                report(.queue(index: index, ids: ids))
            }
            let now = JamNow(audio, equaliser: .shared)
            if let sentNow {
                let elapsed = (ContinuousClock.now - sentNow.at) / .seconds(1)
                guard elapsed > 10 || now.differs(from: sentNow.now, elapsed: elapsed) else { return }
            }
            sentNow = (now, .now)
            report(.now(now))
        }

        /// Loads the Music home and sends it, so guests see the host's own mixes, recents and playlists.
        private func reloadHome(fresh: Bool) {
            homeReload?.cancel()
            let number = number
            homeReload = Task { [weak self] in
                guard let self, let library = self.library else { return }
                if !fresh, let restored = await self.home.restore(library: library) {
                    self.viewID = restored
                    guard !Task.isCancelled, self.number == number else { return }
                    self.report(.home(self.homeNow()))
                }
                if let views = try? await library.audioViews(.music) { self.viewID = views.first?.id }
                await self.home.load(self.viewID, library: library, force: fresh, quick: true)
                guard !Task.isCancelled, self.number == number else { return }
                self.report(.home(self.homeNow()))
            }
        }

        private func homeNow() -> JamHome {
            let accent = UserDefaults.standard.string(forKey: Accent.storageKey) ?? Accent.standard.rawValue
            return JamHome(
                name: session?.account?.user.name ?? "", accent: accent,
                recents: home.recentlyPlayed.compactMap(JamItem.init),
                added: home.recentlyAdded.compactMap(JamItem.init),
                playlists: home.playlists.compactMap(JamItem.init), onRepeat: home.onRepeat.flatMap(JamItem.init),
                artistMixes: home.artistMixes.map(JamHome.Mix.init), dailyMixes: home.dailyMixes.map(JamHome.Mix.init),
                genres: home.genres.map(JamHome.Mix.init))
        }

        // MARK: Doing what guests ask

        /// Carries out a guest's tap. Returns nil once it's done, or a word for what stopped it.
        private func perform(_ command: JamCommand) async -> String? {
            guard let audio, let session else { return "gone" }
            // A video has the audio, and moving it aside for a song would be a surprise.
            guard session.isPlayerIdle else { return "video" }
            let songs = command.songs.compactMap(\.item)
            switch command.action {
            case "resume":
                guard audio.isActive else { return "empty" }
                audio.play()
            case "pause": audio.pause()
            case "next": audio.next()
            case "previous": audio.previous()
            case "shuffle": audio.toggleShuffle()
            case "repeat": audio.cycleRepeat()
            case "stop": audio.stop()
            case "seek":
                let end = Int(audio.duration / .milliseconds(1))
                await audio.seek(to: .milliseconds(min(max(0, command.ms), max(0, end - 500))))
            case "sleep": audio.setSleepTimer(minutes: command.minutes > 0 ? command.minutes : nil)
            case "eq":
                guard command.gains.count == Equaliser.frequencies.count else { return "bad" }
                Equaliser.shared.gains = command.gains
                Equaliser.shared.isOn = command.on
            case "play":
                guard !songs.isEmpty else { return "empty" }
                audio.play(songs: songs, startingAt: command.start, shuffled: command.shuffle)
            case "playNext": audio.playNext(songs)
            case "addToQueue": audio.addToQueue(songs)
            case "jump", "remove", "move":
                return change(command, in: audio)
            case "mix":
                guard let item = songs.first, let library,
                    let mix = try? await library.smartMix(from: item, in: viewID),
                    !mix.isEmpty
                else { return "empty" }
                audio.play(songs: mix)
            case "shuffleArtist":
                guard let artist = songs.first?.id, let library,
                    let found = try? await library.shuffledSongs(in: viewID, artistID: artist), !found.isEmpty
                else { return "empty" }
                audio.play(songs: found)
            case "surprise":
                guard let library, let found = try? await library.shuffledSongs(in: viewID, limit: 100), !found.isEmpty
                else { return "empty" }
                audio.play(songs: found)
            case "dj":
                let name = (session.account?.user.name ?? "").split(separator: " ").first.map(String.init) ?? ""
                await MusicDJ.shared.start(
                    audio: audio, library: library, downloads: session.audioDownloads, viewID: viewID, name: name)
            default:
                return "unknown"
            }
            return nil
        }

        /// Plays, removes or moves a song in the queue, which may have changed since the guest saw it.
        private func change(_ command: JamCommand, in audio: AudioEngine) -> String? {
            guard audio.kind == .music, let place = command.place(in: audio.queue.map(\.id)) else { return "gone" }
            switch command.action {
            case "jump":
                audio.jump(to: place)
            case "remove":
                guard place != audio.index else { return "gone" }
                audio.removeFromQueue(at: IndexSet(integer: place))
            default:
                let target = min(max(0, command.to), audio.queue.count - 1)
                guard target != place else { return nil }
                // The list wants the gap to drop into, counted before the song leaves its old place.
                audio.moveInQueue(from: IndexSet(integer: place), to: target > place ? target + 1 : target)
            }
            return nil
        }
    }

    extension JamNow {
        /// What the player is doing now.
        @MainActor init(_ audio: AudioEngine, equaliser: Equaliser) {
            self.init()
            active = audio.isActive
            kind = audio.kind == .music ? "music" : "book"
            playing = audio.isPlaying
            buffering = audio.isBuffering
            ms = Int(audio.position / .milliseconds(1))
            length = Int(audio.duration / .milliseconds(1))
            index = audio.index
            count = audio.queue.count
            shuffled = audio.isShuffled
            self.repeat = audio.repeatMode.rawValue
            eq = Bands(on: equaliser.isOn, gains: equaliser.gains)
            sleep = audio.sleepDeadline.map { max(1, Int($0.timeIntervalSinceNow.rounded())) } ?? 0
            if let playingQuality = audio.quality {
                quality = playingQuality.summary
                lossless = playingQuality.isLossless
                original = playingQuality.isOriginal
            }
            if audio.kind == .music {
                song = audio.current?.id
            } else {
                title = audio.currentChapter?.displayTitle ?? audio.current?.name
                artist = audio.bookTitle
            }
        }
    }
#endif

/// Why a Jam couldn't start, in words for the screen.
enum JamProblem: Equatable, Sendable {
    case notInstalled
    case unreachable
    case notSignedIn
    case noMusic
    case full

    init(_ failure: JamService.Failure) {
        self =
            switch failure {
            case .notInstalled: .notInstalled
            case .unreachable: .unreachable
            case .notSignedIn: .notSignedIn
            case .noMusic: .noMusic
            }
    }

    var message: String {
        switch self {
        case .notInstalled:
            String(
                localized:
                    "Couldn't find the Jam service on your server. Check your connection, or that it's installed.",
                bundle: .module, comment: "Why a Jam couldn't start.")
        case .unreachable:
            String(
                localized: "Couldn't connect to the Jam service. Check your connection and try again.",
                bundle: .module, comment: "Why a Jam couldn't start.")
        case .notSignedIn:
            String(
                localized: "Your server didn't accept your sign-in. Sign in again and try once more.",
                bundle: .module, comment: "Why a Jam couldn't start.")
        case .noMusic:
            String(
                localized: "Your account has no music library to share.", bundle: .module,
                comment: "Why a Jam couldn't start.")
        case .full:
            String(
                localized: "Your server has as many Jams running as it can take. Try again later.", bundle: .module,
                comment: "Why a Jam couldn't start.")
        }
    }
}
