import Foundation
import JavaScriptCore
import Testing
@testable import ArohaCore
@testable import ArohaDanmaku
@testable import ArohaDesign
@testable import ArohaPlayer
@testable import ArohaPlugins
@testable import ArohaPluginSDK

/// A module made of `script`, in the real runtime, with a cache folder of its own.
@MainActor final class TestModule {
    let host: PluginHost
    let folder: URL
    let id: String

    init(_ script: String, id: String = "test.subs", requires: [String] = ["subtitles", "danmaku", "cache", "settings", "playback"]) throws {
        self.id = id
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("aroha-module-\(UUID().uuidString)", isDirectory: true)
        folder = root.appendingPathComponent("test.arohaplugin", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(script.utf8).write(to: folder.appendingPathComponent("main.js"))
        host = PluginHost(startMarker: root.appendingPathComponent("starting"), caches: root.appendingPathComponent("caches", isDirectory: true))
        var manifest = PluginManifest(id: id, name: "测试", summary: "", symbol: "star", tint: "#000000", kind: .script, enabledByDefault: true)
        manifest.requires = requires
        host.registerScript(manifest, at: folder, receipt: nil)
    }

    func start() async -> ScriptPlugin? {
        await host.activate(id)
        return host.instance(ScriptPlugin.self, id: id)
    }

    /// Ends it and removes its files.
    func end() {
        host.deactivate(id)
        try? FileManager.default.removeItem(at: folder.deletingLastPathComponent())
    }
}

@MainActor extension ScriptPlugin {
    /// JSON of an expression, waited for when it is a promise. "!" and the message when it fails.
    func value(_ expression: String) async -> String {
        jsContext?.evaluateScript("""
        globalThis.__out = undefined;
        (async () => (\(expression)))().then((v) => { __out = JSON.stringify(v) ?? "undefined"; }, (e) => { __out = "!" + e.message; });
        """)
        _ = await TestRoom.until(10) { self.jsContext?.evaluateScript("__out")?.isString == true }
        return jsContext?.evaluateScript("__out")?.toString() ?? "nil"
    }
}

@MainActor @Suite(.serialized) struct ScriptSubtitlesTests {
    /// The runtime works with the app's own player.
    private func play(_ text: String = "1\n00:00:01,000 --> 00:00:02,000\n<i>hi</i>\n") async throws -> PlayerModel {
        TestFilms.rehearse()
        let model = PlayerModel.shared
        model.stop()
        var request = PlaybackRequest(url: try GeneratedSubtitlesTests.film(), title: "grey")
        request.externalSubtitles = [ExternalTrack(kind: .subtitle, url: Bundle.fixture("source.srt", text), title: "原文", language: "ja")]
        model.load(request)
        try #require(await TestRoom.until(20) { model.session.started && model.tracks.contains { $0.kind == .subtitle } })
        model._setPaused(true)
        return model
    }

    @Test func readsAddsReplacesAndCleansUp() async throws {
        let module = try TestModule("""
        globalThis.changes = 0;
        aroha.subtitles.onChange(() => { changes += 1; });
        """)
        defer { module.end() }
        let script = try #require(await module.start())
        #expect(await script.value("[aroha.player.film, aroha.subtitles.list()]") == "[null,[]]")
        let model = try await play()
        defer { model.stop() }
        try #require(await TestRoom.until(5) { script.jsContext?.evaluateScript("changes").toInt32() ?? 0 > 0 })
        #expect(await script.value("aroha.player.film").hasPrefix("\"file/"))
        #expect(await script.value("aroha.subtitles.list().map((t) => [t.title, t.language, t.text, t.external, t.own])") == #"[["原文","ja",true,true,null]]"#)
        #expect(await script.value("aroha.subtitles.read(aroha.subtitles.list()[0].id)") .contains(#""text":"hi""#))
        #expect(await script.value("aroha.subtitles.read('99')") == "!找不到这条字幕")
        #expect(await script.value("aroha.subtitles.add({ id: 'x', title: 'X' })").hasPrefix("!subtitles.add"))

        // A burst: the first and the last count, nothing in between.
        #expect(await script.value("""
        [1, 2, 3, 4].forEach((n) => aroha.subtitles.add({ id: "zh", title: "中文 · AI", language: "zh", select: "secondary",
          cues: [{ start: 0, end: 30, text: "第" + n, note: "n" }] }))
        """) == "undefined")
        try #require(await TestRoom.until(5) { model.secondarySubtitle?.title == "中文 · AI" })
        let first = try #require(model.secondarySubtitleId)
        #expect(await script.value("aroha.subtitles.list().find((t) => t.own === 'zh').secondary") == "true")
        try #require(await TestRoom.until(5) { model.secondarySubtitleId != first && model.secondarySubtitleId != nil })
        #expect(await script.value("aroha.subtitles.read(aroha.subtitles.list().find((t) => t.own === 'zh').id).then((r) => r.cues.map((c) => [c.start, c.end, c.text]))")
                == #"[[0,30,"第4"]]"#)

        module.host.deactivate(module.id)
        #expect(model.secondarySubtitleId == nil)
        #expect(!model.tracks.contains { $0.title == "中文 · AI" })
        try #require(await TestRoom.until(5) { model.selectedSubtitle?.title != "中文 · AI" })
    }

    @Test func aPlaceAskedForIsNotLostInTheQueue() async throws {
        let module = try TestModule("")
        defer { module.end() }
        let script = try #require(await module.start())
        let model = try await play()
        defer { model.stop() }
        // The first goes at once and asks for nothing, the second waits and is overtaken by the third.
        _ = await script.value("""
        [undefined, "secondary", undefined].forEach((select, n) => aroha.subtitles.add({ id: "zh", title: "中文", select,
          cues: [{ start: 0, end: 30, text: "第" + n }] }))
        """)
        #expect(await TestRoom.until(5) { model.secondarySubtitle?.title == "中文" })
        #expect(await script.value("aroha.subtitles.read(aroha.subtitles.list().find((t) => t.secondary).id).then((r) => r.cues[0].text)") == #""第2""#)
    }

    @Test func aTrackOnItsWayDoesNotReachTheNextFilm() async throws {
        let module = try TestModule("")
        defer { module.end() }
        let script = try #require(await module.start())
        let model = try await play()
        defer { model.stop() }
        _ = await script.value("[1, 2].forEach((n) => aroha.subtitles.add({ id: 'a', title: 'A', cues: [{ start: 0, end: 9, text: 'x' }] }))")
        let next = try await play()
        try await Task.sleep(for: .milliseconds(1400))
        #expect(!next.tracks.contains { $0.title == "A" })
        // Given while the film still loads: there as soon as it runs.
        model.load(PlaybackRequest(url: try GeneratedSubtitlesTests.film(), title: "again"))
        _ = await script.value("aroha.subtitles.add({ id: 'b', title: 'B', select: 'primary', cues: [{ start: 0, end: 9, text: 'x' }] })")
        #expect(await TestRoom.until(20) { model.selectedSubtitle?.title == "B" })
    }

    @Test func panelSendsClicksAndFallsAwayWithItsModule() async throws {
        let module = try TestModule("""
        let on = false, lang = "ja", taps = 0;
        aroha.subtitles.panel({ title: "翻译" }, (page) => page.show(() => [
          { type: "select", title: "语言", selected: lang, options: [{ value: "ja", label: "日语" }, { value: "pgs", label: "图片", disabled: true }],
            onChange: (v) => { lang = v; page.redraw(); } },
          { type: "switch", title: "双语", on, onChange: (v) => { on = v; page.redraw(); } },
          { type: "text", text: `${typeof on} ${on} ${lang} ${taps} ${page.width}` },
          { type: "button", title: "开始", onTap: () => { taps += 1; page.redraw(); } },
        ]));
        """)
        defer { module.end() }
        let script = try #require(await module.start())
        #expect(script.lastError == nil)
        #expect(module.host.subtitlePanels.map(\.title) == ["翻译"])
        let page = try #require(script.panel)
        page.appear(width: 0)
        func parts() -> [PagePart] { page.content?.parts ?? [] }
        try #require(await TestRoom.until(5) { parts().count == 4 })
        #expect(parts()[0].options?[1].disabled == true)
        #expect(parts()[2].text == "boolean false ja 0 276")
        page.send(page.content!.revision, parts()[1].onChange!, "true")
        #expect(parts()[1].on == true)
        page.send(page.content!.revision, parts()[0].onChange!, "en")
        page.send(page.content!.revision, parts()[3].onTap!, nil)
        #expect(parts()[2].text == "boolean true en 1 276")
        module.host.deactivate(module.id)
        #expect(module.host.subtitlePanels.isEmpty)
        #expect(page.content == nil)
    }

    @Test func nothingWithoutTheCapability() async throws {
        let module = try TestModule("", requires: [])
        defer { module.end() }
        let script = try #require(await module.start())
        #expect(await script.value("aroha.subtitles.list()").hasPrefix("!"))
        #expect(await script.value("aroha.cache.get('a')").hasPrefix("!"))
        #expect(await script.value("aroha.danmaku.texts()") == "[]")
        script.jsContext?.evaluateScript("aroha.subtitles.panel({ title: '甲' }, () => {})")
        #expect(module.host.subtitlePanels.isEmpty)
    }
}

@MainActor @Suite(.serialized) struct ScriptCacheTests {
    @Test func keepsValuesUntilUninstalled() async throws {
        let module = try TestModule("")
        defer { module.end() }
        var script = try #require(await module.start())
        #expect(await script.value("aroha.cache.get('a')") == "undefined")
        #expect(await script.value("aroha.cache.set('a', { b: [1, '二'] }).then(() => aroha.cache.get('a'))") == #"{"b":[1,"二"]}"#)
        #expect(await script.value("aroha.cache.set('n', null).then(() => aroha.cache.get('n'))") == "null")
        #expect(await script.value("aroha.cache.set('f', () => 1)").hasPrefix("!"))
        #expect(await script.value("aroha.cache.set('x'.repeat(201), 1)").hasPrefix("!"))
        #expect(await script.value("aroha.cache.set('big', 'x'.repeat(4194304))") == "!cache 里一项最多 4 MB")
        #expect(await script.value("aroha.cache.remove('n').then(() => aroha.cache.get('n'))") == "undefined")
        module.host.deactivate(module.id)
        script = try #require(await module.start())
        #expect(await script.value("aroha.cache.get('a')") == #"{"b":[1,"二"]}"#)

        let folder = ScriptCache.folder(of: module.id, in: module.host.caches)
        #expect(FileManager.default.fileExists(atPath: folder.path))
        #expect(module.host.uninstall(module.id))
        #expect(await TestRoom.until(5) { !FileManager.default.fileExists(atPath: folder.path) })
    }

    @Test func leastRecentlyUsedGoesFirst() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("aroha-cache-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        var cache = ScriptCache(folder: root)
        cache.limit = 250
        for key in ["a", "b"] {
            try cache.set(key, Data(count: 100))
            Thread.sleep(forTimeInterval: 0.02)
        }
        _ = cache.get("a")
        Thread.sleep(forTimeInterval: 0.02)
        try cache.set("c", Data(count: 100))
        #expect(cache.get("a") != nil && cache.get("b") == nil && cache.get("c") != nil)
    }
}

@MainActor @Suite(.serialized) struct DanmakuReplaceTests {
    @Test func wordsAreReplacedBeforeTheConversion() async throws {
        let store = DanmakuStore.shared
        let wasOn = DanmakuS2T.isOn
        defer { DanmakuS2T.isOn = wasOn; store.stop() }
        func comment(_ id: Int, _ text: String) -> DanmakuComment { DanmakuComment(id: id, time: Double(id), mode: 1, color: 0xFFFFFF, text: text) }
        DanmakuS2T.isOn = false
        store.setComments([comment(1, "すごい"), comment(2, "開始"), comment(3, "すごい")])
        #expect(store.texts().map(\.text) == ["すごい", "開始"] && store.texts().map(\.count) == [2, 1])
        let token = store.resetToken, loaded = store.loaded
        store.replace(["すごい": "厲害"])
        #expect(store.comments.map(\.text) == ["厲害", "開始", "厲害"])
        #expect(store.resetToken == token && store.loaded == loaded)
        DanmakuS2T.isOn = true
        store.refreshConversion()
        #expect(store.comments.map(\.text) == ["厉害", "开始", "厉害"])
        // Still asked for in the words they came in.
        #expect(store.texts().first?.text == "すごい")
        store.replace(nil)
        #expect(store.comments.map(\.text) == ["すごい", "开始", "すごい"])
        store.replace(["すごい": "厲害"])
        store.setComments([comment(1, "すごい")])
        #expect(store.comments.map(\.text) == ["すごい"] && store.loaded == loaded + 1)
    }

    @Test func aModuleReplacesAndItsWordsGoWithIt() async throws {
        let store = DanmakuStore.shared
        let module = try TestModule("globalThis.changes = 0; aroha.danmaku.onChange(() => { changes += 1; });")
        module.host.danmaku = store
        defer { module.end(); store.stop() }
        let script = try #require(await module.start())
        store.setComments([DanmakuComment(id: 1, time: 1, mode: 1, color: 0, text: "a"), DanmakuComment(id: 2, time: 2, mode: 1, color: 0, text: "a")])
        #expect(await TestRoom.until(5) { script.jsContext?.evaluateScript("changes").toInt32() == 1 })
        #expect(await script.value("aroha.danmaku.texts()").contains(#""count":2"#))
        _ = await script.value("aroha.danmaku.replace({ a: '甲', b: 1 })")
        #expect(store.comments.map(\.text) == ["甲", "甲"])
        try await Task.sleep(for: .milliseconds(100))
        #expect(script.jsContext?.evaluateScript("changes").toInt32() == 1)
        module.host.deactivate(module.id)
        #expect(store.comments.map(\.text) == ["a", "a"])
    }

    /// Hidden comments have no texts, so a module that counted them then has to count again.
    @Test func showingAndHidingIsAChange() async throws {
        let store = DanmakuStore.shared, wasShown = store.enabled
        let module = try TestModule("globalThis.counts = []; aroha.danmaku.onChange(() => { counts.push(aroha.danmaku.texts().length); });")
        module.host.danmaku = store
        defer { module.end(); store.enabled = wasShown; store.stop() }
        store.enabled = false
        store.setComments([DanmakuComment(id: 1, time: 1, mode: 1, color: 0, text: "a")])
        let script = try #require(await module.start())
        store.enabled = true
        #expect(await TestRoom.until(5) { script.jsContext?.evaluateScript("String(counts)").toString() == "1" })
        store.enabled = false
        #expect(await TestRoom.until(5) { script.jsContext?.evaluateScript("String(counts)").toString() == "1,0" })
    }

    /// Nothing here waits, so the match that showing them starts is given up before it asks the network.
    @Test func hiddenOnesAreFetchedOnceShown() {
        let store = DanmakuStore.shared, wasShown = store.enabled
        defer { store.enabled = wasShown; store.stop() }
        var request = PlaybackRequest(url: URL(fileURLWithPath: "/film.mkv"), title: "Film")
        request.source = PlaybackSource(item: MediaItem(ref: ItemRef(serverId: "test", itemId: "film"), kind: .movie, title: "Film"), url: request.url)
        store.stop()
        store.enabled = false
        store.play(request)
        #expect(store.status == .off)
        store.enabled = true
        #expect(store.status == .loading)
        store.stop()
        store.enabled = false
        store.enabled = true
        #expect(store.status == .idle)
    }
}
