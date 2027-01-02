import AppKit
import SwiftUI
import ArohaCore
import ArohaDesign
import ArohaPlayer
import ArohaTogether

/// Over the film while in a room: faces and microphone, notices, waiting, reconnecting.
struct TogetherOverlay: View {
    var body: some View {
        ZStack {
            WaitingLayer()
            NoticeLayer()
            CornerLayer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Reading the room

private struct CornerLayer: View {
    private static let hold = "aroha.together.output"

    var body: some View {
        let room = TogetherRoom.shared
        let model = PlayerModel.shared
        if room.party != nil {
            let voice = room.voice
            let people = TogetherPerson.all(in: room)
            TogetherHeld(isOn: room.party?.phase == .reconnecting, delay: .seconds(1)) { showsReconnecting in
                TogetherCorner(
                    people: people, controlsVisible: model.controlsVisible,
                    microphone: voice?.microphone ?? .off, device: voice?.asksAboutOutput?.name,
                    isReconnecting: showsReconnecting,
                    toggle: { voice?.toggleMicrophone() },
                    answer: { voice?.answerOutput(isHeadphones: $0) },
                    dismiss: { voice?.dismissProblem() })
            }
            // The title at the top left ends before the faces begin.
            .onChange(of: people.count, initial: true) { _, count in model.titleTrailingReserve = TogetherCorner.width(of: count) }
            .onChange(of: voice?.asksAboutOutput != nil, initial: true) { _, asks in model.holdControls(Self.hold, asks) }
            .onDisappear {
                model.titleTrailingReserve = 0
                model.holdControls(Self.hold, false)
            }
        }
    }
}

private struct NoticeLayer: View {
    var body: some View {
        TogetherNotice(notice: TogetherRoom.shared.notice)
    }
}

private struct WaitingLayer: View {
    var body: some View {
        let room = TogetherRoom.shared
        let model = PlayerModel.shared
        if let party = room.party {
            let failed = if case .failed = model.phase { true } else { false }
            // The card about a missing episode takes the middle of the picture.
            let waited = party.phase == .connected && room.lookup == nil && !failed ? party.state?.wait ?? [] : []
            let people = party.members.map { TogetherPerson(seat: $0.seat, name: $0.name, isMe: $0.isMe) }
            let text = TogetherPerson.waitingText(for: waited, among: people)
            let waitsForOthers = people.contains { !$0.isMe && waited.contains($0.seat) }
            TogetherHeld(isOn: text != nil, delay: .milliseconds(500)) { shows in
                TogetherWaiting(
                    text: shows ? text : nil, asksToSkip: party.asksToSkip && waitsForOthers,
                    isBelowSpinner: model.phase == .loading || model.phase == .buffering,
                    skip: { party.act(.skipWaiting) }, keep: { party.keepWaiting() })
            }
        }
    }
}

/// True only after `isOn` has held for `delay`, so that a short spell shows nothing.
struct TogetherHeld<Content: View>: View {
    let isOn: Bool
    let delay: Duration
    let content: (Bool) -> Content
    @State private var elapsed = false

    init(isOn: Bool, delay: Duration, @ViewBuilder content: @escaping (Bool) -> Content) {
        self.isOn = isOn
        self.delay = delay
        self.content = content
    }

    var body: some View {
        content(isOn && elapsed)
            .task(id: isOn) {
                elapsed = false
                guard isOn else { return }
                try? await Task.sleep(for: delay)
                if !Task.isCancelled { elapsed = true }
            }
    }
}

// MARK: - Drawing from plain values

private let ink = Theme.Panel.text
@MainActor private let fade = AnyTransition.opacity.animation(Motion.chrome)

private extension View {
    /// Light type without a bubble that still reads on a white picture.
    func overFilm() -> some View {
        foregroundStyle(ink)
            .shadow(color: Theme.Panel.shade.opacity(0.9), radius: 1)
            .shadow(color: Theme.Panel.shade.opacity(0.75), radius: 3)
            .shadow(color: Theme.Panel.shade.opacity(0.5), radius: 8)
    }

    func darkCard(_ radius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return background(Theme.Panel.surface.opacity(0.8), in: shape)
            .overlay(shape.strokeBorder(Theme.Panel.ink.opacity(0.11), lineWidth: 1))
    }
}

/// Faces and the microphone at the top right, with what belongs under them.
struct TogetherCorner: View {
    var people: [TogetherPerson]
    var controlsVisible = true
    var microphone = TogetherVoice.Microphone.off
    var device: String? = nil
    var isReconnecting = false
    var toggle: () -> Void = {}
    var answer: (Bool) -> Void = { _ in }
    var dismiss: () -> Void = {}

    /// What the title bar has to leave free on the right, beyond its own margin.
    static func width(of faces: Int) -> CGFloat { CGFloat(faces) * 46 + 56 }

    var body: some View {
        VStack(alignment: .trailing, spacing: 10) {
            HStack(spacing: 12) {
                ForEach(TogetherPerson.shown(people, controlsVisible: controlsVisible)) { person in
                    TogetherFace(
                        name: person.name, isMe: person.isMe, seat: person.seat, isSpeaking: person.isSpeaking,
                        isMuted: person.isMuted, isFaded: person.isFaded)
                        .allowsHitTesting(false)
                        .transition(fade)
                }
                if controlsVisible {
                    TogetherMicrophoneButton(state: microphone, action: toggle)
                        .padding(.leading, 4)
                        .transition(fade)
                }
            }
            .frame(height: 34)
            if controlsVisible {
                TogetherMicrophonePrompt(state: microphone, device: device, answer: answer, dismiss: dismiss)
                    .transition(fade)
            }
            if isReconnecting {
                Text("正在重连…")
                    .font(.system(size: FontSize.control, weight: .medium))
                    .overFilm()
                    .allowsHitTesting(false)
                    .transition(fade)
            }
        }
        .padding(.top, 14)
        .padding(.trailing, 18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
    }
}

struct TogetherMicrophoneButton: View {
    let state: TogetherVoice.Microphone
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: FontSize.heading, weight: .medium))
                .foregroundStyle(state == .on ? Theme.Panel.onText : ink)
                .frame(width: 34, height: 34)
                .background(state == .on ? AnyShapeStyle(ink) : AnyShapeStyle(Theme.Panel.ink.opacity(0.14)), in: Circle())
                .background(Theme.Panel.shade.opacity(0.4), in: Circle())
                .overlay(Circle().strokeBorder(Theme.Panel.ink.opacity(0.14), lineWidth: 0.75))
                .overlay(alignment: .bottomTrailing) {
                    if state == .denied || state == .failed {
                        Image(systemName: "exclamationmark.circle.fill")
                            .font(.system(size: FontSize.body, weight: .bold))
                            .foregroundStyle(Theme.Panel.shade, Theme.warning)
                            .offset(x: 2, y: 2)
                    }
                }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }

    private var symbol: String {
        switch state {
        case .off, .denied, .failed: "mic.slash.fill"
        case .asking: "ellipsis"
        case .on: "mic.fill"
        }
    }

    private var label: String {
        switch state {
        case .off: "打开麦克风"
        case .asking: "正在请求麦克风权限"
        case .on: "关闭麦克风"
        case .denied: "没有麦克风权限"
        case .failed: "麦克风打不开"
        }
    }
}

/// The line that belongs to the microphone button: the headphone question, or why it does not work. Empty otherwise.
struct TogetherMicrophonePrompt: View {
    let state: TogetherVoice.Microphone
    let device: String?
    let answer: (Bool) -> Void
    var dismiss: () -> Void = {}

    var body: some View {
        if let device {
            card {
                Text("“\(device)”是耳机吗？").lineLimit(1).truncationMode(.middle)
                choice("是") { answer(true) }
                choice("不是") { answer(false) }
            }
            .frame(maxWidth: 360, alignment: .trailing)
        } else if state == .denied {
            card {
                Text("请在系统设置里允许 Aroha 使用麦克风")
                choice("打开设置") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
                        NSWorkspace.shared.open(url)
                    }
                }
                closeButton
            }
        } else if state == .failed {
            card {
                Text("麦克风打不开，再点一次试试")
                closeButton
            }
        }
    }

    private var closeButton: some View {
        Button(action: dismiss) {
            Image(systemName: "xmark")
                .font(.system(size: FontSize.badge, weight: .semibold))
                .opacity(0.7)
                .frame(width: 24, height: 24)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("关闭")
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 8, content: content)
            .font(.system(size: FontSize.control, weight: .medium))
            .foregroundStyle(ink)
            .padding(.leading, 12)
            .padding(.trailing, 8)
            .frame(minHeight: 34)
            .darkCard(12)
    }

    private func choice(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .fixedSize()
                .padding(.horizontal, 10)
                .frame(height: 24)
                .background(Theme.Panel.ink.opacity(0.18), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}

/// One line under the player's own message line.
struct TogetherNotice: View {
    let notice: TogetherRoom.Notice?

    var body: some View {
        ZStack {
            if let notice {
                Text(notice.text)
                    .font(.system(size: FontSize.text, weight: .medium))
                    .lineLimit(1)
                    .overFilm()
                    .id(notice.id)
                    .transition(.opacity)
            }
        }
        .animation(Motion.notice, value: notice?.id)
        .padding(.horizontal, 260)
        .padding(.top, 100)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .allowsHitTesting(false)
    }
}

struct TogetherWaiting: View {
    /// nil = nothing to wait for.
    let text: String?
    var asksToSkip = false
    /// The player's spinner is in the middle: the line goes under it.
    var isBelowSpinner = false
    var skip: () -> Void = {}
    var keep: () -> Void = {}

    var body: some View {
        ZStack {
            if let text {
                VStack(spacing: 12) {
                    Text(text)
                        .font(.system(size: FontSize.subtitle, weight: .semibold))
                        .lineLimit(1)
                        .overFilm()
                        .allowsHitTesting(false)
                    if asksToSkip {
                        HStack(spacing: 10) {
                            choice("不等了", action: skip)
                            choice("再等等", action: keep)
                        }
                    }
                }
                .padding(.horizontal, 40)
                .offset(y: isBelowSpinner ? (asksToSkip ? 86 : 62) : 0)
                .transition(.opacity)
            }
        }
        .animation(Motion.notice, value: text == nil)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func choice(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: FontSize.text, weight: .semibold))
                .foregroundStyle(ink)
                .padding(.horizontal, 17)
                .frame(height: 34)
                .darkCard(17)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}
