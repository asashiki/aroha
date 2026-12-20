import SwiftUI
import ArohaCore
import ArohaDesign
import ArohaPlayer
import ArohaPluginSDK

/// Control-bar button: uniform 28pt glass icon opening the room panel.
struct WatchTogetherButton: View {
    @State private var room = WatchTogetherRoom.shared
    @State private var hovering = false

    var body: some View {
        let highlighted = room.inRoom || room.panelOpen
        Button { room.panelOpen.toggle() } label: {
            Image(systemName: room.inRoom ? "person.2.fill" : "person.2")
                .font(.system(size: 14, weight: .medium))
                .frame(width: 28, height: 28)
                .foregroundStyle(highlighted ? Theme.accent : .white.opacity(hovering ? 1 : 0.88))
                .background(
                    room.panelOpen ? Theme.accentSoft : (hovering ? Color.white.opacity(0.10) : .clear),
                    in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(room.panelOpen ? Theme.accentBorder : .clear, lineWidth: 1)
                )
                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(room.inRoom ? "一起看：房间 \(room.code ?? "") · \(room.peers.count) 人" : "一起看")
        .accessibilityLabel("一起看")
        .popover(isPresented: $room.panelOpen, arrowEdge: .top) {
            WatchTogetherPanel()
                .frostedPanel(cornerRadius: 16)
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("aroha.player.dismissIdlePopovers"))) { _ in
            room.panelOpen = false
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
            Text("一起看").font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
            if case .failed(let m) = room.phase {
                Label(m, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(.orange)
            }
            if room.inRoom || room.phase == .connecting { inRoom } else { lobby }
        }
        .padding(16)
        .frame(width: 340, alignment: .topLeading)
        .foregroundStyle(.white)
        .tint(Theme.accent)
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
            if let n = room.notice { Text(n).font(.caption).foregroundStyle(.white.opacity(0.65)) }
            Button("离开房间", role: .destructive) { room.leave() }
        }
    }

    private var lobby: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Button {
                    room.create(relay: false)
                } label: {
                    Text("在局域网开房间")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.onAccent)
                        .padding(.horizontal, 12)
                        .frame(height: 28)
                        .background(Theme.accent, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(.plain)
                Button("通过中继开房间") { room.create(relay: true) }
                    .disabled(room.relayURL.isEmpty)
            }
            Rectangle().fill(Color.white.opacity(0.09)).frame(height: 1)
            Text("局域网里的房间").font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.65))
            if room.lanRooms.isEmpty {
                Text("正在查找…").font(.caption).foregroundStyle(.white.opacity(0.5))
            }
            ForEach(room.lanRooms) { r in
                Button { room.join(r) } label: {
                    Label(r.name, systemImage: "person.2.wave.2")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Theme.accent)
                }
                .buttonStyle(.plain)
            }
            if !room.relayURL.isEmpty {
                Rectangle().fill(Color.white.opacity(0.09)).frame(height: 1)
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
                    .frostedPanel(cornerRadius: 12)
                    .frame(maxWidth: 260, alignment: .trailing)
                }
                Spacer()
            }
            .padding(.top, 64)
            .padding(.trailing, 20)
            .allowsHitTesting(false)
        }
    }
}

/// Module config view: clean grouped cards (no nested Form(.grouped)).
struct WatchTogetherConfigView: View {
    @State private var room = WatchTogetherRoom.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ArohaListBox {
                HStack(spacing: 12) {
                    Text("显示名字")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.onBackground)
                        .frame(width: 86, alignment: .leading)
                    TextField("昵称", text: Binding(get: { room.myName }, set: { room.myName = $0 }))
                        .textFieldStyle(.roundedBorder)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("中继服务器")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.tertiaryText)
                    .padding(.leading, 4)
                ArohaListBox {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 12) {
                            Text("中继地址")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(Theme.onBackground)
                                .frame(width: 86, alignment: .leading)
                            TextField("wss://example.com/aroha（留空则仅局域网）",
                                      text: Binding(get: { room.relayURL }, set: { room.relayURL = $0 }))
                                .textFieldStyle(.roundedBorder)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }
            }
        }
    }
}
