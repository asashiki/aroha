import AppKit
@preconcurrency import JavaScriptCore
import os
import ArohaDesign
@testable import ArohaPluginSDK

/// Module pages that misbehave. A crash ends this process, so reaching the end is part of the result; everything else
/// keeps the page that was there and says what went wrong.
@MainActor func pageHostileCheck() async throws -> [String] {
    var out: [String] = []
    func expect(_ name: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
        out.append((ok ? "ok   " : "FAIL ") + "pages: " + name + (ok ? "" : ": \(detail())"))
    }
    func run(_ js: JSContext, _ code: String) -> String { js.evaluateScript(code)?.toString() ?? "nil" }
    func pause(_ ms: Int) async { try? await Task.sleep(for: .milliseconds(ms)) }
    func button(_ page: ScriptPage, _ title: String) -> Int {
        page.content?.parts.first { $0.title == title }?.onTap ?? -1
    }
    func click(_ page: ScriptPage, _ title: String) { page.send(page.content?.revision ?? -1, button(page, title), nil) }

    let rig = PageRig()
    let declared: [String: Any] = ["hosts": ["bgm.tv", "img.example.com"], "access": ["library", "history"]]
    let plugin = try rig.start("""
        let next = null, hits = 0, act = () => {}, result = "", caught = "", narrow = null;
        const text = { type: "text", text: "good" };
        const good = () => [text, { type: "button", title: "hit", onTap: () => { hits++; } },
                            { type: "button", title: "act", onTap: () => act() }];
        aroha.pages.add({ id: "p", title: "P" }, (page) => { globalThis.kept = page; return next ? next(page) : page.show(good); });
        """, id: "check.hostile", declared)
    guard let page = plugin.pages.first, let js = plugin.jsContext else {
        expect("the hostile module has its page", false, plugin.lastError ?? "no page")
        return out
    }
    page.appear(width: 1000)
    await settle { page.content != nil }
    expect("the good page is shown", page.content?.parts.count == 3 && page.error == nil, page.error ?? plugin.lastError ?? "nothing")

    /// The hit button of whatever is on screen still reaches the script.
    func alive() -> Bool {
        let before = run(js, "hits")
        click(page, "hit")
        return run(js, "hits") != before
    }
    func restore() async {
        _ = run(js, "next = null")
        page.reload()
        await settle { page.error == nil }
    }

    // MARK: Content

    /// `body` runs as the page's function. `needles`: the error holds one of them.
    func refused(_ name: String, _ body: String, _ needles: [String] = []) async {
        let revision = page.content?.revision
        _ = run(js, "next = (page) => { \(body) }")
        page.reload()
        await settle { page.error != nil }
        let error = page.error ?? "no error"
        let said = page.error != nil && (needles.isEmpty || needles.contains { error.contains($0) }) && error.count <= 320
        let kept = page.content?.revision == revision
        expect(name, said && kept && alive(), "\(error.prefix(200)); kept \(kept)")
        await restore()
    }
    func show(_ value: String) -> String { "page.show(() => (\(value)));" }

    await refused("a cyclic object", "const a = { type: 'column' }; a.self = a; " + show("a"))
    await refused("a part among its own children", "const a = { type: 'column' }; a.children = [a]; " + show("a"))
    await refused("a cyclic array", "const l = []; l.push(l); " + show("l"))
    await refused("cyclic children", "const l = [{ type: 'text' }]; l.push(l); " + show("{ type: 'column', children: l }"))
    let nested = "let d = { type: 'text', text: 'x' }; for (let i = 0; i < N; i++) d = { type: 'column', children: [d] }; " + show("d")
    await refused("25 levels", nested.replacingOccurrences(of: "N", with: "25"), ["嵌套超过 20 层"])
    await refused("600 levels", nested.replacingOccurrences(of: "N", with: "600"), ["嵌套超过 20 层"])
    await refused("100,000 levels", nested.replacingOccurrences(of: "N", with: "100000"))
    await refused("100,000 arrays in each other", "let d = []; for (let i = 0; i < 100000; i++) d = [d]; " + show("d"))
    await refused("3,001 parts", show("Array.from({ length: 3001 }, () => ({ type: 'divider' }))"), ["3000"])
    await refused("500,000 values in bars", show("{ type: 'bars', values: Array(500000).fill(1), labels: [] }"), ["3000"])
    for (name, part): (String, String) in [("text", "{ type: 'text', text: s }"), ("label", "{ type: 'divider', label: s }"),
                         ("title", "{ type: 'button', title: s }"), ("caption", "{ type: 'clock', hours: [], caption: s }"),
                         ("badge", "{ type: 'poster', badge: s }"), ("option label", "{ type: 'picker', options: [{ value: 'a', label: s }] }"),
                         ("weekday", "{ type: 'week', days: [{ weekday: s, day: 1 }] }")] {
        await refused("501 characters of \(name)", "const s = '字'.repeat(501); " + show(part), ["500"])
    }
    await refused("30 MB of text", "const s = 'x'.repeat(30e6); " + show("{ type: 'text', text: s }"), ["1 MB"])

    let wrong: [(String, String)] = [
        ("{ text: 'a' }", ".type"), ("{ type: 5 }", ".type"), ("{ type: 'text', id: 5 }", ".id"), ("{ type: 'text', width: 'a' }", ".width"),
        ("{ type: 'text', grow: 1 }", ".grow"), ("{ type: 'text', dim: 'x' }", ".dim"), ("{ type: 'text', label: [] }", ".label"),
        ("{ type: 'text', onTap: 'x' }", ".onTap"), ("{ type: 'row', gap: 'a' }", ".gap"), ("{ type: 'row', align: 1 }", ".align"),
        ("{ type: 'text', text: {} }", ".text"), ("{ type: 'text', style: 1 }", ".style"), ("{ type: 'text', tone: 1 }", ".tone"),
        ("{ type: 'text', bold: 'yes' }", ".bold"), ("{ type: 'text', lines: 1.5 }", ".lines"), ("{ type: 'duration', minutes: '3' }", ".minutes"),
        ("{ type: 'progress', value: 'a' }", ".value"), ("{ type: 'progress', track: 1 }", ".track"), ("{ type: 'poster', image: 5 }", ".image"),
        ("{ type: 'poster', image: { work: 5 } }", ".image"), ("{ type: 'poster', badge: 5 }", ".badge"),
        ("{ type: 'button', title: 5 }", ".title"), ("{ type: 'button', symbol: 5 }", ".symbol"),
        ("{ type: 'button', disabled: 0 }", ".disabled"), ("{ type: 'button', busy: 0 }", ".busy"),
        ("{ type: 'picker', options: [{ value: 1, label: 'a' }] }", ".options[0].value"),
        ("{ type: 'picker', options: {} }", ".options"), ("{ type: 'picker', selected: 1 }", ".selected"),
        ("{ type: 'week', days: [{ weekday: '一', day: '1' }] }", ".days[0].day"),
        ("{ type: 'bars', values: ['a'] }", ".values[0]"), ("{ type: 'bars', labels: [1] }", ".labels[0]"),
        ("{ type: 'bars', height: 'x' }", ".height"), ("{ type: 'clock', hours: [null] }", ".hours[0]"),
        ("{ type: 'clock', caption: 0 }", ".caption"), ("{ type: 'row', children: [{ type: 'text', text: 1 }] }", ".children[0].text"),
        ("{ type: 'empty', children: [{ type: 'button', title: 1 }] }", ".children[0].title"),
    ]
    for (part, place) in wrong { await refused("wrong type at \(place) in \(part)", show(part), [place]) }
    for (part, field) in [("{ type: 'row', width: 1e300 }", "width"), ("{ type: 'row', gap: -1e300 }", "gap"),
                          ("{ type: 'duration', minutes: 2e9 }", "minutes"), ("{ type: 'progress', value: 1e300 }", "value"),
                          ("{ type: 'bars', values: [1e10] }", "values"), ("{ type: 'bars', height: 1e300 }", "height"),
                          ("{ type: 'clock', hours: [1e300] }", "hours"), ("{ type: 'text', lines: 1e12 }", "lines"),
                          ("{ type: 'week', days: [{ weekday: '一', day: 1e12 }] }", "day")] {
        await refused("a huge number in \(part)", show(part), [field])
    }
    await refused("toJSON that throws", show("{ type: 'text', toJSON() { throw new Error('trap-json'); } }"), ["trap-json"])
    await refused("a getter that throws", show("{ get type() { throw new Error('trap-get'); } }"), ["trap-get"])
    await refused("a children getter that throws", show("{ type: 'row', get children() { throw new Error('trap-kids'); } }"), ["trap-kids"])
    await refused("a thrown value nothing can print",
                  "const bad = { toString() { throw bad; }, toJSON() { throw bad; }, get message() { throw bad; } }; throw bad;")
    await refused("an endless error message", "throw new Error('长'.repeat(100000));", ["长"])

    // MARK: Drawing

    let fresh = try rig.start("""
        let broken = true;
        aroha.pages.add({ id: "p", title: "P" }, (page) => page.show(() => {
          if (broken) throw new Error("first-draw");
          return { type: "text", text: "back" };
        }));
        """, id: "check.hostile.first")
    if let first = fresh.pages.first {
        first.appear(width: 800)
        await settle { first.error != nil }
        expect("draw throwing on first show", first.content == nil && first.error?.contains("first-draw") == true && !first.isLoading,
               first.error ?? "no error")
        _ = fresh.jsContext.map { run($0, "broken = false") }
        first.reload()
        await settle { first.content != nil }
        expect("and 重试 brings the page", first.content != nil && first.error == nil, first.error ?? "nothing")
    } else {
        expect("draw throwing on first show", false, fresh.lastError ?? "no page")
    }

    _ = run(js, """
        next = (page) => page.show(() => {
          if (narrow === "throw" && page.width < 500) throw new Error("narrow-draw");
          if (narrow === "bad" && page.width < 500) return { type: "text", text: 1 };
          if (narrow === "now") throw new Error("again-draw");
          return [...good(), { type: "button", title: "redraw", onTap: () => { narrow = "now"; page.redraw(); } }];
        })
        """)
    page.reload()
    await settle { button(page, "redraw") >= 0 }
    var revision = page.content?.revision
    click(page, "redraw")
    await settle { page.error != nil }
    expect("draw throwing on redraw", page.error?.contains("again-draw") == true && page.content?.revision == revision && alive(),
           page.error ?? "no error")
    for (mode, needle) in [("throw", "narrow-draw"), ("bad", ".text")] {
        _ = run(js, "narrow = null")
        page.resize(1000)
        page.reload()
        await settle { page.error == nil }
        await pause(120)
        _ = run(js, "narrow = '\(mode)'")
        revision = page.content?.revision
        page.resize(400)
        await settle { page.error != nil }
        expect("draw failing on a width change (\(mode))",
               page.error?.contains(needle) == true && page.content?.revision == revision && alive(), page.error ?? "no error")
        _ = run(js, "narrow = null")
        page.resize(1000)
        await pause(120)
    }
    await restore()
    _ = run(js, """
        next = (page) => {
          let again = false;
          const f = () => { if (again) page.redraw(); return good(); };
          page.show(f);
          again = true;
          page.redraw();
        }
        """)
    page.reload()
    await settle { page.error != nil }
    expect("redraw inside draw", page.error != nil && page.content != nil && alive(), page.error ?? "no error")
    await restore()
    await refused("show inside draw", "const f = () => { page.show(f); return text; }; page.show(f);")

    revision = page.content?.revision
    _ = run(js, "next = (page) => { try { page.show(() => ({ type: 'text', text: 1 })); } catch (e) { caught = e.message; } }")
    page.reload()
    await pause(20)
    expect("a script that catches the error of page.show", run(js, "caught").contains(".text") && page.content?.revision == revision && alive(),
           run(js, "caught"))
    await restore()

    // MARK: Registration

    func registers(_ name: String, _ script: String, _ pages: Int, _ manifest: [String: Any] = [:]) throws {
        let id = "check.hostile.r\(out.count)"
        let added = try rig.start(script, id: id, manifest)
        let inSidebar = rig.host.sidebarPages.filter { $0.pluginId == id }.count
        expect(name, added.pages.count == pages && inSidebar == pages && added.lastError != nil,
               "\(added.pages.count) pages, \(inSidebar) in the sidebar, \(added.lastError ?? "no error")")
    }
    func add(_ info: String) -> String { "aroha.pages.add(\(info), (page) => page.show(() => []));" }
    try registers("a 4th page", ["a", "b", "c", "d"].map { add("{ id: '\($0)', title: 'T' }") }.joined(), 3)
    try registers("a repeated id", add("{ id: 'a', title: 'T' }") + add("{ id: 'a', title: 'U' }"), 1)
    for info in ["{ id: 'Bad', title: 'T' }", "{ id: 'a b', title: 'T' }", "{ id: '', title: 'T' }", "{ id: '1a', title: 'T' }",
                 "{ id: 'a.b', title: 'T' }", "{ id: 'x'.repeat(41), title: 'T' }", "{ title: 'T' }", "{ id: 'a' }", "{ id: 'a', title: '' }",
                 "undefined"] {
        try registers("no page for \(info)", add(info), 0)
    }
    try registers("requires without pages", add("{ id: 'a', title: 'T' }"), 0, ["requires": ["settings", "fetch"]])
    let later = try rig.start("""
        aroha.pages.add({ id: "a", title: "T" }, (page) => {
          aroha.pages.add({ id: "late", title: "L" }, () => {});
          page.show(() => []);
        });
        """, id: "check.hostile.late")
    later.pages.first?.appear(width: 800)
    await pause(20)
    expect("a page after startup", later.pages.count == 1 && rig.host.sidebarPages.filter { $0.pluginId == "check.hostile.late" }.count == 1
           && later.lastError != nil, "\(later.pages.count) pages, \(later.lastError ?? "no error")")

    // MARK: open and share

    let good = "aroha.open({ subject: 1, url: 'https://bgm.tv/subject/1' })"
    func mark() { _ = run(js, "throw new Error('mark')") }
    func noted() -> Bool { plugin.lastError?.contains("mark") == false }
    let long = ContinuousClock.now - .seconds(2)

    // The buttons pressed above count as clicks too.
    plugin.lastClick = nil
    mark()
    _ = run(js, good)
    await pause(60)
    expect("open without any click", rig.opened.isEmpty && noted(), "\(rig.opened)")

    // Clicks that must not count.
    let shown = page.content?.revision ?? 0, hit = button(page, "hit")
    let count = run(js, "hits")
    plugin.lastClick = long
    page.send(shown - 1, hit, nil)
    page.send(shown + 1, hit, nil)
    page.send(shown, 99, nil)
    page.send(shown, -1, nil)
    expect("an old revision and an index out of range", run(js, "hits") == count, run(js, "hits"))
    // An index that isn't on the page is still a click on it.
    plugin.lastClick = long
    mark()
    _ = run(js, good)
    page.disappear()
    page.send(shown, hit, nil)
    _ = run(js, good)
    await pause(60)
    expect("a click on a closed page", run(js, "hits") == count && rig.opened.isEmpty, "\(run(js, "hits")), \(rig.opened)")
    page.appear(width: 1000)
    await settle { page.isOpen && page.content != nil }
    await pause(60)

    /// One click whose handler runs `code`; `result` is what the script saw.
    func act(_ code: String) async {
        _ = run(js, "result = 'threw'; act = () => { \(code) }")
        mark()
        click(page, "act")
    }
    await act("result = String(\(good));")
    await settle { !rig.opened.isEmpty }
    expect("open after a click reaches the browser", rig.opened.map(\.absoluteString) == ["https://bgm.tv/subject/1"], "\(rig.opened)")
    let success = run(js, "result")

    var before = rig.opened.count
    await act("\(good); \(good);")
    await settle { rig.opened.count > before }
    await pause(80)
    expect("open twice in one click", rig.opened.count == before + 1 && noted(), "\(rig.opened.count - before) times")

    before = rig.opened.count
    mark()
    plugin.lastClick = long
    _ = run(js, good)
    await pause(60)
    expect("open more than 1 s after a click", rig.opened.count == before && noted())
    await act("new Promise((ok) => setTimeout(ok, 30)).then(async () => { await null; result = String(\(good)); });")
    plugin.lastClick = long
    await pause(120)
    expect("open more than 1 s after a click, behind await", rig.opened.count == before && noted() && run(js, "result") == "undefined",
           run(js, "result"))
    plugin.lastClick = long
    mark()
    _ = run(js, "setTimeout(() => \(good), 5)")
    await pause(60)
    expect("open from a timer", rig.opened.count == before && noted())

    for (name, call): (String, String) in [("http", "aroha.open({ subject: 1, url: 'http://bgm.tv/subject/1' })"),
                         ("an undeclared site", "aroha.open({ subject: 1, url: 'https://example.org/' })"),
                         ("a subdomain", "aroha.open({ subject: 1, url: 'https://www.bgm.tv/' })"),
                         ("user:password", "aroha.open({ subject: 1, url: 'https://user:secret@bgm.tv/' })"),
                         ("a user name", "aroha.open({ subject: 1, url: 'https://user@bgm.tv/' })"),
                         ("file:", "aroha.open({ subject: 1, url: 'file:///etc/passwd' })"),
                         ("neither subject nor url", "aroha.open({})"), ("nothing", "aroha.open()"), ("a number", "aroha.open(5)")] {
        before = rig.opened.count
        await act("result = String(\(call));")
        await pause(40)
        expect("open with \(name) is refused silently", rig.opened.count == before && noted() && run(js, "result") == success,
               "\(rig.opened.count - before) opened, noted \(noted()), script saw \(run(js, "result"))")
    }
    // Allowed: without a url the work is only looked for in the libraries, and there are none.
    before = rig.opened.count
    await act("result = String(aroha.open({ subject: 1 }));")
    await pause(40)
    expect("open with no url goes nowhere", rig.opened.count == before && run(js, "result") == success,
           "\(rig.opened.count - before) opened, script saw \(run(js, "result"))")

    await act("result = String(aroha.share({ title: '十二月', minutes: 1 }));")
    await settle { page.shared != nil }
    expect("share after a click", page.shared?.title == "十二月", plugin.lastError ?? "no card")
    let shared = run(js, "result")
    page.shared = nil
    mark()
    plugin.lastClick = long
    _ = run(js, "aroha.share({ title: 'a', minutes: 1 })")
    await pause(40)
    expect("share without a fresh click", page.shared == nil && noted())
    let base = "title: 'a', minutes: 1"
    for (name, card): (String, String) in [("a number as title", "{ title: 5, minutes: 1 }"), ("no minutes", "{ title: 'a' }"),
                         ("text as minutes", "{ title: 'a', minutes: '1' }"), ("a number as a fact", "{ \(base), facts: [{ value: 1, label: 'a' }] }"),
                         ("text in bars", "{ \(base), bars: { values: ['a'], labels: [] } }"), ("items that are no list", "{ \(base), items: 5 }"),
                         ("63 bars", "{ \(base), bars: { values: Array(63).fill(1), labels: [] } }"),
                         ("5 facts", "{ \(base), facts: Array(5).fill({ value: '1', label: 'a' }) }"),
                         ("7 items", "{ \(base), items: Array(7).fill({ title: 'a', minutes: 1 }) }"),
                         ("101 characters of title", "{ title: '字'.repeat(101), minutes: 1 }"),
                         ("a long fact", "{ \(base), facts: [{ value: '1', label: '字'.repeat(101) }] }"),
                         ("70 KB", "{ \(base), extra: 'x'.repeat(70000) }"),
                         ("a cycle", "(() => { const c = { \(base) }; c.self = c; return c; })()"),
                         ("a getter that throws", "{ get title() { throw new Error('trap'); } }"), ("nothing", "undefined")] {
        await act("result = String(aroha.share(\(card)));")
        await pause(20)
        expect("a share card with \(name) is refused silently", page.shared == nil && noted() && run(js, "result") == shared,
               "card \(page.shared != nil), noted \(noted()), script saw \(run(js, "result"))")
        page.shared = nil
    }

    // MARK: Leaving, failed reloads, long characters

    before = rig.opened.count
    click(page, "hit")
    page.disappear()
    page.appear(width: 1000)
    mark()
    _ = run(js, good)
    await pause(60)
    expect("a click from before leaving the page is gone", rig.opened.count == before && noted(), "\(rig.opened.count - before) opened")
    await act("result = String(aroha.share({ title: 'a\\nb', minutes: 1 }));")
    await settle { page.shared != nil }
    expect("line breaks in a share title become spaces", page.shared?.title == "a b", page.shared?.title ?? "no card")
    page.disappear()
    expect("leaving the page closes the share card", page.shared == nil)
    page.appear(width: 1000)

    _ = run(js, "next = () => { throw new Error('reload-fail'); }")
    page.reload()
    await settle { page.error != nil }
    await pause(120)
    page.resize(600)
    await pause(120)
    expect("a failed reload keeps its error over a width change", page.error?.contains("reload-fail") == true, page.error ?? "no error")
    _ = run(js, "kept.redraw()")
    expect("and over page.redraw", page.error?.contains("reload-fail") == true, page.error ?? "no error")
    page.resize(1000)
    await restore()

    // One character to Swift, however many marks are piled on it.
    await refused("400,000 combining marks as a text", "const s = 'a' + '\\u0301'.repeat(400000); " + show("{ type: 'text', text: s }"), ["500"])
    await act("result = String(aroha.share({ title: 'a' + '\\u0301'.repeat(1000), minutes: 1 }));")
    await pause(20)
    expect("combining marks in a share title", page.shared == nil && noted())
    try registers("combining marks in a page title", add("{ id: 'a', title: 'a' + '\\u0301'.repeat(1000) }"), 0)

    // MARK: How long an error stays

    _ = run(js, "act = () => { throw new Error('click-fail'); }")
    click(page, "act")
    await settle { page.error != nil }
    page.resize(600)
    await pause(120)
    _ = run(js, "kept.redraw()")
    expect("a failed click keeps its error over redraws", page.error?.contains("click-fail") == true, page.error ?? "no error")
    click(page, "hit")
    await settle { page.error == nil }
    expect("and the next click takes it away", page.error == nil, page.error ?? "")
    page.resize(1000)
    _ = run(js, "try { kept.show(() => ({ type: 'text', text: 1 })) } catch (_) {}")
    let refusal = page.error
    _ = run(js, "next = () => {}")
    page.reload()
    await pause(20)
    _ = run(js, "kept.redraw()")
    expect("a refused page from before a reload doesn't outlive its success", refusal != nil && page.error == nil,
           "before \(refusal ?? "nothing"), after \(page.error ?? "nothing")")
    await restore()
    page.disappear()

    try await pictureAndOffCheck(&out)
    return out
}

/// Slow, countable answers, so that loads overlap and can still be on their way when the module is switched off.
private final class SlowSite: URLProtocol {
    struct State { var answers: [String: Data] = [:]; var requests: [String: Int] = [:]; var running = 0; var peak = 0 }
    static let state = OSAllocatedUnfairLock(initialState: State())
    private let stopped = OSAllocatedUnfairLock(initialState: false)

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        let body = Self.state.withLock { st in
            st.requests[url.absoluteString, default: 0] += 1
            st.running += 1
            st.peak = max(st.peak, st.running)
            return st.answers[url.absoluteString]
        }
        nonisolated(unsafe) let site = self
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.08) {
            let (client, stopped) = (site.client, site.stopped)
            Self.state.withLock { $0.running -= 1 }
            if stopped.withLock({ $0 }) { return }
            let response = HTTPURLResponse(url: url, statusCode: body == nil ? 404 : 200, httpVersion: "HTTP/1.1", headerFields: nil)!
            client?.urlProtocol(site, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(site, didLoad: body ?? Data())
            client?.urlProtocolDidFinishLoading(site)
        }
    }
    override func stopLoading() { stopped.withLock { $0 = true } }
}

/// A PNG whose header claims another size than its data has.
private func claiming(_ width: UInt32, _ height: UInt32, _ png: Data) -> Data {
    var bytes = [UInt8](png)
    func put(_ value: UInt32, at i: Int) { for n in 0..<4 { bytes[i + n] = UInt8(truncatingIfNeeded: value >> (24 - 8 * n)) } }
    put(width, at: 16)
    put(height, at: 20)
    var crc: UInt32 = 0xffff_ffff
    for byte in bytes[12..<29] {
        crc ^= UInt32(byte)
        for _ in 0..<8 { crc = crc >> 1 ^ (crc & 1 == 0 ? 0 : 0xedb8_8320) }
    }
    put(~crc, at: 29)
    return Data(bytes)
}

@MainActor private func pictureAndOffCheck(_ out: inout [String]) async throws {
    func expect(_ name: String, _ ok: Bool, _ detail: String = "") {
        out.append((ok ? "ok   " : "FAIL ") + "pages: " + name + (ok ? "" : ": \(detail)"))
    }
    func pause(_ ms: Int) async { try? await Task.sleep(for: .milliseconds(ms)) }
    func requests(_ url: String) -> Int { SlowSite.state.withLock { $0.requests[url] ?? 0 } }

    let hosts = ["img.example.com", "a.example.com", "b.example.com", "c.example.com", "lan.example.com", "bgm.tv"]
    let small = picture(8, 12)
    let many = (0..<24).map { "https://\(hosts[$0 % 4])/many\($0).png" }
    let answered: [String: Data] = [
        "https://other.example.com/a.png": small, "https://127.0.0.1/a.png": small, "https://192.168.1.1/a.png": small,
        "https://lan.example.com/a.png": small, "https://img.example.com/ok.png": small, "https://img.example.com/late.png": small,
        "https://img.example.com/once.png": small, "https://img.example.com/big.png": small + Data(count: 5 * 1024 * 1024),
        "https://img.example.com/wide.png": claiming(100_000, 100_000, small), "https://img.example.com/text.png": Data("not a picture".utf8),
        "https://img.example.com/late.txt": Data("late".utf8),
    ]
    SlowSite.state.withLock { st in
        st = SlowSite.State()
        st.answers = answered
        for url in many { st.answers[url] = small }
    }

    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("aroha-hostile-\(UUID().uuidString).arohaplugin")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let manifest: [String: Any] = ["id": "check.hostile.off", "name": "检查页面", "summary": "", "symbol": "star", "tint": "#112233",
                                   "version": "1.0", "kind": "script", "enabledByDefault": true, "config": [Any](), "category": "工具",
                                   "requires": ["pages", "settings", "fetch"], "hosts": hosts, "access": ["library", "history"]]
    let manifestData = try JSONSerialization.data(withJSONObject: manifest)
    try manifestData.write(to: folder.appendingPathComponent("manifest.json"))
    try Data("""
        let fired = 0, fetched = 0;
        aroha.pages.add({ id: "p", title: "P" }, (page) => {
          globalThis.kept = page;
          page.show(() => ({ type: "text", text: "on" }));
        });
        """.utf8).write(to: folder.appendingPathComponent("main.js"))

    let resolver = HostResolver(addresses: { $0.hasPrefix("lan.") ? [[192, 168, 1, 1]] : [[93, 184, 216, 34]] }, proxied: { _ in false })
    var opened: [URL] = []
    let host = PluginHost(startMarker: folder.appendingPathComponent("starting"), resolver: resolver, protocols: [SlowSite.self],
                          openURL: { opened.append($0) })
    let plugin = ScriptPlugin(manifest: try JSONDecoder().decode(PluginManifest.self, from: manifestData), folder: folder,
                              resolver: resolver, protocols: [SlowSite.self])
    let context = PluginContext(pluginId: "check.hostile.off", host: host)
    plugin.activate(context)
    guard let page = plugin.pages.first, let js = plugin.jsContext else {
        return expect("the module for pictures has its page", false, plugin.lastError ?? "no page")
    }
    func run(_ code: String) -> String { js.evaluateScript(code)?.toString() ?? "nil" }
    page.appear(width: 800)
    await pause(20)

    // MARK: Pictures

    let artwork: any PageArtwork = plugin.artwork
    func load(_ url: String) async -> Bool { await artwork.load(.site(URL(string: url)!), width: 100) != nil }
    let ok = await load("https://img.example.com/ok.png")
    expect("a picture from a declared site", ok, plugin.lastError ?? "nil")
    for (name, url, asked): (String, String, Int) in [("an undeclared site", "https://other.example.com/a.png", 0), ("127.0.0.1", "https://127.0.0.1/a.png", 0),
                               ("192.168.1.1", "https://192.168.1.1/a.png", 0),
                               ("a name that leads to a local address", "https://lan.example.com/a.png", 0),
                               ("a picture over 5 MB", "https://img.example.com/big.png", 1),
                               ("huge claimed dimensions", "https://img.example.com/wide.png", 1),
                               ("something that is no picture", "https://img.example.com/text.png", 1)] {
        let shown = await load(url)
        expect("no picture: \(name)", !shown && requests(url) <= asked, "shown \(shown), \(requests(url)) requests")
    }
    let file = folder.appendingPathComponent("a.png")
    try small.write(to: file)
    for url in [file.absoluteString, "data:image/png;base64," + small.base64EncodedString()] {
        let shown = await load(url)
        expect("no picture: \(url.prefix(5))", !shown)
    }
    let once = "https://img.example.com/once.png"
    let same = (0..<50).map { _ in Task { await load(once) } }
    var got = 0
    for task in same { got += await task.value ? 1 : 0 }
    expect("the same picture asked for 50 times is loaded once", got == 50 && requests(once) == 1, "\(got) shown, \(requests(once)) requests")
    SlowSite.state.withLock { $0.peak = 0 }
    let all = many.map { url in Task { await load(url) } }
    got = 0
    for task in all { got += await task.value ? 1 : 0 }
    let peak = SlowSite.state.withLock { $0.peak }
    expect("no more than 6 loads at a time", got == many.count && peak <= 6 && peak > 1, "\(got) shown, \(peak) at once")

    // MARK: Switched off

    _ = run("""
        setTimeout(() => { fired++; kept.show(() => ({ type: 'text', text: 'late' })); }, 40);
        aroha.fetch('https://img.example.com/late.txt').then(() => { fetched++; }, () => { fetched++; });
        """)
    let late = Task { await load("https://img.example.com/late.png") }
    await pause(20)
    plugin.deactivate()
    context.tearDown()
    let latePicture = await late.value
    await pause(150)
    expect("a late timer and a late fetch answer are dropped", run("fired + ',' + fetched") == "0,0", run("fired + ',' + fetched"))
    expect("a late picture is dropped", !latePicture)
    expect("switching off takes the page away", page.content == nil && !page.isOpen && plugin.pages.isEmpty
           && !host.sidebarPages.contains { $0.pluginId == "check.hostile.off" }, "\(plugin.pages.count) pages")
    let cached = artwork.cached(.site(URL(string: once)!), width: 100) != nil
    let again = await load(once), new = await load(many[0] + "?after")
    expect("no pictures after switching off", !cached && !again && !new && requests(many[0] + "?after") == 0,
           "cached \(cached), loaded \(again) \(new)")
    for call in ["kept.show(() => ({ type: 'text', text: 'after' }))", "kept.redraw()", "kept.scrollTo('a')", "kept.width", "kept.isOpen",
                 "aroha.open({ subject: 1, url: 'https://bgm.tv/subject/1' })", "aroha.share({ title: 'a', minutes: 1 })",
                 "aroha.library.following().then(() => { fired++; }, () => {})",
                 "aroha.history.summary({}).then(() => { fired++; }, () => {})", "setTimeout(() => { fired++; }, 0)",
                 "aroha.pages.add({ id: 'b', title: 'B' }, () => {})"] {
        plugin.lastClick = .now
        _ = run(call)
    }
    page.send(1, 0, nil)
    page.appear(width: 800)
    page.reload()
    await pause(100)
    expect("nothing reaches the app afterwards",
           page.content == nil && page.shared == nil && page.scroll == nil && opened.isEmpty && plugin.pages.isEmpty && run("fired") == "0",
           "content \(page.content != nil), card \(page.shared != nil), opened \(opened), fired \(run("fired"))")
}
