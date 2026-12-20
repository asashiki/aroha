import AppKit
import ArohaCore
import ArohaPlayer
import ArohaPluginSDK
import ArohaPlugins
import SwiftUI

@testable import ArohaUI

@main struct FullTest: App {
  @NSApplicationDelegateAdaptor(TestDelegate.self) private var delegate
  init() {
    precondition(ArohaPaths.appSupport.path.contains("aroha-fullscreen"))
    let account = ServerAccount(
      id: "lab", kind: .emby, name: "测试媒体库", url: "http://127.0.0.1:1", userId: "lab",
      userName: nil, tokenRef: nil)
    try! JSONEncoder().encode([account]).write(
      to: ArohaPaths.appSupport.appendingPathComponent("servers.json"))
    ServerManager.shared.load()
    Settings.set(.screenshotFolder, ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"]!)
    Settings.set(.screenshotWatermark, true)
    BuiltinPlugins.registerAll()
  }
  var body: some Scene {
    WindowGroup("Aroha · 测试", id: "main") { RootView() }
      .windowToolbarStyle(.unified)
      .commands { ArohaCommands() }
  }
}
@MainActor final class TestDelegate: NSObject, NSApplicationDelegate {
  let dir = URL(fileURLWithPath: ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"]!)
  func applicationDidFinishLaunching(_ n: Notification) {
    Task { @MainActor in
      NSApp.appearance = NSAppearance(named: .darkAqua)
      NSApp.activate(ignoringOtherApps: true)
      await self.go()
    }
  }
  func rest(_ ms: Int = 950) async { try? await Task.sleep(for: .milliseconds(ms)) }
  // A full-screen Space can finish animating before the test window is frontmost.
  // AVFoundation intentionally suppresses display buffers in an occluded window.
  func focus(_ window: NSWindow) async {
    for _ in 0..<12 {
      if NSApp.isActive, window.isKeyWindow, window.occlusionState.contains(.visible) { return }
      NSApp.activate(ignoringOtherApps: true)
      window.makeKeyAndOrderFront(nil)
      await rest(350)
    }
    print("Test window is occluded. Keep its Space active during the UI check.")
    exit(10)
  }
  func go() async {
    await rest(800)
    guard let w = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }) else {
      print("no window", NSApp.windows.map { $0.className })
      exit(2)
    }
    w.makeKeyAndOrderFront(nil)
    let model = PlayerModel.shared
    let state = AppState.shared
    state.selection = .modules
    let item = MediaItem(
      ref: ItemRef(serverId: "lab", itemId: "test"), kind: .series, title: "请问您今天要来点兔子吗？ BLOOM")
    state.push(.item(item))
    await rest()
    if w.styleMask.contains(.fullScreen) {
      w.toggleFullScreen(nil)
      await rest(1550)
    }
    NSApp.activate(ignoringOtherApps: true)
    w.makeKeyAndOrderFront(nil)
    await rest(350)
    guard !w.styleMask.contains(.fullScreen) else { print("could not restore window"); exit(9) }
    await shot("window", w)
    checkButtons(w)
    model.load(PlaybackRequest(url: dir.appendingPathComponent("sample.mp4"), title: "窗口播放测试"))
    await rest(900)
    await shot("windowPlayer", w)
    checkButtons(w)
    w.standardWindowButton(.closeButton)?.performClick(nil)
    await rest(700)
    guard !model.isActive, w.isVisible else { print("red button did not exit player"); exit(7) }
    checkButtons(w)
    if !w.styleMask.contains(.fullScreen) { w.toggleFullScreen(nil) }
    await rest(1450)
    NSApp.activate(ignoringOtherApps: true)
    w.makeKeyAndOrderFront(nil)
    await shot("before", w)
    await focus(w)
    model.load(
      PlaybackRequest(url: dir.appendingPathComponent("sample.mp4"), title: "Aroha 全屏播放测试"))
    await rest(950)
    await shot("playing", w)
    guard model.phase == .playing else { exit(3) }
    await focus(w)
    if let key = NSEvent.keyEvent(
      with: .keyDown, location: .zero, modifierFlags: [],
      timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil,
      characters: "s", charactersIgnoringModifiers: "s", isARepeat: false, keyCode: 1)
    {
      NSApp.postEvent(key, atStart: true)
    }
    // Use the back control before the 2.5 s idle fade; taking a screenshot doesn't wake it.
    await rest(600)
    let shots = (try! FileManager.default.contentsOfDirectory(atPath: dir.path)).filter {
      $0.hasPrefix("Aroha") && $0.hasSuffix(".png")
    }
    guard shots.count == 1 else {
      print("S screenshot count", shots.count, "active", NSApp.isActive, "key", w.isKeyWindow,
        "responder", w.firstResponder?.className ?? "-", "message", model.osdMessage ?? "-")
      exit(4)
    }
    // Click the real in-player back arrow in window coordinates.
    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
      let event = NSEvent.mouseEvent(
        with: type, location: NSPoint(x: 33, y: w.frame.height - 31), modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil,
        eventNumber: 1, clickCount: 1, pressure: 1)!
      NSApp.postEvent(event, atStart: false)
    }
    await rest(1300)
    await shot("after", w)
    guard !model.isActive, state.path.count == 1, w.styleMask.contains(.fullScreen),
      w.toolbar?.isVisible != true
    else {
      print("wrong window or toolbar after playback")
      exit(5)
    }
    await model.flushViewingHistory()
    let report = try! await ViewingHistory.shared.summary(
      year: Calendar.current.component(.year, from: Date()))
    guard report.total.wallSeconds > 0 else {
      print("history missing")
      exit(6)
    }
    print("watched", report.total.wallSeconds, "seconds")
    state.back()
    await rest(650)
    await shot("home", w)
    if w.styleMask.contains(.fullScreen) { w.toggleFullScreen(nil) }
    await rest(1050)
    await shot("windowReturn", w)
    checkButtons(w)
    try! "passed".write(to: dir.appendingPathComponent("passed"), atomically: true, encoding: .utf8)
    exit(0)
  }
  func checkButtons(_ w: NSWindow) {
    for kind in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
      guard let button = w.standardWindowButton(kind), !button.isHiddenOrHasHiddenAncestor,
        button.alphaValue > 0.9, button.window == w, !button.visibleRect.isEmpty
      else {
        print("missing window button", kind.rawValue, "mask", w.styleMask.rawValue)
        var node: NSView? = w.standardWindowButton(kind)
        while let view = node {
          print(view.className, view.frame, "hidden", view.isHidden, view.alphaValue)
          node = view.superview
        }
        exit(8)
      }
    }
  }
  func shot(_ name: String, _ w: NSWindow) async {
    print(
      name, "fullscreen", w.styleMask.contains(.fullScreen), "native toolbar visible",
      w.toolbar?.isVisible == true)
    let region = NSRect(x: 0, y: w.frame.height - 250, width: 880, height: 250)
    let rep = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: 880, pixelsHigh: 250, bitsPerSample: 8, samplesPerPixel: 4,
      hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let layers =
      [w]
      + NSApp.windows.filter {
        $0 !== w && $0.isVisible && $0.className.contains("ToolbarFullScreen")
      }
    for layer in layers {
      guard let v = layer.contentView?.superview, layer.alphaValue > 0 else { continue }
      let frame = layer.frame.offsetBy(dx: -w.frame.minX, dy: -w.frame.minY)
      let overlap = frame.intersection(region)
      if overlap.isEmpty { continue }
      let src = NSRect(
        x: overlap.minX - frame.minX,
        y: v.isFlipped ? frame.maxY - overlap.maxY : overlap.minY - frame.minY,
        width: overlap.width, height: overlap.height)
      guard let image = v.bitmapImageRepForCachingDisplay(in: src) else { continue }
      v.cacheDisplay(in: src, to: image)
      NSGraphicsContext.saveGraphicsState()
      NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
      image.draw(
        in: overlap.offsetBy(dx: -region.minX, dy: -region.minY), from: .zero,
        operation: .sourceOver, fraction: layer.alphaValue, respectFlipped: false, hints: nil)
      NSGraphicsContext.restoreGraphicsState()
    }
    try! rep.representation(using: .png, properties: [:])!.write(
      to: dir.appendingPathComponent(name + ".png"))
  }
}
