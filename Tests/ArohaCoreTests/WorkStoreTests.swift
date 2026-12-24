import Foundation
import SQLite3
import Testing
@testable import ArohaCore

/// `works.sqlite` as a file: reopening, damage, a locked disk and the links of earlier versions.
private struct Folder {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("aroha-works-\(UUID().uuidString)")
    var works: URL { url.appendingPathComponent("works.sqlite") }
    var map: URL { url.appendingPathComponent("bangumi_map.json") }

    init() throws { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }

    func write(_ links: [String: Int]) throws { try JSONEncoder().encode(links).write(to: map) }
    func remove() { try? FileManager.default.removeItem(at: url) }
}

private func episode(_ number: Int, series: String = "s", title: String = "葬送的芙莉莲", tmdb: String? = "209867",
                     on server: String = "home") -> MediaItem {
    var item = MediaItem(ref: ItemRef(serverId: server, itemId: "\(series)-\(number)"), kind: .episode, title: "第 \(number) 话")
    item.seriesId = series
    item.seriesTitle = title
    item.parentIndex = 1
    item.index = number
    item.runtime = 1440
    item.seriesProviderIds = tmdb.map { ["tmdb": $0] }
    return item
}

private let first = WorkPlace(server: "home", series: "s", season: 1)
private let start = Date(timeIntervalSince1970: 1_790_000_000)

@Test func reopeningKeepsEverythingSaved() throws {
    let folder = try Folder()
    defer { folder.remove() }
    let watched = episode(1), begun = episode(2)
    var before: WorkMatch?
    var keys: [String] = []
    do {
        let store = WorkStore(fileURL: folder.works)
        store.recordStarted(watched, at: start)
        #expect(store.link(first, subject: 400602, origin: .title, title: "葬送的芙莉莲"))
        #expect(store.link(first, subject: 1, origin: .manual, title: "别的"))
        store.recordFinished(watched, at: start)
        store.recordProgress(begun, position: 300, duration: 1440, at: start)
        store.setNote("k", "v")
        before = store.match(watched)
        keys = store.settingKeys(for: watched, perSeason: true)
    }
    let mode = try FileManager.default.attributesOfItem(atPath: folder.works.path)[.posixPermissions] as? NSNumber
    #expect(mode?.intValue == 0o600)

    let store = WorkStore(fileURL: folder.works)
    #expect(before?.subject == 1)
    #expect(store.match(watched) == before)
    #expect(store.settingKeys(for: watched, perSeason: true) == keys)
    #expect(store.isWatched(at: first, episode: 1) == true)
    #expect(store.state(of: begun, server: UserState()).position == 300)
    #expect(store.pending().map(\.ref) == [watched.ref])
    #expect(store.note("k") == "v")
    #expect(store.undoCorrection(first))
    #expect(store.match(watched)?.subject == 400602)
    // Numbers go on where they stopped: a new row must not replace an old one.
    #expect(store.link(first, subject: 2, origin: .manual))
    #expect(WorkStore(fileURL: folder.works).match(watched)?.subject == 2)
}

@Test func anUnusableFileIsLeftAloneAndTheSessionGoesOn() throws {
    let folder = try Folder()
    defer { folder.remove() }
    let damaged = Data("not a database, but maybe someone can still rescue it".utf8)
    try damaged.write(to: folder.works)
    let store = WorkStore(fileURL: folder.works)
    store.recordFinished(episode(1), at: start)
    #expect(store.isWatched(at: first, episode: 1) == true)
    #expect(try Data(contentsOf: folder.works) == damaged)

    let newer = folder.url.appendingPathComponent("newer.sqlite")
    _ = WorkStore(fileURL: newer)
    var database: OpaquePointer?
    try #require(sqlite3_open(newer.path, &database) == SQLITE_OK)
    defer { sqlite3_close(database) }
    try #require(sqlite3_exec(database, "PRAGMA user_version = 99", nil, nil, nil) == SQLITE_OK)
    let other = WorkStore(fileURL: newer)
    other.recordFinished(episode(1), at: start)
    #expect(other.isWatched(at: first, episode: 1) == true)
    var rows: OpaquePointer?
    try #require(sqlite3_prepare_v2(database, "SELECT count(*) FROM facts", -1, &rows, nil) == SQLITE_OK)
    defer { sqlite3_finalize(rows) }
    #expect(sqlite3_step(rows) == SQLITE_ROW)
    #expect(sqlite3_column_int(rows, 0) == 0)
}

@Test func aChangeRefusedByALockedFileIsSavedWithTheNext() throws {
    let folder = try Folder()
    defer { folder.remove() }
    let store = WorkStore(fileURL: folder.works)
    var database: OpaquePointer?
    try #require(sqlite3_open(folder.works.path, &database) == SQLITE_OK)
    defer { sqlite3_close(database) }
    try #require(sqlite3_exec(database, "BEGIN IMMEDIATE", nil, nil, nil) == SQLITE_OK)
    store.recordFinished(episode(1), at: start)
    #expect(store.isWatched(at: first, episode: 1) == true && !store.isPersistent)
    try #require(sqlite3_exec(database, "COMMIT", nil, nil, nil) == SQLITE_OK)
    #expect(WorkStore(fileURL: folder.works).isWatched(at: first, episode: 1) == nil)

    store.recordFinished(episode(2), at: start)
    #expect(store.isPersistent)
    let reopened = WorkStore(fileURL: folder.works)
    #expect(reopened.isWatched(at: first, episode: 1) == true)
    #expect(reopened.isWatched(at: first, episode: 2) == true)
    #expect(reopened.pending().count == 2)
}

@Test func linksOfEarlierVersionsAreReadOnceAndFollowTheirFile() throws {
    let folder = try Folder()
    defer { folder.remove() }
    try folder.write(["home/s#1": 400602, "home/s#2": 515759, "old#1": 7])
    let saved = try Data(contentsOf: folder.map)
    let second = WorkPlace(server: "home", series: "s", season: 2)
    do {
        let store = WorkStore(fileURL: folder.works, savedMap: folder.map)
        #expect(store.subject(at: first) == 400602)
        #expect(store.subject(at: second) == 515759)
        // No server in the key: not decided here.
        #expect(store.subject(at: WorkPlace(server: "home", series: "old", season: 1)) == nil)
        // The file knows no titles. A made-up one would show in the year review.
        #expect(store.work(subject: 515759)?.title == "")
        store.ensure(episode(1))
        #expect(store.work(subject: 400602)?.title == "葬送的芙莉莲")
        #expect(store.work(subject: 515759)?.title == "葬送的芙莉莲 第 2 季")
    }
    do {
        let store = WorkStore(fileURL: folder.works, savedMap: folder.map)
        let id = try #require(store.work(subject: 515759)?.id)
        #expect(store.aliases(of: id).filter { $0.namespace == .server }.count == 1)
        #expect(store.link(second, subject: 9, origin: .manual))
    }
    #expect(try Data(contentsOf: folder.map) == saved)

    // An older version was used in between and chose something else. The correction made here still stands above it.
    try folder.write(["home/s#1": 3, "home/s#2": 4])
    let store = WorkStore(fileURL: folder.works, savedMap: folder.map)
    #expect(store.subject(at: first) == 3)
    #expect(store.subject(at: second) == 9)
    #expect(store.undoCorrection(second))
    #expect(store.subject(at: second) == 4)
}

/// Up to 2.0.8 a saved link beat the server's id. One that differs from it was therefore chosen by hand.
@Test(arguments: [true, false]) func aSavedLinkThatDiffersFromTheServerIsACorrection(savedFirst: Bool) throws {
    let folder = try Folder()
    defer { folder.remove() }
    var item = episode(1)
    item.seriesProviderIds?["bangumi"] = "9"
    if savedFirst { try folder.write(["home/s#1": 400602]) }
    do {
        let store = WorkStore(fileURL: folder.works, savedMap: folder.map)
        if savedFirst { #expect(store.match(item)?.subject == 400602) } // before anything was recorded about the server
        store.recordStarted(item, at: start)
        if !savedFirst {
            #expect(store.match(item)?.subject == 9)
            #expect(store.link(first, subject: 400602, origin: .saved))
        }
        #expect(store.match(item)?.subject == 400602 && store.match(item)?.origin == .manual)
        #expect(store.hasCorrection(first))
        #expect(store.undoCorrection(first))
        store.recordStarted(item, at: start + 60)
        #expect(!store.link(first, subject: 5, origin: .saved))
        #expect(store.link(first, subject: 400602, origin: .saved))
        #expect(store.match(item)?.subject == 9 && !store.hasCorrection(first))
    }
    // The file still says the same. It was undone, so it stays undone.
    try folder.write(["home/s#1": 400602])
    do {
        let store = WorkStore(fileURL: folder.works, savedMap: folder.map)
        store.recordStarted(item, at: start + 120)
        #expect(store.match(item)?.subject == 9 && !store.hasCorrection(first))
    }
    // Different values are choices made in an older version in between. Each replaces the one before.
    for subject in [7, 8] {
        try folder.write(["home/s#1": subject])
        let store = WorkStore(fileURL: folder.works, savedMap: folder.map)
        #expect(store.match(item)?.subject == subject && store.hasCorrection(first))
    }
    let store = WorkStore(fileURL: folder.works, savedMap: folder.map)
    #expect(store.undoCorrection(first))
    #expect(store.match(item)?.subject == 9 && !store.hasCorrection(first))
}

@Test func aSavedLinkTheServerAgreesWithIsNoCorrection() throws {
    let folder = try Folder()
    defer { folder.remove() }
    try folder.write(["home/s#1": 400602, "home/s#2": 515759])
    var item = episode(1)
    item.seriesProviderIds?["bangumi"] = "400602"
    let store = WorkStore(fileURL: folder.works, savedMap: folder.map)
    store.recordStarted(item, at: start)
    #expect(store.match(item)?.subject == 400602 && !store.hasCorrection(first))
    #expect(!store.hasCorrection(WorkPlace(server: "home", series: "s", season: 2)))
}

@Test func theOldSettingsNameIsReadLastAndNotByASeasonOfItsOwn() {
    let store = WorkStore(fileURL: nil), old = "home/s"
    var second = episode(1)
    second.parentIndex = 2
    store.recordStarted(episode(1), at: start)
    #expect(store.settingKeys(for: second, perSeason: false, legacy: old).last == old)
    #expect(store.split(WorkPlace(server: "home", series: "s", season: 2)) != nil)
    #expect(!store.settingKeys(for: second, perSeason: false, legacy: old).contains(old))
    #expect(store.settingKeys(for: second, perSeason: true, legacy: old).last == old)
    #expect(store.settingKeys(for: episode(1), perSeason: false, legacy: old).last == old)
    #expect(store.undoCorrection(WorkPlace(server: "home", series: "s", season: 2)))
    #expect(store.settingKeys(for: second, perSeason: false, legacy: old).last == old)
    let song = MediaItem(ref: ItemRef(serverId: "home", itemId: "t"), kind: .track, title: "曲")
    #expect(store.settingKeys(for: song, perSeason: false, legacy: old) == [old])
}

/// Library "home" goes on counting at 13 for a subject whose chapters start at 1. It still does after a rebuild, but
/// another library need not.
@Test(arguments: ["linked", "learned", "kept"]) func howOneLibraryCountsStaysOnItsServer(path: String) {
    let store = WorkStore(fileURL: nil)
    store.recordStarted(episode(13, tmdb: path == "learned" ? nil : "209867"), at: start)
    let origin: LinkOrigin = path == "kept" ? .saved : .title
    #expect(store.link(first, subject: 7, origin: origin))
    #expect(store.link(first, subject: 7, origin: origin, episodes: 13...24, offset: 12))
    #expect(store.link(first, subject: 8, origin: origin, episodes: 29...38, offset: 28))
    var item = episode(13)
    if path == "kept" { item.seriesProviderIds?["bangumi"] = "9" }
    store.recordStarted(item, at: start + 60)
    #expect(store.hasCorrection(first) == (path == "kept"))

    let here = store.match(item), there = store.match(episode(13, series: "x", on: "away"))
    #expect(here?.subject == 7 && here?.episode == 1)
    #expect(there?.subject == 7 && there?.episode == 13)

    store.setWatched([item], true, at: start + 120)
    let rebuilt = episode(13, series: "new")
    store.recordStarted(rebuilt, at: start + 180)
    #expect(store.match(rebuilt) == here)
    #expect(store.isWatched(at: WorkPlace(server: "home", series: "new", season: 1), episode: 13) == true)
    let away = WorkPlace(server: "away", series: "x", season: 1)
    #expect(store.isWatched(at: away, episode: 13) != true)
    // The other one turns out to count the same way, and is rebuilt too.
    store.recordStarted(episode(13, series: "x", on: "away"), at: start + 240)
    #expect(store.link(away, subject: 7, origin: .title, episodes: 13...24, offset: 12))
    #expect(store.match(episode(13, series: "y", on: "away"))?.episode == 1)
    // A range that leads to another subject is true everywhere.
    let later = store.match(episode(29, series: "x", on: "away"))
    #expect(later?.subject == 8 && later?.episode == 1)
}

/// The kept link becomes a correction on its own. The user changed nothing, so what they chose before must still be there.
@Test func anOldChoiceIsStillFoundByASeasonItsSavedLinkCorrected() throws {
    let folder = try Folder()
    defer { folder.remove() }
    try folder.write(["home/s#1": 400602])
    var item = episode(1), next = episode(1)
    item.seriesProviderIds?["bangumi"] = "9"
    next.seriesProviderIds?["bangumi"] = "9"
    next.parentIndex = 2
    let store = WorkStore(fileURL: folder.works, savedMap: folder.map)
    store.recordStarted(item, at: start)
    #expect(store.hasCorrection(first))
    var saved = ["home/s": "old"]
    func choice(_ item: MediaItem) -> String? {
        store.settingKeys(for: item, perSeason: false, legacy: "home/s").lazy.compactMap { saved[$0] }.first
    }
    #expect(choice(item) == "old" && choice(next) == "old")
    saved[store.settingKeys(for: item, perSeason: false, legacy: "home/s")[0]] = "new"
    #expect(choice(item) == "new" && choice(next) == "new")

    #expect(store.undoCorrection(first))
    #expect(store.match(item)?.subject == 9)
    #expect(choice(item) == "new")
    saved = ["home/s": "old"]
    #expect(choice(item) == "old" && choice(next) == "old")
}

/// The server confirmed the unwatch, but another page still holds the item as it was before.
@Test func anOlderCopyOfAnItemDoesNotBringBackATakenBackMark() {
    let store = WorkStore(fileURL: nil)
    var copy = episode(1)
    copy.user = UserState(played: true, lastPlayed: start - 86400)
    store.setWatched([copy], false, at: start)
    store.noteServerState([episode(1)], at: start + 60)
    #expect(!store.state(of: copy, server: copy.user).played)

    // Marked again on the server, which keeps the old play date: seen fresh, it counts.
    store.noteServerState([copy], at: start + 3600)
    let again = store.state(of: copy, server: copy.user)
    #expect(again.played)
    #expect(store.state(of: copy, server: again) == again)
}

/// A finished download plays with the item as it was when it was downloaded.
@Test func aDownloadedCopyStartsWithWhatTheServerLastShowed() {
    let store = WorkStore(fileURL: nil)
    var old = episode(1)
    old.seriesProviderIds = ["tmdb": "1"] // corrected on the server since
    var shown = episode(1)
    shown.user = UserState(played: true, lastPlayed: start - 86400)
    store.noteServerState([shown], at: start)
    store.recordStarted(old, isFresh: false, at: start + 60)
    #expect(store.isWatched(at: first, episode: 1) == true)
    var bare = episode(2)
    bare.seriesProviderIds = nil
    #expect(store.match(bare)?.work == store.match(episode(2))?.work)
    // Emby takes its own mark back when playback starts.
    store.noteServerState([episode(1)], at: start + 90)
    #expect(store.state(of: episode(1), server: UserState()).played)

    var stale = episode(3)
    stale.user = UserState(played: true, lastPlayed: start - 86400)
    store.recordStarted(stale, isFresh: false, at: start + 120)
    #expect(store.isWatched(at: first, episode: 3) == nil)
    store.recordStarted(stale, at: start + 180)
    #expect(store.isWatched(at: first, episode: 3) == true)
}

@Test func playingTheSameAgainAddsNoIds() throws {
    let folder = try Folder()
    defer { folder.remove() }
    let store = WorkStore(fileURL: folder.works)
    store.recordStarted(episode(1), at: start)
    let id = try #require(store.match(episode(1))?.work)
    let aliases = store.aliases(of: id), revision = store.aliasRevision
    store.recordStarted(episode(2), at: start + 60)
    store.recordProgress(episode(2), position: 60, duration: 1440, at: start + 90)
    #expect(store.aliases(of: id) == aliases)
    #expect(store.aliasRevision == revision)
}

@Test func keysWithoutAServerBelongToTheOneGiven() throws {
    let store = WorkStore(fileURL: nil)
    store.importLegacy(["s#1": 400602, "bare": 12, "t#1": 5, "home/t#1": 6], server: "home")
    #expect(store.subject(at: first) == 400602)
    #expect(store.subject(at: WorkPlace(server: "home", series: "bare", season: 1)) == 12)
    // The newer form of the same entry is read elsewhere and wins.
    #expect(store.subject(at: WorkPlace(server: "home", series: "t", season: 1)) == nil)
}

/// How many works the year review counts for these records.
private func reviewed(_ items: [MediaItem], _ store: WorkStore, in folder: Folder) async throws -> Int {
    let history = ViewingHistory(fileURL: folder.url.appendingPathComponent("\(UUID().uuidString).sqlite"))
    for (i, item) in items.enumerated() {
        let from = start + Double(i) * 100
        try await history.save(ViewingSegment(sessionID: UUID(), media: .library(item, userID: "u"), start: from, end: from + 60,
                                              wallSeconds: 60, contentSeconds: 60, startPosition: 0, endPosition: 60, speed: 1,
                                              timeZone: .gmt))
    }
    return YearReview(year: 2026, summary: try await history.summary(year: 2026, works: store.index)).works
}

@Test func anIdCorrectedOnTheServerMovesTheShowWithoutMergingTheTwo() async throws {
    let folder = try Folder()
    defer { folder.remove() }
    let store = WorkStore(fileURL: nil)
    let wrong = episode(1, title: "乙", tmdb: "1"), right = episode(1, title: "乙", tmdb: "2")
    store.recordStarted(wrong, at: start)
    let old = try #require(store.match(wrong)?.work)
    let name = try #require(store.settingKeys(for: wrong, perSeason: true).first)

    store.recordStarted(right, at: start + 60)
    let new = try #require(store.match(right))
    #expect(new.work != old && new.isStored)
    #expect(store.index.identity(try #require(WorkQuery(wrong)?.externalKeys.first)) == old)
    #expect(store.index.identity(try #require(WorkQuery(right)?.externalKeys.first)) == new.work)
    #expect(store.settingKeys(for: right, perSeason: true).contains(name))

    let aliases = store.aliases(of: new.work), revision = store.aliasRevision
    store.recordStarted(right, at: start + 120)
    #expect(store.aliases(of: new.work) == aliases && store.aliasRevision == revision)

    // The show that really has the first id. The record made under it by mistake goes with the corrected one.
    let other = episode(1, series: "o", title: "甲", tmdb: "1")
    store.recordStarted(other, at: start + 180)
    #expect(store.match(other)?.work == old)
    #expect(try await reviewed([wrong, right, other], store, in: folder) == 2)
}

@Test(arguments: [false, true]) func theOtherIdsGoWithACorrectedOne(isShared: Bool) throws {
    let store = WorkStore(fileURL: nil)
    func show(_ series: String, _ title: String, _ ids: [String: String], on server: String = "home") -> MediaItem {
        var item = episode(1, series: series, title: title, on: server)
        item.seriesProviderIds = ids
        return item
    }
    let wrong = show("s", "乙", ["tmdb": "1", "tvdb": "9"]), right = show("s", "乙", ["tmdb": "2", "tvdb": "9"])
    store.recordStarted(wrong, at: start)
    let old = try #require(store.match(wrong)?.work)
    // Another place that says both belong together: then nobody knows which show the second id names.
    if isShared { store.recordStarted(show("r", "甲", ["tmdb": "1", "tvdb": "9"], on: "away"), at: start) }
    store.recordStarted(right, at: start + 60)
    let new = try #require(store.match(right)?.work)
    #expect(new != old)

    let other = show("q", "乙", ["tvdb": "9"], on: "third")
    for _ in 1...2 {
        #expect(store.match(other)?.work == (isShared ? old : new))
        store.recordStarted(other, at: start + 120)
    }
    // The show that really has the first id gets its own title back.
    store.recordStarted(show("o", "甲", ["tmdb": "1"], on: "fourth"), at: start + 180)
    #expect(store.match(show("o", "甲", ["tmdb": "1"], on: "fourth"))?.work == old)
    if !isShared { #expect(store.index.work(old)?.title == "甲") }
    #expect(store.index.work(new)?.title == "乙")

    let revision = store.aliasRevision
    store.recordStarted(right, at: start + 240)
    #expect(store.aliasRevision == revision)
}

@Test func aSharedTVDBIdDoesNotJoinShowsThatTMDBTellsApart() async throws {
    let folder = try Folder()
    defer { folder.remove() }
    let store = WorkStore(fileURL: nil)
    var one = episode(1, series: "a", title: "甲"), two = episode(1, series: "b", title: "乙")
    one.seriesProviderIds = ["tmdb": "1", "tvdb": "5"]
    two.seriesProviderIds = ["tmdb": "2", "tvdb": "5"]
    store.recordStarted(one, at: start)
    store.recordStarted(two, at: start)
    store.setWatched([one], true, at: start)
    let place = WorkPlace(server: "home", series: "b", season: 1)
    // Also once the first show has a subject.
    for subject in [nil, 7] {
        if let subject {
            #expect(store.link(WorkPlace(server: "home", series: "a", season: 1), subject: subject, origin: .title, title: "甲"))
        }
        #expect(store.match(one)?.subject == subject && store.match(two)?.subject == nil)
        #expect(store.match(one)?.work != store.match(two)?.work)
        #expect(store.isWatched(at: place, episode: 1) != true)
        #expect(Set(store.settingKeys(for: one, perSeason: true)).isDisjoint(with: store.settingKeys(for: two, perSeason: true)))
        #expect(try await reviewed([one, two], store, in: folder) == 2)
    }
    let revision = store.aliasRevision
    store.recordStarted(two, at: start + 60)
    #expect(store.aliasRevision == revision)
}

@Test func bothOldNamesOfOneSeasonGiveOneLinkOnEveryLaunch() throws {
    let folder = try Folder()
    defer { folder.remove() }
    var item = episode(1)
    item.seriesProviderIds?["bangumi"] = "9"
    for launch in 1...3 {
        let store = WorkStore(fileURL: folder.works), revision = store.aliasRevision
        store.importLegacy(["s": 1, "s#1": 2], server: "home")
        if launch == 1 {
            store.recordStarted(item, at: start)
            #expect(store.match(item)?.subject == 2 && store.hasCorrection(first))
            #expect(store.undoCorrection(first))
        } else {
            #expect(store.aliasRevision == revision)
        }
        #expect(store.match(item)?.subject == 9 && !store.hasCorrection(first))
    }
}

/// A development build can run beside the installed app.
@Test func twoCopiesOfTheAppCanWriteToOneFile() throws {
    let folder = try Folder()
    defer { folder.remove() }
    let one = WorkStore(fileURL: folder.works), two = WorkStore(fileURL: folder.works)
    let here = episode(1, series: "a", title: "甲", tmdb: "1"), there = episode(1, series: "b", title: "乙", tmdb: "2")
    one.recordStarted(here, at: start)
    two.recordStarted(there, at: start)
    one.setWatched([here], true, at: start + 60)
    two.setWatched([there], true, at: start + 60)

    let store = WorkStore(fileURL: folder.works)
    #expect(store.match(here)?.isStored == true && store.match(there)?.isStored == true)
    #expect(store.isWatched(at: WorkPlace(server: "home", series: "a", season: 1), episode: 1) == true)
    #expect(store.isWatched(at: WorkPlace(server: "home", series: "b", season: 1), episode: 1) == true)
}
