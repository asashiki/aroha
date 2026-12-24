import Foundation
import ArohaCore

// One phase per process: `anirss-e2e <phase>`. run.sh starts them in order and looks at what is left in between.

// Keep the user's app data and logs out of this. Must run before Foundation looks up the home folder.
setenv("CFFIXED_USER_HOME", environment["E2E_HOME"]!, 1)
private func resolved(_ path: String) -> String { URL(fileURLWithPath: path).resolvingSymlinksInPath().path }
precondition(resolved(NSHomeDirectory()) == resolved(environment["E2E_HOME"]!)
             && resolved(ArohaPaths.appSupport.path).hasPrefix(resolved(environment["E2E_HOME"]!) + "/") && resolved(environment["E2E_HOME"]!).contains("/tmp/"),
             "home folder not isolated")

/// The app ends here the hard way, as planned.
@MainActor func killApp() -> Never {
    say("     app process \(getpid()) killed with -9")
    kill(getpid(), SIGKILL)
    fatalError("survived SIGKILL")
}

@MainActor func run(_ phase: String) async throws {
    let app = App()
    switch phase {
    case "install": try await installAndDie(app)
    case "use": try await use(app)
    case "again":
        await app.launch()
        let isBack = await app.running()
        try require(2, "the kept installation starts", isBack && app.healthy() == nil, app.healthy() ?? "\(app.service.status)")
        try await watchAgain(app)
    case "features", "race", "others":
        await app.launch()
        let isThere = await app.running()
        try require(phase == "features" ? 2 : 8, "the run's installation starts", isThere && app.healthy() == nil, app.healthy() ?? "\(app.service.status)")
        if phase == "race" { try await race(app) } else if phase == "others" { try await others(app) } else { try await features(app) }
    case "idle-kill":
        await app.launch()
        let isUp = await app.running()
        try require(8, "ready before the app is killed", isUp && app.healthy() == nil, app.healthy() ?? "\(app.service.status)")
        try Data("\(try await app.subscriptions().count)".utf8).write(to: URL(fileURLWithPath: work + "/subscriptions"))
        killApp()
    case "after-idle-kill": try await killPrograms(app)
    case "after-download-kill": try await finish(app)
    default: throw Stop("unknown phase \(phase)")
    }
}

do {
    try await run(CommandLine.arguments[1])
} catch {
    say("FAIL \(CommandLine.arguments[1]) stopped: \(error)")
    exit(1)
}
exit(0)
