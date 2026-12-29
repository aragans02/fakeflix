import Foundation
import Testing

@testable import SerafinPlayback

/// What counts as one stretch of listening, and that history and bookmarks are still there next time.
@Suite @MainActor struct BookJournalTests {
    private let folder = URL.temporaryDirectory.appending(path: "BookJournalTests-\(UUID().uuidString)")
    private let book = "folder|/books/Middlemarch"
    private let start = Date(timeIntervalSince1970: 1_000_000)

    /// A place `seconds` into the book, whose parts are 1,000 seconds each.
    private func place(_ seconds: Double) -> BookPlace {
        let part = Int(seconds) / 1000
        return BookPlace(
            itemID: "part\(part)", ticks: Int((seconds - Double(part * 1000)) * 10_000_000),
            bookTicks: Int(seconds * 10_000_000))
    }

    /// Plays from `from` to `to`, seconds into the book, starting `after` seconds past ``start``.
    private func listen(_ journal: BookJournal, from: Double, to: Double, after: Double) {
        for step in stride(from: 0, through: to - from, by: 0.5) {
            journal.heard(book, at: place(from + step), now: start.addingTimeInterval(after + step))
        }
    }

    private func sessions(_ journal: BookJournal) -> [BookSession] {
        journal.save()
        journal.load(book)
        return journal.records[book]?.sessions ?? []
    }

    @Test func aShortPauseAndASkipStayOneSession() throws {
        let journal = BookJournal(folder: folder)
        listen(journal, from: 100, to: 160, after: 0)
        // Paused for two minutes, then skipped 30 seconds forward.
        listen(journal, from: 160, to: 200, after: 180)
        listen(journal, from: 230, to: 250, after: 220)
        let session = try #require(sessions(journal).first)
        #expect(sessions(journal).count == 1)
        #expect(session.from == place(100) && session.to == place(250))
        #expect(session.heardTicks == 120 * Ticks.perSecond)
        #expect(session.started == start)
    }

    @Test func aLongPauseStartsAnother() {
        let journal = BookJournal(folder: folder)
        listen(journal, from: 0, to: 60, after: 0)
        listen(journal, from: 60, to: 90, after: 1000)
        #expect(sessions(journal).map(\.to) == [place(60), place(90)])
    }

    @Test func aJumpKeepsThePlaceItLeft() {
        let journal = BookJournal(folder: folder)
        listen(journal, from: 500, to: 560, after: 0)
        listen(journal, from: 2500, to: 2530, after: 60)
        #expect(sessions(journal).map(\.from) == [place(500), place(2500)])
        #expect(sessions(journal).first?.to == place(560))
    }

    @Test func aSessionRunsOnIntoTheNextPart() {
        let journal = BookJournal(folder: folder)
        listen(journal, from: 980, to: 1020, after: 0)
        #expect(sessions(journal).map(\.to.itemID) == ["part1"])
        #expect(sessions(journal).map(\.heardTicks) == [40 * Ticks.perSecond])
    }

    @Test func aFewSecondsAreNotKept() {
        let journal = BookJournal(folder: folder)
        listen(journal, from: 0, to: 5, after: 0)
        listen(journal, from: 700, to: 730, after: 5)
        #expect(sessions(journal).map(\.from) == [place(700)])
    }

    @Test func savingAsItGoesUpdatesTheSameSession() {
        let journal = BookJournal(folder: folder)
        listen(journal, from: 0, to: 20, after: 0)
        #expect(sessions(journal).count == 1)
        listen(journal, from: 20.5, to: 40, after: 20.5)
        #expect(sessions(journal).map(\.to) == [place(40)])
    }

    @Test func aDeletedSessionDoesNotComeBackWhileListeningGoesOn() throws {
        let journal = BookJournal(folder: folder)
        listen(journal, from: 0, to: 20, after: 0)
        journal.remove(try #require(sessions(journal).first), from: book)
        #expect(sessions(journal).isEmpty)
        listen(journal, from: 20.5, to: 40.5, after: 20.5)
        #expect(sessions(journal).map(\.from) == [place(20.5)])
    }

    @Test func onlyTheLatestSessionsAreKept() {
        let journal = BookJournal(folder: folder)
        for number in 0..<(BookJournal.sessionLimit + 5) {
            listen(journal, from: 0, to: 10, after: Double(number) * 1000)
        }
        #expect(sessions(journal).count == BookJournal.sessionLimit)
        #expect(sessions(journal).first?.started == start.addingTimeInterval(5000))
    }

    @Test func bookmarksKeepTheBooksOrderAndTheirNames() throws {
        let journal = BookJournal(folder: folder)
        journal.addBookmark(at: place(900), in: book, name: "  Dorothea  ")
        let earlier = try #require(journal.addBookmark(at: place(30), in: book))
        let gone = try #require(journal.addBookmark(at: place(1500), in: book))
        journal.rename(earlier, to: "Prelude", in: book)
        journal.remove(gone, from: book)
        #expect(journal.records[book]?.bookmarks.map(\.name) == ["Prelude", "Dorothea"])
    }

    @Test func everythingIsThereNextTime() {
        let journal = BookJournal(folder: folder)
        listen(journal, from: 0, to: 30, after: 0)
        journal.save()
        journal.addBookmark(at: place(12), in: book, name: "Here")
        journal.finishWriting()
        let next = BookJournal(folder: folder)
        next.load(book)
        #expect(next.records[book] == journal.records[book])
        #expect(next.records[book]?.sessions.count == 1)
        next.load("another book")
        #expect(next.records["another book"] == BookRecord())
    }

    @Test func anUnreadableFileIsSetAsideRatherThanLost() throws {
        let journal = BookJournal(folder: folder)
        journal.addBookmark(at: place(12), in: book)
        journal.finishWriting()
        let file = try #require(
            try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).first)
        try Data("not a record".utf8).write(to: file)
        let next = BookJournal(folder: folder)
        next.addBookmark(at: place(20), in: book)
        next.finishWriting()
        #expect(try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).count == 2)
        #expect(next.records[book]?.bookmarks.map(\.place) == [place(20)])
    }

    @Test func aPlaceIsFoundByItsPartOrElseByItsTimeInTheBook() throws {
        let parts: [(id: String?, ticks: Int)] = (0..<3).map { ("part\($0)", 1000 * Ticks.perSecond) }
        let byPart = try #require(place(1500).find(in: parts))
        #expect(byPart.part == 1 && byPart.ticks == 500 * Ticks.perSecond)
        let renumbered: [(id: String?, ticks: Int)] = parts.map { ("new-" + ($0.id ?? ""), $0.ticks) }
        let byTime = try #require(place(2200).find(in: renumbered))
        #expect(byTime.part == 2 && byTime.ticks == 200 * Ticks.perSecond)
        #expect(place(5).find(in: []) == nil)
    }
}
