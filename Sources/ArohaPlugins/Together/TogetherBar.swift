import SwiftUI
import ArohaCore
import ArohaDesign
import ArohaPlayer
import ArohaTogether

/// Bottom right of the window while in a room without a film on screen.
struct TogetherBar: View {
    /// The newest line that was on screen; lines after it make the dot.
    @State private var seen: String?

    var body: some View {
        @Bindable var room = TogetherRoom.shared
        if let party = room.party {
            let newest = party.chat.last
            let player = PlayerModel.shared
            TogetherHeld(isOn: party.phase == .reconnecting, delay: .seconds(1)) { isReconnecting in
                TogetherBarContent(
                    people: TogetherPerson.all(in: room),
                    isReconnecting: isReconnecting,
                    microphone: room.voice?.microphone ?? .off,
                    asksAbout: room.voice?.asksAboutOutput?.name,
                    hasUnread: !room.isChatOpen && newest.map { !$0.isMine && $0.id != seen } ?? false,
                    canReturn: room.canReturnToFilm,
                    chatOpen: $room.isChatOpen,
                    toggleMicrophone: { room.voice?.toggleMicrophone() },
                    answer: { room.voice?.answerOutput(isHeadphones: $0) },
                    dismiss: { room.voice?.dismissProblem() },
                    returnToFilm: { room.returnToFilm() },
                    leave: { room.leave() })
            }
            .padding(.trailing, 20)
            // The music bar (64 pt) sits at the window's foot.
            .padding(.bottom, player.isActive && player.isAudioOnly ? 84 : 20)
            // Whatever came in over the film has been seen there.
            .onAppear { seen = newest?.id }
            .onChange(of: newest?.id) { if room.isChatOpen { seen = newest?.id } }
            .onChange(of: room.isChatOpen) { seen = newest?.id }
            .onDisappear { room.isChatOpen = false }
        }
    }
}

struct TogetherBarContent: View {
    let people: [TogetherPerson]
    var isReconnecting = false
    var microphone = TogetherVoice.Microphone.off
    /// The output the headphone question is about.
    var asksAbout: String?
    var hasUnread = false
    var canReturn = false
    var chatOpen: Binding<Bool> = .constant(false)
    var toggleMicrophone: () -> Void = {}
    var answer: (Bool) -> Void = { _ in }
    var dismiss: () -> Void = {}
    var returnToFilm: () -> Void = {}
    var leave: () -> Void = {}

    var body: some View {
        VStack(alignment: .trailing, spacing: 8) {
            TogetherMicrophonePrompt(state: microphone, device: asksAbout, answer: answer, dismiss: dismiss)
            HStack(spacing: 10) {
                HStack(spacing: 8) {
                    if isReconnecting || people.isEmpty {
                        Text(isReconnecting ? "正在重连…" : "正在连接…")
                            .font(.system(size: FontSize.control, weight: .medium))
                            .opacity(0.7)
                            .frame(height: 34)
                    } else {
                        ForEach(people) { $0.face(size: 28) }
                    }
                }
                .padding(.trailing, 4)
                TogetherMicrophoneButton(state: microphone, action: toggleMicrophone)
                Button { chatOpen.wrappedValue.toggle() } label: {
                    Image(systemName: "bubble.left.fill")
                        .font(.system(size: FontSize.text, weight: .medium))
                        .frame(width: 34, height: 34)
                        .background(Theme.Panel.ink.opacity(0.14), in: Circle())
                        .overlay(alignment: .topTrailing) {
                            if hasUnread { Circle().fill(Theme.error).frame(width: 8, height: 8) }
                        }
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("聊天")
                .accessibilityLabel(hasUnread ? "聊天，有新消息" : "聊天")
                .popover(isPresented: chatOpen, arrowEdge: .top) { TogetherConversation() }
                if canReturn {
                    Button(action: returnToFilm) {
                        Text("回到影片")
                            .font(.system(size: FontSize.text, weight: .semibold))
                            .foregroundStyle(Theme.onPrimary)
                            .padding(.horizontal, 14)
                            .frame(height: 34)
                            .background(Theme.primary, in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("回到影片")
                }
                Button(action: leave) {
                    Text("离开")
                        .font(.system(size: FontSize.text, weight: .medium))
                        .opacity(0.65)
                        .padding(.horizontal, 6)
                        .frame(height: 34)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("离开")
            }
            .foregroundStyle(TogetherLook.ink)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .togetherGlass(cornerRadius: Radius.bar)
        }
        // Theme colours of the dark glass, also in a light window.
        .environment(\.colorScheme, .dark)
        .fixedSize()
    }
}
