import AppKit
import SwiftUI
import Testing
@testable import ArohaPlugins
@testable import ArohaTogether

@Suite struct TogetherOverlayTests {
    private let me = TogetherPerson(seat: 1, name: "阿明", isMe: true, isMuted: true)
    private let lin = TogetherPerson(seat: 2, name: "小林", isSpeaking: true)
    private let qing = TogetherPerson(seat: 3, name: "阿青")
    private let unnamed = TogetherPerson(seat: 4, name: "")

    @Test @MainActor func letterIsTheWholeFirstCharacter() {
        #expect(TogetherFace.letter(name: "👨‍👩‍👧 一家", isMe: false) == "👨‍👩‍👧")
        #expect(TogetherFace.letter(name: "🇯🇵", isMe: false) == "🇯🇵")
        #expect(TogetherFace.letter(name: "  lin", isMe: false) == "l")
        #expect(TogetherFace.letter(name: "", isMe: false) == nil)
        #expect(TogetherFace.letter(name: "", isMe: true) == "我")
    }

    @Test func onlySpeakersStayWithoutTheControlBar() {
        let room = [me, lin, qing]
        #expect(TogetherPerson.shown(room, controlsVisible: true) == room)
        #expect(TogetherPerson.shown(room, controlsVisible: false) == [lin])
    }

    @Test func waitingNamesThoseWaitedFor() {
        let room = [me, lin, qing, unnamed]
        func text(_ seats: [Int]) -> String? { TogetherPerson.waitingText(for: seats, among: room) }
        #expect(text([]) == nil)
        #expect(text([2]) == "等小林加载…")
        #expect(text([2, 3]) == "等小林和阿青加载…")
        #expect(text([1, 2]) == "正在加载…")
        #expect(text([4]) == "等朋友加载…")
        #expect(text([2, 3, 4]) == "等小林、阿青和另一位朋友加载…")
        // A seat that has left is not waited for on screen.
        #expect(TogetherPerson.waitingText(for: [3], among: [me, lin]) == nil)
    }

    // MARK: Pictures, only on request

    @Test(.enabled(if: ProcessInfo.processInfo.environment["TOGETHER_SHOTS"] != nil))
    @MainActor func pictures() throws {
        let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["TOGETHER_SHOTS"]!).appendingPathComponent("Overlay")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let room = [me, lin, qing]
        var four = room
        four[0].isAway = true
        four[2].isMuted = true
        four[2].hasNoCopy = true
        four.append(unnamed)
        var emoji = room
        emoji[2].name = "🐼熊猫"

        let states: [(String, AnyView)] = [
            ("bar", AnyView(TogetherCorner(people: room))),
            ("hidden", AnyView(TogetherCorner(people: room, controlsVisible: false))),
            ("faded-four", AnyView(TogetherCorner(people: four, isReconnecting: true))),
            ("reconnecting-hidden", AnyView(TogetherCorner(people: [me, qing], controlsVisible: false, isReconnecting: true))),
            ("mic-asking", AnyView(TogetherCorner(people: emoji, microphone: .asking))),
            ("mic-on", AnyView(TogetherCorner(people: emoji, microphone: .on))),
            ("mic-denied", AnyView(TogetherCorner(people: room, microphone: .denied))),
            ("mic-failed", AnyView(TogetherCorner(people: room, microphone: .failed))),
            ("mic-question", AnyView(TogetherCorner(people: room, device: "阿明的 AirPods Pro"))),
            ("notice", AnyView(TogetherNotice(notice: .init(id: 1, text: "小林 跳到 12:30")))),
            ("waiting", AnyView(TogetherWaiting(text: "等小林和阿青加载…"))),
            ("waiting-skip", AnyView(TogetherWaiting(text: "等小林加载…", asksToSkip: true))),
            ("waiting-me", AnyView(TogetherWaiting(text: "正在加载…", isBelowSpinner: true))),
            ("waiting-me-skip", AnyView(TogetherWaiting(text: "正在加载…", asksToSkip: true, isBelowSpinner: true))),
        ]
        for size in [CGSize(width: 960, height: 600), CGSize(width: 1440, height: 900)] {
            for (background, color) in [("dark", Color(red: 0.06, green: 0.06, blue: 0.09)), ("white", Color.white)] {
                for (name, view) in states {
                    let controls = !name.contains("hidden")
                    let picture = ZStack {
                        color
                        PlayerStandIn(controls: controls, isLoading: name.hasPrefix("waiting-me"))
                        view
                    }
                    .frame(width: size.width, height: size.height)
                    .environment(\.colorScheme, .dark)
                    let renderer = ImageRenderer(content: picture)
                    let image = try #require(renderer.cgImage)
                    let png = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
                    try png.write(to: folder.appendingPathComponent("\(name)-\(background)-\(Int(size.width)).png"))
                }
            }
        }
    }
}

/// The player's control bar, as high and as far from the edges as `PlayerControlBar` makes it:
/// 12 + 22 (timeline) + 10 + 36 (buttons) + 12, then 20 to the window.
struct ControlBarStandIn: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 20, style: .continuous).fill(.black.opacity(0.7))
            .frame(maxWidth: 940)
            .frame(height: 92)
            .padding([.horizontal, .bottom], 20)
    }
}

/// Where the player puts its own things, so that an overlap shows: title, message line, skip button, control bar.
private struct PlayerStandIn: View {
    let controls: Bool
    let isLoading: Bool

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                if controls {
                    LinearGradient(colors: [.black.opacity(0.6), .clear], startPoint: .top, endPoint: .bottom).frame(height: 110)
                }
                Spacer()
                if controls {
                    LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: .top, endPoint: .bottom).frame(height: 180)
                }
            }
            VStack(spacing: 0) {
                HStack {
                    if controls { box("标题很长的一部动画 第 3 集", width: 330, height: 34) }
                    Spacer()
                }
                .padding(.leading, 86)
                .padding(.top, 4)
                Spacer()
                HStack {
                    Spacer()
                    box("跳过片头", width: 130, height: 36)
                }
                .padding(.trailing, 28)
                .padding(.bottom, 12)
                if controls { ControlBarStandIn() }
            }
            VStack {
                box("快进 10 秒", width: 130, height: 33).padding(.top, 58)
                Spacer()
            }
            if isLoading { Circle().stroke(.gray, lineWidth: 4).frame(width: 68, height: 68) }
        }
    }

    private func box(_ text: String, width: CGFloat, height: CGFloat) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(.white)
            .frame(width: width, height: height)
            .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 10))
    }
}
