import Foundation
import ArohaCore
import ArohaPlayer
@testable import ArohaPluginSDK

/// Passes values that are hard to convert to every function of the API, during startup and afterwards. A crash ends this
/// process, so reaching the end is the result.
@MainActor func hostileCheck() async throws -> [String] {
    var out: [String] = []
    func expect(_ name: String, _ ok: Bool, _ detail: String = "") { out.append((ok ? "ok   " : "FAIL ") + name + (ok ? "" : ": \(detail)")) }

    let script = try Script(hosts: nil, main: """
        const values = (() => {
          const ring = {}; ring.self = ring;
          const loop = []; loop.push(loop);
          let deep = []; for (let i = 0; i < 100000; i++) deep = [deep];
          const bad = { toString() { throw bad; }, valueOf() { throw bad; }, toJSON() { throw bad; } };
          const endless = { toString() { return endless + ""; } };
          const trap = () => { throw new Error("trap"); };
          const traps = { get: trap, has: trap, ownKeys: trap, getPrototypeOf: trap, getOwnPropertyDescriptor: trap, apply: trap };
          const lazy = {};
          for (const k of ["id", "title", "symbol", "placement", "note", "shader", "method", "headers", "body", "url", "language", "length", "then", "line", "toString"])
            Object.defineProperty(lazy, k, { enumerable: true, get: trap });
          return [5, NaN, Infinity, 1e300, -1e300, Symbol("x"), 10n ** 400n, ring, loop, deep, bad, endless, lazy, new Proxy({}, traps), new Proxy([], traps),
                  new Proxy(() => {}, traps), null, undefined, true, "", "x".repeat(1000000), "\\ud800", () => {}, new Date(NaN), new Uint8Array(3)];
        })();
        const U = "https://api.example.com/", f = () => {};
        const calls = [
          v => aroha.fetch(v), v => aroha.fetch(U, v), v => aroha.fetch(U, { method: v }), v => aroha.fetch(U, { headers: v }), v => aroha.fetch(U, { headers: { a: v } }),
          v => aroha.fetch(U, { body: v }), v => aroha.fetch(U, { body: { a: v } }), v => aroha.fetch(U, { body: [v] }),
          v => aroha.settings.get(v), v => aroha.settings.set(v, 1), v => aroha.settings.set("any", v), v => aroha.settings.set("any", { a: v }),
          v => aroha.settings.set("count", v), v => aroha.settings.set("level", v), v => aroha.settings.set("server", v), v => aroha.settings.get("any"),
          v => aroha.toast(v), v => aroha.log(v), v => aroha.log(v, [v], { v }), v => console.error(v),
          v => aroha.menu.add(v, f), v => aroha.menu.add({ id: v }, f), v => aroha.menu.add({ title: v }, f), v => aroha.menu.add({ symbol: v }, f),
          v => aroha.menu.add({ placement: v }, f), v => aroha.menu.add({}, v),
          v => aroha.overlay.text(v, "a"), v => aroha.overlay.text("a", v),
          v => aroha.filters.add(v), v => aroha.filters.add({ id: v, title: v, note: v, shader: v }), v => aroha.filters.add({ id: "a", title: "a", note: v, shader: "" }),
          v => aroha.player.seek(v), v => aroha.player.setProperty(v, "1"), v => aroha.player.setProperty("volume", v), v => aroha.player.setProperty("sub-delay", v),
          v => aroha.player.command(v), v => aroha.player.command([v]), v => aroha.player.command(["seek", v]), v => aroha.player.command(["add", "volume", v]),
          v => aroha.player.command(["sub-add", v]), v => aroha.player.command(["show-text", v]), v => aroha.player.pause(v), v => aroha.player.play(v),
          v => setTimeout(v, 0), v => setTimeout(f, v), v => clearTimeout(v),
          v => aroha.onPlayback(v), v => aroha.markers.provide(v),
        ];
        let ran = 0;
        const runAll = () => { for (const v of values) for (const call of calls) { ran++; try { const r = call(v); if (r && r.catch) r.catch(f); } catch (_) {} } };
        runAll();
        """)
    let count = Int(script.run("values.length")) ?? 0
    expect("every function took every value during startup", count > 20 && script.run("ran === values.length * calls.length") == "true", script.plugin.lastError ?? "")
    script.run("runAll()")
    expect("and again afterwards", script.run("ran === 2 * values.length * calls.length") == "true")
    for key in ["count", "level"] {
        let stored = UserDefaults.standard.object(forKey: "plugin.check.access.\(key)") as? Double
        expect("\(key) stayed usable", stored == nil || abs(stored!) < 1e12, "\(stored ?? 0)")
    }

    // Errors nobody catches.
    for i in 0..<count { script.run("throw values[\(i)]") }
    script.run("for (const v of values) { aroha.onPlayback(() => { throw v; }); setTimeout(() => { throw v; }, 0); Promise.reject(v); }")
    script.plugin.dispatch(.paused(true))
    for i in 0..<count {
        script.run("aroha.menu.add({ id: 'throws\(i)' }, () => { throw values[\(i)]; })")
        script.plugin.runMenu("throws\(i)")
    }
    try await Task.sleep(for: .milliseconds(100))
    expect("uncaught errors of every kind", script.run("1 + 1") == "2")
    script.run("throw new Error('plain')")
    expect("later errors are still reported", script.plugin.lastError?.contains("plain") == true, script.plugin.lastError ?? "nil")

    // What providers may return.
    var offered = 0
    for shape in ["v", "[v]", "Promise.resolve(v)", "Promise.reject(v)", "(() => { throw v; })()", "[{ url: v, title: v, language: v, select: v, kind: v }]",
                  "[{ url: U, title: v, language: v, select: v, kind: v }]"] {
        for i in 0..<count { offered += await script.tracks("(v => \(shape))(values[\(i)])").count }
    }
    expect("providers returning every value", offered == 0 && script.run("1 + 1") == "2")

    // Markers go through the same wrapper.
    var item = MediaItem(ref: ItemRef(serverId: "s", itemId: "i"), kind: .episode, title: "a")
    item.index = 1
    var episode = PlaybackRequest(url: URL(string: "https://example.com/a.mkv")!, title: "a")
    episode.source = PlaybackSource(item: item, url: episode.url)
    func markers(_ list: String) async -> [Marker] {
        script.run("aroha.tracks.provide((info) => \(list))")
        return await script.plugin.markers(from: script.plugin.trackProviders.last!, episode, duration: 1440, missing: [.intro])
    }
    let found = await markers("Promise.resolve([{ kind: info.missing[0], start: 4, end: info.duration - 1346 }, { kind: 'credits', start: 1, end: 2 }])")
    expect("markers arrive", found == [Marker(kind: .intro, start: 4, end: 94)], "\(found)")
    var wrong = 0
    for i in 0..<count { wrong += await markers("(v => [{ kind: 'intro', start: v, end: v }, { kind: v, start: 1, end: 2 }, { kind: 'intro', start: 5, end: v }])(values[\(i)])").count }
    expect("markers with every value", wrong == 0, "\(wrong)")
    let waiting = Task { await markers("new Promise(() => {})") }
    try await Task.sleep(for: .milliseconds(50))
    let cancelled = ContinuousClock.now
    waiting.cancel()
    _ = await waiting.value
    expect("a cancelled provider returns at once", ContinuousClock.now - cancelled < .seconds(1))

    // A script that replaces the built-ins only breaks itself.
    script.run("""
        String = () => values[7]; Number = () => values[5]; Promise = null; JSON.stringify = () => values[9]; Array.from = () => values[8];
        Array.prototype.map = () => values[10]; Array.prototype.join = () => values[7]; Object.entries = () => values[13]; Array.prototype.slice = () => values[9];
        """)
    script.run("runAll()")
    _ = await script.tracks("[{ url: U }]")
    expect("replaced built-ins", script.run("1 + 1") == "2")
    script.close()
    expect("nothing left in the settings", !UserDefaults.standard.dictionaryRepresentation().keys.contains { $0.hasPrefix("plugin.check.access.") })
    return out
}
