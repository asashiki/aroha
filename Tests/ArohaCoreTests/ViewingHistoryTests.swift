import Foundation
import SQLite3
import Testing
@testable import ArohaCore

private let episode = ViewingMedia(id: "series/episode", title: "雨", kind: "episode", seriesID: "series",
                                   seriesTitle: "旅", season: 3, episode: 9, genres: ["动画", "日常", "动画"])

private func freshHistory() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("aroha-view-\(UUID().uuidString)/test.sqlite")
}

private func checkpoint(start: Date, elapsed: Double, id: UUID = UUID(), session: UUID = UUID(),
                        profile: String = "local", zone: TimeZone = .gmt, finished: Bool = false,
                        speed: Double = 2) -> ViewingSegment {
    ViewingSegment(id: id, profileID: profile, sessionID: session, media: episode, start: start,
                   end: start.addingTimeInterval(elapsed), wallSeconds: elapsed, contentSeconds: elapsed * speed,
                   startPosition: 120, endPosition: 120 + elapsed * speed, speed: speed, completed: finished, timeZone: zone)
}

@Test func historyPersistsIdempotentlyAndSeparatesProfiles() async throws {
    let url = freshHistory()
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    let history = ViewingHistory(fileURL: url)
    let start = try Date("2026-12-31T15:59:50Z", strategy: .iso8601)
    let zone = try #require(TimeZone(identifier: "Asia/Shanghai"))
    let s = checkpoint(start: start, elapsed: 30, zone: zone, finished: true)
    let other = checkpoint(start: start, elapsed: 8, id: s.id, session: s.sessionID, profile: "guest")
    try await history.save([s, other])
    try await history.save(s)
    for file in try FileManager.default.contentsOfDirectory(at: url.deletingLastPathComponent(), includingPropertiesForKeys: nil) {
        let mode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? NSNumber
        #expect(mode?.intValue == 0o600)
    }
    let reopened = ViewingHistory(fileURL: url)
    let first = try await reopened.summary(year: 2026)
    let second = try await reopened.summary(year: 2027)
    #expect(first.byDay[20261231]?.wallSeconds == 10)
    #expect(first.byHour[23]?.contentSeconds == 20)
    #expect(first.completedCount == 0)
    #expect(second.total.wallSeconds == 20)
    #expect(second.byMonth[202701]?.wallSeconds == 20)
    #expect(second.bySeriesID["series"]?.contentSeconds == 40)
    #expect(second.byGenre["动画"]?.contentSeconds == 40)
    #expect(second.media[episode.id]?.season == 3)
    #expect(second.completedCount == 1)
    let inUTC = try await reopened.summary(year: 2026, timeZone: .gmt)
    #expect(inUTC.total.wallSeconds == 30)
    #expect(inUTC.byHour[15]?.wallSeconds == 10)
    #expect(inUTC.byHour[16]?.wallSeconds == 20)
    #expect(inUTC.peakHour == 16)
    let guest = try await reopened.summary(year: 2026, profileID: "guest")
    #expect(guest.total.wallSeconds == 8)
}

@Test func historyKnowsItsFirstRecord() async throws {
    let url = freshHistory()
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    let history = ViewingHistory(fileURL: url)
    #expect(try await history.firstDate() == nil)
    let start = try Date("2026-03-01T10:00:00Z", strategy: .iso8601)
    // Saved out of order: a segment can be written late.
    try await history.save([checkpoint(start: start.addingTimeInterval(86400), elapsed: 30), checkpoint(start: start, elapsed: 30),
                            checkpoint(start: start.addingTimeInterval(-86400), elapsed: 30, profile: "guest")])
    #expect(try await history.firstDate() == start)
    #expect(try await history.firstDate(profileID: "guest") == start.addingTimeInterval(-86400))
}

@Test func historyCountsOnlyPlayedTimeAndClipsTheRequestedInterval() async throws {
    let url = freshHistory()
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    let history = ViewingHistory(fileURL: url)
    let start = try Date("2026-06-01T11:59:50Z", strategy: .iso8601)
    let session = UUID()
    let end = start.addingTimeInterval(80)
    try await history.save([
        checkpoint(start: start, elapsed: 20, session: session),
        checkpoint(start: start.addingTimeInterval(60), elapsed: 20, session: session, speed: 1),
        checkpoint(start: end, elapsed: 0, session: session, finished: true)
    ])
    let full = try await history.summary(year: 2026)
    #expect(full.longestSession?.time.wallSeconds == 40)
    #expect(full.total.contentSeconds == 60)
    #expect(full.completedCount == 1)
    #expect(full.peakHour == 12)
    let slice = try await history.summary(from: start, to: end, hours: [12])
    #expect(slice.total.wallSeconds == 30)
    #expect(slice.total.contentSeconds == 40)
    #expect(slice.completedCount == 0)
    let clipped = try await history.summary(from: start.addingTimeInterval(5), to: end.addingTimeInterval(-5))
    #expect(clipped.total.wallSeconds == 30)
    #expect(clipped.bySpeed[2]?.contentSeconds == 30)
}

@Test func historyHandlesRepeatedDaylightSavingHour() async throws {
    let url = freshHistory()
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    let history = ViewingHistory(fileURL: url)
    let start = try Date("2026-11-01T05:30:00Z", strategy: .iso8601)
    let zone = try #require(TimeZone(identifier: "America/New_York"))
    try await history.save(checkpoint(start: start, elapsed: 7200, zone: zone))
    let summary = try await history.summary(year: 2026)
    #expect(summary.byHour[1]?.wallSeconds == 5400)
    #expect(summary.byHour[2]?.wallSeconds == 1800)
}

@Test func historyRollsBackFailedBatchAndRefusesFutureSchema() async throws {
    let url = freshHistory()
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    let history = ViewingHistory(fileURL: url)
    let start = try Date("2026-10-15T07:00:00Z", strategy: .iso8601)
    let valid = checkpoint(start: start, elapsed: 10)
    do {
        try await history.save([valid, checkpoint(start: start, elapsed: -2)])
        Issue.record("accepted an invalid segment")
    } catch ViewingHistory.HistoryError.invalidSegment { }
    let empty = try await history.summary(year: 2026)
    #expect(empty.sessions.isEmpty)
    var database: OpaquePointer?
    try #require(sqlite3_open(url.path, &database) == SQLITE_OK)
    defer { sqlite3_close(database) }
    try #require(sqlite3_exec(database, "PRAGMA user_version = 99", nil, nil, nil) == SQLITE_OK)
    do {
        try await ViewingHistory(fileURL: url).save(valid)
        Issue.record("accepted an unrecognized schema")
    } catch ViewingHistory.HistoryError.unsupportedVersion(99) { }
}

@Test func historySnapshotGainsFieldsAndLosesNone() async throws {
    let url = freshHistory()
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    let history = ViewingHistory(fileURL: url)
    let start = try Date("2026-06-01T12:00:00Z", strategy: .iso8601)
    let session = UUID()
    func save(title: String, duration: Double?, ids: [String: String]?, at offset: Double) async throws {
        let media = ViewingMedia(id: "e", title: title, kind: "episode", duration: duration, serverID: "srv", itemID: "e",
                                 seriesItemID: "s", seriesProviderIDs: ids)
        let from = start.addingTimeInterval(offset)
        try await history.save(ViewingSegment(sessionID: session, media: media, start: from, end: from.addingTimeInterval(5),
                                              wallSeconds: 5, contentSeconds: 5, startPosition: 0, endPosition: 5, speed: 1,
                                              timeZone: .gmt))
    }
    // The series' ids can arrive after the first checkpoint, and a later one can lack them again.
    try await save(title: "雨", duration: nil, ids: nil, at: 0)
    try await save(title: "改名", duration: 1440, ids: ["tmdb": "1"], at: 10)
    try await save(title: "再改", duration: nil, ids: nil, at: 20)
    let summary = try await history.summary(year: 2026)
    let media = try #require(summary.media["e"])
    #expect(media.title == "雨" && media.duration == 1440 && media.seriesProviderIDs == ["tmdb": "1"])
    #expect(summary.sessions.count == 1 && summary.total.wallSeconds == 15)
}
