import Foundation
import ArohaPluginSDK

let here = URL(fileURLWithPath: #filePath)
let folder = here.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().appendingPathComponent("hello.arohaplugin")
let lines = await ScriptPluginSelfCheck.run(folder: folder)
lines.forEach { print($0) }
let failed = lines.contains { $0.contains("FAIL") || $0.contains("LEAKED") || $0.contains("nil") }
print(failed ? "SELF-CHECK FAILED" : "SELF-CHECK OK")
exit(failed ? 1 : 0)
