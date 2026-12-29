import CryptoKit
import Foundation
import os

/// A song played, or passed over, and when.
public struct MusicPlay: Codable, Hashable, Sendable {
    public enum Outcome: String, Codable, Sendable {
        /// Played for long enough to count.
        case heard = "h"
        /// Skipped before that.
        case skipped = "s"
        /// Played in a Jam, where friends choose the music. Kept only so it isn't taken for the listener's own when
        /// it turns up in the server's log.
        case shared = "j"
    }

    /// The song's ID.
    let song: String
    /// When, in minutes since 1970.
    let minutes: Int
    /// How many minutes local time was ahead of GMT.
    let offset: Int
    let outcome: Outcome
    /// What it was played from, such as a playlist's name.
    let source: String?

    init(song: String, minutes: Int, offset: Int = 0, outcome: Outcome = .heard, source: String? = nil) {
        self.song = song
        self.minutes = minutes
        self.offset = offset
        self.outcome = outcome
        self.source = source
    }

    var moment: HabitMoment { HabitMoment(minutes: minutes, offset: offset) }

    // Short names, since there are thousands of these in a file.
    enum CodingKeys: String, CodingKey {
        case song = "i"
        case minutes = "t"
        case offset = "z"
        case outcome = "o"
        case source = "f"
    }
}

/// What each account has played and skipped, kept on this device only, for learning what they like and when.
///
/// It takes in the listen log on the server too (see ``LibraryRepository/listens()``), so it starts with the last
/// month and hears about other devices. What was skipped and what songs were played from is never sent anywhere.
///
/// Each account's file is named by a hash of the user's ID, and can be read once the device has been unlocked since
/// it started, because music plays on while it's locked.
public actor HabitStore {
    /// The store the app shares.
    public static let shared = HabitStore()

    /// The key in `UserDefaults` for whether Fakeflix learns at all.
    public static let learningKey = "uk.aragan.fakeflix.habits.learning"

    /// Whether Fakeflix learns, and suggests from what it has learnt.
    public static var isLearning: Bool {
        UserDefaults.standard.object(forKey: learningKey) as? Bool ?? true
    }

    struct Record: Codable, Equatable {
        var version = 1
        /// Nothing before this counts, in minutes since 1970: when the listener last started again.
        var since = 0
        /// Oldest first.
        var plays: [MusicPlay] = []
    }

    /// How long a play is kept.
    static let window = 180 * 24 * 60
    /// The most plays kept; the oldest go first.
    static let limit = 4000

    private let folder: URL
    private var records: [String: Record] = [:]
    private static let logger = Logger(serafinCategory: "habits")

    init(folder: URL = URL.applicationSupportDirectory.appending(path: "Fakeflix/Habits", directoryHint: .isDirectory))
    {
        self.folder = folder
    }

    /// Notes a song `userID` has just played or skipped.
    public func note(
        _ song: String, _ outcome: MusicPlay.Outcome, from source: String? = nil, for userID: String,
        at date: Date = .now,
        timeZone: TimeZone = .current
    ) {
        guard Self.isLearning, var record = record(for: userID) else { return }
        record.plays.append(
            MusicPlay(
                song: song, minutes: Self.minutes(date), offset: timeZone.secondsFromGMT(for: date) / 60,
                outcome: outcome, source: source.map { String($0.prefix(200)) }))
        store(record, for: userID, at: date)
    }

    /// Everything `userID` has played and skipped lately, with the listens in the server's log that weren't made here
    /// added. Empty while Fakeflix isn't learning.
    ///
    /// - Parameter listens: The log, as ``LibraryRepository/listens()`` returns it.
    func plays(
        for userID: String, merging listens: [String: [Int]] = [:], at date: Date = .now, timeZone: TimeZone = .current
    ) -> [MusicPlay] {
        guard Self.isLearning, var record = record(for: userID) else { return [] }
        let merged = Self.merge(listens, into: record, timeZone: timeZone)
        if merged != record {
            record = merged
            store(record, for: userID, at: date)
        }
        return record.plays
    }

    /// When `userID` last started again, if they have.
    func start(for userID: String) -> Date? {
        guard let since = record(for: userID)?.since, since > 0 else { return nil }
        return Date(timeIntervalSince1970: Double(since) * 60)
    }

    /// Forgets what's been learnt about `userID`, and starts again from now.
    public func startAgain(for userID: String, at date: Date = .now) {
        store(Record(since: Self.minutes(date)), for: userID, at: date)
    }

    /// Adds the server's listens this device didn't make. The same listen can be a couple of minutes apart in the two,
    /// since the log is written after the server answers.
    static func merge(_ listens: [String: [Int]], into record: Record, timeZone: TimeZone) -> Record {
        var known: [String: [Int]] = [:]
        for play in record.plays where play.outcome != .skipped { known[play.song, default: []].append(play.minutes) }
        var added: [MusicPlay] = []
        for (song, minutes) in listens {
            for minute in minutes where minute > record.since {
                if known[song]?.contains(where: { abs($0 - minute) <= 2 }) == true { continue }
                let date = Date(timeIntervalSince1970: Double(minute) * 60)
                added.append(MusicPlay(song: song, minutes: minute, offset: timeZone.secondsFromGMT(for: date) / 60))
            }
        }
        guard !added.isEmpty else { return record }
        var record = record
        record.plays = (record.plays + added).sorted { ($0.minutes, $0.song) < ($1.minutes, $1.song) }
        return record
    }

    private static func minutes(_ date: Date) -> Int { Int(date.timeIntervalSince1970 / 60) }

    // MARK: Files

    /// What's kept for `userID`, or nil when it's there but can't be read now, so it isn't written over.
    private func record(for userID: String) -> Record? {
        if let record = records[userID] { return record }
        let file = file(for: userID)
        var record = Record()
        if FileManager.default.fileExists(atPath: file.path) {
            guard let data = try? Data(contentsOf: file) else { return nil }
            if let saved = try? JSONDecoder().decode(Record.self, from: data) {
                record = saved
            } else {
                Self.logger.error("What was learnt couldn't be read; starting again")
            }
        }
        records[userID] = record
        return record
    }

    private func store(_ record: Record, for userID: String, at date: Date) {
        var record = record
        let cutoff = Self.minutes(date) - Self.window
        record.plays.removeAll { $0.minutes < cutoff }
        record.plays.removeFirst(max(0, record.plays.count - Self.limit))
        records[userID] = record
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try JSONEncoder().encode(record).write(
                to: file(for: userID), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            Self.logger.error("Couldn't save what was learnt: \(error.localizedDescription, privacy: .private)")
        }
    }

    private func file(for userID: String) -> URL {
        let name = SHA256.hash(data: Data(userID.utf8)).map { String(format: "%02x", $0) }.joined()
        return folder.appending(path: "\(name).json", directoryHint: .notDirectory)
    }
}
