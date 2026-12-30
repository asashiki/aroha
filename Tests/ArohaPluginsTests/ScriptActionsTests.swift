import Foundation
import Testing
@testable import ArohaControl
@testable import ArohaCore
@testable import ArohaPlayer
@testable import ArohaPlugins
@testable import ArohaPluginSDK

/// Actions of modules that consist of a script alone, in the real runtime.
@MainActor @Suite(.serialized) struct ScriptActionsTests {
    private static let example = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Examples/bookmark.arohaplugin", isDirectory: true)

    private func module(_ script: String, requires: [String] = ["actions", "playback"]) throws -> TestModule {
        try TestModule(script, id: "test.actions", requires: requires)
    }

    private func names() -> [String] { PlayerActions.shared.list.filter { $0.owner == "test.actions" }.map(\.name) }

    private func problem(_ name: String, _ arguments: PlayerAction.Arguments = [:]) async -> ActionError? {
        do { _ = try await PlayerActions.shared.perform(name, arguments) } catch { return error as? ActionError }
        return nil
    }

    /// The example as it is in the repository: found by voice and by the terminal, and gone when it is switched off.
    @Test func theExampleIsSpokenAndTyped() async throws {
        let manifest = try JSONDecoder().decode(PluginManifest.self, from: Data(contentsOf: Self.example.appendingPathComponent("manifest.json")))
        #expect(HostAccess.valid(manifest) && AppInfo.current.unsupportedReason(manifest) == nil)
        let module = try TestModule(String(contentsOf: Self.example.appendingPathComponent("main.js"), encoding: .utf8), id: manifest.id,
                                    requires: manifest.requires ?? [])
        defer { module.end() }
        let script = try #require(await module.start())
        #expect(script.lastError == nil)

        TestFilms.rehearse()
        let model = PlayerModel.shared
        model.stop()
        #expect(await problem("example.bookmark.mark")?.message == "没有正在播放的内容")
        model.load(PlaybackRequest(url: try GeneratedSubtitlesTests.film(), title: "grey"))
        defer { model.stop() }
        try #require(await TestRoom.until(20) { model.session.started && model.duration > 0 })
        model._setPaused(true)
        #expect(await problem("example.bookmark.return")?.message == "这部影片还没有标记")

        let typed = try ControlCommand.parse(["run", "example.bookmark.mark"])
        #expect(typed.action == "example.bookmark.mark")
        let place = try #require(try await PlayerActions.shared.perform(typed.action)["position"]?.number)

        model.seek(to: model.duration / 2)
        try #require(await TestRoom.until(10) { abs(model.position - model.duration / 2) < 1 })
        // From what was heard to what is done.
        await VoiceCommands.shared.answer("回到标记。", CommandMatcher(PlayerActions.shared.list), [], said: .now)
        #expect(VoiceCommands.shared.heard.first?.isDone == true, "\(VoiceCommands.shared.heard)")
        #expect(await TestRoom.until(10) { abs(model.position - place) < 1 })
        VoiceCommands.shared.end()

        module.host.deactivate(manifest.id)
        #expect(!PlayerActions.shared.has("example.bookmark.mark"))
        #expect(CommandMatcher(PlayerActions.shared.list).match("记住这里") == nil)
    }

    @Test func argumentsAndResultsPass() async throws {
        let module = try module("""
        aroha.actions.add({ name: "echo", summary: "回声", parameters: [
          { name: "seconds", type: "number", required: true, min: 1, max: 600 }, { name: "mode", type: "string", options: ["a", "b"] },
        ], phrases: [{ text: "十分钟后提醒我", arguments: { seconds: 600 } }] }, async (given) => ({ given }));
        aroha.actions.add({ name: "silent", summary: "没有结果" }, () => {});
        aroha.actions.add({ name: "broken", summary: "出错" }, () => { throw new Error("坏了"); });
        """)
        defer { module.end() }
        _ = await module.start()
        #expect(names() == ["test.actions.broken", "test.actions.echo", "test.actions.silent"])
        #expect(try await PlayerActions.shared.perform("test.actions.echo", ["seconds": .number(5), "mode": .string("a")])
            == .object(["given": .object(["seconds": .number(5), "mode": .string("a")])]))
        #expect(try await PlayerActions.shared.perform("test.actions.silent") == .null)
        #expect(await problem("test.actions.broken") == ActionError("module_failed", "坏了"))
        for arguments: PlayerAction.Arguments in [[:], ["seconds": .number(0)], ["seconds": .string("5")], ["seconds": .number(5), "mode": .string("c")]] {
            #expect(await problem("test.actions.echo", arguments)?.code == "invalid_argument")
        }
        let command = CommandMatcher(PlayerActions.shared.list).match("五分钟后提醒我")
        #expect(command?.action == "test.actions.echo" && command?.arguments == ["seconds": .number(300)])
    }

    /// Whoever waits for a module that is switched off is told so.
    @Test func switchingOffEndsTheWait() async throws {
        let module = try module(#"aroha.actions.add({ name: "never", summary: "不会完成" }, () => new Promise(() => {}));"#)
        defer { module.end() }
        _ = await module.start()
        let waiting = Task { await problem("test.actions.never") }
        try await Task.sleep(for: .milliseconds(200))
        module.host.deactivate("test.actions")
        #expect(await waiting.value?.code == "unavailable")
        #expect(names().isEmpty)
    }

    /// The player's own words stay the player's.
    @Test func aModuleCannotTakeThePlayersWords() async throws {
        let module = try module(#"aroha.actions.add({ name: "aaa", summary: "抢口令", phrases: ["暂停", "截图"] }, () => {});"#)
        defer { module.end() }
        _ = await module.start()
        let matcher = CommandMatcher(PlayerActions.shared.list)
        #expect(names().count == 1 && matcher.match("暂停")?.action == "pause" && matcher.match("截图")?.action == "screenshot")
    }

    @Test(arguments: [
        #"{ name: "Bad Name", summary: "x" }"#, #"{ name: "a" }"#, #"{ name: "a", summary: "" }"#, #"{ name: "a", summary: "x", certainty: "maybe" }"#,
        #"{ name: "a", summary: "x", phrases: ["跳"] }"#, #"{ name: "a", summary: "x", phrases: [{ text: "跳过", arguments: { no: 1 } }] }"#,
        #"{ name: "a", summary: "x", parameters: [{ name: "n", type: "date" }] }"#, #"{ name: "a", summary: "x", parameters: [{ name: "n", type: "number", min: 2, max: 1 }] }"#,
    ]) func mistakesAreRefused(info: String) async throws {
        let module = try module("aroha.actions.add(\(info), () => {});")
        defer { module.end() }
        let script = await module.start()
        #expect(names().isEmpty)
        #expect(script == nil || script?.lastError?.hasPrefix("actions.add") == true)
    }

    @Test func onlyWhatIsAllowedRuns() async throws {
        let module = try module("")
        defer { module.end() }
        let script = try #require(await module.start())
        PlayerModel.shared.stop()
        #expect(await script.value("aroha.actions.run('pause')") == "!没有正在播放的内容")
        for name in ["history", "search", "open", "status", "nothing"] {
            #expect(await script.value("aroha.actions.run('\(name)')").hasPrefix("!模块不能调用动作"))
        }
        // Only while the script starts.
        _ = await script.value("aroha.actions.add({ name: 'late', summary: 'x' }, () => {})")
        #expect(names().isEmpty)
    }

    @Test func nothingWorksWithoutTheCapability() async throws {
        let module = try module("", requires: ["playback"])
        defer { module.end() }
        let script = try #require(await module.start())
        #expect(await script.value("aroha.actions.run('pause')").contains("requires"))
    }
}
