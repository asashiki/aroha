import AppKit
import Observation
import SwiftUI
import ArohaCore
import ArohaDesign
import ArohaPlayer

private let ink = Color(rgb: 0xF5F5F7)

// MARK: - Connected views

/// Messages and the field, bottom left over the film.
struct TogetherChat: View {
    @State private var isHovering = false

    var body: some View {
        let room = TogetherRoom.shared
        let isTyping = room.isTyping
        // The list stays while typing, even when the control bar was hidden because the app lost focus.
        let isFull = PlayerModel.shared.controlsVisible || isTyping
        Group {
            if let party = room.party {
                RoomChat(party: party, isFull: isFull, isTyping: isTyping, hover: { isHovering = $0 })
            }
        }
        // Holding also keeps the player from taking the scroll wheel over the list for the volume.
        .onChange(of: isTyping || (isHovering && isFull), initial: true) { _, hold in
            PlayerModel.shared.holdControls("aroha.together.chat", hold)
        }
        .onDisappear {
            PlayerModel.shared.holdControls("aroha.together.chat", false)
            room.isTyping = false
        }
    }
}

/// The same conversation for a popover outside the player.
struct TogetherConversation: View {
    var body: some View {
        if let party = TogetherRoom.shared.party {
            RoomConversation(party: party)
        }
    }
}

private struct RoomChat: View {
    let party: WatchParty
    let isFull: Bool
    let isTyping: Bool
    let hover: (Bool) -> Void
    @State private var recent = ChatRecent()

    var body: some View {
        let room = TogetherRoom.shared
        ChatFilm(rows: ChatRow.rows(party.chat, members: party.members), recent: recent.ids,
                 isFull: isFull, isTyping: isTyping, hover: hover, dismiss: { room.isTyping = false }) {
            ChatField(draft: ChatDraft.shared, isOpen: isTyping,
                      send: { party.send(chat: $0) },
                      open: { room.isTyping = true },
                      close: { room.isTyping = false })
        }
        .onAppear { recent.start(after: party.chat.last?.id) }
        .onChange(of: party.chat.last?.id) { recent.note(party.chat.map(\.id)) }
    }
}

private struct RoomConversation: View {
    let party: WatchParty

    var body: some View {
        ChatPopover(rows: ChatRow.rows(party.chat, members: party.members)) {
            ChatField(draft: ChatDraft.shared, isOpen: true, send: { party.send(chat: $0) })
        }
    }
}

// MARK: - State of the views

/// One line as it is drawn.
struct ChatRow: Identifiable, Equatable {
    let id: String
    let name: String
    let text: String
    let isMine: Bool
    var isSent = true
    /// The author's, 0 when not known.
    var seat = 0
    /// False for the second and later lines of one person in a row.
    var showsFace = true

    /// By seat, and by name too because a seat changes hands. My own name may change between lines.
    func follows(_ other: ChatRow) -> Bool { isMine == other.isMine && seat == other.seat && (isMine || name == other.name) }

    static func rows(_ lines: [WatchParty.ChatLine], members: [WatchParty.Member]) -> [ChatRow] {
        // Only my own lines from before the first welcome have no seat.
        let mine = members.first(where: \.isMe)?.seat ?? 0
        return grouped(lines.map {
            ChatRow(id: $0.id, name: $0.name, text: $0.text, isMine: $0.isMine, isSent: $0.isSent, seat: $0.seat ?? mine)
        })
    }

    static func grouped(_ rows: [ChatRow]) -> [ChatRow] {
        var rows = rows
        for index in rows.indices { rows[index].showsFace = index == 0 || !rows[index].follows(rows[index - 1]) }
        return rows
    }
}

/// The lines that came in a moment ago, for when the control bar is hidden.
@MainActor @Observable
final class ChatRecent {
    static let limit = 6
    private(set) var ids: Set<String> = []
    @ObservationIgnored private var last: String?
    @ObservationIgnored private let stay: Duration

    init(stay: Duration = .seconds(6)) { self.stay = stay }

    /// What is there already is not news.
    func start(after id: String?) { last = id }

    func note(_ all: [String]) {
        let from = last.flatMap { all.lastIndex(of: $0) }.map { $0 + 1 } ?? 0
        let new = all[from...].suffix(Self.limit)
        last = all.last
        guard !new.isEmpty else { return }
        ids.formUnion(new)
        Task { [weak self, stay] in
            try? await Task.sleep(for: stay)
            self?.ids.subtract(new)
        }
    }
}

/// What is typed and not sent, kept while the field is closed. A new room starts empty.
@MainActor @Observable
final class ChatDraft {
    static let shared = ChatDraft()
    var text = ""
}

// MARK: - Views of plain values

/// Over the film: the whole conversation while the control bar shows, else what just came in.
struct ChatFilm<Field: View>: View {
    let rows: [ChatRow]
    let recent: Set<String>
    let isFull: Bool
    let isTyping: Bool
    var hover: (Bool) -> Void = { _ in }
    var dismiss: () -> Void = {}
    @ViewBuilder let field: Field

    var body: some View {
        GeometryReader { space in
            let height = space.size.height * 0.4
            ZStack(alignment: .bottomLeading) {
                if isTyping {
                    // A click on the film closes the field and does nothing else. The bars stay clickable.
                    Color.clear.contentShape(Rectangle())
                        .onTapGesture(perform: dismiss)
                        .padding(.top, 70).padding(.bottom, 134)
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 6) {
                    ChatList(rows: rows, maxHeight: height)
                        .frame(width: 400)
                        .onHover(perform: hover)
                    field.frame(width: 280).padding(.leading, 4)
                }
                .padding(.leading, 24).padding(.bottom, 134)
                .opacity(isFull ? 1 : 0)
                .allowsHitTesting(isFull)
                .accessibilityHidden(!isFull)

                ChatLines(rows: ChatRow.grouped(Array(rows.suffix(ChatRecent.limit).filter { recent.contains($0.id) })))
                    .frame(width: 400, alignment: .leading)
                    .frame(maxHeight: height, alignment: .bottom)
                    .clipped()
                    .padding(.leading, 24).padding(.bottom, 24)
                    .opacity(isFull ? 0 : 1)
                    .allowsHitTesting(false)
                    .accessibilityHidden(isFull)
            }
            .frame(width: space.size.width, height: space.size.height, alignment: .bottomLeading)
        }
    }
}

struct ChatPopover<Field: View>: View {
    let rows: [ChatRow]
    @ViewBuilder let field: Field

    var body: some View {
        VStack(spacing: 6) {
            ChatList(rows: rows)
            field.padding(.horizontal, 4)
        }
        .padding(8)
        .frame(width: 300, height: 360)
    }
}

private struct ChatLines: View {
    let rows: [ChatRow]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(rows) { row in
                ChatRowView(row: row).equatable()
                    .transition(.opacity.animation(.easeInOut(duration: 0.25)))
            }
        }
        .padding(4)
    }
}

/// The scrolling conversation. With `maxHeight` it is only as high as its lines and fades at the top when they do not
/// fit; without, it fills what it gets, newest at the bottom.
private struct ChatList: View {
    let rows: [ChatRow]
    var maxHeight: CGFloat?
    @State private var contentHeight = CGFloat.infinity
    @State private var follow = ChatFollow()

    var body: some View {
        if let maxHeight {
            list(minHeight: nil)
                .frame(height: min(contentHeight, maxHeight))
                .mask {
                    VStack(spacing: 0) {
                        LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                            .frame(height: contentHeight > maxHeight ? 36 : 0)
                        Rectangle()
                    }
                }
        } else {
            GeometryReader { list(minHeight: $0.size.height) }
        }
    }

    private func list(minHeight: CGFloat?) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(rows) { ChatRowView(row: $0).equatable() }
                    }
                    // What the list scrolls to: laid out whether or not the newest line is yet, and the same in a
                    // closure from before that line came.
                    Color.clear.frame(height: 4).id(Self.end)
                }
                .padding([.top, .horizontal], 4)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                    contentHeight = height
                    if follow.isAtBottom { scroll(proxy) }
                }
                .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .bottomLeading)
                .background(ChatScrollWatch(follow: follow))
            }
            .onAppear { scroll(proxy) }
            .onChange(of: rows.last?.id) {
                // My own line always comes into view.
                if follow.isAtBottom || rows.last?.isMine == true { scroll(proxy) }
            }
        }
        // Opens at the newest line, also before the first scroll can reach it.
        .defaultScrollAnchor(.bottom)
    }

    private static let end = "end"

    private func scroll(_ proxy: ScrollViewProxy) {
        proxy.scrollTo(Self.end, anchor: .bottom)
    }
}

@MainActor
private final class ChatFollow {
    var isAtBottom = true
}

/// Notes whether the viewer scrolled away from the newest line. Only scrolling by hand counts, not growing content.
private struct ChatScrollWatch: NSViewRepresentable {
    let follow: ChatFollow

    func makeNSView(context: Context) -> Watcher { Watcher(follow: follow) }
    func updateNSView(_ view: Watcher, context: Context) {}

    final class Watcher: NSView {
        private let follow: ChatFollow

        init(follow: ChatFollow) {
            self.follow = follow
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { nil }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self)
            guard window != nil, let scroll = enclosingScrollView else { return }
            NotificationCenter.default.addObserver(self, selector: #selector(scrolled), name: NSScrollView.didLiveScrollNotification, object: scroll)
        }

        @objc private func scrolled() {
            guard let scroll = enclosingScrollView, let document = scroll.documentView else { return }
            let visible = scroll.documentVisibleRect
            follow.isAtBottom = document.isFlipped ? visible.maxY >= document.bounds.maxY - 24 : visible.minY <= 24
        }
    }
}

private struct ChatRowView: View, Equatable {
    let row: ChatRow

    nonisolated static func == (a: ChatRowView, b: ChatRowView) -> Bool { a.row == b.row }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            if row.showsFace {
                TogetherFace(name: row.name, isMe: row.isMine, seat: row.seat, size: 24).padding(.top, 3.5)
            } else {
                Color.clear.frame(width: 24, height: 1)
            }
            Text(verbatim: row.text)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(ink)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 12).padding(.vertical, 7)
                // Dark enough for white text over a white picture.
                .background(.black.opacity(0.58), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                .frame(maxWidth: 360, alignment: .leading)
        }
        .padding(.top, row.showsFace ? 8 : 3)
        .opacity(row.isSent ? 1 : 0.55)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(row.isMine ? "我" : row.name.isEmpty ? "朋友" : row.name)：\(row.text)")
    }
}

/// 「说点什么」. Closed it is a button showing the unsent text; open it holds the text view.
struct ChatField: View {
    let draft: ChatDraft
    let isOpen: Bool
    let send: (String) -> Void
    var open: () -> Void = {}
    /// nil: the field stays open (popover).
    var close: (() -> Void)?

    var body: some View {
        HStack(spacing: 8) {
            ZStack(alignment: .leading) {
                if draft.text.isEmpty {
                    Text("说点什么").foregroundStyle(ink.opacity(0.55)).padding(.leading, isOpen ? 3 : 0)
                        .allowsHitTesting(false)
                }
                if isOpen {
                    ChatInput(draft: draft, send: send, close: close).frame(height: 18)
                } else if !draft.text.isEmpty {
                    Text(verbatim: draft.text).foregroundStyle(ink.opacity(0.6)).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "return").font(.system(size: 11, weight: .semibold)).foregroundStyle(ink.opacity(0.5))
                .accessibilityHidden(true)
        }
        .font(.system(size: 13.5))
        .padding(.horizontal, 14)
        .frame(height: 34)
        .background(Color(rgb: 0x111115, opacity: 0.76), in: RoundedRectangle(cornerRadius: 17, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 17, style: .continuous).strokeBorder(.white.opacity(0.11), lineWidth: 1))
        .overlay {
            if !isOpen {
                Button(action: open) { Color.clear.contentShape(Capsule()) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("说点什么")
            }
        }
    }
}

// MARK: - Text input

/// A one-line name field for a window whose main button is return: the input method gets the key first.
struct TogetherReturnField: NSViewRepresentable {
    @Binding var text: String
    let submit: () -> Void
    /// Escape with nothing being composed.
    let cancel: () -> Void

    func makeNSView(context: Context) -> NSScrollView {
        let field = ChatTextView.make()
        field.keepsText = true
        field.string = text
        field.font = .systemFont(ofSize: 13)
        field.textColor = .labelColor
        field.insertionPointColor = .labelColor
        field.markedTextAttributes = [.foregroundColor: NSColor.labelColor, .underlineStyle: NSUnderlineStyle.single.rawValue]
        field.setAccessibilityLabel("朋友看到的名字")
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.verticalScrollElasticity = .none
        scroll.horizontalScrollElasticity = .none
        scroll.documentView = field
        update(field)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        if let field = scroll.documentView as? ChatTextView { update(field) }
    }

    private func update(_ field: ChatTextView) {
        field.onChange = { text = $0 }
        field.onSend = { _ in submit() }
        field.onEscape = cancel
    }
}

private struct ChatInput: NSViewRepresentable {
    let draft: ChatDraft
    let send: (String) -> Void
    let close: (() -> Void)?

    func makeNSView(context: Context) -> NSScrollView {
        let text = ChatTextView.make()
        text.string = draft.text
        text.setSelectedRange(NSRange(location: text.string.utf16.count, length: 0))
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.verticalScrollElasticity = .none
        scroll.horizontalScrollElasticity = .none
        scroll.appearance = NSAppearance(named: .darkAqua)
        scroll.documentView = text
        update(text)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        if let text = scroll.documentView as? ChatTextView { update(text) }
    }

    private func update(_ text: ChatTextView) {
        text.onChange = { [draft] in draft.text = $0 }
        text.onSend = send
        text.onClose = close
    }

    static func dismantleNSView(_ scroll: NSScrollView, coordinator: ()) {
        guard let text = scroll.documentView as? ChatTextView else { return }
        text.onClose = nil
        // Hand the keys back to the player.
        if text.window?.firstResponder === text { text.window?.makeFirstResponder(nil) }
    }
}

/// A one-line text view. An `NSText`, so no player shortcut fires while it has the keys. Return and escape are decided
/// in `doCommand(by:)`, after the input method had its turn.
final class ChatTextView: NSTextView {
    static let limit = 500

    var onChange: ((String) -> Void)?
    var onSend: ((String) -> Void)?
    var onClose: (() -> Void)?
    /// Escape in a field that stays open. Unlike `onClose` it is not called when the focus is lost.
    var onEscape: (() -> Void)?
    /// A name field: return hands the text over and leaves it there, empty or not.
    var keepsText = false
    /// The key press being handled, if any. Replaced by tests.
    var currentKey: () -> (time: TimeInterval, isRepeat: Bool)? = {
        guard let event = NSApp?.currentEvent, event.type == .keyDown else { return nil }
        return (event.timestamp, event.isARepeat)
    }
    private var composedBeforeKey = false
    private var committingKey: TimeInterval?

    static func make() -> ChatTextView {
        let text = ChatTextView(frame: NSRect(x: 0, y: 0, width: 200, height: 18))
        let color = NSColor(srgbRed: 0xF5 / 255, green: 0xF5 / 255, blue: 0xF7 / 255, alpha: 1)
        text.font = .systemFont(ofSize: 13.5)
        text.textColor = color
        text.insertionPointColor = color
        text.markedTextAttributes = [.foregroundColor: color, .underlineStyle: NSUnderlineStyle.single.rawValue]
        text.drawsBackground = false
        text.isRichText = false
        text.importsGraphics = false
        text.allowsUndo = true
        text.isHorizontallyResizable = true
        text.isVerticallyResizable = false
        text.autoresizingMask = .width
        text.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: 18)
        text.textContainer?.widthTracksTextView = false
        text.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        text.textContainer?.lineFragmentPadding = 3
        text.setAccessibilityLabel("说点什么")
        return text
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.window?.makeFirstResponder(self)
        }
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        // Something else took the keys: an open-looking field must not stay behind.
        if resigned, window != nil, onClose != nil {
            DispatchQueue.main.async { [weak self] in
                guard let self, self.window != nil, self.window?.firstResponder !== self else { return }
                self.onClose?()
            }
        }
        return resigned
    }

    override func keyDown(with event: NSEvent) {
        handlingKey { super.keyDown(with: event) }
    }

    /// An input method may commit and then let the same press through as a command, so note how the press began.
    func handlingKey(_ body: () -> Void) {
        let before = composedBeforeKey
        composedBeforeKey = before || hasMarkedText()
        defer { composedBeforeKey = before }
        body()
    }

    override func insertText(_ string: Any, replacementRange: NSRange) {
        noteCommit()
        super.insertText(string, replacementRange: replacementRange)
    }

    override func unmarkText() {
        noteCommit()
        super.unmarkText()
    }

    private func noteCommit() {
        if hasMarkedText() { committingKey = currentKey()?.time }
    }

    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        onChange?(self.string)
    }

    override func doCommand(by selector: Selector) {
        let key = currentKey()
        let isComposing = composedBeforeKey || hasMarkedText() || key.map { $0.time == committingKey } == true
        switch selector {
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)),
             #selector(NSResponder.insertLineBreak(_:)):
            // A held return must not close what it just opened, or send twice.
            if !isComposing, key?.isRepeat != true { submit() }
        case #selector(NSResponder.cancelOperation(_:)), #selector(NSTextView.complete(_:)):
            guard !isComposing else { return }
            if onClose != nil {
                close()
            } else if let onEscape {
                onEscape()
            } else {
                nextResponder?.tryToPerform(#selector(NSResponder.cancelOperation(_:)), with: nil)
            }
        case #selector(NSResponder.insertTab(_:)), #selector(NSResponder.insertBacktab(_:)):
            break
        default:
            super.doCommand(by: selector)
        }
    }

    private func submit() {
        if keepsText {
            onSend?(string)
            return
        }
        if !string.allSatisfy(\.isWhitespace) {
            onSend?(string)
            string = ""
            undoManager?.removeAllActions()
            onChange?("")
        }
        close()
    }

    private func close() {
        guard let onClose else { return }
        window?.makeFirstResponder(nil)
        onClose()
    }

    override func didChangeText() {
        super.didChangeText()
        if !hasMarkedText() {
            let line = Self.oneLine(string)
            if line != string {
                let caret = min(selectedRange().location, line.utf16.count)
                string = line
                setSelectedRange(NSRange(location: caret, length: 0))
                undoManager?.removeAllActions()
            }
        }
        onChange?(string)
    }

    /// Line breaks become spaces; at most `limit` characters as the room counts them.
    static func oneLine(_ text: String) -> String {
        var line = text
        if line.contains(where: \.isNewline) {
            line = line.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).joined(separator: " ")
        }
        guard line.unicodeScalars.count > limit else { return line }
        var count = 0
        var end = line.startIndex
        for index in line.indices {
            count += line[index].unicodeScalars.count
            if count > limit { break }
            end = line.index(after: index)
        }
        return String(line[..<end])
    }
}
