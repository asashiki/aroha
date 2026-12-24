import Foundation
import Testing
@testable import ArohaCore

/// Which work something is. Frieren is the running example: TMDB 209867 holds both seasons as one, Bangumi has a subject
/// for each, and the second one's first chapter is ep 1 but sort 29.
@Suite final class WorkIdentityTests {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("aroha-identity-\(UUID().uuidString)", isDirectory: true)
    private let start = Date(timeIntervalSince1970: 1_790_000_000)
    private let tmdb = ["tmdb": "209867"]
    private let first = 400_602, second = 515_759

    deinit { try? FileManager.default.removeItem(at: folder) }

    private func open(map: URL? = nil) -> WorkStore {
        WorkStore(fileURL: folder.appendingPathComponent("works.sqlite"), savedMap: map)
    }

    private func episode(_ number: Int, season: Int = 1, of series: String = "old", on server: String = "home",
                         title: String = "葬送的芙莉莲", ids: [String: String] = [:]) -> MediaItem {
        var item = MediaItem(ref: ItemRef(serverId: server, itemId: "\(series)-\(season)-\(number)"), kind: .episode, title: "第 \(number) 话")
        item.seriesId = series
        item.seriesTitle = title
        item.parentIndex = season
        item.index = number
        item.seriesProviderIds = ids
        return item
    }

    private func place(_ item: MediaItem) -> WorkPlace {
        WorkPlace(server: item.ref.serverId, series: item.seriesId ?? "", season: item.parentIndex)
    }

    private func played(_ item: MediaItem, _ store: WorkStore) -> Bool { store.state(of: item, server: UserState()).played }

    private func work(ofRecord item: MediaItem, _ store: WorkStore) -> WorkID {
        store.index.resolve(ViewingMedia.library(item, userID: "me")).work
    }

    // MARK: Order

    @Test func eachSourceBeatsTheNext() {
        let store = open()
        let item = episode(3, ids: tmdb), away = WorkPlace(server: "away", series: "x", season: 1)
        let told = episode(3, ids: tmdb.merging(["bangumi": "2"]) { $1 })
        func expect(_ item: MediaItem, _ subject: Int, _ origin: LinkOrigin, _ line: SourceLocation = #_sourceLocation) {
            #expect(store.match(item)?.subject == subject, sourceLocation: line)
            #expect(store.match(item)?.origin == origin, sourceLocation: line)
        }
        #expect(store.link(place(item), subject: 5, origin: .title, seriesIDs: tmdb))
        expect(item, 5, .title)
        #expect(store.link(away, subject: 4, origin: .server, seriesIDs: tmdb))
        expect(item, 4, .external)
        #expect(store.link(place(item), subject: 3, origin: .saved, seriesIDs: tmdb))
        expect(item, 3, .saved)
        // Only the user can have made a saved link differ from the server's id, so it stands, as a correction.
        expect(told, 3, .saved)
        store.ensure(told)
        expect(item, 3, .manual)
        #expect(store.undoCorrection(place(item)))
        expect(told, 2, .server)
        expect(item, 2, .server) // remembered, also for a caller that lacks the id
        #expect(store.link(place(item), subject: 1, origin: .manual, seriesIDs: tmdb))
        expect(told, 1, .manual)
        expect(item, 1, .manual)
    }

    @Test func nothingAutomaticMovesACorrection() {
        let store = open()
        let told = episode(3, ids: tmdb.merging(["bangumi": "2"]) { $1 })
        #expect(store.link(place(told), subject: 1, origin: .manual, seriesIDs: tmdb))
        store.ensure(told)
        #expect(store.match(told)?.subject == 1)
        store.link(place(told), subject: 3, origin: .saved, seriesIDs: tmdb)
        store.link(WorkPlace(server: "away", series: "x", season: 1), subject: 4, origin: .server, seriesIDs: tmdb)
        store.link(place(told), subject: 5, origin: .title, seriesIDs: tmdb)
        #expect(store.match(told)?.subject == 1)
        // Below it waits the saved link, which differs from the server's id and so is a correction too.
        #expect(store.undoCorrection(place(told)))
        #expect(store.match(told)?.subject == 3)
        #expect(store.undoCorrection(place(told)))
        #expect(store.match(told)?.subject == 2)
        #expect(!store.hasCorrection(place(told)))
    }

    @Test func savedMapIsReadOnceAndLeftAlone() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let map = folder.appendingPathComponent("bangumi_map.json")
        let data = try JSONEncoder().encode(["home/old#2": second, "old#1": 7])
        try data.write(to: map)
        var store = open(map: map)
        let match = try #require(store.match(episode(1, season: 2)))
        #expect(match.subject == second && match.origin == .saved)
        #expect(store.match(episode(1))?.subject == nil) // names no server: not for the store to guess
        let rows = store.aliases(of: match.work)
        store = open(map: map)
        #expect(store.aliases(of: match.work).count == rows.count)
        #expect(store.match(episode(1, season: 2))?.work == match.work)
        #expect(try Data(contentsOf: map) == data)
    }

    // MARK: One work or two

    @Test func oneShowOnTwoServersAndAfterARebuildIsOneWork() {
        let store = open()
        let copies = [episode(1, ids: tmdb), episode(1, of: "x", on: "away", ids: tmdb), episode(1, of: "new", ids: tmdb)]
        for copy in copies { store.ensure(copy) }
        #expect(Set(copies.compactMap { store.match($0)?.work }).count == 1)
        #expect(copies.allSatisfy { store.match($0)?.isStored == true })

        // Bangumi gets known through one of them.
        #expect(store.link(place(copies[0]), subject: first, origin: .title, seriesIDs: tmdb))
        #expect(copies.allSatisfy { store.match($0)?.subject == first })
        #expect(Set(copies.compactMap { store.match($0)?.work }).count == 1)
        #expect(Set(copies.map { work(ofRecord: $0, store) }).count == 1)
    }

    @Test func aCopyWithBothIdsJoinsTheOthers() {
        let store = open()
        let a = episode(1, of: "a", ids: ["tmdb": "1"]), b = episode(1, of: "b", on: "away", ids: ["tvdb": "5"])
        store.ensure(a)
        store.ensure(b)
        #expect(store.match(a)?.work != store.match(b)?.work)
        store.ensure(episode(1, of: "c", on: "third", ids: ["tmdb": "1", "tvdb": "5"]))
        #expect(store.match(a)?.work == store.match(b)?.work)
        #expect(open().match(a)?.work == open().match(b)?.work)
    }

    @Test func twoShowsWithOneTitleStayTwo() {
        let store = open()
        let anime = episode(1, of: "anime", title: "海贼王", ids: ["tmdb": "37854"])
        let live = episode(1, of: "live", title: "海贼王", ids: ["tmdb": "111110"])
        let bare = episode(1, of: "bare", title: "海贼王")
        for item in [anime, live, bare] { store.ensure(item) }
        #expect(Set([anime, live, bare].compactMap { store.match($0)?.work }).count == 3)

        let old = ViewingMedia(id: "old", title: "第 1 话", kind: "episode", seriesID: "digest", seriesTitle: "海贼王", season: 1, episode: 1)
        #expect(!store.index.resolve(old).isStored) // could be any of them

        // A title search finds the anime for both. It already belongs to another TMDB show.
        #expect(store.link(place(anime), subject: 975, origin: .title, seriesIDs: ["tmdb": "37854"]))
        #expect(!store.link(place(live), subject: 975, origin: .title, seriesIDs: ["tmdb": "111110"]))
        #expect(store.match(live)?.subject == nil)
        #expect(store.link(WorkPlace(server: "away", series: "x", season: 1), subject: 975, origin: .title, seriesIDs: ["tmdb": "37854"]))
    }

    @Test func anOldRecordJoinsTheOnlyShowOfItsTitle() {
        let store = open()
        let item = episode(1, ids: tmdb)
        store.ensure(item)
        store.link(place(item), subject: first, origin: .title, seriesIDs: tmdb)
        let old = ViewingMedia(id: "old", title: "第 1 话", kind: "episode", seriesID: "digest", seriesTitle: "葬送的芙莉莲", season: 1, episode: 1)
        let match = store.index.resolve(old)
        #expect(match.work == store.match(item)?.work)
        #expect(match.origin == .sameTitle) // never good enough to write by
    }

    // MARK: Corrections

    @Test func undoGoesBackOneCorrectionAtATime() {
        let item = episode(1), here = place(item)
        var store = open()
        #expect(store.link(here, subject: 10, origin: .title))
        for subject in [1, 2, 1] { #expect(store.link(here, subject: subject, origin: .manual)) }
        for expected in [1, 2, 1] {
            store = open() // each step has to survive a restart
            #expect(store.match(item)?.subject == expected)
            #expect(store.hasCorrection(here))
            #expect(store.undoCorrection(here))
        }
        #expect(store.match(item)?.subject == 10)
        #expect(!store.hasCorrection(here))
        #expect(!store.undoCorrection(here))
    }

    @Test func undoTakesTheRangesFoundUnderACorrectionWithIt() {
        let store = open()
        let late = episode(30), here = place(late)
        #expect(store.link(here, subject: 10, origin: .saved))
        #expect(store.link(here, subject: first, origin: .manual))
        #expect(store.link(here, subject: second, origin: .title, episodes: 29...38, offset: 28))
        #expect(store.match(late)?.subject == second && store.match(late)?.episode == 2)
        #expect(store.match(late)?.origin == .manual) // part of the correction, not a title match
        #expect(store.undoCorrection(here))
        #expect(store.match(late)?.subject == 10 && store.match(late)?.episode == 30)
        #expect(store.places(subject: second).isEmpty)

        // The range of the automatic link gives way to a correction and returns with the undo.
        #expect(store.link(here, subject: second, origin: .title, episodes: 29...38, offset: 28))
        #expect(store.link(here, subject: 11, origin: .manual))
        #expect(store.match(late)?.subject == 11 && store.match(late)?.episode == 30)
        #expect(store.undoCorrection(here))
        #expect(store.match(late)?.subject == second && store.match(late)?.episode == 2)
    }

    /// A correction goes with the show: to another server, and to a rebuilt library that reports the same wrong id.
    @Test func aCorrectionHoldsOnOtherServersAndAfterARebuild() {
        let told = tmdb.merging(["bangumi": "9"]) { $1 }
        let old = episode(1, ids: told), away = episode(1, of: "x", on: "away", ids: told), new = episode(1, of: "new", ids: told)
        var store = open()
        store.ensure(old)
        store.ensure(away)
        #expect(store.link(place(old), subject: first, origin: .manual, seriesIDs: told))
        store.ensure(new)
        store = open()
        for item in [old, away, new] {
            #expect(store.match(item)?.subject == first && store.match(item)?.origin == .manual)
            #expect(store.hasCorrection(place(item)))
        }

        // One made at the place itself goes first.
        #expect(store.link(place(away), subject: 5, origin: .manual, seriesIDs: told))
        #expect(store.match(away)?.subject == 5 && store.match(old)?.subject == first)
        #expect(store.undoCorrection(place(away)))
        #expect(store.match(away)?.subject == first)

        // It is one correction, so taking it back anywhere takes it back everywhere.
        #expect(store.undoCorrection(place(new)))
        for item in [old, away, new] {
            store.ensure(item) // the next playback must not bring it back
            #expect(store.match(item)?.subject == 9)
            #expect(!store.hasCorrection(place(item)))
        }
    }

    /// Another series has the id too, and something of its own that says it is neither the old nor the new subject.
    @Test func aCorrectionUnderAContestedIdStaysWhereItWasMade() {
        let store = open()
        let right = episode(1, of: "right", ids: tmdb)
        let wrong = episode(1, of: "wrong", on: "away", title: "别的番", ids: tmdb.merging(["bangumi": "9"]) { $1 })
        #expect(store.link(place(right), subject: first, origin: .title, seriesIDs: tmdb))
        store.ensure(wrong)
        #expect(store.match(wrong)?.subject == 9)
        #expect(store.link(place(wrong), subject: 77, origin: .manual, seriesIDs: tmdb))
        #expect(store.match(wrong)?.subject == 77)
        #expect(store.match(right)?.subject == first)
        #expect(!store.hasCorrection(place(right)))
    }

    /// A wrong show carries Frieren's TMDB id and has nothing else to go by. Correcting it must not take Frieren along.
    @Test func aCorrectionFollowsTheTitleNotJustTheId() {
        let store = open()
        let real = episode(1, season: 2, ids: tmdb)
        let wrong = episode(1, season: 2, of: "b", on: "away", title: "Bocchi the Rock!", ids: tmdb)
        let copy = episode(1, season: 2, of: "c", on: "third", title: "BOCCHI THE ROCK!", ids: tmdb)
        store.ensure(real)
        #expect(store.link(place(real), subject: second, origin: .title, seriesIDs: tmdb))
        store.ensure(wrong)
        #expect(store.match(wrong)?.subject == second)
        #expect(store.link(place(wrong), subject: 77, origin: .manual, seriesIDs: tmdb))
        store.ensure(copy)
        #expect(store.match(wrong)?.subject == 77)
        #expect(store.match(real)?.subject == second)
        #expect(!store.hasCorrection(place(real)))
        #expect(store.match(copy)?.subject == 77)
        #expect(store.hasCorrection(place(copy)))
    }

    @Test func aCorrectionElsewhereIsNoMoreThanAnIdWhileTheTitleIsUnknown() {
        let store = open()
        let known = episode(1, ids: tmdb)
        let untitled = episode(1, of: "u", on: "away", title: "", ids: tmdb.merging(["bangumi": "9"]) { $1 })
        store.ensure(known)
        #expect(store.link(place(known), subject: first, origin: .manual, seriesIDs: tmdb))
        store.ensure(untitled)
        #expect(store.match(untitled)?.subject == 9)
    }

    @Test func aSplitPlaceIgnoresCorrectionsMadeElsewhere() throws {
        let store = open()
        let here = episode(1, of: "a", ids: tmdb), there = episode(1, of: "b", on: "away", ids: tmdb)
        store.ensure(here)
        store.ensure(there)
        let own = try #require(store.split(place(there)))
        #expect(!store.hasCorrection(place(here))) // a split says nothing about the others
        #expect(store.link(place(here), subject: 77, origin: .manual, seriesIDs: tmdb))
        #expect(store.match(there)?.work == own)
        #expect(store.match(episode(1, of: "c", on: "third", ids: tmdb))?.subject == 77)
    }

    // MARK: Split

    @Test(arguments: [true, false]) func splitSeparatesOnePlaceAndUndoJoinsItAgain(isAnime: Bool) throws {
        let store = open()
        let here = episode(3, of: "a", ids: tmdb), there = episode(3, of: "b", on: "away", ids: tmdb)
        store.ensure(here)
        store.ensure(there)
        if isAnime { #expect(store.link(place(here), subject: first, origin: .title, seriesIDs: tmdb)) }
        let subject = isAnime ? first : nil
        store.setWatched([here], true, at: start)
        #expect(played(there, store))

        let own = try #require(store.split(place(there)))
        store.ensure(there) // playing it must not join them again
        #expect(store.hasCorrection(place(there)))
        #expect(store.match(there)?.work == own && store.match(there)?.subject == nil)
        #expect(store.match(here)?.work != own && store.match(here)?.subject == subject)
        #expect(played(here, store) && !played(there, store))
        #expect(work(ofRecord: there, store) == own && work(ofRecord: here, store) != own)

        let nextHere = episode(4, of: "a", ids: tmdb), nextThere = episode(4, of: "b", on: "away", ids: tmdb)
        store.setWatched([nextThere], true, at: start.addingTimeInterval(60))
        #expect(played(nextThere, store) && !played(nextHere, store))

        #expect(store.undoCorrection(place(there)))
        #expect(store.match(there)?.work == store.match(here)?.work && store.match(there)?.subject == subject)
        #expect(played(there, store) && played(nextHere, store))
        #expect(work(ofRecord: there, store) == work(ofRecord: here, store))
    }

    // MARK: Numbering

    /// `aired`: when the first one was; the others follow weekly.
    private func chapters(_ eps: ClosedRange<Int>, sortFrom sort: Int, id: Int, aired: Date? = nil) -> [BangumiChapter] {
        eps.map { ep in
            let index = ep - eps.lowerBound
            return BangumiChapter(id: id + ep, ep: ep, sort: Double(sort + index), isMain: true, aired: aired.map { weeks(index, after: $0) })
        }
    }

    private func weeks(_ count: Int, after date: Date) -> Date { date + Double(count) * 7 * 86_400 }

    @Test func everyNumberingReachesTheSameChapter() throws {
        let store = open()
        let joined = episode(29, of: "tmdb", on: "third", ids: tmdb)               // TMDB: S1E29
        let split = episode(1, season: 2, of: "tvdb", ids: tmdb)                   // S2E1
        let running = episode(29, season: 2, of: "running", on: "away", ids: tmdb) // S2E29
        #expect(store.link(place(joined), subject: first, origin: .title, seriesIDs: tmdb))
        #expect(store.link(place(joined), subject: second, origin: .title, seriesIDs: tmdb, episodes: 29...38, offset: 28))
        #expect(store.link(place(split), subject: second, origin: .title, seriesIDs: tmdb))
        #expect(store.link(place(running), subject: second, origin: .title, seriesIDs: tmdb))
        #expect(store.link(place(running), subject: second, origin: .title, seriesIDs: tmdb, episodes: 29...38, offset: 28))

        let expected = try #require(store.work(subject: second)).id
        for item in [joined, split, running] {
            let match = try #require(store.match(item))
            #expect(match.work == expected && match.subject == second && match.season == nil && match.episode == 1)
            #expect(work(ofRecord: item, store) == expected)
        }
        let before = store.match(episode(28, of: "tmdb", on: "third", ids: tmdb))
        #expect(before?.subject == first && before?.episode == 28)

        store.recordFinished(joined, at: start)
        #expect([joined, split, running].allSatisfy { played($0, store) })
        #expect(!played(episode(2, season: 2, of: "tvdb", ids: tmdb), store))
        #expect(!played(episode(1, of: "tmdb", on: "third", ids: tmdb), store))
    }

    @Test func chapterOfANumber() {
        let season = chapters(1...10, sortFrom: 29, id: 1_000)
        #expect(BangumiChapters.match(number: 1, seasonStart: 1, hint: nil, in: season)?.ep == 1)
        // Beyond what the subject and its sequels have together, so it can't be counted from 1.
        #expect(BangumiChapters.match(number: 29, seasonStart: 29, hint: nil, reachable: 10, in: season)?.ep == 1)
        #expect(BangumiChapters.match(number: 29, seasonStart: 29, hint: nil, in: season) == nil)
        #expect(BangumiChapters.match(number: 29, seasonStart: nil, hint: nil, reachable: 10, in: season) == nil)
        #expect(BangumiChapters.match(number: 29, seasonStart: 1, hint: nil, in: chapters(1...28, sortFrom: 1, id: 0)) == nil)
        #expect(BangumiChapters.continuation(number: 29, in: season)?.episodes == 29...38)
        #expect(BangumiChapters.continuation(number: 29, in: season)?.offset == 28)
        #expect(BangumiChapters.continuation(number: 28, in: season)?.offset == nil)
        #expect(BangumiChapters.continuation(number: 5, in: chapters(1...28, sortFrom: 1, id: 0))?.offset == nil) // continues nothing
    }

    /// The library's season 2 has 1–24, Bangumi splits it in two, and the season is linked to the first half.
    @Test func aSplitSeasonIsNotARunningCount() {
        let half = chapters(1...12, sortFrom: 13, id: 0), library = Array(1...24)
        for number in library {
            let start = BangumiChapters.seasonStart(for: number, season: library, in: half)
            let expected = number <= 12 ? number : nil // 13 is not sort 13 = ep 1
            #expect(BangumiChapters.match(number: number, seasonStart: start, hint: nil, in: half)?.ep == expected)
            #expect(BangumiChapters.match(number: number, seasonStart: nil, hint: nil, in: half)?.ep == expected)
        }
        #expect(!BangumiChapters.isRunning(seasonStart: 1, in: half)) // nor does 25 lead on to the second half
        #expect(!BangumiChapters.isRunning(seasonStart: nil, in: half))
        #expect(BangumiChapters.isRunning(seasonStart: 13, in: half))
    }

    @Test(arguments: [29...38, 31...38]) func aRunningSeasonIsReadBySort(library: ClosedRange<Int>) {
        let season = chapters(1...10, sortFrom: 29, id: 1_000)
        for number in library {
            let start = BangumiChapters.seasonStart(for: number, season: Array(library), in: season)
            #expect(BangumiChapters.match(number: number, seasonStart: start, hint: nil, reachable: 10, in: season)?.ep == number - 28)
        }
    }

    /// Bangumi has two halves of 12, the season is linked to the first (sort 13–24), and the library has only files
    /// 13–24. They are the second half when it counts from 1, the first when it counts on from season 1.
    @Test func laterFilesAloneNeedTheDates() {
        let half = chapters(1...12, sortFrom: 13, id: 0, aired: start), undated = chapters(1...12, sortFrom: 13, id: 0)
        for number in 13...24 {
            let low = BangumiChapters.seasonStart(for: number, season: Array(13...24), in: half)
            func ep(_ premiere: Date?, in list: [BangumiChapter]) -> Int? {
                BangumiChapters.match(number: number, seasonStart: low, hint: nil, premiere: premiere, reachable: 24, in: list)?.ep
            }
            let first = weeks(number - 13, after: start), second = weeks(number - 1, after: start)
            #expect(ep(second, in: half) == nil)
            #expect(ep(first, in: half) == number - 12)
            #expect(ep(first - 86_400, in: half) == number - 12) // time zones
            #expect(ep(first + 2 * 86_400, in: half) == number - 12)
            #expect(ep(nil, in: half) == nil)
            #expect(ep(first, in: undated) == nil)
        }
    }

    /// Episode 25 of a season linked to the first half: the first of the second half only when the library counts on.
    @Test func aSequelNeedsTheSameProof() throws {
        let half = chapters(1...12, sortFrom: 13, id: 0, aired: start), aired = weeks(12, after: start)
        let hit = try #require(chapters(1...12, sortFrom: 25, id: 100, aired: aired).first)
        func isConfirmed(_ premiere: Date?, reachable: Int?) -> Bool {
            BangumiChapters.isConfirmed(number: 25, as: hit, premiere: premiere, reachable: reachable, in: half)
        }
        #expect(isConfirmed(aired, reachable: nil))
        #expect(!isConfirmed(weeks(12, after: aired), reachable: 24)) // the third half of a season counted from 1
        #expect(isConfirmed(nil, reachable: 24))
        #expect(!isConfirmed(nil, reachable: 36))
        #expect(!isConfirmed(nil, reachable: nil))
    }

    /// S1E29 of a library that joins both seasons, linked to the first subject.
    @Test func aFirstSeasonRunsOnWithoutProof() throws {
        let opening = chapters(1...28, sortFrom: 1, id: 0), next = chapters(1...10, sortFrom: 29, id: 1_000)
        #expect(BangumiChapters.match(number: 29, seasonStart: 1, hint: nil, in: opening) == nil)
        #expect(BangumiChapters.isRunning(seasonStart: nil, in: opening))
        let hit = try #require(next.first)
        #expect(BangumiChapters.isConfirmed(number: 29, as: hit, premiere: nil, reachable: nil, in: opening))
        #expect(BangumiChapters.continuation(number: 29, in: next)?.episodes == 29...38)
        #expect(BangumiChapters.continuation(number: 29, in: next)?.offset == 28)
    }

    @Test func aNumberWithTwoReadingsNeedsProof() {
        let cour = chapters(1...24, sortFrom: 13, id: 0, aired: start) // 13 is ep 13, or sort 13 = ep 1
        #expect(BangumiChapters.match(number: 13, seasonStart: nil, hint: nil, in: cour) == nil)
        #expect(BangumiChapters.match(number: 13, seasonStart: 1, hint: nil, in: cour)?.ep == 13)
        #expect(BangumiChapters.match(number: 13, seasonStart: 13, hint: nil, premiere: start, in: cour)?.ep == 1)
        #expect(BangumiChapters.match(number: 13, seasonStart: 13, hint: nil, premiere: weeks(12, after: start), in: cour) == nil)
        #expect(BangumiChapters.match(number: 13, seasonStart: 13, hint: nil, reachable: 24, in: cour) == nil)
        #expect(BangumiChapters.match(number: 15, seasonStart: 15, hint: nil, in: cour) == nil) // the first files are missing
        #expect(BangumiChapters.match(number: 13, seasonStart: nil, hint: 1, in: cour)?.ep == 1) // the server names the chapter
        for (library, start) in [(1...24, 1), (13...36, 13), (15...24, nil), (1...36, nil)] as [(ClosedRange<Int>, Int?)] {
            #expect(BangumiChapters.seasonStart(for: 15, season: Array(library), in: cour) == start)
        }
    }

    @Test func specialsNeverGetAChapter() {
        let list = chapters(1...2, sortFrom: 1, id: 0) + [
            BangumiChapter(id: 90, ep: 0, sort: 1.5, isMain: false), BangumiChapter(id: 91, ep: 3, sort: 3, isMain: false),
        ]
        #expect(BangumiChapters.match(number: 3, seasonStart: 1, hint: nil, in: list) == nil)
        #expect(BangumiChapters.match(number: 3, seasonStart: 1, hint: 91, in: list) == nil)
        #expect(BangumiChapters.match(number: 0, seasonStart: nil, hint: nil, in: list) == nil)
    }

    @Test(arguments: [
        [(1, 29), (2, 30), (4, 32)],   // a chapter is missing from the list
        [(1, 29), (2, 30), (3, 32)],   // only the running count skips
        [(1, 29), (nil, 30), (3, 31)], // one has no number of its own
    ] as [[(Int?, Int)]]) func continuationRefusesGaps(numbers: [(Int?, Int)]) {
        let list = numbers.map { BangumiChapter(id: $0.1, ep: $0.0, sort: Double($0.1), isMain: true) }
        #expect(BangumiChapters.continuation(number: 29, in: list)?.offset == nil)
    }

    @Test func specialsGoWithTheFirstSeason() {
        let store = open()
        let opening = episode(1, ids: tmdb), special = episode(1, season: 0, ids: tmdb)
        #expect(store.link(place(opening), subject: first, origin: .title, seriesIDs: tmdb))
        store.ensure(special)
        #expect(store.match(special)?.work == store.match(opening)?.work)
        #expect(store.match(special)?.season == 0)
        #expect(store.subject(at: place(special), episode: 1) == nil) // nothing to write by
        #expect(!store.link(place(special), subject: 77, origin: .manual))
        store.recordFinished(special, at: start)
        #expect(played(special, store) && !played(opening, store))
    }

    // MARK: Settings

    /// As the callers use the keys: write the first, read in order.
    private struct Choices {
        let store: WorkStore, perSeason: Bool
        var saved: [String: String] = [:]
        subscript(item: MediaItem) -> String? {
            get { store.settingKeys(for: item, perSeason: perSeason).lazy.compactMap { saved[$0] }.first }
            set { saved[store.settingKeys(for: item, perSeason: perSeason)[0]] = newValue }
        }
    }

    /// An anime season is a work with a choice of its own. A show without a subject is one work.
    @Test(arguments: [[:], ["tmdb": "209867"]], [true, false])
    func eachWorkHasItsOwnChoice(ids: [String: String], isLinked: Bool) {
        let store = open()
        let one = episode(1, ids: ids), two = episode(1, season: 2, ids: ids)
        if isLinked {
            #expect(store.link(place(one), subject: first, origin: .title, seriesIDs: ids))
            #expect(store.link(place(two), subject: second, origin: .title, seriesIDs: ids))
        }
        var choices = Choices(store: store, perSeason: false)
        choices[two] = "a"
        #expect(choices[one] == "a") // it has none of its own yet
        choices[one] = "b"
        #expect(choices[one] == "b")
        #expect(choices[two] == (isLinked ? "a" : "b"))
    }

    @Test(arguments: [[:], ["tmdb": "209867"]], [true, false])
    func aPickPerSeasonIsNeverShared(ids: [String: String], isLinked: Bool) {
        let store = open()
        let one = episode(1, ids: ids), two = episode(1, season: 2, ids: ids)
        if isLinked {
            #expect(store.link(place(one), subject: first, origin: .title, seriesIDs: ids))
            #expect(store.link(place(two), subject: second, origin: .title, seriesIDs: ids))
        }
        var choices = Choices(store: store, perSeason: true)
        choices[one] = "a"
        #expect(choices[two] == nil)
        choices[two] = "b"
        #expect(choices[one] == "a" && choices[two] == "b")
    }

    @Test func aSeasonWithoutAChoiceReadsTheNearestSeasonThenTheShow() {
        let store = open()
        let seasons = (1...4).map { episode(1, season: $0, ids: tmdb) }
        var choices = Choices(store: store, perSeason: false)
        choices[seasons[0]] = "show" // while the whole show is still one work
        for (item, subject) in zip(seasons, [first, second, 3, 4]) {
            #expect(store.link(place(item), subject: subject, origin: .title, seriesIDs: tmdb))
        }
        #expect(choices[seasons[2]] == "show")
        choices[seasons[0]] = "one"
        #expect(choices[seasons[2]] == "one")
        choices[seasons[3]] = "four"
        #expect(choices[seasons[2]] == "four")
        #expect(choices[seasons[1]] == "one")
        #expect(choices[seasons[0]] == "one")
    }

    @Test(arguments: [[:], ["tmdb": "209867"]], [true, false])
    func aChoiceOutlivesWhatIsLearnedLater(ids: [String: String], perSeason: Bool) {
        let item = episode(1, season: 2, ids: ids)
        var choices = Choices(store: open(), perSeason: perSeason)
        choices[item] = "a" // nothing is known about the show yet
        choices.store.ensure(item)
        #expect(choices[item] == "a")
        #expect(choices.store.link(place(item), subject: 8, origin: .title, seriesIDs: ids))
        #expect(choices[item] == "a")
        #expect(Choices(store: open(), perSeason: perSeason, saved: choices.saved)[item] == "a")
    }

    @Test(arguments: [true, false]) func aChoiceSurvivesACorrection(perSeason: Bool) {
        let store = open()
        let item = episode(1, season: 2, ids: tmdb)
        store.link(place(item), subject: 8, origin: .title, seriesIDs: tmdb)
        var choices = Choices(store: store, perSeason: perSeason)
        choices[item] = "a"
        store.link(place(item), subject: second, origin: .manual, seriesIDs: tmdb)
        #expect(choices[item] == "a")
        choices[item] = "b"
        #expect(choices[item] == "b")
    }

    @Test(arguments: [true, false], [true, false])
    func aChoiceIsFoundFromElsewhereAndAfterARebuild(perSeason: Bool, isLinked: Bool) {
        let store = open()
        let item = episode(1, season: 2, ids: tmdb)
        if isLinked { #expect(store.link(place(item), subject: second, origin: .title, seriesIDs: tmdb)) }
        var choices = Choices(store: store, perSeason: perSeason)
        choices[item] = "a"
        #expect(choices[episode(1, season: 2, of: "x", on: "away", ids: tmdb)] == "a")
        #expect(choices[episode(1, season: 2, of: "new", ids: tmdb)] == "a")
        #expect(choices[episode(1, season: 2, of: "other", title: "别的番", ids: ["tmdb": "1"])] == nil)
    }

    @Test func aPickFollowsTheSubjectThroughAJoinedSeason() {
        let store = open()
        let joined = episode(29, of: "tmdb", on: "third", ids: tmdb), split = episode(1, season: 2, of: "tvdb", ids: tmdb)
        store.link(place(joined), subject: first, origin: .title, seriesIDs: tmdb)
        store.link(place(joined), subject: second, origin: .title, seriesIDs: tmdb, episodes: 29...38, offset: 28)
        store.link(place(split), subject: second, origin: .title, seriesIDs: tmdb)
        var choices = Choices(store: store, perSeason: true)
        choices[joined] = "a"
        #expect(choices[split] == "a")
        #expect(choices[episode(28, of: "tmdb", on: "third", ids: tmdb)] == nil)
    }

    @Test(arguments: [[:], ["tmdb": "209867"]], [true, false])
    func aSplitSeasonKeepsToItself(ids: [String: String], perSeason: Bool) throws {
        let store = open()
        let one = episode(1, ids: ids), two = episode(1, season: 2, ids: ids)
        store.ensure(one)
        store.ensure(two)
        _ = try #require(store.split(place(two)))
        var choices = Choices(store: store, perSeason: perSeason)
        choices[one] = "show"
        #expect(choices[two] == nil)
        choices[two] = "own"
        #expect(choices[one] == "show" && choices[two] == "own")
    }

    @Test func aSplitSeasonOfALinkedShowKeepsToItself() throws {
        let store = open()
        let seasons = (1...3).map { episode(1, season: $0, ids: tmdb) }
        for (item, subject) in zip(seasons, [first, second, 3]) {
            #expect(store.link(place(item), subject: subject, origin: .title, seriesIDs: tmdb))
        }
        _ = try #require(store.split(place(seasons[1])))
        var choices = Choices(store: store, perSeason: false)
        choices[seasons[0]] = "a"
        #expect(choices[seasons[2]] == "a")
        #expect(choices[seasons[1]] == nil)
        choices[seasons[1]] = "own"
        #expect(choices[seasons[1]] == "own")
        #expect(choices[seasons[2]] == "a") // though the split one is nearer
    }

    // MARK: Lookups

    @Test func placesOfASubject() throws {
        let store = open()
        let linked = episode(1, season: 2, ids: tmdb), shared = episode(1, season: 2, of: "x", on: "away", ids: tmdb)
        store.link(place(linked), subject: second, origin: .title, seriesIDs: tmdb)
        store.ensure(shared)
        var told = MediaItem(ref: ItemRef(serverId: "fourth", itemId: "s2"), kind: .season, title: "第 2 季")
        told.seriesId = "y"
        told.index = 2
        told.providerIds = ["bangumi": String(second)]
        store.noteServerState([told])
        let all: Set = [place(linked), place(shared), WorkPlace(server: "fourth", series: "y", season: 2)]
        #expect(Set(store.places(subject: second)) == all)
        _ = try #require(store.split(place(shared)))
        #expect(Set(store.places(subject: second)) == all.subtracting([place(shared)]))
        #expect(store.undoCorrection(place(shared)))
        #expect(Set(store.places(subject: second)) == all)
        #expect(store.places(subject: 1).isEmpty)
    }

    /// Opening a card uses the first place on a server, so another server's season numbers must not get in front.
    @Test func aSeriesIsListedByItsOwnLink() {
        let store = open()
        let split = episode(1, season: 2, of: "tvdb", ids: tmdb), joined = episode(29, of: "tmdb", on: "third", ids: tmdb)
        store.link(place(split), subject: second, origin: .title, seriesIDs: tmdb)
        store.link(place(joined), subject: first, origin: .title, seriesIDs: tmdb)
        store.link(place(joined), subject: second, origin: .title, seriesIDs: tmdb, episodes: 29...38, offset: 28)
        let places = store.places(subject: second)
        #expect(places.filter { $0.server == "home" } == [place(split)])
        #expect(places.filter { $0.server == "third" } == [place(joined)])
    }

    /// What a queued Bangumi mark still knows: place and number.
    @Test func aBareEpisodeResolvesLikeTheItem() throws {
        let store = open()
        let item = episode(30, ids: tmdb)
        store.ensure(item)
        store.link(place(item), subject: first, origin: .title, seriesIDs: tmdb)
        store.link(place(item), subject: second, origin: .title, seriesIDs: tmdb, episodes: 29...38, offset: 28)
        var bare = MediaItem(ref: ItemRef(serverId: "home", itemId: ""), kind: .episode, title: "")
        bare.seriesId = item.seriesId
        bare.parentIndex = item.parentIndex
        bare.index = item.index
        let match = try #require(store.match(bare))
        #expect(match == store.match(item))
        #expect(match.subject == second && match.episode == 2)
    }

    private struct Table: WorkCrosswalk {
        let row: CrosswalkEntry
        func entry(for query: WorkQuery) async -> CrosswalkEntry? { query.place.season == 1 ? row : nil }
    }

    @Test func offlineDataLinksAsAnExternalId() async throws {
        let store = open()
        let late = episode(29, ids: tmdb), early = episode(5, ids: tmdb)
        store.crosswalk = Table(row: CrosswalkEntry(subject: second, episodes: 29...38, offset: 28))
        let query = try #require(WorkQuery(late))
        let found = await store.crosswalk?.entry(for: query)
        let entry = try #require(found)
        #expect(store.link(place(late), subject: entry.subject, origin: .external, seriesIDs: tmdb, episodes: entry.episodes, offset: entry.offset))
        #expect(store.match(late)?.subject == second && store.match(late)?.episode == 1)
        #expect(store.match(late)?.origin == .external)
        #expect(store.match(early)?.subject == nil) // the entry covers only its range
        // A title search for the rest of the season does not take those episodes back.
        #expect(store.link(place(early), subject: first, origin: .title, seriesIDs: tmdb))
        #expect(store.match(early)?.subject == first)
        #expect(store.match(late)?.subject == second && store.match(late)?.episode == 1)
    }
}
