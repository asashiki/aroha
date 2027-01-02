import AppKit
import SwiftUI
import ArohaCore
import ArohaDesign
import ArohaPlayer
import ArohaPluginSDK
import ArohaTogether

/// The button on the control bar.
struct TogetherControl: View {
    @State private var hovering = false

    var body: some View {
        @Bindable var room = TogetherRoom.shared
        Button { room.isPanelOpen.toggle() } label: {
            PlayerControlLabel("一起看") { TogetherControlIcon(isLit: room.isInRoom, isHovering: hovering) }
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("一起看")
        .accessibilityLabel("一起看")
        .popover(isPresented: $room.isPanelOpen, arrowEdge: .top) {
            TogetherPanel().togetherGlass(cornerRadius: Radius.panel)
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("aroha.player.dismissIdlePopovers"))) { _ in
            room.isPanelOpen = false
        }
        .onChange(of: room.isPanelOpen) { _, open in PlayerModel.shared.holdControls("aroha.together.panel", open) }
        .onDisappear {
            room.isPanelOpen = false
            PlayerModel.shared.holdControls("aroha.together.panel", false)
        }
    }
}

struct TogetherControlIcon: View {
    let isLit: Bool
    var isHovering = false

    var body: some View {
        Image(systemName: "person.2.fill")
            .font(.system(size: FontSize.heading, weight: .medium))
            .foregroundStyle(TogetherLook.ink.opacity(isLit ? 1 : 0.9))
            .frame(width: 28, height: 28)
            .background(Theme.Panel.ink.opacity(isLit ? 0.16 : isHovering ? 0.10 : 0),
                        in: RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous))
            .contentShape(Rectangle())
    }
}

extension View {
    /// The frosted panel behind the content. Put around it, the panel's shadow is cast by every word as well.
    func togetherGlass(cornerRadius: CGFloat) -> some View {
        environment(\.colorScheme, .dark).background { Color.clear.frostedPanel(cornerRadius: cornerRadius) }
    }
}

enum TogetherLook {
    /// Text and icons on the dark glass.
    static let ink = Theme.Panel.text
}

/// The full-width button of the panel, the join window and the cards.
struct TogetherWideButton: View {
    let title: String
    var symbol: String?
    var isPrimary = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                if let symbol { Image(systemName: symbol) }
                Text(title)
            }
            .font(.system(size: FontSize.text, weight: .semibold))
            .foregroundStyle(isPrimary ? Theme.onPrimary : Theme.onBackground)
            .frame(maxWidth: .infinity)
            .frame(height: 36)
            .background(isPrimary ? Theme.primary : Theme.primary.opacity(0.1),
                        in: RoundedRectangle(cornerRadius: Radius.small, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}

/// "朋友看到的名字" and the field below it.
struct TogetherNameInput: View {
    @Binding var text: String
    var submit: () -> Void = {}
    /// Return presses a button and escape closes the window: both are taken only after the input method is done.
    var joins = false
    var cancel: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("朋友看到的名字").font(.system(size: FontSize.footnote, weight: .medium)).foregroundStyle(Theme.secondaryText)
            Group {
                if joins {
                    TogetherReturnField(text: $text, submit: submit, cancel: cancel).frame(height: 18)
                } else {
                    TextField("名字", text: $text)
                        .textFieldStyle(.plain)
                        .font(.system(size: FontSize.text))
                        .foregroundStyle(Theme.onBackground)
                        .accessibilityLabel("朋友看到的名字")
                        .onSubmit(submit)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(Theme.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: Radius.tile, style: .continuous))
        }
    }

    /// nil when there is nothing to save.
    static func changed(_ draft: String?, from name: String) -> String? {
        guard let typed = draft?.trimmingCharacters(in: .whitespacesAndNewlines), !typed.isEmpty, typed != name else { return nil }
        return typed
    }
}

/// A friend's volume, 0...2, with 100 % in the middle of the track.
enum TogetherVolumeScale {
    static func volume(at fraction: Double) -> Double {
        let volume = (min(max(fraction, 0), 1) * 200).rounded() / 100
        // Sticks to 100 %, so that it can be found again by hand.
        return abs(volume - 1) <= 0.05 ? 1 : volume
    }

    static func fraction(of volume: Double) -> Double { min(max(volume / 2, 0), 1) }
}

struct TogetherVolumeSlider: View {
    let name: String
    let volume: Double
    let set: (Double) -> Void
    /// The slider's own value while dragging: what comes back from voice must not move the fill.
    @State private var dragged: Double?

    private static let width: CGFloat = 84

    var body: some View {
        let shown = dragged ?? volume
        let percent = Int((shown * 100).rounded())
        ZStack(alignment: .leading) {
            Capsule().fill(TogetherLook.ink.opacity(0.2)).frame(height: 3)
            Capsule().fill(TogetherLook.ink).frame(width: Self.width * TogetherVolumeScale.fraction(of: shown), height: 3)
            // 100 %
            Capsule().fill(TogetherLook.ink.opacity(0.55)).frame(width: 2, height: 9).offset(x: Self.width / 2 - 1)
        }
        .frame(width: Self.width, height: 20)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { drag in
                let value = Self.isDoubleClick ? 1 : TogetherVolumeScale.volume(at: drag.location.x / Self.width)
                dragged = value
                set(value)
            }
            .onEnded { _ in dragged = nil })
        .help("\(percent)%")
        .accessibilityElement()
        .accessibilityLabel("\(name)的音量")
        .accessibilityValue("\(percent)%")
        .accessibilityAdjustableAction { direction in
            set(min(max(volume + (direction == .increment ? 0.1 : -0.1), 0), 2))
        }
    }

    private static var isDoubleClick: Bool {
        guard let event = NSApp.currentEvent, [.leftMouseDown, .leftMouseDragged, .leftMouseUp].contains(event.type) else { return false }
        return event.clickCount >= 2
    }
}

/// How far my own picture was moved against the friends'.
enum TogetherShiftWords {
    /// `offset` as in `TogetherRoom.shift`: positive means my picture is further into the film, so I see a scene first.
    static func label(_ offset: Double) -> String {
        let tenths = Int((offset * 10).rounded())
        guard tenths != 0 else { return "没有调" }
        return String(format: "%@ %.1f 秒", tenths > 0 ? "早" : "晚", Double(abs(tenths)) / 10)
    }
}

struct TogetherShiftRow: View {
    let offset: Double
    var shift: (Double) -> Void = { _ in }
    var reset: () -> Void = {}

    var body: some View {
        HStack(spacing: 6) {
            Text("我这边").font(.system(size: FontSize.body, weight: .medium))
            Spacer(minLength: 0)
            step("minus", "画面晚 0.1 秒", -0.1)
            Text(TogetherShiftWords.label(offset)).font(.system(size: FontSize.body, weight: .medium)).monospacedDigit().frame(width: 70)
            step("plus", "画面早 0.1 秒", 0.1)
            Button(action: reset) {
                Text("还原").font(.system(size: FontSize.body, weight: .medium)).padding(.leading, 8).frame(height: 24).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(Int((offset * 10).rounded()) == 0 ? 0.35 : 0.8)
            .accessibilityLabel("还原")
        }
        .foregroundStyle(TogetherLook.ink)
    }

    private func step(_ symbol: String, _ label: String, _ seconds: Double) -> some View {
        Button { shift(seconds) } label: {
            Image(systemName: symbol)
                .font(.system(size: FontSize.caption, weight: .semibold))
                .frame(width: 24, height: 24)
                .background(Theme.Panel.ink.opacity(0.12), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .buttonRepeatBehavior(.enabled)
        .help(label)
        .accessibilityLabel(label)
    }
}

/// What the panel can ask for.
struct TogetherPanelActions {
    var rename: (String) -> Void = { _ in }
    var copy: () -> Void = {}
    var leave: () -> Void = {}
    var setVolume: (Double, Int) -> Void = { _, _ in }
    var shift: (Double) -> Void = { _ in }
    var resetShift: () -> Void = {}
}

/// The panel from plain values.
struct TogetherPanelContent: View {
    let isInRoom: Bool
    let people: [TogetherPerson]
    /// The name to be confirmed; only until a room was made or joined once.
    let needsName: Bool
    let name: String
    let copied: Bool
    let offset: Double
    let actions: TogetherPanelActions
    @State private var draft: String?
    @State private var editsName: Bool
    @State private var adjusts: Bool
    @FocusState private var nameFocused: Bool

    init(isInRoom: Bool, people: [TogetherPerson] = [], needsName: Bool = false, name: String = "", copied: Bool = false,
         offset: Double = 0, editsName: Bool = false, adjusts: Bool = false, actions: TogetherPanelActions = .init()) {
        self.isInRoom = isInRoom
        self.people = people
        self.needsName = needsName
        self.name = name
        self.copied = copied
        self.offset = offset
        self.actions = actions
        _editsName = State(initialValue: editsName)
        _adjusts = State(initialValue: adjusts)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(isInRoom && !people.isEmpty ? "一起看 · \(people.count) 人" : "一起看")
                .font(.system(size: FontSize.subtitle, weight: .semibold))
            if isInRoom { room } else { invitation }
        }
        .foregroundStyle(TogetherLook.ink)
        .padding(20)
        .frame(width: 320, alignment: .leading)
        .environment(\.colorScheme, .dark)
        .onDisappear(perform: saveName)
    }

    @ViewBuilder private var invitation: some View {
        Text("把链接发给朋友，点开就能一起看。最多 4 人，朋友那边也要有这一集。")
            .font(.system(size: FontSize.text))
            .lineSpacing(3)
            .foregroundStyle(TogetherLook.ink.opacity(0.68))
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 8)
        if needsName { nameInput.padding(.top, 14) }
        copyButton.padding(.top, needsName ? 12 : 18)
    }

    @ViewBuilder private var room: some View {
        if people.isEmpty {
            Text("正在连接…").font(.system(size: FontSize.text)).foregroundStyle(TogetherLook.ink.opacity(0.6)).padding(.top, 12)
        } else {
            VStack(spacing: 16) {
                ForEach(people) { row($0) }
            }
            .padding(.top, 18)
        }
        if people.count < TogetherRoom.limit {
            if needsName { nameInput.padding(.top, 18) }
            copyButton.padding(.top, needsName ? 12 : 22)
        }
        Button(action: actions.leave) {
            Text("离开").font(.system(size: FontSize.text, weight: .medium)).foregroundStyle(TogetherLook.ink.opacity(0.6))
                .frame(maxWidth: .infinity).frame(height: 24).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("离开")
        .padding(.top, 9)
        Button { adjusts.toggle() } label: {
            Text("和朋友对不上？").font(.system(size: FontSize.caption)).foregroundStyle(TogetherLook.ink.opacity(0.45))
                .frame(maxWidth: .infinity).frame(height: 20).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("和朋友对不上？")
        .padding(.top, 6)
        if adjusts {
            TogetherShiftRow(offset: offset, shift: actions.shift, reset: actions.resetShift).padding(.top, 8)
        }
    }

    private var nameInput: some View {
        TogetherNameInput(text: nameText, submit: saveName)
    }

    private var nameText: Binding<String> { Binding(get: { draft ?? name }, set: { draft = $0 }) }

    private var copyButton: some View {
        TogetherWideButton(title: copied ? "已复制" : "复制邀请链接", symbol: copied ? "checkmark" : "link") {
            saveName()
            actions.copy()
        }
    }

    private func saveName() {
        if let typed = TogetherNameInput.changed(draft, from: name) { actions.rename(typed) }
    }

    private func row(_ person: TogetherPerson) -> some View {
        HStack(spacing: 12) {
            person.face(size: 30)
            if person.isMe, editsName {
                TextField("名字", text: nameText)
                    .textFieldStyle(.plain)
                    .font(.system(size: FontSize.row, weight: .medium))
                    .padding(.horizontal, 8)
                    .frame(height: 28)
                    .background(Theme.Panel.fill, in: RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous))
                    .focused($nameFocused)
                    .onSubmit(endEditing)
                    .onChange(of: nameFocused) { if !nameFocused { endEditing() } }
                    .onAppear { nameFocused = true }
                    .accessibilityLabel("朋友看到的名字")
            } else if person.isMe {
                Button { editsName = true } label: {
                    Text("我").font(.system(size: FontSize.row, weight: .medium)).frame(height: 28).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("改名字")
                .accessibilityLabel("改名字")
            } else {
                Text(person.displayName).font(.system(size: FontSize.row, weight: .medium)).lineLimit(1)
            }
            if person.hasNoCopy { hint("没有这一集") }
            Spacer(minLength: 0)
            if person.isMe {
                Image(systemName: person.isMuted ? "mic.slash.fill" : "mic.fill")
                    .font(.system(size: FontSize.body))
                    .foregroundStyle(TogetherLook.ink.opacity(person.isMuted ? 0.45 : 0.85))
                    .accessibilityLabel(person.isMuted ? "已闭麦" : "麦克风开着")
            } else if person.link == .unreachable {
                hint("语音连不上")
            } else if person.link == .connected {
                Image(systemName: "speaker.wave.2.fill").font(.system(size: FontSize.tag))
                    .foregroundStyle(TogetherLook.ink.opacity(0.6)).accessibilityHidden(true)
                TogetherVolumeSlider(name: person.displayName, volume: person.volume) { actions.setVolume($0, person.seat) }
            }
        }
        .frame(height: 30)
    }

    private func hint(_ text: String) -> some View {
        Text(text).font(.system(size: FontSize.footnote)).foregroundStyle(TogetherLook.ink.opacity(0.5)).lineLimit(1).fixedSize()
    }

    private func endEditing() {
        saveName()
        editsName = false
    }
}

/// Inviting, and who is here.
struct TogetherPanel: View {
    @State private var copies = 0
    @State private var copied = false

    var body: some View {
        let room = TogetherRoom.shared
        // The name lives in the module's settings.
        let _ = PluginHost.shared.settingsVersion
        let party = room.party
        TogetherPanelContent(
            isInRoom: party != nil,
            people: TogetherPerson.all(in: room),
            needsName: room.needsName,
            name: room.name,
            copied: copied,
            offset: party?.offset ?? 0,
            actions: TogetherPanelActions(
                rename: { room.name = $0 },
                copy: {
                    room.copyInvitation()
                    copied = true
                    copies += 1
                },
                leave: { room.leave() },
                setVolume: { room.voice?.setVolume($0, for: $1) },
                shift: { room.shift(by: $0) },
                resetShift: { room.resetShift() }))
            .task(id: copies) {
                guard copied else { return }
                try? await Task.sleep(for: .seconds(2))
                if !Task.isCancelled { copied = false }
            }
    }
}
