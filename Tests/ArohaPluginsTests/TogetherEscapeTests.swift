import AppKit
import SwiftUI
import Testing
@testable import ArohaPlugins
@testable import ArohaTogether

/// Escape in the join window, in a window that is never ordered in. Each case runs both ways a key can travel:
/// `equivalentsFirst` offers it as a key equivalent before the first responder, as the application does for a real
/// press; without it the event goes to the window only. A failure names the way.
@MainActor
struct TogetherEscapeTests {
    @MainActor private final class Join {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 240), styleMask: [.titled],
                              backing: .buffered, defer: false)
        var cancelled = 0
        var joined = 0

        init(needsName: Bool) {
            window.isReleasedWhenClosed = false
            let host = NSHostingView(rootView: TogetherJoinContent(
                name: "阿明", needsName: needsName,
                join: { [weak self] _ in self?.joined += 1 }, cancel: { [weak self] in self?.cancelled += 1 }))
            window.contentView = host
            host.layoutSubtreeIfNeeded()
        }

        var field: ChatTextView? {
            func search(_ view: NSView) -> ChatTextView? {
                view as? ChatTextView ?? view.subviews.lazy.compactMap(search).first
            }
            return window.contentView.flatMap(search)
        }

        func pressEscape(equivalentsFirst: Bool) async throws {
            let event = try #require(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
                isARepeat: false, keyCode: 53))
            if !equivalentsFirst || !window.performKeyEquivalent(with: event) { window.sendEvent(event) }
            try await settle()
        }

        func settle() async throws { try await Task.sleep(for: .milliseconds(100)) }
    }

    /// The control for the others: it shows that escape reaches 取消 in such a window at all.
    @Test(arguments: [true, false])
    func escapeCancelsWithoutANameField(equivalentsFirst: Bool) async throws {
        let join = Join(needsName: false)
        try await join.settle()
        try await join.pressEscape(equivalentsFirst: equivalentsFirst)
        #expect(join.cancelled == 1)
        #expect(join.joined == 0)
    }

    @Test(arguments: [true, false])
    func escapeWhileComposingKeepsTheWindowAndOtherwiseCancels(equivalentsFirst: Bool) async throws {
        let join = Join(needsName: true)
        try await join.settle()
        let field = try #require(join.field)
        #expect(join.window.makeFirstResponder(field))
        field.setMarkedText("ming", selectedRange: NSRange(location: 4, length: 0),
                            replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(field.hasMarkedText())
        try await join.pressEscape(equivalentsFirst: equivalentsFirst)
        #expect(join.cancelled == 0)

        field.unmarkText()
        try await join.settle()
        try await join.pressEscape(equivalentsFirst: equivalentsFirst)
        #expect(join.cancelled == 1)
        #expect(join.joined == 0)
    }

    /// As after a click on the window's background.
    @Test(arguments: [true, false])
    func escapeCancelsWhenTheNameFieldHasLostTheFocus(equivalentsFirst: Bool) async throws {
        let join = Join(needsName: true)
        try await join.settle()
        #expect(join.field != nil)
        // The field takes the focus by itself when it appears; only then can it be taken away.
        #expect(join.window.makeFirstResponder(nil))
        try await join.settle()
        #expect(!(join.window.firstResponder is ChatTextView))
        try await join.pressEscape(equivalentsFirst: equivalentsFirst)
        #expect(join.cancelled == 1)
        #expect(join.joined == 0)
    }
}
