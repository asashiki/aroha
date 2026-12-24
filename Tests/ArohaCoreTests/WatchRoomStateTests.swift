import Foundation
import Testing
@testable import ArohaCore

private let now = 1_798_118_400_000.0
private let show = WatchMedia(title: "青之箱", episode: 3, bangumi: .init(subject: 548_156, episode: 3), duration: 1420)

private func state(_ id: String, base: String? = nil, seat: Int = 1, _ change: Set<WatchRoomState.Change> = [], media: WatchMedia = show,
                   position: Double = 100, at: Double = now, speed: Double = 1, paused: Bool = false, wait: [Int] = [], skip: [Int] = [])
    -> WatchRoomState {
    WatchRoomState(seat: seat, id: id, base: base, change: change, media: media, position: position, at: at, speed: speed, paused: paused,
                   wait: wait, skip: skip)
}

@Suite struct WatchRoomStateTests {
    // MARK: Is it the same episode

    @Test func onlyAnIDSaysSame() {
        let tmdb = WatchMedia(title: "Blue Box", episode: 3, tmdb: .tv(id: 9, season: 2, episode: 3))
        #expect(show.match(WatchMedia(title: "Ao no Hako", bangumi: .init(subject: 548_156, episode: 3))) == .same)
        #expect(tmdb.match(WatchMedia(title: "?", tmdb: .tv(id: 9, season: 2, episode: 3))) == .same)
        #expect(show.match(WatchMedia(title: "青之箱 ", episode: 3)) == .unsure)
        #expect(show.match(WatchMedia(title: "青之箱", episode: 4)) == .different)
        // The same numbers of another show, which the old version took for the same episode.
        #expect(tmdb.match(WatchMedia(title: "Other", episode: 3, tmdb: .tv(id: 10, season: 2, episode: 3))) == .different)
        #expect(WatchMedia(title: "", episode: 3).match(WatchMedia(title: "", episode: 3)) == .different)
        // IDs that disagree outweigh an equal title.
        #expect(show.match(WatchMedia(title: "青之箱", episode: 3, bangumi: .init(subject: 1, episode: 3))) == .different)
        #expect(WatchMedia(title: "a", tmdb: .movie(id: 9)).match(tmdb) == .different)
    }

    // MARK: What arrives from others

    @Test func numbersAreBroughtIntoRange() throws {
        let json = #"""
        {"v":1,"k":"state","seat":1,"id":"x","base":"y","change":["paused","dance","position"],
         "media":{"title":"a\u0007\u202Eb","episode":-4,"tmdb":["tv",1,2,3],"duration":-5},
         "position":1e300,"at":5,"speed":0,"paused":true,"wait":[4,9,-1,2,2],"skip":[]}
        """#
        let decoded = try JSONDecoder().decode(WatchRoomState.self, from: Data(json.utf8))
        #expect(decoded.position == 360_000 && decoded.speed == 0.25 && decoded.wait == [2, 4])
        #expect(decoded.change == [.paused, .position])
        #expect(decoded.media == WatchMedia(title: "ab", tmdb: .tv(id: 1, season: 2, episode: 3)))
        #expect(decoded.arrived(from: 2, now: now) == nil)
        #expect(decoded.arrived(from: 1, now: now)?.at == now)
        #expect(state("x", at: now + 4999).arrived(from: 1, now: now)?.at == now + 4999)
    }

    @Test(arguments: [
        (#""position":1"#, #""position":1e999"#), (#""position":1"#, #""position":null"#), (#""id":"x""#, #""id":"""#),
        (#""id":"x""#, "\"id\":\"\(String(repeating: "é", count: 33))\""), (#""paused":true"#, #""paused":1"#),
        (#""title":"a""#, #""title":7"#), (#""seat":1"#, #""seat":1.5"#), (#""tmdb":["movie",1]"#, #""tmdb":["disc",1]"#),
    ])
    func malformedStatesAreDropped(good: String, bad: String) throws {
        let json = #"{"seat":1,"id":"x","media":{"title":"a","tmdb":["movie",1]},"position":1,"at":1,"speed":1,"paused":true}"#
        _ = try JSONDecoder().decode(WatchRoomState.self, from: Data(json.utf8))
        #expect(throws: (any Error).self) {
            try JSONDecoder().decode(WatchRoomState.self, from: Data(json.replacingOccurrences(of: good, with: bad).utf8))
        }
    }

    @Test func ownNumbersAreCleanedToo() throws {
        #expect(WatchMedia(title: "a", episode: -1, duration: .infinity) == WatchMedia(title: "a"))
        let snapshot = WatchSnapshot(position: .nan, duration: .nan, speed: .infinity)
        #expect(snapshot == WatchSnapshot(position: 0, duration: nil, speed: 1))
    }

    @Test func wireForm() throws {
        var sent = state("x", [.speed, .paused], media: WatchMedia(title: "a", bangumi: .init(subject: 7, episode: 3), tmdb: .movie(id: 5)))
        sent.rebased = true
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let text = String(decoding: try encoder.encode(sent), as: UTF8.self)
        #expect(text == #"{"at":1798118400000,"change":["paused","speed"],"id":"x","media":{"bangumi":[7,3],"title":"a","tmdb":["movie",5]},"paused":false,"position":100,"seat":1,"skip":[],"speed":1,"wait":[]}"#)
    }

    // MARK: Messages that crossed

    @Test func aWaitDoesNotUndoAPause() {
        let paused = WatchRoomState.merge(state("a"), state("b", base: "a", [.paused], position: 101, at: now + 1000, paused: true), now: now + 1000)
        // Computed before the pause arrived.
        let merged = WatchRoomState.merge(paused, state("c", base: "a", seat: 2, [.wait], position: 101.1, at: now + 1100, wait: [2]), now: now + 1150)
        #expect(merged.paused && merged.wait == [2] && merged.position == 101 && merged.id == "c")
        #expect(merged.rebased, "the server only has the last message, so this must be repaired")
        let repair = state("d", base: "c", seat: 2, [], position: 101, at: now + 1300, paused: true, wait: [2])
        #expect(WatchRoomState.merge(merged, repair, now: now + 1300) == repair)
    }

    @Test func seekAndPauseBothSurvive() {
        let sought = state("b", base: "a", [.position], position: 500, at: now + 300)
        let paused = state("c", base: "a", seat: 2, [.paused], position: 100.1, at: now + 100, paused: true)
        let merged = WatchRoomState.merge(WatchRoomState.merge(state("a"), sought, now: now), paused, now: now + 150)
        #expect(merged.paused && merged.position == 500)
    }

    @Test func aSeekInTheOldEpisodeIsVoid() {
        let next = WatchMedia(title: "青之箱", episode: 4, bangumi: .init(subject: 548_156, episode: 4))
        let opened = state("b", base: "a", [.media], media: next, position: 0, wait: [1, 2])
        let merged = WatchRoomState.merge(opened, state("c", base: "a", seat: 2, [.position, .speed], position: 900, speed: 2), now: now + 100)
        #expect(merged.media == next && merged.position == 0 && merged.speed == 2 && merged.wait == [1, 2])
        // The other way round the new speed is kept as well.
        let faster = WatchRoomState.merge(state("a"), state("d", base: "a", [.speed], speed: 2), now: now)
        #expect(WatchRoomState.merge(faster, state("e", base: "a", seat: 2, [.media], media: next, position: 0), now: now).speed == 2)
    }

    @Test func twoWhoAreReadyAtOnceStartTheRoom() {
        let waiting = state("a", wait: [1, 2])
        let first = WatchRoomState.merge(waiting, state("b", base: "a", [.wait], at: now + 1000, wait: [2]), now: now + 1000)
        let second = WatchRoomState.merge(first, state("c", base: "a", seat: 2, [.wait], at: now + 1010, wait: [1]), now: now + 1050)
        #expect(second.wait.isEmpty && second.position == 100 && second.at == now + 1350)
    }
}
