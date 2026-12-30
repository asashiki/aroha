import Foundation
import SwiftUI
import Testing
@testable import ArohaCore
@testable import ArohaDesign
@testable import ArohaPlayer
@testable import ArohaPluginSDK

/// Skins, player buttons, home shelves and detail sections of modules that consist of a script alone, in the real runtime.
@MainActor @Suite(.serialized) struct ScriptPlacesTests {
    private static let example = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Examples/corner.arohaplugin", isDirectory: true)
    private static let all = ["skins", "player.buttons", "home", "detail"]
    nonisolated private static let colours = ##"light: { background: "#F4FAF7", surface: "#FFFFFF", text: "#12231C", accent: "#1F7A5A" }, dark: { background: "#0D1512", surface: "#17221D", text: "#EDF7F2", accent: "#7FDDB8" }"##

    private func module(_ script: String, requires: [String] = all) throws -> TestModule {
        try TestModule(script, id: "test.places", requires: requires)
    }

    private func skins(_ id: String) -> [String] { ThemeState.shared.skins.map(\.id).filter { $0.hasPrefix(id + ".") } }

    private func texts(_ page: ScriptPage) -> [String] { page.content?.parts.compactMap { $0.text ?? $0.title } ?? [] }

    /// The example as it is in the repository: everything is there, and nothing is left when it is switched off.
    @Test func theExampleComesAndGoes() async throws {
        let manifest = try JSONDecoder().decode(PluginManifest.self, from: Data(contentsOf: Self.example.appendingPathComponent("manifest.json")))
        #expect(HostAccess.valid(manifest) && AppInfo.current.unsupportedReason(manifest) == nil)
        let module = try TestModule(String(contentsOf: Self.example.appendingPathComponent("main.js"), encoding: .utf8), id: manifest.id,
                                    requires: manifest.requires ?? [])
        defer { module.end() }
        let script = try #require(await module.start()), host = module.host
        #expect(script.lastError == nil)
        #expect(skins(manifest.id) == ["example.corner.mint"])
        #expect(host.playerControls.map(\.title) == ["几点看完", "笑点"] && host.playerControls.allSatisfy { !$0.isFixed })
        #expect(host.homeShelves.map(\.title) == ["看得最多"] && host.detailSections.count == 1)

        ThemeState.shared.choose("example.corner.mint")
        #expect(ThemeState.shared.skin.name == "薄荷")
        let pages = script.embedded
        host.deactivate(manifest.id)
        #expect(ThemeState.shared.skin.id == Skin.monochrome.id && skins(manifest.id).isEmpty)
        #expect(host.playerControls.isEmpty && host.homeShelves.isEmpty && host.detailSections.isEmpty)
        #expect(pages.count == 3 && pages.allSatisfy { $0.content == nil && !$0.isOpen })
        ThemeState.shared.choose(Skin.monochrome.id)
    }

    @Test func aPanelIsDrawnAndClicked() async throws {
        let module = try module("""
        let n = 0;
        aroha.buttons.add({ id: "count", title: "计数", symbol: "plus", panel: true }, (page) => {
          page.show(() => ({ type: "button", title: "n=" + n + " w=" + page.width, onTap: () => { n += 1; aroha.buttons.light("count", n % 2 === 1); page.redraw(); } }));
        });
        """)
        defer { module.end() }
        let script = try #require(await module.start()), page = try #require(script.embedded.first)
        page.appear(width: 0)
        #expect(await TestRoom.until(5) { texts(page) == ["n=0 w=276"] })
        page.send(try #require(page.content?.revision), 0, nil)
        #expect(await TestRoom.until(5) { texts(page) == ["n=1 w=276"] })
        #expect(script.buttonStates["button:count"]?.isLit == true)
        page.disappear()
    }

    /// Scrolling past a shelf and back doesn't ask the script again, ⌘R does.
    @Test func aShelfKeepsWhatItShows() async throws {
        let module = try module("""
        let n = 0;
        aroha.home.add({ id: "a", title: "栏目" }, (page, { refresh }) => { n += 1; page.show({ type: "text", text: n + " " + refresh }); });
        """)
        defer { module.end() }
        let script = try #require(await module.start()), page = try #require(script.embedded.first)
        page.appear(width: 1000)
        #expect(await TestRoom.until(5) { texts(page) == ["1 false"] && !page.isLoading })
        page.disappear()
        page.appear(width: 1000)
        try await Task.sleep(for: .milliseconds(100))
        #expect(texts(page) == ["1 false"])
        page.reload()
        #expect(await TestRoom.until(5) { texts(page) == ["2 true"] })
        page.disappear()
    }

    /// What is still loading for one work must not appear on the page of the next.
    @Test func aSectionNeverShowsAnotherWork() async throws {
        let module = try module("""
        const waiting = {};
        aroha.detail.add({ id: "a", title: "内容" }, async (page, { work }) => {
          await new Promise((ok) => { waiting[work.title] = ok; });
          page.show({ type: "text", text: work.title });
        });
        globalThis.release = (title) => waiting[title]();
        """)
        defer { module.end() }
        let script = try #require(await module.start()), page = try #require(script.embedded.first)
        let store = WorkStore(fileURL: nil)
        func work(_ title: String) -> String {
            ScriptWork.json(MediaItem(ref: ItemRef(serverId: "secret-server", itemId: "secret-item"), kind: .series, title: title), season: nil, works: store)
        }
        #expect(!work("甲").contains("secret") && work("甲") == work("甲"))
        page.appear(width: 1000, work: work("甲"))
        page.turn(to: work("乙"))
        _ = script.jsContext?.evaluateScript("release('甲')")
        try await Task.sleep(for: .milliseconds(100))
        #expect(page.content == nil && page.isLoading)
        _ = script.jsContext?.evaluateScript("release('乙')")
        #expect(await TestRoom.until(5) { texts(page) == ["乙"] && !page.isLoading })
        // Back to the first: its own content, not that of the second.
        page.turn(to: work("甲"))
        #expect(page.content == nil && page.work == work("甲"))
        page.disappear()
    }

    /// Four colours are enough, and the rest can be read on them.
    @Test func aSkinOfFourColours() async throws {
        let module = try module("aroha.skins.add({ id: 'one', name: '一', \(Self.colours), roundness: 9, imageOpacity: 1 });")
        defer { module.end() }
        #expect(await module.start()?.lastError == nil)
        let skin = try #require(ThemeState.shared.skins.first { $0.id == "test.places.one" })
        #expect(skin.roundness == 2 && skin.pictureOpacity == 0.4 && skin.picture == nil)
    }

    @Test(arguments: [
        (##"{ id: "a", name: "灰", light: { background: "#888888", surface: "#888888", text: "#999999", accent: "#000000" }, dark: { background: "#000000", surface: "#000000", text: "#FFFFFF", accent: "#FFFFFF" } }"##, "看不清"),
        (##"{ id: "a", name: "错", light: { background: "red", surface: "#FFFFFF", text: "#000000", accent: "#000000" }, dark: { background: "#000000", surface: "#000000", text: "#FFFFFF", accent: "#FFFFFF" } }"##, "#RRGGBB"),
        (#"{ id: "a", name: "少" }"#, "要有"), ("{ id: 'a', name: '', \(colours) }", "name"), ("{ id: 'A b', name: '名', \(colours) }", "id"),
        ("{ id: 'a', name: '白', panel: '#FFFFFF', \(colours) }", "panel"), ("{ id: 'a', name: '图', image: 'https://elsewhere.example/a.jpg', \(colours) }", "hosts"),
    ]) func aBadSkinIsRefused(skin: String, reason: String) async throws {
        let module = try module("aroha.skins.add(\(skin));")
        defer { module.end() }
        let script = await module.start()
        #expect(skins("test.places").isEmpty)
        #expect(script == nil || script?.lastError?.contains(reason) == true, "\(script?.lastError ?? "-")")
    }

    @Test(arguments: [
        "aroha.buttons.add({ id: 'a', title: '太长的按钮名字' }, () => {})", "aroha.buttons.add({ title: '无' }, () => {})",
        "aroha.home.add({ id: 'a' }, () => {})", "aroha.home.add({ id: 'A', title: '名' }, () => {})", "aroha.detail.add({ id: 'a', title: '名' })",
        "for (const id of ['a', 'b', 'c', 'd']) aroha.buttons.add({ id, title: id }, () => {})",
        "for (const id of ['a', 'b', 'c']) aroha.home.add({ id, title: id }, () => {})", "for (const id of ['a', 'a']) aroha.detail.add({ id, title: id }, () => {})",
    ]) func mistakesAreRefused(script: String) async throws {
        let module = try module(script)
        defer { module.end() }
        let plugin = await module.start()
        #expect(plugin == nil || plugin?.lastError != nil)
    }

    @Test func nothingWorksWithoutTheCapability() async throws {
        let module = try module("""
        try { aroha.buttons.add({ id: "a", title: "a" }, () => {}); aroha.home.add({ id: "a", title: "a" }, () => {});
        aroha.detail.add({ id: "a", title: "a" }, () => {}); aroha.skins.add({ id: "a", name: "a", \(Self.colours) }); } catch (_) {}
        """, requires: ["settings"])
        defer { module.end() }
        _ = await module.start()
        let host = module.host
        #expect(host.playerControls.isEmpty && host.homeShelves.isEmpty && host.detailSections.isEmpty && skins("test.places").isEmpty)
    }
}
