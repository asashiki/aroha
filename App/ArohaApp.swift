import SwiftUI
import ArohaCore
import ArohaPluginSDK
import ArohaUI
import ArohaPlugins

@main
struct ArohaApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        WindowGroup("Aroha", id: "main") {
            RootView()
        }
        .windowStyle(.hiddenTitleBar)
        .commands { ArohaCommands() }

        Settings {
            SettingsRootView()
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        ServerKinds.registerAll()
        ServerManager.shared.load()
        BuiltinPlugins.registerAll()
        ScriptPlugins.discover()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { await PluginHost.shared.activateEnabled() }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
