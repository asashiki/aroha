import AppKit
import ApplicationServices

// Reads and drives one app through accessibility: no mouse, no keyboard, no focus.
let usage = """
ax front
ax windows PID
ax tree PID [TEXT]            all elements (TEXT: only those whose label contains it)
ax sliders PID                sliders and other adjustable elements (the app's own sliders) with value/min/max
ax slider PID N [VALUE|+K|-K]  read, set, or step K times (AXIncrement/AXDecrement) the Nth of those;
                              the app's own sliders only step, so VALUE is reached by stepping (exit 1 if it cannot be)
ax set PID TEXT VALUE         set the first field whose label/placeholder contains TEXT
ax press PID TEXT [N]         press the Nth element whose label contains TEXT
ax pressx PID LABEL [N]       same, but one of title/description/value/help equals LABEL
ax action PID LABEL NAME [N]  perform NAME (AXShowMenu, AXIncrement, AXConfirm, ...) on an exact label
ax actions PID LABEL          list the actions of elements with that exact label
ax menu PID TITLE [SUB...]    press a menu bar item, e.g. menu PID Aroha 设置…
ax resize PID W H | move PID X Y
ax quit PID                   ordinary Quit (runs applicationShouldTerminate)
ax cancel PID                 close open menus
"""
let args = Array(CommandLine.arguments.dropFirst())
func die(_ message: String, _ code: Int32 = 1) -> Never {
    FileHandle.standardError.write((message + "\n").data(using: .utf8)!)
    exit(code)
}
guard let command = args.first else { die(usage, 2) }

if command == "front" {
    let app = NSWorkspace.shared.frontmostApplication
    print(app?.processIdentifier ?? 0, app?.localizedName ?? "none")
    exit(0)
}
guard args.count > 1, let pid = pid_t(args[1]) else { die(usage, 2) }
func arg(_ i: Int) -> String {
    guard args.indices.contains(i) else { die(usage, 2) }
    return args[i]
}
func number(_ i: Int, _ fallback: Int = 0) -> Int {
    guard args.indices.contains(i) else { return fallback }
    guard let n = Int(args[i]) else { die("not a number: \(args[i])", 2) }
    return n
}

if command == "quit" {
    guard let running = NSRunningApplication(processIdentifier: pid) else { die("no app with pid \(pid)") }
    exit(running.terminate() ? 0 : 1)
}

let app = AXUIElementCreateApplication(pid)
AXUIElementSetMessagingTimeout(app, 5)

func value(_ e: AXUIElement, _ name: String) -> CFTypeRef? {
    var out: CFTypeRef?
    return AXUIElementCopyAttributeValue(e, name as CFString, &out) == .success ? out : nil
}
func text(_ e: AXUIElement, _ name: String) -> String {
    let v = value(e, name)
    return (v as? String) ?? (v as? NSNumber)?.stringValue ?? ""
}
func role(_ e: AXUIElement) -> String { text(e, kAXRoleAttribute) }
func children(_ e: AXUIElement) -> [AXUIElement] { value(e, kAXChildrenAttribute) as? [AXUIElement] ?? [] }
func actions(_ e: AXUIElement) -> [String] {
    var out: CFArray?
    return AXUIElementCopyActionNames(e, &out) == .success ? out as? [String] ?? [] : []
}
func frame(_ e: AXUIElement) -> CGRect {
    var p = CGPoint.zero, s = CGSize.zero
    if let v = value(e, kAXPositionAttribute) { AXValueGetValue(v as! AXValue, .cgPoint, &p) }
    if let v = value(e, kAXSizeAttribute) { AXValueGetValue(v as! AXValue, .cgSize, &s) }
    return CGRect(origin: p, size: s)
}
func parts(_ e: AXUIElement) -> [String] {
    var seen: [String] = []
    for name in [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute, kAXHelpAttribute] {
        let t = text(e, name).replacingOccurrences(of: "\n", with: " ")
        if !t.isEmpty, !seen.contains(t) { seen.append(t) }
    }
    return seen
}
func label(_ e: AXUIElement) -> String { parts(e).joined(separator: " | ") }
func walk(_ e: AXUIElement, _ depth: Int = 0, _ visit: (AXUIElement, Int) -> Int) {
    guard depth < 80 else { return }
    let next = visit(e, depth)
    for child in children(e) { walk(child, next, visit) }
}
let windows = value(app, kAXWindowsAttribute) as? [AXUIElement] ?? []
// Open context menus hang off the application, not off a window.
let roots = windows + children(app).filter { role($0) == "AXMenu" }
func all(_ matching: (AXUIElement) -> Bool) -> [AXUIElement] {
    var hits: [AXUIElement] = []
    for root in roots {
        walk(root) { e, depth in
            if matching(e) { hits.append(e) }
            return depth
        }
    }
    return hits
}
func nth(_ hits: [AXUIElement], _ n: Int, _ what: String) -> AXUIElement {
    guard hits.indices.contains(n) else { die("no match for \(what) at index \(n), hits: \(hits.count)") }
    return hits[n]
}
func perform(_ e: AXUIElement, _ action: String, _ count: Int) -> Never {
    let what = "\(role(e)) \(label(e).prefix(80))"
    let result = AXUIElementPerformAction(e, action as CFString)
    print(action, what, "result", result.rawValue, "of", count)
    // AXShowMenu only returns once the menu closes, so it times out with the menu open.
    let opened = action == kAXShowMenuAction && result == .cannotComplete
    exit(result == .success || opened ? 0 : 1)
}
let fieldRoles = ["AXTextField", "AXSecureTextField", "AXTextArea"]
func isSecure(_ e: AXUIElement) -> Bool { role(e) == "AXSecureTextField" || text(e, kAXSubroleAttribute) == "AXSecureTextField" }

// Typing through the field editor (focus + replace selection) is what SwiftUI bindings observe;
// a bare AXValue write can change only what is drawn. Neither activates the app.
func setField(_ e: AXUIElement, _ new: String) -> Never {
    let focused = AXUIElementSetAttributeValue(e, kAXFocusedAttribute as CFString, kCFBooleanTrue)
    usleep(150_000)
    var range = CFRange(location: 0, length: text(e, kAXValueAttribute).utf16.count)
    AXUIElementSetAttributeValue(e, kAXSelectedTextRangeAttribute as CFString, AXValueCreate(.cfRange, &range)!)
    let typed = AXUIElementSetAttributeValue(e, kAXSelectedTextAttribute as CFString, new as CFString)
    usleep(150_000)
    func stuck() -> Bool {
        let now = text(e, kAXValueAttribute)
        return isSecure(e) ? now.count == new.count : now == new
    }
    var how = "selected-text"
    if typed != .success || !stuck() {
        how = "value"
        AXUIElementSetAttributeValue(e, kAXValueAttribute as CFString, new as CFString)
        usleep(150_000)
    }
    let ok = stuck()
    print(ok ? "set" : "value did not stick", "via", how, "focus", focused.rawValue,
          "now", isSecure(e) ? "\(text(e, kAXValueAttribute).count) chars" : text(e, kAXValueAttribute))
    exit(ok ? 0 : 1)
}

switch command {
case "windows":
    let list = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []
    for w in list where w[kCGWindowOwnerPID as String] as? pid_t == pid && w[kCGWindowLayer as String] as? Int == 0 {
        let b = w[kCGWindowBounds as String] as? [String: Double] ?? [:]
        print(w[kCGWindowNumber as String] ?? 0, "on screen:", w[kCGWindowIsOnscreen as String] ?? false,
              "\(Int(b["X"] ?? 0)),\(Int(b["Y"] ?? 0)) \(Int(b["Width"] ?? 0))x\(Int(b["Height"] ?? 0))", w[kCGWindowName as String] ?? "")
    }
case "tree":
    let wanted = args.count > 2 ? args[2] : nil
    for root in roots {
        walk(root) { e, depth in
            let r = role(e), name = label(e), press = actions(e).contains(kAXPressAction)
            guard !name.isEmpty || press || ["AXWindow", "AXSheet", "AXTextField", "AXCheckBox", "AXSlider"].contains(r)
                    || actions(e).contains(kAXIncrementAction) else { return depth }
            if let wanted, !name.contains(wanted) { return depth }
            let f = frame(e)
            print(String(repeating: "  ", count: min(depth, 12)) + r.dropFirst(2), press ? "[press]" : "", name.prefix(110),
                  "@\(Int(f.minX)),\(Int(f.minY)) \(Int(f.width))x\(Int(f.height))")
            return depth + 1
        }
    }
case "fields":
    for (n, e) in all({ fieldRoles.contains(role($0)) }).enumerated() {
        let row: [String: Any] = ["n": n, "role": role(e), "secure": isSecure(e), "placeholder": text(e, kAXPlaceholderValueAttribute),
                                  "value": text(e, kAXValueAttribute), "label": text(e, kAXTitleAttribute) + text(e, kAXDescriptionAttribute)]
        print(String(data: try! JSONSerialization.data(withJSONObject: row, options: [.sortedKeys]), encoding: .utf8)!)
    }
case "setn":
    setField(nth(all({ fieldRoles.contains(role($0)) }), number(2), "text field"), arg(3))
case "set":
    let wanted = arg(2)
    setField(nth(all({ fieldRoles.contains(role($0)) && (label($0) + text($0, kAXPlaceholderValueAttribute)).contains(wanted) }), 0, wanted), arg(3))
case "press", "pressx":
    let wanted = arg(2)
    let hits = all { (command == "press" ? label($0).contains(wanted) : parts($0).contains(wanted)) && actions($0).contains(kAXPressAction) }
    perform(nth(hits, number(3), wanted), kAXPressAction, hits.count)
case "action":
    let wanted = arg(2), name = arg(3)
    let hits = all { parts($0).contains(wanted) && actions($0).contains(name) }
    perform(nth(hits, number(4), wanted), name, hits.count)
case "actions":
    let wanted = arg(2)
    for e in all({ parts($0).contains(wanted) }) { print(role(e), label(e).prefix(80), actions(e)) }
case "sliders", "slider":
    let sliders = all { role($0) == "AXSlider" || actions($0).contains(kAXIncrementAction) }
    // The app's own slider (ArohaSlider) has no AXValue/min/max: it reports AXValueDescription and only steps.
    func current(_ e: AXUIElement) -> String {
        let described = text(e, kAXValueDescriptionAttribute)
        return described.isEmpty ? text(e, kAXValueAttribute) : described
    }
    func show(_ n: Int, _ e: AXUIElement) {
        print(n, label(e).prefix(80), "value", current(e), "min", text(e, kAXMinValueAttribute),
              "max", text(e, kAXMaxValueAttribute))
    }
    if command == "sliders" {
        for (n, e) in sliders.enumerated() { show(n, e) }
    } else {
        let e = nth(sliders, number(2), "slider")
        if args.count > 3 {
            let wanted = args[3]
            guard let v = Double(wanted) else { die("not a number: \(wanted)", 2) }
            var ok = true
            if wanted.hasPrefix("+") || wanted.hasPrefix("-") {
                let action = v > 0 ? kAXIncrementAction : kAXDecrementAction
                for _ in 0..<Int(abs(v)) { ok = AXUIElementPerformAction(e, action as CFString) == .success && ok }
            } else if role(e) == "AXSlider" {
                ok = AXUIElementSetAttributeValue(e, kAXValueAttribute as CFString, v as CFNumber) == .success
            } else {
                // Step towards the target until reached or passed, or the slider stops moving.
                guard var last = Double(current(e)) else { die("unreadable value: \(current(e))") }
                let up = v > last
                for _ in 0..<500 where up ? last < v - 1e-6 : last > v + 1e-6 {
                    AXUIElementPerformAction(e, (up ? kAXIncrementAction : kAXDecrementAction) as CFString)
                    usleep(30_000)
                    guard let now = Double(current(e)), now != last else { break }
                    last = now
                }
                ok = abs(last - v) < 1e-6
            }
            usleep(150_000)
            show(number(2), e)
            exit(ok ? 0 : 1)
        }
        show(number(2), e)
    }
case "cancel":
    let menus = all { role($0) == "AXMenu" }
    for menu in menus { AXUIElementPerformAction(menu, kAXCancelAction as CFString) }
    print("cancelled", menus.count, "menus")
case "menu":
    // A lone top-level title would only open a menu; a background app must be told which item.
    guard args.count > 3 else { die("menu needs a menu title and an item", 2) }
    guard var item = value(app, kAXMenuBarAttribute).map({ $0 as! AXUIElement }) else { die("no menu bar") }
    for title in args.dropFirst(2) {
        // Menu bar items and submenus wrap their items in one AXMenu.
        let items = children(item).flatMap { role($0) == "AXMenu" ? children($0) : [$0] }
        guard let next = items.first(where: { text($0, kAXTitleAttribute) == title }) else {
            die("no menu item \(title); have: \(items.map { text($0, kAXTitleAttribute) }.filter { !$0.isEmpty })")
        }
        item = next
    }
    perform(item, kAXPressAction, 1)
case "resize", "move":
    guard let window = windows.first, let a = Double(arg(2)), let b = Double(arg(3)) else { die("no window") }
    var size = CGSize(width: a, height: b), point = CGPoint(x: a, y: b)
    let v = command == "resize" ? AXValueCreate(.cgSize, &size)! : AXValueCreate(.cgPoint, &point)!
    AXUIElementSetAttributeValue(window, (command == "resize" ? kAXSizeAttribute : kAXPositionAttribute) as CFString, v)
    print(frame(window))
default:
    die(usage, 2)
}
