import AppKit
import SwiftUI
import Testing
@testable import ArohaPlugins
@testable import ArohaTogether

/// The field editor in a window that is never ordered in. Nothing here goes through the system's input source.
@MainActor
private final class Field {
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 40), styleMask: [.titled], backing: .buffered, defer: true)
    let text = ChatTextView.make()
    var sent: [String] = []
    var closed = 0
    var draft = ""
    var key: (time: TimeInterval, isRepeat: Bool)?

    init() {
        window.isReleasedWhenClosed = false
        window.contentView?.addSubview(text)
        text.onSend = { [weak self] in self?.sent.append($0) }
        text.onClose = { [weak self] in self?.closed += 1 }
        text.onChange = { [weak self] in self?.draft = $0 }
        text.currentKey = { [weak self] in self?.key }
        focus()
    }

    func focus() { window.makeFirstResponder(text) }

    func compose(_ marked: String) {
        text.setMarkedText(marked, selectedRange: NSRange(location: marked.utf16.count, length: 0),
                           replacementRange: NSRange(location: NSNotFound, length: 0))
    }

    func insert(_ string: String) {
        text.insertText(string, replacementRange: NSRange(location: NSNotFound, length: 0))
    }

    func pressReturn() { text.doCommand(by: #selector(NSResponder.insertNewline(_:))) }
    func pressEscape() { text.doCommand(by: #selector(NSResponder.cancelOperation(_:))) }
}

@MainActor
struct TogetherChatTests {
    @Test func returnWhileComposingDoesNotSendAndTheNextOneSendsOnce() {
        let field = Field()
        field.compose("nihao")
        #expect(field.text.hasMarkedText())
        field.pressReturn()
        #expect(field.sent.isEmpty)
        #expect(field.closed == 0)
        field.insert("你好")
        field.pressReturn()
        #expect(field.sent == ["你好"])
        #expect(field.closed == 1)
        #expect(field.text.string.isEmpty)
        #expect(field.draft.isEmpty)
        #expect(field.window.firstResponder !== field.text)
    }

    @Test func returnThatEndsTheCompositionDoesNotSendWhateverTheOrder() {
        // Commit first, then the command, within one key press.
        let field = Field()
        field.compose("nihao")
        field.text.handlingKey {
            field.insert("你好")
            field.pressReturn()
        }
        #expect(field.sent.isEmpty)

        // Command first, then the commit.
        field.compose("a")
        field.text.handlingKey {
            field.pressReturn()
            field.insert("啊")
        }
        #expect(field.sent.isEmpty)

        // Committed, and the same event delivered once more.
        field.key = (time: 1, isRepeat: false)
        field.compose("ma")
        field.insert("吗")
        field.pressReturn()
        #expect(field.sent.isEmpty)

        field.key = (time: 2, isRepeat: false)
        field.text.handlingKey { field.pressReturn() }
        #expect(field.sent == ["你好啊吗"])
    }

    @Test func heldReturnNeitherSendsNorCloses() {
        let field = Field()
        field.insert("好")
        field.key = (time: 1, isRepeat: true)
        field.pressReturn()
        #expect(field.sent.isEmpty)
        #expect(field.closed == 0)
    }

    @Test func escapeWhileComposingKeepsTheFieldAndOtherwiseKeepsTheText() {
        let field = Field()
        field.insert("等一下")
        field.compose("wo")
        field.pressEscape()
        #expect(field.closed == 0)
        #expect(field.window.firstResponder === field.text)
        field.insert("我")
        field.pressEscape()
        #expect(field.closed == 1)
        #expect(field.sent.isEmpty)
        #expect(field.text.string == "等一下我")
        #expect(field.draft == "等一下我")
    }

    @Test func emptyReturnOnlyCloses() {
        let field = Field()
        field.pressReturn()
        field.focus()
        field.insert("   ")
        field.pressReturn()
        #expect(field.sent.isEmpty)
        #expect(field.closed == 2)
    }

    @Test func popoverFieldStaysAfterSending() {
        let field = Field()
        field.text.onClose = nil
        field.insert("好")
        field.pressReturn()
        field.pressReturn()
        #expect(field.sent == ["好"])
        #expect(field.window.firstResponder === field.text)
    }

    @Test func pasteIsOneLineAndAtMostFiveHundred() {
        let field = Field()
        field.insert("第一行\r\n第二行\n第三行")
        #expect(field.text.string == "第一行 第二行 第三行")
        field.insert(String(repeating: "长", count: 600))
        #expect(field.text.string.unicodeScalars.count == 500)
        // A character of several scalars is not cut in half.
        #expect(ChatTextView.oneLine(String(repeating: "a", count: 499) + "👨‍👩‍👧") == String(repeating: "a", count: 499))
    }

    @Test func onlyNewLinesAreRecentAndOnlyForAWhile() async throws {
        let recent = ChatRecent(stay: .milliseconds(50))
        recent.start(after: "b")
        recent.note(["a", "b", "c", "d"])
        #expect(recent.ids == ["c", "d"])
        // Waited for rather than timed: with every suite running at once a task can be far later than its delay.
        for _ in 0..<500 where !recent.ids.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        #expect(recent.ids.isEmpty)
    }

    @Test func severalLinesInARowShowTheFaceOnce() {
        let said = ["1", "2"].map { ChatRow(id: $0, name: "小林", text: $0, isMine: false) }
        let events = [(1, nil), (2, "1"), (3, "1"), (4, "gone")].map { TogetherRoom.Event(id: $0.0, text: "", after: $0.1) }
        #expect(TogetherLine.merged(said, events).map(\.id) == ["event:1", "event:4", "1", "event:2", "event:3", "2"])
        let rows = ChatRow.grouped([
            ChatRow(id: "1", name: "小林", text: "一", isMine: false),
            ChatRow(id: "2", name: "小林", text: "二", isMine: false),
            ChatRow(id: "3", name: "小林", text: "三", isMine: true),
            ChatRow(id: "4", name: "阿青", text: "四", isMine: false),
        ])
        #expect(rows.map(\.showsFace) == [true, false, true, true])
    }

    // MARK: Pictures

    @Test(.enabled(if: ProcessInfo.processInfo.environment["TOGETHER_SHOTS"] != nil))
    func pictures() async throws {
        let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["TOGETHER_SHOTS"]!, isDirectory: true)
            .appendingPathComponent("Chat", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let few = ChatRow.grouped([
            ChatRow(id: "1", name: "小林", text: "这段配乐太好听了", isMine: false, seat: 2),
            ChatRow(id: "2", name: "阿青", text: "等下，我去倒杯水", isMine: false, seat: 3),
            ChatRow(id: "3", name: "我", text: "好，先暂停", isMine: true, seat: 1),
        ])
        let many = ChatRow.grouped((0..<40).map { index in
            ChatRow(id: "\(index)", name: index / 2 % 2 == 0 ? "小林" : "阿青", text: "第 \(index + 1) 条消息", isMine: false,
                    seat: index / 2 % 2 == 0 ? 2 : 3)
        })
        let long = ChatRow.grouped(few + [
            ChatRow(id: "4", name: "小林", text: String(repeating: "这一集的作画真的很好，尤其是海边那一段。", count: 3), isMine: false, seat: 2),
            ChatRow(id: "5", name: "我", text: "还没送到的一句", isMine: true, isSent: false, seat: 1),
        ])

        for size in [CGSize(width: 960, height: 600), CGSize(width: 1440, height: 900)] {
            for (tone, picture) in [("dark", Color(white: 0.08)), ("white", Color.white)] {
                let cases: [(String, [ChatRow], Set<String>, Bool, String?)] = [
                    ("three", few, [], true, nil), ("forty", many, [], true, nil), ("hidden", few, ["3"], false, nil),
                    ("typing", few, [], true, "我也觉得"), ("long", long, [], true, nil),
                ]
                for (name, rows, recent, isFull, typed) in cases {
                    let draft = ChatDraft()
                    draft.text = typed ?? ""
                    let view = ZStack(alignment: .bottom) {
                        picture
                        if isFull {
                            ControlBarStandIn()
                        }
                        ChatFilm(rows: rows, recent: recent, isFull: isFull, isTyping: typed != nil) {
                            ChatField(draft: draft, isOpen: typed != nil, send: { _ in }, close: {})
                        }
                    }
                    try await shoot(view, size, folder.appendingPathComponent("\(name)-\(tone)-\(Int(size.width)).png"))
                }
            }
        }
        for (tone, scheme) in [("dark", ColorScheme.dark), ("white", ColorScheme.light)] {
            let view = ChatPopover(rows: many) { ChatField(draft: ChatDraft(), isOpen: true, send: { _ in }) }
                .background(scheme == .dark ? Color(white: 0.12) : .white)
                .environment(\.colorScheme, scheme)
            try await shoot(view, CGSize(width: 300, height: 360), folder.appendingPathComponent("popover-\(tone).png"))
        }
    }

    /// The same window as the scroll tests, so that the picture shows what the viewer sees.
    private func shoot(_ view: some View, _ size: CGSize, _ url: URL) async throws {
        let stage = Stage(view.frame(width: size.width, height: size.height), size)
        try await stage.settle()
        let bitmap = try #require(stage.host.bitmapImageRepForCachingDisplay(in: stage.host.bounds))
        stage.host.cacheDisplay(in: stage.host.bounds, to: bitmap)
        try #require(bitmap.representation(using: .png, properties: [:])).write(to: url)
    }
}

// MARK: - A window for the list and the pictures

/// SwiftUI in a window that is never ordered in, laid out as the one on screen is.
@MainActor
private final class Stage<Content: View> {
    private let window: NSWindow
    let host: NSHostingView<Content>

    init(_ view: Content, _ size: CGSize) {
        window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        host = NSHostingView(rootView: view)
        host.sizingOptions = []
        host.frame = NSRect(origin: .zero, size: size)
        window.contentView = host
    }

    /// The list, the only scroll view while the field is closed.
    var scroll: NSScrollView? { Self.scrollView(in: host) }

    private static func scrollView(in view: NSView) -> NSScrollView? {
        view as? NSScrollView ?? view.subviews.lazy.compactMap { scrollView(in: $0) }.first
    }

    /// Turns layout and the run loop until the list has not moved for a while.
    func settle() async throws {
        var last: [NSRect] = []
        var same = 0
        for _ in 0..<300 where same < 15 {
            turn()
            try await Task.sleep(for: .milliseconds(10))
            let now = scroll.map { [$0.documentVisibleRect, $0.documentView?.frame ?? .zero] } ?? []
            same = now == last ? same + 1 : 0
            last = now
        }
        #expect(same >= 15, "the list never came to rest")
    }

    private func turn() {
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
    }
}

private func lines(_ count: Int, lastIsMine: Bool = false) -> [ChatRow] {
    ChatRow.grouped((0..<count).map { index in
        let mine = lastIsMine && index == count - 1
        // Uneven heights, so that a guess of the lazy stack is off.
        let text = "第 \(index + 1) 条消息" + String(repeating: "，这一段很长", count: index % 7 == 3 ? 6 : 0)
        return ChatRow(id: "\(index)", name: index / 2 % 2 == 0 ? "小林" : "阿青", text: text, isMine: mine,
                       seat: mine ? 1 : index / 2 % 2 == 0 ? 2 : 3)
    })
}

enum ChatPlace: CaseIterable {
    case film, popover
}

private struct ListUnderTest: View {
    let place: ChatPlace
    let rows: [ChatRow]

    var body: some View {
        switch place {
        case .film:
            ChatFilm(rows: rows, recent: [], isFull: true, isTyping: false) {
                ChatField(draft: ChatDraft(), isOpen: false, send: { _ in })
            }
            .frame(width: 960, height: 600)
        case .popover:
            ChatPopover(rows: rows) { ChatField(draft: ChatDraft(), isOpen: false, send: { _ in }) }
        }
    }
}

@MainActor
struct TogetherChatListTests {
    private func stage(_ place: ChatPlace, _ rows: [ChatRow]) async throws -> Stage<ListUnderTest> {
        let size = place == .film ? CGSize(width: 960, height: 600) : CGSize(width: 300, height: 360)
        let stage = Stage(ListUnderTest(place: place, rows: rows), size)
        try await stage.settle()
        return stage
    }

    /// How far the lower edge of the view is above the end of the conversation. The list's own padding is 4.
    private func below(_ stage: Stage<ListUnderTest>) throws -> CGFloat {
        let scroll = try #require(stage.scroll)
        let document = try #require(scroll.documentView)
        #expect(document.isFlipped)
        return document.bounds.maxY - scroll.documentVisibleRect.maxY
    }

    /// As a scroll by hand does it. Returns where the viewer is then.
    private func scrollUp(_ stage: Stage<ListUnderTest>, by distance: CGFloat) async throws -> CGFloat {
        let scroll = try #require(stage.scroll)
        let clip = scroll.contentView
        clip.scroll(to: NSPoint(x: clip.bounds.minX, y: clip.bounds.minY - distance))
        scroll.reflectScrolledClipView(clip)
        NotificationCenter.default.post(name: NSScrollView.didLiveScrollNotification, object: scroll)
        try await stage.settle()
        return scroll.documentVisibleRect.minY
    }

    private func show(_ rows: [ChatRow], on stage: Stage<ListUnderTest>, _ place: ChatPlace) async throws {
        stage.host.rootView = ListUnderTest(place: place, rows: rows)
        try await stage.settle()
    }

    @Test(arguments: ChatPlace.allCases)
    func aLongConversationOpensAtItsNewestLine(_ place: ChatPlace) async throws {
        let stage = try await stage(place, lines(40))
        let gap = try below(stage)
        #expect(gap <= 4.5)
    }

    @Test(arguments: ChatPlace.allCases)
    func aNewLineAtTheBottomComesIntoView(_ place: ChatPlace) async throws {
        let stage = try await stage(place, lines(40))
        try await show(lines(41), on: stage, place)
        let gap = try below(stage)
        #expect(gap <= 4.5)
    }

    @Test(arguments: ChatPlace.allCases)
    func someoneElsesLineLeavesTheViewerWhereTheyScrolled(_ place: ChatPlace) async throws {
        let stage = try await stage(place, lines(40))
        let top = try await scrollUp(stage, by: 150)
        #expect(try below(stage) > 100)
        try await show(lines(41), on: stage, place)
        let now = try #require(stage.scroll).documentVisibleRect.minY
        #expect(abs(now - top) < 1)
    }

    @Test(arguments: ChatPlace.allCases)
    func myOwnLineComesIntoViewAfterScrollingUp(_ place: ChatPlace) async throws {
        let stage = try await stage(place, lines(40))
        _ = try await scrollUp(stage, by: 150)
        try await show(lines(41, lastIsMine: true), on: stage, place)
        let gap = try below(stage)
        #expect(gap <= 4.5)
    }

    @Test(arguments: ChatPlace.allCases)
    func aConversationThatOutgrowsTheListStaysAtTheBottom(_ place: ChatPlace) async throws {
        let stage = try await stage(place, lines(3))
        try await show(lines(40), on: stage, place)
        let gap = try below(stage)
        #expect(gap <= 4.5)
    }
}
