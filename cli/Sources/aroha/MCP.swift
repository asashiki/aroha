import Foundation
import ArohaKit

/// `aroha mcp` — Model Context Protocol server over stdio (newline-delimited JSON-RPC 2.0).
/// Lets an external agent read the performance snapshot and make reversible changes
/// (recipe / interpolation / A/B compare / transport). Every setter returns the previous value so it can roll back.
enum MCPServer {
    static let tools: [[String: Any]] = [
        tool("get_status", "读取正在播放实例的性能快照（与 HUD / aroha doctor 同源 JSON：片源、画质档、补帧、帧统计、GPU、温度）。不含令牌和串流地址。", [:]),
        tool("list_recipes", "列出画质档位（id、名称、满频 GPU 成本 ms/帧、适用说明）。auto = 按片源自动选。", [:]),
        tool("set_recipe", "切换画质档。返回切换前的档位，便于回滚。手动选的档会记到当前这部番。",
             ["id": ["type": "string", "description": "auto 或 list_recipes 里的 id"]], required: ["id"]),
        tool("set_interpolation", "开关补帧（苹果系统补帧，目标 = 屏幕刷新率；跟不上会自动关闭并在快照里给出原因）。返回切换前状态。",
             ["on": ["type": "boolean"]], required: ["on"]),
        tool("set_compare", "A/B 对比：on = 临时去掉画质档 shader 看原画，off = 恢复。不改档位。",
             ["on": ["type": "boolean"]], required: ["on"]),
        tool("playback", "播放控制：pause / resume / stop / seek（seconds 为相对秒数，可为负）。",
             ["action": ["type": "string", "enum": ["pause", "resume", "stop", "seek"]], "seconds": ["type": "number"]], required: ["action"]),
        tool("play", "播放本地文件（绝对路径）或 Emby 条目（emby:<id>）。App 未运行时会在后台启动。",
             ["target": ["type": "string"], "recipe": ["type": "string"], "interpolation": ["type": "boolean"]], required: ["target"]),
    ]

    static func tool(_ name: String, _ desc: String, _ props: [String: Any], required: [String] = []) -> [String: Any] {
        ["name": name, "description": desc, "inputSchema": ["type": "object", "properties": props, "required": required] as [String: Any]]
    }

    static func run() -> Never {
        while let line = readLine(strippingNewline: true) {
            guard let d = line.data(using: .utf8), let msg = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                  let method = msg["method"] as? String else { continue }
            let id = msg["id"]                       // absent → notification, no reply
            let params = msg["params"] as? [String: Any] ?? [:]
            var result: [String: Any]?, error: [String: Any]?
            switch method {
            case "initialize":
                result = ["protocolVersion": (params["protocolVersion"] as? String) ?? "2025-06-18",
                          "capabilities": ["tools": [:] as [String: Any]],
                          "serverInfo": ["name": "aroha", "version": "0.2"]]
            case "ping": result = [:]
            case "tools/list": result = ["tools": tools]
            case "tools/call":
                let name = params["name"] as? String ?? ""
                let a = params["arguments"] as? [String: Any] ?? [:]
                let (text, isErr) = call(name, a)
                result = ["content": [["type": "text", "text": text]], "isError": isErr]
            default:
                if id != nil { error = ["code": -32601, "message": "unknown method \(method)"] }
            }
            guard let id else { continue }
            var out: [String: Any] = ["jsonrpc": "2.0", "id": id]
            if let error { out["error"] = error } else { out["result"] = result ?? [:] }
            if let data = try? JSONSerialization.data(withJSONObject: out), let s = String(data: data, encoding: .utf8) { print(s) }
        }
        exit(0)
    }

    static func ipc(_ cmd: String, _ a: [String] = []) -> IPCResponse {
        (try? UnixSocket.request(IPCRequest(cmd, a))) ?? IPCResponse(ok: false, error: "Aroha 没有在运行")
    }

    static func snapshot() -> PerfSnapshot? { ipc("snapshot").snapshot }

    static func call(_ name: String, _ a: [String: Any]) -> (String, Bool) {
        func reply(_ r: IPCResponse, _ prefix: String = "") -> (String, Bool) {
            guard r.ok else { return (r.error ?? "失败", true) }
            let t = prefix + (r.message ?? "")
            return (t.isEmpty ? "ok" : t, false)
        }
        switch name {
        case "get_status":
            guard let s = snapshot() else { return ("Aroha 没有在运行", true) }
            let e = IPCCoding.encoder; e.outputFormatting = [.sortedKeys]
            return (String(data: (try? e.encode(s)) ?? Data(), encoding: .utf8) ?? "{}", false)
        case "list_recipes":
            let rows = [["id": "auto", "label": "自动", "note": "按片源分辨率 / 码率 / HDR 自动选，并按补帧预算降档"]] +
                Recipes.all.map { ["id": $0.id, "label": $0.label, "cost_ms": String($0.cost), "note": $0.note] }
            let d = (try? JSONSerialization.data(withJSONObject: rows, options: [.sortedKeys])) ?? Data()
            return (String(data: d, encoding: .utf8) ?? "[]", false)
        case "set_recipe":
            guard let id = a["id"] as? String else { return ("缺少 id", true) }
            let prev = snapshot().map { $0.pipeline.autoLabel != nil ? "auto" : $0.pipeline.recipe } ?? "?"
            return reply(ipc("recipe", [id]), "之前：\(prev)；")
        case "set_interpolation":
            guard let on = a["on"] as? Bool else { return ("缺少 on", true) }
            let prev = snapshot()?.pipeline.rife.requested
            return reply(ipc("rife", [on ? "on" : "off"]), "之前：\(prev.map { $0 ? "开" : "关" } ?? "?")；")
        case "set_compare":
            guard let on = a["on"] as? Bool else { return ("缺少 on", true) }
            return reply(ipc("compare", [on ? "on" : "off"]), on ? "对比原画：开" : "对比原画：关")
        case "playback":
            switch a["action"] as? String {
            case "pause": return reply(ipc("pause", ["pause"]))
            case "resume": return reply(ipc("pause", ["resume"]))
            case "stop": return reply(ipc("stop"))
            case "seek":
                guard let s = a["seconds"] as? Double else { return ("seek 需要 seconds", true) }
                return reply(ipc("seek", [String(s)]))
            default: return ("action 只能是 pause / resume / stop / seek", true)
            }
        case "play":
            guard let t = a["target"] as? String else { return ("缺少 target", true) }
            var extra: [String] = []
            if let r = a["recipe"] as? String { extra.append("recipe=" + r) }
            if a["interpolation"] as? Bool == true { extra.append("rife") }
            return reply(send("play", [t] + extra, launch: true))
        default:
            return ("没有这个工具：\(name)", true)
        }
    }
}
