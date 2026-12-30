import AppKit
import ArohaPlayer

/// Size, place and full screen of the film's window as one action. There as long as the app has a window. It never brings
/// the app to the front, and the window opens at its own place again for the next film.
@MainActor
enum WindowActions {
    private static let owner = "window"
    private struct Entry { weak var view: NSView? }
    /// One view of each window with the pages.
    private static var entries: [Entry] = []

    static func attach(_ view: NSView) {
        entries.removeAll { $0.view == nil || $0.view === view }
        entries.append(Entry(view: view))
        update()
    }

    static func detach(_ view: NSView) {
        entries.removeAll { $0.view == nil || $0.view === view }
        update()
    }

    static func update() {
        guard PlayerWindow.shared.isShown || entries.contains(where: { $0.view?.window != nil }) else {
            return PlayerActions.shared.remove(owner: owner)
        }
        guard !PlayerActions.shared.has("window") else { return }
        var action = PlayerAction("window", summary: "调整播放窗口的大小和位置，或进出全屏", parameters: [
            ActionParameter("width", .number, help: "宽度，单位点", range: 1...100_000),
            ActionParameter("height", .number, help: "高度，单位点。只填宽或高时按画面比例算出另一边", range: 1...100_000),
            ActionParameter("x", .number, help: "左边离屏幕可用区域左边的距离", range: -100_000...100_000),
            ActionParameter("y", .number, help: "顶边离屏幕可用区域顶边的距离", range: -100_000...100_000),
            ActionParameter("place", .string, help: "位置", options: Place.allCases.map(\.rawValue)),
            ActionParameter("fullscreen", .bool, help: "是否全屏"),
        ], phrases: [.init("全屏", ["fullscreen": .bool(true)]), .init("退出全屏", ["fullscreen": .bool(false)]),
                     .init("全屏播放", ["fullscreen": .bool(true)]), .init("全屏幕", ["fullscreen": .bool(true)])],
        state: { describe() }, run: perform)
        action.owner = owner
        PlayerActions.shared.register(action)
    }

    enum Place: String, CaseIterable {
        case center, topLeft = "top-left", topRight = "top-right", bottomLeft = "bottom-left", bottomRight = "bottom-right"
    }

    struct Wish {
        var width: Double?, height: Double?, x: Double?, y: Double?
        var place: Place?
        var changesFrame: Bool { width != nil || height != nil || x != nil || y != nil || place != nil }
    }

    /// In screen coordinates, always inside `visible`. With only one side given, the other follows the picture.
    static func frame(_ wish: Wish, current: NSRect, visible: NSRect, minimum: NSSize, aspect: Double) -> NSRect {
        var size = current.size
        let keepsAspect = (wish.width == nil) != (wish.height == nil)
        if let width = wish.width { size = NSSize(width: width, height: wish.height ?? width / aspect) }
        else if let height = wish.height { size = NSSize(width: height * aspect, height: height) }
        if keepsAspect {
            let up = max(minimum.width / size.width, minimum.height / size.height, 1)
            size = NSSize(width: size.width * up, height: size.height * up)
            let down = min(visible.width / size.width, visible.height / size.height, 1)
            size = NSSize(width: size.width * down, height: size.height * down)
        }
        size.width = min(max(size.width, minimum.width), visible.width).rounded()
        size.height = min(max(size.height, minimum.height), visible.height).rounded()

        var origin = NSPoint(x: current.midX - size.width / 2, y: current.midY - size.height / 2)
        switch wish.place {
        case .center: origin = NSPoint(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2)
        case .topLeft: origin = NSPoint(x: visible.minX, y: visible.maxY - size.height)
        case .topRight: origin = NSPoint(x: visible.maxX - size.width, y: visible.maxY - size.height)
        case .bottomLeft: origin = NSPoint(x: visible.minX, y: visible.minY)
        case .bottomRight: origin = NSPoint(x: visible.maxX - size.width, y: visible.minY)
        case nil: break
        }
        if let x = wish.x { origin.x = visible.minX + x }
        if let y = wish.y { origin.y = visible.maxY - y - size.height }
        origin.x = min(max(origin.x, visible.minX), visible.maxX - size.width).rounded()
        origin.y = min(max(origin.y, visible.minY), visible.maxY - size.height).rounded()
        return NSRect(origin: origin, size: size)
    }

    private static func perform(_ arguments: PlayerAction.Arguments) async throws -> ActionValue {
        guard PlayerScreen.isPlaybackActive else { throw ActionError.notPlaying }
        // Music has no window of its own.
        guard PlayerScreen.shouldPresentFullScreen else { throw ActionError("window_failed", "播放音乐时不能调整窗口") }
        let wish = Wish(width: arguments["width"]?.number, height: arguments["height"]?.number, x: arguments["x"]?.number,
                        y: arguments["y"]?.number, place: arguments["place"]?.string.flatMap(Place.init))
        let wantsFull = arguments["fullscreen"]?.bool
        guard wish.changesFrame || wantsFull != nil else { throw ActionError.invalid("至少填一个窗口参数") }
        if wish.changesFrame, wantsFull == true { throw ActionError.invalid("全屏时不能再指定大小和位置") }

        var window = try await settled()
        // A size only means something outside full screen.
        let full = wantsFull ?? false
        if window.styleMask.contains(.fullScreen) != full {
            window.toggleFullScreen(nil)
            // The transition is announced a moment after it was asked for.
            let end = ContinuousClock.now + .seconds(5)
            while window.styleMask.contains(.fullScreen) != full, ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(50)) }
            window = try await settled()
            guard window.styleMask.contains(.fullScreen) == full else { throw ActionError("window_failed", "无法切换全屏") }
        }
        if wish.changesFrame {
            guard let visible = (window.screen ?? NSScreen.main)?.visibleFrame else { throw ActionError("window_failed", "没有可用的屏幕") }
            let minimum = NSSize(width: max(window.minSize.width, window.contentMinSize.width),
                                 height: max(window.minSize.height, window.contentMinSize.height))
            let video = PlayerModel.shared.video
            let aspect = video.width > 0 && video.height > 0 ? Double(video.width) / Double(video.height) : 16.0 / 9
            PlayerWindow.shared.move(to: frame(wish, current: window.frame, visible: visible, minimum: minimum, aspect: aspect))
        }
        return describe()
    }

    /// The film's window once it is there and nothing moves it.
    private static func settled() async throws -> NSWindow {
        let end = ContinuousClock.now + .seconds(5)
        while true {
            let player = PlayerWindow.shared
            if player.isShown, !player.isTransitioning, let window = player.window { return window }
            guard ContinuousClock.now < end else { throw ActionError("not_ready", "窗口正在切换，请稍后再试") }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    private static func describe() -> ActionValue {
        guard PlayerWindow.shared.isShown, let window = PlayerWindow.shared.window,
              let visible = (window.screen ?? NSScreen.main)?.visibleFrame else { return .null }
        let frame = window.frame
        return .object(["width": ActionValue(Double(frame.width)), "height": ActionValue(Double(frame.height)),
                        "x": ActionValue(Double(frame.minX - visible.minX)), "y": ActionValue(Double(visible.maxY - frame.maxY)),
                        "fullscreen": .bool(window.styleMask.contains(.fullScreen))])
    }
}
