import AVFoundation
import Foundation
import JellyfinAPI
import MediaPlayer
import SerafinCore
import Testing

@testable import SerafinPlayback

/// The queue, shuffle and interruption rules of the music player. Its streams go nowhere: these look at what it means
/// to play, not at the audio.
@Suite(.serialized) @MainActor struct AudioEngineTests {
    private func engine() throws -> AudioEngine {
        AudioEngine(client: try stubClient(on: "audio.example.com"), userID: UUID().uuidString, artwork: nil)
    }

    private func songs(_ numbers: ClosedRange<Int>) -> [BaseItemDto] { numbers.map(song) }

    private func song(_ number: Int) -> BaseItemDto {
        BaseItemDto(id: id(number), name: "Song \(number)", runTimeTicks: 2_000_000_000, type: .audio)
    }

    private func id(_ number: Int) -> String { String(format: "%032x", number) }

    @Test func songsAddedWhileShuffledStayWhenShuffleIsTurnedOff() throws {
        let audio = try engine()
        defer { audio.stop() }
        audio.play(songs: songs(1...4), startingAt: 1)
        audio.toggleShuffle()
        audio.playNext([song(10)])
        audio.addToQueue([song(11)])
        audio.toggleShuffle()
        #expect(audio.queue.map(\.id) == [1, 2, 10, 3, 4, 11].map(id))
        #expect(audio.current?.id == id(2))
        #expect(!audio.isShuffled)
    }

    @Test func aSongRemovedWhileShuffledStaysOutAndShuffleStillTurnsOff() throws {
        let audio = try engine()
        defer { audio.stop() }
        audio.play(songs: songs(1...4))
        audio.toggleShuffle()
        let place = try #require(audio.queue.firstIndex { $0.id == id(3) })
        audio.removeFromQueue(at: IndexSet(integer: place))
        audio.toggleShuffle()
        #expect(audio.queue.map(\.id) == [1, 2, 4].map(id))
        #expect(!audio.isShuffled)
    }

    @Test func movingSongsFollowsTheOnePlayingEvenWhenItsQueuedTwice() throws {
        let audio = try engine()
        defer { audio.stop() }
        audio.play(songs: [song(1), song(2), song(1)], startingAt: 2)
        audio.moveInQueue(from: IndexSet(integer: 1), to: 0)
        #expect(audio.queue.map(\.id) == [2, 1, 1].map(id))
        #expect(audio.index == 2)
    }

    @Test func nextIsOfferedAtTheEndOfAQueueThatRepeats() throws {
        let audio = try engine()
        defer { audio.stop() }
        audio.play(songs: songs(1...2), startingAt: 1)
        #expect(!audio.canGoNext)
        audio.cycleRepeat()
        #expect(audio.canGoNext)
    }

    @Test func theCarSetsShuffleAndRepeatRatherThanFlippingThem() throws {
        let audio = try engine()
        defer { audio.stop() }
        audio.play(songs: songs(1...4))
        audio.setShuffled(true)
        audio.setShuffled(true)
        #expect(audio.isShuffled)
        audio.setShuffled(false)
        #expect(audio.queue.map(\.id) == [1, 2, 3, 4].map(id))
        audio.setRepeat(.one)
        #expect(audio.repeatMode == .one)
        audio.setRepeat(.off)
        #expect(audio.canGoNext)
    }

    @Test func newDetailsFromTheServerReplaceTheOnesASongWasQueuedWith() throws {
        let audio = try engine()
        defer { audio.stop() }
        audio.play(songs: songs(1...3))
        audio.setShuffled(true)
        var renamed = song(2)
        renamed.name = "Renamed"
        audio.take(renamed)
        #expect(audio.queue.first { $0.id == id(2) }?.name == "Renamed")
        #expect(audio.current?.id == id(1))
        audio.setShuffled(false)
        #expect(audio.queue.map(\.name) == ["Song 1", "Renamed", "Song 3"])
    }

    /// Each part of a book gets its own details, in the book's order, whichever the server answers first.
    @Test func aBooksPartsKeepTheirPlacesWhenTheirDetailsArrive() async throws {
        let host = "book-parts.example.com"
        for number in 1...6 {
            StubURLProtocol.stub(
                "\(host):443", path: "/Items/\(id(number))",
                .json(200, #"{"Id":"\#(id(number))","Name":"Detailed \#(number)","Type":"AudioBook"}"#))
        }
        let audio = AudioEngine(client: try stubClient(on: host), userID: UUID().uuidString, artwork: nil)
        defer { audio.stop() }
        let detailed = await audio.details(of: songs(1...6))
        #expect(detailed.map(\.id) == (1...6).map(id))
        #expect(detailed.map(\.name) == (1...6).map { "Detailed \($0)" })
    }

    @Test func aBookmarkPlaysFromItsPlaceInTheBookThatsOn() throws {
        let audio = try engine()
        defer { audio.stop() }
        #expect(audio.bookPlace == nil)
        let book = Audiobook(id: UUID().uuidString, parts: songs(1...3))
        let place = BookPlace(itemID: id(2), ticks: 500_000_000, bookTicks: 2_500_000_000)
        audio.play(book: book, from: AudioChapter(id: 0, part: 0, start: .zero, title: nil))
        audio.play(book: book, from: place)
        #expect(audio.index == 1)
        #expect(audio.position == .seconds(50))
        #expect(audio.isPlaying)
        #expect(audio.bookPlace == place)
    }

    /// Where a finished book stopped is its very end, and playing from there would only end it again.
    @Test func aPlaceAtTheEndOfABookStartsALittleBefore() throws {
        let end = BookPlace(itemID: id(3), ticks: 2_000_000_000, bookTicks: 6_000_000_000)
        let start = try #require(AudioEngine.start(of: end, in: songs(1...3)))
        #expect(start.part == 2 && start.position == .seconds(190))
    }

    @Test func aSongOnACompilationNamesItsOwnArtists() {
        #expect(
            AudioEngine.artists(of: BaseItemDto(albumArtist: "Various Artists", artists: ["Holst", "Elgar"]))
                == "Holst, Elgar")
        #expect(AudioEngine.artists(of: BaseItemDto(albumArtist: "Holst", artists: [])) == "Holst")
    }

    @Test func aCallPausesAndTheMusicCarriesOnAfterwards() throws {
        let audio = try engine()
        defer { audio.stop() }
        audio.play(songs: songs(1...2))
        audio.interruptionBegan()
        #expect(!audio.isPlaying)
        audio.interruptionEnded(resumes: true)
        #expect(audio.isPlaying)
    }

    @Test func musicPausedByHandDoesNotStartAfterACall() throws {
        let audio = try engine()
        defer { audio.stop() }
        audio.play(songs: songs(1...2))
        audio.interruptionBegan()
        audio.pause()
        audio.interruptionEnded(resumes: true)
        #expect(!audio.isPlaying)
    }

    @Test func stoppingLeavesNothingBehind() throws {
        let audio = try engine()
        audio.play(songs: songs(1...3), shuffled: true)
        audio.setSleepTimer(minutes: 10)
        audio.stop()
        #expect(!audio.isActive && !audio.isPlaying && !audio.isBuffering && !audio.isShuffled)
        #expect(audio.sleepCountdown == nil)
    }

    @Test func aRestoredQueueKeepsItsPlaceWhenSongsHaveGone() {
        let ids = ["a", "b", "c", "d"]
        let kept = AudioEngine.place(2, in: ids) { $0 != "a" }
        #expect(kept.index == 1 && kept.isKept)
        let lost = AudioEngine.place(2, in: ids) { $0 != "c" }
        #expect(lost.index == 2 && !lost.isKept)
        #expect(AudioEngine.place(9, in: ids) { _ in true }.index == 0)
    }
}

/// Two songs overlap in a crossfade, so what one plays mustn't touch the other's filters.
@Suite(.serialized) struct EqualiserProcessorTests {
    private func format(_ rate: Double) -> AudioStreamBasicDescription {
        AudioStreamBasicDescription(
            mSampleRate: rate, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsNonInterleaved, mBytesPerPacket: 4,
            mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: 1, mBitsPerChannel: 32, mReserved: 0)
    }

    private func run(_ processor: EqualiserProcessor, _ samples: [Float]) -> [Float] {
        var samples = samples
        samples.withUnsafeMutableBytes { bytes in
            var list = AudioBufferList(
                mNumberBuffers: 1,
                mBuffers: AudioBuffer(
                    mNumberChannels: 1, mDataByteSize: UInt32(bytes.count), mData: bytes.baseAddress))
            processor.process(&list, frames: bytes.count / 4)
        }
        return samples
    }

    @Test func eachSongHasItsOwnFilters() {
        EqualiserProcessor.setGains([6, 4, 1, 0, 0, 0])
        defer { EqualiserProcessor.setGains(nil) }
        let wave = (0..<256).map { sin(Float($0) * 0.05) }
        let alone = EqualiserProcessor()
        alone.prepare(format(44_100))
        let expected = [run(alone, wave), run(alone, wave)]

        let first = EqualiserProcessor()
        first.prepare(format(44_100))
        var heard = [run(first, wave)]
        let second = EqualiserProcessor()
        second.prepare(format(96_000))
        _ = run(second, wave)
        heard.append(run(first, wave))

        #expect(heard == expected)
        #expect(heard[0] != wave)
    }

    @Test func aBadSampleDoesNotSilenceTheRestOfTheSong() {
        EqualiserProcessor.setGains([6, 4, 1, 0, 0, 0])
        defer { EqualiserProcessor.setGains(nil) }
        let wave = (0..<256).map { sin(Float($0) * 0.05) }
        let processor = EqualiserProcessor()
        processor.prepare(format(44_100))
        var bad = wave
        bad[100] = .nan
        #expect(run(processor, bad).allSatisfy { $0.isFinite })
        let after = run(processor, wave)
        #expect(after.allSatisfy { $0.isFinite })
        #expect(after.contains { $0 != 0 })
    }

    @Test func onlyBuffersWithSoundCount() {
        let processor = EqualiserProcessor()
        processor.prepare(format(44_100))
        _ = run(processor, Array(repeating: 0, count: 64))
        #expect(processor.buffersHeard == 0)
        _ = run(processor, Array(repeating: 0.5, count: 64))
        #expect(processor.buffersHeard == 1)
    }
}

/// When the player puts right a silent song or the Lock Screen's clock.
@Suite struct PlaybackWatchTests {
    @Test func aSongThatMovesOnWithoutASoundIsNoticed() {
        var watch = SilenceWatch()
        var silent = (0...7).map { watch.isSilent(at: .milliseconds($0 * 500), buffersHeard: 5, isPlaying: true) }
        #expect(!silent.contains(true))
        let isNoticed = watch.isSilent(at: .seconds(4), buffersHeard: 5, isPlaying: true)
        #expect(isNoticed)
        // Sound, a pause or a jump back starts the count again.
        silent = [
            watch.isSilent(at: .milliseconds(4500), buffersHeard: 6, isPlaying: true),
            watch.isSilent(at: .seconds(9), buffersHeard: 6, isPlaying: false),
            watch.isSilent(at: .seconds(10), buffersHeard: 6, isPlaying: true),
            watch.isSilent(at: .seconds(2), buffersHeard: 6, isPlaying: true),
        ]
        #expect(!silent.contains(true))
    }

    @Test func aStreamThatFailedDoesNotSendTheSongBackToItsStart() {
        #expect(PlayerReading.of(0, isReady: false, after: .seconds(90)) == .unknown)
        #expect(PlayerReading.of(.nan, isReady: true, after: .seconds(90)) == .unknown)
        #expect(PlayerReading.of(0.2, isReady: true, after: .seconds(90)) == .lost)
        #expect(PlayerReading.of(90.5, isReady: true, after: .seconds(90)) == .moved(.milliseconds(90_500)))
        // A jump to the start moves the place there first.
        #expect(PlayerReading.of(0.5, isReady: true, after: .zero) == .moved(.milliseconds(500)))
    }

    @Test func theLockScreensClockIsSetAgainOnlyWhenItsWrong() {
        let start = ContinuousClock.now
        func clock(_ seconds: Double, rate: Float = 1, length: Double = 200, after: Double = 0) -> PublishedClock {
            PublishedClock(itemID: "a", seconds: seconds, length: length, rate: rate, at: start + .seconds(after))
        }
        #expect(clock(10).agrees(with: clock(40.4, after: 30)))
        #expect(!clock(10).agrees(with: clock(25, after: 30)))
        #expect(!clock(10).agrees(with: clock(10, rate: 0)))
        #expect(!clock(10, length: 0).agrees(with: clock(10)))
        #expect(clock(10, rate: 0).agrees(with: clock(10, rate: 0, after: 30)))
    }
}

@Suite struct StreamTimeTests {
    @Test func aTimeWithNoNumberIsZeroSeconds() {
        #expect(AudioEngine.wholeSeconds(.indefinite) == 0)
        #expect(AudioEngine.wholeSeconds(.invalid) == 0)
        #expect(AudioEngine.wholeSeconds(.positiveInfinity) == 0)
        #expect(AudioEngine.wholeSeconds(CMTime(seconds: 12.7, preferredTimescale: 600)) == 12)
    }
}

#if canImport(UIKit)
    /// What the Lock Screen is told while songs from the device really play, one after the other.
    @Suite(.serialized) @MainActor struct LockScreenClockTests {
        /// A quiet tone, forty seconds long.
        private func tone() throws -> URL {
            let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).wav")
            let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2))
            let file = try AVAudioFile(forWriting: url, settings: format.settings)
            let second = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44_100))
            second.frameLength = 44_100
            let channels = try #require(second.floatChannelData)
            for channel in 0..<2 {
                for frame in 0..<44_100 { channels[channel][frame] = sin(Float(frame) * 0.05) * 0.1 }
            }
            for _ in 0..<40 { try file.write(from: second) }
            return url
        }

        private func wait(_ seconds: Int, until isDone: () -> Bool) async {
            for _ in 0..<(seconds * 10) where !isDone() { try? await Task.sleep(for: .milliseconds(100)) }
        }

        @Test func theSeekBarKeepsItsTimeAndLengthFromSongToSong() async throws {
            let file = try tone()
            defer { try? FileManager.default.removeItem(at: file) }
            let audio = AudioEngine(
                client: try stubClient(on: "clock.example.com"), userID: UUID().uuidString, artwork: nil)
            defer { audio.stop() }
            audio.localFile = { _ in file }
            let songs = (1...2).map {
                BaseItemDto(
                    id: String(format: "%032x", $0), name: "Song \($0)", runTimeTicks: 400_000_000, type: .audio)
            }
            func shown(_ key: String) -> Double? { audio.lockScreenInfo?[key] as? Double }
            let elapsed = MPNowPlayingInfoPropertyElapsedPlaybackTime
            let rate = MPNowPlayingInfoPropertyPlaybackRate

            audio.play(songs: songs)
            await wait(20) { shown(rate) == 1 }
            #expect(shown(rate) == 1)
            #expect(shown(MPMediaItemPropertyPlaybackDuration) == 40)
            #expect(shown(elapsed) != nil)

            await audio.seek(to: .seconds(36))
            #expect((shown(elapsed) ?? 0) >= 36)
            await wait(30) { audio.index == 1 && shown(rate) == 1 }
            #expect(audio.lockScreenInfo?[MPMediaItemPropertyTitle] as? String == "Song 2")
            #expect(shown(rate) == 1)
            #expect(shown(MPMediaItemPropertyPlaybackDuration) == 40)
            #expect((shown(elapsed) ?? 99) < 10)

            audio.pause()
            #expect(shown(rate) == 0)
            audio.stop()
            #expect(audio.lockScreenInfo == nil)
        }
    }
#endif
