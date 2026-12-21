import Foundation
import JellyfinAPI
import Testing

@testable import SerafinCore

@Suite struct JamMessagesTests {
    private func json(_ report: JamReport) throws -> [String: Any] {
        let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(report))
        return try #require(object as? [String: Any])
    }

    @Test func songKeepsWhatThePlayerNeeds() throws {
        var song = BaseItemDto(id: "a1", name: "Song", type: .audio)
        song.artistItems = [NameIDPair(id: "b1", name: "Singer")]
        song.albumArtists = [NameIDPair(id: "b2", name: "Band")]
        song.albumID = "c1"
        song.album = "Album"
        song.albumPrimaryImageTag = "tag"
        song.runTimeTicks = 600_000_000
        let sent = try #require(JamItem(song))
        #expect(sent.type == "song")
        #expect(sent.img == "c1")
        let back = try #require(try JSONDecoder().decode(JamItem.self, from: JSONEncoder().encode(sent)).item)
        #expect(back.id == "a1")
        #expect(back.type == .audio)
        #expect(back.artistItems?.first?.id == "b1")
        #expect(back.albumArtist == "Band")
        #expect(back.albumPrimaryImageTag == "tag")
        #expect(back.runTimeTicks == 600_000_000)
    }

    @Test func onlyMusicIsShared() {
        #expect(JamItem(BaseItemDto(id: "a1", name: "Film", type: .movie)) == nil)
        #expect(JamItem(BaseItemDto(id: "a1", name: "Book", type: .audioBook)) == nil)
    }

    @Test func itemWithAnOddIDIsRefused() throws {
        let data = Data(#"{"id":"../x","type":"song","name":"Song"}"#.utf8)
        #expect(try JSONDecoder().decode(JamItem.self, from: data).item == nil)
    }

    @Test func readsTheServicesMessages() throws {
        let start = Data(#"{"t":"jam","code":"abcdefghijklmnopqrstuvwx","key":"k","expires":60}"#.utf8)
        #expect(
            JamEvent(start)
                == .started(code: "abcdefghijklmnopqrstuvwx", key: "k", expires: Date(timeIntervalSince1970: 60)))
        #expect(JamEvent(Data(#"{"t":"jam","code":"../../evil/address/x","key":"k"}"#.utf8)) == nil)
        #expect(
            JamEvent(Data(#"{"t":"guests","guests":[{"id":"g","name":"Tess"}]}"#.utf8))
                == .guests([JamGuest(id: "g", name: "Tess")]))
        #expect(
            JamEvent(Data(#"{"t":"changed","what":"favourite","item":"a1","on":true}"#.utf8))
                == .favourite(item: "a1", on: true))
        #expect(JamEvent(Data(#"{"t":"something new"}"#.utf8)) == nil)
        let play = Data(
            #"{"t":"cmd","cid":"g/1","guest":"g","name":"Tess","a":"play","songs":[{"id":"a1","type":"song","name":"S"}],"start":0,"shuffle":true}"#
                .utf8)
        guard case .command(let command) = JamEvent(play) else {
            Issue.record("Not a command")
            return
        }
        #expect(command.action == "play")
        #expect(command.songs.map(\.id) == ["a1"])
        #expect(command.shuffle)
        #expect(command.cid == "g/1")
    }

    @Test func reportsHaveTheNamesTheServiceReads() throws {
        var now = JamNow()
        now.repeat = "all"
        now.song = "a1"
        let sent = try #require(try json(.now(now))["now"] as? [String: Any])
        #expect(sent["repeat"] as? String == "all")
        #expect(sent["song"] as? String == "a1")
        let queue = try json(.queue(index: 2, ids: ["a", "b"]))
        #expect(queue["t"] as? String == "queue")
        #expect(queue["index"] as? Int == 2)
        #expect(queue["ids"] as? [String] == ["a", "b"])
        #expect(try json(.hello(code: nil, key: nil)).keys.sorted() == ["t"])
    }

    private func command(index: Int, item: String) throws -> JamCommand {
        let text = #"{"t":"cmd","cid":"1","a":"jump","index":\#(index),"item":"\#(item)"}"#
        return try JSONDecoder().decode(JamCommand.self, from: Data(text.utf8))
    }

    @Test func tapFindsItsSongAfterTheQueueMoves() throws {
        #expect(try command(index: 1, item: "b").place(in: ["a", "b", "c"]) == 1)
        // The first song has gone since the guest's page last heard.
        #expect(try command(index: 2, item: "c").place(in: ["b", "c", "d"]) == 1)
        // The same song is queued twice: the copy nearest to the tap.
        #expect(try command(index: 4, item: "a").place(in: ["a", "b", "c", "a"]) == 3)
        #expect(try command(index: 0, item: "z").place(in: ["a", "b"]) == nil)
    }

    @Test func guestsAreToldAboutJumpsButNotTheClock() {
        var last = JamNow()
        last.active = true
        last.playing = true
        last.ms = 10_000
        last.length = 200_000
        var now = last
        now.ms = 13_000
        #expect(!now.differs(from: last, elapsed: 3))
        now.ms = 60_000
        #expect(now.differs(from: last, elapsed: 3))
        now.ms = 13_000
        now.shuffled = true
        #expect(now.differs(from: last, elapsed: 3))
    }

    @Test func sleepTimerCountingDownIsNotAChange() {
        var last = JamNow()
        last.sleep = 900
        var now = last
        now.sleep = 895
        #expect(!now.differs(from: last, elapsed: 5))
        now.sleep = 0
        #expect(now.differs(from: last, elapsed: 5))
    }

    @Test func linkUsesTheAddressThatWorksAnywhere() throws {
        let home = try #require(URL(string: "http://192.168.1.20:8096"))
        let away = try #require(URL(string: "https://media.example.com/jellyfin"))
        #expect(JamService.ordered([home, away]) == [away, home])
        let service = JamService(root: try #require(JamService.root(of: away)))
        #expect(service.link(code: "abc").absoluteString == "https://media.example.com/jam/abc")
        #expect(service.worksAnywhere)
    }
}
