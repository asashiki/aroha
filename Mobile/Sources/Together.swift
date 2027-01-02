import ArohaCore
import ArohaDesign
import ArohaPages
import ArohaPlayer
import ArohaPluginSDK
import ArohaTogether
import SwiftUI

/// 一起看: a room in which everyone sees the same moment of the same episode, writes and talks.
final class TogetherModule: BuiltinPlugin {
    static let manifest = PluginManifest(
        id: TogetherRoom.pluginID, name: "一起看", summary: "和朋友同步看同一集，可以连麦和打字", symbol: "person.2",
        tint: "#7A91F2", enabledByDefault: false, category: "社交")

    init() {}

    func activate(_ context: PluginContext) async {}
    func deactivate() { TogetherRoom.shared.leave() }

    /// Hands the link to whatever the friends are reached by. The first one makes the room.
    static func invite() {
        let host = PluginHost.shared
        if !host.isEnabled(TogetherRoom.pluginID) { host.setEnabled(TogetherRoom.pluginID, true) }
        guard let url = TogetherRoom.shared.invite(),
              let window = UIApplication.shared.connectedScenes.lazy.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first,
              var top = window.rootViewController else { return }
        while let next = top.presentedViewController { top = next }
        let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        sheet.popoverPresentationController?.sourceView = top.view
        sheet.popoverPresentationController?.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 1, height: 1)
        sheet.popoverPresentationController?.permittedArrowDirections = []
        top.present(sheet, animated: true)
    }
}

// MARK: - Pieces

private struct Faces: View {
    let people: [TogetherPerson]

    var body: some View {
        if people.isEmpty {
            Glyph(.together, size: 22).foregroundStyle(Theme.Panel.text)
        } else {
            // The earlier face lies on top: its badge is where the next one begins.
            HStack(spacing: -6) { ForEach(Array(people.enumerated()), id: \.element.id) { $0.element.face(size: 27).zIndex(-Double($0.offset)) } }
                .accessibilityElement(children: .ignore).accessibilityLabel("一起看，\(people.count) 人")
        }
    }
}

/// Filled while the others can hear me, crossed out while they can't.
private struct MicrophoneButton: View {
    var body: some View {
        if let voice = TogetherRoom.shared.voice {
            let state = voice.microphone, isOn = state == .on
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                voice.toggleMicrophone()
            } label: {
                Image(systemName: state.symbol).font(.system(size: 16, weight: .medium))
                    .foregroundStyle(isOn ? Theme.Panel.onText : Theme.Panel.text)
                    .frame(width: 34, height: 34).background(Theme.Panel.text.opacity(isOn ? 1 : 0), in: Circle())
                    .overlay(alignment: .bottomTrailing) {
                        if state.hasProblem {
                            Image(systemName: "exclamationmark.circle.fill").font(.system(size: 13, weight: .bold))
                                .foregroundStyle(Theme.Panel.shade, Theme.warning)
                        }
                    }
                    .frame(width: 42, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(PressStyle(scale: 0.88)).accessibilityLabel(state.label)
            .animation(Motion.selection, value: state)
        }
    }
}

private struct ChatButton: View {
    let open: () -> Void

    var body: some View {
        let hasUnread = TogetherRoom.shared.hasUnread
        Button(action: open) {
            Glyph(.chat, size: 22).foregroundStyle(Theme.Panel.text)
                .overlay(alignment: .topTrailing) { if hasUnread { Circle().fill(Theme.error).frame(width: 8, height: 8).offset(x: 2, y: -1) } }
                .frame(width: 42, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(scale: 0.88)).accessibilityLabel(hasUnread ? "聊天，有新消息" : "聊天")
    }
}

/// What belongs to the microphone: whether it's headphones that it might hear, or why it stays silent.
private struct MicrophoneCard: View {
    var body: some View {
        if let voice = TogetherRoom.shared.voice {
            if let output = voice.asksAboutOutput {
                card {
                    Text("“\(output.name)”是耳机吗？")
                    choice("是") { voice.answerOutput(isHeadphones: true) }
                    choice("不是") { voice.answerOutput(isHeadphones: false) }
                }
            } else if voice.microphone == .denied {
                card {
                    Text("在系统设置里允许 Aroha 使用麦克风")
                    choice("打开设置") { if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) } }
                    close(voice)
                }
            } else if voice.microphone == .failed {
                card {
                    Text("麦克风打不开，再点一次试试")
                    close(voice)
                }
            }
        }
    }

    private func card(@ViewBuilder _ content: () -> some View) -> some View {
        HStack(spacing: 8, content: content)
            .font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.Panel.text).lineLimit(2)
            .padding(.leading, 14).padding(.trailing, 8).padding(.vertical, 6).frame(minHeight: 46)
            .glass(RoundedRectangle(cornerRadius: 22, style: .continuous), cover: 0.5)
    }

    private func choice(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).fixedSize().padding(.horizontal, 12).frame(height: 32).background(Theme.Panel.ink.opacity(0.18), in: Capsule()).contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func close(_ voice: TogetherVoice) -> some View {
        Button { voice.dismissProblem() } label: { Glyph(.close, size: 16).frame(width: 32, height: 32).contentShape(Rectangle()) }
            .buttonStyle(.plain).accessibilityLabel("关闭")
    }
}

/// The button a card is about, and the quiet one beside it.
private struct WideButton: View {
    let title: String
    var isPrimary = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 15, weight: isPrimary ? .semibold : .medium))
                .foregroundStyle(isPrimary ? Theme.Panel.onText : Theme.Panel.text.opacity(0.76))
                .frame(maxWidth: .infinity).frame(height: 46)
                .background(Theme.Panel.text.opacity(isPrimary ? 1 : 0), in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(scale: 0.97))
    }
}

/// Saved when the keyboard goes, never half typed or wrong.
private struct FieldRow: View {
    let title: String
    let placeholder: String
    let value: String
    var mistake: (String) -> String? = { _ in nil }
    let save: (String) -> Void
    @State private var draft: String?
    @FocusState private var isFocused: Bool
    @Environment(\.hasLowRows) private var isLow

    var body: some View {
        let text = draft ?? value
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 12) {
                Text(title).fixedSize()
                TextField(placeholder, text: Binding(get: { text }, set: { draft = $0 }))
                    .multilineTextAlignment(.trailing).submitLabel(.done).autocorrectionDisabled().textInputAutocapitalization(.never)
                    .focused($isFocused).accessibilityLabel(title)
            }
            .font(.system(size: isLow ? 15 : 16)).foregroundStyle(Theme.Panel.text)
            if let mistake = mistake(text) { Text(mistake).font(.system(size: 12)).foregroundStyle(Theme.warning) }
        }
        .padding(.horizontal, isLow ? 12 : 14).padding(.vertical, 6).frame(minHeight: isLow ? 46 : 52)
        .contentShape(Rectangle()).onTapGesture { isFocused = true }
        .onChange(of: isFocused) { if !isFocused { commit() } }
        .onDisappear(perform: commit)
    }

    private func commit() {
        guard let typed = draft?.trimmingCharacters(in: .whitespacesAndNewlines), mistake(typed) == nil else { return }
        if typed != value { save(typed) }
        draft = nil
    }
}

private struct NameRow: View {
    var body: some View {
        // The name lives in the module's settings.
        let _ = PluginHost.shared.settingsVersion
        // An empty name is not saved; the old one stays.
        FieldRow(title: "朋友看到的名字", placeholder: "名字", value: TogetherRoom.shared.name) { if !$0.isEmpty { TogetherRoom.shared.name = $0 } }
    }
}

// MARK: - Options

/// Inviting, who is here, and how they are heard.
struct TogetherOptions: View {
    let isInPlayer: Bool
    @State private var ducking = TogetherVoice.ducking
    @State private var outputs = TogetherVoice.outputs
    @Environment(\.hasLowRows) private var isLow
    private var room: TogetherRoom { .shared }

    var body: some View {
        let _ = PluginHost.shared.settingsVersion
        VStack(alignment: .leading, spacing: 12) {
            if let party = room.party { inside(party) } else { outside }
            sound
            if !room.isInRoom {
                OptionBox {
                    FieldRow(title: "服务器", placeholder: WatchInvite.defaultHost, value: room.server,
                             mistake: { TogetherServerAddress.isValid($0) ? nil : "地址写错了，比如 nas.example.com:8080" }) { room.server = $0 }
                }
            }
            Text("连麦时，朋友能看到你的 IP 地址。").font(.system(size: 12)).foregroundStyle(Theme.tertiaryText).padding(.horizontal, 6)
            if room.isInRoom { WideButton(title: "离开房间", isPrimary: false) { room.leave() } }
        }
    }

    @ViewBuilder private var outside: some View {
        Text("把链接发给朋友，点开就能一起看。最多 \(TogetherRoom.limit) 人，朋友那边也要有这一集。")
            .font(.system(size: 14)).foregroundStyle(Theme.secondaryText).padding(.horizontal, 6)
        OptionBox {
            if !isInPlayer {
                OptionToggle(title: "开启", isOn: Binding(get: { PhoneModules.shared.isOn(.together) }, set: { Shell.shared.set(.together, on: $0) }))
                OptionLine()
            }
            NameRow()
        }
        if isInPlayer { WideButton(title: "邀请朋友") { TogetherModule.invite() } }
    }

    @ViewBuilder private func inside(_ party: WatchParty) -> some View {
        let people = TogetherPerson.all(in: room)
        OptionBox {
            if people.isEmpty {
                Text("正在连接…").font(.system(size: 15)).foregroundStyle(Theme.secondaryText).frame(maxWidth: .infinity).frame(height: 46)
            }
            ForEach(people) { person in
                if person.id != people.first?.id { OptionLine() }
                row(person)
            }
        }
        if people.count < TogetherRoom.limit { WideButton(title: "邀请朋友") { TogetherModule.invite() } }
        if !isInPlayer {
            OptionBox {
                OptionButton(title: "聊天", leads: true) {
                    Shell.shared.close()
                    room.isChatOpen = true
                }
            }
        }
        OptionBox { shift(party.offset) }
    }

    private func row(_ person: TogetherPerson) -> some View {
        HStack(spacing: 10) {
            person.face(size: 28)
            Text(person.isMe ? "\(person.name)（我）" : person.displayName).font(.system(size: isLow ? 15 : 16, weight: .medium)).foregroundStyle(Theme.Panel.text).lineLimit(1)
            Spacer(minLength: 4)
            if let hint = hint(person) {
                Text(hint).font(.system(size: 12)).foregroundStyle(Theme.tertiaryText).fixedSize()
            } else if person.link == .connected {
                Image(systemName: "speaker.wave.2.fill").font(.system(size: 11)).foregroundStyle(Theme.tertiaryText).accessibilityHidden(true)
                ArohaSlider(value: Binding(get: { person.volume }, set: { room.voice?.setVolume($0, for: person.seat) }), in: 0...2, step: 0.05)
                    .frame(width: 92).accessibilityLabel("\(person.displayName)的音量")
            }
        }
        .padding(.horizontal, isLow ? 12 : 14).frame(height: isLow ? 46 : 52)
    }

    private func hint(_ person: TogetherPerson) -> String? {
        if person.isAway { return "正在重连…" }
        if person.hasNoCopy { return "没有这一集" }
        if person.isMe { return person.isMuted ? "已闭麦" : "麦克风开着" }
        return person.link == .unreachable ? "语音连不上" : nil
    }

    private func shift(_ offset: Double) -> some View {
        let isShifted = Int((offset * 10).rounded()) != 0
        return HStack(spacing: 8) {
            OptionTitle(title: "和朋友对不上？", note: isShifted ? "我的画面\(TogetherShiftWords.label(offset))" : "现在是同步的")
            if isShifted {
                Button("还原") { room.resetShift() }.font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.Panel.text.opacity(0.76)).buttonStyle(.plain).fixedSize()
            }
            step("minus", "画面晚 0.1 秒", -0.1)
            step("plus", "画面早 0.1 秒", 0.1)
        }
        .padding(.leading, isLow ? 12 : 14).padding(.trailing, 8).frame(height: 56)
    }

    private func step(_ symbol: String, _ label: String, _ seconds: Double) -> some View {
        Button { room.shift(by: seconds) } label: {
            Image(systemName: symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.Panel.text)
                .frame(width: 36, height: 36).background(Theme.Panel.ink.opacity(0.12), in: Circle()).contentShape(Circle())
        }
        .buttonStyle(.plain).buttonRepeatBehavior(.enabled).accessibilityLabel(label)
    }

    private var sound: some View {
        OptionBox {
            OptionPick(title: "朋友说话时压低影片", choices: [(TogetherVoice.Ducking.off, "关"), (.light, "轻"), (.strong, "强")],
                       chosen: Binding(get: { ducking }, set: { ducking = $0; TogetherVoice.ducking = $0 }))
            ForEach(outputs) { output in
                OptionLine()
                OptionPick(title: output.name, choices: [(true, "耳机"), (false, "音箱")], chosen: Binding(get: { output.isHeadphones }, set: {
                    TogetherVoice.setOutput(output.id, isHeadphones: $0)
                    outputs = TogetherVoice.outputs
                }))
            }
        }
    }
}

// MARK: - The conversation

/// What was said and what happened, and the field below it. It fills what it gets.
struct TogetherTalk: View {
    private struct Extent: Equatable { let content: Double, space: Double, isAtEnd: Bool }

    private var room: TogetherRoom { .shared }
    @Bindable private var draft = ChatDraft.shared
    @FocusState private var isTyping: Bool
    /// Until the viewer goes back to what was said earlier.
    @State private var follows = true
    @State private var extent = Extent(content: 0, space: 0, isAtEnd: true)

    var body: some View {
        let lines = TogetherLine.all(in: room)
        VStack(spacing: 0) {
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(spacing: 0) {
                        LazyVStack(spacing: 0) { ForEach(lines) { line($0) } }
                        Color.clear.frame(height: 8).id(Self.end)
                    }
                    .padding(.horizontal, 12)
                    .onGeometryChange(for: Extent.self) { space in
                        let seen = space.bounds(of: .scrollView) ?? .zero
                        return Extent(content: space.size.height, space: seen.height, isAtEnd: seen.maxY >= space.size.height - 24)
                    } action: { new in
                        // Only the finger leads away from the end, not a new line or the keyboard.
                        if extent.content == new.content, extent.space == new.space { follows = new.isAtEnd } else if follows { scroll.scrollTo(Self.end, anchor: .bottom) }
                        extent = new
                    }
                }
                .defaultScrollAnchor(.bottom).scrollIndicators(.hidden).scrollDismissesKeyboard(.interactively)
                .onChange(of: lines.last?.id) {
                    room.see()
                    if case .said(let row) = lines.last, row.isMine { scroll.scrollTo(Self.end, anchor: .bottom) }
                }
            }
            .overlay {
                if lines.isEmpty { Text("还没有人说话").font(.system(size: 14)).foregroundStyle(Theme.tertiaryText).allowsHitTesting(false) }
            }
            field
        }
        .onAppear { room.see() }
    }

    private static let end = "end"

    @ViewBuilder private func line(_ line: TogetherLine) -> some View {
        switch line {
        case .event(let event):
            Text(event.text).font(.system(size: 12)).foregroundStyle(Theme.tertiaryText).multilineTextAlignment(.center)
                .frame(maxWidth: .infinity).padding(.top, 10).padding(.bottom, 2)
        case .said(let row):
            HStack(alignment: .bottom, spacing: 8) {
                if row.isMine { Spacer(minLength: 40) } else if row.showsFace {
                    TogetherFace(name: row.name, isMe: false, seat: row.seat, size: 26)
                } else {
                    Color.clear.frame(width: 26, height: 1)
                }
                Text(verbatim: row.text).font(.system(size: 15)).foregroundStyle(row.isMine ? Theme.Panel.onText : Theme.Panel.text)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(row.isMine ? AnyShapeStyle(Theme.Panel.text) : AnyShapeStyle(Theme.Panel.ink.opacity(0.12)), in: RoundedRectangle(cornerRadius: 17, style: .continuous))
                if !row.isMine { Spacer(minLength: 40) }
            }
            .padding(.top, row.showsFace ? 8 : 3).opacity(row.isSent ? 1 : 0.55)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(row.isMine ? "我" : row.name.isEmpty ? "朋友" : row.name)：\(row.text)")
        }
    }

    private var field: some View {
        HStack(spacing: 8) {
            TextField("说点什么", text: $draft.text).font(.system(size: 16)).foregroundStyle(Theme.Panel.text)
                .submitLabel(.send).focused($isTyping).onSubmit {
                    send()
                    isTyping = true
                }
                .padding(.horizontal, 14).frame(height: 42).background(Theme.Panel.ink.opacity(0.12), in: Capsule())
            let isEmpty = draft.text.allSatisfy(\.isWhitespace)
            Button(action: send) {
                Glyph(.send, size: 20).foregroundStyle(Theme.Panel.onText).frame(width: 42, height: 42).background(Theme.Panel.text, in: Circle()).contentShape(Circle())
            }
            .buttonStyle(PressStyle(scale: 0.9)).accessibilityLabel("发送").disabled(isEmpty).opacity(isEmpty ? 0.4 : 1)
        }
        .padding(.horizontal, 12).padding(.top, 4).padding(.bottom, 12)
    }

    private func send() {
        guard !draft.text.allSatisfy(\.isWhitespace) else { return }
        room.party?.send(chat: draft.text)
        draft.text = ""
    }
}

// MARK: - Over the film

/// Who is here, the conversation and the microphone, in the player's upper row.
struct TogetherCaps: View {
    let chrome: PlayerChrome
    /// There is only room for what has to be seen at any time.
    var isShort = false

    var body: some View {
        let room = TogetherRoom.shared
        if room.isInRoom {
            HStack(spacing: 0) {
                if !isShort {
                    Button { chrome.toggle(.module(.together)) } label: { Faces(people: TogetherPerson.all(in: room)).padding(.horizontal, 8).frame(height: 44).contentShape(Rectangle()) }
                        .buttonStyle(PressStyle(scale: 0.94))
                    ChatButton { chrome.toggle(.chat) }
                }
                MicrophoneButton()
            }
            .caps()
        }
    }
}

/// What friends write and do, what the room waits for, and who talks while the controls are gone.
struct TogetherFilm: View {
    let chrome: PlayerChrome
    let isShown: Bool
    let edge: Double
    /// What the options leave of the width.
    let width: Double
    /// Below the title, and the second row that a narrow window has.
    let top: Double

    var body: some View {
        let room = TogetherRoom.shared
        if let party = room.party {
            ZStack {
                waiting(party)
                NewLines().frame(maxWidth: max(width * 0.5, 220), alignment: .leading)
                    .padding(.leading, edge).padding(.top, isShown ? 64 : 16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .opacity(chrome.panel == .chat || chrome.scrub != nil ? 0 : 1).allowsHitTesting(false)
                VStack(alignment: .trailing, spacing: 10) {
                    if isShown { MicrophoneCard() } else {
                        HStack(spacing: 10) { ForEach(TogetherPerson.shown(TogetherPerson.all(in: room), controlsVisible: false)) { $0.face(size: 27) } }
                            .allowsHitTesting(false)
                    }
                    TogetherHeld(isOn: party.phase == .reconnecting, delay: .seconds(1)) { isLong in
                        if isLong { Text("正在重连…").pill().allowsHitTesting(false) }
                    }
                }
                .padding(.leading, edge).padding(.trailing, edge).padding(.top, isShown ? top : 20)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            }
            .frame(width: width).frame(maxWidth: .infinity, alignment: .leading)
            .animation(Motion.chrome, value: isShown)
            .onDisappear { if chrome.panel == .chat { chrome.show(nil) } }
        }
    }

    @ViewBuilder private func waiting(_ party: WatchParty) -> some View {
        let isFailed = if case .failed = PlayerModel.shared.phase { true } else { false }
        let waited = isFailed ? nil : TogetherRoom.shared.waited
        TogetherHeld(isOn: waited != nil, delay: .milliseconds(500)) { isLong in
            if isLong, let waited {
                VStack(spacing: 10) {
                    Text(waited.text).font(.system(size: 16, weight: .semibold)).lineLimit(1).shadow(color: Theme.Panel.shade.opacity(0.8), radius: 3).allowsHitTesting(false)
                    if party.asksToSkip, waited.isForOthers {
                        HStack(spacing: 10) {
                            answer("不等了") { party.act(.skipWaiting) }
                            answer("再等等") { party.keepWaiting() }
                        }
                    }
                }
                .foregroundStyle(Theme.Panel.text)
                // Below the button or the wheel in the middle.
                .fixedSize().frame(height: 0, alignment: .top).offset(y: 50).transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func answer(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(title).font(.system(size: 14, weight: .semibold)).padding(.horizontal, 17).frame(height: 40).glass(Capsule(), cover: 0.3).contentShape(Capsule()) }
            .buttonStyle(PressStyle(scale: 0.94))
    }
}

/// The newest three, for a few seconds.
private struct NewLines: View {
    @State private var recent = ChatRecent()

    var body: some View {
        let all = TogetherLine.all(in: .shared)
        VStack(alignment: .leading, spacing: 6) {
            ForEach(all.suffix(ChatRecent.limit).filter { recent.ids.contains($0.id) }.suffix(3)) { line in
                HStack(spacing: 8) {
                    switch line {
                    // What was done stands at the end, after a name of any length.
                    case .event(let event): Text(event.text).truncationMode(.middle).foregroundStyle(Theme.Panel.text.opacity(0.8)).padding(.leading, 8)
                    case .said(let row):
                        TogetherFace(name: row.name, isMe: row.isMine, seat: row.seat, size: 26)
                        Text(verbatim: row.text).foregroundStyle(Theme.Panel.text)
                    }
                }
                .font(.system(size: 14, weight: .medium)).lineLimit(1)
                .padding(.leading, 4).padding(.trailing, 12).frame(height: 34)
                .background(Theme.Panel.surface.opacity(0.62), in: Capsule())
                .transition(.opacity.combined(with: .offset(y: 6)))
            }
        }
        .animation(Motion.message, value: recent.ids)
        .onAppear { recent.start(after: all.last?.id) }
        .onChange(of: all.last?.id) { recent.note(all.map(\.id)) }
    }
}

/// How much of the window the keyboard covers, from its foot.
struct KeyboardHeight: ViewModifier {
    @Binding var height: Double

    func body(content: Content) -> some View {
        content.onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { note in
            guard let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect,
                  let window = UIApplication.shared.connectedScenes.lazy.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first else { return }
            let covered = window.bounds.intersection(window.convert(frame, from: window.screen.coordinateSpace))
            // One that floats on an iPad covers little, and can be moved.
            let isDocked = !covered.isNull && covered.maxY >= window.bounds.maxY - 1
            withAnimation(Motion.sidebar) { height = isDocked ? covered.height : 0 }
        }
    }
}

// MARK: - Over everything

/// The way back to the film, the question about the room's episode, and a friend's invitation.
struct TogetherLayer: View {
    @Bindable private var room = TogetherRoom.shared
    private var shell: Shell { .shared }
    @State private var picksFile = false
    /// What the file is for. The room may move on meanwhile.
    @State private var wanted: WatchMedia?

    var body: some View {
        ZStack {
            if room.showsBar, shell.level == 0 {
                VStack(spacing: 10) {
                    MicrophoneCard()
                    way
                }
                .padding(.horizontal, 16).padding(.bottom, shell.isWide ? 24 : 84)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .transition(.opacity.combined(with: .offset(y: 12)))
            }
            if let lookup = room.lookup { question(lookup) }
            if let invite = room.invitation { Invitation(invite: invite).id(invite.webURL).transition(.opacity) }
        }
        .animation(Motion.appear, value: room.showsBar && shell.level == 0)
        .animation(Motion.appear, value: room.lookup)
        .animation(Motion.appear, value: room.invitation)
        .environment(\.hasLowRows, true)
        .onAppear { room.closeFileChooser = { picksFile = false } }
        .onChange(of: room.showsBar) { if !room.showsBar { room.isChatOpen = false } }
        .fileImporter(isPresented: $picksFile, allowedContentTypes: Shell.films) { result in
            switch result {
            case .success(let url):
                shell.borrow(url)
                room.chooseFile(url, for: wanted)
            case .failure(let error): shell.message = "打不开：\(error.localizedDescription)"
            }
        }
        .sheet(isPresented: $room.isChatOpen) {
            VStack(spacing: 0) {
                Text("聊天").font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.Panel.text).frame(height: 54)
                TogetherTalk()
            }
            .presentationDetents([.medium, .large]).presentationDragIndicator(.visible).preferredColorScheme(.dark)
        }
    }

    private var way: some View {
        HStack(spacing: 0) {
            let canReturn = room.canReturnToFilm
            Button { if canReturn { room.returnToFilm() } else { shell.open(.module(.together)) } } label: {
                HStack(spacing: 10) {
                    Faces(people: TogetherPerson.all(in: room))
                    Text(canReturn ? "回到影片" : "一起看").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.Panel.text).fixedSize()
                }
                .padding(.leading, 8).padding(.trailing, 6).frame(height: 44).contentShape(Rectangle())
            }
            .buttonStyle(PressStyle(scale: 0.96))
            ChatButton { room.isChatOpen = true }
            MicrophoneButton()
        }
        .caps()
    }

    @ViewBuilder private func question(_ lookup: TogetherRoom.Lookup) -> some View {
        switch lookup {
        case .searching:
            // A quick search shows nothing at all.
            TogetherHeld(isOn: true, delay: .milliseconds(500)) { isLong in
                if isLong { Text("正在找这一集…").pill() }
            }
            .allowsHitTesting(false)
        case .ask(let candidate):
            Card {
                CardTitle("是这一集吗？", candidate.title)
                Text(candidate.source).font(.system(size: 13)).foregroundStyle(Theme.tertiaryText).lineLimit(1)
                WideButton(title: "是") { room.accept(candidate) }.padding(.top, 8)
                WideButton(title: "不是", isPrimary: false) { room.reject() }
            }
        case .missing(let media):
            Card {
                CardTitle(ServerManager.shared.accounts.isEmpty ? "选一下你下载好的这一集" : "你的媒体库里没有这一集", media.episode.map { "\(media.title) 第 \($0) 集" } ?? media.title)
                WideButton(title: "选一个视频文件") {
                    wanted = media
                    picksFile = true
                }
                .padding(.top, 8)
                WideButton(title: "先只聊天", isPrimary: false) { room.onlyChat() }
            }
        }
    }
}

/// In the middle of the window, over everything else.
private struct Card<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ZStack {
            Theme.Panel.shade.opacity(0.5).ignoresSafeArea()
            VStack(spacing: 6) { content }
                .padding(.horizontal, 18).padding(.top, 22).padding(.bottom, 10).frame(maxWidth: 320)
                .background(Theme.surfaceHigh, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(Theme.Panel.ink.opacity(0.14), lineWidth: 0.75))
                .padding(20)
        }
        .environment(\.colorScheme, .dark).accessibilityAddTraits(.isModal).transition(.opacity)
    }
}

private struct CardTitle: View {
    let title: String, text: String
    init(_ title: String, _ text: String) { self.title = title; self.text = text }

    var body: some View {
        Text(title).font(.system(size: 20, weight: .bold)).foregroundStyle(Theme.Panel.text).multilineTextAlignment(.center)
        Text(text).font(.system(size: 14)).foregroundStyle(Theme.secondaryText).multilineTextAlignment(.center).lineLimit(3)
    }
}

/// A friend's link was opened.
private struct Invitation: View {
    let invite: WatchInvite
    private var room: TogetherRoom { .shared }

    var body: some View {
        Card {
            CardTitle("加入一起看？", "和朋友同步看同一集，可以连麦和打字。")
            if invite.host != WatchInvite.defaultHost { note("服务器：\(invite.host)") }
            if room.isInRoom { note("加入后会离开现在的房间。") }
            if room.needsName { OptionBox { NameRow() }.padding(.top, 8) }
            WideButton(title: "加入") {
                // What is typed as the name is saved when the field lets go.
                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                Task {
                    try? await Task.sleep(for: .milliseconds(120))
                    room.join(invite)
                }
            }
            .padding(.top, 8)
            WideButton(title: "取消", isPrimary: false) { room.invitation = nil }
        }
    }

    private func note(_ text: String) -> some View { Text(text).font(.system(size: 13)).foregroundStyle(Theme.tertiaryText) }
}
