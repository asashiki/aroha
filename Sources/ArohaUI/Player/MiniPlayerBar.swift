import SwiftUI
import AppKit
import ArohaCore
import ArohaDesign
import ArohaPlayer

/// The music bar at the bottom of the main window while audio plays (`PlayerScreen.shouldPresentMiniPlayer`):
/// artwork, title / artist, previous / play-pause / next over a scrubber, volume, the queue, expand to Now Playing,
/// and close.
public struct MiniPlayerBar: View {
    public init() {}
    @State private var queueOpen = false
    @State private var nowPlayingOpen = false

    public var body: some View {
        let model = PlayerModel.shared
        HStack(spacing: 16) {
            Button { nowPlayingOpen = true } label: {
                HStack(spacing: 10) {
                    MiniArtwork(item: model.request?.item, size: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.request?.title ?? "")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Theme.onBackground)
                            .lineLimit(1)
                        Text(model.request?.subtitle ?? "")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.secondaryText)
                            .lineLimit(1)
                    }
                }
                .frame(minWidth: 180, maxWidth: 280, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("展开正在播放")

            VStack(spacing: 4) {
                MiniTransport(model: model, size: 15)
                MiniTimeline(model: model)
            }
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)

            HStack(spacing: 6) {
                MiniVolume(model: model)
                CircleIconButton("list.bullet", help: "播放队列", active: queueOpen) { queueOpen.toggle() }
                    .popover(isPresented: $queueOpen, arrowEdge: .top) {
                        MiniQueueList(dismiss: { queueOpen = false })
                            .frame(width: 320, height: 380)
                    }
                CircleIconButton("arrow.up.left.and.arrow.down.right", help: "展开正在播放") { nowPlayingOpen = true }
                CircleIconButton("xmark", help: "停止播放") { model.stop() }
            }
            .frame(minWidth: 180, alignment: .trailing)
        }
        .padding(.horizontal, 16)
        .frame(height: 64)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
        .sheet(isPresented: $nowPlayingOpen) { MiniNowPlayingSheet() }
        .overlay {
            if case .failed(let message) = model.phase {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
                    Text(message).lineLimit(1)
                    Button("重试") { model.retry() }
                }
                .font(.system(size: 12))
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(.regularMaterial, in: Capsule())
            }
        }
    }
}

/// Big artwork, title, controls and the queue.
struct MiniNowPlayingSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let model = PlayerModel.shared
        HStack(alignment: .top, spacing: 28) {
            VStack(spacing: 16) {
                MiniArtwork(item: model.request?.item, size: 300)
                    .shadow(color: .black.opacity(0.25), radius: 18, y: 8)
                VStack(spacing: 4) {
                    Text(model.request?.title ?? "")
                        .font(.system(size: 18, weight: .bold))
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                    Text(model.request?.subtitle ?? "")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.secondaryText)
                        .lineLimit(1)
                }
                MiniTimeline(model: model)
                MiniTransport(model: model, size: 22)
                MiniVolume(model: model)
            }
            .frame(width: 300)
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("播放队列").font(.system(size: 14, weight: .semibold))
                    Spacer()
                    Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
                }
                MiniQueueList(dismiss: nil)
            }
            .frame(width: 320)
        }
        .padding(28)
        .frame(height: 520)
    }
}

// MARK: - Pieces

struct MiniArtwork: View {
    let item: MediaItem?
    let size: CGFloat

    var body: some View {
        let url = item.flatMap { item in
            ServerManager.shared.client(item.ref.serverId)?.imageURL(for: item, kind: .primary, maxWidth: ArtworkPipeline.pixels(size))
        }
        ArtworkImage(url, size: CGSize(width: size, height: size), symbol: "music.note")
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size > 100 ? 12 : 6, style: .continuous))
    }
}

struct MiniTransport: View {
    let model: PlayerModel
    let size: CGFloat

    var body: some View {
        let launcher = PlaybackLauncher.shared
        HStack(spacing: size * 1.4) {
            button("backward.fill", help: "上一首", enabled: launcher.hasPrevious || model.position > 3) {
                if model.position > 3 || !launcher.hasPrevious { model.seek(to: 0) } else { Task { try? await launcher.previous() } }
            }
            button(model.isPaused || model.phase == .ended ? "play.fill" : "pause.fill", help: "播放 / 暂停", scale: 1.35) {
                model.togglePause()
            }
            button("forward.fill", help: "下一首", enabled: launcher.hasNext) { Task { try? await launcher.next() } }
        }
        .foregroundStyle(Theme.onBackground)
    }

    private func button(_ symbol: String, help: String, enabled: Bool = true, scale: CGFloat = 1, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size * scale, weight: .semibold))
                .frame(width: size * 2, height: size * 1.8)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
        .help(help)
    }
}

struct MiniTimeline: View {
    let model: PlayerModel
    @State private var drag: Double?

    var body: some View {
        HStack(spacing: 8) {
            Text(PlayerFormat.time(drag ?? model.position)).frame(width: 38, alignment: .trailing)
            Slider(value: Binding(get: { drag ?? model.position }, set: { drag = $0 }),
                   in: 0...max(model.duration, 1)) { editing in
                if !editing, let drag { model.seek(to: drag); self.drag = nil }
            }
            .controlSize(.mini)
            Text(PlayerFormat.time(model.duration)).frame(width: 38, alignment: .leading)
        }
        .font(.system(size: 10.5).monospacedDigit())
        .foregroundStyle(Theme.secondaryText)
    }
}

struct MiniVolume: View {
    let model: PlayerModel
    var body: some View {
        HStack(spacing: 4) {
            Button { model.toggleMute() } label: {
                Image(systemName: model.isMuted || model.volume == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .frame(width: 18)
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.secondaryText)
            Slider(value: Binding(get: { model.isMuted ? 0 : min(model.volume, 100) }, set: { v in
                if model.isMuted { model.toggleMute() }
                model.setVolume(v)
            }), in: 0...100)
            .controlSize(.mini)
            .frame(width: 80)
        }
    }
}

/// `PlaybackLauncher.shared.queue`, the playing one marked; click to jump.
struct MiniQueueList: View {
    let dismiss: (() -> Void)?

    var body: some View {
        let launcher = PlaybackLauncher.shared
        if launcher.queue.isEmpty {
            Text("队列为空").foregroundStyle(Theme.secondaryText).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollViewReader { proxy in
                List {
                    ForEach(Array(launcher.queue.enumerated()), id: \.offset) { index, item in
                        let current = index == launcher.queueIndex
                        Button {
                            Task { try? await launcher.jump(to: index) }
                            dismiss?()
                        } label: {
                            HStack(spacing: 10) {
                                MiniArtwork(item: item, size: 32)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(item.title)
                                        .font(.system(size: 12.5, weight: current ? .semibold : .regular))
                                        .foregroundStyle(current ? Theme.accent : Theme.onBackground)
                                        .lineLimit(1)
                                    Text(item.artists.first ?? item.albumArtist ?? item.album ?? "")
                                        .font(.system(size: 11))
                                        .foregroundStyle(Theme.secondaryText)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 0)
                                if current {
                                    Image(systemName: "speaker.wave.2.fill").font(.system(size: 10)).foregroundStyle(Theme.accent)
                                } else if let runtime = item.runtime {
                                    Text(PlayerFormat.time(runtime)).font(.system(size: 11).monospacedDigit()).foregroundStyle(Theme.tertiaryText)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .id(index)
                    }
                }
                .listStyle(.plain)
                .onAppear { if let i = launcher.queueIndex { proxy.scrollTo(i, anchor: .center) } }
            }
        }
    }
}
