import Foundation
import ArohaKit

// aroha — command-line control plane for Aroha.app (JSON lines over a Unix socket).
setvbuf(stdout, nil, _IOLBF, 0)
var args = Array(CommandLine.arguments.dropFirst())

func die(_ s: String, _ code: Int32 = 1) -> Never { FileHandle.standardError.write(Data("aroha: \(s)\n".utf8)); exit(code) }

let usage = """
用法：
  aroha play <文件路径 | emby-item-id> [--rife] [--recipe <名>] [--fs]
  aroha doctor [--json] [--watch]       读取正在播放实例的性能快照（与 HUD 同源）
  aroha recipe list | set <名>          画质档位：auto / \(Recipes.all.map(\.id).joined(separator: " / "))
  aroha rife on|off                     补帧 2×（苹果系统补帧）
  aroha pause | resume | toggle | stop
  aroha fullscreen [on|off]   aroha hud [on|off]   aroha seek <±秒>
  aroha status
  aroha library | refresh | series <id>   媒体库首页快照 / 后台刷新 / 打开详情
  aroha mcp                             MCP 服务器（stdio），给外部 Agent 读快照、调档位/补帧/对比
  aroha emby import <json>              导入已有令牌（开发用；App 自己读文件，令牌不出现在输出里）
"""

func appBundle() -> String? {
    let me = URL(fileURLWithPath: Bundle.main.executablePath ?? CommandLine.arguments[0]).resolvingSymlinksInPath()
    var u = me.deletingLastPathComponent()
    for _ in 0..<4 { if u.pathExtension == "app" { return u.path }; u.deleteLastPathComponent() }
    let home = FileManager.default.homeDirectoryForCurrentUser.path
    return ["\(home)/Applications/Aroha.app", "/Applications/Aroha.app"].first { FileManager.default.fileExists(atPath: $0) }
}

func send(_ cmd: String, _ a: [String] = [], launch: Bool = false) -> IPCResponse {
    do { return try UnixSocket.request(IPCRequest(cmd, a)) } catch {
        guard launch else { die((error as NSError).localizedDescription) }
        guard let app = appBundle() else { die("找不到 Aroha.app（先运行 scripts/build-app.sh）") }
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/open"); p.arguments = ["-g", app]
        try? p.run(); p.waitUntilExit()
        for _ in 0..<60 {
            usleep(250_000)
            if let r = try? UnixSocket.request(IPCRequest(cmd, a)) { return r }
        }
        die("Aroha 启动后 15 秒内没有响应")
    }
}

func check(_ r: IPCResponse) { if !r.ok { die(r.error ?? "失败") }; if let m = r.message { print(m) } }

func f(_ v: Double?, _ d: Int = 1, _ unit: String = "") -> String { v.map { String(format: "%.\(d)f", $0) + unit } ?? "—" }
func pct(_ v: Double?) -> String { v.map { String(format: "%.0f%%", $0 * 100) } ?? "—" }
func tc(_ s: Double) -> String { let t = Int(s); return String(format: "%02d:%02d:%02d", t / 3600, t / 60 % 60, t % 60) }

func render(_ s: PerfSnapshot) -> String {
    var o: [String] = []
    guard s.playing else { return "Aroha 正在运行，当前没有播放。" }
    if s.stalled || s.screenLocked || s.displayAsleep {
        o.append("⚠️ " + (s.screenLocked ? "屏幕已锁定" : (s.displayAsleep ? "显示器已休眠" : "播放内核暂时无响应"))
                 + "：macOS 停止了 Metal 呈现，以下为最后一次有效采样" + (s.stalled ? "（内核无响应，可能在等待显示刷新）" : ""))
    }
    let p = s.pipeline, r = p.rife
    o.append("▍\(s.media.title)  [\(s.media.source)]  \(tc(s.media.position)) / \(tc(s.media.duration))\(s.media.paused ? "  ⏸ 暂停" : "")")
    o.append("链路     vo=\(p.vo) · ctx=\(p.gpuContext) · api=\(p.gpuApi) · hwdec=\(p.hwdec.isEmpty ? "no" : p.hwdec) · ICC 自动=\(p.iccAuto ? "开" : "关") · sync=\(p.videoSync)")
    o.append("片源     \(s.media.width)×\(s.media.height) @ \(f(s.fps.container, 3)) fps")
    var a4k = (p.autoLabel.map { "自动 · \($0) · " } ?? "") + "配方 \(p.recipe)：已载入 \(p.shadersActive.count) 个 shader，实际出 CNN Pass \(p.anime4kPasses) 个"
    if let n = p.anime4kNote { a4k += " — \(n)" }
    o.append("画质     " + a4k)
    if r.requested || r.filterLoaded {
        let state = r.effective ? "✅ 生效" : "⛔ 未生效"
        var line = "补帧     \(state) · \(r.policy) · 合成率 \(pct(r.synthRatio)) · 每对原帧 \(f(r.msMean)) ms (p95 \(f(r.msP95)))"
        if let b = r.bypassReason { line += " — 旁路原因：\(b)" }
        o.append(line)
    } else { o.append("补帧     关" + (r.bypassReason.map { " — \($0)" } ?? "")) }
    o.append("帧率     输出 \(f(s.fps.output, 2)) fps · 显示 \(f(s.fps.display, 2)) Hz")
    o.append("帧       丢帧 \(s.frames.dropped) · 延迟帧 \(s.frames.delayed) · 失准 \(s.frames.mistimed) │ 近 10 秒：延迟 \(s.frames.delayed10s) · 丢 \(s.frames.dropped10s)")
    if s.visible || !s.passes.isEmpty {
        o.append("Pass     合计 \(f(s.passTotalMs, 2)) ms/帧（\(s.passes.count) 个）" + (s.visible ? "" : " — 窗口当前不可见，数据可能陈旧"))
        for ps in s.passes.sorted(by: { $0.avgMs > $1.avgMs }).prefix(6) { o.append(String(format: "           %6.2f ms  %@", ps.avgMs, String(ps.desc.prefix(70)))) }
    } else { o.append("Pass     窗口当前不可见（被遮挡或不在当前 Space），无数据") }
    let g = s.gpu
    o.append("GPU      进程 \(f(g.processMsPerSec, 0)) ms/s（实频 \(pct(g.processBusy)) · 满频折算 \(pct(g.processFullClock))）· \(f(g.freqMHz, 0)) MHz · \(f(g.tempC, 1)) °C"
             + (g.macmon ? " · GPU \(f(g.gpuW, 1))W CPU \(f(g.cpuW, 1))W ANE \(f(g.aneW, 2))W" : " · macmon 未运行"))
    o.append("CPU      进程 \(f(s.cpu.processPct, 1))%")
    if let h = s.headroom {
        o.append("余量     预测 U=\(pct(h.predictedU))（C=\(f(h.C, 2)) θ=\(f(h.theta, 2))）\(h.level.rawValue)：\(h.message)")
    }
    return o.joined(separator: "\n")
}

guard let cmd = args.first else { print(usage); exit(0) }
args.removeFirst()

switch cmd {
case "mcp": MCPServer.run()
case "play":
    guard let target = args.first else { die("缺少 <文件路径 | emby-item-id>") }
    var extra: [String] = []
    if args.contains("--rife") { extra.append("rife") }
    if args.contains("--fs") { extra.append("fs") }
    if let i = args.firstIndex(of: "--recipe"), i + 1 < args.count { extra.append("recipe=" + args[i + 1]) }
    var t = target
    if FileManager.default.fileExists(atPath: t) { t = URL(fileURLWithPath: t).standardizedFileURL.path }
    else if !t.contains("://") && t.range(of: "^[0-9a-fA-F-]+$", options: .regularExpression) != nil { t = "emby:" + t }
    check(send("play", [t] + extra, launch: true))
case "doctor", "top":
    let json = args.contains("--json")
    let watch = args.contains("--watch") || cmd == "top"
    repeat {
        let r = send("snapshot")
        guard r.ok, let s = r.snapshot else { die(r.error ?? "没有快照") }
        if json {
            let e = IPCCoding.encoder; e.outputFormatting = [.prettyPrinted, .sortedKeys]
            print(String(data: try! e.encode(s), encoding: .utf8)!)
        } else {
            if watch { print("\u{1B}[2J\u{1B}[H", terminator: "") }
            print(render(s))
        }
        if watch { sleep(1) }
    } while watch
case "recipe":
    if args.first == "list" || args.isEmpty {
        let cur = (try? UnixSocket.request(IPCRequest("snapshot")))?.snapshot?.pipeline.recipe
        for r in Recipes.all { print("\(r.id == cur ? "●" : " ") \(r.id.padding(toLength: 11, withPad: " ", startingAt: 0)) \(String(format: "%5.1f", r.cost)) ms  \(r.label) — \(r.note)") }
    } else if args.first == "set", args.count > 1 { check(send("recipe", [args[1]])) }
    else { die("用法：aroha recipe list | set <名>") }
case "rife":
    if args.first == "check" { check(send("rife-check", [], launch: true)) } else { check(send("rife", [args.first ?? "toggle"])) }
case "pause", "resume", "toggle": check(send("pause", [cmd]))
case "stop": check(send("stop"))
case "fullscreen", "fs": check(send("fullscreen", [args.first ?? "toggle"]))
case "hud": check(send("hud", [args.first ?? "toggle"]))
case "seek": check(send("seek", [args.first ?? "0"]))
case "set": check(send("set", Array(args.prefix(2))))
case "window-scale": check(send("window-scale", [args.first ?? "1"]))
case "status":
    let r = send("snapshot")
    if let s = r.snapshot { print(s.playing ? "播放中：\(s.media.title) [\(s.media.source)] \(tc(s.media.position))\(s.media.paused ? " ⏸" : "")" : "空闲") }
case "emby":
    guard args.first == "import", args.count > 1 else { die("用法：aroha emby import <json 文件>（{url, token, user}，App 自己读取，不在输出里显示）") }
    check(send("emby-import", [URL(fileURLWithPath: args[1]).standardizedFileURL.path], launch: true))
case "library": check(send("library", [], launch: true))
case "series": check(send("open-series", [args.first ?? ""]))
case "lib": check(send("open-library", [args.first ?? ""]))
case "back": check(send("back", []))
case "compare": check(send("compare", args))
case "shot": check(send("screenshot", [args.first.map { ($0 as NSString).expandingTildeInPath.hasPrefix("/") ? $0 : FileManager.default.currentDirectoryPath + "/" + $0 } ?? "/tmp/aroha-shot.png"]))
case "search": check(send("search", args))
case "more": check(send("scroll-library", []))
case "refresh": check(send("refresh"))
case "-h", "--help", "help": print(usage)
default: die("未知命令 \(cmd)\n" + usage)
}
