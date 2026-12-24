import Foundation
import Testing
@testable import ArohaCore

@Test func releaseNamesNameTheirEpisode() {
    let names: [(name: String, show: String, season: Int, episode: Int?)] = [
        ("[LoliHouse] Sousou no Frieren 2nd Season - 03 [WebRip 1080p HEVC-10bit AAC][简繁内封字幕]", "Sousou no Frieren 2nd Season", 1, 3),
        ("[SubsPlease] One Piece - 1122 (1080p) [6A3F0E1B]", "One Piece", 1, 1122),
        ("[Group] 86 - Eighty Six - 05v2 [1080p]", "86 - Eighty Six", 1, 5),
        ("[Group]_Title_-_12_END_[1080p]", "Title", 1, 12),
        ("Steins;Gate 0 - 07 - Vega and Altair", "Steins;Gate 0", 1, 7),
        ("[Sakurato] Sousou no Frieren [03][AVC-8bit 1080p AAC][CHS]", "Sousou no Frieren", 1, 3),
        ("[Nekomoe kissaten][Sousou no Frieren][03v2][1080p][JPSC]", "Sousou no Frieren", 1, 3),
        ("[Group][2024][Title][03][1080p]", "Title", 1, 3),
        ("【喵萌奶茶】★10月新番★[葬送的芙莉莲][12.5][1080p] [简日双语]", "葬送的芙莉莲", 1, nil),
        ("Frieren.Beyond.Journeys.End.S01E03.1080p.CR.WEB-DL.AAC2.0.H.264-VARYG", "Frieren Beyond Journeys End", 1, 3),
        ("Breaking Bad - s05e14 - Ozymandias", "Breaking Bad", 5, 14),
        ("葬送的芙莉莲 第二季 第03话", "葬送的芙莉莲 第二季", 1, 3),
        ("三体 EP08", "三体", 1, 8),
    ]
    for (name, show, season, episode) in names {
        #expect(FileTitle.read(name) == FileTitle(title: show, isEpisode: true, season: season, episode: episode), "\(name)")
    }
}

@Test func namesOfFilmsLoseOnlyTheirTags() {
    let names = [
        "[LoliHouse] Kimi no Na wa [BDRip 1080p HEVC]": "Kimi no Na wa",
        "Blade.Runner.2049.2017.2160p.UHD.BluRay.x265": "Blade Runner 2049",
        "1917 (2019) [1080p]": "1917",
    ]
    for (name, title) in names { #expect(FileTitle.read(name) == FileTitle(title: title), "\(name)") }
}

@Test func otherNamesStayAsTheyAre() {
    for name in ["你的名字。", "家庭录像 2026-12-12", "IMG_2031", "Concert - 2026", "2001 - A Space Odyssey", "Blade Runner 2049",
                 "S01E03", "第03话", "[家庭] 春节", "[1080p]", ""] {
        #expect(FileTitle.read(name) == FileTitle(title: name), "\(name)")
    }
}

/// The record keeps the name of the file.
@Test func filesOfOneShowAddUpToOneWork() async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("aroha-files-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let history = ViewingHistory(fileURL: folder.appendingPathComponent("test.sqlite"))
    let start = try Date("2026-12-20T12:00:00Z", strategy: .iso8601)
    // The second episode twice, from two files.
    let files = ["01 [1080p][CHS]", "02 [1080p][CHS]", "02v2 [1080p][CHS]", "03 [1080p][CHS]"]
    for (n, file) in files.enumerated() {
        let media = ViewingMedia.external(URL(fileURLWithPath: "/tmp/[Nekomoe kissaten] Sousou no Frieren - \(file).mkv"))
        #expect(media.title.hasPrefix("[Nekomoe kissaten]"))
        let begin = start.addingTimeInterval(Double(n) * 3600)
        try await history.save(ViewingSegment(sessionID: UUID(), media: media, start: begin, end: begin.addingTimeInterval(1440), wallSeconds: 1440,
                                              contentSeconds: 1440, startPosition: 0, endPosition: 1440, speed: 1, completed: true, timeZone: .gmt))
    }
    let summary = try await history.summary(year: 2026)
    #expect(summary.byWorkID.values.map(\.wallSeconds) == [5760])
    let review = YearReview(year: 2026, summary: summary)
    #expect(review.favorites.map(\.title) == ["Sousou no Frieren"])
    #expect(review.favorites.first?.episodes == 3)
}
