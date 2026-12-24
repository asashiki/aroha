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
                // A link or file goes to the window that is there; SwiftUI would open another one for it.
                .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
        }
        .windowToolbarStyle(.unified)
        .commands {
            ArohaCommands()
            CommandGroup(after: .appInfo) {
                CheckForUpdatesCommand()
            }
        }

        Settings {
            SettingsRootView().environment(\.arohaUpdates, AppUpdates.shared)
        }
    }
}

private struct CheckForUpdatesCommand: View {
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Button("检查更新…") {
            SettingsRootView.selectAbout()
            openSettings()
            AppUpdates.shared.check()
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
        BuiltinPlugins.leaveWithLastMainWindow()
        ScriptPlugins.discover()
        applyAppearanceIfNeeded()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        applyAppearanceIfNeeded()
        AppUpdates.shared.start()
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
        RootView.prepareForTermination()
        BuiltinPlugins.prepareForTermination()
        if PlayerScreen.isPlaybackActive { PlayerScreen.stopPlayback() }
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
        // Programs that a module runs need no goodbye: they stop by themselves once this process is gone.
        let host = PluginHost.shared
        for entry in host.entries where entry.manifest.kind == .script {
            host.deactivate(entry.id)
        }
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
