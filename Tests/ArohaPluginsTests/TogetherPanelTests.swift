import AppKit
import Foundation
import SwiftUI
import Testing
import ArohaCore
import ArohaDesign
@testable import ArohaPlugins
@testable import ArohaTogether

@MainActor struct TogetherPanelTests {
    /// A positive shift puts my picture further into the film, so I see each scene before the friends do.
    @Test func wordsForEarlierAndLater() {
        #expect(TogetherShiftWords.label(0.3) == "早 0.3 秒")
        #expect(TogetherShiftWords.label(-0.3) == "晚 0.3 秒")
        // Steps of 0.1 that add up to a hair beside zero are not an adjustment.
        #expect(TogetherShiftWords.label(0.1 + 0.2 - 0.3) == "没有调")
        #expect(TogetherShiftWords.label(-1.2000000000000002) == "晚 1.2 秒")
    }

    @Test func volumeAlongTheTrack() {
        #expect(TogetherVolumeScale.volume(at: -0.2) == 0)
        #expect(TogetherVolumeScale.volume(at: 0.25) == 0.5)
        #expect(TogetherVolumeScale.volume(at: 1.4) == 2)
        // 100 % is found again by hand, its neighbours stay reachable.
        #expect(TogetherVolumeScale.volume(at: 0.48) == 1)
        #expect(TogetherVolumeScale.volume(at: 0.45) == 0.9)
        #expect(TogetherVolumeScale.fraction(of: 1) == 0.5)
        #expect(TogetherVolumeScale.fraction(of: 3) == 1)
    }

    @Test func serverAddress() {
        #expect(TogetherServerAddress.isValid(""))
        #expect(TogetherServerAddress.isValid("  "))
        #expect(TogetherServerAddress.isValid(" nas.example.com:8080 "))
        #expect(!TogetherServerAddress.isValid("https://nas.example.com"))
        #expect(!TogetherServerAddress.isValid("nas.example.com/rooms"))
        #expect(!TogetherServerAddress.isValid("nas.example.com:70000"))
    }

    // MARK: Pictures

    nonisolated private static let folder = ProcessInfo.processInfo.environment["TOGETHER_SHOTS"]

    @Test(.enabled(if: TogetherPanelTests.folder != nil))
    func pictures() throws {
        let folder = URL(fileURLWithPath: try #require(Self.folder), isDirectory: true).appendingPathComponent("Panel", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        func shot(_ name: String, dark: Bool = true, _ view: some View) throws {
            try Self.draw(view, dark: dark, to: folder.appendingPathComponent("\(name).png"))
        }

        let me = TogetherPerson(seat: 1, name: "阿明", isMe: true, isMuted: true)
        let lin = TogetherPerson(seat: 2, name: "小林", isSpeaking: true, link: .connected, volume: 1.6)
        let qing = TogetherPerson(seat: 3, name: "阿青", link: .connected, volume: 1)
        let zhou = TogetherPerson(seat: 4, name: "名字特别特别长的朋友周周周", isMuted: true, hasNoCopy: true, link: .unreachable)
        let bare = TogetherPerson(seat: 2, name: "小林", isMuted: true, hasNoCopy: true, link: .connected, volume: 0.4)

        func panel(_ content: TogetherPanelContent) -> some View {
            content.togetherGlass(cornerRadius: 16).padding(36)
        }
        try shot("panel-before", panel(.init(isInRoom: false)).background(Color(rgb: 0x0F0F12)))
        try shot("panel-before-name", panel(.init(isInRoom: false, needsName: true, name: "Asashiki")).background(Color(rgb: 0x0F0F12)))
        try shot("panel-before-white", panel(.init(isInRoom: false)).background(.white))
        try shot("panel-connecting", panel(.init(isInRoom: true)).background(Color(rgb: 0x0F0F12)))
        try shot("panel-1", panel(.init(isInRoom: true, people: [me], copied: true)).background(Color(rgb: 0x0F0F12)))
        try shot("panel-2-no-copy", panel(.init(isInRoom: true, people: [me, bare])).background(Color(rgb: 0x0F0F12)))
        try shot("panel-3", panel(.init(isInRoom: true, people: [me, lin, qing])).background(Color(rgb: 0x0F0F12)))
        try shot("panel-4-unreachable", panel(.init(isInRoom: true, people: [me, lin, qing, zhou])).background(Color(rgb: 0x0F0F12)))
        try shot("panel-rename", panel(.init(isInRoom: true, people: [me, lin], name: "阿明", editsName: true)).background(Color(rgb: 0x0F0F12)))
        try shot("panel-adjust-later", panel(.init(isInRoom: true, people: [me, lin, qing], offset: -0.3, adjusts: true)).background(.white))
        try shot("panel-adjust-zero", panel(.init(isInRoom: true, people: [me, lin], adjusts: true)).background(Color(rgb: 0x0F0F12)))
        try shot("button", HStack(spacing: 12) {
            TogetherControlIcon(isLit: false)
            TogetherControlIcon(isLit: true)
        }.padding(12).background(Color(rgb: 0x111115)))

        try shot("join", TogetherJoinContent())
        try shot("join-light", dark: false, TogetherJoinContent(name: "Asashiki", needsName: true))
        try shot("join-server-leaving", TogetherJoinContent(server: "nas.example.com", leavesRoom: true, name: "Asashiki", needsName: true))

        let candidate = TogetherCandidate(
            item: MediaItem(ref: ItemRef(serverId: "s", itemId: "1"), kind: .episode, title: "第 3 集"),
            title: "海风吹过的小镇 第 3 集", source: "客厅的 NAS")
        let media = WatchMedia(title: "海风吹过的小镇", episode: 3)
        func card(_ lookup: TogetherRoom.Lookup, hasServer: Bool = true) -> some View {
            TogetherLookupCard(lookup: lookup, hasServer: hasServer).padding(36).background(.white)
        }
        try shot("lookup-searching", card(.searching))
        try shot("lookup-ask", card(.ask(candidate)))
        try shot("lookup-missing", card(.missing(media)))
        try shot("lookup-no-server", dark: false, card(.missing(media), hasServer: false))

        /// The foot of the window behind the bar: posters, or the welcome page, with or without the music bar.
        func window(_ bar: TogetherBarContent, welcome: Bool = false, music: Bool = false) -> some View {
            ZStack(alignment: .bottomTrailing) {
                Theme.background
                if welcome {
                    VStack(spacing: 10) {
                        Text("Aroha").font(.largeTitle.weight(.bold))
                        Text("连接服务器或打开一个文件").foregroundStyle(Theme.secondaryText)
                    }
                    .foregroundStyle(Theme.onBackground)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    HStack(spacing: 16) {
                        ForEach(0..<5, id: \.self) { _ in
                            RoundedRectangle(cornerRadius: 6).fill(Theme.surfaceHigh).frame(width: 132, height: 198)
                        }
                    }
                    .padding(24)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
                if music { Theme.sidebar.frame(height: 64) }
                bar.padding(.trailing, 20).padding(.bottom, music ? 84 : 20)
            }
            .frame(width: 800, height: 340)
        }
        try shot("bar-library", window(.init(people: [me, lin, qing], hasUnread: true, canReturn: true)))
        try shot("bar-library-light-music", dark: false, window(.init(people: [me, lin, qing, zhou], microphone: .on, canReturn: true), music: true))
        try shot("bar-connecting", window(.init(people: [])))
        try shot("bar-reconnecting", window(.init(people: [me, lin], isReconnecting: true, canReturn: true)))
        // The same bar drawn the other way: the hairlines at its round ends should be gone here if only
        // `cacheDisplay` makes them.
        let renderer = ImageRenderer(content: window(.init(people: [me, lin, qing], canReturn: true)).environment(\.colorScheme, .dark))
        renderer.scale = 2
        let image = try #require(renderer.cgImage)
        try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
            .write(to: folder.appendingPathComponent("bar-library-renderer.png"))
        try shot("bar-welcome", dark: false, window(.init(people: [me]), welcome: true))
        try shot("bar-headphones", window(.init(people: [me, lin], microphone: .asking, asksAbout: "小明的 AirPods Pro"), welcome: true))
        try shot("bar-denied", window(.init(people: [me, lin], microphone: .denied, canReturn: true)))

        func settings(_ form: TogetherSettingsForm) -> some View {
            form.padding(20).frame(width: 520).background(Theme.background)
        }
        let devices = [TogetherVoice.Device(id: "a", name: "MacBook Pro 麦克风"), .init(id: "b", name: "USB 话筒")]
        let answered = [TogetherVoice.Output(id: "x", name: "小明的 AirPods Pro", isHeadphones: true),
                        .init(id: "y", name: "客厅蓝牙音箱", isHeadphones: false)]
        try shot("settings", settings(.init(microphones: devices, name: "阿明")))
        try shot("settings-wrong-address", dark: false, settings(.init(
            server: "https://nas.example.com", ducking: .constant(.strong), microphoneID: .constant("gone"),
            microphones: devices, name: "阿明", outputs: answered)))
    }

    /// Draws a view that is in no window, at twice its size.
    private static func draw(_ view: some View, dark: Bool, to url: URL) throws {
        let host = NSHostingView(rootView: view.environment(\.colorScheme, dark ? .dark : .light))
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        host.frame = CGRect(origin: .zero, size: host.fittingSize)
        host.layoutSubtreeIfNeeded()
        let size = host.bounds.size
        let bitmap = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2), bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        bitmap.size = size
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try #require(bitmap.representation(using: .png, properties: [:])).write(to: url)
    }
}
