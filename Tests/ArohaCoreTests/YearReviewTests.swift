import Foundation
import Testing
@testable import ArohaCore

@Test func yearReviewKeepsEmptyYearsSeparateFromSamples() {
    let empty = YearReview(year: 2026, summary: ViewingSummary())
    #expect(!empty.isSample)
    #expect(empty.seconds == 0 && empty.works == 0 && empty.completed == 0)
    #expect(empty.firstDay == nil && empty.peakHour == nil && empty.longestTitle == nil)
    #expect(empty.months == Array(repeating: 0.0, count: 12))
    #expect(empty.hours == Array(repeating: 0.0, count: 24))
    let preview = YearReview.sample(year: 2026)
    #expect(preview.isSample)
    #expect(preview.firstDay == 20260103)
    #expect(preview.works > 1 && preview.seconds > 0)
    #expect(abs(preview.hours.reduce(0, +) - preview.seconds) < 0.001)
    #expect(abs(preview.months.reduce(0, +) - preview.seconds) < 0.001)
}

@Test func yearReviewCountsDistinctEpisodesAndActualPlayTime() async throws {
    let temp = FileManager.default.temporaryDirectory.appendingPathComponent("review-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: temp) }
    let history = ViewingHistory(fileURL: temp.appendingPathComponent("test.sqlite"))
    let start = try Date("2026-12-14T19:00:00Z", strategy: .iso8601)
    let session = UUID()
    func part(_ season: Int, _ offset: Int, _ seconds: Int, sessionID: UUID = UUID(),
              completed: Bool = false) -> ViewingSegment {
        let media = ViewingMedia(id: "episode-\(season)", title: "相遇", kind: "episode",
                                 seriesID: "one", seriesTitle: "桥", season: season, episode: 1, genres: ["日常"])
        return ViewingSegment(sessionID: sessionID, media: media, start: start.addingTimeInterval(Double(offset)),
                              end: start.addingTimeInterval(Double(offset + seconds)), wallSeconds: Double(seconds),
                              contentSeconds: Double(seconds * 2), startPosition: 0, endPosition: Double(seconds * 2),
                              speed: 2, completed: completed, timeZone: .gmt)
    }
    try await history.save([
        part(1, 0, 30, sessionID: session), part(1, 60, 30, sessionID: session, completed: true),
        part(1, 120, 5), part(2, 130, 45), part(3, 200, 0, completed: true)
    ])
    let review = YearReview(year: 2026, summary: try await history.summary(year: 2026))
    #expect(review.seconds == 110 && review.contentSeconds == 220)
    #expect(review.longestSeconds == 60 && review.longestTitle == "桥")
    #expect(review.completed == 1)
    #expect(review.days == 1 && review.firstDay == 20261214)
    #expect(review.months[11] == 110 && review.peakHour == 19)
    #expect(review.works == 1 && review.genre == "日常")
    #expect(review.favorites.first?.episodes == 2)
    #expect(review.favorites.first?.seconds == 110)
}

@Test func yearReviewHidesNetworkLocationsInTitles() async throws {
    let temp = FileManager.default.temporaryDirectory.appendingPathComponent("review-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: temp) }
    let history = ViewingHistory(fileURL: temp.appendingPathComponent("test.sqlite"))
    let start = try Date("2026-01-02T00:00:00Z", strategy: .iso8601)
    let item = ViewingMedia(id: "stream", title: "播放 https://example.invalid/sample", kind: "movie")
    try await history.save(ViewingSegment(sessionID: UUID(), media: item, start: start, end: start.addingTimeInterval(1),
                                         wallSeconds: 1, contentSeconds: 1, startPosition: 0, endPosition: 1,
                                         speed: 1, timeZone: .gmt))
    let review = YearReview(year: 2026, summary: try await history.summary(year: 2026))
    #expect(review.peakHour == 0 && review.days == 1)
    #expect(review.favorites.first?.episodes == 0)
    #expect(review.longestTitle == "未命名影片")
    #expect(review.favorites.first?.title == "未命名影片")
}

@Test func yearReviewKeepsFilesOfOneNameApart() async throws {
    let temp = FileManager.default.temporaryDirectory.appendingPathComponent("review-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: temp) }
    let history = ViewingHistory(fileURL: temp.appendingPathComponent("test.sqlite"))
    let start = try Date("2026-05-01T12:00:00Z", strategy: .iso8601)
    for (i, path) in ["/甲/01.mkv", "/乙/01.mkv"].enumerated() {
        let from = start.addingTimeInterval(Double(i) * 100)
        try await history.save(ViewingSegment(sessionID: UUID(), media: .external(URL(fileURLWithPath: path)), start: from,
                                              end: from.addingTimeInterval(10), wallSeconds: 10, contentSeconds: 10,
                                              startPosition: 0, endPosition: 10, speed: 1, timeZone: .gmt))
    }
    let review = YearReview(year: 2026, summary: try await history.summary(year: 2026))
    #expect(review.works == 2 && review.favorites.map(\.title) == ["01", "01"])
    #expect(review.favorites.allSatisfy { $0.episodes == 0 })
}

@Test func yearReviewUsesLocalDecemberDates() throws {
    let zone = try #require(TimeZone(identifier: "Asia/Shanghai"))
    let begins = try Date("2026-12-24T16:00:00Z", strategy: .iso8601)
    let ends = try Date("2026-12-31T16:00:00Z", strategy: .iso8601)
    #expect(!YearReview.isSeason(begins.addingTimeInterval(-1), timeZone: zone))
    #expect(YearReview.isSeason(begins, timeZone: zone))
    #expect(YearReview.isSeason(ends.addingTimeInterval(-1), timeZone: zone))
    #expect(!YearReview.isSeason(ends, timeZone: zone))
}
