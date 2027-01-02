import AppKit
import ArohaPlayer
import ArohaTogether

/// Leaves the room when the last window of the app itself closes: the pages and the film. With Settings still open the
/// app does not quit, and nothing would be left to close the microphone with.
@MainActor
final class TogetherWindows: NSObject {
    static let shared = TogetherWindows()

    /// What the decision needs to know about a window.
    struct State: Equatable {
        var identifier: String?
        var isVisible = false
        var isMiniaturized = false
        /// Shares its frame with other tabs; those behind the front one are not visible.
        var isTabbed = false

        /// SwiftUI names the windows of `WindowGroup(id: "main")` "main-AppWindow-1", "-2" and so on.
        var isMain: Bool { identifier?.hasPrefix("main-AppWindow") == true || identifier == PlayerModel.windowIdentifier }
        /// A closed window can stay in `NSApp.windows`, and is none of these.
        var isOpen: Bool { isVisible || isMiniaturized || isTabbed }
    }

    nonisolated static func closesLastMain(_ closing: State, others: [State]) -> Bool {
        closing.isMain && !others.contains { $0.isMain && $0.isOpen }
    }

    /// Once per app.
    func watch() {
        NotificationCenter.default.addObserver(self, selector: #selector(willClose),
                                               name: NSWindow.willCloseNotification, object: nil)
    }

    @objc private func willClose(_ note: Notification) {
        let room = TogetherRoom.shared
        guard room.isInRoom, let closing = note.object as? NSWindow else { return }
        let others = NSApp.windows.filter { $0 !== closing }.map { Self.state($0) }
        if Self.closesLastMain(Self.state(closing), others: others) { room.leave() }
    }

    private static func state(_ window: NSWindow) -> State {
        State(identifier: window.identifier?.rawValue, isVisible: window.isVisible,
              isMiniaturized: window.isMiniaturized, isTabbed: (window.tabbedWindows?.count ?? 0) > 1)
    }
}
