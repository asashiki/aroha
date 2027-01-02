import SwiftUI
import ArohaCore
import ArohaDesign
import ArohaTogether

/// One member as the corner, the panel and the bar show them.
struct TogetherPerson: Identifiable, Equatable {
    let seat: Int
    var name: String
    var isMe = false
    var isSpeaking = false
    var isMuted = false
    var hasNoCopy = false
    /// The line is broken: mine while reconnecting, a friend's until they count as gone.
    var isAway = false
    /// nil for me, and while voice knows nothing about the seat.
    var link: TogetherVoice.Link?
    var volume = 1.0

    var id: Int { seat }
    var isFaded: Bool { hasNoCopy || isAway }
    var displayName: String { isMe ? "我" : name.isEmpty ? "朋友" : name }

    @MainActor static func all(in room: TogetherRoom) -> [TogetherPerson] {
        guard let party = room.party else { return [] }
        let voice = room.voice
        return room.people.map { member in
            let heard = member.isMe ? nil : voice?.people[member.seat]
            return TogetherPerson(
                seat: member.seat, name: member.name, isMe: member.isMe,
                isSpeaking: member.isMe ? voice?.isSpeaking ?? false : heard?.isSpeaking ?? false,
                isMuted: member.isMe ? voice?.microphone != .on : member.muted,
                hasNoCopy: member.isMe ? party.missing : member.media == .missing,
                isAway: member.isMe ? party.phase == .reconnecting : room.isAway(member.seat),
                link: heard?.link, volume: heard?.volume ?? 1)
        }
    }

    @MainActor func face(size: CGFloat) -> TogetherFace {
        TogetherFace(name: name, isMe: isMe, seat: seat, size: size, isSpeaking: isSpeaking, isMuted: isMuted, isFaded: isFaded)
    }

    /// With the control bar hidden only those who speak stay.
    static func shown(_ people: [TogetherPerson], controlsVisible: Bool) -> [TogetherPerson] {
        controlsVisible ? people : people.filter(\.isSpeaking)
    }

    /// "等小林和阿青加载…" for the seats the room waits for; nil when it waits for nobody here.
    static func waitingText(for seats: [Int], among people: [TogetherPerson]) -> String? {
        let waited = people.filter { seats.contains($0.seat) }
        guard !waited.isEmpty else { return nil }
        if waited.contains(where: \.isMe) { return "正在加载…" }
        var names = waited.map(\.name).filter { !$0.isEmpty }
        if names.count < waited.count { names.append(names.isEmpty ? "朋友" : "另一位朋友") }
        let last = names.removeLast()
        return "等" + (names.isEmpty ? last : names.joined(separator: "、") + "和" + last) + "加载…"
    }
}

/// One member's face, in the size of the place it is in. Plain values only.
struct TogetherFace: View {
    let name: String
    let isMe: Bool
    let seat: Int
    var size: CGFloat = 34
    var isSpeaking = false
    var isMuted = false
    /// Reconnecting, or without a copy of the episode.
    var isFaded = false

    /// By seat, so that a member keeps the colour on every Mac.
    static func color(seat: Int) -> Color {
        let colors: [UInt32] = [0x7C93F2, 0xE9A94B, 0x59B98B, 0xD877A8]
        return Color(rgb: colors[max(seat - 1, 0) % colors.count])
    }

    /// The whole first character, emoji sequences included. nil while the member has not said a name.
    static func letter(name: String, isMe: Bool) -> String? {
        if isMe { return "我" }
        return name.first { !$0.isWhitespace }.map(String.init)
    }

    var body: some View {
        Circle().fill(Self.color(seat: seat))
            .overlay {
                Group {
                    if let letter = Self.letter(name: name, isMe: isMe) {
                        Text(letter)
                    } else {
                        Image(systemName: "person.fill")
                    }
                }
                .font(.system(size: size * 0.42, weight: .semibold))
                .foregroundStyle(Theme.Panel.ink)
            }
            .frame(width: size, height: size)
            .opacity(isFaded ? 0.4 : 1)
            // Keeps the edge of the circle visible on a white picture.
            .shadow(color: Theme.Panel.shade.opacity(0.35), radius: 3)
            .overlay {
                if isSpeaking {
                    Circle().strokeBorder(Theme.Panel.ink, lineWidth: 2)
                        .padding(-4)
                        .shadow(color: Theme.Panel.shade.opacity(0.55), radius: 2)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if isMuted {
                    Image(systemName: "mic.slash.fill")
                        .font(.system(size: size * 0.24, weight: .bold))
                        .foregroundStyle(Theme.Panel.ink)
                        .frame(width: size * 0.46, height: size * 0.46)
                        .background(Theme.Panel.badge, in: Circle())
                        .offset(x: size * 0.12, y: size * 0.09)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
    }

    private var label: String {
        var parts = [isMe ? "我" : name.isEmpty ? "朋友" : name]
        if isSpeaking { parts.append("正在说话") }
        if isMuted { parts.append("已闭麦") }
        return parts.joined(separator: "，")
    }
}
