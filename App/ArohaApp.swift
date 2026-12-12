import SwiftUI
import AppKit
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
    private var defaultsObserver: NSObjectProtocol?
    private var appliedAppearanceMode: String?

    func applicationWillFinishLaunching(_ notification: Notification) {
        ServerKinds.registerAll()
        ServerManager.shared.load()
        BuiltinPlugins.registerAll()
        ScriptPlugins.discover()
        applyAppearanceIfNeeded()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        applyAppearanceIfNeeded()
        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: UserDefaults.standard,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.applyAppearanceIfNeeded() }
        }
        Task { await PluginHost.shared.activateEnabled() }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard PlayerScreen.isPlaybackActive else { return .terminateNow }
        PlayerScreen.stopPlayback()
        Task { @MainActor in
            await PlayerScreen.flushPlaybackReports(timeout: .seconds(2))
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let defaultsObserver {
            NotificationCenter.default.removeObserver(defaultsObserver)
            self.defaultsObserver = nil
        }
        PlayerScreen.stopPlayback()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    private func applyAppearanceIfNeeded() {
        let mode = Settings.string(.appearanceMode, default: "system")
        guard mode != appliedAppearanceMode else { return }
        appliedAppearanceMode = mode
        switch mode {
        case "light":
            NSApp?.appearance = NSAppearance(named: .aqua)
        case "dark":
            NSApp?.appearance = NSAppearance(named: .darkAqua)
        default:
            NSApp?.appearance = nil
        }
    }
}
