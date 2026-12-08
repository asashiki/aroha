import SwiftUI
import ArohaCore
import ArohaDesign
import ArohaPlayer
import ArohaPluginSDK

/// Control-bar button: opens the room panel.
struct WatchTogetherButton: View {
    @State private var room = WatchTogetherRoom.shared

    var body: some View {
        Button { room.panelOpen.toggle() } label: {
            Image(systemName: room.inRoom ? "person.2.fill" : "person.2")
                .font(.system(size: 16, weight: .medium))
                .frame(width: 32, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(room.inRoom ? Theme.accent : .white.opacity(0.9))
        .help(room.inRoom ? "一起看：房间 \(room.code ?? "") · \(room.peers.count) 人" : "一起看")
        .accessibilityLabel("一起看")
        .popover(isPresented: $room.panelOpen, arrowEdge: .top) {
            WatchTogetherPanel().environment(\.colorScheme, .dark)
        }
        .onChange(of: room.panelOpen) { _, open in PlayerModel.shared.holdControls("aroha.watch.panel", open) }
        .onDisappear { PlayerModel.shared.holdControls("aroha.watch.panel", false) }
    }
}

/// Create / join / leave, and who is here.
struct WatchTogetherPanel: View {
    @State private var room = WatchTogetherRoom.shared
    @State private var code = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("一起看").font(.system(size: 14, weight: .semibold))
            if case .failed(let m) = room.phase {
                Label(m, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(.orange)
            }
            if room.inRoom || room.phase == .connecting { inRoom } else { lobby }
        }
        .padding(16)
        .frame(width: 340, alignment: .topLeading)
        .onAppear { if !room.inRoom { room.startBrowsing() } }
        .onDisappear { room.stopBrowsing() }
    }

    private var inRoom: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("房间 \(room.code ?? "—")").font(.system(size: 13, weight: .medium).monospaced())
                Text(room.viaRelay ? "中继" : "局域网").font(.caption).padding(.horizontal, 6).padding(.vertical, 2)
                    .background(.white.opacity(0.12), in: Capsule())
                Spacer()
                if room.phase == .connecting { ProgressView().controlSize(.small) }
            }
            ForEach(room.peers) { p in
                HStack(spacing: 6) {
                    Image(systemName: p.host ? "crown.fill" : "person.fill").font(.caption).foregroundStyle(p.host ? Theme.accent : .secondary)
                    Text(p.name + (p.id == room.myId ? "（我）" : "")).font(.system(size: 12.5))
                }
            }
            if let n = room.notice { Text(n).font(.caption).foregroundStyle(.secondary) }
            Text(room.isHost ? "大家都能播放、暂停、拖动进度和换集；你的进度每 2 秒同步给大家。" : "跟随房间播放；你的操作也会同步给大家。")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Button("离开房间", role: .destructive) { room.leave() }
        }
    }

    private var lobby: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Button("在局域网开房间") { room.create(relay: false) }.buttonStyle(.borderedProminent)
                Button("通过中继开房间") { room.create(relay: true) }.disabled(room.relayURL.isEmpty)
            }
            Divider().overlay(Color.white.opacity(0.1))
            Text("局域网里的房间").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
            if room.lanRooms.isEmpty {
                Text("正在查找…（对方需在同一网络里开好房间）").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(room.lanRooms) { r in
                Button { room.join(r) } label: {
                    Label(r.name, systemImage: "person.2.wave.2").font(.system(size: 12.5))
                }
                .buttonStyle(.link)
            }
            if !room.relayURL.isEmpty {
                Divider().overlay(Color.white.opacity(0.1))
                HStack {
                    TextField("房间码", text: $code).textFieldStyle(.roundedBorder).onSubmit { room.join(code: code) }
                    Button("加入") { room.join(code: code) }.disabled(code.count < 4)
                }
            }
        }
    }
}

/// Small HUD over the video while in a room: code, people, the last notice.
struct WatchTogetherHUD: View {
    @State private var room = WatchTogetherRoom.shared

    var body: some View {
        if room.inRoom {
            VStack {
                HStack {
                    Spacer()
                    VStack(alignment: .trailing, spacing: 3) {
                        HStack(spacing: 5) {
                            Image(systemName: "person.2.fill").font(.caption)
                            Text("一起看 · \(room.peers.count) 人").font(.system(size: 12, weight: .semibold))
                        }
                        Text(room.peers.map(\.name).joined(separator: "、")).font(.system(size: 11)).lineLimit(1)
                            .foregroundStyle(.white.opacity(0.75))
                        if let n = room.notice { Text(n).font(.system(size: 11)).foregroundStyle(.white.opacity(0.75)).lineLimit(1) }
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(.black.opacity(0.5), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .frame(maxWidth: 260, alignment: .trailing)
                }
                Spacer()
            }
            .padding(.top, 56)
            .padding(.trailing, 20)
            .allowsHitTesting(false)
        }
    }
}

struct WatchTogetherConfigView: View {
    @State private var room = WatchTogetherRoom.shared

    var body: some View {
        Form {
            Section {
                TextField("显示名字", text: Binding(get: { room.myName }, set: { room.myName = $0 }))
            } footer: {
                Text("和朋友同步播放同一部片：同一网络里直接发现房间；不在一起时可通过中继服务器。").foregroundStyle(.secondary)
            }
            Section {
                TextField("中继地址（可选）", text: Binding(get: { room.relayURL }, set: { room.relayURL = $0 }), prompt: Text("wss://example.com/aroha"))
            } header: {
                Text("中继服务器")
            } footer: {
                Text("留空则只在局域网使用。中继只需把同一房间（连接参数 ?room=房间码）里的文本消息原样转发给其他人；Examples/watch-relay 里有一个最小实现。")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
