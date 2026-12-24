import Foundation
import ArohaCore
import ArohaPluginSDK

// Keep the user's app data and logs out of this. Must run before Foundation looks up the home folder.
let home = "/tmp/aroha-script-check-home-\(getpid())"
setenv("CFFIXED_USER_HOME", home, 1)
precondition(ArohaPaths.appSupport.path.hasPrefix(home), "home folder not isolated")

let here = URL(fileURLWithPath: #filePath)
let folder = here.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().appendingPathComponent("hello.arohaplugin")
var failed = false
/// Flushed at once: a script that ends the process must not take the earlier lines with it.
@MainActor func report(_ lines: [String], failing: [String] = ["FAIL"]) {
    lines.forEach { print($0) }
    fflush(nil)
    failed = failed || lines.contains { line in failing.contains { line.contains($0) } }
}
report(await ScriptPluginSelfCheck.run(folder: folder), failing: ["FAIL", "LEAKED", "nil"])
report(try await accessCheck())
report(await catalogCheck())
report(try await mpvCheck())
report(try await hostileCheck())
// The modules first: they expect an empty viewing history.
report(try await pageModulesCheck())
report(try await pageRulesCheck())
report(try await pageHostileCheck())
try? FileManager.default.removeItem(atPath: home)
print(failed ? "SELF-CHECK FAILED" : "SELF-CHECK OK")
exit(failed ? 1 : 0)
