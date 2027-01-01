@testable import ArohaDanmaku
import Testing

struct DanmakuTitleMatchTests {
    private func found(_ titles: [String], for keyword: String, season: Int = 1) -> [String] {
        let works = titles.enumerated().map { DanmakuRelay.Anime(id: $0.offset, title: $0.element, type: "tvseries", episodes: [.init(id: 1, title: "第1话")]) }
        return DanmakuTitleMatch.ranked(works, keyword: keyword, season: season, movie: false).sorted { $0.1 > $1.1 }.map(\.0.title)
    }

    @Test func aTitleTranslatedWithOneMoreCharacterIsFound() {
        #expect(found(["加油吧！中村君！！"], for: "加油！中村君！！") == ["加油吧！中村君！！"])
    }

    @Test func theSameTitleComesBeforeANearOne() {
        #expect(found(["加油吧！中村君！！", "加油！中村君！！"], for: "加油！中村君！！").first == "加油！中村君！！")
    }

    @Test func otherWorksAreNotTakenForIt() {
        #expect(found(["机动战士高达00"], for: "机动战士高达01").isEmpty)
        #expect(found(["轻音部"], for: "轻音少").isEmpty)
        #expect(found(["加油吧！中村同学！！"], for: "加油！中村君！！").isEmpty)
        #expect(found(["加油吧！中村君！！"], for: "加油！中村君！！", season: 2).isEmpty)
    }
}
