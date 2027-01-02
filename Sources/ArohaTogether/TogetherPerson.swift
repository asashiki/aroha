import SwiftUI
import ArohaCore
import ArohaDesign

/// One member as every place shows them.
public struct TogetherPerson: Identifiable, Equatable {
    public let seat: Int
    public var name: String
    public var isMe = false
    public var isSpeaking = false
    public var isMuted = false
    public var hasNoCopy = false
    /// The line is broken: mine while reconnecting, a friend's until they count as gone.
    public var isAway = false
    /// nil for me, and while voice knows nothing about the seat.
    public var link: TogetherVoice.Link?
    public var volume = 1.0

    public var id: Int { seat }
    public var isFaded: Bool { hasNoCopy || isAway }
    public var displayName: String { isMe ? "我" : name.isEmpty ? "朋友" : name }

    @MainActor public static func all(in room: TogetherRoom) -> [TogetherPerson] {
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

    @MainActor public func face(size: CGFloat) -> TogetherFace {
        TogetherFace(name: name, isMe: isMe, seat: seat, size: size, isSpeaking: isSpeaking, isMuted: isMuted, isFaded: isFaded)
    }

    /// With the control bar hidden only those who speak stay.
    public static func shown(_ people: [TogetherPerson], controlsVisible: Bool) -> [TogetherPerson] {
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

extension TogetherRoom {
    /// Whom the room waits for. Nobody while the question about a missing episode takes the middle of the picture.
    public var waited: (text: String, isForOthers: Bool)? {
        guard let party, party.phase == .connected, lookup == nil, let seats = party.state?.wait else { return nil }
        let people = party.members.map { TogetherPerson(seat: $0.seat, name: $0.name, isMe: $0.isMe) }
        return TogetherPerson.waitingText(for: seats, among: people).map { ($0, people.contains { !$0.isMe && seats.contains($0.seat) }) }
    }
}

extension TogetherVoice.Microphone {
    public var symbol: String {
        switch self {
        case .off, .denied, .failed: "mic.slash.fill"
        case .asking: "ellipsis"
        case .on: "mic.fill"
        }
    }

    /// What a press does, or why it does nothing.
    public var label: String {
        switch self {
        case .off: "打开麦克风"
        case .asking: "正在请求麦克风权限"
        case .on: "关闭麦克风"
        case .denied: "没有麦克风权限"
        case .failed: "麦克风打不开"
        }
    }

    public var hasProblem: Bool { self == .denied || self == .failed }
}

/// A friend's volume, 0...2, with 100 % in the middle of the track.
public enum TogetherVolumeScale {
    public static func volume(at fraction: Double) -> Double {
        let volume = (min(max(fraction, 0), 1) * 200).rounded() / 100
        // Sticks to 100 %, so that it can be found again by hand.
        return abs(volume - 1) <= 0.05 ? 1 : volume
    }

    public static func fraction(of volume: Double) -> Double { min(max(volume / 2, 0), 1) }
}

/// How far my own picture was moved against the friends'.
public enum TogetherShiftWords {
    /// `offset` as in `TogetherRoom.shift`: positive means my picture is further into the film, so I see a scene first.
    public static func label(_ offset: Double) -> String {
        let tenths = Int((offset * 10).rounded())
        guard tenths != 0 else { return "没有调" }
        return String(format: "%@ %.1f 秒", tenths > 0 ? "早" : "晚", Double(abs(tenths)) / 10)
    }
}

public enum TogetherServerAddress {
    /// Empty means the default server.
    public static func isValid(_ text: String) -> Bool {
        let host = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return host.isEmpty || WatchInvite(host: host) != nil
    }
}

/// One member's face, in the size of the place it is in. Plain values only.
public struct TogetherFace: View {
    let name: String
    let isMe: Bool
    let seat: Int
    let size: CGFloat
    let isSpeaking: Bool
    let isMuted: Bool
    /// Reconnecting, or without a copy of the episode.
    let isFaded: Bool

    public init(name: String, isMe: Bool, seat: Int, size: CGFloat = 34, isSpeaking: Bool = false, isMuted: Bool = false, isFaded: Bool = false) {
        self.name = name
        self.isMe = isMe
        self.seat = seat
        self.size = size
        self.isSpeaking = isSpeaking
        self.isMuted = isMuted
        self.isFaded = isFaded
    }

    /// By seat, so that a member keeps the colour on every device.
    static func color(seat: Int) -> Color {
        let colors: [UInt32] = [0x7C93F2, 0xE9A94B, 0x59B98B, 0xD877A8]
        return Color(rgb: colors[max(seat - 1, 0) % colors.count])
    }

    /// The whole first character, emoji sequences included. nil while the member has not said a name.
    static func letter(name: String, isMe: Bool) -> String? {
        if isMe { return "我" }
        return name.first { !$0.isWhitespace }.map(String.init)
    }

    public var body: some View {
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

/// True only after `isOn` has held for `delay`, so that a short spell shows nothing.
public struct TogetherHeld<Content: View>: View {
    let isOn: Bool
    let delay: Duration
    let content: (Bool) -> Content
    @State private var elapsed = false

    public init(isOn: Bool, delay: Duration, @ViewBuilder content: @escaping (Bool) -> Content) {
        self.isOn = isOn
        self.delay = delay
        self.content = content
    }

    public var body: some View {
        content(isOn && elapsed)
            .task(id: isOn) {
                elapsed = false
                guard isOn else { return }
                try? await Task.sleep(for: delay)
                if !Task.isCancelled { elapsed = true }
            }
    }
}
