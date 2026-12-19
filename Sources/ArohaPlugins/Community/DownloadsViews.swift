import SwiftUI
import AppKit
import ArohaCore
import ArohaDesign
import ArohaPlayer
import ArohaPluginSDK

/// Plays a downloaded record while preserving its `MediaItem` metadata when available.
@MainActor
private func playDownloaded(_ record: DownloadRecord) {
    if let item = record.item {
        var request = PlaybackRequest(url: record.fileURL, title: record.title)
        request.subtitle = record.subtitle
        request.source = PlaybackSource(item: item, url: record.fileURL)
        PlayerModel.shared.load(request)
    } else {
        PlaybackLauncher.shared.playFile(record.fileURL)
    }
}

/// 下载: every download with progress, pause / resume, delete, play, show in Finder.
struct DownloadsPage: View {
    @State private var store = DownloadsStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("下载").font(.title.weight(.bold))
                Text(summary).font(.system(size: 13)).foregroundStyle(Theme.tertiaryText)
                Spacer()
                Button {
                    NSWorkspace.shared.open(store.folderURL)
                } label: { Label("打开下载文件夹", systemImage: "folder") }
            }
            .padding(.horizontal, 32)
            .padding(.top, 26)
            .padding(.bottom, 14)
            if store.records.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "arrow.down.circle").font(.system(size: 40)).foregroundStyle(Theme.tertiaryText)
                    Text("还没有下载").font(.title3.weight(.semibold))
                    Text("在电影或剧集上点右键，选「下载」即可离线观看。").foregroundStyle(Theme.tertiaryText)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(store.records) { r in
                        DownloadRow(record: r).listRowSeparator(.visible)
                    }
                }
                .listStyle(.inset)
            }
        }
        .background(Theme.background)
        .navigationTitle("下载")
        .task { store.startQueued() }
    }

    private var summary: String {
        let done = store.records.filter { $0.state == .done }
        let bytes = done.reduce(Int64(0)) { $0 + $1.total }
        return "\(done.count) 个已下载 · \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))"
    }
}

private struct DownloadRow: View {
    let record: DownloadRecord
    @State private var store = DownloadsStore.shared

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.title3).foregroundStyle(record.state == .failed ? .orange : Theme.accent).frame(width: 26)
            VStack(alignment: .leading, spacing: 4) {
                Text(record.title).font(.system(size: 13.5, weight: .medium)).lineLimit(1)
                if let s = record.subtitle, !s.isEmpty { Text(s).font(.system(size: 12)).foregroundStyle(Theme.tertiaryText).lineLimit(1) }
                if record.state == .downloading || record.state == .paused || record.state == .queued {
                    ProgressView(value: record.progress).controlSize(.small)
                }
                Text(statusLine).font(.system(size: 11.5)).foregroundStyle(record.state == .failed ? .orange : Theme.tertiaryText).lineLimit(1)
            }
            Spacer(minLength: 8)
            switch record.state {
            case .done:
                Button { playDownloaded(record) } label: { Image(systemName: "play.fill") }.help("播放")
                Button { NSWorkspace.shared.activateFileViewerSelecting([record.fileURL]) } label: { Image(systemName: "folder") }.help("在访达中显示")
            case .downloading, .queued:
                Button { store.pause(record.id) } label: { Image(systemName: "pause.fill") }.help("暂停")
            case .paused, .failed:
                Button { store.resume(record.id) } label: { Image(systemName: "arrow.clockwise") }.help(record.state == .failed ? "重试" : "继续")
            }
            Button(role: .destructive) { store.delete(record.id) } label: { Image(systemName: record.state == .done ? "trash" : "xmark") }
                .help(record.state == .done ? "删除" : "取消")
        }
        .buttonStyle(.borderless)
        .padding(.vertical, 4)
    }

    private var icon: String {
        switch record.state {
        case .done: "checkmark.circle.fill"
        case .downloading: "arrow.down.circle"
        case .queued: "clock"
        case .paused: "pause.circle"
        case .failed: "exclamationmark.triangle.fill"
        }
    }

    private var statusLine: String {
        let got = ByteCountFormatter.string(fromByteCount: record.received, countStyle: .file)
        let total = record.total > 0 ? ByteCountFormatter.string(fromByteCount: record.total, countStyle: .file) : "未知大小"
        switch record.state {
        case .done: return "已下载 · \(total)"
        case .downloading: return "下载中 \(Int(record.progress * 100))% · \(got) / \(total)"
        case .queued: return "等待中"
        case .paused: return "已暂停 · \(got) / \(total)"
        case .failed: return "失败：\(record.error ?? "未知错误")"
        }
    }
}

/// "已下载" / "下载中 n%" chip on the detail page.
struct DownloadsBadge: View {
    let ref: ItemRef
    @State private var store = DownloadsStore.shared

    var body: some View {
        if let r = store.record(ref) {
            switch r.state {
            case .done:
                Label("已下载", systemImage: "arrow.down.circle.fill")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.accent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Theme.accent.opacity(0.12), in: Capsule())
                    .contextMenu { Button("播放本地文件") { playDownloaded(r) } }
            case .downloading, .queued, .paused:
                Label("下载中 \(Int(r.progress * 100))%", systemImage: "arrow.down.circle")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.secondaryText)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Theme.surfaceHigh, in: Capsule())
            case .failed:
                EmptyView()
            }
        }
    }
}

/// Module config view: clean grouped card (no nested Form(.grouped)).
struct DownloadsConfigView: View {
    @State private var store = DownloadsStore.shared

    var body: some View {
        let _ = PluginHost.shared.settingsVersion
        ArohaListBox {
            HStack {
                Text("下载位置").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.onBackground)
                Spacer()
                Picker("", selection: Binding(get: { store.location }, set: { store.location = $0 })) {
                    Text("影片 / Aroha").tag("movies")
                    Text("Aroha 数据文件夹").tag("plugin")
                }
                .labelsHidden()
                .fixedSize()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            ArohaHairline()
            HStack {
                Text("当前文件夹").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.onBackground)
                Spacer(minLength: 12)
                Button {
                    NSWorkspace.shared.open(store.folderURL)
                } label: {
                    HStack(spacing: 4) {
                        Text((store.folderURL.path as NSString).abbreviatingWithTildeInPath)
                            .font(.system(size: 12, weight: .medium))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 10.5, weight: .medium))
                    }
                    .foregroundStyle(Theme.accent)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
    }
}
