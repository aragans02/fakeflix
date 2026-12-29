import CryptoKit
import Foundation
import Observation
import SerafinCore
import os

/// A moment in a book: the part it's in and how far into that part, and how far into the whole book that is.
public struct BookPlace: Codable, Hashable, Sendable {
    /// The part, by its ID on the server.
    public let itemID: String
    /// How far into the part, in ticks.
    public let ticks: Int
    /// How far into the whole book, in ticks: what's shown, and what finds the moment again when the server has
    /// given the book's files new IDs.
    public let bookTicks: Int

    public init(itemID: String, ticks: Int, bookTicks: Int) {
        self.itemID = itemID
        self.ticks = ticks
        self.bookTicks = bookTicks
    }

    /// Which of `parts` the moment is in and where it starts there, with each part given as its ID and its length in
    /// ticks. Nil only for a book without parts.
    func find(in parts: [(id: String?, ticks: Int)]) -> (part: Int, ticks: Int)? {
        if let part = parts.firstIndex(where: { $0.id == itemID }) { return (part, ticks) }
        var left = bookTicks
        for (part, length) in parts.map(\.ticks).enumerated() {
            if left < length || part == parts.count - 1 { return (part, max(0, left)) }
            left -= length
        }
        return nil
    }
}

/// One stretch of listening to a book, from where it started to where it stopped.
public struct BookSession: Codable, Hashable, Identifiable, Sendable {
    public let id: UUID
    public let started: Date
    public internal(set) var ended: Date
    public let from: BookPlace
    public internal(set) var to: BookPlace
    /// How much of the book was heard, in ticks. Not the same as the distance from start to stop when the listener
    /// skipped back or forward on the way.
    public internal(set) var heardTicks: Int
}

/// A moment in a book the listener marked, with a name if they gave it one.
public struct Bookmark: Codable, Hashable, Identifiable, Sendable {
    public let id: UUID
    public let created: Date
    public let place: BookPlace
    public internal(set) var name: String
}

/// What's kept about listening to one book.
public struct BookRecord: Codable, Sendable, Equatable {
    /// The layout of the saved file, for a later version that changes it.
    var version = 1
    /// Oldest first.
    public internal(set) var sessions: [BookSession] = []
    /// In the book's order.
    public internal(set) var bookmarks: [Bookmark] = []

    public init() {}
}

/// Each book's listening history and bookmarks, kept on this device for one account, one small file per book.
///
/// A stretch of listening goes on through short pauses and small skips. A longer pause, or a jump somewhere else in
/// the book, ends it and starts another, so the place left behind by a jump can always be gone back to.
@Observable @MainActor public final class BookJournal {
    /// The records read or changed so far, by book ID. ``load(_:)`` brings a book's in.
    public private(set) var records: [String: BookRecord] = [:]

    /// The longest pause that doesn't end a stretch.
    static let longestPause: TimeInterval = 5 * 60
    /// The longest skip that doesn't end a stretch: past the longest the skip buttons go.
    static let longestSkip: Duration = .seconds(120)
    /// Anything heard for less than this isn't worth a line, as when looking for a place.
    static let shortestSession: Duration = .seconds(10)
    /// The most stretches kept for a book; the oldest go first.
    static let sessionLimit = 300

    private struct Live {
        let bookID: String
        var session: BookSession
        var offset: Duration
        var heard: Duration = .zero
    }

    /// The stretch going on, updated twice a second. Kept out of ``records`` until it's saved, so screens showing
    /// the history aren't drawn again that often.
    @ObservationIgnored private var live: Live?
    private let folder: URL
    /// Writes files in the order they were changed, away from the main thread.
    private let writer = DispatchQueue(label: "uk.aragan.fakeflix.bookJournal", qos: .utility)
    private static let logger = Logger(serafinCategory: "audio")

    /// The journal of the account `userID`.
    public convenience init(userID: String) {
        self.init(
            folder: URL.applicationSupportDirectory.appending(path: "Fakeflix/BookJournal/\(Self.fileName(userID))"))
    }

    init(folder: URL) {
        self.folder = folder
    }

    // MARK: - Reading

    /// Brings a book's history and bookmarks into ``records``, if they aren't there yet.
    public func load(_ bookID: String) {
        _ = record(bookID)
    }

    /// A book's record, or nil when its file is there but can't be read now, so it mustn't be written over.
    private func record(_ bookID: String) -> BookRecord? {
        if let known = records[bookID] { return known }
        let file = file(for: bookID)
        var record = BookRecord()
        if FileManager.default.fileExists(atPath: file.path) {
            guard let data = try? Data(contentsOf: file) else { return nil }
            if let saved = try? JSONDecoder().decode(BookRecord.self, from: data) {
                record = saved
            } else {
                // Kept beside the new one rather than lost.
                Self.logger.error("A book's history couldn't be read; starting a new one")
                try? FileManager.default.moveItem(
                    at: file, to: file.appendingPathExtension("unreadable-\(Int(Date.now.timeIntervalSince1970))"))
            }
        }
        records[bookID] = record
        return record
    }

    // MARK: - History

    /// Notes that the book is playing at `place`. Called twice a second while it does.
    func heard(_ bookID: String, at place: BookPlace, now: Date = .now) {
        let offset = Ticks.duration(place.bookTicks)
        if var going = live, going.bookID == bookID, now.timeIntervalSince(going.session.ended) <= Self.longestPause,
            offset - going.offset <= Self.longestSkip, going.offset - offset <= Self.longestSkip
        {
            let step = offset - going.offset
            // A larger step is a skip, whose seconds weren't heard.
            if step > .zero, step <= .seconds(3) { going.heard += step }
            going.offset = offset
            going.session.to = place
            going.session.ended = now
            going.session.heardTicks = Ticks.from(going.heard)
            live = going
            return
        }
        save()
        live = Live(
            bookID: bookID,
            session: BookSession(id: UUID(), started: now, ended: now, from: place, to: place, heardTicks: 0),
            offset: offset)
    }

    /// Saves the stretch going on, once there's enough of it.
    func save() {
        guard let live, live.heard >= Self.shortestSession, var record = record(live.bookID),
            record.sessions.last != live.session
        else { return }
        if let place = record.sessions.lastIndex(where: { $0.id == live.session.id }) {
            record.sessions[place] = live.session
        } else {
            record.sessions.append(live.session)
            record.sessions.removeFirst(max(0, record.sessions.count - Self.sessionLimit))
        }
        store(record, for: live.bookID)
    }

    /// Takes one stretch out of a book's history.
    public func remove(_ session: BookSession, from bookID: String) {
        guard var record = record(bookID) else { return }
        // If it's still going on, what follows counts as a new one.
        if live?.session.id == session.id { live = nil }
        record.sessions.removeAll { $0.id == session.id }
        store(record, for: bookID)
    }

    // MARK: - Bookmarks

    /// Marks `place` in a book. Returns the bookmark, or nil when it couldn't be kept.
    @discardableResult
    public func addBookmark(at place: BookPlace, in bookID: String, name: String = "") -> Bookmark? {
        guard var record = record(bookID) else { return nil }
        let bookmark = Bookmark(id: UUID(), created: .now, place: place, name: Self.tidy(name))
        let next = record.bookmarks.firstIndex { $0.place.bookTicks > place.bookTicks }
        record.bookmarks.insert(bookmark, at: next ?? record.bookmarks.endIndex)
        store(record, for: bookID)
        return bookmark
    }

    /// Names a bookmark, or takes its name away with an empty one.
    public func rename(_ bookmark: Bookmark, to name: String, in bookID: String) {
        guard var record = record(bookID),
            let place = record.bookmarks.firstIndex(where: { $0.id == bookmark.id })
        else { return }
        record.bookmarks[place].name = Self.tidy(name)
        store(record, for: bookID)
    }

    /// Takes a bookmark out of a book.
    public func remove(_ bookmark: Bookmark, from bookID: String) {
        guard var record = record(bookID) else { return }
        record.bookmarks.removeAll { $0.id == bookmark.id }
        store(record, for: bookID)
    }

    // MARK: - Files

    private static func tidy(_ name: String) -> String {
        String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))
    }

    private func store(_ record: BookRecord, for bookID: String) {
        records[bookID] = record
        let file = file(for: bookID)
        guard let data = try? JSONEncoder().encode(record) else { return }
        writer.async { [folder] in
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try data.write(to: file, options: .atomic)
            } catch {
                Logger(serafinCategory: "audio").error(
                    "Couldn't save a book's history: \(error.localizedDescription, privacy: .private)")
            }
        }
    }

    /// Waits for every change so far to be on disk.
    func finishWriting() {
        writer.sync {}
    }

    private func file(for bookID: String) -> URL {
        folder.appending(path: Self.fileName(bookID) + ".json")
    }

    /// A book's ID can be a whole folder path, too long and with the wrong characters for a file's name.
    private static func fileName(_ id: String) -> String {
        SHA256.hash(data: Data(id.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
