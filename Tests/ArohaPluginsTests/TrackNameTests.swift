import ArohaPlayer
import Testing

struct TrackNameTests {
    private func name(_ title: String?, _ language: String?, _ codec: String?, of kind: Track.Kind = .subtitle) -> String {
        Track(id: 2, kind: kind, title: title, language: language, codec: codec, isExternal: false, isSelected: false, isDefault: false).displayTitle
    }

    @Test func codesBecomeWords() {
        #expect(name(nil, "chi", "subrip") == "中文 · SRT")
        #expect(name(nil, "zh-Hans", "hdmv_pgs_subtitle") == "简体中文 · PGS")
        #expect(name(nil, "cht", "ass") == "繁体中文 · ASS")
        #expect(name(nil, "jpn", "pcm_s24le", of: .audio) == "日语 · PCM")
    }

    @Test func aTrackWithoutANameIsNumbered() {
        #expect(name(nil, nil, "subrip") == "字幕 2 · SRT")
        #expect(name("", "und", nil) == "字幕 2")
        #expect(name(nil, nil, "aac", of: .audio) == "音轨 2 · AAC")
    }

    @Test func aTracksOwnNameStays() {
        #expect(name("喵萌奶茶屋", "chi", "ass") == "喵萌奶茶屋 · 中文 · ASS")
        #expect(name("简体中文", "chi", "subrip") == "简体中文 · SRT")
        #expect(name("Signs · Songs", "eng", "ass") == "Signs · Songs · 英语 · ASS")
    }

    @Test func aServersCodesAreNotShownTwice() {
        #expect(name("chi · SUBRIP", "chi", "subrip") == "中文 · SRT")
        #expect(name("chi · SRT", "chi", "subrip") == "中文 · SRT")
        #expect(name("SUBRIP", nil, "subrip") == "字幕 2 · SRT")
        #expect(name("chi", "chi", nil) == "中文")
    }
}
