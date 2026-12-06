#if os(macOS) && DEBUG
import AppKit

/// Debug builds only: with `AROHA_TEST_SCREEN=<screen name>` the main window moves to that screen once it shows, so
/// acceptance runs can drive the app on a virtual display without taking over the owner's screen.
enum ArohaTestHooks {
    @MainActor static func install() {
        guard let name = ProcessInfo.processInfo.environment["AROHA_TEST_SCREEN"] else { return }
        Task { @MainActor in
            for _ in 0..<40 {
                try? await Task.sleep(for: .milliseconds(500))
                guard let screen = NSScreen.screens.first(where: { $0.localizedName == name }),
                      let window = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }) else { continue }
                window.setFrame(screen.visibleFrame.insetBy(dx: 40, dy: 40), display: true)
                return
            }
        }
    }
}
#endif
