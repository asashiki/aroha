import Foundation
import Testing
@testable import ArohaCore

// A 24 minute episode: the 90 % line is at 1296. `now` is when the user acts, everything else is relative to it.
private let length = 1440.0
private let now = Date(timeIntervalSince1970: 1_790_000_000)
private let minute = 60.0, hour = 3600.0, day = 86_400.0
private let subject = 400_602

/// Works in a directory of its own.
private struct Scratch {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("aroha-watch-\(UUID().uuidString)")
    func open() -> WorkStore { WorkStore(fileURL: folder.appendingPathComponent("works.sqlite")) }
    func remove() { try? FileManager.default.removeItem(at: folder) }
}

/// The same show on every server, known by its TMDB id.
private func episode(_ number: Int = 3, on server: String = "home", series: String = "s1") -> MediaItem {
    var item = MediaItem(ref: ItemRef(serverId: server, itemId: "\(series)-\(number)"), kind: .episode, title: "第 \(number) 话")
    item.seriesId = series
    item.seriesTitle = "旅"
    item.seriesProviderIds = ["tmdb": "209867"]
    item.parentIndex = 1
    item.index = number
    item.runtime = length
    return item
}

private func reported(_ item: MediaItem, played: Bool, lastPlayed: Date? = nil) -> MediaItem {
    var item = item
    item.user = UserState(played: played, lastPlayed: lastPlayed)
    return item
}

/// What the interface shows when the item's server says this. Showing a result once more must change nothing.
private func shown(_ store: WorkStore, _ item: MediaItem, played: Bool = false, position: Double = 0,
                   lastPlayed: Date? = nil, sourceLocation: SourceLocation = #_sourceLocation) -> UserState {
    let state = store.state(of: item, server: UserState(played: played, position: position, lastPlayed: lastPlayed))
    var again = item
    again.user = state
    let repeated = store.state(of: again, server: state)
    #expect(repeated == state, sourceLocation: sourceLocation)
    return state
}

private func linkToBangumi(_ store: WorkStore) {
    store.link(WorkPlace(server: "home", series: "s1", season: 1), subject: subject, origin: .manual,
               seriesIDs: ["tmdb": "209867"])
}

/// How often the rule was reported while these stretches were played in quarter-second batches, with a jump between them.
private func passes(_ stretches: ClosedRange<Double>..., speed: Double = 1, duration: Double = length) -> Int {
    var gate = WatchGate()
    var count = 0
    for stretch in stretches {
        var position = stretch.lowerBound
        while position < stretch.upperBound {
            let next = min(stretch.upperBound, position + 0.25 * speed)
            if gate.played(from: position, to: next, wall: (next - position) / speed, duration: duration) { count += 1 }
            position = next
        }
    }
    return count
}

// MARK: The 90 % rule

@Test func watchedNeedsFiveSecondsBeyondNinetyPercent() {
    let below = passes(1200...1295.75)
    let atTheLine = passes(1200...1296)
    let tooShort = passes(1200...1300.75)
    let enough = passes(1200...1301)
    let toTheEnd = passes(0...length)
    #expect(below == 0)
    #expect(atTheLine == 0)
    #expect(tooShort == 0)
    #expect(enough == 1)
    #expect(toTheEnd == 1)
}

@Test func draggingBeyondNinetyPercentCountsOnlyOncePlayedOn() {
    let dragged = passes(0...300, 1400...1404.75)
    let playedOn = passes(0...300, 1400...1405)
    let draggedToTheEnd = passes(0...300, 1438...length)
    #expect(dragged == 0)
    #expect(playedOn == 1)
    #expect(draggedToTheEnd == 0)
}

@Test func pausesAddNothingAndLoseNothing() {
    var gate = WatchGate()
    let paused = gate.played(from: 1300, to: 1300, wall: 600, duration: length)
    let inTwoParts = passes(1290...1299, 1299...1301)
    #expect(!paused)
    #expect(!gate.passed)
    #expect(inTwoParts == 1)
}

@Test func theRuleCountsRealSecondsAtDoubleSpeed() {
    let tooShort = passes(1290...1305.5, speed: 2)
    let enough = passes(1290...1306, speed: 2)
    #expect(tooShort == 0)
    #expect(enough == 1)
}

@Test func shortClipsNeedHalfOfWhatIsLeft() {
    let tooShort = passes(0...18.75, duration: 20)
    let enough = passes(0...19, duration: 20)
    let draggedToTheEnd = passes(0...5, 19.5...20, duration: 20)
    #expect(tooShort == 0)
    #expect(enough == 1)
    #expect(draggedToTheEnd == 0)
}

@Test func serversHearNothingBeyondNinetyPercentUntilTheRuleIsMet() {
    let held = WatchGate.reportable(1400, duration: length, passed: false)
    #expect(held < length * 0.9)
    #expect(held > length * 0.88)
    #expect(WatchGate.reportable(500, duration: length, passed: false) == 500)
    #expect(WatchGate.reportable(1400, duration: length, passed: true) == 1400)
    #expect(WatchGate.reportable(1400, duration: 0, passed: false) == 1400)
    #expect(WatchGate.reportable(1400, duration: .nan, passed: false) == 1400)
}

// MARK: Watched anywhere

@Test func watchedOnAnotherServerShowsHere() {
    let scratch = Scratch()
    defer { scratch.remove() }
    let store = scratch.open()
    let before = shown(store, episode())
    store.noteServerState([reported(episode(on: "attic", series: "x9"), played: true, lastPlayed: now - day)], at: now)
    let after = shown(store, episode())
    let next = shown(store, episode(4))
    #expect(!before.played)
    #expect(after.played)
    #expect(!next.played)
}

@Test func watchedOnBangumiShowsOnEveryServer() {
    let scratch = Scratch()
    defer { scratch.remove() }
    let store = scratch.open()
    linkToBangumi(store)
    store.noteBangumi(subject: subject, watched: [3], known: Set(1...12), at: now)
    let here = shown(store, episode())
    let there = shown(store, episode(on: "attic", series: "x9"))
    let next = shown(store, episode(4))
    #expect(here.played)
    #expect(there.played)
    #expect(!next.played)
}

@Test func finishedInArohaShowsOnEveryServerAndAfterReopening() {
    let scratch = Scratch()
    defer { scratch.remove() }
    scratch.open().recordFinished(episode(), at: now)
    let store = scratch.open()
    let here = shown(store, episode())
    let there = shown(store, episode(on: "attic", series: "x9"))
    #expect(here.played)
    #expect(there.played)
}

// MARK: Taken back by hand

@Test func takingAMarkBackStandsAgainstEverythingOlder() {
    let scratch = Scratch()
    defer { scratch.remove() }
    let store = scratch.open()
    let here = episode(), there = episode(on: "attic", series: "x9")
    linkToBangumi(store)
    store.noteBangumi(subject: subject, watched: [3], known: Set(1...12), at: now - day)
    store.noteServerState([reported(there, played: true, lastPlayed: now - day)], at: now - hour)
    store.recordFinished(here, at: now - day)
    store.setWatched([here], false, at: now)

    // Nobody has heard of it yet.
    let sameServer = shown(store, here, played: true, lastPlayed: now - day)
    let otherServer = shown(store, there, played: true, lastPlayed: now - day)
    #expect(!sameServer.played)
    #expect(!otherServer.played)

    // Everybody repeats the old story later on.
    store.noteServerState([reported(here, played: true, lastPlayed: now - day),
                           reported(there, played: true, lastPlayed: now - day)],
                          at: now + hour)
    store.noteBangumi(subject: subject, watched: [3], known: Set(1...12), at: now + hour)
    store.importFinished([(media: ViewingMedia.library(here, userID: "u"), date: now - 2 * day, watched: true)])
    store.recordFinished(here, at: now - minute)
    let repeated = shown(store, here, played: true, lastPlayed: now - day)
    #expect(!repeated.played)
    #expect(store.pending().map(\.watched) == [false])

    store.forgetBangumi()
    store.noteBangumi(subject: subject, watched: [3], known: Set(1...12), at: now + day)
    let otherAccount = shown(store, here)
    let reopened = shown(scratch.open(), here, played: true, lastPlayed: now - day)
    #expect(!otherAccount.played)
    #expect(!reopened.played)
}

@Test func beingUnwatchedBeforeTheMarkWasTakenBackProvesNothing() {
    let scratch = Scratch()
    defer { scratch.remove() }
    let store = scratch.open()
    let here = episode(), there = episode(on: "attic", series: "x9")
    linkToBangumi(store)
    store.recordProgress(here, position: 60, duration: length, at: now - 3 * day)
    store.noteServerState([reported(there, played: false)], at: now - 2 * day)
    store.noteBangumi(subject: subject, watched: [], known: [3], at: now - 2 * day)
    store.noteServerState([reported(there, played: true, lastPlayed: now - day)], at: now - hour)
    store.noteBangumi(subject: subject, watched: [3], known: [3], at: now - hour)
    let before = shown(store, here)
    store.setWatched([here], false, at: now)
    let after = shown(store, here)
    #expect(before.played)
    #expect(!after.played)
}

@Test func aSourceSeenUnwatchedAndThenWatchedCountsAgain() {
    let scratch = Scratch()
    defer { scratch.remove() }
    let store = scratch.open()
    linkToBangumi(store)
    for (number, item) in [(3, episode(3)), (4, episode(4)), (5, episode(5))] {
        store.setWatched([item], false, at: now)
        store.noteBangumi(subject: subject, watched: [number], known: [number], at: now + minute)
    }
    // 3: its own server. 4: another server. 5: Bangumi. None of them has a play date to go by.
    store.noteServerState([reported(episode(3), played: false),
                           reported(episode(4, on: "attic", series: "x9"), played: false)],
                          at: now + hour)
    store.noteBangumi(subject: subject, watched: [3, 4], known: [3, 4, 5], at: now + hour)
    let cleared = [3, 4, 5].map { shown(store, episode($0)).played }
    store.noteServerState([reported(episode(4, on: "attic", series: "x9"), played: true)], at: now + day)
    store.noteBangumi(subject: subject, watched: [3, 4, 5], known: [3, 4, 5], at: now + day)
    let own = shown(store, episode(3), played: true)
    let other = shown(store, episode(4))
    let bangumi = shown(store, episode(5))
    #expect(cleared == [false, false, false])
    #expect(own.played)
    #expect(other.played)
    #expect(bangumi.played)
}

@Test func onlyAPlayClearlyLaterElsewhereCounts() {
    let scratch = Scratch()
    defer { scratch.remove() }
    let store = scratch.open()
    store.setWatched([episode()], false, at: now)
    let there = episode(on: "attic", series: "x9")
    // Clocks differ a little.
    store.noteServerState([reported(there, played: true, lastPlayed: now + minute)], at: now + hour)
    let close = shown(store, episode())
    store.noteServerState([reported(there, played: true, lastPlayed: now + 2 * hour)], at: now + 3 * hour)
    let later = shown(store, episode())
    #expect(!close.played)
    #expect(later.played)
}

@Test func aPartialReplayInArohaIsNotAPlayElsewhere() {
    let scratch = Scratch()
    defer { scratch.remove() }
    let store = scratch.open()
    let here = episode()
    store.setWatched([here], false, at: now)
    // Plex keeps its old mark and only moves the date.
    store.recordStarted(reported(here, played: true, lastPlayed: now - day), at: now + day)
    store.recordProgress(here, position: 300, duration: length, at: now + day + 5 * minute)
    let state = shown(store, here, played: true, position: 300, lastPlayed: now + day + 5 * minute + 20)
    #expect(!state.played)
    #expect(state.position == 300)
}

@Test func finishingItAgainAfterTakingItBackCounts() {
    let scratch = Scratch()
    defer { scratch.remove() }
    let store = scratch.open()
    store.setWatched([episode()], false, at: now)
    store.recordFinished(episode(), at: now + hour)
    let state = shown(store, episode())
    #expect(state.played)
    #expect(store.pending().map(\.watched) == [true])
}

// MARK: Resume

@Test func resumeTakesTheNewestPosition() {
    let scratch = Scratch()
    defer { scratch.remove() }
    let store = scratch.open()
    store.recordProgress(episode(), position: 600, duration: length, at: now)
    let localIsNewer = shown(store, episode(), position: 900, lastPlayed: now - hour)
    let serverIsNewer = shown(store, episode(), position: 900, lastPlayed: now + hour)
    let otherServer = shown(store, episode(on: "attic", series: "x9"))
    #expect(localIsNewer.position == 600)
    #expect(localIsNewer.lastPlayed == now)
    #expect(serverIsNewer.position == 900)
    #expect(serverIsNewer.lastPlayed == now + hour)
    #expect(otherServer.position == 600)
}

@Test func ourOwnReportComingBackDoesNotMoveThePosition() {
    let scratch = Scratch()
    defer { scratch.remove() }
    let store = scratch.open()
    store.recordProgress(episode(), position: 1325, duration: length, at: now)
    let told = WatchGate.reportable(1325, duration: length, passed: false)
    let clamped = shown(store, episode(), position: told, lastPlayed: now + 5)
    let elsewhere = shown(store, episode(), position: 1000, lastPlayed: now + 30)
    #expect(clamped.position == 1325)
    #expect(elsewhere.position == 1000)
}

@Test(arguments: [true, false])
func aManualMarkClearsOlderPositions(watched: Bool) {
    let scratch = Scratch()
    defer { scratch.remove() }
    let store = scratch.open()
    store.recordProgress(episode(), position: 600, duration: length, at: now - hour)
    store.setWatched([episode()], watched, at: now)
    let local = shown(store, episode())
    let server = shown(store, episode(), position: 700, lastPlayed: now - minute)
    store.recordProgress(episode(), position: 200, duration: length, at: now + hour)
    let playedSince = shown(store, episode())
    #expect(local.position == 0)
    #expect(server.position == 0)
    #expect(playedSince.position == 200)
    #expect(playedSince.played == watched)
}

// MARK: Watching again

@Test func replayingAWatchedEpisodeKeepsItWatched() {
    let scratch = Scratch()
    defer { scratch.remove() }
    let store = scratch.open()
    store.recordFinished(episode(), at: now - day)
    store.recordStarted(episode(), at: now - minute)
    store.recordProgress(episode(), position: 576, duration: length, at: now)
    let partWay = shown(store, episode(), position: 576, lastPlayed: now - minute)
    store.recordProgress(episode(), position: 1400, duration: length, at: now + hour)
    let nearTheEnd = shown(store, episode())
    #expect(partWay.played)
    #expect(partWay.position == 576)
    #expect(nearTheEnd.played)
    #expect(nearTheEnd.position == 0)
}

@Test func aServerClearingItsMarkAtTheStartLosesNothing() {
    let scratch = Scratch()
    defer { scratch.remove() }
    let store = scratch.open()
    store.recordStarted(reported(episode(), played: true, lastPlayed: now - day), at: now)
    let cleared = shown(store, episode(), lastPlayed: now)
    #expect(cleared.played)
    #expect(store.pending().isEmpty)

    // What the user took back is not picked up again from a server that has not heard of it.
    store.setWatched([episode()], false, at: now + hour)
    store.recordStarted(reported(episode(), played: true, lastPlayed: now - day), at: now + day)
    let takenBack = shown(store, episode(), lastPlayed: now + day)
    #expect(!takenBack.played)
}

// MARK: Not ours to decide

@Test func seriesSeasonsAndMusicComeBackUnchanged() {
    let scratch = Scratch()
    defer { scratch.remove() }
    let store = scratch.open()
    store.recordFinished(episode(), at: now)
    store.recordProgress(episode(), position: 600, duration: length, at: now + minute)

    var series = MediaItem(ref: ItemRef(serverId: "home", itemId: "s1"), kind: .series, title: "旅")
    series.providerIds = ["tmdb": "209867"]
    var season = MediaItem(ref: ItemRef(serverId: "home", itemId: "s1-season"), kind: .season, title: "第 1 季")
    season.seriesId = "s1"
    season.index = 1
    season.seriesProviderIds = ["tmdb": "209867"]
    let track = MediaItem(ref: ItemRef(serverId: "home", itemId: "s1-3"), kind: .track, title: "曲")
    let given = UserState(played: false, favorite: true, position: 42, playCount: 2, unplayedCount: 11, lastPlayed: now - day)
    for item in [series, season, track] {
        let state = store.state(of: item, server: given)
        #expect(state == given, "\(item.kind)")
    }
}
